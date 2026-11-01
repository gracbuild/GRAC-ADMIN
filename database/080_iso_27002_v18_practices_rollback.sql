/* =====================================================================
   080 rollback -- undo what 080_iso_27002_v18_practices.sql wrote

   Run 081_iso_27002_v18_obligations_rollback.sql FIRST: this script
   refuses to retire a Practice that still carries active Obligations.

   WHICH ROWS -- read from 080's own audit trail
   ---------------------------------------------
   'Add'  events  Practices 080 inserted: retired with all their links.
   'Edit' events  Pre-existing Practices 080 added links to: exactly the
                  framework_statement_requirement_map ids in after_json are
                  retired (map_inserted) or put back to their prior status
                  (map_reactivated); a Practice 080 reactivated from Retired
                  (@reactivate_retired = 1) is retired again.
   Nothing else is touched. Text refreshed by @overwrite_existing = 1 is
   not reverted.

   Retire, not delete (status flip, as an interactive Retire).
   @hard_delete = 1 deletes the 'Add' Practices and their links instead --
   scratch databases only.

   Safe to re-run.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID('tempdb..#undo')     IS NOT NULL DROP TABLE #undo;
IF OBJECT_ID('tempdb..#undo_map') IS NOT NULL DROP TABLE #undo_map;
GO

BEGIN TRY
BEGIN TRANSACTION;

DECLARE @by          NVARCHAR(100) = N'build@grac.in';
DECLARE @hard_delete BIT           = 0;
DECLARE @n_map INT = 0, @n_prac INT = 0, @n_edit_map INT = 0, @n_edit_prac INT = 0;
DECLARE @error NVARCHAR(4000);

-- Practices to retire: those 080 inserted, and those it reactivated.
CREATE TABLE #undo(requirement_id BIGINT NOT NULL PRIMARY KEY, created_by_080 BIT NOT NULL);
INSERT #undo(requirement_id, created_by_080)
SELECT DISTINCT e.entity_id, 1
FROM GRAC_New.audit_trace_event e
JOIN GRAC_New.requirement r ON r.requirement_id = e.entity_id
WHERE e.entity_type = N'requirements' AND e.action_type = N'Add'
  AND e.remarks LIKE N'Bulk load: migration 080 (ISO/IEC 27002:2022 master ver1.8)%' AND e.audit_event_id > (SELECT ISNULL(MAX(z.audit_event_id), 0) FROM GRAC_New.audit_trace_event z WHERE z.remarks LIKE N'Reset: migration 083%');

INSERT #undo(requirement_id, created_by_080)
SELECT DISTINCT e.entity_id, 0
FROM GRAC_New.audit_trace_event e
WHERE e.entity_type = N'requirements' AND e.action_type = N'Edit'
  AND e.remarks LIKE N'Bulk load: migration 080 (ISO/IEC 27002:2022 master ver1.8)%' AND e.audit_event_id > (SELECT ISNULL(MAX(z.audit_event_id), 0) FROM GRAC_New.audit_trace_event z WHERE z.remarks LIKE N'Reset: migration 083%')
  AND ISJSON(e.after_json) = 1 AND JSON_VALUE(e.after_json, '$.practice_reactivated') = N'1'
  AND NOT EXISTS(SELECT 1 FROM #undo u WHERE u.requirement_id = e.entity_id);

-- Link rows 080 added to pre-existing Practices.
CREATE TABLE #undo_map(map_id BIGINT NOT NULL PRIMARY KEY, kind NVARCHAR(20) NOT NULL, prior_status NVARCHAR(30) NULL);
INSERT #undo_map(map_id, kind, prior_status)
SELECT j.id, MAX(j.kind), MAX(j.prior)
FROM GRAC_New.audit_trace_event e
CROSS APPLY (SELECT id, N'inserted' AS kind, CAST(NULL AS NVARCHAR(30)) AS prior
             FROM OPENJSON(e.after_json, '$.map_inserted') WITH (id BIGINT '$.id')
             UNION ALL
             SELECT id, N'reactivated', prior
             FROM OPENJSON(e.after_json, '$.map_reactivated') WITH (id BIGINT '$.id', prior NVARCHAR(30) '$.prior')) j
WHERE e.entity_type = N'requirements' AND e.action_type = N'Edit'
  AND e.remarks LIKE N'Bulk load: migration 080 (ISO/IEC 27002:2022 master ver1.8)%' AND e.audit_event_id > (SELECT ISNULL(MAX(z.audit_event_id), 0) FROM GRAC_New.audit_trace_event z WHERE z.remarks LIKE N'Reset: migration 083%')
  AND ISJSON(e.after_json) = 1
GROUP BY j.id;

-- Blocking check: a Practice being retired must not carry active
-- Obligations; neither may a link being removed.
IF EXISTS(SELECT 1 FROM #undo u
          JOIN GRAC_New.obligation_requirement_release_map m ON m.requirement_id = u.requirement_id AND m.status = N'Active')
   OR EXISTS(SELECT 1 FROM #undo_map x
             JOIN GRAC_New.framework_statement_requirement_map sm ON sm.statement_requirement_map_id = x.map_id AND sm.status = N'Active'
             JOIN GRAC_New.obligation_requirement_release_map m
               ON m.requirement_id = sm.requirement_id AND m.framework_statement_id = sm.framework_statement_id AND m.status = N'Active')
BEGIN
  SET @error = N'080 rollback stopped: Practices / links it would remove still carry active Obligations. Run 081_iso_27002_v18_obligations_rollback.sql first.';
  THROW 50890, @error, 1;
END

IF @hard_delete = 1
BEGIN
  DELETE m FROM GRAC_New.framework_statement_requirement_map m
  JOIN #undo u ON u.requirement_id = m.requirement_id AND u.created_by_080 = 1;
  SET @n_map = @@ROWCOUNT;
  DELETE r FROM GRAC_New.requirement r JOIN #undo u ON u.requirement_id = r.requirement_id AND u.created_by_080 = 1;
  SET @n_prac = @@ROWCOUNT;
END
ELSE
BEGIN
  UPDATE m SET status = N'Retired', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.framework_statement_requirement_map m
  JOIN #undo u ON u.requirement_id = m.requirement_id AND u.created_by_080 = 1
  WHERE m.status = N'Active';
  SET @n_map = @@ROWCOUNT;
  UPDATE r SET status = N'Retired', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.requirement r JOIN #undo u ON u.requirement_id = r.requirement_id AND u.created_by_080 = 1
  WHERE r.status <> N'Retired';
  SET @n_prac = @@ROWCOUNT;
END

UPDATE m SET status = CASE x.kind WHEN N'inserted' THEN N'Retired' ELSE ISNULL(x.prior_status, N'Inactive') END,
             updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.framework_statement_requirement_map m
JOIN #undo_map x ON x.map_id = m.statement_requirement_map_id
WHERE m.status = N'Active';
SET @n_edit_map = @@ROWCOUNT;

UPDATE r SET status = N'Retired', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.requirement r JOIN #undo u ON u.requirement_id = r.requirement_id AND u.created_by_080 = 0
WHERE r.status <> N'Retired';
SET @n_edit_prac = @@ROWCOUNT;

COMMIT TRANSACTION;

PRINT CONCAT(N'080 rollback complete. Practices 080 created ', CASE WHEN @hard_delete = 1 THEN N'deleted: ' ELSE N'retired: ' END, @n_prac,
             N' (their links: ', @n_map, N'); links on pre-existing Practices undone: ', @n_edit_map,
             N'; reactivated Practices retired again: ', @n_edit_prac, N'.');

DROP TABLE #undo;
DROP TABLE #undo_map;
END TRY
BEGIN CATCH
  IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
  IF OBJECT_ID('tempdb..#undo')     IS NOT NULL DROP TABLE #undo;
  IF OBJECT_ID('tempdb..#undo_map') IS NOT NULL DROP TABLE #undo_map;
  PRINT N'080 rollback FAILED and was itself rolled back. Nothing changed.';
  THROW;
END CATCH
GO
