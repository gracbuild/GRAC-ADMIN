/* =====================================================================
   097_iso27002_2022_practices_obligations_load_rollback.sql

   Removes everything 097 wrote (entered_by 'seed-097-iso27002-v1.2'):
   mappings, evidence, typed detail, obligations, practice mappings,
   practices, and evidence types 097 created that nothing else uses.
   If anything outside 097 points at those rows (e.g. a screen-made
   mapping or an organization subscription) the delete fails and
   everything is rolled back -- the error names the table.
   @commit = 0 previews and rolls back.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @commit BIT = 0;
DECLARE @by NVARCHAR(100) = N'seed-097-iso27002-v1.2';
DECLARE @r TABLE(ord INT, item NVARCHAR(100), deleted INT);

BEGIN TRY
BEGIN TRANSACTION;
    DELETE FROM GRAC_New.obligation_requirement_release_map WHERE entered_by = @by;   INSERT @r VALUES(1, N'obligation_requirement_release_map', @@ROWCOUNT);
    DELETE FROM GRAC_New.obligation_framework_statement_map WHERE entered_by = @by;   INSERT @r VALUES(2, N'obligation_framework_statement_map', @@ROWCOUNT);
    DELETE FROM GRAC_New.requirement_obligation_evidence    WHERE entered_by = @by;   INSERT @r VALUES(3, N'requirement_obligation_evidence', @@ROWCOUNT);
    DELETE FROM GRAC_New.obligation_state_rule              WHERE entered_by = @by;   INSERT @r VALUES(4, N'obligation_state_rule', @@ROWCOUNT);
    DELETE FROM GRAC_New.obligation_execution_spec          WHERE entered_by = @by;   INSERT @r VALUES(5, N'obligation_execution_spec', @@ROWCOUNT);
    DELETE FROM GRAC_New.obligation_assurance_spec          WHERE entered_by = @by;   INSERT @r VALUES(6, N'obligation_assurance_spec', @@ROWCOUNT);
    DELETE FROM GRAC_New.obligation_event_response          WHERE entered_by = @by;   INSERT @r VALUES(7, N'obligation_event_response', @@ROWCOUNT);
    DELETE FROM GRAC_New.obligation_constraint_rule         WHERE entered_by = @by;   INSERT @r VALUES(8, N'obligation_constraint_rule', @@ROWCOUNT);
    DELETE FROM GRAC_New.requirement_obligation             WHERE entered_by = @by;   INSERT @r VALUES(9, N'requirement_obligation', @@ROWCOUNT);
    DELETE FROM GRAC_New.framework_statement_requirement_map WHERE entered_by = @by;  INSERT @r VALUES(10, N'framework_statement_requirement_map', @@ROWCOUNT);
    DELETE FROM GRAC_New.requirement                        WHERE entered_by = @by;   INSERT @r VALUES(11, N'requirement', @@ROWCOUNT);
    DELETE t FROM GRAC_New.evidence_type_master t
    WHERE t.entered_by = @by
      AND NOT EXISTS (SELECT 1 FROM GRAC_New.requirement_obligation_evidence e WHERE e.evidence_type_id = t.evidence_type_id);
    INSERT @r VALUES(12, N'evidence_type_master (created by 097, unused)', @@ROWCOUNT);

    SELECT Mode = CASE WHEN @commit = 1 THEN N'DELETED' ELSE N'PREVIEW' END, item, deleted FROM @r ORDER BY ord;

    IF @commit = 1 COMMIT TRANSACTION; ELSE ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT N'097 rollback FAILED - nothing deleted.';
    THROW;
END CATCH;
GO
