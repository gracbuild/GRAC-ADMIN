/* =====================================================================
   082 rollback -- restore the mappings 082 removed

   Reads 082's 'Edit' audit events and puts every listed row back:
     retired      -> its status before 082 (Active)
     reactivated  -> its status before 082
     inserted     -> source statement Inactive / matrix row Retired
   Run it BEFORE the 081 / 080 rollbacks if you need those as well.
   Safe to re-run.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO
IF OBJECT_ID('tempdb..#r') IS NOT NULL DROP TABLE #r;
GO
BEGIN TRY
BEGIN TRANSACTION;

DECLARE @by NVARCHAR(100) = N'build@grac.in';
DECLARE @n INT = 0;

CREATE TABLE #r(tbl NVARCHAR(60) NOT NULL, row_id BIGINT NOT NULL, action NVARCHAR(20) NOT NULL, prior_status NVARCHAR(30) NULL,
                PRIMARY KEY (tbl, row_id));
INSERT #r(tbl, row_id, action, prior_status)
SELECT j.t, j.id, MAX(j.a), MAX(j.p)
FROM GRAC_New.audit_trace_event e
CROSS APPLY OPENJSON(e.after_json, '$.rows') WITH (t NVARCHAR(60) '$.t', id BIGINT '$.id', a NVARCHAR(20) '$.a', p NVARCHAR(30) '$.p') j
WHERE e.action_type = N'Edit' AND e.remarks LIKE N'Cleanup: migration 082 (ISO/IEC 27002:2022 master ver1.8)%' AND e.audit_event_id > (SELECT ISNULL(MAX(z.audit_event_id), 0) FROM GRAC_New.audit_trace_event z WHERE z.remarks LIKE N'Reset: migration 083%') AND ISJSON(e.after_json) = 1
GROUP BY j.t, j.id;

UPDATE x SET status = CASE r.action WHEN N'inserted' THEN N'Retired' ELSE ISNULL(r.prior_status, N'Active') END,
             updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.framework_statement_requirement_map x
JOIN #r r ON r.tbl = N'framework_statement_requirement_map' AND r.row_id = x.statement_requirement_map_id;
SET @n += @@ROWCOUNT;

UPDATE x SET status = CASE r.action WHEN N'inserted' THEN N'Retired' ELSE ISNULL(r.prior_status, N'Active') END,
             updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_requirement_release_map x
JOIN #r r ON r.tbl = N'obligation_requirement_release_map' AND r.row_id = x.obligation_map_id;
SET @n += @@ROWCOUNT;

UPDATE x SET status = CASE r.action WHEN N'inserted' THEN N'Inactive' ELSE ISNULL(r.prior_status, N'Active') END,
             updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.obligation_framework_statement_map x
JOIN #r r ON r.tbl = N'obligation_framework_statement_map' AND r.row_id = x.obligation_statement_map_id;
SET @n += @@ROWCOUNT;

-- Restoring a matrix row next to a fresh one could break the filtered
-- unique index; it would already have failed above under XACT_ABORT.

COMMIT TRANSACTION;
PRINT CONCAT(N'082 rollback complete. Rows restored: ', @n, N'.');
DROP TABLE #r;
END TRY
BEGIN CATCH
  IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
  IF OBJECT_ID('tempdb..#r') IS NOT NULL DROP TABLE #r;
  PRINT N'082 rollback FAILED and was itself rolled back. Nothing changed.';
  THROW;
END CATCH
GO
