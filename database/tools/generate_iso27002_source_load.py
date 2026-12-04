"""
generate_iso27002_source_load.py

Reads GRAC_ISO_IEC_27002_2022_Bulk_Upload_Review_v1.1_Mapped.xlsx (bulk-upload
layout, pre-2026-11 template) and writes
    093_iso27002_2022_source_load.sql
    093_iso27002_2022_source_load_rollback.sql

Usage:  python -I generate_iso27002_source_load.py <workbook.xlsx> <output-folder>

Agreed scope (2026-11-20):
  * Authority: the EXISTING 'ISO' authority (the workbook's ISO_IEC row is not used)
  * Artifact ISO_IEC_27002_2022 and Release 2022 (Draft: the template's default;
    the workbook has no releaseStatus column)
  * Source Structure (103 nodes) and Source Statements (362)
  * Practices: matched to an existing Active Practice by its TEXT
    (requirement_statement, whitespace/case-insensitive). Match -> the
    statements are mapped to the existing Practice. No match -> a new Practice
    with the next PR-### code (the workbook codes ISO27002-x.y are not used).
  * Practice -> Statement mappings (283)
  * Obligations, evidence and Practice -> Obligation mappings are NOT loaded.
"""
import sys, os, datetime
import openpyxl

TAG = "seed-093-iso27002"
AUTHORITY_CODE = "ISO"
RELEASE_STATUS = "Draft"


def lit(v):
    if v is None:
        return "NULL"
    if isinstance(v, int):
        return str(v)
    return "N'" + str(v).replace("'", "''") + "'"


def clean(v):
    if v is None:
        return None
    s = str(v).strip()
    return s or None


def rows(wb, name):
    ws = wb[name]
    header = [str(c.value or "").replace(" *", "").strip() for c in ws[2]]
    return [dict(zip(header, r)) for r in ws.iter_rows(min_row=4, values_only=True)
            if any(v not in (None, "") for v in r)]


def values_insert(table, columns, tuples, chunk=500):
    out = []
    for i in range(0, len(tuples), chunk):
        body = ",\n".join("  (" + ", ".join(lit(v) for v in t) + ")" for t in tuples[i:i + chunk])
        out.append(f"INSERT {table}({', '.join(columns)}) VALUES\n{body};")
    return "\n".join(out)


