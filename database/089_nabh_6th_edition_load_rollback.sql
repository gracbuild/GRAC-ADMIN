/* =====================================================================
   089_nabh_6th_edition_load_rollback.sql

   Removes everything 089_nabh_6th_edition_load.sql wrote -- every row
   tagged entered_by = 'seed-089-nabh6' -- in dependency order.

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
DECLARE @by NVARCHAR(100) = N'seed-089-nabh6';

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
