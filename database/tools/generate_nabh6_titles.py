"""
generate_nabh6_titles.py

Reads statement titles from GRAC_NABH6_Full_Import_Workbook_v36_DRAFT.xlsx
(SourceStatement sheet, bulk-upload layout) and writes
    090_nabh6_statement_titles.sql
    090_nabh6_statement_titles_rollback.sql

Usage:  python -I generate_nabh6_titles.py <v36 workbook.xlsx> <output-folder>

Only titles change:
  * Objective Element rows -> framework_statement.statement_title
      matched on the NABH 6th Edition release + statement_reference
      (NABH6-AAC1-OE-A -> AAC.1.a, the reference 089 loaded)
  * Standard rows          -> source_structure_node.node_title (level 2)
      the full standard sentence stays in the node description
Text, classification, practices, obligations and mappings are untouched.
"""
import sys, os, re, datetime
import openpyxl

TAG = "seed-090-nabh6-titles"


def lit(v):
    return "NULL" if v is None else "N'" + str(v).replace("'", "''") + "'"


def main(path, out_dir):
    wb = openpyxl.load_workbook(path, data_only=True)
    ws = wb["SourceStatement"]
    header = [str(c.value or "").replace(" *", "").strip() for c in ws[2]]
    stmt, std, problems = [], [], []
    for r in ws.iter_rows(min_row=4, values_only=True):
        if not any(v not in (None, "") for v in r):
            continue
        row = dict(zip(header, r))
        sid = str(row["statementReference"]).strip()
        title = str(row["statementTitle"] or "").strip()
        if not title:
            problems.append(f"{sid}: no statementTitle")
            continue
        if len(title) > 500:
            problems.append(f"{sid}: title longer than 500 characters")
        m = re.fullmatch(r"NABH6-([A-Z]+)(\d+)-OE-([A-Z]+)", sid)
        if m:
            stmt.append((f"{m.group(1)}.{m.group(2)}", f"{m.group(1)}.{m.group(2)}.{m.group(3).lower()}", title))
            continue
        m = re.fullmatch(r"NABH6-([A-Z]+)(\d+)", sid)
        if m:
            std.append((f"{m.group(1)}.{m.group(2)}", title))
            continue
        problems.append(f"{sid}: not a recognised NABH id")
    if problems:
        print("Workbook problems -- no script written:")
        for p in problems:
            print("  -", p)
        sys.exit(1)

    def values(rows):
        return ",\n".join("  (" + ", ".join(lit(v) for v in t) + ")" for t in rows)

    today = datetime.date.today().isoformat()
    sql = f"""/* =====================================================================
   090_nabh6_statement_titles.sql

   Applies the short titles from GRAC_NABH6_Full_Import_Workbook_v36_DRAFT.xlsx
   to the NABH 6th Edition content loaded by 089:

     {len(stmt)} objective elements  framework_statement.statement_title
                              (was 'AAC.1 (a)'; now e.g. 'Define Healthcare
                              Services in Line with Community Needs')
     {len(std)} standards           source_structure_node.node_title (level 2)
                              (was the full standard sentence; now the short
                              title. The sentence stays in the description.)
     IPC.6 has no title in the workbook and is left as it is.

   Nothing else changes: statement text, classification, practices,
   obligations and mappings are untouched.

   GENERATED {today} by database/tools/generate_nabh6_titles.py.

   SUBSCRIBED ORGANISATIONS
   ------------------------
   Practice Management keeps its own copy of subscribed statements. These
   title edits reach it the same way a screen edit would -- through
   repository change detection and approval -- not directly.

   HOW TO RUN
   ----------
   Backup first. Run as-is (@commit = 0): the updates run inside a
   transaction, the counts are shown, and it is ROLLED BACK. Then set
   @commit = 1 and run again.
   UTF-8 with BOM (curly apostrophes in the titles); SSMS, or
       sqlcmd -S <server> -d <database> -f 65001 -i 090_nabh6_statement_titles.sql

   Re-runnable: rows already carrying the new title are not touched.
   Rollback: 090_nabh6_statement_titles_rollback.sql
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

DECLARE @commit BIT = 0;   -- 0 = preview (rolled back), 1 = keep
DECLARE @by NVARCHAR(100) = N'{TAG}';

DECLARE @release_id BIGINT = (
    SELECT r.release_id FROM GRAC_New.release r JOIN GRAC_New.artifact a ON a.artifact_id = r.artifact_id
    WHERE a.artifact_code = N'NABH-HOSP' AND r.version_no = N'6th Edition');
IF @release_id IS NULL
    THROW 59001, '090: release NABH-HOSP / 6th Edition not found. Run 089 first.', 1;

IF OBJECT_ID('tempdb..#t_stmt') IS NOT NULL DROP TABLE #t_stmt;
IF OBJECT_ID('tempdb..#t_std')  IS NOT NULL DROP TABLE #t_std;
CREATE TABLE #t_stmt(std_ref NVARCHAR(40), stmt_ref NVARCHAR(160), title NVARCHAR(500), PRIMARY KEY(std_ref, stmt_ref));
CREATE TABLE #t_std(std_ref NVARCHAR(40) PRIMARY KEY, title NVARCHAR(500));

INSERT #t_stmt(std_ref, stmt_ref, title) VALUES
{values(stmt)};

INSERT #t_std(std_ref, title) VALUES
{values(std)};

-- Every title must find its record, or nothing is changed.
DECLARE @missing NVARCHAR(2000) = STUFF((
    SELECT TOP 20 N', ' + t.stmt_ref FROM #t_stmt t
    WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement fs
                     JOIN GRAC_New.source_structure_node n ON n.structure_node_id = fs.structure_node_id
                     WHERE fs.release_id = @release_id AND n.node_reference = t.std_ref AND fs.statement_reference = t.stmt_ref)
    ORDER BY t.stmt_ref FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(2000)'), 1, 2, N'');
IF @missing IS NOT NULL
BEGIN DECLARE @m1 NVARCHAR(2048) = LEFT(N'090: statements not found in the NABH release: ' + @missing, 2000); THROW 59002, @m1, 1; END

SET @missing = STUFF((
    SELECT TOP 20 N', ' + t.std_ref FROM #t_std t
    WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.source_structure_node n
                     WHERE n.release_id = @release_id AND n.node_level = 2 AND n.node_reference = t.std_ref)
    ORDER BY t.std_ref FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(2000)'), 1, 2, N'');
IF @missing IS NOT NULL
BEGIN DECLARE @m2 NVARCHAR(2048) = LEFT(N'090: standards not found in the NABH release: ' + @missing, 2000); THROW 59003, @m2, 1; END

BEGIN TRY
BEGIN TRAN;

UPDATE fs SET statement_title = t.title, updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.framework_statement fs
JOIN GRAC_New.source_structure_node n ON n.structure_node_id = fs.structure_node_id
JOIN #t_stmt t ON t.std_ref = n.node_reference AND t.stmt_ref = fs.statement_reference
WHERE fs.release_id = @release_id
  AND ISNULL(fs.statement_title, N'') <> t.title COLLATE Latin1_General_BIN2;
DECLARE @n_stmt INT = @@ROWCOUNT;

UPDATE n SET node_title = t.title,
             description = COALESCE(n.description, n.node_title),
             updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.source_structure_node n
JOIN #t_std t ON t.std_ref = n.node_reference
WHERE n.release_id = @release_id AND n.node_level = 2
  AND ISNULL(n.node_title, N'') <> t.title COLLATE Latin1_General_BIN2;
DECLARE @n_std INT = @@ROWCOUNT;

SELECT 'Statement titles updated' AS Item, @n_stmt AS Updated, {len(stmt)} AS InWorkbook
UNION ALL SELECT 'Standard titles updated', @n_std, {len(std)};

IF @commit = 1 BEGIN COMMIT; PRINT '090: titles COMMITTED.'; END
ELSE BEGIN ROLLBACK; PRINT '090: PREVIEW only -- rolled back. Set @commit = 1 to keep.'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
END CATCH
GO
"""
    rollback = f"""/* =====================================================================
   090_nabh6_statement_titles_rollback.sql

   Puts back the titles 089 wrote, on rows 090 changed
   (updated_by = '{TAG}'):
     statement  -> '<standard> (<letter>)', e.g. 'AAC.1 (a)'
     standard   -> the standard sentence (held in the node description)
   Like 090 itself, subscribed organisations receive this through
   repository change approval.

   Run as-is (@commit = 0) to preview; set @commit = 1 to keep.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

DECLARE @commit BIT = 0;
DECLARE @by NVARCHAR(100) = N'{TAG}';

BEGIN TRY
BEGIN TRAN;

UPDATE fs SET statement_title = n.node_reference + N' (' + RIGHT(fs.statement_reference, CHARINDEX(N'.', REVERSE(fs.statement_reference)) - 1) + N')',
              updated_by = @by + N'-rollback', updated_dt = SYSUTCDATETIME()
FROM GRAC_New.framework_statement fs
JOIN GRAC_New.source_structure_node n ON n.structure_node_id = fs.structure_node_id
WHERE fs.updated_by = @by;
DECLARE @n_stmt INT = @@ROWCOUNT;

UPDATE GRAC_New.source_structure_node
   SET node_title = LEFT(description, 500), updated_by = @by + N'-rollback', updated_dt = SYSUTCDATETIME()
 WHERE updated_by = @by AND node_level = 2 AND description IS NOT NULL;
DECLARE @n_std INT = @@ROWCOUNT;

SELECT 'Statement titles restored' AS Item, @n_stmt AS Restored
UNION ALL SELECT 'Standard titles restored', @n_std;

IF @commit = 1 BEGIN COMMIT; PRINT '090 rollback: COMMITTED.'; END
ELSE BEGIN ROLLBACK; PRINT '090 rollback: PREVIEW only -- rolled back.'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
END CATCH
GO
"""
    for name, text in [("090_nabh6_statement_titles.sql", sql), ("090_nabh6_statement_titles_rollback.sql", rollback)]:
        with open(os.path.join(out_dir, name), "w", encoding="utf-8-sig", newline="\n") as f:
            f.write(text)
    print(f"written: {len(stmt)} statement titles, {len(std)} standard titles")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print(__doc__)
        sys.exit(2)
    main(sys.argv[1], sys.argv[2])
