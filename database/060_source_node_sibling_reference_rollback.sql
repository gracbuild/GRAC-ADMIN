-- =====================================================================
-- 060 rollback -- restore release-wide Source Structure reference uniqueness
--
-- Puts UNIQUE(release_id, node_reference) back and drops the sibling-scoped
-- index.
--
-- Unlike 060 itself, this direction can FAIL on real data.  060 relaxed the
-- rule, so nodes may since have been entered that only satisfy the looser
-- one -- two parents each holding a child called '1.1'.  Re-tightening
-- would reject them.
--
-- Section 1 therefore reports the conflicts and STOPS before changing
-- anything, rather than letting ALTER TABLE fail with a constraint error
-- that names no rows.  Resolve them by renumbering, then run again.
--
-- Does NOT restore cm_manage_repository.  It is a CREATE OR ALTER
-- re-emission and this script cannot know which definition preceded it, so
-- that is a deliberate second step:
--
--     re-run database/056_obligation_source_statement_map.sql
--
-- Order matters.  Run 056 FIRST: the 060 version of the branch throws
-- 50132 / 50133 for a sibling clash, which is a stricter test than the
-- restored constraint needs but never a wrong one, so the window between
-- the two steps is safe in that direction.  Leaving the 060 procedure in
-- place permanently is also harmless -- it would simply keep rejecting
-- sibling duplicates that the release-wide constraint would reject anyway.
--
-- Safe to re-run.  ASCII-only.
-- =====================================================================
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID('GRAC_New.source_structure_node','U') IS NULL
BEGIN
    PRINT '060 rollback: GRAC_New.source_structure_node does not exist. Nothing to do.';
    SET NOEXEC ON;
END
GO

-- ---------------------------------------------------------------------
-- 1. Blocking check -- references that would violate the release-wide rule
-- ---------------------------------------------------------------------
PRINT '--- 060 rollback: references used more than once in a release ---';
GO

SELECT
    n.release_id      AS ReleaseId,
    n.node_reference  AS NodeReference,
    NodeCount         = COUNT(*),
    NodeIds           = STRING_AGG(CONVERT(NVARCHAR(20), n.structure_node_id), ', ')
                          WITHIN GROUP (ORDER BY n.structure_node_id)
FROM GRAC_New.source_structure_node n
GROUP BY n.release_id, n.node_reference
HAVING COUNT(*) > 1
ORDER BY NodeCount DESC, ReleaseId, NodeReference;
GO

IF EXISTS (
    SELECT 1 FROM GRAC_New.source_structure_node
    GROUP BY release_id, node_reference
    HAVING COUNT(*) > 1)
BEGIN
    RAISERROR('060 rollback stopped: the references listed above are used more than once within a release and cannot satisfy UNIQUE(release_id, node_reference). Renumber them, then run this script again.', 16, 1);
    SET NOEXEC ON;
END
GO

-- ---------------------------------------------------------------------
-- 2. Swap the uniqueness scope back
--
-- Old constraint first this time, for the same reason 060 did it the other
-- way round: the table is never left unprotected between the two steps.
-- ---------------------------------------------------------------------
IF NOT EXISTS(SELECT 1 FROM sys.objects
              WHERE name = 'uq_cm_source_node' AND type = 'UQ'
                AND parent_object_id = OBJECT_ID('GRAC_New.source_structure_node'))
   AND NOT EXISTS(SELECT 1 FROM sys.indexes
                  WHERE name = 'uq_cm_source_node'
                    AND object_id = OBJECT_ID('GRAC_New.source_structure_node'))
    ALTER TABLE GRAC_New.source_structure_node
        ADD CONSTRAINT uq_cm_source_node UNIQUE(release_id, node_reference);
GO

IF EXISTS(SELECT 1 FROM sys.indexes
          WHERE name = 'uq_cm_source_node_sibling'
            AND object_id = OBJECT_ID('GRAC_New.source_structure_node'))
    DROP INDEX uq_cm_source_node_sibling ON GRAC_New.source_structure_node;
GO

PRINT '060 rollback complete. Source Structure references are release-wide unique again.';
PRINT '  Re-run 056_obligation_source_statement_map.sql to restore cm_manage_repository';
PRINT '  if that has not been done already -- errors 50132 / 50133 come from the 060 version.';
GO

SET NOEXEC OFF;
GO
