/* =====================================================================
   062 rollback -- remove the ISO/IEC 27001:2022 Clause 4-10 Practices

   Removes the 33 Practices this load created and their Statement links.

   RUN 063's ROLLBACK FIRST.
   -------------------------
   Obligations point at these Practices. Retiring a Practice that still
   carries Obligations leaves those Obligations attached to a retired
   parent -- they stay visible on the Obligation Master grid with a
   Practice that no screen will show. This script refuses to run while any
   of its Practices still has an active Obligation, and names them.

   WHAT "REMOVE" MEANS
   -------------------
   Retire, not delete. status = 'Retired' on the Practice and 'Retired' on
   the Statement links, which is what cm_manage_repository does for an
   interactive Retire. Nothing is hard-deleted: requirement_id values are
   referenced from obligation_requirement_release_map, control maps and
   audit history, and deleting rows out from under those would break
   trails that are meant to survive.

   Set @hard_delete = 1 only on a scratch database.

   HOW THE ROWS ARE IDENTIFIED
   ---------------------------
   By Practice Name, from the same list 062 loaded. Not by code -- the
   codes are assigned at load time and differ per database -- and not by a
   date range, which would sweep up anything else saved that day.

   Safe to re-run. ASCII-only.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID('tempdb..#undo_prac') IS NOT NULL DROP TABLE #undo_prac;
GO

BEGIN TRY
BEGIN TRANSACTION;

DECLARE @by          NVARCHAR(100) = N'build@grac.in';
DECLARE @hard_delete BIT           = 0;   -- 1 = DELETE instead of retire. Scratch databases only.
DECLARE @retired_map INT = 0, @retired_prac INT = 0;
DECLARE @blocking    NVARCHAR(4000), @error NVARCHAR(4000);

CREATE TABLE #undo_prac(practice_name NVARCHAR(300) NOT NULL PRIMARY KEY);

INSERT #undo_prac(practice_name) VALUES
 (N'ISMS context determination and maintenance'),
 (N'Interested party and requirement identification'),
 (N'ISMS scope definition and maintenance'),
 (N'ISMS process establishment and interaction mapping'),
 (N'Top management leadership and commitment to the ISMS'),
 (N'Information security policy content and external availability'),
 (N'Assignment of ISMS conformity and performance reporting responsibility'),
 (N'Communication of information security roles and authorities'),
 (N'Determination and planning of ISMS risks and opportunities'),
 (N'Information security risk criteria definition and maintenance'),
 (N'Information security risk assessment process definition and execution'),
 (N'Risk treatment option selection and control determination'),
 (N'Statement of Applicability production and maintenance'),
 (N'Risk treatment plan formulation and risk owner approval'),
 (N'Information security objective setting and tracking'),
 (N'Planned change control for the ISMS'),
 (N'ISMS resource determination and provision'),
 (N'ISMS competence determination and closure of competence gaps'),
 (N'Information security awareness for persons working under the organisation''s control'),
 (N'ISMS communication planning and delivery'),
 (N'Creation and approval of ISMS documented information'),
 (N'Control of ISMS documented information through its lifecycle'),
 (N'Operational planning and control of ISMS processes'),
 (N'Periodic and change-triggered information security risk assessment'),
 (N'Implementation and tracking of the risk treatment plan'),
 (N'Definition of the information security measurement programme'),
 (N'Information security performance measurement and evaluation'),
 (N'Internal audit programme establishment and maintenance'),
 (N'Conduct and reporting of ISMS internal audits'),
 (N'ISMS management review by top management'),
 (N'Continual improvement of the ISMS'),
 (N'Nonconformity reaction and correction'),
 (N'Root cause analysis and corrective action');

-- ---------------------------------------------------------------
-- Blocking check: Obligations still attached
-- ---------------------------------------------------------------
IF EXISTS(SELECT 1
          FROM #undo_prac u
          JOIN GRAC_New.requirement r ON r.requirement_name = u.practice_name
          JOIN GRAC_New.obligation_requirement_release_map m
            ON m.requirement_id = r.requirement_id AND m.status = N'Active')
BEGIN
  SET @blocking = STUFF((
    SELECT DISTINCT N', ' + r.requirement_code + N' (' + r.requirement_name + N')'
    FROM #undo_prac u
    JOIN GRAC_New.requirement r ON r.requirement_name = u.practice_name
    JOIN GRAC_New.obligation_requirement_release_map m
      ON m.requirement_id = r.requirement_id AND m.status = N'Active'
    FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'062 rollback stopped: these Practices still carry active Obligations: ',
                      @blocking, N'. Run 063_iso_27001_clauses_obligations_rollback.sql first.');
  THROW 50332, @error, 1;
END

-- ---------------------------------------------------------------
-- Retire (or delete) the Statement links, then the Practices
-- ---------------------------------------------------------------
IF @hard_delete = 1
BEGIN
  DELETE m
  FROM GRAC_New.framework_statement_requirement_map m
  JOIN GRAC_New.requirement r ON r.requirement_id = m.requirement_id
  JOIN #undo_prac u ON u.practice_name = r.requirement_name;
  SET @retired_map = @@ROWCOUNT;

  DELETE r
  FROM GRAC_New.requirement r
  JOIN #undo_prac u ON u.practice_name = r.requirement_name;
  SET @retired_prac = @@ROWCOUNT;
END
ELSE
BEGIN
  UPDATE m
  SET status = N'Retired', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.framework_statement_requirement_map m
  JOIN GRAC_New.requirement r ON r.requirement_id = m.requirement_id
  JOIN #undo_prac u ON u.practice_name = r.requirement_name
  WHERE m.status = N'Active';
  SET @retired_map = @@ROWCOUNT;

  UPDATE r
  SET status = N'Retired', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.requirement r
  JOIN #undo_prac u ON u.practice_name = r.requirement_name
  WHERE r.status <> N'Retired';
  SET @retired_prac = @@ROWCOUNT;
END

COMMIT TRANSACTION;

PRINT CONCAT(N'062 rollback complete. Practices ',
             CASE WHEN @hard_delete = 1 THEN N'deleted: ' ELSE N'retired: ' END, @retired_prac,
             N'; Statement links ',
             CASE WHEN @hard_delete = 1 THEN N'deleted: ' ELSE N'retired: ' END, @retired_map, N'.');

-- Names from the list that were not found at all. Expected to be empty on
-- a database 062 ran against; a full list means the rollback was pointed
-- at the wrong database.
SELECT Section = N'Not found', u.practice_name
FROM #undo_prac u
WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.requirement r WHERE r.requirement_name = u.practice_name)
ORDER BY u.practice_name;

DROP TABLE #undo_prac;
END TRY
BEGIN CATCH
  IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
  IF OBJECT_ID('tempdb..#undo_prac') IS NOT NULL DROP TABLE #undo_prac;
  PRINT N'062 rollback FAILED and was itself rolled back. Nothing changed.';
  THROW;
END CATCH
GO
