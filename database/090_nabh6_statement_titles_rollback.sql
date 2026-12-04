/* =====================================================================
   090_nabh6_statement_titles_rollback.sql

   Puts back the titles 089 wrote, on rows 090 changed
   (updated_by = 'seed-090-nabh6-titles'):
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
DECLARE @by NVARCHAR(100) = N'seed-090-nabh6-titles';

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
