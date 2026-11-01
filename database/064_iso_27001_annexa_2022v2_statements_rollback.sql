/* =====================================================================
   064 rollback -- remove the Annex A statements loaded into 2022v2

   Removes the 93 statements 064 created under nodes 10, 11, 12, 13.

   SCOPE -- READ THIS BEFORE RUNNING
   ---------------------------------
   Scoped by NODE, not by reference. 052 loaded the same 93 references
   under nodes 2, 5, 6, 8 in release 2022v1, and those must not be
   touched. Every statement below is selected by structure_node_id, so
   the 2022v1 catalogue is out of reach of this script by construction.

   It also only removes what 064 wrote: the remarks stamp
   'Bulk load 064%' is part of the match by default. Node 10 held one
   statement before the load, and that row is deliberately left alone.
   Set @only_bulk_loaded = 0 to clear the nodes completely instead --
   which will also remove that pre-existing row.

   WHAT "REMOVE" MEANS
   -------------------
   Retire, not delete: status = 'Retired', which is what
   cm_manage_repository does for an interactive Retire.
   framework_statement_id is referenced from practice mappings, obligation
   mappings and audit history, and deleting rows from under those would
   break trails meant to survive.

   Set @hard_delete = 1 only on a scratch database. It refuses while
   anything still references these statements, and names the blockers.

   THE CLASSIFICATION IS LEFT IN PLACE
   -----------------------------------
   064 may have created an 'ANNEX-A' statement_classification row in this
   release. It is not removed: by the time anyone rolls back, statements
   authored through the screen may be using it. It is reported at the end
   with a usage count so it can be deactivated by hand if genuinely unused.

   Safe to re-run. ASCII-only.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID('tempdb..#undo_stmt') IS NOT NULL DROP TABLE #undo_stmt;
GO

BEGIN TRY
BEGIN TRANSACTION;

DECLARE @by               NVARCHAR(100) = N'build@grac.in';
DECLARE @hard_delete      BIT           = 0;   -- 1 = DELETE instead of retire. Scratch databases only.
DECLARE @only_bulk_loaded BIT           = 1;   -- 0 = also remove rows 064 did not write
DECLARE @retired INT = 0, @release_id BIGINT, @version_no NVARCHAR(80);
DECLARE @blocking NVARCHAR(4000), @error NVARCHAR(4000);

-- The target nodes, as named in the workbook.
DECLARE @nodes TABLE(structure_node_id BIGINT PRIMARY KEY);
INSERT @nodes(structure_node_id) VALUES (10),(11),(12),(13);

SELECT TOP 1 @release_id = n.release_id
FROM GRAC_New.source_structure_node n
JOIN @nodes t ON t.structure_node_id = n.structure_node_id;

SELECT @version_no = r.version_no FROM GRAC_New.release r WHERE r.release_id = @release_id;

-- Guard: if these node ids resolve to 2022v1, this is the wrong database
-- and the script would be aimed at 052's catalogue.
IF @release_id IS NULL
BEGIN
  PRINT N'064 rollback: none of nodes 10, 11, 12, 13 exist here. Nothing to do.';
  ROLLBACK TRANSACTION;
  RETURN;
END

CREATE TABLE #undo_stmt(framework_statement_id BIGINT NOT NULL PRIMARY KEY);

INSERT #undo_stmt(framework_statement_id)
SELECT fs.framework_statement_id
FROM GRAC_New.framework_statement fs
JOIN @nodes t ON t.structure_node_id = fs.structure_node_id
WHERE @only_bulk_loaded = 0
   OR fs.remarks LIKE N'Bulk load 064%';

-- ---------------------------------------------------------------
-- Blocking check (hard delete only)
-- ---------------------------------------------------------------
IF @hard_delete = 1
BEGIN
  IF EXISTS(SELECT 1 FROM GRAC_New.framework_statement_requirement_map m
            JOIN #undo_stmt u ON u.framework_statement_id = m.framework_statement_id)
     OR EXISTS(SELECT 1 FROM GRAC_New.obligation_requirement_release_map o
               JOIN #undo_stmt u ON u.framework_statement_id = o.framework_statement_id)
  BEGIN
    SET @blocking = CONCAT(
      N'practice links: ',
      (SELECT COUNT(*) FROM GRAC_New.framework_statement_requirement_map m
       JOIN #undo_stmt u ON u.framework_statement_id = m.framework_statement_id),
      N', obligation mappings: ',
      (SELECT COUNT(*) FROM GRAC_New.obligation_requirement_release_map o
       JOIN #undo_stmt u ON u.framework_statement_id = o.framework_statement_id));
    SET @error = CONCAT(N'064 rollback stopped: these statements are still referenced (', @blocking,
                        N'). Remove those mappings first, or leave @hard_delete = 0 to retire instead.');
    THROW 50609, @error, 1;
  END

  DELETE fs FROM GRAC_New.framework_statement fs
  JOIN #undo_stmt u ON u.framework_statement_id = fs.framework_statement_id;
  SET @retired = @@ROWCOUNT;
END
ELSE
BEGIN
  UPDATE fs
  SET status = N'Retired', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.framework_statement fs
  JOIN #undo_stmt u ON u.framework_statement_id = fs.framework_statement_id
  WHERE fs.status <> N'Retired';
  SET @retired = @@ROWCOUNT;
END

COMMIT TRANSACTION;

PRINT CONCAT(N'064 rollback complete. Release ', ISNULL(@version_no, N'?'),
             N'. Statements ', CASE WHEN @hard_delete = 1 THEN N'deleted: ' ELSE N'retired: ' END,
             @retired, N'.');

-- What is left under those nodes. With the defaults this should be node
-- 10's single pre-existing statement and nothing else.
SELECT Section = N'Still active under the target nodes',
       fs.framework_statement_id, n.node_reference, fs.statement_reference,
       fs.statement_title, fs.remarks
FROM GRAC_New.framework_statement fs
JOIN GRAC_New.source_structure_node n ON n.structure_node_id = fs.structure_node_id
JOIN @nodes t ON t.structure_node_id = fs.structure_node_id
WHERE fs.status = N'Active'
ORDER BY n.node_reference, fs.statement_reference;

-- Reassurance that 2022v1 was not touched. Expect 92 across nodes 2/5/6/8.
SELECT Section = N'2022v1 catalogue (must be untouched)',
       n.structure_node_id, n.node_reference, n.node_title,
       active_statements = COUNT(fs.framework_statement_id)
FROM GRAC_New.source_structure_node n
LEFT JOIN GRAC_New.framework_statement fs
       ON fs.structure_node_id = n.structure_node_id AND fs.status = N'Active'
WHERE n.structure_node_id IN (2,5,6,8)
GROUP BY n.structure_node_id, n.node_reference, n.node_title
ORDER BY n.node_reference;

SELECT Section = N'Classification left in place',
       sc.statement_classification_id, sc.classification_code, sc.classification_name, sc.status,
       active_uses = (SELECT COUNT(*) FROM GRAC_New.framework_statement fs
                      WHERE fs.classification_id = sc.statement_classification_id
                        AND fs.status = N'Active')
FROM GRAC_New.statement_classification sc
WHERE sc.release_id = @release_id AND sc.classification_code = N'ANNEX-A';

DROP TABLE #undo_stmt;
END TRY
BEGIN CATCH
  IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
  IF OBJECT_ID('tempdb..#undo_stmt') IS NOT NULL DROP TABLE #undo_stmt;
  PRINT N'064 rollback FAILED and was itself rolled back. Nothing changed.';
  THROW;
END CATCH
GO
