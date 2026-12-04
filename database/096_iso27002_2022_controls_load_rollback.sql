/* =====================================================================
   096_iso27002_2022_controls_load_rollback.sql

   Removes the Source Statements written by 096 (entered_by
   'seed-096-iso27002-controls').  Stops if any of them has since been
   mapped (practice, classification, obligation, control) -- unmap first.
   @commit = 0 previews and rolls back.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @commit BIT = 0;
DECLARE @by NVARCHAR(100) = N'seed-096-iso27002-controls';

IF OBJECT_ID('tempdb..#s') IS NOT NULL DROP TABLE #s;
SELECT framework_statement_id, statement_reference INTO #s
FROM GRAC_New.framework_statement WHERE entered_by = @by;

DECLARE @refs TABLE(table_name SYSNAME, framework_statement_id BIGINT);
DECLARE @sql NVARCHAR(MAX) = N'';
SELECT @sql = STRING_AGG(CAST(N'INSERT @r SELECT N''' + OBJECT_SCHEMA_NAME(fk.parent_object_id) + N'.' + OBJECT_NAME(fk.parent_object_id)
        + N''', c.' + QUOTENAME(COL_NAME(fkc.parent_object_id, fkc.parent_column_id))
        + N' FROM ' + QUOTENAME(OBJECT_SCHEMA_NAME(fk.parent_object_id)) + N'.' + QUOTENAME(OBJECT_NAME(fk.parent_object_id))
        + N' c JOIN #s s ON s.framework_statement_id = c.' + QUOTENAME(COL_NAME(fkc.parent_object_id, fkc.parent_column_id)) + N';' AS NVARCHAR(MAX)), NCHAR(10))
FROM sys.foreign_keys fk
JOIN sys.foreign_key_columns fkc ON fkc.constraint_object_id = fk.object_id
WHERE fk.referenced_object_id = OBJECT_ID(N'GRAC_New.framework_statement');

IF @sql IS NOT NULL AND LEN(@sql) > 0
BEGIN
    SET @sql = N'DECLARE @r TABLE(table_name SYSNAME, framework_statement_id BIGINT);' + NCHAR(10) + @sql
             + NCHAR(10) + N'SELECT * FROM @r;';
    INSERT @refs EXEC sp_executesql @sql;
END

IF EXISTS (SELECT 1 FROM @refs)
BEGIN
    SELECT N'STATEMENT_IS_REFERENCED' AS Problem, r.table_name, r.framework_statement_id, s.statement_reference
    FROM @refs r JOIN #s s ON s.framework_statement_id = r.framework_statement_id;
    THROW 59611, '096 rollback: some statements are referenced. Remove those mappings first. Nothing was deleted.', 1;
END

BEGIN TRY
BEGIN TRANSACTION;
    DELETE f FROM GRAC_New.framework_statement f JOIN #s s ON s.framework_statement_id = f.framework_statement_id;
    SELECT Mode = CASE WHEN @commit = 1 THEN N'DELETED' ELSE N'PREVIEW' END, statements = @@ROWCOUNT;
    IF @commit = 1 COMMIT TRANSACTION; ELSE ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO
