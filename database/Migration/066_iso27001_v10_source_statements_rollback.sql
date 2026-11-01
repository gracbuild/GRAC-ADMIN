/* =====================================================================
   066_iso27001_v10_source_statements_rollback.sql

   Reverses 066_iso27001_v10_source_statements.sql -- removes the 93
   Annex A source statements that load inserted.

   HOW THE ROWS ARE IDENTIFIED
   ---------------------------
   By framework_statement.remarks, which 066 stamps with

       'Bulk load 066. ISO 27001 Controls V1.0 (1).xlsx, sheet Sheet1, row N.'

   on every row it inserts.  Nothing else writes that prefix, so 052's 93
   statements -- same references, different release -- are never touched,
   and neither is a statement somebody added by hand.

   IT REFUSES TO ORPHAN ANYTHING
   -----------------------------
   Four tables carry a foreign key onto framework_statement_id:

       framework_statement_requirement_map     Practice  -> Statement
       obligation_requirement_release_map      Obligation -> Statement
       obligation_framework_statement_map      Obligation -> Statement (056)
       framework_statement_control_map         Control   -> Statement

   If anything has been mapped onto these 93 statements since the load,
   this script stops and reports the counts instead of deleting.  Clear
   those mappings first, or decide you want to keep the statements.  That
   check is why this rollback is safe to run even after 060-065 have been
   pointed at the same release.

   WHAT IS NOT REVERSED
   --------------------
   statement_classification -- the ANNEX-A classification row 066 may have
   created for the release is left in place.  It is a master row, it is
   harmless when unused, and deleting it would break 052's statements if
   they share the release.

   audit_trace / audit_trace_event / audit_trace_detail -- append-only by
   trigger; the load's history stays readable by design.

   DRY RUN BY DEFAULT -- set @commit_rollback = 1 to actually delete.

   FILE ENCODING : UTF-8 with BOM.
   ===================================================================== */

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

DECLARE @commit_rollback BIT = 0;   -- 0 = dry run (ROLLBACK).  1 = commit.
DECLARE @error NVARCHAR(4000);
DECLARE @n INT, @mapped INT = 0;

IF @commit_rollback = 0
    PRINT N'066 rollback DRY RUN. Nothing will be deleted.';

BEGIN TRY
BEGIN TRANSACTION;

IF OBJECT_ID('tempdb..#doomed') IS NOT NULL DROP TABLE #doomed;

SELECT fs.framework_statement_id, fs.release_id, fs.statement_reference
INTO #doomed
FROM GRAC_New.framework_statement fs
WHERE fs.remarks LIKE N'Bulk load 066. %';

SET @n = (SELECT COUNT(*) FROM #doomed);
PRINT CONCAT(N'  Statements matched by the 066 load stamp: ', @n, N' (loaded: 93).');

-- ---------------------------------------------------------------
-- Refuse while anything still maps onto them.
-- ---------------------------------------------------------------
IF OBJECT_ID('GRAC_New.framework_statement_requirement_map','U') IS NOT NULL
    SET @mapped = @mapped + (SELECT COUNT(*) FROM GRAC_New.framework_statement_requirement_map m
                             JOIN #doomed d ON d.framework_statement_id = m.framework_statement_id);
IF OBJECT_ID('GRAC_New.obligation_requirement_release_map','U') IS NOT NULL
    SET @mapped = @mapped + (SELECT COUNT(*) FROM GRAC_New.obligation_requirement_release_map m
                             JOIN #doomed d ON d.framework_statement_id = m.framework_statement_id);
IF OBJECT_ID('GRAC_New.obligation_framework_statement_map','U') IS NOT NULL
    SET @mapped = @mapped + (SELECT COUNT(*) FROM GRAC_New.obligation_framework_statement_map m
                             JOIN #doomed d ON d.framework_statement_id = m.framework_statement_id);
IF OBJECT_ID('GRAC_New.framework_statement_control_map','U') IS NOT NULL
    SET @mapped = @mapped + (SELECT COUNT(*) FROM GRAC_New.framework_statement_control_map m
                             JOIN #doomed d ON d.framework_statement_id = m.framework_statement_id);

IF @mapped > 0
BEGIN
    SET @error = CONCAT(N'', @mapped, N' mapping row(s) still reference these 93 statements (Practice, Obligation or Control maps). Clear those first -- deleting the statements would break them. Nothing was deleted.');
    THROW 50620, @error, 1;
END

DELETE fs
FROM GRAC_New.framework_statement fs
JOIN #doomed d ON d.framework_statement_id = fs.framework_statement_id;

PRINT CONCAT(N'  Deleted ', @@ROWCOUNT, N' source statements.');

IF @commit_rollback = 1
BEGIN
    COMMIT TRANSACTION;
    PRINT N'066 rollback COMMITTED.';
END
ELSE
BEGIN
    ROLLBACK TRANSACTION;
    PRINT N'066 rollback DRY RUN COMPLETE -- ROLLED BACK, nothing deleted. Set @commit_rollback = 1 to apply.';
END

END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH
GO

-- Verification: expect 0.
SELECT COUNT(*) AS remaining_066_statements
FROM GRAC_New.framework_statement
WHERE remarks LIKE N'Bulk load 066. %';
GO

-- 052's load must be unaffected -- its release should still hold 93.
SELECT release_id, COUNT(*) AS annex_a_statements
FROM GRAC_New.framework_statement
WHERE status = N'Active'
GROUP BY release_id
ORDER BY release_id;
GO
