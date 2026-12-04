"""
generate_nabh6_load.py

Reads the NABH 6th Edition draft workbook (ChatGPT layout, v33) and writes
    089_nabh_6th_edition_load.sql
    089_nabh_6th_edition_load_rollback.sql

Usage:  python -I generate_nabh6_load.py <workbook.xlsx> <output-folder>

Mapping (agreed 2026-11-19):
    Authority NABH / Artifact NABH-HOSP / Release '6th Edition' (Active)
    Source Classification   Core, Commitment, Achievement, Excellence
    Source Structure        Chapter (level 1)  ->  Standard (level 2; node title = standard text)
    Source Statements       the 639 Objective Elements, under their Standard node
    Practices               Practice Templates; code = workbook id (AAC-PT-001 ...)
    Obligations             State / Execution / Constraint; the workbook's 7 Event Response
                            rows load as Execution (their triggers are not People/Asset events)
    Maps                    Source-Obligation, Practice-Source, Practice-Obligation (per statement)
"""
import sys, os, collections, datetime
import openpyxl

TAG = "seed-089-nabh6"          # entered_by on every row this load writes; the rollback keys on it
AUTH = dict(code="NABH", name="National Accreditation Board for Hospitals & Healthcare Providers",
            juris="India", site="https://nabh.co")
ART = dict(code="NABH-HOSP", name="NABH Accreditation Standards for Hospitals", category="Accreditation Standard",
           industry="Healthcare", juris="India",
           desc="NABH accreditation standards for hospitals: chapters, standards and objective elements.")
REL = dict(version="6th Edition", effective="2025-01-01", status="Active",
           notes="NABH Accreditation Standards for Hospitals, 6th Edition, effective 1 January 2025. "
                 "Loaded from GRAC_NABH_6th_Edition_Draft_v33.xlsx by migration 089.")
CLASSES = [("Core", 1), ("Commitment", 2), ("Achievement", 3), ("Excellence", 4)]
TYPE_MAP = {"State": "State", "Execution": "Execution", "Constraint": "Constraint", "Event Response": "Execution"}
OPERATORS = {">=", "<=", "=", "!=", "in", "not in", "contains", "exists"}

problems = []
warnings = []

def clean(v):
    if v is None:
        return None
    s = str(v).strip()
    return s if s else None

def lit(v):
    """T-SQL Unicode literal or NULL."""
    if v is None:
        return "NULL"
    if isinstance(v, int):
        return str(v)
    return "N'" + str(v).replace("'", "''") + "'"

def check_len(what, key, value, limit):
    if value is not None and len(value) > limit:
        problems.append(f"{what} {key}: {len(value)} characters, column allows {limit}")

def rows(wb, name):
    ws = wb[name]
    header = [c.value for c in ws[1]]
    out = []
    for r in ws.iter_rows(min_row=2, values_only=True):
        if any(v not in (None, "") for v in r):
            out.append(dict(zip(header, r)))
    return out

def values_insert(table, columns, tuples, chunk=500):
    """INSERT ... VALUES in chunks (SQL Server allows 1000 row constructors)."""
    parts = []
    for i in range(0, len(tuples), chunk):
        body = ",\n".join("  (" + ", ".join(lit(v) for v in t) + ")" for t in tuples[i:i + chunk])
        parts.append(f"INSERT {table}({', '.join(columns)}) VALUES\n{body};")
    return "\n".join(parts)

