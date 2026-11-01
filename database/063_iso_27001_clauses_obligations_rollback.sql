/* =====================================================================
   063 rollback -- remove the ISO/IEC 27001:2022 Clause 4-10 Obligations

   Removes the 93 Obligations this load created, with their typed detail,
   evidence specs and Practice/Release/Statement mapping rows.

   Run this BEFORE 062's rollback. 062 refuses to retire a Practice that
   still carries active Obligations, so this is the first half of undoing
   the pair.

   WHAT "REMOVE" MEANS
   -------------------
   Retire, not delete: status = 'Retired' on the obligation, its typed
   detail, its evidence and its mapping rows -- what cm_manage_repository
   does for an interactive Retire. Nothing is hard-deleted, because
   obligation_id is referenced from audit history and from the change
   management trail.

   Set @hard_delete = 1 only on a scratch database. In that mode the
   children are deleted before the parent, in FK order.

   WHAT IS NOT UNDONE
   ------------------
   The ten evidence types 063 seeded into evidence_type_master are LEFT IN
   PLACE. By the time anyone rolls this back those types may be in use by
   obligations authored through the screen, and deleting a master row out
   from under them would break those records. They are listed at the end
   so they can be deactivated by hand if they really are unused:

       Approved document, Audit report, Checklist, Communication record,
       Plan, Register extract, Report, Signed approval, System record,
       Training record

   HOW THE ROWS ARE IDENTIFIED
   ---------------------------
   By obligation_name -- the same natural key 063 loads on. The list below
   is generated from the workbook, so it cannot drift from what 063 wrote.

   Safe to re-run. ASCII-only, UTF-8 with BOM.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID('tempdb..#undo_obl') IS NOT NULL DROP TABLE #undo_obl;
IF OBJECT_ID('tempdb..#undo_id')  IS NOT NULL DROP TABLE #undo_id;
GO

BEGIN TRY
BEGIN TRANSACTION;

DECLARE @by          NVARCHAR(100) = N'build@grac.in';
DECLARE @hard_delete BIT           = 0;   -- 1 = DELETE instead of retire. Scratch databases only.
DECLARE @n_map INT = 0, @n_evid INT = 0, @n_detail INT = 0, @n_obl INT = 0;

CREATE TABLE #undo_obl(obligation_name NVARCHAR(500) NOT NULL PRIMARY KEY);

INSERT #undo_obl(obligation_name) VALUES
 (N'Every identified requirement carries a recorded ISMS disposition'),
 (N'The ISMS scope statement is available as documented information and is current'),
 (N'The information security policy contains the four required elements'),
 (N'Neither ISMS authority is vacant'),
 (N'Every determined risk or opportunity has a planned action, an owner and a date'),
 (N'Risk acceptance criteria are approved, current and name the accepting authority'),
 (N'Every risk on the register has a named owner and a determined risk level'),
 (N'Every Annex A control carries a decision and a justification'),
 (N'Every objective carries a complete achievement plan'),
 (N'Every person in a security-relevant role has evidenced competence'),
 (N'Awareness completion reaches the required level'),
 (N'Every planned communication states content, timing, audience and channel'),
 (N'Every controlled ISMS document carries complete identification metadata'),
 (N'The current risk assessment is no older than the planned interval'),
 (N'No risk treatment action is overdue without a re-approved date'),
 (N'Every measure defines its method, timing, performer, analysis point and analyst'),
 (N'The audit programme covers the whole ISMS across its cycle'),
 (N'The management review pack contains every required input'),
 (N'Every nonconformity record is complete'),
 (N'Determination and recording of ISMS internal and external issues'),
 (N'Identification of interested parties and their information security requirements'),
 (N'Determination and documentation of the ISMS scope'),
 (N'Establishment and maintenance of the ISMS process map'),
 (N'Integration of ISMS requirements into business processes'),
 (N'Top management communication on the importance of information security'),
 (N'Support to other management roles in exercising information security leadership'),
 (N'Release of the information security policy to interested parties'),
 (N'Written assignment of the ISMS conformity and reporting authorities'),
 (N'Communication of information security responsibilities and authorities'),
 (N'Determination of ISMS risks and opportunities and planning of actions'),
 (N'Establishment and maintenance of information security risk criteria'),
 (N'Definition and retention of the information security risk assessment process'),
 (N'Selection of risk treatment options and determination of necessary controls'),
 (N'Comparison of determined controls against Annex A'),
 (N'Production and maintenance of the Statement of Applicability'),
 (N'Formulation of the information security risk treatment plan'),
 (N'Risk owner approval of the plan and acceptance of residual risk'),
 (N'Establishment of information security objectives at relevant functions and levels'),
 (N'Communication of information security objectives'),
 (N'Planning and approval of changes to the ISMS'),
 (N'Determination and provision of ISMS resources'),
 (N'Determination of the competence necessary for security-relevant roles'),
 (N'Action to acquire competence where a gap is identified'),
 (N'Delivery of information security awareness'),
 (N'Determination and maintenance of the ISMS communication plan'),
 (N'Identification, formatting and approval of ISMS documented information'),
 (N'Control of documented information through distribution, storage, change and disposition'),
 (N'Identification and control of documented information of external origin'),
 (N'Establishment of process criteria and control of ISMS processes to them'),
 (N'Control of externally provided processes, products and services relevant to the ISMS'),
 (N'Performance of information security risk assessments at planned intervals'),
 (N'Implementation and tracking of the risk treatment plan'),
 (N'Determination of the information security measurement programme'),
 (N'Collection, analysis and evaluation of information security performance'),
 (N'Establishment and maintenance of the internal audit programme'),
 (N'Definition of audit criteria and scope for each audit'),
 (N'Reporting of audit results to relevant management'),
 (N'Conduct of the ISMS management review by top management'),
 (N'Recording of management review results'),
 (N'Tracking of management review actions to closure'),
 (N'Identification, prioritisation and implementation of ISMS improvements'),
 (N'Root cause analysis and determination of corrective action'),
 (N'Verification that each ISMS process operates as documented'),
 (N'Evaluation that the ISMS is achieving its intended outcomes'),
 (N'Verification that role holders can state their information security responsibilities'),
 (N'Evaluation of the effectiveness of actions taken on risks and opportunities'),
 (N'Verification that repeated risk assessments produce comparable results'),
 (N'Monitoring of progress against information security objectives'),
 (N'Competence verification for persons joining a security-relevant role'),
 (N'Evaluation of the effectiveness of competence actions taken'),
 (N'Awareness verification for new joiners before or at the start of duties'),
 (N'Verification of documented information controls in operation'),
 (N'Verification that measurement methods produce comparable and reproducible results'),
 (N'Conduct of internal audits of the information security management system'),
 (N'Verification that implemented improvements achieved their intended effect'),
 (N'Review of the effectiveness of corrective action taken'),
 (N'Re-examination of ISMS context following material organisational change'),
 (N'Response to a new or changed legal, regulatory or contractual obligation'),
 (N'Scope reissue following a change to organisational or service boundaries'),
 (N'Reassignment of an ISMS authority on departure or role change'),
 (N'Escalation where residual risk exceeds the acceptance criteria'),
 (N'Escalation of a resource shortfall affecting the ISMS'),
 (N'Review and mitigation of the consequences of an unintended change'),
 (N'Risk assessment triggered by a significant proposed or actual change'),
 (N'Notification of the risk owner when a treatment action slips'),
 (N'Reaction to a nonconformity and correction of its effects'),
 (N'Raising an ISMS change where corrective action requires one'),
 (N'No undocumented interface across the ISMS boundary'),
 (N'Risk acceptance only by the risk owner or an authority above them'),
 (N'No unjustified exclusion and no unevidenced implementation claim'),
 (N'No unplanned or unapproved change to the ISMS'),
 (N'No ISMS document issued or relied upon without recorded approval'),
 (N'No auditor audits their own work or their own area of responsibility');

-- Resolve once, so every step below works from the same id set even if a
-- name is edited between statements.
CREATE TABLE #undo_id(obligation_id BIGINT NOT NULL PRIMARY KEY);

INSERT #undo_id(obligation_id)
SELECT ro.obligation_id
FROM GRAC_New.requirement_obligation ro
JOIN #undo_obl u ON u.obligation_name = ro.obligation_name;

IF @hard_delete = 1
BEGIN
  -- FK order: children first, parent last.
  DELETE m FROM GRAC_New.obligation_requirement_release_map m
    JOIN #undo_id u ON u.obligation_id = m.obligation_id;
  SET @n_map = @@ROWCOUNT;

  DELETE e FROM GRAC_New.requirement_obligation_evidence e
    JOIN #undo_id u ON u.obligation_id = e.obligation_id;
  SET @n_evid = @@ROWCOUNT;

  DELETE d FROM GRAC_New.obligation_state_rule       d JOIN #undo_id u ON u.obligation_id = d.obligation_id;
  SET @n_detail = @@ROWCOUNT;
  DELETE d FROM GRAC_New.obligation_execution_spec   d JOIN #undo_id u ON u.obligation_id = d.obligation_id;
  SET @n_detail = @n_detail + @@ROWCOUNT;
  DELETE d FROM GRAC_New.obligation_assurance_spec   d JOIN #undo_id u ON u.obligation_id = d.obligation_id;
  SET @n_detail = @n_detail + @@ROWCOUNT;
  DELETE d FROM GRAC_New.obligation_event_response   d JOIN #undo_id u ON u.obligation_id = d.obligation_id;
  SET @n_detail = @n_detail + @@ROWCOUNT;
  DELETE d FROM GRAC_New.obligation_constraint_rule  d JOIN #undo_id u ON u.obligation_id = d.obligation_id;
  SET @n_detail = @n_detail + @@ROWCOUNT;

  DELETE ro FROM GRAC_New.requirement_obligation ro
    JOIN #undo_id u ON u.obligation_id = ro.obligation_id;
  SET @n_obl = @@ROWCOUNT;
END
ELSE
BEGIN
  UPDATE m SET status = N'Retired', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.obligation_requirement_release_map m
  JOIN #undo_id u ON u.obligation_id = m.obligation_id
  WHERE m.status = N'Active';
  SET @n_map = @@ROWCOUNT;

  UPDATE e SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.requirement_obligation_evidence e
  JOIN #undo_id u ON u.obligation_id = e.obligation_id
  WHERE e.status = N'Active';
  SET @n_evid = @@ROWCOUNT;

  UPDATE d SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.obligation_state_rule d JOIN #undo_id u ON u.obligation_id = d.obligation_id
  WHERE d.status = N'Active';
  SET @n_detail = @@ROWCOUNT;
  UPDATE d SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.obligation_execution_spec d JOIN #undo_id u ON u.obligation_id = d.obligation_id
  WHERE d.status = N'Active';
  SET @n_detail = @n_detail + @@ROWCOUNT;
  UPDATE d SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.obligation_assurance_spec d JOIN #undo_id u ON u.obligation_id = d.obligation_id
  WHERE d.status = N'Active';
  SET @n_detail = @n_detail + @@ROWCOUNT;
  UPDATE d SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.obligation_event_response d JOIN #undo_id u ON u.obligation_id = d.obligation_id
  WHERE d.status = N'Active';
  SET @n_detail = @n_detail + @@ROWCOUNT;
  UPDATE d SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.obligation_constraint_rule d JOIN #undo_id u ON u.obligation_id = d.obligation_id
  WHERE d.status = N'Active';
  SET @n_detail = @n_detail + @@ROWCOUNT;

  UPDATE ro SET status = N'Retired', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.requirement_obligation ro
  JOIN #undo_id u ON u.obligation_id = ro.obligation_id
  WHERE ro.status <> N'Retired';
  SET @n_obl = @@ROWCOUNT;
END

COMMIT TRANSACTION;

PRINT CONCAT(N'063 rollback complete. Obligations ',
             CASE WHEN @hard_delete = 1 THEN N'deleted: ' ELSE N'retired: ' END, @n_obl,
             N'; typed detail: ', @n_detail,
             N'; evidence: ', @n_evid,
             N'; mapping rows: ', @n_map, N'.');
PRINT N'The ten evidence types 063 seeded are left in place on purpose -- see the header.';

-- Names from the list that were not found. Expected empty; a full list
-- means this was pointed at the wrong database.
SELECT Section = N'Not found', u.obligation_name
FROM #undo_obl u
WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.requirement_obligation ro
                 WHERE ro.obligation_name = u.obligation_name)
ORDER BY u.obligation_name;

-- The seeded evidence types, with how many ACTIVE evidence rows still use
-- each. A zero means nothing depends on it and it is safe to deactivate
-- by hand; anything above zero is in use, possibly by records authored
-- since the load.
SELECT Section = N'Evidence types seeded by 063 (left in place)',
       t.evidence_type_code, t.evidence_type_name, t.is_active,
       active_uses = (SELECT COUNT(*) FROM GRAC_New.requirement_obligation_evidence e
                      WHERE e.evidence_type_id = t.evidence_type_id AND e.status = N'Active')
FROM GRAC_New.evidence_type_master t
WHERE t.evidence_type_code IN (N'APPROVED-DOC', N'AUDIT-REPORT', N'CHECKLIST', N'COMMS-RECORD',
                               N'PLAN', N'REGISTER-EXTRACT', N'REPORT', N'SIGNED-APPROVAL',
                               N'SYSTEM-RECORD', N'TRAINING-RECORD')
ORDER BY t.evidence_type_name;

DROP TABLE #undo_obl;
DROP TABLE #undo_id;
END TRY
BEGIN CATCH
  IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
  IF OBJECT_ID('tempdb..#undo_obl') IS NOT NULL DROP TABLE #undo_obl;
  IF OBJECT_ID('tempdb..#undo_id')  IS NOT NULL DROP TABLE #undo_id;
  PRINT N'063 rollback FAILED and was itself rolled back. Nothing changed.';
  THROW;
END CATCH
GO
