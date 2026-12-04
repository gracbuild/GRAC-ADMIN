import re,sys
src=open(sys.argv[1],encoding='ascii',newline='').read()
lines=src.split('\r\n')
proc='\r\n'.join(lines[145:435])  # lines 146..436 (CREATE .. END)
assert proc.startswith('CREATE OR ALTER PROCEDURE dbo.cm_get_obligation_statement_map'), proc[:80]
assert proc.rstrip().endswith('END'), proc[-40:]
old_q='     q.status                PracticeStatus,\r\n'
assert proc.count(old_q)==1
new_proc=proc.replace(old_q, old_q+'     q.keywords              PracticeKeywords,          -- 094\r\n')
old_d="         rs.disposal_policy      AS 'Detail.disposalPolicy'\r\n"
assert new_proc.count(old_d)==1
ev=("         rs.disposal_policy      AS 'Detail.disposalPolicy',\r\n"
"\r\n"
"         -- 094: the obligation's Evidence Details grid (Obligation Master),\r\n"
"         -- nested as a JSON array.  JSON_QUERY keeps the '[]' fallback as JSON\r\n"
"         -- rather than an escaped string.\r\n"
"         JSON_QUERY(COALESCE((\r\n"
"           SELECT\r\n"
"             roe.evidence_type_id      EvidenceTypeId,\r\n"
"             et.evidence_type_name     EvidenceType,\r\n"
"             freq.option_label         Frequency,\r\n"
"             roe.evidence_cadence      EvidenceCadence,\r\n"
"             roe.retention_requirement RetentionRequirement,\r\n"
"             roe.remarks               Remarks\r\n"
"           FROM GRAC_New.requirement_obligation_evidence roe\r\n"
"           JOIN GRAC_New.evidence_type_master et ON et.evidence_type_id = roe.evidence_type_id\r\n"
"           LEFT JOIN GRAC_New.reference_option freq ON freq.reference_option_id = roe.frequency_id\r\n"
"           WHERE roe.obligation_id = ro.obligation_id\r\n"
"             AND roe.status = 'Active'\r\n"
"           ORDER BY et.display_order, et.evidence_type_name\r\n"
"           FOR JSON PATH\r\n"
"         ), N'[]')) AS EvidenceJson\r\n")
new_proc=new_proc.replace(old_d,ev)
head=r"""/*
  GRAC Repository Management - Part 094
  Practice details panel: practice keywords + obligation evidence.

  WHAT
  ----
  Source Structure and Source Statements list the Practices mapped to a
  statement.  Clicking one now opens a details panel: the practice, the
  obligations assigned to it for that statement (type + typed detail), and
  each obligation's evidence.  That panel reads 'statement-practice-obligations'
  (087/088), which lacked two things:

    PracticeKeywords  requirement.keywords
    EvidenceJson      per obligation, the active rows of
                      requirement_obligation_evidence (type, assurance
                      frequency, cadence, retention, remarks)

  Re-emits dbo.cm_get_obligation_statement_map from 088.  Only the
  'statement-practice-obligations' branch changes, and only by those two
  added columns.  The other branches are byte for byte 088.

  Prerequisites : 088 (this re-emits its procedure), 077 (evidence_cadence).
  Rerunnable    : yes -- CREATE OR ALTER, read-only, no data changes.
  Rollback      : 094_practice_details_panel_rollback.sql (restores 088's text).
  Front end     : wwwroot/js/repository.js, wwwroot/css/repository-actions.css

  FILE ENCODING: plain ASCII.
*/
SET NOCOUNT ON;
GO

IF OBJECT_ID('GRAC_New.requirement_obligation_evidence','U') IS NULL
   OR COL_LENGTH('GRAC_New.requirement_obligation_evidence','evidence_cadence') IS NULL
BEGIN
    RAISERROR('094 preflight failed: requirement_obligation_evidence.evidence_cadence is missing. Run 077 first.', 16, 1);
    SET NOEXEC ON;
END
GO

IF COL_LENGTH('GRAC_New.requirement','keywords') IS NULL
BEGIN
    RAISERROR('094 preflight failed: requirement.keywords is missing.', 16, 1);
    SET NOEXEC ON;
END
GO

IF OBJECT_ID('dbo.cm_get_obligation_statement_map','P') IS NULL
   OR NOT EXISTS(SELECT 1 FROM sys.sql_modules WHERE object_id = OBJECT_ID('dbo.cm_get_obligation_statement_map')
                 AND definition LIKE N'%statement-practice-options%')
BEGIN
    RAISERROR('094 preflight failed: cm_get_obligation_statement_map is older than 088. Run 088 first.', 16, 1);
    SET NOEXEC ON;
END
GO

"""
tail=r"""
GO
SET NOEXEC OFF;
GO

PRINT '094 complete. statement-practice-obligations now returns PracticeKeywords and EvidenceJson.';
GO

-- Smoke test (replace 28 with a statement id that has mappings):
-- EXEC dbo.cm_get_obligation_statement_map
--      @p_entity_type = N'statement-practice-obligations',
--      @p_payload = N'{"FrameworkStatementId": 28}';
"""
rb_head=r"""/*
  GRAC Repository Management - Part 094 ROLLBACK
  Restores dbo.cm_get_obligation_statement_map to the 088 text (drops
  PracticeKeywords and EvidenceJson).  Read-only procedure, no data to undo.
  The practice details panel keeps working; it just shows no keywords and
  "No evidence" for every obligation.

  Rerunnable : yes -- CREATE OR ALTER.
  FILE ENCODING: plain ASCII.
*/
SET NOCOUNT ON;
GO

"""
def crlf(s): return s.replace('\r\n','\n').replace('\n','\r\n')
open(sys.argv[2],'w',encoding='ascii',newline='').write(crlf(head)+new_proc+crlf(tail))
open(sys.argv[3],'w',encoding='ascii',newline='').write(crlf(rb_head)+proc+crlf(tail.replace("094 complete. statement-practice-obligations now returns PracticeKeywords and EvidenceJson.","094 rollback complete. cm_get_obligation_statement_map is back to 088.")))
print("ok")