def main(path, out_dir):
    wb = openpyxl.load_workbook(path, data_only=True)

    # ---------------- Source statements ----------------
    ss = rows(wb, "Source Statements")
    standards = {}
    chapters = {}
    for r in ss:
        chap = clean(r["Chapter Code"])
        chapters.setdefault(chap, clean(r["Chapter Name"]))
        if clean(r["Source Type"]) == "Standard":
            ref = clean(r["Standard Code"]).rstrip(".")
            standards[ref] = dict(chapter=chap, text=clean(r["Source Statement – extracted text"]),
                                  src=clean(r["Source Statement ID"]))

    footnotes = collections.defaultdict(list)
    for r in rows(wb, "Source Footnotes"):
        footnotes[clean(r["Source Statement ID"])].append(f"{clean(r['Printed Marker'])} {clean(r['NABH footnote meaning'])}")

    def std_key(code):
        # 'AAC.10' sorts after 'AAC.9'
        chap, _, num = code.partition(".")
        return (chap, int(num) if num.isdigit() else 0)

    statements = []
    for r in ss:
        if clean(r["Source Type"]) != "Objective Element":
            continue
        src = clean(r["Source Statement ID"])
        std = clean(r["Standard Code"]).rstrip(".")
        if std not in standards:
            # The workbook has objective elements for a standard whose own
            # row is missing (v33: IPC.6). Create the node from the code only
            # -- never invent source wording -- and say so.
            standards[std] = dict(chapter=clean(r["Chapter Code"]), text=None, src=clean(r["Parent Source Statement ID"]), missing=True)
            warnings.append(f"Standard {std}: no Standard row in the workbook; node created with its code only (add the standard text on the Source Structure screen)")
        letter = clean(r["Objective Element"])
        text = clean(r["Source Statement – extracted text"])
        cls = clean(r["NABH Classification"])
        if cls not in dict(CLASSES):
            problems.append(f"Objective Element {src}: classification '{cls}' is not Core/Commitment/Achievement/Excellence")
        remark = [f"NABH source id: {src}"]
        if clean(r["PDF Page (navigation only)"]):
            remark.append(f"PDF page: {clean(r['PDF Page (navigation only)'])}")
        for f in footnotes.get(src, []):
            remark.append(f"Footnote {f}")
        stmt_ref = f"{std}.{letter}"
        check_len("Statement", src, text, 4000)
        statements.append(dict(src=src, std=std, ref=stmt_ref, title=f"{std} ({letter})", text=text, cls=cls,
                               remarks="; ".join(remark), order=ord(letter[0].lower()) - 96 if letter else 0))
    src_ids = {s["src"] for s in statements}

    # ---------------- Practices ----------------
    practices = []
    for r in rows(wb, "Practice Templates"):
        code = clean(r["Practice Template ID"])
        if not code:
            continue
        name = clean(r["Practice Template Name"])
        parts = [clean(r["Practice Objective / Operational Expectation"])]
        detail = [("Practice type", "Practice Type"), ("Industry", "Industry Applicability"),
                  ("Business functions", "Business Function Applicability"), ("Suggested owner", "Suggested Owner"),
                  ("Trigger / frequency", "Trigger / Frequency")]
        lines = [f"{label}: {clean(r[col])}" for label, col in detail if clean(r[col])]
        if lines:
            parts.append("\n".join(lines))
        if clean(r["Procedure / Key Activities"]):
            parts.append("Procedure / key activities:\n" + clean(r["Procedure / Key Activities"]))
        if clean(r["Evidence Expectations"]):
            parts.append("Evidence expectations:\n" + clean(r["Evidence Expectations"]))
        statement = "\n\n".join(p for p in parts if p)
        keywords = ", ".join(x for x in ["NABH 6th Edition", code.split("-")[0], code] if x)
        check_len("Practice", code, code, 100)
        check_len("Practice", code, name, 300)
        practices.append(dict(code=code, name=name, statement=statement,
                              objective=clean(r["Expected Outcome"]), keywords=keywords))
    prac_codes = {p["code"] for p in practices}

    # ---------------- Obligations ----------------
    obligations = []
    for r in rows(wb, "Obligations"):
        code = clean(r["Obligation ID"])
        if not code:
            continue  # instruction row
        cat = clean(r["Obligation Category"])
        if cat not in TYPE_MAP:
            problems.append(f"Obligation {code}: category '{cat}' not supported")
            continue
        type_code = TYPE_MAP[cat]
        name = clean(r["Obligation Statement"])
        trig = clean(r["Action / Trigger / Condition"])
        remarks = [f"NABH obligation id: {code}", f"Review status: {clean(r['Review Status'])}"]
        if clean(r["Reviewer Notes"]):
            remarks.append(f"Reviewer notes: {clean(r['Reviewer Notes'])}")
        if cat == "Event Response":
            remarks.append("Workbook category: Event Response. Loaded as Execution because the trigger is not a "
                           "People / Asset event in GRAC's event taxonomy.")
        o = dict(code=code, type=type_code, name=name, text=clean(r["Extraction Rationale"]),
                 keywords=f"NABH 6th Edition, {code}", remarks="\n".join(remarks),
                 attribute=None, operator=None, value=None, unit=None, tolerance=None,
                 action=None, trigger=None, prohibited=None, scope=None)
        if type_code == "State":
            o.update(attribute=clean(r["State Attribute"]), operator=clean(r["State Operator"]),
                     value=clean(r["State Value"]), unit=clean(r["State Unit"]), tolerance=clean(r["State Tolerance"]))
            if not (o["attribute"] and o["operator"] and o["value"]):
                problems.append(f"State obligation {code}: attribute, operator and value are all required")
            if o["operator"] not in OPERATORS:
                problems.append(f"State obligation {code}: operator '{o['operator']}' is not one of the eight defined operators")
            check_len("State", code, o["attribute"], 250); check_len("State", code, o["operator"], 30)
            check_len("State", code, o["value"], 500); check_len("State", code, o["unit"], 50)
            check_len("State", code, o["tolerance"], 200)
        elif type_code == "Execution":
            o.update(action=name, trigger=trig)
            check_len("Execution", code, name, 1000); check_len("Execution", code, trig, 500)
        else:
            o.update(prohibited=name, scope=trig)
            check_len("Constraint", code, name, 1000); check_len("Constraint", code, trig, 500)
        check_len("Obligation", code, name, 500)
        obligations.append(o)
    names = collections.Counter(o["name"] for o in obligations)
    for n, c in names.items():
        if c > 1:
            problems.append(f"Obligation name used {c} times: {n[:80]}")
    obl_codes = {o["code"] for o in obligations}

    # ---------------- Maps ----------------
    som = [(clean(r["Obligation ID"]), clean(r["Source Statement ID"])) for r in rows(wb, "Source-Obligation Map")]
    psm = [(clean(r["Practice Template ID"]), clean(r["Source Statement ID"])) for r in rows(wb, "Practice-Source Map")]
    pom_raw = [(clean(r["Practice Template ID"]), clean(r["Obligation ID"])) for r in rows(wb, "Practice-Obligation Map")]
    for o, s in som:
        if o not in obl_codes or s not in src_ids:
            problems.append(f"Source-Obligation Map: {o} -> {s} refers to an unknown id")
    for p, s in psm:
        if p not in prac_codes or s not in src_ids:
            problems.append(f"Practice-Source Map: {p} -> {s} refers to an unknown id")
    som = sorted(set(som)); psm = sorted(set(psm))
    stmts_of_obl = collections.defaultdict(set)
    for o, s in som:
        stmts_of_obl[o].add(s)
    psm_set = set(psm)
    # A matrix row is (Practice, Statement, Obligation): the obligation is
    # assigned on every statement the practice and the obligation share.
    pom = []
    for p, o in sorted(set(pom_raw)):
        if p not in prac_codes or o not in obl_codes:
            problems.append(f"Practice-Obligation Map: {p} -> {o} refers to an unknown id")
            continue
        shared = sorted(s for s in stmts_of_obl[o] if (p, s) in psm_set)
        if not shared:
            problems.append(f"Practice-Obligation Map: {p} -> {o}: the practice is not mapped to any statement of the obligation")
        pom.extend((p, o, s) for s in shared)

    if problems:
        print("Workbook problems -- no script written:")
        for p in problems:
            print("  -", p)
        sys.exit(1)

    counts = dict(chapters=len(chapters), standards=len(standards), statements=len(statements),
                  practices=len(practices), obligations=len(obligations),
                  by_type=dict(collections.Counter(o["type"] for o in obligations)),
                  som=len(som), psm=len(psm), pom=len(pom))
    write_load(out_dir, chapters, standards, statements, practices, obligations, som, psm, pom, counts, std_key)
    write_rollback(out_dir)
    for w in warnings:
        print("WARNING:", w)
    print("written:", counts)


