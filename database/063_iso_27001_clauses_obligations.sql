/* =====================================================================
   063_iso_27001_clauses_obligations.sql

   Bulk load of the ISO/IEC 27001:2022 Clause 4-10 Obligation catalogue.

   Source : GRAC_ISO27001_Clauses4-10_Practices_and_Obligations.xlsx
              sheet 'State'           ->  38 rows ->  19 Obligations
              sheet 'Execution'       ->  86 rows ->  43 Obligations
              sheet 'Assurance'       ->  28 rows ->  14 Obligations
              sheet 'Event Response'  ->  22 rows ->  11 Obligations
              sheet 'Constraint'      ->  12 rows ->   6 Obligations
              ----------------------------------------------------
                                         186 rows ->  93 Obligations
                                                      186 evidence specs

   Writes to:
     GRAC_New.evidence_type_master              10 new evidence types (see below)
     GRAC_New.requirement_obligation            93 parent rows
     GRAC_New.obligation_state_rule             19
     GRAC_New.obligation_execution_spec         43
     GRAC_New.obligation_assurance_spec         14
     GRAC_New.obligation_event_response         11
     GRAC_New.obligation_constraint_rule         6
     GRAC_New.requirement_obligation_evidence  186 (two per Obligation)
     GRAC_New.obligation_requirement_release_map   Practice + Release + Statement
     GRAC_New.audit_trace_event / _detail       one Add event per Obligation

   Prerequisites : 026 (taxonomy schema), 027 (type master), 033 (event
                   types + trigger mode), 062 (Practices + Statement
                   links). 062 MUST have run: every Obligation resolves
                   its Practice by Practice Name.
   Rerunnable    : yes. An Obligation whose Obligation Name already exists
                   is skipped whole -- parent, detail, evidence, mapping.
   Rollback      : 063_iso_27001_clauses_obligations_rollback.sql

   FILE ENCODING
   -------------
   Saved as UTF-8 with BOM. Open in SSMS normally, or run with:
   sqlcmd -f 65001 -i 063_iso_27001_clauses_obligations.sql
   All literals are N'' prefixed and embedded apostrophes are doubled.

   ONE OBLIGATION PER TWO SHEET ROWS
   ---------------------------------
   The workbook repeats an Obligation once per evidence type -- every one
   of the 93 carries exactly two evidence rows, so 186 rows in, 93
   Obligations out. The de-duplication is already done: #obl holds the 93
   distinct Obligations and #obl_evidence holds the 186 evidence specs
   keyed back by Obligation No.

   That split was verified before generating this file: outside the four
   evidence columns (Sl No, Evidence Type, Retention Period, Evidence
   Description) the duplicate rows are byte-identical, so nothing is lost
   by keeping the first. A validation below re-checks the count per
   Obligation and aborts if the workbook is ever regenerated differently.

   HOW AN OBLIGATION IS IDENTIFIED
   -------------------------------
   By obligation_name. requirement_obligation has no code column, and all
   93 names in the workbook are distinct (checked at generation and again
   below), so the name is the natural key for the skip test and for
   rejoining a parent to its typed detail.

   The sheet's own Obligation No (OBG-559 ... OBG-651) is NOT a key -- there
   is no column for it -- but it is preserved in requirement_obligation.remarks
   so any row can be traced back to the spreadsheet.

   EVIDENCE TYPES ARE SEEDED, NOT MAPPED
   -------------------------------------
   Ten of the eleven evidence types in the workbook do not exist in
   evidence_type_master, which currently holds a different vocabulary
   (Approval Record, Audit Log, Configuration Export, Incident Report,
   Meeting Minutes, Policy Document, Procedure Document, Review Register,
   System Report, System Screenshot). Only 'Meeting minutes' matches, and
   only case-insensitively.

   Section 1 seeds the ten missing ones rather than bending them onto the
   existing vocabulary, because the honest mappings run out: Approved
   document, Audit report, Signed approval and Register extract have
   plausible equivalents, but Checklist, Plan, Communication record and
   Training record have none, and a load that silently files a training
   record as a 'Policy Document' is worse than one extra master row.

   The seed is idempotent and case-insensitive, so 'Meeting minutes' does
   NOT create a second 'Meeting Minutes'.

   FREQUENCIES ARE MAPPED, WITH THE SHEET TEXT KEPT
   ------------------------------------------------
   execution_frequency_id and assurance_frequency_id are foreign keys into
   reference_option(frequency-types), which holds Daily, Weekly, Monthly,
   Quarterly, Half-Yearly, Annual, Event Driven, Continuous, Custom. The
   workbook writes prose. #freq_map below is the whole translation:

       Annually                                    -> Annual
       At least annually                           -> Annual
       Annually, to the schedule set in the
         internal audit programme                  -> Annual
       Quarterly                                   -> Quarterly
       Monthly                                     -> Monthly
       Continuous, reviewed annually               -> Continuous
       On each audit / occurrence / review /
         plan issue / policy issue                 -> Event Driven
       N/A                                         -> NULL

   Every mapping loses wording, so the exact sheet text is written into the
   typed detail's remarks. Nothing the author wrote is discarded; it simply
   stops being a foreign key. A frequency value that is NOT in this table
   aborts the load rather than silently becoming NULL -- which is the point
   of having the table at all.

   FIELDS THE FORM NO LONGER SHOWS ARE STILL LOADED
   ------------------------------------------------
   Trigger Condition and Responsible Party (Execution), Scope and Assurance
   Party (Assurance), Escalation Path (Event Response), Scope and Exception
   Policy (Constraint) were hidden from the Obligation Master screen. The
   columns still exist and still round-trip on save, and the workbook
   carries authored values for them, so they are loaded. Dropping data the
   author wrote because a screen stopped showing it would be the wrong call
   to make silently -- if the intent is to retire those columns, that is a
   migration that nulls them, not an omission here.

   ASSURANCE TRIGGER
   -----------------
   Two of the fourteen Assurance obligations are event driven -- OBG-609
   and OBG-613, both People / Onboarding, SLA 30 and 14 days. The other
   twelve are Scheduled and carry 'N/A' in Event Domain and Event; those
   are loaded with event_type_id NULL, not with a fabricated event.

   The two event-driven rows require People / Onboarding to exist in
   event_type_master as a domain with that leaf. If it does not, the load
   aborts and names it -- rather than silently writing a Scheduled spec
   with no frequency, which would violate ck_cm_assurance_spec_trigger.

   MAKER-CHECKER
   -------------
   'obligations' is registered with is_maker_checker = 1. This is a
   controlled bulk load and writes directly, exactly as 054 does, and
   records the same audit_trace entries an interactive Add would.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

-- Stale temp tables -- separate batch, same reason as 062's header note.
IF OBJECT_ID('tempdb..#obl')          IS NOT NULL DROP TABLE #obl;
IF OBJECT_ID('tempdb..#obl_evidence') IS NOT NULL DROP TABLE #obl_evidence;
IF OBJECT_ID('tempdb..#freq_map')     IS NOT NULL DROP TABLE #freq_map;
IF OBJECT_ID('tempdb..#ev_seed')      IS NOT NULL DROP TABLE #ev_seed;
IF OBJECT_ID('tempdb..#key')          IS NOT NULL DROP TABLE #key;
GO

BEGIN TRY
BEGIN TRANSACTION;

-- ---------------------------------------------------------------
-- Configuration
-- ---------------------------------------------------------------
DECLARE @by            NVARCHAR(100) = N'build@grac.in';
DECLARE @seed_evidence BIT           = 1;  -- 0 = abort instead of seeding missing evidence types

DECLARE @release_id    BIGINT, @release_count INT;
DECLARE @type_state BIGINT, @type_exec BIGINT, @type_assur BIGINT,
        @type_event BIGINT, @type_constr BIGINT;
DECLARE @ins_obl INT = 0, @ins_state INT = 0, @ins_exec INT = 0, @ins_assur INT = 0,
        @ins_event INT = 0, @ins_constr INT = 0, @ins_evid INT = 0, @ins_map INT = 0,
        @ins_evtype INT = 0;
DECLARE @missing NVARCHAR(4000), @error NVARCHAR(4000);

-- ---------------------------------------------------------------
-- Preflight
-- ---------------------------------------------------------------
IF SCHEMA_ID('GRAC_New') IS NULL
    THROW 50500, 'Schema GRAC_New is missing. Run 001 first.', 1;
IF OBJECT_ID('GRAC_New.requirement_obligation','U') IS NULL
    THROW 50501, 'GRAC_New.requirement_obligation is missing. Run 001 first.', 1;
IF OBJECT_ID('GRAC_New.obligation_type_master','U') IS NULL
    THROW 50502, 'GRAC_New.obligation_type_master is missing. Run 026/027 first.', 1;
IF OBJECT_ID('GRAC_New.obligation_state_rule','U') IS NULL
    THROW 50503, 'The taxonomy detail tables are missing. Run 026 first.', 1;
IF OBJECT_ID('GRAC_New.obligation_requirement_release_map','U') IS NULL
    THROW 50504, 'GRAC_New.obligation_requirement_release_map is missing. Run 019 first.', 1;

SELECT @type_state  = MAX(CASE WHEN type_code = N'State'         THEN obligation_type_id END),
       @type_exec   = MAX(CASE WHEN type_code = N'Execution'     THEN obligation_type_id END),
       @type_assur  = MAX(CASE WHEN type_code = N'Assurance'     THEN obligation_type_id END),
       @type_event  = MAX(CASE WHEN type_code = N'EventResponse' THEN obligation_type_id END),
       @type_constr = MAX(CASE WHEN type_code = N'Constraint'    THEN obligation_type_id END)
FROM GRAC_New.obligation_type_master
WHERE status = N'Active';

IF @type_state IS NULL OR @type_exec IS NULL OR @type_assur IS NULL
   OR @type_event IS NULL OR @type_constr IS NULL
BEGIN
  SET @error = N'One or more obligation types (State, Execution, Assurance, EventResponse, Constraint) are missing or inactive in obligation_type_master. Run 027 first.';
  THROW 50505, @error, 1;
END

-- ---------------------------------------------------------------
-- Staging
-- ---------------------------------------------------------------
CREATE TABLE #obl(
  seq                      INT           NOT NULL PRIMARY KEY,
  sheet_obligation_no      NVARCHAR(40)  NOT NULL,
  type_code                NVARCHAR(40)  NOT NULL,
  practice_name            NVARCHAR(300) NOT NULL,
  obligation_name          NVARCHAR(500) NOT NULL,
  obligation_desc          NVARCHAR(MAX) NULL,
  keywords                 NVARCHAR(MAX) NULL,
  -- State
  attribute                NVARCHAR(250) NULL,
  operator                 NVARCHAR(30)  NULL,
  state_value              NVARCHAR(500) NULL,
  unit                     NVARCHAR(50)  NULL,
  tolerance                NVARCHAR(200) NULL,
  -- Execution
  action                   NVARCHAR(1000) NULL,
  execution_frequency_text NVARCHAR(250) NULL,
  trigger_condition        NVARCHAR(500) NULL,
  responsible_party        NVARCHAR(250) NULL,
  due_within               NVARCHAR(120) NULL,
  -- Assurance
  verification_method      NVARCHAR(500) NULL,
  assurance_scope          NVARCHAR(500) NULL,
  assurance_party          NVARCHAR(250) NULL,
  trigger_mode             NVARCHAR(40)  NULL,
  event_domain             NVARCHAR(200) NULL,
  event_name               NVARCHAR(200) NULL,
  sla_days                 INT           NULL,
  assurance_frequency_text NVARCHAR(250) NULL,
  -- Event Response
  trigger_event            NVARCHAR(500)  NULL,
  response_action          NVARCHAR(1000) NULL,
  sla_value                INT            NULL,
  sla_unit                 NVARCHAR(30)   NULL,
  escalation_path          NVARCHAR(500)  NULL,
  -- Constraint
  prohibited_condition     NVARCHAR(1000) NULL,
  constraint_scope         NVARCHAR(500)  NULL,
  exception_policy         NVARCHAR(500)  NULL);

CREATE TABLE #obl_evidence(
  seq                 INT           NOT NULL PRIMARY KEY,
  sheet_obligation_no NVARCHAR(40)  NOT NULL,
  evidence_type_name  NVARCHAR(160) NULL,
  retention_period    NVARCHAR(250) NULL,
  evidence_details    NVARCHAR(MAX) NULL);

INSERT #obl
  (seq,sheet_obligation_no,type_code,practice_name,obligation_name,obligation_desc,keywords,attribute,operator,state_value,unit,tolerance,action,execution_frequency_text,trigger_condition,responsible_party,due_within,verification_method,assurance_scope,assurance_party,trigger_mode,event_domain,event_name,sla_days,assurance_frequency_text,trigger_event,response_action,sla_value,sla_unit,escalation_path,prohibited_condition,constraint_scope,exception_policy) VALUES
  (1,N'OBG-562',N'State',N'Interested party and requirement identification',N'Every identified requirement carries a recorded ISMS disposition',N'Each requirement recorded in the interested party register carries an explicit disposition - addressed through the ISMS, addressed by another mechanism with that mechanism named, or not applicable with the reasoning recorded. A requirement entered without a disposition is an incomplete record and is reported as such.',N'requirement disposition, register completeness, coverage',N'interested_party_register.requirements_with_recorded_disposition',N'=',N'100',N'Percent',N'None; measured at the close of each register review',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (2,N'OBG-565',N'State',N'ISMS scope definition and maintenance',N'The ISMS scope statement is available as documented information and is current',N'An approved ISMS scope statement exists as documented information, is available to auditors and interested parties as appropriate, and its most recent approval is no older than the review cycle. An expired scope statement is treated as a nonconformity under PR-416.',N'scope currency, documented information, scope approval age',N'isms_scope_statement.age_since_approval',N'<=',N'12',N'Months',N'1 month, where the review is scheduled and in progress',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (3,N'OBG-574',N'State',N'Information security policy content and external availability',N'The information security policy contains the four required elements',N'The approved information security policy is appropriate to the purpose of the organisation and contains, identifiably, information security objectives or the framework for setting them, a commitment to satisfy applicable requirements related to information security, and a commitment to continual improvement of the information security management system. A policy missing any of these is not fit for issue.',N'policy content, objectives framework, compliance commitment, improvement commitment',N'information_security_policy.required_content_elements_present',N'=',N'4',N'Elements',N'None. The four elements are appropriateness to purpose, objectives or objective-setting framework, commitment to applicable requirements, and commitment to continual improvement.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (4,N'OBG-577',N'State',N'Assignment of ISMS conformity and performance reporting authority',N'Neither ISMS authority is vacant',N'Both assigned ISMS authorities - conformity and performance reporting - are held at all times by a named, currently engaged role holder. A vacancy in either is a live gap in the management system and is treated as such, not as an administrative delay.',N'authority vacancy, named holder, continuity of accountability',N'isms_assigned_authorities.vacant_count',N'=',N'0',N'Roles',N'An interim holder recorded in writing satisfies this obligation; an unfilled authority does not.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (5,N'OBG-582',N'State',N'Determination and planning of ISMS risks and opportunities',N'Every determined risk or opportunity has a planned action, an owner and a date',N'No entry on the ISMS risks and opportunities register stands without a planned action, a named owner, a target completion date and a stated method for evaluating the effectiveness of the action. An entry lacking any of these is incomplete and is reported at the next management review.',N'register completeness, planned action, owner, target date',N'isms_risk_opportunity_register.entries_missing_action_owner_or_date',N'=',N'0',N'Entries',N'None. An entry deliberately carried forward without action must record that decision and its rationale as the planned action.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (6,N'OBG-585',N'State',N'Information security risk criteria definition and maintenance',N'Risk acceptance criteria are approved, current and name the accepting authority',N'The information security risk acceptance criteria in force are approved, were approved within the review cycle, and state for each risk level the authority permitted to accept a risk at that level. Criteria that have lapsed, or that do not name an accepting authority, cannot support a valid acceptance decision.',N'criteria currency, acceptance authority, delegation, approval age',N'risk_acceptance_criteria.age_since_approval',N'<=',N'12',N'Months',N'1 month, where the review is scheduled and in progress. No tolerance applies to the requirement to name the accepting authority.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (7,N'OBG-587',N'State',N'Information security risk assessment process definition',N'Every risk on the register has a named owner and a determined risk level',N'Each risk recorded on the information security risk register carries the name of its risk owner and a risk level determined by applying the approved analysis method to an assessed consequence and an assessed likelihood. A risk with no owner cannot be treated or accepted, and a risk with no determined level cannot be prioritised.',N'risk register completeness, risk owner, risk level, prioritisation',N'information_security_risk_register.entries_missing_owner_or_level',N'=',N'0',N'Risks',N'None. A newly identified risk may sit unanalysed for up to 10 working days before it counts against this obligation.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (8,N'OBG-593',N'State',N'Statement of Applicability production and maintenance',N'Every Annex A control carries a decision and a justification',N'The Statement of Applicability records, for every one of the 93 controls in Annex A of ISO/IEC 27001:2022, an explicit decision to include or exclude, and a justification for that decision. A control left blank, or marked with a decision but no justification, is an incomplete Statement of Applicability.',N'SoA completeness, 93 controls, decision, justification',N'statement_of_applicability.annex_a_controls_with_decision_and_justification',N'=',N'93',N'Controls',N'None. Where a control is included, the justification must also state whether it is implemented.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (9,N'OBG-599',N'State',N'Information security objective setting and tracking',N'Every objective carries a complete achievement plan',N'Each information security objective records what will be done, what resources will be required, who is responsible, when it will be completed and how the results will be evaluated. An objective without all five is a statement of intent rather than a planned objective and cannot be monitored meaningfully.',N'objective planning, what resources who when evaluation, plan completeness',N'information_security_objectives.entries_with_all_five_planning_fields',N'=',N'100',N'Percent',N'None. Where an objective is a maintained standard rather than a project, the completion date may be expressed as the review date.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (10,N'OBG-607',N'State',N'ISMS competence determination and closure of competence gaps',N'Every person in a security-relevant role has evidenced competence',N'Each person doing work under the organisation''s control in a role that affects information security performance has documented information retained as evidence of their competence against the profile for that role - education, training or experience, or a combination of them.',N'competence evidence, personnel records, role coverage, qualification',N'security_relevant_roles.personnel_with_evidenced_competence',N'=',N'100',N'Percent',N'A person newly appointed to a role may be counted as compliant for up to 30 days while the competence action under OBG-608 is in progress.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL);
INSERT #obl
  (seq,sheet_obligation_no,type_code,practice_name,obligation_name,obligation_desc,keywords,attribute,operator,state_value,unit,tolerance,action,execution_frequency_text,trigger_condition,responsible_party,due_within,verification_method,assurance_scope,assurance_party,trigger_mode,event_domain,event_name,sla_days,assurance_frequency_text,trigger_event,response_action,sla_value,sla_unit,escalation_path,prohibited_condition,constraint_scope,exception_policy) VALUES
  (11,N'OBG-612',N'State',N'Information security awareness for persons working under the organisation''s control',N'Awareness completion reaches the required level',N'Information security awareness completion across the in-scope population reaches the required level within the completion window set for each cycle. Persistent non-completion is treated as a nonconformity for the individuals concerned rather than absorbed into the completion figure.',N'awareness completion, completion rate, coverage, non-completion',N'information_security_awareness.completion_rate_within_window',N'>=',N'95',N'Percent',N'Measured 30 days after the end of the assignment window. Long-term absentees are excluded from the denominator and assigned on return.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (12,N'OBG-615',N'State',N'ISMS communication planning and delivery',N'Every planned communication states content, timing, audience and channel',N'Each entry in the ISMS communication plan states what is to be communicated, when it is to be communicated, with whom it is to be communicated and how it is to be communicated. An entry missing any of the four cannot be executed reliably or evidenced afterwards.',N'communication plan completeness, four attributes, executable plan',N'isms_communication_plan.entries_with_all_four_attributes',N'=',N'100',N'Percent',N'None. For event-driven communications, the timing attribute is expressed as the trigger and the interval within which the communication must follow it.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (13,N'OBG-617',N'State',N'Creation and approval of ISMS documented information',N'Every controlled ISMS document carries complete identification metadata',N'Each document within the controlled ISMS documented information set carries a title, a unique reference, a version, an issue or effective date, a named author or owner, and a recorded approval. A document missing any of these cannot be reliably cited, superseded or audited.',N'document metadata, identification, version control, ownership, approval record',N'controlled_isms_documents.records_with_complete_identification_metadata',N'=',N'100',N'Percent',N'None. Draft documents not yet issued are excluded from the population until first issue.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (14,N'OBG-627',N'State',N'Periodic and change-triggered information security risk assessment',N'The current risk assessment is no older than the planned interval',N'The most recent completed information security risk assessment covering the ISMS scope is no older than the planned interval. An assessment older than that no longer supports the Statement of Applicability, the treatment plan or the objectives that rest on it.',N'assessment currency, planned interval, staleness, dependency',N'information_security_risk_assessment.age_since_completion',N'<=',N'12',N'Months',N'1 month, where the next assessment is scheduled and in progress.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (15,N'OBG-629',N'State',N'Implementation and tracking of the risk treatment plan',N'No risk treatment action is overdue without a re-approved date',N'Every action in the information security risk treatment plan is either within its approved target date, completed, or carries a revised target date re-approved by the risk owner together with acceptance of the interim residual risk. An action silently past its date is an untreated risk presented as a treated one.',N'overdue actions, re-approval, interim residual risk, plan integrity',N'risk_treatment_plan.overdue_actions_without_reapproved_date',N'=',N'0',N'Actions',N'None. An action within 10 working days of its target date and with a re-approval in progress is reported separately rather than counted.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (16,N'OBG-632',N'State',N'Definition of the information security measurement programme',N'Every measure defines its method, timing, performer, analysis point and analyst',N'Each measure in the information security measurement plan records what is measured, the method by which it is measured, when the measurement is performed, who performs it, when the result is analysed and evaluated, and who analyses and evaluates it. A measure missing any of these cannot produce a result that is valid, comparable or defensible.',N'measure definition, six attributes, validity, comparability',N'information_security_measurement_plan.measures_with_all_six_attributes',N'=',N'100',N'Percent',N'None. Where the performer and the analyst are the same role, that must be stated explicitly rather than left blank.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (17,N'OBG-636',N'State',N'Internal audit programme establishment and maintenance',N'The audit programme covers the whole ISMS across its cycle',N'Every ISMS process and every control recorded as applicable in the Statement of Applicability is scheduled for internal audit at least once within the audit programme cycle. Coverage that leaves any applicable control unaudited across a full cycle cannot support a statement that the ISMS is effectively implemented and maintained.',N'audit coverage, programme cycle, applicable controls, completeness',N'internal_audit_programme.isms_scope_covered_per_cycle',N'=',N'100',N'Percent',N'None. Coverage is measured against the ISMS process map and the applicable controls in the current Statement of Applicability.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (18,N'OBG-642',N'State',N'ISMS management review by top management',N'The management review pack contains every required input',N'The management review considers all of the inputs required by ISO/IEC 27001 Clause 9.3.2 - the status of actions from previous reviews; changes in external and internal issues; changes in the needs and expectations of interested parties; feedback on information security performance including trends in nonconformities and corrective actions, monitoring and measurement results, audit results and fulfilment of objectives; feedback from interested parties; the results of risk assessment and the status of the risk treatment plan; and opportunities for continual improvement.',N'review inputs, clause 9.3.2, pack completeness, required agenda',N'management_review_pack.required_inputs_present',N'=',N'7',N'Inputs',N'None. An input with nothing to report is presented as such with that stated, rather than omitted.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (19,N'OBG-648',N'State',N'Nonconformity reaction and correction',N'Every nonconformity record is complete',N'Each nonconformity record retains the nature of the nonconformity and any subsequent actions taken, and the results of any corrective action. A record that names the failure but not what was done about it, or what the result was, cannot evidence the requirement of Clause 10.2 f) and g).',N'nonconformity record, documentation completeness, actions taken, corrective action results',N'nonconformity_register.records_with_nature_actions_and_results',N'=',N'100',N'Percent',N'An open nonconformity is compliant while it records the nature and the actions in progress; the results field becomes mandatory on closure.',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (20,N'OBG-559',N'Execution',N'ISMS context determination and maintenance',N'Determination and recording of ISMS internal and external issues',N'Determine the external and internal issues relevant to the organisation''s purpose that affect its ability to achieve the intended outcomes of the ISMS, and record each issue in the ISMS context register with its category, its effect on the ISMS, and the ISMS element it bears on. The determination is performed on a planned cycle and its output is an input to ISMS planning under 6.1.1 and to management review under 9.3.2 b).',N'context determination, internal issues, external issues, context register',NULL,NULL,NULL,NULL,NULL,N'Review and update the ISMS context register, recording each external and internal issue, its category, its effect on the ISMS and the date of determination.',N'Annually',N'Annual ISMS planning cycle, and ahead of each management review',N'ISMS Manager',N'Within 30 days of the planning cycle start date',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL);
INSERT #obl
  (seq,sheet_obligation_no,type_code,practice_name,obligation_name,obligation_desc,keywords,attribute,operator,state_value,unit,tolerance,action,execution_frequency_text,trigger_condition,responsible_party,due_within,verification_method,assurance_scope,assurance_party,trigger_mode,event_domain,event_name,sla_days,assurance_frequency_text,trigger_event,response_action,sla_value,sla_unit,escalation_path,prohibited_condition,constraint_scope,exception_policy) VALUES
  (21,N'OBG-561',N'Execution',N'Interested party and requirement identification',N'Identification of interested parties and their information security requirements',N'Identify the interested parties relevant to the ISMS and the requirements of those parties that are relevant to information security, including legal, statutory, regulatory and contractual obligations, and record in the interested party register the party, the requirement, its source document or clause, the owner of the relationship, and the explicit decision on whether the requirement will be addressed through the ISMS.',N'interested parties, stakeholder requirements, legal register, contractual obligations',NULL,NULL,NULL,NULL,NULL,N'Review and update the interested party register, capturing each party, each relevant requirement, its source and the decision on whether it is addressed through the ISMS.',N'Annually',N'Annual ISMS planning cycle',N'ISMS Manager with Legal and Compliance',N'Within 30 days of the planning cycle start date',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (22,N'OBG-564',N'Execution',N'ISMS scope definition and maintenance',N'Determination and documentation of the ISMS scope',N'Determine the boundaries and applicability of the ISMS and record them in an approved scope statement that considers the issues of 4.1, the requirements of 4.2, and the interfaces and dependencies between activities performed by the organisation and those performed by other organisations. The statement names the organisational units, locations, processes, services, information and technology within the boundary, and describes each interface across it.',N'ISMS scope, scope statement, boundaries, interfaces, dependencies',NULL,NULL,NULL,NULL,NULL,N'Determine and document the ISMS boundaries and applicability, describe each interface and dependency with out-of-scope or third-party activity, and obtain approval of the scope statement.',N'Annually',N'Annual ISMS planning cycle, and on any change to organisational boundaries, locations or outsourced services',N'ISMS Manager, approved by top management',N'Within 30 days of the planning cycle start date',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (23,N'OBG-568',N'Execution',N'ISMS process establishment and interaction mapping',N'Establishment and maintenance of the ISMS process map',N'Establish, implement and maintain the processes needed for the ISMS and their interactions, recording for each process its name, purpose, owner, inputs, outputs, the processes it hands to and receives from, and the criteria by which it is judged to be operating as intended. The process map is held as documented information and reviewed on a planned cycle.',N'ISMS processes, process map, process interaction, process owner, process criteria',NULL,NULL,NULL,NULL,NULL,N'Maintain the ISMS process map, confirming for each process its owner, inputs, outputs, interactions and operating criteria, and update it where processes have changed.',N'Annually',N'Annual ISMS planning cycle, and on any planned ISMS change affecting a process',N'ISMS Manager',N'Within 45 days of the planning cycle start date',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (24,N'OBG-570',N'Execution',N'Top management leadership and commitment to the ISMS',N'Integration of ISMS requirements into business processes',N'When a business process relevant to the ISMS is designed, materially changed or newly outsourced, the applicable ISMS requirements are built into it rather than added afterwards. The integration is evidenced by the ISMS requirements appearing in the process design, the process criteria, or the contract, and by the ISMS function having been consulted before the process goes live.',N'process integration, business process, ISMS requirements, design stage involvement',NULL,NULL,NULL,NULL,NULL,N'Ensure that applicable ISMS requirements are incorporated into the design or change of business processes relevant to the ISMS, and record the ISMS input given.',N'On each occurrence',N'Design or material change of a business process relevant to the ISMS, including a decision to outsource it',N'Process Owner, with the ISMS Manager',N'Before the process or change goes live',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (25,N'OBG-571',N'Execution',N'Top management leadership and commitment to the ISMS',N'Top management communication on the importance of information security',N'Top management communicates to the organisation the importance of effective information security management and of conforming to ISMS requirements, directs and supports the persons contributing to ISMS effectiveness, and promotes continual improvement. The communication is attributable to top management rather than issued on their behalf without their name.',N'management communication, tone from the top, conformity, continual improvement',NULL,NULL,NULL,NULL,NULL,N'Issue a communication from top management on the importance of information security management and conformity to ISMS requirements, and record its content, audience and date.',N'At least annually',N'Annual communication cycle, on material change to the ISMS, and following a significant incident or adverse audit result',N'Top management',N'Within the communication window defined in the ISMS communication plan',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (26,N'OBG-573',N'Execution',N'Top management leadership and commitment to the ISMS',N'Support to other management roles in exercising information security leadership',N'Top management supports other relevant management roles in demonstrating leadership for information security within their own areas of responsibility, by setting the expectation, providing the material and guidance they need, and holding them to it through the normal management cycle.',N'distributed leadership, management roles, area responsibility, cascade',NULL,NULL,NULL,NULL,NULL,N'Confirm with each relevant management role their information security leadership expectations for the period, provide the supporting material, and review delivery against them.',N'Annually',N'Annual objective setting cycle, and on appointment of a new manager to a relevant role',N'Top management, supported by the ISMS Manager',N'Within 60 days of the start of the objective setting cycle',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (27,N'OBG-575',N'Execution',N'Information security policy content and external availability',N'Release of the information security policy to interested parties',N'Determine which interested parties should have access to the information security policy and in what form, record the decision and its reasoning, and make the policy available accordingly - as a published version, a version released under agreement, or a summary where the full policy cannot be released. The decision is reviewed whenever the policy is reissued.',N'policy availability, external release, interested parties, published policy',NULL,NULL,NULL,NULL,NULL,N'Review and record the decision on availability of the information security policy to each category of interested party, and publish or release the policy in the agreed form.',N'On each policy issue',N'Issue or reissue of the information security policy, and on request from an interested party entitled to it',N'ISMS Manager, approved by top management',N'Within 15 days of policy approval',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (28,N'OBG-576',N'Execution',N'Assignment of ISMS conformity and performance reporting authority',N'Written assignment of the ISMS conformity and reporting authorities',N'Top management assigns in writing, to named roles, the responsibility and authority for ensuring that the ISMS conforms to the requirements of ISO/IEC 27001, and for reporting on the performance of the ISMS to top management. The assignment records the role, the named holder, the date, the scope of the authority and the reporting line, and is reissued on any change.',N'ISMS authority, conformity accountability, performance reporting, written assignment',NULL,NULL,NULL,NULL,NULL,N'Issue or reconfirm the written assignment of the ISMS conformity authority and the ISMS performance reporting authority to named role holders.',N'Annually',N'Annual governance cycle, and on change of holder, role or reporting line',N'Top management',N'Within 30 days of the governance cycle start date, or within 10 working days of a change',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (29,N'OBG-579',N'Execution',N'Communication of information security roles and authorities',N'Communication of information security responsibilities and authorities',N'Communicate within the organisation the responsibilities and authorities for roles relevant to information security, so that role holders know what they are accountable for and what they may decide, and so that others know where to take a decision. Communication occurs on assignment, on change, and on a planned cycle, through the channels set in the ISMS communication plan.',N'role communication, responsibilities, authorities, accountability, decision rights',NULL,NULL,NULL,NULL,NULL,N'Communicate the current information security responsibilities and authorities to role holders and to the wider organisation as defined in the ISMS communication plan.',N'At least annually',N'Assignment or change of a role relevant to information security, and the annual communication cycle',N'ISMS Manager, with the line manager for the role',N'Within 10 working days of assignment or change; otherwise within the annual cycle',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (30,N'OBG-581',N'Execution',N'Determination and planning of ISMS risks and opportunities',N'Determination of ISMS risks and opportunities and planning of actions',N'Taking account of the issues determined under 4.1 and the requirements determined under 4.2, determine the risks and opportunities that need to be addressed so that the ISMS achieves its intended outcomes, prevents or reduces undesired effects and achieves continual improvement. For each, plan the action to address it, how the action will be integrated into and implemented within the ISMS processes, and how its effectiveness will be evaluated.',N'risks and opportunities, ISMS planning, action planning, integration, effectiveness evaluation',NULL,NULL,NULL,NULL,NULL,N'Determine and record the ISMS risks and opportunities, and for each record the planned action, the ISMS process into which it will be integrated, the owner, the target date and the method by which its effectiveness will be evaluated.',N'Annually',N'Annual ISMS planning cycle, and on material change to the ISMS context, scope or objectives',N'ISMS Manager, endorsed by top management',N'Within 60 days of the planning cycle start date',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL);
INSERT #obl
  (seq,sheet_obligation_no,type_code,practice_name,obligation_name,obligation_desc,keywords,attribute,operator,state_value,unit,tolerance,action,execution_frequency_text,trigger_condition,responsible_party,due_within,verification_method,assurance_scope,assurance_party,trigger_mode,event_domain,event_name,sla_days,assurance_frequency_text,trigger_event,response_action,sla_value,sla_unit,escalation_path,prohibited_condition,constraint_scope,exception_policy) VALUES
  (31,N'OBG-584',N'Execution',N'Information security risk criteria definition and maintenance',N'Establishment and maintenance of information security risk criteria',N'Establish and maintain the information security risk criteria, comprising the risk acceptance criteria and the criteria for performing information security risk assessments. The criteria state the consequence and likelihood scales, the derivation of risk level, the threshold at or below which risk may be accepted, the authority permitted to accept risk at each level, and the circumstances that require an assessment to be performed.',N'risk criteria, acceptance criteria, risk scales, acceptance authority, assessment triggers',NULL,NULL,NULL,NULL,NULL,N'Review, update and obtain approval of the information security risk criteria, including the acceptance thresholds and the acceptance authority at each risk level.',N'Annually',N'Annual ISMS planning cycle, on material change to the risk profile or organisational risk appetite, and following any significant incident',N'ISMS Manager, approved by top management or the risk committee',N'Within 30 days of the planning cycle start date',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (32,N'OBG-586',N'Execution',N'Information security risk assessment process definition',N'Definition and retention of the information security risk assessment process',N'Define, document and retain the information security risk assessment process. The process covers identification of risks to the confidentiality, integrity and availability of information within the ISMS scope, identification of risk owners, analysis by consequence and likelihood leading to a determined risk level, and evaluation against the risk criteria leading to a treatment priority. It is written so that repeated assessments by different assessors produce consistent, valid and comparable results.',N'risk assessment process, methodology, CIA, risk owner, consistency, comparability',NULL,NULL,NULL,NULL,NULL,N'Define, document, approve and retain the information security risk assessment process, including its identification, analysis and evaluation steps and the rules that make repeated assessments comparable.',N'Annually',N'Annual ISMS planning cycle, and on change to the risk criteria or to the assessment tooling',N'ISMS Manager, approved by top management or the risk committee',N'Within 45 days of the planning cycle start date',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (33,N'OBG-590',N'Execution',N'Risk treatment option selection and control determination',N'Selection of risk treatment options and determination of necessary controls',N'For each risk prioritised for treatment, select the treatment option - modify, retain, avoid or share - taking account of the risk assessment results, and determine all of the controls necessary to implement the option chosen. Controls may be designed by the organisation or taken from any source. The selection and the resulting control set are recorded against the risk.',N'risk treatment options, control determination, modify retain avoid share, control selection',NULL,NULL,NULL,NULL,NULL,N'Select the treatment option for each prioritised risk and determine and record the full set of controls necessary to implement it.',N'On each occurrence',N'Completion of a risk assessment, or a change in the assessed level of an existing risk',N'Risk Owner, supported by the ISMS Manager',N'Within 30 days of the risk assessment being concluded',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (34,N'OBG-591',N'Execution',N'Risk treatment option selection and control determination',N'Comparison of determined controls against Annex A',N'Compare the controls determined as necessary with the controls listed in Annex A of ISO/IEC 27001:2022, and record the comparison, to verify that no necessary control has been omitted. Annex A is used as a completeness check, not as a starting list; controls determined from other sources remain valid and are recorded alongside.',N'Annex A comparison, control omission check, completeness, control sources',NULL,NULL,NULL,NULL,NULL,N'Perform and record the comparison of the determined control set against all Annex A controls, identifying any Annex A control that should have been determined as necessary and was not.',N'Annually',N'Completion or material revision of risk treatment, and the annual ISMS planning cycle',N'ISMS Manager',N'Within 30 days of the risk treatment being concluded',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (35,N'OBG-592',N'Execution',N'Statement of Applicability production and maintenance',N'Production and maintenance of the Statement of Applicability',N'Produce and maintain the Statement of Applicability containing the necessary controls, the justification for including each, whether each is implemented or not, and the justification for excluding any Annex A control. The Statement of Applicability is version controlled and approved, and is revised whenever the control set, the ISMS scope or the risk treatment decisions change.',N'Statement of Applicability, SoA, inclusion justification, exclusion justification, implementation status',NULL,NULL,NULL,NULL,NULL,N'Produce or revise the Statement of Applicability and obtain its approval, reflecting the current necessary controls, their justifications and their implementation status.',N'Annually',N'Change to the determined control set, the ISMS scope, or risk treatment decisions; and the annual ISMS planning cycle',N'ISMS Manager, approved by the ISMS authority holder and top management',N'Within 30 days of the triggering change, or within the annual cycle',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (36,N'OBG-595',N'Execution',N'Risk treatment plan formulation and risk owner approval',N'Formulation of the information security risk treatment plan',N'Formulate the information security risk treatment plan recording, for each risk being treated, the treatment option chosen, the controls to be implemented, the actions required, the resources needed, the responsible owner, the target completion date and the residual risk expected once treatment is complete.',N'risk treatment plan, RTP, actions, resources, target date, expected residual risk',NULL,NULL,NULL,NULL,NULL,N'Formulate or revise the information security risk treatment plan with the actions, owners, resources, dates and expected residual risk for each treated risk.',N'Annually',N'Completion or material revision of risk treatment, and the annual ISMS planning cycle',N'ISMS Manager, with each Risk Owner',N'Within 30 days of the treatment decisions being concluded',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (37,N'OBG-596',N'Execution',N'Risk treatment plan formulation and risk owner approval',N'Risk owner approval of the plan and acceptance of residual risk',N'Obtain the approval of the risk owners to the information security risk treatment plan and their explicit acceptance of the residual information security risks, and retain that approval as documented information. Approval names the individual, the risks covered, the residual level accepted and the date.',N'risk owner approval, residual risk acceptance, documented approval, accountability',NULL,NULL,NULL,NULL,NULL,N'Obtain and record the risk owners'' approval of the risk treatment plan and their acceptance of the residual risks arising from it.',N'On each plan issue',N'Issue or material revision of the information security risk treatment plan',N'ISMS Manager, obtaining approval from each Risk Owner',N'Within 15 working days of the plan being issued for approval',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (38,N'OBG-598',N'Execution',N'Information security objective setting and tracking',N'Establishment of information security objectives at relevant functions and levels',N'Establish information security objectives at the relevant functions and levels of the organisation. Objectives are consistent with the information security policy, measurable where practicable, and take account of applicable information security requirements and the results of risk assessment and risk treatment. They are retained as documented information and updated as appropriate.',N'information security objectives, objective setting, policy consistency, measurable, risk-informed',NULL,NULL,NULL,NULL,NULL,N'Establish, review and update the information security objectives for each relevant function and level, and record them as documented information.',N'Annually',N'Annual objective setting cycle, and on material change to the policy, the risk profile or the ISMS scope',N'ISMS Manager, approved by top management, with each Function Head',N'Within 45 days of the objective setting cycle start date',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (39,N'OBG-600',N'Execution',N'Information security objective setting and tracking',N'Communication of information security objectives',N'Communicate the information security objectives to the functions and levels responsible for achieving them, and to the wider organisation where relevant, so that those accountable know their target and those contributing know what they are contributing to. Communication is repeated on material change to an objective.',N'objective communication, cascade, function targets',NULL,NULL,NULL,NULL,NULL,N'Communicate the current information security objectives to the responsible functions and levels through the channels defined in the ISMS communication plan.',N'At least annually',N'Establishment or material change of an information security objective',N'ISMS Manager with each Function Head',N'Within 15 working days of the objectives being approved or changed',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (40,N'OBG-602',N'Execution',N'Planned change control for the ISMS',N'Planning and approval of changes to the ISMS',N'Where a need for change to the ISMS is determined, record before implementation the purpose of the change and its potential consequences, the ISMS elements affected, the resources required, the responsibilities for making and verifying the change, and the timing; and obtain approval from the appropriate authority. Implementation follows the approved plan and its completion is recorded.',N'ISMS change, change plan, change approval, change consequences, planned manner',NULL,NULL,NULL,NULL,NULL,N'Record the ISMS change plan - purpose, consequences, elements affected, resources, responsibilities and timing - obtain approval, implement to the plan and record completion.',N'On each occurrence',N'A need for change to the ISMS scope, policy, risk criteria, processes, roles, objectives or control set is determined',N'Change initiator, approved by the ISMS authority holder',N'Before the change takes effect',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL);
INSERT #obl
  (seq,sheet_obligation_no,type_code,practice_name,obligation_name,obligation_desc,keywords,attribute,operator,state_value,unit,tolerance,action,execution_frequency_text,trigger_condition,responsible_party,due_within,verification_method,assurance_scope,assurance_party,trigger_mode,event_domain,event_name,sla_days,assurance_frequency_text,trigger_event,response_action,sla_value,sla_unit,escalation_path,prohibited_condition,constraint_scope,exception_policy) VALUES
  (41,N'OBG-604',N'Execution',N'ISMS resource determination and provision',N'Determination and provision of ISMS resources',N'Determine and provide the resources needed for the establishment, implementation, maintenance and continual improvement of the ISMS - people, competence, time, budget, tooling, infrastructure and external expertise. The determination is recorded against the ISMS plan and objectives, submitted through the planning and budget cycle, and revisited when the scope, risk profile or objectives change.',N'ISMS resources, budget, headcount, tooling, resource plan',NULL,NULL,NULL,NULL,NULL,N'Determine the resources the ISMS requires for the period, record the determination against the ISMS plan and objectives, and submit it for provision through the planning and budget cycle.',N'Annually',N'Annual planning and budget cycle, and on material change to ISMS scope, risk profile or objectives',N'ISMS Manager, decided by top management',N'Within the budget submission window for the planning cycle',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (42,N'OBG-606',N'Execution',N'ISMS competence determination and closure of competence gaps',N'Determination of the competence necessary for security-relevant roles',N'Determine the competence necessary for persons doing work under the organisation''s control that affects its information security performance, and record it as a competence profile per role covering the education, training or experience required. The profiles are reviewed on a planned cycle and whenever a role changes materially.',N'competence determination, competence profile, role requirements, education training experience',NULL,NULL,NULL,NULL,NULL,N'Determine and record the competence profile for each role whose work affects information security performance, and review existing profiles against current role content.',N'Annually',N'Annual competence review cycle, and on creation or material change of a role affecting information security performance',N'HR with the ISMS Manager and the Line Manager for the role',N'Within 45 days of the review cycle start date, or before a new role is filled',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (43,N'OBG-608',N'Execution',N'ISMS competence determination and closure of competence gaps',N'Action to acquire competence where a gap is identified',N'Where a person in a security-relevant role does not meet the competence profile, take action to acquire the necessary competence - training, mentoring, reassignment, hiring or contracting - and record the action, the owner and the date it was completed. Until the gap is closed, the supervision or restriction applied in the interim is recorded.',N'competence gap, training, mentoring, reassignment, interim supervision',NULL,NULL,NULL,NULL,NULL,N'Determine and implement the action needed to close the identified competence gap, and record the interim supervision or restriction applied until it is closed.',N'On each occurrence',N'A competence gap is identified through review, appraisal, onboarding verification or an incident',N'Line Manager with HR and the ISMS Manager',N'Within 90 days of the gap being identified',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (44,N'OBG-611',N'Execution',N'Information security awareness for persons working under the organisation''s control',N'Delivery of information security awareness',N'Deliver awareness to persons doing work under the organisation''s control covering the information security policy, each person''s contribution to the effectiveness of the ISMS including the benefits of improved information security performance, and the implications of not conforming with ISMS requirements. Awareness is delivered on joining and refreshed on a planned cycle, and completion is recorded per person.',N'awareness, policy awareness, contribution, nonconformity implications, refresher',NULL,NULL,NULL,NULL,NULL,N'Deliver and record information security awareness covering the policy, individual contribution to ISMS effectiveness, and the implications of not conforming.',N'Annually',N'Annual awareness cycle, on joining, on material policy change, and following a significant incident where the lesson is general',N'ISMS Manager with HR',N'Within 30 days of assignment for each person in the cycle',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (45,N'OBG-614',N'Execution',N'ISMS communication planning and delivery',N'Determination and maintenance of the ISMS communication plan',N'Determine the internal and external communications relevant to the ISMS and record, for each, what will be communicated, when it will be communicated, with whom it will be communicated and how it will be communicated. The plan covers routine communications and those triggered by events, and is maintained as documented information.',N'communication plan, internal communication, external communication, what when whom how',NULL,NULL,NULL,NULL,NULL,N'Review and update the ISMS communication plan, confirming for each communication its content, timing, audience and channel.',N'Annually',N'Annual ISMS planning cycle, and on change to the ISMS scope, interested parties or reporting lines',N'ISMS Manager',N'Within 45 days of the planning cycle start date',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (46,N'OBG-616',N'Execution',N'Creation and approval of ISMS documented information',N'Identification, formatting and approval of ISMS documented information',N'When documented information required by the ISMS is created or updated, ensure appropriate identification and description - title, date, author or owner and reference number - appropriate format and media for its use and audience, and review and approval for suitability and adequacy before it is issued. The ISMS documented information set covers what ISO/IEC 27001 requires and what the organisation has determined is necessary for ISMS effectiveness.',N'documented information, identification, format, media, review and approval, suitability',NULL,NULL,NULL,NULL,NULL,N'Apply the documented information procedure when creating or updating an ISMS document: assign identification and description, set format and media, and obtain review and approval before issue.',N'On each occurrence',N'Creation of a new ISMS document, or update of an existing one',N'Document author, reviewed and approved by the document owner or approving authority',N'Before the document is issued or relied upon',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (47,N'OBG-619',N'Execution',N'Control of ISMS documented information through its life',N'Control of documented information through distribution, storage, change and disposition',N'Control documented information required by the ISMS so that it is available and suitable for use where and when it is needed and is adequately protected from loss of confidentiality, improper use and loss of integrity. Control addresses distribution, access, retrieval and use; storage and preservation including preservation of legibility; control of changes including version control; and retention and disposition at the end of the retention period.',N'document control, distribution, access, storage, legibility, retention, disposition',NULL,NULL,NULL,NULL,NULL,N'Operate the documented information controls - access and distribution rules, storage and preservation, version control, and retention and disposition - and record their application.',N'Continuous, reviewed annually',N'Ongoing operation, with a scheduled review of the control settings each planning cycle',N'Document Controller, with the ISMS Manager',N'Retention and disposition actions performed within 30 days of the retention period ending',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (48,N'OBG-620',N'Execution',N'Control of ISMS documented information through its life',N'Identification and control of documented information of external origin',N'Identify the documented information of external origin that the organisation has determined to be necessary for the planning and operation of the ISMS - standards, regulations, supplier specifications, contracts, certificates and advisories - register it, and bring it under the same controls for access, version currency and retention as internally originated documents.',N'external documents, standards, regulations, currency, external register',NULL,NULL,NULL,NULL,NULL,N'Maintain the register of external-origin documented information necessary to the ISMS, confirm each entry is the current edition, and apply the access and retention controls.',N'Annually',N'Annual ISMS planning cycle, on acquisition of a new external document, and on notification of a new edition',N'Document Controller, with the ISMS Manager',N'Within 30 days of a new edition being published or a new document being acquired',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (49,N'OBG-622',N'Execution',N'Operational planning and control of ISMS processes',N'Establishment of process criteria and control of ISMS processes to them',N'Establish the criteria for the processes needed to meet information security requirements and to implement the actions determined in Clause 6, and control those processes in accordance with the criteria. Documented information is kept to the extent necessary to have confidence that the processes have been carried out as planned.',N'process criteria, operational control, planned execution, confidence evidence',NULL,NULL,NULL,NULL,NULL,N'Establish or review the operating criteria for each ISMS process, operate the process to those criteria, and retain the records that show it was carried out as planned.',N'Continuous, reviewed annually',N'Annual ISMS planning cycle, and on any planned change to an ISMS process',N'Process Owner, with the ISMS Manager',N'Criteria reviewed within 45 days of the planning cycle start date',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (50,N'OBG-624',N'Execution',N'Operational planning and control of ISMS processes',N'Control of externally provided processes, products and services relevant to the ISMS',N'Ensure that externally provided processes, products and services relevant to the ISMS are controlled - the information security requirements applying to them are defined and agreed, the provider''s performance against those requirements is monitored, and the interface with the organisation''s own ISMS processes is documented.',N'external providers, outsourced processes, supplier control, agreed requirements, monitoring',NULL,NULL,NULL,NULL,NULL,N'Define and agree the information security requirements for each externally provided process, product or service relevant to the ISMS, and monitor the provider against them.',N'At least annually',N'Engagement of a new external provider relevant to the ISMS, material change to an existing arrangement, and the annual supplier review cycle',N'Service or Contract Owner, with the ISMS Manager',N'Requirements agreed before service commencement; monitoring performed to the agreed review cycle',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL);
INSERT #obl
  (seq,sheet_obligation_no,type_code,practice_name,obligation_name,obligation_desc,keywords,attribute,operator,state_value,unit,tolerance,action,execution_frequency_text,trigger_condition,responsible_party,due_within,verification_method,assurance_scope,assurance_party,trigger_mode,event_domain,event_name,sla_days,assurance_frequency_text,trigger_event,response_action,sla_value,sla_unit,escalation_path,prohibited_condition,constraint_scope,exception_policy) VALUES
  (51,N'OBG-625',N'Execution',N'Periodic and change-triggered information security risk assessment',N'Performance of information security risk assessments at planned intervals',N'Perform information security risk assessments at planned intervals, applying the defined risk assessment process and taking account of the risk criteria established under 6.1.2 a). The results are retained as documented information and feed risk treatment, the Statement of Applicability, the objectives and the management review.',N'periodic risk assessment, planned interval, risk criteria, assessment results',NULL,NULL,NULL,NULL,NULL,N'Perform the scheduled information security risk assessment across the ISMS scope, applying the approved process and criteria, and retain the results.',N'At least annually',N'Annual risk assessment cycle',N'Risk Owners, coordinated by the ISMS Manager',N'Within 90 days of the assessment cycle start date',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (52,N'OBG-628',N'Execution',N'Implementation and tracking of the risk treatment plan',N'Implementation and tracking of the risk treatment plan',N'Implement the information security risk treatment plan and track each action within it to completion, recording the result of each and the residual risk achieved. Progress is reported to the risk owners and to management on a planned cycle, and the results of risk treatment are retained as documented information.',N'treatment implementation, action tracking, completion, results retained',NULL,NULL,NULL,NULL,NULL,N'Implement the risk treatment actions and update the plan with the status, completion date and result of each, reporting progress to risk owners and management.',N'Monthly',N'Ongoing implementation of the approved risk treatment plan',N'Action owners, coordinated by the ISMS Manager',N'Status updated monthly; each action by its approved target date',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (53,N'OBG-631',N'Execution',N'Definition of the information security measurement programme',N'Determination of the information security measurement programme',N'Determine what needs to be monitored and measured, including information security processes and controls; the methods for monitoring, measurement, analysis and evaluation that will ensure valid results; when the monitoring and measuring is to be performed; who is to perform it; when the results are to be analysed and evaluated; and who is to analyse and evaluate them. The determination is held as a measurement plan and reviewed on a planned cycle.',N'measurement plan, what to measure, methods, timing, performer, analyst',NULL,NULL,NULL,NULL,NULL,N'Determine and record the measurement programme - the measures, methods, timing, performers, analysis points and analysts - and review the existing plan against current objectives and risks.',N'Annually',N'Annual ISMS planning cycle, and on material change to objectives, controls or the risk profile',N'ISMS Manager, approved by the ISMS authority holder',N'Within 45 days of the planning cycle start date',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (54,N'OBG-633',N'Execution',N'Information security performance measurement and evaluation',N'Collection, analysis and evaluation of information security performance',N'Collect the measurements defined in the measurement programme at the defined times, analyse and evaluate the results at the defined points, and evaluate the information security performance of the organisation and the effectiveness of the information security management system. Documented information is retained as evidence of the results.',N'performance measurement, analysis, evaluation, ISMS effectiveness, evidence of results',NULL,NULL,NULL,NULL,NULL,N'Collect, analyse and evaluate the defined measures, form and record a conclusion on information security performance and on ISMS effectiveness, and issue the results.',N'Quarterly',N'Measurement cycle defined in the measurement plan, and ahead of each management review',N'Measure performers and analysts named in the plan, coordinated by the ISMS Manager',N'Within 20 working days of the end of each measurement period',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (55,N'OBG-635',N'Execution',N'Internal audit programme establishment and maintenance',N'Establishment and maintenance of the internal audit programme',N'Plan, establish, implement and maintain one or more internal audit programmes for the ISMS, including the frequency, methods, responsibilities, planning requirements and reporting for audits. In establishing the programme, take account of the importance of the processes concerned and the results of previous audits, so that coverage and depth follow risk and history.',N'audit programme, frequency, methods, responsibilities, risk-based coverage, previous results',NULL,NULL,NULL,NULL,NULL,N'Prepare or revise the internal audit programme, setting frequency, methods, responsibilities, planning requirements and reporting, weighted by process importance and previous audit results.',N'Annually',N'Annual audit planning cycle, and on material change to the ISMS scope, risk profile or after a significant adverse audit result',N'Internal Audit, approved by top management or the audit committee',N'Within 30 days of the audit planning cycle start date',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (56,N'OBG-638',N'Execution',N'Conduct and reporting of ISMS internal audits',N'Definition of audit criteria and scope for each audit',N'Define the audit criteria and the scope for each individual audit before fieldwork begins, and record them in the audit plan for that audit. The criteria state the requirements the ISMS is being audited against; the scope states the processes, controls, locations, systems and period covered.',N'audit criteria, audit scope, audit plan, fieldwork precondition',NULL,NULL,NULL,NULL,NULL,N'Prepare and issue the audit plan for each audit, stating the audit criteria and the scope, and obtain agreement from the auditee management.',N'On each audit',N'Commencement of each audit within the internal audit programme',N'Internal Audit',N'Before fieldwork begins',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (57,N'OBG-640',N'Execution',N'Conduct and reporting of ISMS internal audits',N'Reporting of audit results to relevant management',N'Report the results of each audit to the management relevant to the area audited, and retain documented information as evidence of the implementation of the audit programme and of the audit results. Reporting names the nonconformities raised, the evidence supporting them and the management response required.',N'audit reporting, relevant management, findings communication, programme evidence',NULL,NULL,NULL,NULL,NULL,N'Issue the audit report to the management responsible for the area audited, record the findings on the nonconformity register, and retain the programme and result evidence.',N'On each audit',N'Completion of audit fieldwork',N'Internal Audit',N'Within 15 working days of fieldwork completion',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (58,N'OBG-641',N'Execution',N'ISMS management review by top management',N'Conduct of the ISMS management review by top management',N'Top management reviews the information security management system at planned intervals to ensure its continuing suitability, adequacy and effectiveness. The review is convened with top management present, not delegated, and its conclusions address whether the ISMS remains suitable for the organisation, adequate for its requirements and effective in operation.',N'management review, planned intervals, top management, suitability adequacy effectiveness',NULL,NULL,NULL,NULL,NULL,N'Convene and hold the ISMS management review with top management, consider the required inputs, and record the conclusions on continuing suitability, adequacy and effectiveness.',N'At least annually',N'Management review cycle, and additionally following a significant incident, a material change in scope, or an adverse external audit result',N'Top management, convened by the ISMS authority holder',N'Within the review window set in the ISMS calendar for the period',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (59,N'OBG-643',N'Execution',N'ISMS management review by top management',N'Recording of management review results',N'Record the results of the management review, including the decisions related to continual improvement opportunities and any needs for changes to the information security management system, with an owner and a target date for each decision. Documented information is retained as evidence of the results of management reviews.',N'review results, decisions, improvement opportunities, ISMS change needs, owners and dates',NULL,NULL,NULL,NULL,NULL,N'Record the management review decisions with their owners and target dates, issue them to the action owners, and retain the record as documented information.',N'On each review',N'Conclusion of each management review',N'ISMS authority holder, on behalf of top management',N'Within 10 working days of the review',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (60,N'OBG-644',N'Execution',N'ISMS management review by top management',N'Tracking of management review actions to closure',N'Track each action arising from a management review to closure, recording progress, completion and outcome, and present the status of actions from previous reviews as an input to the next review. Actions are not closed on the basis of elapsed time.',N'review actions, action tracking, closure, previous review status',NULL,NULL,NULL,NULL,NULL,N'Update and report the status of each open management review action, and prepare the status of previous review actions for the next review.',N'Quarterly',N'Ongoing, with a compulsory update before each management review',N'ISMS Manager',N'Status updated quarterly; previous-review status prepared at least 10 working days before the next review',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL);
INSERT #obl
  (seq,sheet_obligation_no,type_code,practice_name,obligation_name,obligation_desc,keywords,attribute,operator,state_value,unit,tolerance,action,execution_frequency_text,trigger_condition,responsible_party,due_within,verification_method,assurance_scope,assurance_party,trigger_mode,event_domain,event_name,sla_days,assurance_frequency_text,trigger_event,response_action,sla_value,sla_unit,escalation_path,prohibited_condition,constraint_scope,exception_policy) VALUES
  (61,N'OBG-645',N'Execution',N'Continual improvement of the ISMS',N'Identification, prioritisation and implementation of ISMS improvements',N'Identify opportunities to improve the suitability, adequacy and effectiveness of the ISMS from audit results, performance measurement, incidents, nonconformities, management review decisions, interested party feedback and changes in risk; record them in a single improvement backlog with an owner and a target date; prioritise them; and implement them.',N'continual improvement, improvement backlog, prioritisation, improvement sources',NULL,NULL,NULL,NULL,NULL,N'Maintain the ISMS improvement backlog, capture new opportunities from every source, prioritise, assign owners and dates, and progress implementation.',N'Quarterly',N'Ongoing capture, with a scheduled review and prioritisation each quarter',N'ISMS Manager, with improvement action owners',N'Backlog reviewed and reprioritised each quarter; each item by its assigned target date',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (62,N'OBG-649',N'Execution',N'Root cause analysis and corrective action',N'Root cause analysis and determination of corrective action',N'For each recorded nonconformity, evaluate the need for action to eliminate its causes so that it does not recur or occur elsewhere, by reviewing the nonconformity, determining its causes, and determining whether similar nonconformities exist or could potentially occur elsewhere in the organisation. Implement any action needed. The corrective action taken is proportionate to the effects of the nonconformity, and the reasoning for the level of action chosen is recorded.',N'root cause analysis, recurrence, similar nonconformities, proportionality, corrective action',NULL,NULL,NULL,NULL,NULL,N'Review the nonconformity, determine its causes, determine whether similar nonconformities exist or could occur elsewhere, decide and implement the corrective action, and record the proportionality reasoning.',N'On each occurrence',N'Each recorded nonconformity',N'Nonconformity owner, with the ISMS Manager',N'Within 30 days of the nonconformity being recorded',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (63,N'OBG-569',N'Assurance',N'ISMS process establishment and interaction mapping',N'Verification that each ISMS process operates as documented',N'Verify, on a planned cycle, that each documented ISMS process has a current named owner, that its recorded inputs and outputs match what the process actually consumes and produces, and that it is being operated against its stated criteria. Discrepancies are recorded as nonconformities under PR-416.',N'process verification, process ownership, process operation, ISMS effectiveness',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'Walkthrough of each ISMS process with its owner, tracing a live instance of its inputs and outputs and comparing what happens with what the process map and the process criteria state.',N'All processes recorded on the ISMS process map.',N'Internal Audit, or the ISMS Manager where the process is not audit-owned',N'Scheduled',NULL,NULL,NULL,N'Annually',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (64,N'OBG-572',N'Assurance',N'Top management leadership and commitment to the ISMS',N'Evaluation that the ISMS is achieving its intended outcomes',N'Evaluate, on a planned cycle, whether the information security management system is achieving its intended outcomes, drawing on performance measurement, audit results, objective fulfilment, incident and nonconformity trends, and report the conclusion to top management as an input to management review.',N'intended outcomes, ISMS effectiveness, leadership evaluation, management review input',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'Structured evaluation against the stated intended outcomes of the ISMS, drawing on performance measurement results, internal and external audit results, objective fulfilment, and incident and nonconformity trends.',N'The information security management system as a whole, across the approved ISMS scope.',N'ISMS authority holder assigned under PR-391, reporting to top management',N'Scheduled',NULL,NULL,NULL,N'Annually',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (65,N'OBG-580',N'Assurance',N'Communication of information security roles and authorities',N'Verification that role holders can state their information security responsibilities',N'Verify, on a planned cycle and by sampling, that holders of roles relevant to information security can state their own information security responsibilities and the decisions they are authorised to take, and that their statement matches the role and responsibility register. Mismatches are treated as a communication failure and remediated under PR-392.',N'role awareness, responsibility verification, sampling, accountability check',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'Interview or structured questionnaire with a sample of role holders, comparing the responsibilities and authorities they state with those recorded in the role and responsibility register.',N'A risk-weighted sample of roles relevant to information security across the ISMS scope, covering every such role at least once per audit programme cycle.',N'Internal Audit',N'Scheduled',NULL,NULL,NULL,N'Annually',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (66,N'OBG-583',N'Assurance',N'Determination and planning of ISMS risks and opportunities',N'Evaluation of the effectiveness of actions taken on risks and opportunities',N'Evaluate whether the actions taken to address ISMS risks and opportunities achieved what they were intended to achieve, using the evaluation method recorded when the action was planned. Where an action is found ineffective, the risk or opportunity is returned to the register with a revised action rather than closed.',N'action effectiveness, evaluation, closure discipline, ISMS planning',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'Evaluation against the effectiveness method recorded for each action at the time of planning, examining the outcome achieved rather than the completion of the task.',N'All actions on the ISMS risks and opportunities register completed since the previous evaluation.',N'ISMS Manager, reported to top management at management review',N'Scheduled',NULL,NULL,NULL,N'Annually',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (67,N'OBG-588',N'Assurance',N'Information security risk assessment process definition',N'Verification that repeated risk assessments produce comparable results',N'Verify that the risk assessment process yields consistent, valid and comparable results when repeated, by re-scoring a sample of previously assessed risks against the approved criteria - independently of the original assessor - and comparing the outcome with the recorded score. Material divergence indicates a defect in the process or its application and is remediated under PR-417.',N'repeatability, consistency, comparability, re-scoring, assessor bias',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'Independent re-scoring of a sample of assessed risks against the approved risk criteria, with comparison to the recorded consequence, likelihood and risk level, and analysis of any divergence.',N'A sample of risks assessed since the previous verification, spanning risk levels, business areas and assessors.',N'Internal Audit, or a risk specialist independent of the original assessment',N'Scheduled',NULL,NULL,NULL,N'Annually',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (68,N'OBG-601',N'Assurance',N'Information security objective setting and tracking',N'Monitoring of progress against information security objectives',N'Monitor progress against each information security objective on a planned cycle, using the evaluation method recorded with the objective, and report the status to top management. Objectives at risk of not being met are reported with the reason and the proposed response rather than reported simply as behind.',N'objective monitoring, progress reporting, evaluation method, at-risk objectives',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'Assessment of each objective against its recorded target and evaluation method, using the measurement results collected under the measurement programme.',N'All current information security objectives across every function and level at which they have been set.',N'ISMS Manager, reporting to top management',N'Scheduled',NULL,NULL,NULL,N'Quarterly',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (69,N'OBG-609',N'Assurance',N'ISMS competence determination and closure of competence gaps',N'Competence verification for persons joining a security-relevant role',N'Verify that a person joining the organisation, or moving into a role that affects information security performance, meets the competence profile for that role, and record the verification. Where they do not, a competence action is raised under OBG-608 before or alongside the person taking up the duties.',N'onboarding competence, role change, joiner verification, competence check',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'Comparison of the individual''s held qualifications, training record and assessed experience against the recorded competence profile for the role, performed and signed off by the line manager.',N'Every person joining the organisation into, or moving internally into, a role that affects information security performance.',N'Line Manager, with HR',N'Event driven',N'People',N'Onboarding',30,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (70,N'OBG-610',N'Assurance',N'ISMS competence determination and closure of competence gaps',N'Evaluation of the effectiveness of competence actions taken',N'Evaluate whether the actions taken to acquire competence were effective - whether the person can now perform the work the role requires - rather than recording attendance or completion as the outcome. Ineffective actions are reworked rather than closed.',N'competence effectiveness, training evaluation, capability confirmed, rework',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'Post-action evaluation against the competence profile, using assessment, supervised performance, manager attestation or re-testing as appropriate to the competence concerned.',N'All competence actions completed since the previous evaluation for roles affecting information security performance.',N'Line Manager, reviewed by HR and the ISMS Manager',N'Scheduled',NULL,NULL,NULL,N'Annually',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL);
INSERT #obl
  (seq,sheet_obligation_no,type_code,practice_name,obligation_name,obligation_desc,keywords,attribute,operator,state_value,unit,tolerance,action,execution_frequency_text,trigger_condition,responsible_party,due_within,verification_method,assurance_scope,assurance_party,trigger_mode,event_domain,event_name,sla_days,assurance_frequency_text,trigger_event,response_action,sla_value,sla_unit,escalation_path,prohibited_condition,constraint_scope,exception_policy) VALUES
  (71,N'OBG-613',N'Assurance',N'Information security awareness for persons working under the organisation''s control',N'Awareness verification for new joiners before or at the start of duties',N'Verify that a person joining the organisation has completed information security awareness within the window set for joiners, and that they have been made aware of the policy, their contribution and the implications of not conforming. Non-completion within the window is escalated to the line manager and recorded.',N'joiner awareness, induction, onboarding verification, access precondition',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'Check of the joiner''s awareness completion record against the joiner window, confirming the awareness content version covered the three required topics.',N'Every person joining the organisation or otherwise beginning work under the organisation''s control, including contractors and third-party personnel.',N'HR, with the ISMS Manager',N'Event driven',N'People',N'Onboarding',14,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (72,N'OBG-621',N'Assurance',N'Control of ISMS documented information through its life',N'Verification of documented information controls in operation',N'Verify, by sampling, that controlled documents are available at the point of use in the correct version, that superseded versions are not in circulation, that access is restricted as intended, that stored documents remain legible and retrievable, and that documents beyond their retention period have been disposed of as required.',N'document control verification, correct version, superseded copies, retrievability, disposition test',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'Sample-based test at the point of use and in the repository - retrieving the document a user would use, comparing it with the controlled version, testing access restriction, retrieving an archived document, and checking disposition against the retention schedule.',N'A sample of controlled ISMS documents spanning document types, business areas, storage media and retention states.',N'Internal Audit',N'Scheduled',NULL,NULL,NULL,N'Annually',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (73,N'OBG-634',N'Assurance',N'Information security performance measurement and evaluation',N'Verification that measurement methods produce comparable and reproducible results',N'Verify that the methods selected for monitoring, measurement, analysis and evaluation produce comparable and reproducible results, by re-performing a sample of measurements independently and comparing the outcome with the reported figure, and by checking that the method, data source and population have not changed silently between periods.',N'reproducibility, comparability, method integrity, re-performance, data lineage',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'Independent re-performance of a sample of measures against the documented method, with comparison to the reported result and a check of method, data source and population consistency across periods.',N'A sample of measures from the measurement plan, weighted towards those used in objective reporting and management review.',N'Internal Audit, or an analyst independent of the original measurement',N'Scheduled',NULL,NULL,NULL,N'Annually',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (74,N'OBG-637',N'Assurance',N'Conduct and reporting of ISMS internal audits',N'Conduct of internal audits of the information security management system',N'Conduct internal audits at planned intervals to provide information on whether the ISMS conforms to the organisation''s own requirements for its ISMS and to the requirements of ISO/IEC 27001, and whether it is effectively implemented and maintained. Findings are raised as nonconformities under PR-416 and tracked to closure.',N'internal audit, conformity, effective implementation, findings, ISO 27001 requirements',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'Audit against the defined audit criteria using document review, interview, observation and sample testing of records and system configuration, testing both conformity to requirements and effectiveness in operation.',N'The ISMS processes and applicable controls scheduled for the audit, within the approved ISMS scope.',N'Internal Audit, or an external party engaged to perform internal audit',N'Scheduled',NULL,NULL,NULL,N'Annually, to the schedule set in the internal audit programme',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (75,N'OBG-646',N'Assurance',N'Continual improvement of the ISMS',N'Verification that implemented improvements achieved their intended effect',N'Verify that implemented ISMS improvements achieved the improvement they were intended to achieve, measured against the position before the change, rather than treating completion of the work as the outcome. Improvements that did not achieve their intent are returned to the backlog with a revised approach.',N'improvement effectiveness, before and after, intended effect, verification',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'Comparison of the relevant performance measure, audit result or process outcome before and after the improvement, against the intended effect recorded when the improvement was raised.',N'All ISMS improvements implemented since the previous verification.',N'ISMS Manager, reported to top management at management review',N'Scheduled',NULL,NULL,NULL,N'Annually',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (76,N'OBG-650',N'Assurance',N'Root cause analysis and corrective action',N'Review of the effectiveness of corrective action taken',N'Review the effectiveness of each corrective action taken - whether the cause was in fact eliminated and the nonconformity has not recurred - after sufficient time has elapsed for recurrence to be observable. An action found ineffective is reopened rather than recorded as complete.',N'corrective action effectiveness, recurrence check, reopening, closure discipline',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'Post-implementation review against the determined cause and the recurrence record, examining whether the nonconformity or a similar one has recurred since the action was implemented, and testing the control or process change made.',N'All corrective actions implemented and closed in the period preceding the review, allowing sufficient elapsed time for recurrence to be observable.',N'ISMS Manager, with Internal Audit for findings raised by audit',N'Scheduled',NULL,NULL,NULL,N'Quarterly',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL),
  (77,N'OBG-560',N'EventResponse',N'ISMS context determination and maintenance',N'Re-examination of ISMS context following material organisational change',N'Where a material change occurs in the organisation''s external or internal context - acquisition, divestment, entry to a new market or jurisdiction, significant change in organisational structure, adoption of a materially new technology or delivery model, or a significant change in the legal or regulatory landscape - the ISMS context register is re-examined and updated, and the consequences for scope, risk and objectives are recorded.',N'context change, organisational change, regulatory change, context re-examination',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'A material change in the organisation''s external or internal context is identified or announced.',N'Re-examine the ISMS context register against the change, update the issues recorded, and record the consequences for the ISMS scope, the risk assessment and the information security objectives.',30,N'Days',N'ISMS Manager, escalating to the ISMS authority holder (PR-391) where the change affects scope or objectives',NULL,NULL,NULL),
  (78,N'OBG-563',N'EventResponse',N'Interested party and requirement identification',N'Response to a new or changed legal, regulatory or contractual obligation',N'Where a new or changed legal, statutory, regulatory or contractual information security obligation is identified, assess its applicability to the ISMS scope, record it in the interested party register with its compliance date, and determine what the ISMS must do to meet it - raising a risk, an objective, a control change or a planned ISMS change as appropriate.',N'regulatory change, legal obligation, contractual obligation, compliance date',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'A new or changed legal, statutory, regulatory or contractual information security obligation affecting the organisation is identified.',N'Assess applicability, record the obligation and its compliance date in the interested party register, and raise the ISMS action needed to meet it.',30,N'Days',N'ISMS Manager to Legal or Compliance, and to top management where the obligation cannot be met by its compliance date',NULL,NULL,NULL),
  (79,N'OBG-566',N'EventResponse',N'ISMS scope definition and maintenance',N'Scope reissue following a change to organisational or service boundaries',N'Where the organisation adds or removes a location, an organisational unit, a materially significant service, or an outsourced or externally provided process relevant to the ISMS, review the scope statement against the change and reissue it, describing any new interface or dependency created.',N'scope change, new location, outsourcing change, interface change',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'A change to organisational units, locations, services, or outsourced processes relevant to the ISMS takes effect or is approved.',N'Review and reissue the ISMS scope statement to reflect the change, including the description of any new interface or dependency, and obtain approval.',30,N'Days',N'ISMS Manager to top management; certification body notified where the change affects a certified scope',NULL,NULL,NULL),
  (80,N'OBG-578',N'EventResponse',N'Assignment of ISMS conformity and performance reporting authority',N'Reassignment of an ISMS authority on departure or role change',N'Where the holder of an assigned ISMS authority leaves the organisation, changes role, or is absent for an extended period, the authority is reassigned in writing to a named interim or permanent holder and the reassignment is communicated to the parties that rely on it.',N'authority reassignment, succession, departure, interim holder',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'The named holder of an assigned ISMS authority departs, changes role, or becomes unavailable for an extended period.',N'Reassign the authority in writing to a named interim or permanent holder, record the effective date, and communicate the reassignment.',10,N'Days',N'ISMS Manager to top management; unfilled beyond the SLA is raised as a nonconformity under PR-416',NULL,NULL,NULL);
INSERT #obl
  (seq,sheet_obligation_no,type_code,practice_name,obligation_name,obligation_desc,keywords,attribute,operator,state_value,unit,tolerance,action,execution_frequency_text,trigger_condition,responsible_party,due_within,verification_method,assurance_scope,assurance_party,trigger_mode,event_domain,event_name,sla_days,assurance_frequency_text,trigger_event,response_action,sla_value,sla_unit,escalation_path,prohibited_condition,constraint_scope,exception_policy) VALUES
  (81,N'OBG-597',N'EventResponse',N'Risk treatment plan formulation and risk owner approval',N'Escalation where residual risk exceeds the acceptance criteria',N'Where the residual risk after planned treatment is found to exceed the approved risk acceptance criteria, escalate to the risk owner and to top management, and either extend the treatment so the residual falls within criteria or obtain a documented acceptance from the authority permitted to accept at that level. The risk is not closed on the strength of the treatment being complete.',N'residual risk breach, escalation, acceptance authority, out of appetite',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'Residual information security risk after planned treatment is assessed as exceeding the approved risk acceptance criteria.',N'Escalate to the risk owner and top management, and either extend treatment to bring the residual within criteria or obtain documented acceptance from the authority permitted to accept at that level.',15,N'Days',N'Risk Owner to the ISMS authority holder, then to top management or the risk committee where acceptance at that level is required',NULL,NULL,NULL),
  (82,N'OBG-605',N'EventResponse',N'ISMS resource determination and provision',N'Escalation of a resource shortfall affecting the ISMS',N'Where a resource needed for a planned ISMS activity is not available and the activity will consequently be delayed, reduced or not performed, raise the shortfall to top management with the ISMS effect stated and a proposed remedy. The shortfall is recorded rather than absorbed by quietly descoping the activity.',N'resource shortfall, delayed activity, escalation, capacity gap',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'A resource required for a planned ISMS activity is unavailable and the activity will be delayed, reduced in scope, or not performed.',N'Raise the shortfall to top management with the affected ISMS activity, the consequence for the ISMS, and the proposed remedy or accepted delay.',10,N'Days',N'ISMS Manager to the ISMS authority holder, then to top management; recorded as a risk where the shortfall persists beyond one planning cycle',NULL,NULL,NULL),
  (83,N'OBG-623',N'EventResponse',N'Operational planning and control of ISMS processes',N'Review and mitigation of the consequences of an unintended change',N'Where an unintended change affecting an ISMS process, control or documented information is discovered, review its consequences and take action to mitigate any adverse effects. The review covers what changed, when, how it went unnoticed and what else it may have affected, and its outcome feeds the nonconformity process where an ISMS requirement was not met.',N'unintended change, unauthorised change, consequence review, mitigation, drift',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'An unintended or unauthorised change affecting an ISMS process, control or documented information is discovered.',N'Review the consequences of the change, take action to mitigate adverse effects, determine what else may have been affected, and raise a nonconformity where an ISMS requirement was not met.',10,N'Days',N'Process Owner to the ISMS Manager, and to top management where the change materially affects the control environment',NULL,NULL,NULL),
  (84,N'OBG-626',N'EventResponse',N'Periodic and change-triggered information security risk assessment',N'Risk assessment triggered by a significant proposed or actual change',N'Where a significant change is proposed or occurs - a new or materially changed system, service, supplier, process, location or organisational structure, a new regulatory obligation, or a significant security incident - perform an information security risk assessment against the change, before implementation where the change is proposed and promptly where it has already occurred.',N'change-triggered assessment, significant change, pre-implementation assessment, incident-triggered',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'A significant change to systems, services, suppliers, processes, locations, organisational structure or regulatory obligations is proposed or occurs, or a significant security incident is declared.',N'Perform an information security risk assessment covering the change, record the risks identified with their owners and levels, and feed them into risk treatment.',30,N'Days',N'ISMS Manager to the Risk Owner and, where the change proceeds with unassessed risk, to top management',NULL,NULL,NULL),
  (85,N'OBG-630',N'EventResponse',N'Implementation and tracking of the risk treatment plan',N'Notification of the risk owner when a treatment action slips',N'Where a risk treatment action will not complete by its approved target date, notify the risk owner with the reason, the revised date proposed and the residual risk that persists in the interim, and record either the re-approved date or the risk owner''s acceptance of the interim exposure.',N'slippage, target date, risk owner notification, interim exposure',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'A risk treatment action is identified as unable to complete by its approved target date.',N'Notify the risk owner with the reason, the proposed revised date and the interim residual risk, and record the re-approval or the acceptance obtained.',10,N'Days',N'Action owner to the Risk Owner; to top management where the interim residual risk exceeds the acceptance criteria',NULL,NULL,NULL),
  (86,N'OBG-647',N'EventResponse',N'Nonconformity reaction and correction',N'Reaction to a nonconformity and correction of its effects',N'When a nonconformity occurs, react to it by taking action to control and correct it and by dealing with its consequences. The nonconformity is recorded with its nature, its source, the date identified, the ISMS requirement not met, the immediate correction applied and the consequences addressed. Reaction is distinct from corrective action and does not wait on root cause analysis.',N'nonconformity, correction, containment, consequences, immediate reaction',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'A nonconformity with an ISMS requirement is identified, through internal or external audit, measurement, incident, management review, interested party complaint or self-report.',N'Record the nonconformity, take action to control and correct it, and deal with its consequences, recording the correction applied and the consequences addressed.',10,N'Days',N'Area management to the ISMS Manager; to top management where the nonconformity affects certification, a legal obligation or a customer commitment',NULL,NULL,NULL),
  (87,N'OBG-651',N'EventResponse',N'Root cause analysis and corrective action',N'Raising an ISMS change where corrective action requires one',N'Where corrective action concludes that a change to the information security management system is necessary - to its scope, policy, risk criteria, processes, roles, objectives or control set - raise that change through the planned change process rather than making it informally as part of closing the finding.',N'ISMS change from corrective action, planned change, change discipline, finding closure',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'Corrective action for a nonconformity concludes that a change to the ISMS is necessary.',N'Raise the change through the planned ISMS change process under PR-400, with the corrective action reference recorded against it, and hold the nonconformity open until the change is approved.',10,N'Days',N'Nonconformity owner to the ISMS Manager, then to the ISMS authority holder as change approver',NULL,NULL,NULL),
  (88,N'OBG-567',N'Constraint',N'ISMS scope definition and maintenance',N'No undocumented interface across the ISMS boundary',N'An in-scope activity may not depend on, or exchange information with, an out-of-scope activity or another organisation where that interface and its dependency are not described in the ISMS scope statement and the associated risk assessed. Exclusions from scope without recorded justification are equally prohibited.',N'scope exclusion, undocumented interface, boundary gap',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'An activity, location, system, service or externally provided process that interfaces with or is depended upon by the ISMS scope is left undescribed in the scope statement, or is excluded from scope without a recorded justification.',N'All activities, locations, systems, services and externally provided processes that interface with, or are depended upon by, activities within the ISMS scope.',N'A newly identified interface may remain undescribed for up to 30 days while the scope statement is being reissued under OBG-566, provided the gap is recorded on the nonconformity register and an interim risk assessment is performed.'),
  (89,N'OBG-589',N'Constraint',N'Information security risk assessment process definition',N'Risk acceptance only by the risk owner or an authority above them',N'An information security risk may not be accepted, and a treatment decision may not be taken, by anyone other than the identified risk owner or an authority above them within the approved acceptance criteria for that risk level. Acceptance recorded by an unauthorised party is invalid and the risk remains open.',N'risk acceptance, delegation of authority, unauthorised acceptance, risk ownership',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'An information security risk is accepted, or a treatment decision recorded, by a person other than the identified risk owner or an authority above them under the approved risk acceptance criteria for that risk level.',N'All entries on the information security risk register and all residual risk acceptances under the risk treatment plan.',N'Where a risk owner is unavailable and a decision cannot wait, an authority above them in the approved criteria may decide, recording the reason and notifying the risk owner on their return. No other exception applies.'),
  (90,N'OBG-594',N'Constraint',N'Statement of Applicability production and maintenance',N'No unjustified exclusion and no unevidenced implementation claim',N'An Annex A control may not be excluded from the Statement of Applicability without a recorded justification, and a control may not be recorded as implemented where no evidence of its implementation exists. Both defects misrepresent the control environment to management, auditors and customers.',N'unjustified exclusion, false implementation status, SoA integrity, misrepresentation',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'An Annex A control is recorded as excluded without a justification, or is recorded as implemented while no evidence of its implementation can be produced.',N'All 93 Annex A controls as recorded in the current Statement of Applicability.',N'A control may be recorded as partially implemented with the gap and its closure date stated. No exception permits an exclusion without justification.');
INSERT #obl
  (seq,sheet_obligation_no,type_code,practice_name,obligation_name,obligation_desc,keywords,attribute,operator,state_value,unit,tolerance,action,execution_frequency_text,trigger_condition,responsible_party,due_within,verification_method,assurance_scope,assurance_party,trigger_mode,event_domain,event_name,sla_days,assurance_frequency_text,trigger_event,response_action,sla_value,sla_unit,escalation_path,prohibited_condition,constraint_scope,exception_policy) VALUES
  (91,N'OBG-603',N'Constraint',N'Planned change control for the ISMS',N'No unplanned or unapproved change to the ISMS',N'A change to the ISMS - to its scope, policy, risk criteria, documented processes, assigned roles, objectives or determined control set - may not be implemented without a recorded change plan and an approval from the appropriate authority given before the change takes effect.',N'unapproved change, unplanned change, ISMS integrity, change discipline',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'A change to the ISMS scope, policy, risk criteria, documented processes, assigned roles, objectives or determined control set takes effect without a recorded plan and a prior approval.',N'All elements of the information security management system within the approved ISMS scope.',N'An emergency change required to contain an incident or meet a legal deadline may be made first, provided it is recorded at the time and submitted for retrospective approval within 5 working days.'),
  (92,N'OBG-618',N'Constraint',N'Creation and approval of ISMS documented information',N'No ISMS document issued or relied upon without recorded approval',N'A document required by the ISMS may not be issued, circulated for use, or relied upon as the basis for an ISMS activity where it carries no recorded review and approval for suitability and adequacy by the approving authority for that document.',N'unapproved document, draft in use, approval discipline, document integrity',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'A document required by the ISMS is issued, circulated for operational use, or relied upon as the basis of an ISMS activity while carrying no recorded review and approval.',N'All documented information required by ISO/IEC 27001 and all documented information determined by the organisation as necessary for the effectiveness of the ISMS.',N'A document may be issued as a clearly marked draft for consultation, provided it is not used as the basis of an ISMS activity and is withdrawn or approved within the consultation period.'),
  (93,N'OBG-639',N'Constraint',N'Conduct and reporting of ISMS internal audits',N'No auditor audits their own work or their own area of responsibility',N'An auditor may not audit work they performed, a control they operate, or an area for which they hold operational responsibility. Auditor selection and the conduct of the audit must ensure the objectivity and impartiality of the audit process.',N'auditor independence, objectivity, impartiality, self-audit, conflict of interest',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'An auditor is assigned to audit work they performed, a control they operate, or an area for which they hold operational responsibility, or otherwise has an interest that compromises the objectivity and impartiality of the audit.',N'All auditors assigned to audits within the ISMS internal audit programme, including internal staff, seconded staff and engaged external parties.',N'Where the organisation is too small to avoid overlap, the audit may be performed by a competent party from another function or an external party, with the constraint and the compensating arrangement recorded in the audit plan. Self-audit is not permitted under any circumstance.');

INSERT #obl_evidence
  (seq,sheet_obligation_no,evidence_type_name,retention_period,evidence_details) VALUES
  (1,N'OBG-562',N'Register extract',N'Life of the register plus 3 years',N'Register extract with the disposition column, used to compute the completeness figure.'),
  (2,N'OBG-562',N'Report',N'3 years',N'Completeness report showing the count of entries and any without a disposition.'),
  (3,N'OBG-565',N'Approved document',N'Current version plus 3 superseded versions, minimum 5 years',N'Current scope statement showing its approval date and version.'),
  (4,N'OBG-565',N'System record',N'Life of the register plus 3 years',N'Document management system record showing the approval date and the next review date.'),
  (5,N'OBG-574',N'Approved document',N'Current version plus 3 superseded versions, minimum 5 years',N'Current approved information security policy, with the four required elements identifiable by clause reference.'),
  (6,N'OBG-574',N'Checklist',N'3 years',N'Completed policy content checklist mapping each required element of Clause 5.2 to the policy clause that carries it.'),
  (7,N'OBG-577',N'Register extract',N'Life of the register plus 3 years',N'Extract of the ISMS authority register showing each authority, its current holder and the effective date.'),
  (8,N'OBG-577',N'System record',N'Duration of engagement plus 3 years',N'HR or directory record confirming the named holders are currently engaged in the stated roles.'),
  (9,N'OBG-582',N'Register extract',N'Life of the register plus 3 years',N'Register extract with the action, owner, date and evaluation-method columns, used to compute the count.'),
  (10,N'OBG-582',N'Report',N'3 years',N'Completeness report presented at management review, identifying any incomplete entries.'),
  (11,N'OBG-585',N'Approved document',N'Current version plus 3 superseded versions, minimum 5 years',N'Current risk acceptance criteria showing the approval date and the acceptance authority per risk level.'),
  (12,N'OBG-585',N'System record',N'Life of the register plus 3 years',N'Document management record showing the approval date and next review date.'),
  (13,N'OBG-587',N'Register extract',N'Life of the register plus 3 years',N'Risk register extract showing the owner and determined level for each risk.'),
  (14,N'OBG-587',N'Report',N'3 years',N'Register completeness report used at management review.'),
  (15,N'OBG-593',N'Report',N'3 years',N'Statement of Applicability completeness report counting controls with a decision and a justification.'),
  (16,N'OBG-593',N'Approved document',N'Current version plus 3 superseded versions, minimum 5 years',N'The Statement of Applicability itself, as the source of the count.'),
  (17,N'OBG-599',N'Register extract',N'Life of the register plus 3 years',N'Objectives register extract showing the five planning fields per objective.'),
  (18,N'OBG-599',N'Report',N'3 years',N'Completeness report presented at management review.'),
  (19,N'OBG-607',N'System record',N'Duration of engagement plus 3 years',N'Competence records held per person - certificates, training completions, assessed experience - mapped to the role profile.'),
  (20,N'OBG-607',N'Report',N'3 years',N'Competence coverage report showing the population, the evidenced count and any gaps.'),
  (21,N'OBG-612',N'Report',N'3 years',N'Awareness completion report by population and function, showing the rate achieved and the outstanding individuals.'),
  (22,N'OBG-612',N'System record',N'Duration of engagement plus 3 years',N'Learning platform extract supporting the reported completion figure.'),
  (23,N'OBG-615',N'Register extract',N'Life of the register plus 3 years',N'Communication plan extract with the four attribute columns, used to compute the figure.'),
  (24,N'OBG-615',N'Report',N'3 years',N'Plan completeness check performed at the annual review.'),
  (25,N'OBG-617',N'Register extract',N'Life of the register plus 3 years',N'Controlled document register extract showing the metadata fields per document.'),
  (26,N'OBG-617',N'Report',N'3 years',N'Metadata completeness report produced from the document management system.'),
  (27,N'OBG-627',N'Register extract',N'Life of the risk plus 3 years',N'Risk register or assessment log showing the completion date of the most recent full assessment.'),
  (28,N'OBG-627',N'Report',N'3 years',N'Currency status reported at management review.'),
  (29,N'OBG-629',N'Plan',N'Life of the risk plus 3 years',N'Risk treatment plan extract showing target dates, revised dates and re-approval records.'),
  (30,N'OBG-629',N'Report',N'3 years',N'Overdue action report presented to risk owners and at management review.');
INSERT #obl_evidence
  (seq,sheet_obligation_no,evidence_type_name,retention_period,evidence_details) VALUES
  (31,N'OBG-632',N'Register extract',N'Life of the register plus 3 years',N'Measurement plan extract with the six attribute columns, used to compute the figure.'),
  (32,N'OBG-632',N'Report',N'3 years',N'Plan completeness check performed at the annual review.'),
  (33,N'OBG-636',N'Report',N'3 years (one certification cycle) minimum',N'Coverage matrix mapping ISMS processes and applicable controls to the audits scheduled across the cycle.'),
  (34,N'OBG-636',N'Approved document',N'3 years (one certification cycle) minimum',N'The approved audit programme, as the source of the scheduled coverage.'),
  (35,N'OBG-642',N'Report',N'3 years',N'Management review pack with each of the seven required inputs identifiable as a section.'),
  (36,N'OBG-642',N'Checklist',N'3 years',N'Completed review input checklist mapping each Clause 9.3.2 item to the pack section that carries it.'),
  (37,N'OBG-648',N'Register extract',N'Life of the register plus 3 years',N'Nonconformity register extract showing the nature, actions and results fields per record.'),
  (38,N'OBG-648',N'Report',N'3 years',N'Record completeness report presented at management review.'),
  (39,N'OBG-559',N'Register extract',N'Life of the register plus 3 years',N'Dated ISMS context register showing the issues determined, their categories and their assessed effect on the ISMS.'),
  (40,N'OBG-559',N'Meeting minutes',N'3 years',N'Minutes of the context determination workshop or review, showing who participated and what was concluded.'),
  (41,N'OBG-561',N'Register extract',N'Life of the register plus 3 years',N'Dated interested party register showing parties, requirements, sources, owners and ISMS disposition.'),
  (42,N'OBG-561',N'Signed approval',N'3 years',N'Legal or Compliance confirmation that the legal, statutory, regulatory and contractual entries are complete and current.'),
  (43,N'OBG-564',N'Approved document',N'Current version plus 3 superseded versions, minimum 5 years',N'Approved and version-controlled ISMS scope statement.'),
  (44,N'OBG-564',N'Signed approval',N'3 years',N'Record of top management approval of the scope statement, dated.'),
  (45,N'OBG-568',N'Approved document',N'Current version plus 3 superseded versions, minimum 5 years',N'Current ISMS process map with process definitions and interaction diagram.'),
  (46,N'OBG-568',N'Register extract',N'Life of the register plus 3 years',N'Process owner list showing the named owner of each ISMS process.'),
  (47,N'OBG-570',N'Signed approval',N'3 years',N'Process design or change approval record showing the ISMS requirements incorporated and the ISMS sign-off.'),
  (48,N'OBG-570',N'Meeting minutes',N'3 years',N'Record of the ISMS function''s involvement in the design or change decision.'),
  (49,N'OBG-571',N'Communication record',N'3 years',N'Copy of the issued communication with its date, sender and distribution list.'),
  (50,N'OBG-571',N'System record',N'3 years',N'Distribution or readership record from the channel used.'),
  (51,N'OBG-573',N'Signed approval',N'3 years',N'Record of the information security leadership expectations agreed with each relevant management role.'),
  (52,N'OBG-573',N'Meeting minutes',N'3 years',N'Minutes of the review of delivery against those expectations.'),
  (53,N'OBG-575',N'Signed approval',N'3 years',N'Recorded decision on external availability, naming the parties, the form of release and the approver.'),
  (54,N'OBG-575',N'System record',N'3 years',N'Evidence of publication or release - portal record, extranet entry or transmittal record.'),
  (55,N'OBG-576',N'Signed approval',N'Current version plus 3 superseded versions, minimum 5 years',N'Signed authority assignment record naming the roles, holders, scope and reporting line.'),
  (56,N'OBG-576',N'Meeting minutes',N'3 years',N'Board or top management minutes recording the assignment or its reconfirmation.'),
  (57,N'OBG-579',N'Communication record',N'3 years',N'Issued communication or intranet entry showing the responsibilities and authorities communicated, with its date.'),
  (58,N'OBG-579',N'Register extract',N'Life of the register plus 3 years',N'Role and responsibility register extract current at the date of communication.'),
  (59,N'OBG-581',N'Register extract',N'Life of the register plus 3 years',N'ISMS risks and opportunities register showing each entry, its planned action, owner, target date and evaluation method.'),
  (60,N'OBG-581',N'Meeting minutes',N'3 years',N'Minutes of the planning session at which the determination was made and endorsed.');
INSERT #obl_evidence
  (seq,sheet_obligation_no,evidence_type_name,retention_period,evidence_details) VALUES
  (61,N'OBG-584',N'Approved document',N'Current version plus 3 superseded versions, minimum 5 years',N'Approved information security risk criteria document with its version and approval date.'),
  (62,N'OBG-584',N'Signed approval',N'3 years',N'Approval record from top management or the risk committee.'),
  (63,N'OBG-586',N'Approved document',N'Current version plus 3 superseded versions, minimum 5 years',N'Approved information security risk assessment procedure or methodology document.'),
  (64,N'OBG-586',N'Signed approval',N'3 years',N'Approval record for the process and for any revision to it.'),
  (65,N'OBG-590',N'Register extract',N'Life of the risk plus 3 years',N'Risk treatment record showing, per risk, the option selected, the controls determined and the rationale.'),
  (66,N'OBG-590',N'Meeting minutes',N'3 years',N'Minutes of the treatment workshop or decision forum at which the options were selected.'),
  (67,N'OBG-591',N'Report',N'3 years',N'Annex A comparison worksheet showing each Annex A control, whether it was determined necessary, and the outcome of the check.'),
  (68,N'OBG-591',N'Signed approval',N'3 years',N'Sign-off of the comparison by the ISMS authority holder.'),
  (69,N'OBG-592',N'Approved document',N'Current version plus 3 superseded versions, minimum 5 years',N'Current approved Statement of Applicability with its version number and approval date.'),
  (70,N'OBG-592',N'Signed approval',N'3 years',N'Approval record for the Statement of Applicability and for each revision.'),
  (71,N'OBG-595',N'Plan',N'Life of the risk plus 3 years',N'Current information security risk treatment plan with the required fields per risk.'),
  (72,N'OBG-595',N'Register extract',N'Life of the risk plus 3 years',N'Risk register extract cross-referencing each treated risk to its entry in the plan.'),
  (73,N'OBG-596',N'Signed approval',N'Life of the risk plus 3 years',N'Risk owner approval and residual risk acceptance records, naming the individual, the risks and the residual level.'),
  (74,N'OBG-596',N'System record',N'Life of the risk plus 3 years',N'Workflow or register audit trail showing the approval, its author and its timestamp.'),
  (75,N'OBG-598',N'Approved document',N'Current version plus 3 superseded versions, minimum 5 years',N'Approved information security objectives document or register, by function and level.'),
  (76,N'OBG-598',N'Signed approval',N'3 years',N'Top management approval of the objectives set for the period.'),
  (77,N'OBG-600',N'Communication record',N'3 years',N'Issued communication or briefing material showing the objectives communicated, the audience and the date.'),
  (78,N'OBG-600',N'Meeting minutes',N'3 years',N'Record of the function-level briefing at which the objectives were handed over.'),
  (79,N'OBG-602',N'Plan',N'3 years',N'Approved ISMS change record showing purpose, consequences, elements affected, resources, responsibilities and timing.'),
  (80,N'OBG-602',N'Signed approval',N'3 years',N'Approval record from the appropriate authority, dated before implementation.'),
  (81,N'OBG-604',N'Plan',N'3 years',N'ISMS resource determination showing the resources required, the basis and the linkage to ISMS objectives.'),
  (82,N'OBG-604',N'Signed approval',N'3 years',N'Record of the resourcing decision taken by top management, including any request declined.'),
  (83,N'OBG-606',N'Register extract',N'Life of the register plus 3 years',N'Competence profile register showing the required competence per security-relevant role.'),
  (84,N'OBG-606',N'Approved document',N'Duration of engagement plus 3 years',N'Role descriptions carrying the information security competence requirements.'),
  (85,N'OBG-608',N'Training record',N'Duration of engagement plus 3 years',N'Record of the training, mentoring or other action taken, with dates and completion status.'),
  (86,N'OBG-608',N'Signed approval',N'3 years',N'Record of the interim supervision or restriction applied while the gap was open.'),
  (87,N'OBG-611',N'Training record',N'Duration of engagement plus 3 years',N'Per-person awareness completion records with dates and content version.'),
  (88,N'OBG-611',N'Approved document',N'3 years',N'The awareness content issued for the cycle, showing coverage of the three required topics.'),
  (89,N'OBG-614',N'Approved document',N'Current version plus 3 superseded versions, minimum 5 years',N'Current ISMS communication plan with its version and approval date.'),
  (90,N'OBG-614',N'Register extract',N'Life of the register plus 3 years',N'Extract listing each planned communication with its four attributes.');
INSERT #obl_evidence
  (seq,sheet_obligation_no,evidence_type_name,retention_period,evidence_details) VALUES
  (91,N'OBG-616',N'Approved document',N'Current version plus 3 superseded versions, minimum 5 years',N'Issued document showing title, reference, version, date, author or owner and the approval record.'),
  (92,N'OBG-616',N'System record',N'3 years',N'Document management system workflow record showing the review and approval steps and their dates.'),
  (93,N'OBG-619',N'System record',N'Life of the register plus 3 years',N'Access and distribution configuration for the ISMS document repository, with the version control settings in force.'),
  (94,N'OBG-619',N'Report',N'3 years',N'Retention and disposition log showing documents disposed of, the date and the authorisation.'),
  (95,N'OBG-620',N'Register extract',N'Life of the register plus 3 years',N'External document register showing each document, its edition or version, its source and its currency check date.'),
  (96,N'OBG-620',N'Report',N'3 years',N'Currency check report identifying superseded editions still in circulation and the action taken.'),
  (97,N'OBG-622',N'Approved document',N'Current version plus 3 superseded versions, minimum 5 years',N'Documented process criteria for each ISMS process, approved and current.'),
  (98,N'OBG-622',N'System record',N'3 years',N'Process execution records - completed checklists, workflow records or system logs - sufficient to show the process ran as planned.'),
  (99,N'OBG-624',N'Signed approval',N'Duration of engagement plus 3 years',N'Contract, schedule or agreement clause recording the agreed information security requirements.'),
  (100,N'OBG-624',N'Report',N'3 years',N'Provider performance review record against the agreed information security requirements.'),
  (101,N'OBG-625',N'Report',N'Life of the risk plus 3 years',N'Completed risk assessment report with the identified risks, owners, analysis, evaluation and treatment priority.'),
  (102,N'OBG-625',N'Register extract',N'Life of the risk plus 3 years',N'Updated information security risk register reflecting the assessment results.'),
  (103,N'OBG-628',N'Plan',N'Life of the risk plus 3 years',N'Updated risk treatment plan showing status, completion date and result per action.'),
  (104,N'OBG-628',N'Report',N'3 years',N'Periodic treatment progress report issued to risk owners and management.'),
  (105,N'OBG-631',N'Approved document',N'Current version plus 3 superseded versions, minimum 5 years',N'Approved information security measurement plan with its version and approval date.'),
  (106,N'OBG-631',N'Register extract',N'Life of the register plus 3 years',N'Measure register extract showing each measure with its six defining attributes.'),
  (107,N'OBG-633',N'Report',N'3 years',N'Performance and effectiveness evaluation report with the measured results, the analysis and the conclusion.'),
  (108,N'OBG-633',N'System record',N'3 years',N'Underlying measurement data extracts supporting the reported results.'),
  (109,N'OBG-635',N'Approved document',N'3 years (one certification cycle) minimum',N'Approved internal audit programme with its coverage schedule, methods and responsibilities.'),
  (110,N'OBG-635',N'Signed approval',N'3 years (one certification cycle) minimum',N'Approval record from top management or the audit committee.'),
  (111,N'OBG-638',N'Plan',N'3 years (one certification cycle) minimum',N'Issued audit plan showing the criteria, scope, period, timing and auditors assigned.'),
  (112,N'OBG-638',N'Communication record',N'3 years (one certification cycle) minimum',N'Record of issue of the plan to auditee management and their acknowledgement.'),
  (113,N'OBG-640',N'Audit report',N'3 years (one certification cycle) minimum',N'Issued audit report with its distribution record and date.'),
  (114,N'OBG-640',N'Register extract',N'3 years (one certification cycle) minimum',N'Nonconformity register entries raised from the audit, with their owners and due dates.'),
  (115,N'OBG-641',N'Meeting minutes',N'3 years',N'Management review minutes recording attendance, the inputs considered, the discussion and the conclusions.'),
  (116,N'OBG-641',N'Report',N'3 years',N'The management review pack issued to attendees ahead of the meeting.'),
  (117,N'OBG-643',N'Meeting minutes',N'3 years',N'Signed or approved management review minutes recording the decisions, owners and dates.'),
  (118,N'OBG-643',N'Register extract',N'Life of the register plus 3 years',N'Management review action register entries created from the decisions.'),
  (119,N'OBG-644',N'Register extract',N'Life of the register plus 3 years',N'Management review action register showing each action, its owner, status, completion date and outcome.'),
  (120,N'OBG-644',N'Report',N'3 years',N'Previous-review action status section of the management review pack.');
INSERT #obl_evidence
  (seq,sheet_obligation_no,evidence_type_name,retention_period,evidence_details) VALUES
  (121,N'OBG-645',N'Register extract',N'Life of the register plus 3 years',N'ISMS improvement backlog showing each opportunity, its source, owner, priority, target date and status.'),
  (122,N'OBG-645',N'Meeting minutes',N'3 years',N'Minutes of the quarterly improvement prioritisation review.'),
  (123,N'OBG-649',N'Report',N'3 years',N'Root cause analysis record showing the method used, the causes determined, the wider occurrence check and the action decided.'),
  (124,N'OBG-649',N'Register extract',N'Life of the register plus 3 years',N'Nonconformity register entry updated with the causes, the corrective action and the proportionality reasoning.'),
  (125,N'OBG-569',N'Audit report',N'3 years (one certification cycle) minimum',N'Verification report listing each ISMS process, the owner confirmed, the evidence examined and the conclusion.'),
  (126,N'OBG-569',N'Checklist',N'3 years',N'Completed process verification checklist showing the tests applied per process.'),
  (127,N'OBG-572',N'Report',N'3 years',N'ISMS outcome evaluation report presented to top management, stating the conclusion and its basis.'),
  (128,N'OBG-572',N'Meeting minutes',N'3 years',N'Management review minutes recording receipt of the evaluation and the decisions taken.'),
  (129,N'OBG-580',N'Audit report',N'3 years (one certification cycle) minimum',N'Verification report recording the sample, the responses obtained, the mismatches found and the remediation raised.'),
  (130,N'OBG-580',N'Checklist',N'3 years',N'Completed interview or questionnaire records for the sampled role holders.'),
  (131,N'OBG-583',N'Report',N'3 years',N'Effectiveness evaluation report listing each completed action, the method applied, the outcome and the conclusion.'),
  (132,N'OBG-583',N'Register extract',N'Life of the register plus 3 years',N'Register extract showing actions reopened or revised as a result of the evaluation.'),
  (133,N'OBG-588',N'Audit report',N'3 years (one certification cycle) minimum',N'Repeatability verification report showing the sample, the re-scored results, the divergences and the conclusion.'),
  (134,N'OBG-588',N'Report',N'3 years',N'Analysis of divergence causes and the process changes raised as a result.'),
  (135,N'OBG-601',N'Report',N'3 years',N'Objective status report showing the target, the measured position, the trend and the conclusion per objective.'),
  (136,N'OBG-601',N'Meeting minutes',N'3 years',N'Minutes recording top management''s consideration of the status and any decisions taken.'),
  (137,N'OBG-609',N'Checklist',N'Duration of engagement plus 3 years',N'Completed competence verification record for the joiner, naming the role, the profile and the conclusion.'),
  (138,N'OBG-609',N'System record',N'Duration of engagement plus 3 years',N'HR onboarding record showing the verification step completed within the due window.'),
  (139,N'OBG-610',N'Report',N'3 years',N'Competence action effectiveness report listing the actions evaluated, the method used and the conclusion.'),
  (140,N'OBG-610',N'Training record',N'Duration of engagement plus 3 years',N'Assessment or attestation records supporting each effectiveness conclusion.'),
  (141,N'OBG-613',N'Training record',N'Duration of engagement plus 3 years',N'Joiner awareness completion record with its date, measured against the joining date.'),
  (142,N'OBG-613',N'Report',N'3 years',N'Exception report of joiners outstanding beyond the window, with the escalation raised.'),
  (143,N'OBG-621',N'Audit report',N'3 years (one certification cycle) minimum',N'Verification report recording the sample, the tests applied, the exceptions found and the conclusion.'),
  (144,N'OBG-621',N'Checklist',N'3 years',N'Completed document control test sheets for the sampled documents.'),
  (145,N'OBG-634',N'Audit report',N'3 years (one certification cycle) minimum',N'Re-performance report showing the measures tested, the original and re-performed results, and the divergences found.'),
  (146,N'OBG-634',N'Report',N'3 years',N'Analysis of any method or population changes identified, and the corrections made.'),
  (147,N'OBG-637',N'Audit report',N'3 years (one certification cycle) minimum',N'Internal audit report with the criteria, scope, evidence examined, findings and conclusion on conformity and effectiveness.'),
  (148,N'OBG-637',N'Checklist',N'3 years (one certification cycle) minimum',N'Completed audit working papers and test sheets supporting the findings.'),
  (149,N'OBG-646',N'Report',N'3 years',N'Improvement effectiveness report showing the intended effect, the before and after position, and the conclusion per improvement.'),
  (150,N'OBG-646',N'Register extract',N'Life of the register plus 3 years',N'Backlog extract showing improvements returned for a revised approach.');
INSERT #obl_evidence
  (seq,sheet_obligation_no,evidence_type_name,retention_period,evidence_details) VALUES
  (151,N'OBG-650',N'Report',N'3 years',N'Corrective action effectiveness review report listing the actions reviewed, the evidence examined and the conclusion.'),
  (152,N'OBG-650',N'Register extract',N'Life of the register plus 3 years',N'Nonconformity register extract showing actions reopened following an ineffective conclusion.'),
  (153,N'OBG-560',N'Register extract',N'Life of the register plus 3 years',N'Updated ISMS context register with the revision note identifying the triggering change.'),
  (154,N'OBG-560',N'Report',N'3 years',N'Short impact note recording what the change means for scope, risk and objectives, and what was raised onward.'),
  (155,N'OBG-563',N'Register extract',N'Life of the register plus 3 years',N'Register entry for the new or changed obligation with its source, applicability assessment and compliance date.'),
  (156,N'OBG-563',N'Report',N'3 years',N'Applicability and gap note, and the reference of any risk, objective or change raised as a result.'),
  (157,N'OBG-566',N'Approved document',N'Current version plus 3 superseded versions, minimum 5 years',N'Reissued scope statement with the revision note identifying the change.'),
  (158,N'OBG-566',N'Signed approval',N'3 years',N'Approval record for the reissued scope.'),
  (159,N'OBG-578',N'Signed approval',N'Current version plus 3 superseded versions, minimum 5 years',N'Reassignment record naming the new holder and the effective date.'),
  (160,N'OBG-578',N'Communication record',N'3 years',N'Communication of the reassignment to the affected parties.'),
  (161,N'OBG-597',N'Signed approval',N'Life of the risk plus 3 years',N'Escalation record and the resulting decision - extended treatment or documented acceptance by the permitted authority.'),
  (162,N'OBG-597',N'Meeting minutes',N'3 years',N'Minutes of the forum at which the out-of-criteria residual risk was considered.'),
  (163,N'OBG-605',N'Report',N'3 years',N'Resource shortfall notification stating the activity affected, the ISMS consequence and the proposed remedy.'),
  (164,N'OBG-605',N'Meeting minutes',N'3 years',N'Minutes recording top management''s decision on the shortfall.'),
  (165,N'OBG-623',N'Report',N'3 years',N'Consequence review record stating what changed, its effects, the mitigation taken and the wider exposure assessed.'),
  (166,N'OBG-623',N'System record',N'3 years',N'Change or configuration records evidencing the correction applied.'),
  (167,N'OBG-626',N'Report',N'Life of the risk plus 3 years',N'Change-triggered risk assessment record identifying the trigger, the scope assessed and the risks arising.'),
  (168,N'OBG-626',N'Register extract',N'Life of the risk plus 3 years',N'Risk register entries created or revised as a result of the assessment.'),
  (169,N'OBG-630',N'Signed approval',N'Life of the risk plus 3 years',N'Risk owner re-approval of the revised date or recorded acceptance of the interim residual risk.'),
  (170,N'OBG-630',N'Report',N'3 years',N'Slippage notification record with the reason and the exposure stated.'),
  (171,N'OBG-647',N'Register extract',N'Life of the register plus 3 years',N'Nonconformity register entry with its nature, source, date, requirement breached, correction applied and consequences addressed.'),
  (172,N'OBG-647',N'Report',N'3 years',N'Correction record evidencing the action taken and its completion.'),
  (173,N'OBG-651',N'Plan',N'3 years',N'ISMS change record raised from the corrective action, cross-referenced to the nonconformity.'),
  (174,N'OBG-651',N'Register extract',N'Life of the register plus 3 years',N'Nonconformity register entry showing the change reference and the closure dependency.'),
  (175,N'OBG-567',N'Register extract',N'Life of the register plus 3 years',N'Interface and dependency list from the scope statement, reconciled against the supplier and service registers.'),
  (176,N'OBG-567',N'Audit report',N'3 years (one certification cycle) minimum',N'Internal audit finding sheet from the scope boundary test, including any exceptions and their treatment.'),
  (177,N'OBG-589',N'System record',N'Life of the risk plus 3 years',N'Risk register audit trail showing who recorded each acceptance or treatment decision and against which authority level.'),
  (178,N'OBG-589',N'Audit report',N'3 years (one certification cycle) minimum',N'Audit test of acceptance decisions against the approved acceptance authority, with exceptions listed.'),
  (179,N'OBG-594',N'Audit report',N'3 years (one certification cycle) minimum',N'Internal audit test of a sample of Statement of Applicability entries against the implementation evidence held.'),
  (180,N'OBG-594',N'Report',N'3 years',N'Exception report listing entries failing the test and the corrective action raised.');
INSERT #obl_evidence
  (seq,sheet_obligation_no,evidence_type_name,retention_period,evidence_details) VALUES
  (181,N'OBG-603',N'System record',N'3 years',N'ISMS change register audit trail showing the plan, the approver and the implementation date for each change.'),
  (182,N'OBG-603',N'Audit report',N'3 years (one certification cycle) minimum',N'Audit test reconciling ISMS documents and configurations actually in force against approved change records.'),
  (183,N'OBG-618',N'System record',N'3 years',N'Document management audit trail showing approval status against issue status for each controlled document.'),
  (184,N'OBG-618',N'Audit report',N'3 years (one certification cycle) minimum',N'Audit test of documents in operational use against their recorded approval status, with exceptions listed.'),
  (185,N'OBG-639',N'Signed approval',N'3 years (one certification cycle) minimum',N'Auditor independence declaration for each audit, signed before fieldwork.'),
  (186,N'OBG-639',N'Plan',N'3 years (one certification cycle) minimum',N'Audit plan showing the auditors assigned and their relationship to the area audited.');

-- ---------------------------------------------------------------
-- Frequency translation table.  See FREQUENCIES in the header.
-- sheet_text is matched case-insensitively and after trimming.
-- option_value NULL means "store no frequency".
-- ---------------------------------------------------------------
CREATE TABLE #freq_map(
  sheet_text   NVARCHAR(250) NOT NULL PRIMARY KEY,
  option_value NVARCHAR(100) NULL);

INSERT #freq_map(sheet_text, option_value) VALUES
 (N'Annually',                                                        N'Annual'),
 (N'At least annually',                                               N'Annual'),
 (N'Annually, to the schedule set in the internal audit programme',   N'Annual'),
 (N'Quarterly',                                                       N'Quarterly'),
 (N'Monthly',                                                         N'Monthly'),
 (N'Continuous, reviewed annually',                                   N'Continuous'),
 (N'On each audit',                                                   N'Event Driven'),
 (N'On each occurrence',                                              N'Event Driven'),
 (N'On each review',                                                  N'Event Driven'),
 (N'On each plan issue',                                              N'Event Driven'),
 (N'On each policy issue',                                            N'Event Driven'),
 (N'N/A',                                                             NULL);

-- ---------------------------------------------------------------
-- Validation
-- ---------------------------------------------------------------
-- 1. Obligation Name is the natural key: it must be unique in the sheet.
IF EXISTS(SELECT 1 FROM #obl GROUP BY obligation_name HAVING COUNT(*) > 1)
BEGIN
  SET @missing = STUFF((SELECT DISTINCT N', ' + obligation_name FROM #obl
                        GROUP BY obligation_name HAVING COUNT(*) > 1
                        FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'Duplicate Obligation Name(s) in the sheet: ', @missing,
                      N'. The name is the natural key for this load.');
  THROW 50506, @error, 1;
END

-- 2. Every evidence row must belong to a staged Obligation, and every
--    Obligation must carry at least one. A regenerated workbook that
--    changed the evidence-per-obligation shape is caught here rather than
--    producing Obligations with no proof attached.
IF EXISTS(SELECT 1 FROM #obl_evidence e
          WHERE NOT EXISTS(SELECT 1 FROM #obl o WHERE o.sheet_obligation_no = e.sheet_obligation_no))
BEGIN
  SET @error = N'An evidence row refers to an Obligation No that is not staged. Regenerate the script.';
  THROW 50507, @error, 1;
END
IF EXISTS(SELECT 1 FROM #obl o
          WHERE NOT EXISTS(SELECT 1 FROM #obl_evidence e WHERE e.sheet_obligation_no = o.sheet_obligation_no))
BEGIN
  SET @missing = STUFF((SELECT N', ' + o.sheet_obligation_no FROM #obl o
                        WHERE NOT EXISTS(SELECT 1 FROM #obl_evidence e
                                         WHERE e.sheet_obligation_no = o.sheet_obligation_no)
                        FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'Obligation(s) with no evidence row: ', @missing, N'.');
  THROW 50508, @error, 1;
END

-- 3. Every Practice Name must resolve. 062 loads them.
IF EXISTS(SELECT 1 FROM #obl o
          WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.requirement r
                           WHERE r.requirement_name = o.practice_name))
BEGIN
  SET @missing = STUFF((SELECT DISTINCT N', ' + o.practice_name FROM #obl o
                        WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.requirement r
                                         WHERE r.requirement_name = o.practice_name)
                        FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'Practice Name(s) not found: ', @missing,
                      N'. Run 062_iso_27001_clauses_practices.sql first.');
  THROW 50509, @error, 1;
END

-- 4. Every Practice must have an active Statement link, because that is
--    where the Obligation's Release and Statement come from.
IF EXISTS(SELECT 1 FROM #obl o
          JOIN GRAC_New.requirement r ON r.requirement_name = o.practice_name
          WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement_requirement_map m
                           WHERE m.requirement_id = r.requirement_id AND m.status = N'Active'))
BEGIN
  SET @missing = STUFF((SELECT DISTINCT N', ' + o.practice_name
                        FROM #obl o
                        JOIN GRAC_New.requirement r ON r.requirement_name = o.practice_name
                        WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement_requirement_map m
                                         WHERE m.requirement_id = r.requirement_id AND m.status = N'Active')
                        FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'Practice(s) with no active Statement link: ', @missing,
                      N'. 062 must complete before 063.');
  THROW 50510, @error, 1;
END

-- 5. One release, for the same reason 062 insists on it.
SELECT @release_count = COUNT(DISTINCT fs.release_id), @release_id = MIN(fs.release_id)
FROM #obl o
JOIN GRAC_New.requirement r ON r.requirement_name = o.practice_name
JOIN GRAC_New.framework_statement_requirement_map m
  ON m.requirement_id = r.requirement_id AND m.status = N'Active'
JOIN GRAC_New.framework_statement fs ON fs.framework_statement_id = m.framework_statement_id;

IF @release_count <> 1
BEGIN
  SET @error = CONCAT(N'The Practices resolve to ', ISNULL(@release_count, 0),
                      N' releases; exactly one is required.');
  THROW 50511, @error, 1;
END

-- 6. Every frequency the sheet uses must be in #freq_map. An unmapped
--    value must stop the load, not quietly become NULL.
IF EXISTS(SELECT 1 FROM #obl o
          WHERE o.execution_frequency_text IS NOT NULL
            AND NOT EXISTS(SELECT 1 FROM #freq_map f
                           WHERE f.sheet_text = o.execution_frequency_text))
   OR EXISTS(SELECT 1 FROM #obl o
             WHERE o.assurance_frequency_text IS NOT NULL
               AND NOT EXISTS(SELECT 1 FROM #freq_map f
                              WHERE f.sheet_text = o.assurance_frequency_text))
BEGIN
  SET @missing = STUFF((
    SELECT DISTINCT N', ' + t.v FROM (
      SELECT execution_frequency_text v FROM #obl
      WHERE execution_frequency_text IS NOT NULL
        AND NOT EXISTS(SELECT 1 FROM #freq_map f WHERE f.sheet_text = execution_frequency_text)
      UNION
      SELECT assurance_frequency_text FROM #obl
      WHERE assurance_frequency_text IS NOT NULL
        AND NOT EXISTS(SELECT 1 FROM #freq_map f WHERE f.sheet_text = assurance_frequency_text)) t
    FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'Frequency value(s) with no entry in #freq_map: ', @missing,
                      N'. Add them to the table near the top of this script and rerun.');
  THROW 50512, @error, 1;
END

-- 7. Every frequency #freq_map points AT must exist as an active option.
IF EXISTS(SELECT 1 FROM #freq_map f
          WHERE f.option_value IS NOT NULL
            AND NOT EXISTS(SELECT 1 FROM GRAC_New.reference_option ro
                           WHERE ro.option_group = N'frequency-types'
                             AND ro.status = N'Active'
                             AND ro.option_value = f.option_value))
BEGIN
  SET @missing = STUFF((SELECT DISTINCT N', ' + f.option_value FROM #freq_map f
                        WHERE f.option_value IS NOT NULL
                          AND NOT EXISTS(SELECT 1 FROM GRAC_New.reference_option ro
                                         WHERE ro.option_group = N'frequency-types'
                                           AND ro.status = N'Active'
                                           AND ro.option_value = f.option_value)
                        FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'#freq_map points at frequency option(s) that do not exist: ', @missing,
                      N'. Run 011_seed_frequency_standard_values.sql.');
  THROW 50513, @error, 1;
END

-- 8. Event-driven Assurance rows need their domain / event to exist.
IF EXISTS(SELECT 1 FROM #obl o
          WHERE o.type_code = N'Assurance'
            AND o.trigger_mode = N'Event driven'
            AND NOT EXISTS(
                  SELECT 1
                  FROM GRAC_New.event_type_master leaf
                  JOIN GRAC_New.event_type_master root ON root.event_type_id = leaf.parent_event_type_id
                  WHERE leaf.status = N'Active' AND root.status = N'Active'
                    AND leaf.event_name = o.event_name AND root.event_name = o.event_domain))
BEGIN
  SET @missing = STUFF((SELECT DISTINCT N', ' + o.event_domain + N' / ' + o.event_name
                        FROM #obl o
                        WHERE o.type_code = N'Assurance' AND o.trigger_mode = N'Event driven'
                          AND NOT EXISTS(
                                SELECT 1 FROM GRAC_New.event_type_master leaf
                                JOIN GRAC_New.event_type_master root ON root.event_type_id = leaf.parent_event_type_id
                                WHERE leaf.status = N'Active' AND root.status = N'Active'
                                  AND leaf.event_name = o.event_name AND root.event_name = o.event_domain)
                        FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'Event domain / event not found in event_type_master: ', @missing,
                      N'. Create it, or change those rows to Scheduled in the workbook.');
  THROW 50514, @error, 1;
END

-- ---------------------------------------------------------------
-- 1. Seed the missing evidence types
--
-- Case-insensitive NOT EXISTS, so 'Meeting minutes' does not create a
-- second 'Meeting Minutes'. The code is derived from the name and is what
-- 012's seed keys on.
-- ---------------------------------------------------------------
CREATE TABLE #ev_seed(
  evidence_type_name NVARCHAR(160) NOT NULL PRIMARY KEY,
  evidence_type_code NVARCHAR(60)  NOT NULL);

INSERT #ev_seed(evidence_type_name, evidence_type_code) VALUES
 (N'Approved document',    N'APPROVED-DOC'),
 (N'Audit report',         N'AUDIT-REPORT'),
 (N'Checklist',            N'CHECKLIST'),
 (N'Communication record', N'COMMS-RECORD'),
 (N'Plan',                 N'PLAN'),
 (N'Register extract',     N'REGISTER-EXTRACT'),
 (N'Report',               N'REPORT'),
 (N'Signed approval',      N'SIGNED-APPROVAL'),
 (N'System record',        N'SYSTEM-RECORD'),
 (N'Training record',      N'TRAINING-RECORD');

IF @seed_evidence = 1
BEGIN
  INSERT GRAC_New.evidence_type_master(evidence_type_code, evidence_type_name, display_order, is_active, entered_by)
  SELECT s.evidence_type_code, s.evidence_type_name,
         100 + ROW_NUMBER() OVER (ORDER BY s.evidence_type_name), 1, @by
  FROM #ev_seed s
  WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.evidence_type_master t
                   WHERE t.evidence_type_name = s.evidence_type_name
                      OR t.evidence_type_code = s.evidence_type_code);
  SET @ins_evtype = @@ROWCOUNT;
END

-- Whether seeded or not, every evidence type the sheet uses must now
-- resolve to an active master row.
IF EXISTS(SELECT 1 FROM #obl_evidence e
          WHERE e.evidence_type_name IS NOT NULL
            AND NOT EXISTS(SELECT 1 FROM GRAC_New.evidence_type_master t
                           WHERE t.evidence_type_name = e.evidence_type_name AND t.is_active = 1))
BEGIN
  SET @missing = STUFF((SELECT DISTINCT N', ' + e.evidence_type_name FROM #obl_evidence e
                        WHERE e.evidence_type_name IS NOT NULL
                          AND NOT EXISTS(SELECT 1 FROM GRAC_New.evidence_type_master t
                                         WHERE t.evidence_type_name = e.evidence_type_name AND t.is_active = 1)
                        FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'Evidence Type(s) not found or inactive: ', @missing,
                      N'. Set @seed_evidence = 1, or add them to evidence_type_master first.');
  THROW 50515, @error, 1;
END

-- ---------------------------------------------------------------
-- 2. Obligation master
--
-- requirement_id / release_id on this table are the pre-019 columns. They
-- are still populated, as 054 does, so a legacy reader sees a sensible
-- parent; the authoritative link is the mapping table written in step 5.
-- Where a Practice covers several Statements, the FIRST is recorded here
-- and ALL of them get mapping rows.
-- ---------------------------------------------------------------
DECLARE @newobl TABLE(obligation_id BIGINT, obligation_name NVARCHAR(500));

INSERT GRAC_New.requirement_obligation
  (requirement_id, release_id, obligation_type_id, obligation_name, obligation_text,
   execution_frequency_id, retention_requirement, keywords, remarks, status, entered_by)
OUTPUT inserted.obligation_id, inserted.obligation_name INTO @newobl
SELECT r.requirement_id,
       @release_id,
       CASE o.type_code WHEN N'State'         THEN @type_state
                        WHEN N'Execution'     THEN @type_exec
                        WHEN N'Assurance'     THEN @type_assur
                        WHEN N'EventResponse' THEN @type_event
                        ELSE @type_constr END,
       o.obligation_name,
       o.obligation_desc,
       fx.reference_option_id,
       -- Retention lives per evidence spec; the master column carries the
       -- first one so the grid has something to show.
       (SELECT TOP 1 e.retention_period FROM #obl_evidence e
        WHERE e.sheet_obligation_no = o.sheet_obligation_no AND e.retention_period IS NOT NULL
        ORDER BY e.seq),
       o.keywords,
       CONCAT(N'Bulk load 063. Sheet Obligation No: ', o.sheet_obligation_no,
              N'. Practice: ', o.practice_name, N'.'),
       N'Active', @by
FROM #obl o
JOIN GRAC_New.requirement r ON r.requirement_name = o.practice_name
LEFT JOIN #freq_map f ON f.sheet_text = o.execution_frequency_text
LEFT JOIN GRAC_New.reference_option fx
       ON fx.option_group = N'frequency-types' AND fx.status = N'Active'
      AND fx.option_value = f.option_value
WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.requirement_obligation x
                 WHERE x.obligation_name = o.obligation_name);

SET @ins_obl = @@ROWCOUNT;

-- Rejoin every staged row to its obligation_id, whether inserted now or
-- already present, so a rerun repairs missing detail instead of skipping.
CREATE TABLE #key(
  seq           INT    NOT NULL PRIMARY KEY,
  obligation_id BIGINT NOT NULL);

INSERT #key(seq, obligation_id)
SELECT o.seq, ro.obligation_id
FROM #obl o
JOIN GRAC_New.requirement_obligation ro ON ro.obligation_name = o.obligation_name;

-- ---------------------------------------------------------------
-- 3. Typed detail, one branch per taxonomy type
--
-- remarks carries the sheet's own frequency wording wherever the mapping
-- lost it -- see FREQUENCIES in the header.
-- ---------------------------------------------------------------
INSERT GRAC_New.obligation_state_rule
  (obligation_id, attribute, operator, value, unit, tolerance, remarks, status, entered_by)
SELECT k.obligation_id, o.attribute, o.operator, o.state_value, o.unit, o.tolerance,
       CONCAT(N'Bulk load 063 from ', o.sheet_obligation_no, N'.'), N'Active', @by
FROM #obl o JOIN #key k ON k.seq = o.seq
WHERE o.type_code = N'State'
  AND o.attribute IS NOT NULL AND o.operator IS NOT NULL AND o.state_value IS NOT NULL
  AND NOT EXISTS(SELECT 1 FROM GRAC_New.obligation_state_rule x
                 WHERE x.obligation_id = k.obligation_id AND x.status = N'Active');
SET @ins_state = @@ROWCOUNT;

INSERT GRAC_New.obligation_execution_spec
  (obligation_id, action, execution_frequency_id, trigger_condition, responsible_party,
   due_within, remarks, status, entered_by)
SELECT k.obligation_id, o.action, fx.reference_option_id, o.trigger_condition,
       o.responsible_party, o.due_within,
       CONCAT(N'Bulk load 063 from ', o.sheet_obligation_no,
              N'. Sheet Execution Frequency: ', ISNULL(o.execution_frequency_text, N'(none)'), N'.'),
       N'Active', @by
FROM #obl o
JOIN #key k ON k.seq = o.seq
LEFT JOIN #freq_map f ON f.sheet_text = o.execution_frequency_text
LEFT JOIN GRAC_New.reference_option fx
       ON fx.option_group = N'frequency-types' AND fx.status = N'Active'
      AND fx.option_value = f.option_value
WHERE o.type_code = N'Execution' AND o.action IS NOT NULL
  AND NOT EXISTS(SELECT 1 FROM GRAC_New.obligation_execution_spec x
                 WHERE x.obligation_id = k.obligation_id AND x.status = N'Active');
SET @ins_exec = @@ROWCOUNT;

INSERT GRAC_New.obligation_assurance_spec
  (obligation_id, verification_method, scope, assurance_frequency_id, assurance_party,
   trigger_mode, event_type_id, sla_days, remarks, status, entered_by)
SELECT k.obligation_id, o.verification_method, o.assurance_scope,
       -- ck_cm_assurance_spec_trigger: Scheduled carries a frequency and no
       -- event, EventDriven carries an event and no frequency.
       CASE WHEN o.trigger_mode = N'Event driven' THEN NULL ELSE fx.reference_option_id END,
       o.assurance_party,
       CASE WHEN o.trigger_mode = N'Event driven' THEN N'EventDriven' ELSE N'Scheduled' END,
       CASE WHEN o.trigger_mode = N'Event driven' THEN ev.event_type_id ELSE NULL END,
       CASE WHEN o.trigger_mode = N'Event driven' THEN o.sla_days ELSE NULL END,
       CONCAT(N'Bulk load 063 from ', o.sheet_obligation_no,
              N'. Sheet Assurance Frequency: ', ISNULL(o.assurance_frequency_text, N'(none)'), N'.'),
       N'Active', @by
FROM #obl o
JOIN #key k ON k.seq = o.seq
LEFT JOIN #freq_map f ON f.sheet_text = o.assurance_frequency_text
LEFT JOIN GRAC_New.reference_option fx
       ON fx.option_group = N'frequency-types' AND fx.status = N'Active'
      AND fx.option_value = f.option_value
LEFT JOIN (
      SELECT leaf.event_type_id, leaf.event_name, root.event_name AS domain_name
      FROM GRAC_New.event_type_master leaf
      JOIN GRAC_New.event_type_master root ON root.event_type_id = leaf.parent_event_type_id
      WHERE leaf.status = N'Active' AND root.status = N'Active'
) ev ON ev.event_name = o.event_name AND ev.domain_name = o.event_domain
WHERE o.type_code = N'Assurance' AND o.verification_method IS NOT NULL
  AND NOT EXISTS(SELECT 1 FROM GRAC_New.obligation_assurance_spec x
                 WHERE x.obligation_id = k.obligation_id AND x.status = N'Active');
SET @ins_assur = @@ROWCOUNT;

INSERT GRAC_New.obligation_event_response
  (obligation_id, trigger_event, response_action, sla_value, sla_unit, escalation_path,
   remarks, status, entered_by)
SELECT k.obligation_id, o.trigger_event, o.response_action, o.sla_value, o.sla_unit,
       o.escalation_path,
       CONCAT(N'Bulk load 063 from ', o.sheet_obligation_no, N'.'), N'Active', @by
FROM #obl o JOIN #key k ON k.seq = o.seq
WHERE o.type_code = N'EventResponse'
  AND o.trigger_event IS NOT NULL AND o.response_action IS NOT NULL
  AND NOT EXISTS(SELECT 1 FROM GRAC_New.obligation_event_response x
                 WHERE x.obligation_id = k.obligation_id AND x.status = N'Active');
SET @ins_event = @@ROWCOUNT;

INSERT GRAC_New.obligation_constraint_rule
  (obligation_id, prohibited_condition, scope, exception_policy, remarks, status, entered_by)
SELECT k.obligation_id, o.prohibited_condition, o.constraint_scope, o.exception_policy,
       CONCAT(N'Bulk load 063 from ', o.sheet_obligation_no, N'.'), N'Active', @by
FROM #obl o JOIN #key k ON k.seq = o.seq
WHERE o.type_code = N'Constraint' AND o.prohibited_condition IS NOT NULL
  AND NOT EXISTS(SELECT 1 FROM GRAC_New.obligation_constraint_rule x
                 WHERE x.obligation_id = k.obligation_id AND x.status = N'Active');
SET @ins_constr = @@ROWCOUNT;

-- ---------------------------------------------------------------
-- 4. Evidence specs -- two per Obligation
-- ---------------------------------------------------------------
INSERT GRAC_New.requirement_obligation_evidence
  (obligation_id, evidence_type_id, frequency_id, retention_requirement, remarks, status, entered_by)
SELECT k.obligation_id, t.evidence_type_id, NULL, e.retention_period, e.evidence_details,
       N'Active', @by
FROM #obl_evidence e
JOIN #obl o ON o.sheet_obligation_no = e.sheet_obligation_no
JOIN #key k ON k.seq = o.seq
JOIN GRAC_New.evidence_type_master t
  ON t.evidence_type_name = e.evidence_type_name AND t.is_active = 1
WHERE e.evidence_type_name IS NOT NULL
  AND NOT EXISTS(SELECT 1 FROM GRAC_New.requirement_obligation_evidence x
                 WHERE x.obligation_id = k.obligation_id
                   AND x.evidence_type_id = t.evidence_type_id
                   AND x.status = N'Active');
SET @ins_evid = @@ROWCOUNT;

-- ---------------------------------------------------------------
-- 5. Obligation -> Practice + Release + Statement
--
-- One row per Statement the Practice is linked to, so a Practice covering
-- three sub-clauses gives its Obligations three mapping rows. That is what
-- makes the Obligation reachable from each of those clauses on the
-- Practices - Obligation Mapping screen.
-- ---------------------------------------------------------------
INSERT GRAC_New.obligation_requirement_release_map
  (obligation_id, requirement_id, release_id, framework_statement_id, status, entered_by)
SELECT DISTINCT k.obligation_id, r.requirement_id, fs.release_id, fs.framework_statement_id,
       N'Active', @by
FROM #obl o
JOIN #key k ON k.seq = o.seq
JOIN GRAC_New.requirement r ON r.requirement_name = o.practice_name
JOIN GRAC_New.framework_statement_requirement_map m
  ON m.requirement_id = r.requirement_id AND m.status = N'Active'
JOIN GRAC_New.framework_statement fs ON fs.framework_statement_id = m.framework_statement_id
WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.obligation_requirement_release_map x
                 WHERE x.obligation_id = k.obligation_id
                   AND x.requirement_id = r.requirement_id
                   AND x.release_id = fs.release_id
                   AND x.framework_statement_id = fs.framework_statement_id
                   AND x.status = N'Active');
SET @ins_map = @@ROWCOUNT;

-- ---------------------------------------------------------------
-- 6. Audit trail
--
-- One Add event per newly inserted Obligation, with field-level detail,
-- so these rows render on the Audit Traceability screen exactly like an
-- interactive save. Only the rows THIS run inserted are recorded.
-- ---------------------------------------------------------------
DECLARE @events TABLE(audit_event_id BIGINT, obligation_id BIGINT);

INSERT GRAC_New.audit_trace_event
  (entity_type, entity_id, action_type, table_name, record_reference, remarks, status, entered_by)
OUTPUT inserted.audit_event_id, inserted.entity_id INTO @events
SELECT N'obligations', n.obligation_id, N'Add', N'requirement_obligation',
       n.obligation_name,
       N'Bulk load: migration 063 (ISO/IEC 27001:2022 Clauses 4-10)',
       N'Active', @by
FROM @newobl n;

INSERT GRAC_New.audit_trace_detail(audit_event_id, field_name, old_value, new_value, entered_by)
SELECT e.audit_event_id, d.field_name, NULL, d.new_value, @by
FROM @events e
JOIN GRAC_New.requirement_obligation ro ON ro.obligation_id = e.obligation_id
JOIN #obl o ON o.obligation_name = ro.obligation_name
CROSS APPLY (VALUES
    (N'Obligation Name',        o.obligation_name),
    (N'Obligation Type',        o.type_code),
    (N'Obligation Description', o.obligation_desc),
    (N'Practice',               o.practice_name),
    (N'Keywords',               o.keywords),
    (N'Sheet Obligation No',    o.sheet_obligation_no)
) d(field_name, new_value)
WHERE d.new_value IS NOT NULL;

COMMIT TRANSACTION;

-- ---------------------------------------------------------------
-- Report
-- ---------------------------------------------------------------
PRINT CONCAT(N'063 complete. Evidence types seeded: ', @ins_evtype,
             N'; Obligations inserted: ', @ins_obl,
             N' (State ', @ins_state, N', Execution ', @ins_exec,
             N', Assurance ', @ins_assur, N', EventResponse ', @ins_event,
             N', Constraint ', @ins_constr, N')',
             N'; evidence specs: ', @ins_evid,
             N'; mapping rows: ', @ins_map,
             N'; release_id: ', @release_id, N'.');

SELECT Section = N'Loaded obligations by type',
       t.type_code, obligations = COUNT(*)
FROM #obl o
JOIN #key k ON k.seq = o.seq
JOIN GRAC_New.requirement_obligation ro ON ro.obligation_id = k.obligation_id
JOIN GRAC_New.obligation_type_master t ON t.obligation_type_id = ro.obligation_type_id
GROUP BY t.type_code
ORDER BY t.type_code;

-- Completeness. Every Obligation should have exactly one typed detail row,
-- two evidence specs and at least one mapping row. Anything listed here
-- loaded incompletely and is the first thing to look at.
SELECT Section = N'WARNING - incomplete obligation',
       ro.obligation_id, ro.obligation_name, x.detail_rows, x.evidence_rows, x.mapping_rows
FROM #obl o
JOIN #key k ON k.seq = o.seq
JOIN GRAC_New.requirement_obligation ro ON ro.obligation_id = k.obligation_id
CROSS APPLY (SELECT
    detail_rows =
        (SELECT COUNT(*) FROM GRAC_New.obligation_state_rule       d WHERE d.obligation_id = ro.obligation_id AND d.status = N'Active')
      + (SELECT COUNT(*) FROM GRAC_New.obligation_execution_spec   d WHERE d.obligation_id = ro.obligation_id AND d.status = N'Active')
      + (SELECT COUNT(*) FROM GRAC_New.obligation_assurance_spec   d WHERE d.obligation_id = ro.obligation_id AND d.status = N'Active')
      + (SELECT COUNT(*) FROM GRAC_New.obligation_event_response   d WHERE d.obligation_id = ro.obligation_id AND d.status = N'Active')
      + (SELECT COUNT(*) FROM GRAC_New.obligation_constraint_rule  d WHERE d.obligation_id = ro.obligation_id AND d.status = N'Active'),
    evidence_rows =
        (SELECT COUNT(*) FROM GRAC_New.requirement_obligation_evidence d WHERE d.obligation_id = ro.obligation_id AND d.status = N'Active'),
    mapping_rows =
        (SELECT COUNT(*) FROM GRAC_New.obligation_requirement_release_map d WHERE d.obligation_id = ro.obligation_id AND d.status = N'Active')) x
WHERE x.detail_rows <> 1 OR x.evidence_rows <> 2 OR x.mapping_rows < 1
ORDER BY ro.obligation_id;

-- Assurance trigger split. Expect Scheduled 12 (each with a frequency, no
-- event) and EventDriven 2 (each with an event, no frequency).
SELECT Section = N'Assurance trigger split',
       s.trigger_mode,
       specs        = COUNT(*),
       with_event   = SUM(CASE WHEN s.event_type_id IS NOT NULL THEN 1 ELSE 0 END),
       with_freq    = SUM(CASE WHEN s.assurance_frequency_id IS NOT NULL THEN 1 ELSE 0 END)
FROM GRAC_New.obligation_assurance_spec s
JOIN #key k ON k.obligation_id = s.obligation_id
WHERE s.status = N'Active'
GROUP BY s.trigger_mode;

DROP TABLE #obl;
DROP TABLE #obl_evidence;
DROP TABLE #freq_map;
DROP TABLE #ev_seed;
DROP TABLE #key;
END TRY
BEGIN CATCH
  IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
  IF OBJECT_ID('tempdb..#obl')          IS NOT NULL DROP TABLE #obl;
  IF OBJECT_ID('tempdb..#obl_evidence') IS NOT NULL DROP TABLE #obl_evidence;
  IF OBJECT_ID('tempdb..#freq_map')     IS NOT NULL DROP TABLE #freq_map;
  IF OBJECT_ID('tempdb..#ev_seed')      IS NOT NULL DROP TABLE #ev_seed;
  IF OBJECT_ID('tempdb..#key')          IS NOT NULL DROP TABLE #key;
  PRINT N'063 FAILED and was rolled back. Nothing was written.';
  THROW;
END CATCH
GO