def main(path, out_dir):
    wb = openpyxl.load_workbook(path, data_only=True)
    problems = []

    art = rows(wb, "Artifact")[0]
    rel = rows(wb, "Release")[0]
    art_code, version = clean(art["artifactCode"]), clean(rel["versionNo"])

    nodes = []
    for r in rows(wb, "SourceStructure"):
        nodes.append((clean(r["nodeReference"]), clean(r["parentNodeReference"]), int(r["nodeLevel"]),
                      clean(r["nodeType"]), clean(r["nodeTitle"]), clean(r["description"]),
                      int(r["displayOrder"] or 0)))
    node_refs = {n[0] for n in nodes}
    for n in nodes:
        if n[1] and n[1] not in node_refs:
            problems.append(f"node {n[0]}: parent {n[1]} not in the sheet")
        if n[1] is None and n[2] != 1:
            problems.append(f"node {n[0]}: no parent but level {n[2]}")

    stmts = []
    for r in rows(wb, "SourceStatement"):
        node = clean(r["structureNodeReference"])
        if node not in node_refs:
            problems.append(f"statement {r['statementReference']}: node {node} not in the sheet")
        text = clean(r["statementText"])
        if text and len(text) > 4000:
            problems.append(f"statement {r['statementReference']}: text longer than 4000")
        stmts.append((clean(r["statementReference"]), node, clean(r["statementTitle"]), text,
                      clean(r["statementType"]), clean(r["remarks"]), int(r["displayOrder"] or 0)))
    stmt_refs = {s[0] for s in stmts}
    if len(stmt_refs) != len(stmts):
        problems.append("statementReference values are not unique")

    practices = []
    for r in rows(wb, "Practice"):
        practices.append((clean(r["requirementCode"]), clean(r["requirementName"]), clean(r["requirementStatement"]),
                          clean(r["objective"]), clean(r["keywords"])))
    codes = {p[0] for p in practices}

    psm = []
    for r in rows(wb, "PracticeSourceStatementMapping"):
        code, ref = clean(r["requirementCode"]), clean(r["statementReference"])
        if code not in codes or ref not in stmt_refs:
            problems.append(f"PracticeSourceStatementMapping {code} -> {ref}: unknown id")
        psm.append((code, ref))
    psm = sorted(set(psm))

    if problems:
        print("Workbook problems -- no script written:")
        for p in problems:
            print("  -", p)
        sys.exit(1)

    level1 = [n for n in nodes if n[2] == 1]
    level2 = [n for n in nodes if n[2] == 2]
    if len(level1) + len(level2) != len(nodes):
        print("Only two structure levels are supported by this generator.")
        sys.exit(1)

    today = datetime.date.today().isoformat()
    norm = lambda x: (f"LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE({x}, NCHAR(13), N' '), NCHAR(10), N' '), "
                      f"NCHAR(9), N' '), N'    ', N' '), N'  ', N' '), N'  ', N' ')))")

    sql = f"""/* =====================================================================
   093_iso27002_2022_source_load.sql

   Loads ISO/IEC 27002:2022 as a source artifact under the EXISTING
   Authority 'ISO'.

   GENERATED {today} by database/tools/generate_iso27002_source_load.py from
   GRAC_ISO_IEC_27002_2022_Bulk_Upload_Review_v1.1_Mapped.xlsx.
   Edit the workbook and regenerate rather than editing this file.

   WHAT IT LOADS
   -------------
     Artifact   {art_code}   (stops if it already has a release {version})
     Release    {version}, status @release_status (default {RELEASE_STATUS})
     Source Structure   {len(nodes)} nodes: {len(level1)} level 1 (clauses 5-8, Annex A, Annex B),
                        {len(level2)} level 2 (93 controls + Annex sections)
     Source Statements  {len(stmts)} (control statement, purpose, guidance
                        summary, other information)
     Practices          {len(practices)} in the workbook. Each one is matched to an
                        existing Active Practice by its TEXT (requirement_statement,
                        ignoring case, line breaks and repeated spaces):
                          match    -> statements are mapped to the existing Practice
                          no match -> a new Practice, next PR-### code
                        The workbook codes (ISO27002-5.1 ...) are not used.
     Practice -> Statement mappings  {len(psm)}

   NOT LOADED (agreed): the workbook's provisional obligations, obligation
   evidence and Practice -> Obligation mappings. The workbook's own
   Authority row (ISO_IEC) is not used.

   Rows are written directly as Active (no maker-checker), entered_by
   '{TAG}' -- the rollback keys on that tag.

   HOW TO RUN
   ----------
     1. Backup. Run as-is (@commit = 0): everything is inserted inside a
        transaction, the counts and the Practice match list are shown, and
        it is ROLLED BACK.
     2. Read the "Practice matching" grid. Set @commit = 1 and run again.
   UTF-8 with BOM. SSMS, or
       sqlcmd -S <server> -d <database> -f 65001 -i 093_iso27002_2022_source_load.sql

   Rollback: 093_iso27002_2022_source_load_rollback.sql
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

DECLARE @commit         BIT          = 0;            -- 0 = preview (rolled back), 1 = keep
DECLARE @release_status NVARCHAR(30) = N'{RELEASE_STATUS}';     -- Draft or Active

DECLARE @by        NVARCHAR(100) = N'{TAG}';
DECLARE @auth_code NVARCHAR(80)  = N'{AUTHORITY_CODE}';
DECLARE @art_code  NVARCHAR(100) = {lit(art_code)};
DECLARE @version   NVARCHAR(80)  = {lit(version)};

IF @release_status NOT IN (N'Draft', N'Active')
    THROW 59201, '093: @release_status must be Draft or Active.', 1;

DECLARE @authority_id BIGINT = (SELECT TOP 1 authority_id FROM GRAC_New.authority
                                WHERE authority_code = @auth_code AND status = N'Active' ORDER BY authority_id);
IF @authority_id IS NULL
    THROW 59202, '093: Authority ISO not found (Active). Nothing was written.', 1;

IF EXISTS (SELECT 1 FROM GRAC_New.release r JOIN GRAC_New.artifact a ON a.artifact_id = r.artifact_id
           WHERE a.artifact_code = @art_code AND r.version_no = @version)
    THROW 59203, '093: release ISO_IEC_27002_2022 / 2022 already exists. Run the rollback first to reload it.', 1;

-- ---------------------------------------------------------------------
-- 1. Stage the workbook
-- ---------------------------------------------------------------------
IF OBJECT_ID('tempdb..#node') IS NOT NULL DROP TABLE #node;
IF OBJECT_ID('tempdb..#stmt') IS NOT NULL DROP TABLE #stmt;
IF OBJECT_ID('tempdb..#prac') IS NOT NULL DROP TABLE #prac;
IF OBJECT_ID('tempdb..#psm')  IS NOT NULL DROP TABLE #psm;

CREATE TABLE #node(node_ref NVARCHAR(160) PRIMARY KEY, parent_ref NVARCHAR(160), node_level INT, node_type NVARCHAR(100),
                   node_title NVARCHAR(500), description NVARCHAR(MAX), display_order INT);
CREATE TABLE #stmt(stmt_ref NVARCHAR(160) PRIMARY KEY, node_ref NVARCHAR(160), stmt_title NVARCHAR(500), stmt_text NVARCHAR(MAX),
                   stmt_type NVARCHAR(100), remarks NVARCHAR(MAX), display_order INT, framework_statement_id BIGINT NULL);
CREATE TABLE #prac(wb_code NVARCHAR(100) PRIMARY KEY, name NVARCHAR(300), statement NVARCHAR(MAX), objective NVARCHAR(MAX),
                   keywords NVARCHAR(MAX), norm_text NVARCHAR(MAX) NULL, matched_requirement_id BIGINT NULL,
                   match_count INT NULL, new_code NVARCHAR(100) NULL, requirement_id BIGINT NULL);
CREATE TABLE #psm(wb_code NVARCHAR(100), stmt_ref NVARCHAR(160), PRIMARY KEY(wb_code, stmt_ref));

{values_insert('#node', ['node_ref', 'parent_ref', 'node_level', 'node_type', 'node_title', 'description', 'display_order'], nodes)}
{values_insert('#stmt', ['stmt_ref', 'node_ref', 'stmt_title', 'stmt_text', 'stmt_type', 'remarks', 'display_order'], stmts)}
{values_insert('#prac', ['wb_code', 'name', 'statement', 'objective', 'keywords'], practices)}
{values_insert('#psm', ['wb_code', 'stmt_ref'], psm)}

-- ---------------------------------------------------------------------
-- 2. Practice matching by text (read only)
-- ---------------------------------------------------------------------
UPDATE #prac SET norm_text = {norm('statement')};

UPDATE p SET matched_requirement_id = m.requirement_id, match_count = m.cnt
FROM #prac p
CROSS APPLY (SELECT MIN(r.requirement_id) AS requirement_id, COUNT(*) AS cnt
             FROM GRAC_New.requirement r
             WHERE r.status = N'Active'
               AND {norm('r.requirement_statement')} = p.norm_text) m
WHERE m.cnt > 0;

BEGIN TRY
BEGIN TRAN;

-- ---------------------------------------------------------------------
-- 3. Artifact (reused if the code exists) and Release
-- ---------------------------------------------------------------------
DECLARE @artifact_id BIGINT = (SELECT TOP 1 artifact_id FROM GRAC_New.artifact WHERE artifact_code = @art_code
                               ORDER BY CASE WHEN status = N'Active' THEN 0 ELSE 1 END, artifact_id);
IF @artifact_id IS NULL
BEGIN
    INSERT GRAC_New.artifact(authority_id, artifact_name, artifact_code, description, artifact_category, industry, jurisdiction, status, entered_by, entered_dt)
    VALUES(@authority_id, {lit(clean(art['artifactName']))}, @art_code, {lit(clean(art['description']))},
           {lit(clean(art['artifactCategory']))}, {lit(clean(art['industry']))}, {lit(clean(art['jurisdiction']))}, N'Active', @by, SYSUTCDATETIME());
    SET @artifact_id = SCOPE_IDENTITY();
END

INSERT GRAC_New.release(artifact_id, version_no, effective_dt, end_dt, release_notes, status, entered_by, entered_dt)
VALUES(@artifact_id, @version, {lit(clean(rel['effectiveDate']))}, {lit(clean(rel['endDate']))}, {lit(clean(rel['releaseNotes']))},
       @release_status, @by, SYSUTCDATETIME());
DECLARE @release_id BIGINT = SCOPE_IDENTITY();

-- ---------------------------------------------------------------------
-- 4. Source Structure: level 1, then level 2 under it
-- ---------------------------------------------------------------------
INSERT GRAC_New.source_structure_node(release_id, parent_node_id, node_level, node_type, node_reference, node_title, description, display_order, status, entered_by, entered_dt)
SELECT @release_id, NULL, 1, n.node_type, n.node_ref, n.node_title, n.description, n.display_order, N'Active', @by, SYSUTCDATETIME()
FROM #node n WHERE n.node_level = 1;

INSERT GRAC_New.source_structure_node(release_id, parent_node_id, node_level, node_type, node_reference, node_title, description, display_order, status, entered_by, entered_dt)
SELECT @release_id, p.structure_node_id, 2, n.node_type, n.node_ref, n.node_title, n.description, n.display_order, N'Active', @by, SYSUTCDATETIME()
FROM #node n
JOIN GRAC_New.source_structure_node p ON p.release_id = @release_id AND p.node_level = 1 AND p.node_reference = n.parent_ref
WHERE n.node_level = 2;

IF (SELECT COUNT(*) FROM GRAC_New.source_structure_node WHERE release_id = @release_id) <> {len(nodes)}
    THROW 59204, '093: not every structure node was created.', 1;

-- ---------------------------------------------------------------------
-- 5. Source Statements
-- ---------------------------------------------------------------------
INSERT GRAC_New.framework_statement(release_id, structure_node_id, statement_reference, statement_title, statement_text, statement_type, remarks, display_order, status, entered_by, entered_dt)
SELECT @release_id, n.structure_node_id, s.stmt_ref, s.stmt_title, s.stmt_text, s.stmt_type, s.remarks, s.display_order, N'Active', @by, SYSUTCDATETIME()
FROM #stmt s
JOIN GRAC_New.source_structure_node n ON n.release_id = @release_id AND n.node_reference = s.node_ref;

UPDATE s SET framework_statement_id = fs.framework_statement_id
FROM #stmt s
JOIN GRAC_New.source_structure_node n ON n.release_id = @release_id AND n.node_reference = s.node_ref
JOIN GRAC_New.framework_statement fs ON fs.structure_node_id = n.structure_node_id AND fs.statement_reference = s.stmt_ref
                                    AND fs.release_id = @release_id AND fs.entered_by = @by;
IF EXISTS (SELECT 1 FROM #stmt WHERE framework_statement_id IS NULL)
    THROW 59205, '093: some statements did not resolve to a new row.', 1;

-- ---------------------------------------------------------------------
-- 6. Practices: reuse the text match, otherwise insert with the next PR-###
--    (same generator as 050, under UPDLOCK + HOLDLOCK)
-- ---------------------------------------------------------------------
UPDATE #prac SET requirement_id = matched_requirement_id WHERE matched_requirement_id IS NOT NULL;

DECLARE @next INT = (SELECT ISNULL(MAX(CASE WHEN requirement_code LIKE 'PR-[0-9]%'
                                           THEN TRY_CONVERT(INT, SUBSTRING(requirement_code, 4, 50)) END), 0)
                     FROM GRAC_New.requirement WITH (UPDLOCK, HOLDLOCK));
;WITH n AS (SELECT wb_code, ROW_NUMBER() OVER (ORDER BY wb_code) AS rn FROM #prac WHERE requirement_id IS NULL)
UPDATE p SET new_code = N'PR-' + FORMAT(@next + n.rn, '000')
FROM #prac p JOIN n ON n.wb_code = p.wb_code;

IF EXISTS (SELECT 1 FROM #prac p JOIN GRAC_New.requirement r ON r.requirement_code = p.new_code)
    THROW 59206, '093: a generated Practice code is already in use. Nothing was written.', 1;

INSERT GRAC_New.requirement(requirement_code, requirement_name, requirement_statement, objective, keywords, status, entered_by, entered_dt)
SELECT p.new_code, p.name, p.statement, p.objective, p.keywords, N'Active', @by, SYSUTCDATETIME()
FROM #prac p WHERE p.requirement_id IS NULL;

UPDATE p SET requirement_id = r.requirement_id
FROM #prac p JOIN GRAC_New.requirement r ON r.requirement_code = p.new_code
WHERE p.requirement_id IS NULL;
IF EXISTS (SELECT 1 FROM #prac WHERE requirement_id IS NULL)
    THROW 59207, '093: some Practices did not resolve.', 1;

-- ---------------------------------------------------------------------
-- 7. Practice -> Statement (Practices - Statement Mapping)
-- ---------------------------------------------------------------------
INSERT GRAC_New.framework_statement_requirement_map(framework_statement_id, requirement_id, status, entered_by, entered_dt)
SELECT DISTINCT s.framework_statement_id, p.requirement_id, N'Active', @by, SYSUTCDATETIME()
FROM #psm m JOIN #prac p ON p.wb_code = m.wb_code JOIN #stmt s ON s.stmt_ref = m.stmt_ref;

-- ---------------------------------------------------------------------
-- 8. Report
-- ---------------------------------------------------------------------
SELECT t.Item, t.Loaded, t.Expected, CASE WHEN t.Loaded = t.Expected THEN 'PASS' ELSE 'CHECK' END AS Result
FROM (
          SELECT 'Structure nodes' AS Item, (SELECT COUNT(*) FROM GRAC_New.source_structure_node WHERE release_id = @release_id) AS Loaded, {len(nodes)} AS Expected
UNION ALL SELECT 'Statements', (SELECT COUNT(*) FROM GRAC_New.framework_statement WHERE release_id = @release_id), {len(stmts)}
UNION ALL SELECT 'Practices (matched + new)', (SELECT COUNT(*) FROM #prac WHERE requirement_id IS NOT NULL), {len(practices)}
UNION ALL SELECT 'Practice -> Statement', (SELECT COUNT(*) FROM GRAC_New.framework_statement_requirement_map m JOIN #stmt s ON s.framework_statement_id = m.framework_statement_id), {len(psm)}
) t;

SELECT CASE WHEN matched_requirement_id IS NOT NULL THEN 'Matched existing (by text)' ELSE 'Inserted new' END AS Practices, COUNT(*) AS [Count]
FROM #prac GROUP BY CASE WHEN matched_requirement_id IS NOT NULL THEN 'Matched existing (by text)' ELSE 'Inserted new' END;

SELECT p.wb_code AS WorkbookCode, p.name AS WorkbookName,
       CASE WHEN p.matched_requirement_id IS NOT NULL THEN 'Matched' ELSE 'New' END AS Result,
       r.requirement_code AS PracticeCode, r.requirement_name AS PracticeName,
       CASE WHEN p.match_count > 1 THEN CONCAT(p.match_count, ' Practices have this text; the lowest id was used') END AS Note
FROM #prac p JOIN GRAC_New.requirement r ON r.requirement_id = p.requirement_id
ORDER BY CASE WHEN p.matched_requirement_id IS NOT NULL THEN 0 ELSE 1 END, p.wb_code;

IF @commit = 1 BEGIN COMMIT; PRINT '093: ISO/IEC 27002:2022 loaded and COMMITTED.'; END
ELSE BEGIN ROLLBACK; PRINT '093: PREVIEW only -- rolled back. Set @commit = 1 to keep it.'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
END CATCH
GO
"""

    rollback = f"""/* =====================================================================
   093_iso27002_2022_source_load_rollback.sql

   Removes what 093 wrote (entered_by = '{TAG}'):
     Practice -> Statement mappings (including those it added to EXISTING
     Practices -- the existing Practices themselves stay), the Practices it
     created, the statements, the structure, the release, and the artifact
     if 093 created it. Authority ISO is never touched.

   Practice Management keeps its own copy of a subscribed release with no
   foreign key back to GRAC_New, so deleting here would orphan that copy.
   Step 0 checks grac_practice first and STOPS (nothing deleted) if any
   organisation is subscribed to / has copied this release or its new
   Practices.

   Run as-is (@commit = 0) to preview; set @commit = 1 to delete.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

DECLARE @commit BIT = 0;
DECLARE @by NVARCHAR(100) = N'{TAG}';

DECLARE @release_id BIGINT = (SELECT TOP 1 release_id FROM GRAC_New.release WHERE entered_by = @by);
IF @release_id IS NULL
BEGIN
    PRINT '093 rollback: no release tagged ' + @by + ' -- nothing to roll back.';
    RETURN;
END

-- 0. Practice Management guard (read only)
DECLARE @pm TABLE(item NVARCHAR(200), row_count INT);
DECLARE @checks TABLE(tbl SYSNAME, col SYSNAME, ref NVARCHAR(20));
INSERT @checks VALUES
 (N'repository_subscription',                 N'release_id',                N'release'),
 (N'repository_subscription_request',         N'release_id',                N'release'),
 (N'organization_framework_statements',       N'release_id',                N'release'),
 (N'organization_statement_practice_mapping', N'release_id',                N'release'),
 (N'organization_statement_structure_node',   N'release_id',                N'release'),
 (N'organization_requirement',                N'repository_requirement_id', N'practice');
DECLARE @tbl SYSNAME, @col SYSNAME, @ref NVARCHAR(20), @sql NVARCHAR(MAX), @n INT;
DECLARE c CURSOR LOCAL FAST_FORWARD FOR SELECT tbl, col, ref FROM @checks;
OPEN c; FETCH NEXT FROM c INTO @tbl, @col, @ref;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF OBJECT_ID(N'grac_practice.' + QUOTENAME(@tbl), N'U') IS NOT NULL
       AND COL_LENGTH(N'grac_practice.' + @tbl, @col) IS NOT NULL
    BEGIN
        SET @sql = N'SELECT @n = COUNT(*) FROM grac_practice.' + QUOTENAME(@tbl) + N' WHERE ' + QUOTENAME(@col)
                 + CASE @ref WHEN N'release' THEN N' = @rel'
                             ELSE N' IN (SELECT requirement_id FROM GRAC_New.requirement WHERE entered_by = @by)' END;
        EXEC sp_executesql @sql, N'@n INT OUTPUT, @rel BIGINT, @by NVARCHAR(100)', @n = @n OUTPUT, @rel = @release_id, @by = @by;
        IF @n > 0 INSERT @pm VALUES(N'grac_practice.' + @tbl, @n);
    END
    FETCH NEXT FROM c INTO @tbl, @col, @ref;
END
CLOSE c; DEALLOCATE c;
IF EXISTS (SELECT 1 FROM @pm)
BEGIN
    SELECT item AS PracticeManagementTable, row_count AS RowsReferringToISO27002 FROM @pm ORDER BY item;
    THROW 59211, '093 rollback: Practice Management still uses this release (see grid). Nothing was deleted.', 1;
END

BEGIN TRY
BEGIN TRAN;
DECLARE @r TABLE(step INT, item NVARCHAR(100), deleted INT);
DELETE FROM GRAC_New.framework_statement_requirement_map WHERE entered_by = @by;      INSERT @r VALUES(1, 'Practice -> Statement', @@ROWCOUNT);
DELETE FROM GRAC_New.requirement WHERE entered_by = @by;                              INSERT @r VALUES(2, 'Practices created by 093', @@ROWCOUNT);
DELETE FROM GRAC_New.framework_statement WHERE entered_by = @by;                      INSERT @r VALUES(3, 'Statements', @@ROWCOUNT);
DELETE FROM GRAC_New.source_structure_node WHERE entered_by = @by AND node_level = 2; INSERT @r VALUES(4, 'Level 2 nodes', @@ROWCOUNT);
DELETE FROM GRAC_New.source_structure_node WHERE entered_by = @by;                    INSERT @r VALUES(5, 'Level 1 nodes', @@ROWCOUNT);
DELETE FROM GRAC_New.release WHERE entered_by = @by;                                  INSERT @r VALUES(6, 'Release', @@ROWCOUNT);
DELETE FROM GRAC_New.artifact WHERE entered_by = @by;                                 INSERT @r VALUES(7, 'Artifact (only if 093 created it)', @@ROWCOUNT);
SELECT step, item, deleted FROM @r ORDER BY step;
IF @commit = 1 BEGIN COMMIT; PRINT '093 rollback: COMMITTED.'; END
ELSE BEGIN ROLLBACK; PRINT '093 rollback: PREVIEW only -- nothing deleted.'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
END CATCH
GO
"""
    for name, text in [("093_iso27002_2022_source_load.sql", sql), ("093_iso27002_2022_source_load_rollback.sql", rollback)]:
        with open(os.path.join(out_dir, name), "w", encoding="utf-8-sig", newline="\n") as f:
            f.write(text)
    print(f"written: nodes {len(nodes)} ({len(level1)}+{len(level2)}), statements {len(stmts)}, practices {len(practices)}, practice-statement {len(psm)}")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(2)
    main(sys.argv[1], sys.argv[2])