def write_load(out_dir, chapters, standards, statements, practices, obligations, som, psm, pom, counts, std_key):
    today = datetime.date.today().isoformat()
    chap_order = {c: i + 1 for i, c in enumerate(["AAC", "COP", "MOM", "PRE", "IPC", "PSQ", "ROM", "FMS", "HRM", "IMS"])}
    chap_rows = [(c, n, chap_order.get(c, 99)) for c, n in chapters.items()]
    std_sorted = sorted(standards, key=std_key)
    std_rows = [(ref, standards[ref]["chapter"],
                 standards[ref]["text"] or f"{ref} - standard text missing in the source workbook; add it from the NABH standard",
                 std_key(ref)[1], standards[ref]["src"]) for ref in std_sorted]
    stmt_rows = [(s["src"], s["std"], s["ref"], s["title"], s["text"], s["cls"], s["remarks"], s["order"]) for s in statements]
    prac_rows = [(p["code"], p["name"], p["statement"], p["objective"], p["keywords"]) for p in practices]
    obl_rows = [(o["code"], o["type"], o["name"], o["text"], o["keywords"], o["remarks"], o["attribute"], o["operator"],
                 o["value"], o["unit"], o["tolerance"], o["action"], o["trigger"], o["prohibited"], o["scope"]) for o in obligations]

    sql = f"""/* =====================================================================
   089_nabh_6th_edition_load.sql

   Loads NABH Accreditation Standards for Hospitals, 6th Edition into the
   GRAC repository (Control Management, schema GRAC_New).

   GENERATED {today} by database/tools/generate_nabh6_load.py from
   GRAC_NABH_6th_Edition_Draft_v33.xlsx. Edit the workbook and regenerate
   rather than editing this file.

   WHAT IT LOADS
   -------------
     Authority   NABH            (reused if it already exists)
     Artifact    NABH-HOSP       (reused if it already exists)
     Release     6th Edition, effective 2025-01-01, status {REL['status']}
     Source Classification   Core, Commitment, Achievement, Excellence
     Source Structure        {counts['chapters']} chapters -> {counts['standards']} standards (node title = standard text)
     Source Statements       {counts['statements']} objective elements, classified, under their standard
     Practices               {counts['practices']} (codes as in the workbook: AAC-PT-001 ...)
     Obligations             {counts['obligations']}  {counts['by_type']}
                             The workbook's 7 Event Response rows are loaded as
                             Execution: their triggers (breakdown, spill, exposure,
                             supply failure, recall) are not People / Asset events.
     Obligation -> Statement {counts['som']}
     Practice   -> Statement {counts['psm']}
     Practice   -> Obligation matrix rows {counts['pom']} (one per shared statement)

   Workbook gaps carried over (see generator output):
{{WARNINGS}}

   Rows are written directly as Active (no maker-checker), entered_by
   '{TAG}' -- the rollback keys on that tag.

   HOW TO RUN
   ----------
     1. Take a backup. Run on UAT first.
     2. Run as-is (@commit = 0): everything is inserted inside a transaction,
        the counts are shown, and it is ROLLED BACK.
     3. Set @commit = 1 and run again to keep it.
   The file is UTF-8 with BOM (texts carry en dashes, curly quotes). Open in
   SSMS, or:
       sqlcmd -S <server> -d <database> -f 65001 -i 089_nabh_6th_edition_load.sql

   SAFETY
   ------
   Stops before writing anything if: the release already exists, a Practice
   code is already used (any status), an obligation name already exists as
   Active, or a prerequisite migration is missing (026, 056, 079, 086).
   All or nothing: any error rolls the whole load back.

   Rollback: 089_nabh_6th_edition_load_rollback.sql
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET NOEXEC OFF;
GO

-- ---------------------------------------------------------------------
-- Prerequisites
-- ---------------------------------------------------------------------
DECLARE @ok BIT = 1;
IF OBJECT_ID('GRAC_New.obligation_type_master','U') IS NULL
   OR OBJECT_ID('GRAC_New.obligation_state_rule','U') IS NULL
BEGIN PRINT 'ABORT (089): obligation taxonomy missing. Run 026-028 first.'; SET @ok = 0; END
IF OBJECT_ID('GRAC_New.obligation_framework_statement_map','U') IS NULL
BEGIN PRINT 'ABORT (089): obligation_framework_statement_map missing. Run 056 first.'; SET @ok = 0; END
IF OBJECT_ID('GRAC_New.framework_statement_classification_map','U') IS NULL
BEGIN PRINT 'ABORT (089): framework_statement_classification_map missing. Run 079 first.'; SET @ok = 0; END
IF COL_LENGTH('GRAC_New.obligation_requirement_release_map','framework_statement_id') IS NULL
BEGIN PRINT 'ABORT (089): obligation_requirement_release_map.framework_statement_id missing. Run 021 first.'; SET @ok = 0; END
IF COL_LENGTH('GRAC_New.requirement_obligation','keywords') IS NULL
BEGIN PRINT 'ABORT (089): keywords columns missing. Run 023 first.'; SET @ok = 0; END
IF (SELECT COUNT(*) FROM GRAC_New.obligation_type_master
    WHERE status = N'Active' AND type_code IN (N'State', N'Execution', N'Constraint')) < 3
BEGIN PRINT 'ABORT (089): obligation types State / Execution / Constraint are not all Active.'; SET @ok = 0; END
IF @ok = 0
BEGIN
    RAISERROR('089: prerequisites missing -- see messages above. Nothing was written.', 16, 1);
    SET NOEXEC ON;
END
GO

DECLARE @commit BIT = 0;   -- 0 = preview (rolled back), 1 = keep

DECLARE @by NVARCHAR(100) = N'{TAG}';
DECLARE @auth_code NVARCHAR(80)  = {lit(AUTH['code'])};
DECLARE @art_code  NVARCHAR(100) = {lit(ART['code'])};
DECLARE @version   NVARCHAR(80)  = {lit(REL['version'])};

-- ---------------------------------------------------------------------
-- 1. Stage the workbook
-- ---------------------------------------------------------------------
IF OBJECT_ID('tempdb..#chap') IS NOT NULL DROP TABLE #chap;
IF OBJECT_ID('tempdb..#std')  IS NOT NULL DROP TABLE #std;
IF OBJECT_ID('tempdb..#stmt') IS NOT NULL DROP TABLE #stmt;
IF OBJECT_ID('tempdb..#prac') IS NOT NULL DROP TABLE #prac;
IF OBJECT_ID('tempdb..#obl')  IS NOT NULL DROP TABLE #obl;
IF OBJECT_ID('tempdb..#som')  IS NOT NULL DROP TABLE #som;
IF OBJECT_ID('tempdb..#psm')  IS NOT NULL DROP TABLE #psm;
IF OBJECT_ID('tempdb..#pom')  IS NOT NULL DROP TABLE #pom;

CREATE TABLE #chap(chapter_code NVARCHAR(20) PRIMARY KEY, chapter_name NVARCHAR(500), display_order INT);
CREATE TABLE #std(std_ref NVARCHAR(40) PRIMARY KEY, chapter_code NVARCHAR(20), std_text NVARCHAR(MAX), display_order INT, src_id NVARCHAR(60));
CREATE TABLE #stmt(src_id NVARCHAR(60) PRIMARY KEY, std_ref NVARCHAR(40), stmt_ref NVARCHAR(160), stmt_title NVARCHAR(500),
                   stmt_text NVARCHAR(MAX), classification NVARCHAR(80), remarks NVARCHAR(MAX), display_order INT,
                   framework_statement_id BIGINT NULL);
CREATE TABLE #prac(code NVARCHAR(100) PRIMARY KEY, name NVARCHAR(300), statement NVARCHAR(MAX), objective NVARCHAR(MAX),
                   keywords NVARCHAR(MAX), requirement_id BIGINT NULL);
CREATE TABLE #obl(code NVARCHAR(60) PRIMARY KEY, type_code NVARCHAR(40), name NVARCHAR(500), obl_text NVARCHAR(MAX),
                  keywords NVARCHAR(MAX), remarks NVARCHAR(MAX), attribute NVARCHAR(250), operator NVARCHAR(30),
                  state_value NVARCHAR(500), unit NVARCHAR(50), tolerance NVARCHAR(200), action NVARCHAR(1000),
                  trigger_condition NVARCHAR(500), prohibited NVARCHAR(1000), scope NVARCHAR(500), obligation_id BIGINT NULL);
CREATE TABLE #som(obl_code NVARCHAR(60), src_id NVARCHAR(60), PRIMARY KEY(obl_code, src_id));
CREATE TABLE #psm(prac_code NVARCHAR(100), src_id NVARCHAR(60), PRIMARY KEY(prac_code, src_id));
CREATE TABLE #pom(prac_code NVARCHAR(100), obl_code NVARCHAR(60), src_id NVARCHAR(60), PRIMARY KEY(prac_code, obl_code, src_id));

{values_insert('#chap', ['chapter_code','chapter_name','display_order'], chap_rows)}
{values_insert('#std', ['std_ref','chapter_code','std_text','display_order','src_id'], std_rows)}
{values_insert('#stmt', ['src_id','std_ref','stmt_ref','stmt_title','stmt_text','classification','remarks','display_order'], stmt_rows)}
{values_insert('#prac', ['code','name','statement','objective','keywords'], prac_rows)}
{values_insert('#obl', ['code','type_code','name','obl_text','keywords','remarks','attribute','operator','state_value','unit','tolerance','action','trigger_condition','prohibited','scope'], obl_rows)}
{values_insert('#som', ['obl_code','src_id'], som)}
{values_insert('#psm', ['prac_code','src_id'], psm)}
{values_insert('#pom', ['prac_code','obl_code','src_id'], pom)}

-- ---------------------------------------------------------------------
-- 2. Collision checks (nothing written yet)
-- ---------------------------------------------------------------------
DECLARE @list NVARCHAR(MAX), @msg NVARCHAR(2048);

IF EXISTS(SELECT 1 FROM GRAC_New.release r JOIN GRAC_New.artifact a ON a.artifact_id = r.artifact_id
          WHERE a.artifact_code = @art_code AND r.version_no = @version)
    THROW 58901, '089: release NABH-HOSP / 6th Edition already exists. Run the rollback first if you want to reload it.', 1;

SELECT @list = STUFF((SELECT TOP 20 N', ' + p.code FROM #prac p
                      WHERE EXISTS(SELECT 1 FROM GRAC_New.requirement r WHERE r.requirement_code = p.code)
                      ORDER BY p.code FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 2, N'');
IF @list IS NOT NULL
BEGIN SET @msg = LEFT(N'089: Practice code(s) already used: ' + @list, 2000); THROW 58902, @msg, 1; END

SELECT @list = STUFF((SELECT TOP 20 N' | ' + o.code + N' ' + LEFT(o.name, 60) FROM #obl o
                      WHERE EXISTS(SELECT 1 FROM GRAC_New.requirement_obligation x
                                   WHERE x.status = N'Active' AND x.obligation_name = o.name)
                      ORDER BY o.code FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 3, N'');
IF @list IS NOT NULL
BEGIN SET @msg = LEFT(N'089: active obligation(s) with the same name already exist: ' + @list, 2000); THROW 58903, @msg, 1; END

BEGIN TRY
BEGIN TRAN;

DECLARE @active_status_id BIGINT = (SELECT TOP 1 reference_option_id FROM GRAC_New.reference_option
                                    WHERE option_group = N'status-active' AND option_value = N'Active');

-- ---------------------------------------------------------------------
-- 3. Authority, Artifact, Release
-- ---------------------------------------------------------------------
DECLARE @authority_id BIGINT = (SELECT TOP 1 authority_id FROM GRAC_New.authority WHERE authority_code = @auth_code ORDER BY CASE WHEN status = N'Active' THEN 0 ELSE 1 END);
IF @authority_id IS NULL
BEGIN
    INSERT GRAC_New.authority(authority_name, authority_code, description, jurisdiction, website, status, entered_by, entered_dt)
    VALUES({lit(AUTH['name'])}, @auth_code, NULL, {lit(AUTH['juris'])}, {lit(AUTH['site'])}, N'Active', @by, SYSUTCDATETIME());
    SET @authority_id = SCOPE_IDENTITY();
END

DECLARE @artifact_id BIGINT = (SELECT TOP 1 artifact_id FROM GRAC_New.artifact WHERE artifact_code = @art_code ORDER BY CASE WHEN status = N'Active' THEN 0 ELSE 1 END);
IF @artifact_id IS NULL
BEGIN
    INSERT GRAC_New.artifact(authority_id, artifact_name, artifact_code, description, artifact_category, industry, jurisdiction, status, entered_by, entered_dt)
    VALUES(@authority_id, {lit(ART['name'])}, @art_code, {lit(ART['desc'])}, {lit(ART['category'])}, {lit(ART['industry'])}, {lit(ART['juris'])}, N'Active', @by, SYSUTCDATETIME());
    SET @artifact_id = SCOPE_IDENTITY();
END

INSERT GRAC_New.release(artifact_id, version_no, effective_dt, end_dt, release_notes, status, entered_by, entered_dt)
VALUES(@artifact_id, @version, {lit(REL['effective'])}, NULL, {lit(REL['notes'])}, {lit(REL['status'])}, @by, SYSUTCDATETIME());
DECLARE @release_id BIGINT = SCOPE_IDENTITY();

-- ---------------------------------------------------------------------
-- 4. Source Classification
-- ---------------------------------------------------------------------
INSERT GRAC_New.statement_classification(release_id, classification_code, classification_scheme, classification_name, description, display_order, status, entered_by)
VALUES {", ".join(f"(@release_id, {lit(c)}, N'NABH Assessment Level', {lit(c)}, NULL, {o}, N'Active', @by)" for c, o in CLASSES)};

-- ---------------------------------------------------------------------
-- 5. Source Structure: chapters, then standards under them
-- ---------------------------------------------------------------------
INSERT GRAC_New.source_structure_node(release_id, parent_node_id, node_level, node_type, node_reference, node_title, description, display_order, status, entered_by, entered_dt)
SELECT @release_id, NULL, 1, N'Chapter', c.chapter_code, LEFT(c.chapter_name, 500), NULL, c.display_order, N'Active', @by, SYSUTCDATETIME()
FROM #chap c;

INSERT GRAC_New.source_structure_node(release_id, parent_node_id, node_level, node_type, node_reference, node_title, description, display_order, status, entered_by, entered_dt)
SELECT @release_id, ch.structure_node_id, 2, N'Standard', s.std_ref, LEFT(s.std_text, 500), s.std_text, s.display_order, N'Active', @by, SYSUTCDATETIME()
FROM #std s
JOIN GRAC_New.source_structure_node ch
  ON ch.release_id = @release_id AND ch.node_level = 1 AND ch.node_reference = s.chapter_code;

-- ---------------------------------------------------------------------
-- 6. Source Statements (objective elements) + classification
-- ---------------------------------------------------------------------
INSERT GRAC_New.framework_statement(release_id, structure_node_id, statement_reference, statement_title, statement_text, statement_type, remarks, display_order, status, entered_by, entered_dt)
SELECT @release_id, n.structure_node_id, s.stmt_ref, s.stmt_title, s.stmt_text, N'Objective Element', s.remarks, s.display_order, N'Active', @by, SYSUTCDATETIME()
FROM #stmt s
JOIN GRAC_New.source_structure_node n
  ON n.release_id = @release_id AND n.node_level = 2 AND n.node_reference = s.std_ref;

UPDATE s SET framework_statement_id = fs.framework_statement_id
FROM #stmt s
JOIN GRAC_New.source_structure_node n ON n.release_id = @release_id AND n.node_level = 2 AND n.node_reference = s.std_ref
JOIN GRAC_New.framework_statement fs ON fs.structure_node_id = n.structure_node_id AND fs.statement_reference = s.stmt_ref
                                    AND fs.release_id = @release_id AND fs.entered_by = @by;

IF EXISTS(SELECT 1 FROM #stmt WHERE framework_statement_id IS NULL)
    THROW 58904, '089: some objective elements did not resolve to a new statement.', 1;

INSERT GRAC_New.framework_statement_classification_map(framework_statement_id, statement_classification_id, status, entered_by, entered_dt)
SELECT s.framework_statement_id, sc.statement_classification_id, N'Active', @by, SYSUTCDATETIME()
FROM #stmt s
JOIN GRAC_New.statement_classification sc ON sc.release_id = @release_id AND sc.classification_code = s.classification;

-- ---------------------------------------------------------------------
-- 7. Practices
-- ---------------------------------------------------------------------
INSERT GRAC_New.requirement(requirement_code, requirement_name, requirement_statement, objective, keywords, status, entered_by, entered_dt)
SELECT p.code, p.name, p.statement, p.objective, p.keywords, N'Active', @by, SYSUTCDATETIME()
FROM #prac p;

UPDATE p SET requirement_id = r.requirement_id
FROM #prac p JOIN GRAC_New.requirement r ON r.requirement_code = p.code;

-- ---------------------------------------------------------------------
-- 8. Obligations (master + typed detail)
-- ---------------------------------------------------------------------
DECLARE @max_obligation_before BIGINT = ISNULL((SELECT MAX(obligation_id) FROM GRAC_New.requirement_obligation), 0);

INSERT GRAC_New.requirement_obligation(obligation_name, obligation_text, execution_frequency_id, frequency_type, retention_requirement,
                                       remarks, keywords, obligation_type_id, status_id, status, entered_by, entered_dt)
SELECT o.name, o.obl_text, NULL, NULL, NULL, o.remarks, o.keywords, t.obligation_type_id, @active_status_id, N'Active', @by, SYSUTCDATETIME()
FROM #obl o
JOIN GRAC_New.obligation_type_master t ON t.type_code = o.type_code AND t.status = N'Active';

UPDATE o SET obligation_id = ro.obligation_id
FROM #obl o
JOIN GRAC_New.requirement_obligation ro
  ON ro.obligation_name = o.name AND ro.entered_by = @by AND ro.obligation_id > @max_obligation_before;

IF EXISTS(SELECT 1 FROM #obl WHERE obligation_id IS NULL)
    THROW 58905, '089: some obligations did not resolve to a new row.', 1;

INSERT GRAC_New.obligation_state_rule(obligation_id, attribute, operator, value, unit, tolerance, remarks, status, entered_by)
SELECT o.obligation_id, o.attribute, o.operator, o.state_value, o.unit, o.tolerance, NULL, N'Active', @by
FROM #obl o WHERE o.type_code = N'State';

INSERT GRAC_New.obligation_execution_spec(obligation_id, action, execution_frequency_id, trigger_condition, responsible_party, due_within, remarks, status, entered_by)
SELECT o.obligation_id, o.action, NULL, o.trigger_condition, NULL, NULL, NULL, N'Active', @by
FROM #obl o WHERE o.type_code = N'Execution';

INSERT GRAC_New.obligation_constraint_rule(obligation_id, prohibited_condition, scope, exception_policy, remarks, status, entered_by)
SELECT o.obligation_id, o.prohibited, o.scope, NULL, NULL, N'Active', @by
FROM #obl o WHERE o.type_code = N'Constraint';

-- ---------------------------------------------------------------------
-- 9. Mappings
-- ---------------------------------------------------------------------
-- Obligation -> Statement (Obligation Master > Source Statements)
INSERT GRAC_New.obligation_framework_statement_map(obligation_id, framework_statement_id, status, entered_by)
SELECT o.obligation_id, s.framework_statement_id, N'Active', @by
FROM #som m JOIN #obl o ON o.code = m.obl_code JOIN #stmt s ON s.src_id = m.src_id;

-- Practice -> Statement (Practices - Statement Mapping)
INSERT GRAC_New.framework_statement_requirement_map(framework_statement_id, requirement_id, status, entered_by, entered_dt)
SELECT s.framework_statement_id, p.requirement_id, N'Active', @by, SYSUTCDATETIME()
FROM #psm m JOIN #prac p ON p.code = m.prac_code JOIN #stmt s ON s.src_id = m.src_id;

-- Practice -> Obligation, one matrix row per shared statement (Practices - Obligation Mapping)
INSERT GRAC_New.obligation_requirement_release_map(obligation_id, requirement_id, release_id, framework_statement_id, status, entered_by)
SELECT o.obligation_id, p.requirement_id, @release_id, s.framework_statement_id, N'Active', @by
FROM #pom m JOIN #obl o ON o.code = m.obl_code JOIN #prac p ON p.code = m.prac_code JOIN #stmt s ON s.src_id = m.src_id;

-- ---------------------------------------------------------------------
-- 10. Report
-- ---------------------------------------------------------------------
SELECT 'Release' AS Item, CAST(@release_id AS NVARCHAR(20)) AS Detail
UNION ALL SELECT 'Authority id (new or reused)', CAST(@authority_id AS NVARCHAR(20))
UNION ALL SELECT 'Artifact id (new or reused)', CAST(@artifact_id AS NVARCHAR(20));

SELECT t.Item, t.Loaded, t.Expected, CASE WHEN t.Loaded = t.Expected THEN 'PASS' ELSE 'CHECK' END AS Result
FROM (
          SELECT 'Classifications' AS Item, (SELECT COUNT(*) FROM GRAC_New.statement_classification WHERE release_id = @release_id) AS Loaded, {len(CLASSES)} AS Expected
UNION ALL SELECT 'Structure nodes', (SELECT COUNT(*) FROM GRAC_New.source_structure_node WHERE release_id = @release_id), {counts['chapters'] + counts['standards']}
UNION ALL SELECT 'Statements', (SELECT COUNT(*) FROM GRAC_New.framework_statement WHERE release_id = @release_id), {counts['statements']}
UNION ALL SELECT 'Statement classifications', (SELECT COUNT(*) FROM GRAC_New.framework_statement_classification_map m JOIN #stmt s ON s.framework_statement_id = m.framework_statement_id), {counts['statements']}
UNION ALL SELECT 'Practices', (SELECT COUNT(*) FROM #prac WHERE requirement_id IS NOT NULL), {counts['practices']}
UNION ALL SELECT 'Obligations', (SELECT COUNT(*) FROM GRAC_New.requirement_obligation WHERE entered_by = @by AND obligation_id > @max_obligation_before), {counts['obligations']}
UNION ALL SELECT 'Obligation -> Statement', (SELECT COUNT(*) FROM GRAC_New.obligation_framework_statement_map m JOIN #obl o ON o.obligation_id = m.obligation_id), {counts['som']}
UNION ALL SELECT 'Practice -> Statement', (SELECT COUNT(*) FROM GRAC_New.framework_statement_requirement_map m JOIN #prac p ON p.requirement_id = m.requirement_id), {counts['psm']}
UNION ALL SELECT 'Practice -> Obligation rows', (SELECT COUNT(*) FROM GRAC_New.obligation_requirement_release_map WHERE release_id = @release_id), {counts['pom']}
) t;

SELECT t.type_code AS ObligationType, COUNT(*) AS Loaded
FROM #obl o JOIN GRAC_New.obligation_type_master t ON t.type_code = o.type_code
GROUP BY t.type_code;

IF @commit = 1
BEGIN
    COMMIT;
    PRINT '089: NABH 6th Edition loaded and COMMITTED.';
END
ELSE
BEGIN
    ROLLBACK;
    PRINT '089: PREVIEW only -- everything above was ROLLED BACK. Set @commit = 1 to keep it.';
END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
END CATCH
GO

SET NOEXEC OFF;
GO
"""
    sql = sql.replace("{WARNINGS}", "\n".join("     - " + w for w in warnings) or "     (none)")
    with open(os.path.join(out_dir, "089_nabh_6th_edition_load.sql"), "w", encoding="utf-8-sig", newline="\n") as f:
        f.write(sql)


