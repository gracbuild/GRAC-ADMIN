/* =====================================================================
   081 rollback -- undo what 081_iso_27002_v18_obligations.sql wrote

   Run this BEFORE 080_iso_27002_v18_practices_rollback.sql.

   WHICH ROWS -- read from 081's own audit trail
   ---------------------------------------------
   'Add'  events  Obligations 081 inserted: retired with their typed
                  detail, evidence specs, source statements and matrix rows.
   'Edit' events  Pre-existing Obligations 081 added rows to: exactly the
                  row ids in after_json are undone -- inserted rows are
                  deactivated (matrix rows Retired), reactivated rows go
                  back to their prior status; an Obligation 081 reactivated
                  from Retired (@reactivate_retired = 1) is retired again.
   Nothing else is touched. Text refreshed by @overwrite_existing = 1 is
   not reverted.

   Retire, not delete (status flip, as an interactive Retire). Set
   @hard_delete = 1 to delete the 'Add' Obligations instead -- scratch
   databases only.

   Evidence types 081 created are left in place -- screen-authored
   obligations may already use them. They are listed with a usage count.

   Safe to re-run.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID('tempdb..#undo')      IS NOT NULL DROP TABLE #undo;
IF OBJECT_ID('tempdb..#undo_rows') IS NOT NULL DROP TABLE #undo_rows;
GO

BEGIN TRY
BEGIN TRANSACTION;

DECLARE @by          NVARCHAR(100) = N'build@grac.in';
DECLARE @hard_delete BIT           = 0;
DECLARE @n_map INT = 0, @n_stmt INT = 0, @n_evid INT = 0, @n_detail INT = 0, @n_obl INT = 0, @n_edit INT = 0, @n_edit_obl INT = 0;

CREATE TABLE #undo(obligation_id BIGINT NOT NULL PRIMARY KEY);
INSERT #undo(obligation_id)
SELECT DISTINCT e.entity_id
FROM GRAC_New.audit_trace_event e
JOIN GRAC_New.requirement_obligation ro ON ro.obligation_id = e.entity_id
WHERE e.entity_type = N'obligations' AND e.action_type = N'Add'
  AND e.remarks LIKE N'Bulk load: migration 081 (ISO/IEC 27002:2022 master ver1.8)%' AND e.audit_event_id > (SELECT ISNULL(MAX(z.audit_event_id), 0) FROM GRAC_New.audit_trace_event z WHERE z.remarks LIKE N'Reset: migration 083%');

-- Rows 081 added to pre-existing obligations.
CREATE TABLE #undo_rows(tbl NVARCHAR(60) NOT NULL, row_id BIGINT NOT NULL, kind NVARCHAR(20) NOT NULL,
                        prior_status NVARCHAR(30) NULL, PRIMARY KEY (tbl, row_id));
INSERT #undo_rows(tbl, row_id, kind, prior_status)
SELECT j.t, j.id, MAX(j.k), MAX(j.p)
FROM GRAC_New.audit_trace_event e
CROSS APPLY OPENJSON(e.after_json, '$.rows') WITH (t NVARCHAR(60) '$.t', id BIGINT '$.id', k NVARCHAR(20) '$.k', p NVARCHAR(30) '$.p') j
WHERE e.entity_type = N'obligations' AND e.action_type = N'Edit'
  AND e.remarks LIKE N'Bulk load: migration 081 (ISO/IEC 27002:2022 master ver1.8)%' AND e.audit_event_id > (SELECT ISNULL(MAX(z.audit_event_id), 0) FROM GRAC_New.audit_trace_event z WHERE z.remarks LIKE N'Reset: migration 083%') AND ISJSON(e.after_json) = 1
GROUP BY j.t, j.id;

IF @hard_delete = 1
BEGIN
  DELETE m FROM GRAC_New.obligation_requirement_release_map m JOIN #undo u ON u.obligation_id = m.obligation_id;   SET @n_map = @@ROWCOUNT;
  DELETE m FROM GRAC_New.obligation_framework_statement_map m JOIN #undo u ON u.obligation_id = m.obligation_id;   SET @n_stmt = @@ROWCOUNT;
  DELETE e FROM GRAC_New.requirement_obligation_evidence e JOIN #undo u ON u.obligation_id = e.obligation_id;      SET @n_evid = @@ROWCOUNT;
  DELETE d FROM GRAC_New.obligation_state_rule      d JOIN #undo u ON u.obligation_id = d.obligation_id; SET @n_detail = @@ROWCOUNT;
  DELETE d FROM GRAC_New.obligation_execution_spec  d JOIN #undo u ON u.obligation_id = d.obligation_id; SET @n_detail += @@ROWCOUNT;
  DELETE d FROM GRAC_New.obligation_assurance_spec  d JOIN #undo u ON u.obligation_id = d.obligation_id; SET @n_detail += @@ROWCOUNT;
  DELETE d FROM GRAC_New.obligation_event_response  d JOIN #undo u ON u.obligation_id = d.obligation_id; SET @n_detail += @@ROWCOUNT;
  DELETE d FROM GRAC_New.obligation_constraint_rule d JOIN #undo u ON u.obligation_id = d.obligation_id; SET @n_detail += @@ROWCOUNT;
  DELETE ro FROM GRAC_New.requirement_obligation ro JOIN #undo u ON u.obligation_id = ro.obligation_id;           SET @n_obl = @@ROWCOUNT;
END
ELSE
BEGIN
  UPDATE m SET status = N'Retired', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.obligation_requirement_release_map m JOIN #undo u ON u.obligation_id = m.obligation_id WHERE m.status = N'Active';
  SET @n_map = @@ROWCOUNT;
  UPDATE m SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.obligation_framework_statement_map m JOIN #undo u ON u.obligation_id = m.obligation_id WHERE m.status = N'Active';
  SET @n_stmt = @@ROWCOUNT;
  UPDATE e SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.requirement_obligation_evidence e JOIN #undo u ON u.obligation_id = e.obligation_id WHERE e.status = N'Active';
  SET @n_evid = @@ROWCOUNT;
  UPDATE d SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.obligation_state_rule d JOIN #undo u ON u.obligation_id = d.obligation_id WHERE d.status = N'Active';
  SET @n_detail = @@ROWCOUNT;
  UPDATE d SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.obligation_execution_spec d JOIN #undo u ON u.obligation_id = d.obligation_id WHERE d.status = N'Active';
  SET @n_detail += @@ROWCOUNT;
  UPDATE d SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.obligation_assurance_spec d JOIN #undo u ON u.obligation_id = d.obligation_id WHERE d.status = N'Active';
  SET @n_detail += @@ROWCOUNT;
  UPDATE d SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.obligation_event_response d JOIN #undo u ON u.obligation_id = d.obligation_id WHERE d.status = N'Active';
  SET @n_detail += @@ROWCOUNT;
  UPDATE d SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.obligation_constraint_rule d JOIN #undo u ON u.obligation_id = d.obligation_id WHERE d.status = N'Active';
  SET @n_detail += @@ROWCOUNT;
  UPDATE ro SET status = N'Retired', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.requirement_obligation ro JOIN #undo u ON u.obligation_id = ro.obligation_id WHERE ro.status <> N'Retired';
  SET @n_obl = @@ROWCOUNT;
END

-- Rows on pre-existing obligations, table by table.
UPDATE x SET status = CASE r.kind WHEN N'inserted' THEN N'Retired' ELSE ISNULL(r.prior_status, N'Inactive') END, updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_requirement_release_map x JOIN #undo_rows r ON r.tbl = N'obligation_requirement_release_map' AND r.row_id = x.obligation_map_id
WHERE x.status = N'Active';
SET @n_edit = @@ROWCOUNT;
UPDATE x SET status = CASE r.kind WHEN N'inserted' THEN N'Inactive' ELSE ISNULL(r.prior_status, N'Inactive') END, updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_framework_statement_map x JOIN #undo_rows r ON r.tbl = N'obligation_framework_statement_map' AND r.row_id = x.obligation_statement_map_id
WHERE x.status = N'Active';
SET @n_edit += @@ROWCOUNT;
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.requirement_obligation_evidence x JOIN #undo_rows r ON r.tbl = N'requirement_obligation_evidence' AND r.row_id = x.obligation_evidence_id
WHERE x.status = N'Active';
SET @n_edit += @@ROWCOUNT;
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_state_rule x JOIN #undo_rows r ON r.tbl = N'obligation_state_rule' AND r.row_id = x.state_rule_id WHERE x.status = N'Active';
SET @n_edit += @@ROWCOUNT;
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_execution_spec x JOIN #undo_rows r ON r.tbl = N'obligation_execution_spec' AND r.row_id = x.execution_spec_id WHERE x.status = N'Active';
SET @n_edit += @@ROWCOUNT;
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_assurance_spec x JOIN #undo_rows r ON r.tbl = N'obligation_assurance_spec' AND r.row_id = x.assurance_spec_id WHERE x.status = N'Active';
SET @n_edit += @@ROWCOUNT;
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_event_response x JOIN #undo_rows r ON r.tbl = N'obligation_event_response' AND r.row_id = x.event_response_id WHERE x.status = N'Active';
SET @n_edit += @@ROWCOUNT;
UPDATE x SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_constraint_rule x JOIN #undo_rows r ON r.tbl = N'obligation_constraint_rule' AND r.row_id = x.constraint_rule_id WHERE x.status = N'Active';
SET @n_edit += @@ROWCOUNT;

UPDATE ro SET status = N'Retired', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.requirement_obligation ro
WHERE ro.status <> N'Retired'
  AND NOT EXISTS(SELECT 1 FROM #undo u WHERE u.obligation_id = ro.obligation_id)
  AND EXISTS(SELECT 1 FROM GRAC_New.audit_trace_event e
             WHERE e.entity_type = N'obligations' AND e.action_type = N'Edit' AND e.entity_id = ro.obligation_id
               AND e.remarks LIKE N'Bulk load: migration 081 (ISO/IEC 27002:2022 master ver1.8)%' AND e.audit_event_id > (SELECT ISNULL(MAX(z.audit_event_id), 0) FROM GRAC_New.audit_trace_event z WHERE z.remarks LIKE N'Reset: migration 083%') AND ISJSON(e.after_json) = 1
               AND JSON_VALUE(e.after_json, '$.obligation_reactivated') = N'1');
SET @n_edit_obl = @@ROWCOUNT;

COMMIT TRANSACTION;

PRINT CONCAT(N'081 rollback complete. Obligations 081 created ', CASE WHEN @hard_delete = 1 THEN N'deleted: ' ELSE N'retired: ' END, @n_obl,
             N' (typed detail: ', @n_detail, N'; evidence: ', @n_evid, N'; source statements: ', @n_stmt, N'; matrix rows: ', @n_map,
             N'); rows on pre-existing obligations undone: ', @n_edit, N'; reactivated obligations retired again: ', @n_edit_obl, N'.');

SELECT Section = N'Evidence types created by 081 (left in place)', t.evidence_type_code, t.evidence_type_name, t.is_active,
       active_uses = (SELECT COUNT(*) FROM GRAC_New.requirement_obligation_evidence e
                      WHERE e.evidence_type_id = t.evidence_type_id AND e.status = N'Active')
FROM GRAC_New.evidence_type_master t
WHERE t.entered_by = @by AND t.evidence_type_name IN (N'Report', N'System Configuration', N'Approval / Authorization Record', N'Document', N'Register / Record', N'Workflow Record', N'System Log', N'Review / Assessment Record', N'Acknowledgement / Communication Record', N'Meeting / Action Record', N'Test / Verification Record', N'Physical / Visual Evidence')
ORDER BY t.evidence_type_name;

DROP TABLE #undo;
DROP TABLE #undo_rows;
END TRY
BEGIN CATCH
  IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
  IF OBJECT_ID('tempdb..#undo')      IS NOT NULL DROP TABLE #undo;
  IF OBJECT_ID('tempdb..#undo_rows') IS NOT NULL DROP TABLE #undo_rows;
  PRINT N'081 rollback FAILED and was itself rolled back. Nothing changed.';
  THROW;
END CATCH
GO
