-- =====================================================================
-- 061 rollback -- restore release-wide Source Statement reference uniqueness
--
-- Puts UNIQUE(release_id, statement_reference) back and drops the
-- node-scoped index.
--
-- This direction can FAIL on real data.  061 relaxed the rule, so
-- statements may since have been entered that only satisfy the looser one
-- -- two nodes each holding '1.a'.  Section 1 reports those and STOPS
-- before changing anything, rather than letting ALTER TABLE fail with an
-- error that names no rows.  Renumber them, then run again.
--
-- Does NOT restore cm_manage_repository.  It is a CREATE OR ALTER
-- re-emission and this script cannot know which definition preceded it:
--
--     re-run database/060_source_node_sibling_reference.sql
--
-- Run 060 FIRST.  Between the two steps the 061 procedure is still
-- installed, and its node-scoped check is STRICTER than the restored
-- constraint needs -- it rejects a subset of what the constraint rejects,
-- never the wrong thing.  Leaving it in place permanently would be wrong
-- though: it would allow a same-reference statement under a different
-- node that the restored constraint then rejects with the generic 2627
-- message.
--
-- Also revert the C# alongside 060: RegulatoryRepositoryService.cs
-- (the 50025 text), BulkUploadService.cs and SingleFormUploadService.cs
-- (the ambiguity rejection).  None of them is load-bearing for the
-- constraint, but leaving the 061 text on a 060 database tells makers the
-- scope is the node when it is the release.
--
-- Safe to re-run.  ASCII-only.
-- =====================================================================
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID('GRAC_New.framework_statement','U') IS NULL
BEGIN
    PRINT '061 rollback: GRAC_New.framework_statement does not exist. Nothing to do.';
    SET NOEXEC ON;
END
GO

-- ---------------------------------------------------------------------
-- 1. Blocking check -- references that would violate the release-wide rule
-- ---------------------------------------------------------------------
PRINT '--- 061 rollback: statement references used more than once in a release ---';
GO

SELECT
    fs.release_id        AS ReleaseId,
    fs.statement_reference AS StatementReference,
    StatementCount = COUNT(*),
    NodeIds        = STRING_AGG(CONVERT(NVARCHAR(20), fs.structure_node_id), ', ')
                       WITHIN GROUP (ORDER BY fs.structure_node_id),
    StatementIds   = STRING_AGG(CONVERT(NVARCHAR(20), fs.framework_statement_id), ', ')
                       WITHIN GROUP (ORDER BY fs.framework_statement_id)
FROM GRAC_New.framework_statement fs
GROUP BY fs.release_id, fs.statement_reference
HAVING COUNT(*) > 1
ORDER BY StatementCount DESC, ReleaseId, StatementReference;
GO

IF EXISTS (
    SELECT 1 FROM GRAC_New.framework_statement
    GROUP BY release_id, statement_reference
    HAVING COUNT(*) > 1)
BEGIN
    RAISERROR('061 rollback stopped: the statement references listed above are used more than once within a release and cannot satisfy UNIQUE(release_id, statement_reference). Renumber them, then run this script again.', 16, 1);
    SET NOEXEC ON;
END
GO

-- ---------------------------------------------------------------------
-- 2. Swap the uniqueness scope back
-- ---------------------------------------------------------------------
IF NOT EXISTS(SELECT 1 FROM sys.objects
              WHERE name = 'uq_cm_framework_statement' AND type = 'UQ'
                AND parent_object_id = OBJECT_ID('GRAC_New.framework_statement'))
   AND NOT EXISTS(SELECT 1 FROM sys.indexes
                  WHERE name = 'uq_cm_framework_statement'
                    AND object_id = OBJECT_ID('GRAC_New.framework_statement'))
    ALTER TABLE GRAC_New.framework_statement
        ADD CONSTRAINT uq_cm_framework_statement UNIQUE(release_id, statement_reference);
GO

IF EXISTS(SELECT 1 FROM sys.indexes
          WHERE name = 'uq_cm_framework_statement_node'
            AND object_id = OBJECT_ID('GRAC_New.framework_statement'))
    DROP INDEX uq_cm_framework_statement_node ON GRAC_New.framework_statement;
GO

PRINT '061 rollback complete. Statement references are release-wide unique again.';
PRINT '  Re-run 060_source_node_sibling_reference.sql to restore cm_manage_repository,';
PRINT '  and revert the matching C# files, if that has not been done already.';
GO

SET NOEXEC OFF;
GO