def write_rollback(out_dir):
    sql = f"""/* =====================================================================
   089_nabh_6th_edition_load_rollback.sql

   Removes everything 089_nabh_6th_edition_load.sql wrote -- every row
   tagged entered_by = '{TAG}' -- in dependency order.

   Authority NABH and Artifact NABH-HOSP are removed only if 089 created
   them (their entered_by is the tag); if they existed before, they stay.

   If anything outside Control Management already points at these rows
   (an organisation subscribed to the release in Practice Management, or
   an obligation edited and re-linked on the screens), the delete fails on
   that foreign key and NOTHING is removed: unsubscribe / clean that up
   first.

   Run as-is (@commit = 0) to preview the counts (rolled back); set
   @commit = 1 to delete.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

DECLARE @commit BIT = 0;
DECLARE @by NVARCHAR(100) = N'{TAG}';

BEGIN TRY
BEGIN TRAN;

DECLARE @r TABLE(step INT, item NVARCHAR(100), deleted INT);

DELETE FROM GRAC_New.obligation_requirement_release_map WHERE entered_by = @by;            INSERT @r VALUES(1, 'Practice -> Obligation rows', @@ROWCOUNT);
DELETE FROM GRAC_New.obligation_framework_statement_map WHERE entered_by = @by;            INSERT @r VALUES(2, 'Obligation -> Statement', @@ROWCOUNT);
DELETE FROM GRAC_New.framework_statement_requirement_map WHERE entered_by = @by;           INSERT @r VALUES(3, 'Practice -> Statement', @@ROWCOUNT);
DELETE FROM GRAC_New.obligation_state_rule WHERE entered_by = @by;                         INSERT @r VALUES(4, 'State rules', @@ROWCOUNT);
DELETE FROM GRAC_New.obligation_execution_spec WHERE entered_by = @by;                     INSERT @r VALUES(5, 'Execution specs', @@ROWCOUNT);
DELETE FROM GRAC_New.obligation_constraint_rule WHERE entered_by = @by;                    INSERT @r VALUES(6, 'Constraint rules', @@ROWCOUNT);
DELETE FROM GRAC_New.requirement_obligation WHERE entered_by = @by;                        INSERT @r VALUES(7, 'Obligations', @@ROWCOUNT);
DELETE FROM GRAC_New.requirement WHERE entered_by = @by;                                   INSERT @r VALUES(8, 'Practices', @@ROWCOUNT);
DELETE FROM GRAC_New.framework_statement_classification_map WHERE entered_by = @by;        INSERT @r VALUES(9, 'Statement classifications', @@ROWCOUNT);
DELETE FROM GRAC_New.framework_statement WHERE entered_by = @by;                           INSERT @r VALUES(10, 'Statements', @@ROWCOUNT);
DELETE FROM GRAC_New.source_structure_node WHERE entered_by = @by AND node_level = 2;      INSERT @r VALUES(11, 'Standard nodes', @@ROWCOUNT);
DELETE FROM GRAC_New.source_structure_node WHERE entered_by = @by;                         INSERT @r VALUES(12, 'Chapter nodes', @@ROWCOUNT);
DELETE FROM GRAC_New.statement_classification WHERE entered_by = @by;                      INSERT @r VALUES(13, 'Classifications', @@ROWCOUNT);
DELETE FROM GRAC_New.release WHERE entered_by = @by;                                       INSERT @r VALUES(14, 'Release', @@ROWCOUNT);
DELETE FROM GRAC_New.artifact WHERE entered_by = @by;                                      INSERT @r VALUES(15, 'Artifact (only if 089 created it)', @@ROWCOUNT);
DELETE FROM GRAC_New.authority WHERE entered_by = @by;                                     INSERT @r VALUES(16, 'Authority (only if 089 created it)', @@ROWCOUNT);

SELECT step, item, deleted FROM @r ORDER BY step;

IF @commit = 1 BEGIN COMMIT; PRINT '089 rollback: COMMITTED.'; END
ELSE BEGIN ROLLBACK; PRINT '089 rollback: PREVIEW only -- nothing deleted. Set @commit = 1 to delete.'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
END CATCH
GO
"""
    with open(os.path.join(out_dir, "089_nabh_6th_edition_load_rollback.sql"), "w", encoding="utf-8-sig", newline="\n") as f:
        f.write(sql)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(2)
    main(sys.argv[1], sys.argv[2])
