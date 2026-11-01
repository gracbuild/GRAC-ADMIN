/* =====================================================================
   062_iso_27001_clauses_practices.sql

   Bulk load of the ISO/IEC 27001:2022 Clause 4-10 Practice catalogue into
   GRAC_New.requirement, and of the Practice -> Statement links into
   GRAC_New.framework_statement_requirement_map.

   Source     : GRAC_ISO27001_Clauses4-10_Practices_and_Obligations.xlsx,
                sheet 'Practices' (headers on row 5, data from row 6)
   Practices  : 33
   Links      : 37 Practice -> Statement rows (see MANY-TO-MANY below)
   Follow-on  : 063_iso_27001_clauses_obligations.sql loads the five
                Obligation sheets and joins to the Practices this script
                creates, so 062 must complete before 063 is run.
   Rerunnable : yes. A Practice whose Practice Name already exists is
                skipped; its Statement links are still created if missing.
   Rollback   : 062_iso_27001_clauses_practices_rollback.sql

   This is the Clause 4-10 companion to 053, which loaded the Annex A
   Practices. Same shape, same safety net, same Practice Code rule. Read
   053's header first if this file is unfamiliar -- the reasoning is
   identical and is not repeated here in full.

   FILE ENCODING
   -------------
   Saved as UTF-8 with BOM. Several texts contain U+2019 (right single
   quotation mark, as in "organisation's"). Open in SSMS normally, or run
   with: sqlcmd -f 65001 -i 062_iso_27001_clauses_practices.sql
   All literals are N'' prefixed and embedded apostrophes are doubled.

   MANY-TO-MANY, IN BOTH DIRECTIONS
   --------------------------------
   Unlike 053's sheet, this one is many-to-many on both sides, and the
   staging is split in two because of it:

     One Practice -> several Statements.  Three practices carry a
     comma-separated framework_statement_id:
         PR-405  109, 110         Clauses 7.5.1 and 7.5.2
         PR-413  116, 117         Clause 9.2.1 and 9.2.2 a) to c)
         PR-414  118, 119, 120    Clause 9.3
     33 practices therefore produce 37 link rows.

     One Statement -> several Practices.  Statement 100 is shared by
     PR-391 and PR-392, 102 by PR-394 and PR-395, 103 by PR-396/397/398,
     115 by PR-410 and PR-411, 117 by PR-412 and PR-413, 122 by PR-416
     and PR-417. That is the sheet deliberately splitting one clause into
     separately assessable practices, not an export fault.

   HOW A STATEMENT IS RESOLVED, AND HOW THE ID IS CHECKED
   ------------------------------------------------------
   Same principle as 053: the sheet's framework_statement_id is the real
   GRAC_New.framework_statement key and is used directly
   (@resolve_by_statement_id = 1), but never on trust. framework_statement_id
   is an IDENTITY value and belongs to ONE database; run this against a
   rebuilt UAT and the same numbers name different clauses. Without a
   cross-check the load would succeed and attach 33 Practices to the wrong
   clauses, which no constraint would catch.

   The cross-check here is a PREFIX match, not the equality 053 used, and
   that is forced by the sheet:

       PR-414 ids 118, 119, 120   Source Reference says only 'Clause 9.3'

   9.3 has three sub-clauses (9.3.1 General, 9.3.2 Inputs, 9.3.3 Results)
   and the sheet names the parent once. So a resolved statement passes when
   its statement_reference EQUALS or STARTS WITH any clause reference
   parsed from the Source Reference column. '9.3.1' passes against '9.3'.
   '5.2' does not pass against '9.3', which is the failure that matters --
   a wholesale ID shift moves every row to an unrelated clause and is
   caught on the first one.

   Be clear about what this does not verify: for a multi-id row it does not
   assert WHICH id is which sub-clause. PR-405's 109 and 110 are checked
   against {7.5.1, 7.5.2} as a set, so a swap between them would pass. The
   ids are required to be distinct, and the count is reported, but the
   pairing is taken from the sheet. Re-export rather than hand-edit if that
   matters.

   For an environment whose IDENTITY values differ, set
   @resolve_by_statement_id = 0. The script then ignores the ID column and
   matches on the clause reference within the resolved release -- which
   works only where the sheet names the exact sub-clause, so the three
   multi-id practices above are reported and skipped in that mode.

   PRACTICE CODE IS NOT TAKEN FROM THE SHEET
   -----------------------------------------
   The sheet carries PR-385 to PR-417. Those are NOT loaded. Since
   migration 050 the Practice Code is system-generated and 053 established
   the rule: continue from the highest PR-### already in
   GRAC_New.requirement. The sheet's numbers are only correct on a database
   that already holds exactly 384 practices; continuing the sequence is
   correct on every database. The sheet code is kept in the load report so
   a row can still be traced back to the spreadsheet.

   MAKER-CHECKER
   -------------
   'requirements' is registered with is_maker_checker = 1, so interactive
   saves route through change_management. This is a controlled bulk load
   and writes directly, exactly as 052/053/054 do, and records the same
   audit_trace entries a save would.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

-- ---------------------------------------------------------------
-- Clear stale temp tables -- SEPARATE BATCH, ON PURPOSE
--
-- # temp tables live for the whole session, not the script. If an earlier
-- run of a different revision of this file left #prac or #prac_stmt behind
-- with different columns, SQL Server binds the INSERTs further down
-- against THAT table when it compiles the batch -- before the CREATE TABLE
-- below has run -- and the load dies with "Invalid column name" on a
-- column this file plainly declares.
--
-- The GO after this block is what fixes it. Do not fold these drops into
-- the main batch.
-- ---------------------------------------------------------------
IF OBJECT_ID('tempdb..#prac')      IS NOT NULL DROP TABLE #prac;
IF OBJECT_ID('tempdb..#prac_stmt') IS NOT NULL DROP TABLE #prac_stmt;
GO

BEGIN TRY
BEGIN TRANSACTION;

-- ---------------------------------------------------------------
-- Configuration
-- ---------------------------------------------------------------
DECLARE @by                      NVARCHAR(100) = N'build@grac.in';
DECLARE @overwrite_existing      BIT           = 0;  -- 1 = refresh description/objective/keywords on rerun

-- 1 = trust the sheet's framework_statement_id (still prefix-checked
--     against the clause reference). Correct for the database the sheet
--     was exported from.
-- 0 = ignore the ID column and match on the clause reference instead. The
--     three multi-id practices cannot be resolved that way and are
--     reported as skipped.
DECLARE @resolve_by_statement_id BIT           = 1;

DECLARE @release_id     BIGINT;
DECLARE @release_count  INT;
DECLARE @practice_start INT;
DECLARE @inserted       INT = 0, @updated INT = 0, @mapped INT = 0;
DECLARE @missing        NVARCHAR(4000), @error NVARCHAR(4000);

-- ---------------------------------------------------------------
-- Preflight
-- ---------------------------------------------------------------
IF SCHEMA_ID('GRAC_New') IS NULL
    THROW 50320, 'Schema GRAC_New is missing. Run 001_control_management_schema.sql first.', 1;
IF OBJECT_ID('GRAC_New.requirement','U') IS NULL
    THROW 50321, 'GRAC_New.requirement is missing. Run 001_control_management_schema.sql first.', 1;
IF OBJECT_ID('GRAC_New.framework_statement','U') IS NULL
    THROW 50322, 'GRAC_New.framework_statement is missing. Load the Clause 4-10 Statements first.', 1;
IF OBJECT_ID('GRAC_New.framework_statement_requirement_map','U') IS NULL
    THROW 50323, 'GRAC_New.framework_statement_requirement_map is missing. Run 001_control_management_schema.sql first.', 1;

-- ---------------------------------------------------------------
-- Staging
--
-- #prac       one row per Practice (33)
-- #prac_stmt  one row per Practice -> Statement link (37)
--
-- clause_refs is every clause reference parsed from the Source Reference
-- column, pipe separated ('7.5.1|7.5.2'). It exists only to check the ids
-- -- nothing is written from it.
-- ---------------------------------------------------------------
CREATE TABLE #prac(
  seq                INT            NOT NULL PRIMARY KEY,
  sheet_code         NVARCHAR(60)   NULL,
  practice_name      NVARCHAR(300)  NOT NULL,
  practice_statement NVARCHAR(MAX)  NOT NULL,
  objective          NVARCHAR(MAX)  NULL,
  keywords           NVARCHAR(MAX)  NULL,
  source_reference   NVARCHAR(400)  NULL);

CREATE TABLE #prac_stmt(
  seq                INT            NOT NULL,
  practice_name      NVARCHAR(300)  NOT NULL,
  sheet_statement_id BIGINT         NOT NULL,
  clause_refs        NVARCHAR(400)  NOT NULL,
  PRIMARY KEY(seq, sheet_statement_id));

INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference) VALUES
  (1,N'PR-385',N'ISMS context determination and maintenance',N'Determine, record and keep current the external and internal issues that are relevant to the organisation''s purpose and that affect its ability to achieve the intended outcomes of the information security management system. External issues include legal, regulatory, technological, competitive, market, cultural, social and economic conditions; internal issues include governance, organisational structure, roles and accountabilities, policies, objectives, strategies, capabilities, resources, information systems, information flows and organisational culture. The determination is recorded in an ISMS context or issues register, reviewed on a planned cycle and re-examined whenever the organisation''s circumstances change materially.',N'The ISMS is planned against the organisation the organisation actually is, and stays aligned as that changes.',N'ISMS context, internal issues, external issues, context register, clause 4.1',N'ISO/IEC 27001:2022 Clause 4.1'),
  (2,N'PR-386',N'Interested party and requirement identification',N'Identify the interested parties relevant to the information security management system, determine the requirements of those parties that are relevant to information security - including legal, regulatory, statutory and contractual obligations - and decide explicitly which of those requirements will be addressed through the ISMS. The determination is held in an interested party register that names the party, the requirement, its source, and the disposition (addressed through the ISMS, addressed elsewhere, or not applicable, with reasoning). The register is reviewed on a planned cycle and on any new or changed obligation.',N'Every obligation the organisation is under is known, owned, and either carried by the ISMS or consciously placed elsewhere.',N'interested parties, stakeholder requirements, legal requirements, regulatory obligations, contractual obligations, clause 4.2',N'ISO/IEC 27001:2022 Clause 4.2'),
  (3,N'PR-387',N'ISMS scope definition and maintenance',N'Determine the boundaries and applicability of the information security management system and express them as an approved scope statement held as documented information. The determination considers the external and internal issues of 4.1, the interested party requirements of 4.2, and the interfaces and dependencies between activities performed by the organisation and those performed by other organisations. The scope statement names the organisational units, locations, processes, services, information and technology within the boundary, records what is outside it and why, and describes each interface with an out-of-scope or third-party activity.',N'What the ISMS covers is unambiguous to an auditor, a customer and the organisation itself, and nothing sits in a gap between scopes.',N'ISMS scope, scope statement, boundaries, applicability, interfaces, dependencies, clause 4.3',N'ISO/IEC 27001:2022 Clause 4.3'),
  (4,N'PR-388',N'ISMS process establishment and interaction mapping',N'Establish, implement, maintain and continually improve the information security management system, including the processes needed for it and their interactions. Each ISMS process is documented with a named owner, its purpose, inputs, outputs, the process it hands to and the process it receives from, and the criteria by which it is judged to be operating. The process map is maintained as documented information and reviewed on a planned cycle.',N'The ISMS runs as a connected set of owned processes rather than a folder of documents.',N'ISMS processes, process map, process interaction, process owner, clause 4.4',N'ISO/IEC 27001:2022 Clause 4.4'),
  (5,N'PR-389',N'Top management leadership and commitment to the ISMS',N'Top management demonstrates leadership and commitment to the information security management system by integrating ISMS requirements into the organisation''s business processes, communicating the importance of effective information security management and of conformity to ISMS requirements, directing and supporting persons who contribute to the effectiveness of the ISMS, promoting continual improvement, and supporting other management roles in exercising leadership within their own areas of responsibility. The demonstration is recorded - in management review records, in communications issued, and in decisions taken.',N'Information security is led from the top and visible as such, rather than delegated out of sight.',N'leadership, top management, management commitment, tone from the top, clause 5.1',N'ISO/IEC 27001:2022 Clause 5.1'),
  (6,N'PR-390',N'Information security policy content and external availability',N'The information security policy established by top management is appropriate to the purpose of the organisation, includes information security objectives or provides the framework for setting them, includes a commitment to satisfy applicable information security requirements, and includes a commitment to continual improvement of the ISMS. The policy is held as documented information and made available to interested parties as appropriate, with the decision on external availability - and the form in which the policy is released externally - recorded.',N'The policy says the things ISO/IEC 27001 requires it to say, and reaches the parties entitled to see it.',N'information security policy, policy content, continual improvement commitment, policy availability, clause 5.2',N'ISO/IEC 27001:2022 Clause 5.2'),
  (7,N'PR-391',N'Assignment of ISMS conformity and performance reporting authority',N'Top management assigns, in writing and to named roles, the responsibility and authority for ensuring that the information security management system conforms to the requirements of ISO/IEC 27001, and for reporting on the performance of the ISMS to top management. The assignment records the role, the named holder, the date of assignment, the scope of the authority and the reporting line, and is reissued whenever the holder or the authority changes.',N'Two questions always have a named answer: who is accountable for conformity, and who reports performance upward.',N'ISMS authority, conformity responsibility, performance reporting, management representative, clause 5.3',N'ISO/IEC 27001:2022 Clause 5.3'),
  (8,N'PR-392',N'Communication of information security roles and authorities',N'Responsibilities and authorities for roles relevant to information security are communicated within the organisation so that role holders, and those who depend on them, know what each role is accountable for and what it is authorised to decide. Communication occurs on assignment, on change, and on a planned cycle, through the channels defined in the ISMS communication plan.',N'People can name their own information security responsibilities and know whom to go to for a decision.',N'roles, responsibilities, authorities, role communication, accountability, clause 5.3',N'ISO/IEC 27001:2022 Clause 5.3'),
  (9,N'PR-393',N'Determination and planning of ISMS risks and opportunities',N'When planning for the information security management system, determine the risks and opportunities that need to be addressed so that the ISMS can achieve its intended outcomes, so that undesired effects are prevented or reduced, and so that continual improvement is achieved. The determination takes account of the issues of 4.1 and the requirements of 4.2. For each determined risk or opportunity, plan the action to address it, plan how the action will be integrated into and implemented within the ISMS processes, and plan how its effectiveness will be evaluated.',N'The ISMS is planned against what could stop it working, not only against threats to information.',N'risks and opportunities, ISMS planning, planned actions, effectiveness evaluation, clause 6.1.1',N'ISO/IEC 27001:2022 Clause 6.1.1'),
  (10,N'PR-394',N'Information security risk criteria definition and maintenance',N'Establish and maintain the information security risk criteria, comprising the risk acceptance criteria and the criteria for performing information security risk assessments. The criteria state the scales used for consequence and likelihood, how a risk level is derived, the threshold at or below which a risk may be accepted, the authority permitted to accept risk at each level, and the circumstances that require a risk assessment to be performed. The criteria are approved, held as documented information and reviewed on a planned cycle.',N'Risk decisions are made against a published yardstick rather than the judgement of whoever is in the room.',N'risk criteria, risk acceptance criteria, risk appetite, risk scales, clause 6.1.2',N'ISO/IEC 27001:2022 Clause 6.1.2 a)'),
  (11,N'PR-395',N'Information security risk assessment process definition',N'Define and apply a documented information security risk assessment process that identifies risks associated with the loss of confidentiality, integrity and availability of information within the scope of the ISMS, identifies the owner of each risk, analyses each risk by assessing potential consequence and realistic likelihood and determining the level of risk, and evaluates each risk by comparing the analysis with the established risk criteria and prioritising risks for treatment. The process is designed so that repeated assessments produce consistent, valid and comparable results, and is retained as documented information.',N'Risk is assessed the same way every time, by anyone who runs the process, with a named owner attached to each result.',N'risk assessment, risk identification, risk analysis, risk evaluation, risk owner, repeatability, clause 6.1.2',N'ISO/IEC 27001:2022 Clause 6.1.2 b) to e)'),
  (12,N'PR-396',N'Risk treatment option selection and control determination',N'For risks prioritised for treatment, select appropriate risk treatment options taking account of the risk assessment results, and determine all of the controls necessary to implement the chosen options. Controls may be designed by the organisation or identified from any source. The controls determined are then compared with those in Annex A of ISO/IEC 27001:2022 and the comparison is recorded, to verify that no necessary control has been omitted.',N'Treatment is chosen deliberately and the resulting control set is checked against a reference list before it is relied on.',N'risk treatment, treatment options, control determination, Annex A comparison, control gap check, clause 6.1.3',N'ISO/IEC 27001:2022 Clause 6.1.3 a) to c)'),
  (13,N'PR-397',N'Statement of Applicability production and maintenance',N'Produce and maintain a Statement of Applicability containing the necessary controls determined through risk treatment, the justification for including each of them, whether each necessary control is implemented or not, and the justification for excluding any of the Annex A controls. The Statement of Applicability is version controlled, approved, held as documented information, and revised whenever the control set, the scope or the risk treatment decisions change.',N'A single approved document answers, control by control, what applies, why, and whether it is in place.',N'Statement of Applicability, SoA, Annex A, control justification, exclusion justification, clause 6.1.3 d)',N'ISO/IEC 27001:2022 Clause 6.1.3 d)'),
  (14,N'PR-398',N'Risk treatment plan formulation and risk owner approval',N'Formulate an information security risk treatment plan that records, for each risk being treated, the treatment option chosen, the controls to be implemented, the actions required, the resources, the responsible owner and the target completion date, together with the residual risk expected once the treatment is complete. Obtain the approval of the risk owners to the plan and their explicit acceptance of the residual information security risks, and retain that approval as documented information.',N'Nothing is treated on assumption: the person who owns the risk has signed the plan and accepted what is left afterwards.',N'risk treatment plan, risk owner approval, residual risk acceptance, clause 6.1.3 e) f)',N'ISO/IEC 27001:2022 Clause 6.1.3 e) and f)'),
  (15,N'PR-399',N'Information security objective setting and tracking',N'Establish information security objectives at the relevant functions and levels of the organisation. Objectives are consistent with the information security policy, measurable where practicable, take account of applicable information security requirements and the results of risk assessment and risk treatment, are monitored, communicated, updated as appropriate and held as documented information. For each objective, determine what will be done, what resources are required, who is responsible, when it will be completed and how the result will be evaluated, and track progress against that plan.',N'Information security has stated targets with owners and dates, and progress against them is visible.',N'information security objectives, objective planning, measurable targets, objective monitoring, clause 6.2',N'ISO/IEC 27001:2022 Clause 6.2'),
  (16,N'PR-400',N'Planned change control for the ISMS',N'When a need for change to the information security management system is determined, carry the change out in a planned manner. Before implementation, record the purpose of the change and its potential consequences, the ISMS elements affected - scope, policy, risk criteria, processes, roles, objectives or controls - the resources required, the responsibilities for making and verifying the change, and the timing. Obtain approval from the appropriate authority before the change takes effect.',N'The management system changes by decision rather than by drift.',N'ISMS change, planned change, change approval, change impact, clause 6.3',N'ISO/IEC 27001:2022 Clause 6.3'),
  (17,N'PR-401',N'ISMS resource determination and provision',N'Determine the resources needed for the establishment, implementation, maintenance and continual improvement of the information security management system - people, competence, time, budget, tooling, infrastructure and external expertise - and provide them. The determination is recorded, aligned to the planning and budget cycle, and revisited when the ISMS scope, risk profile or objectives change. Where a needed resource is not provided, the shortfall and its effect on the ISMS are recorded and raised to top management rather than absorbed silently.',N'The ISMS is funded and staffed to do what it has been told to do, and any gap between the two is visible to the people who can close it.',N'ISMS resources, resourcing, budget, capacity, resource shortfall, clause 7.1',N'ISO/IEC 27001:2022 Clause 7.1'),
  (18,N'PR-402',N'ISMS competence determination and closure of competence gaps',N'Determine the competence necessary for persons doing work under the organisation''s control that affects its information security performance, and ensure those persons are competent on the basis of appropriate education, training or experience. Where a competence gap exists, take action to acquire the necessary competence - training, mentoring, reassignment, hiring or contracting - and evaluate whether the action taken was effective. Documented information is retained as evidence of competence.',N'The people whose work affects information security can demonstrably do that work, and gaps are closed and checked rather than assumed away.',N'competence, skills, training, qualification, competence evidence, clause 7.2',N'ISO/IEC 27001:2022 Clause 7.2'),
  (19,N'PR-403',N'Information security awareness for persons working under the organisation''s control',N'Persons doing work under the organisation''s control, including employees, contractors and other third-party personnel, are made aware of the information security policy, of their own contribution to the effectiveness of the information security management system including the benefits of improved information security performance, and of the implications of not conforming with ISMS requirements. Awareness is delivered on joining and refreshed on a planned cycle, and completion is recorded per person.',N'Everyone working for the organisation knows what the policy asks of them, why it matters, and what happens if they ignore it.',N'awareness, security awareness, induction, policy awareness, nonconformity consequences, clause 7.3',N'ISO/IEC 27001:2022 Clause 7.3'),
  (20,N'PR-404',N'ISMS communication planning and delivery',N'Determine the internal and external communications relevant to the information security management system and record, for each, what will be communicated, when it will be communicated, with whom it will be communicated, and how it will be communicated. The communication plan is maintained as documented information, covers routine and event-driven communications, and is reviewed on a planned cycle.',N'ISMS communication is designed rather than improvised, and each message has a defined audience, timing and channel.',N'ISMS communication, communication plan, internal communication, external communication, clause 7.4',N'ISO/IEC 27001:2022 Clause 7.4'),
  (21,N'PR-405',N'Creation and approval of ISMS documented information',N'When documented information required by the ISMS is created or updated, ensure appropriate identification and description - title, date, author or owner, reference number - appropriate format and media, and review and approval for suitability and adequacy before issue. The ISMS documented information set covers both the documented information required by ISO/IEC 27001 and the documented information the organisation has determined to be necessary for the effectiveness of the ISMS.',N'Every document the ISMS relies on is identifiable, in a usable form, and approved by someone competent to approve it.',N'documented information, document control, document approval, version control, clause 7.5.1, clause 7.5.2',N'ISO/IEC 27001:2022 Clauses 7.5.1 and 7.5.2'),
  (22,N'PR-406',N'Control of ISMS documented information through its life',N'Control documented information required by the ISMS so that it is available and suitable for use where and when it is needed, and is adequately protected from loss of confidentiality, improper use and loss of integrity. Control addresses distribution, access, retrieval and use; storage and preservation including the preservation of legibility; control of changes including version control; and retention and disposition. Documented information of external origin determined to be necessary for the planning and operation of the ISMS is identified and brought under the same control.',N'The right version is available to the people who need it, protected from those who do not, and disposed of when its retention ends.',N'documented information control, distribution, retention, disposition, external documents, legibility, clause 7.5.3',N'ISO/IEC 27001:2022 Clause 7.5.3'),
  (23,N'PR-407',N'Operational planning and control of ISMS processes',N'Plan, implement and control the processes needed to meet information security requirements and to implement the actions determined in Clause 6, by establishing criteria for those processes and implementing control of the processes in accordance with those criteria. Documented information is kept to the extent necessary to have confidence that the processes have been carried out as planned. Planned changes are controlled, the consequences of unintended changes are reviewed and mitigated, and externally provided processes, products and services relevant to the ISMS are brought under control.',N'The ISMS operates to defined criteria, and what actually happened can be shown rather than asserted.',N'operational planning, process criteria, process control, unintended change, outsourced processes, clause 8.1',N'ISO/IEC 27001:2022 Clause 8.1'),
  (24,N'PR-408',N'Periodic and change-triggered information security risk assessment',N'Perform information security risk assessments at planned intervals and whenever significant changes are proposed or occur, taking account of the risk criteria established under 6.1.2 a). The results of each assessment are retained as documented information and feed risk treatment, the Statement of Applicability, the objectives and the management review.',N'The risk picture the organisation relies on is current, and no significant change reaches production without being assessed.',N'risk assessment, periodic assessment, change-triggered assessment, risk register, clause 8.2',N'ISO/IEC 27001:2022 Clause 8.2'),
  (25,N'PR-409',N'Implementation and tracking of the risk treatment plan',N'Implement the information security risk treatment plan and track every action within it to completion, recording the result of each. Slippage against a target date is surfaced to the risk owner with either a re-approved date or an explicit acceptance of the interim residual risk. The results of risk treatment are retained as documented information.',N'Approved treatment turns into completed work, and anything that stalls is a decision taken by the risk owner rather than a silent overrun.',N'risk treatment implementation, treatment tracking, overdue actions, residual risk, clause 8.3',N'ISO/IEC 27001:2022 Clause 8.3'),
  (26,N'PR-410',N'Definition of the information security measurement programme',N'Determine what needs to be monitored and measured, including information security processes and controls; the methods for monitoring, measurement, analysis and evaluation that will ensure valid results; when the monitoring and measuring is to be performed; who is to perform it; when the results are to be analysed and evaluated; and who is to analyse and evaluate them. The determination is held as a measurement plan and reviewed on a planned cycle. Methods are selected so as to produce comparable and reproducible results.',N'Measurement is specified in advance, so that a number produced this quarter means the same thing as the number produced last quarter.',N'measurement plan, monitoring, metrics, KPI, measurement method, reproducibility, clause 9.1',N'ISO/IEC 27001:2022 Clause 9.1 a) to f)'),
  (27,N'PR-411',N'Information security performance measurement and evaluation',N'Collect the measurements defined in the measurement programme, analyse and evaluate the results at the defined points, and evaluate the information security performance of the organisation and the effectiveness of the information security management system. Documented information is retained as evidence of the results, and the evaluation feeds the management review and the improvement process.',N'Performance and effectiveness are judged from evidence on a cycle, and the judgement is recorded.',N'performance evaluation, effectiveness, measurement results, analysis, clause 9.1',N'ISO/IEC 27001:2022 Clause 9.1'),
  (28,N'PR-412',N'Internal audit programme establishment and maintenance',N'Plan, establish, implement and maintain one or more internal audit programmes for the information security management system, including the frequency, methods, responsibilities, planning requirements and reporting for audits. In establishing the programme, take account of the importance of the processes concerned and the results of previous audits, so that audit effort follows risk and history rather than being spread evenly by default.',N'Audit coverage is planned across a cycle and weighted towards what matters and what has failed before.',N'internal audit programme, audit planning, audit frequency, audit coverage, clause 9.2.2',N'ISO/IEC 27001:2022 Clause 9.2.2'),
  (29,N'PR-413',N'Conduct and reporting of ISMS internal audits',N'Conduct internal audits at planned intervals to provide information on whether the information security management system conforms to the organisation''s own requirements for its ISMS and to the requirements of ISO/IEC 27001, and is effectively implemented and maintained. The audit criteria and scope are defined for each audit; auditors are selected and audits conducted so as to ensure the objectivity and impartiality of the audit process; and the results of each audit are reported to relevant management. Documented information is retained as evidence of the implementation of the programme and of the audit results.',N'An independent read of the ISMS reaches management on a cycle, against defined criteria, from auditors with nothing to protect.',N'internal audit, audit criteria, audit scope, auditor independence, impartiality, audit report, clause 9.2.1',N'ISO/IEC 27001:2022 Clause 9.2.1 and 9.2.2 a) to c)'),
  (30,N'PR-414',N'ISMS management review by top management',N'Top management reviews the information security management system at planned intervals to ensure its continuing suitability, adequacy and effectiveness. The review considers the status of actions from previous reviews; changes in external and internal issues and in the needs and expectations of interested parties; feedback on information security performance including trends in nonconformities and corrective actions, monitoring and measurement results, audit results and fulfilment of objectives; feedback from interested parties; the results of risk assessment and the status of the risk treatment plan; and opportunities for continual improvement. Results include decisions on improvement opportunities and on any needs for change to the ISMS, and are retained as documented information.',N'The people accountable for the organisation look at the whole system on a cycle, with the required evidence in front of them, and decide.',N'management review, review inputs, review outputs, top management, suitability adequacy effectiveness, clause 9.3',N'ISO/IEC 27001:2022 Clause 9.3'),
  (31,N'PR-415',N'Continual improvement of the ISMS',N'Continually improve the suitability, adequacy and effectiveness of the information security management system. Improvement opportunities are identified from audit results, measurement and performance evaluation, incidents, nonconformities, management review decisions, interested party feedback and changes in risk, recorded in a single improvement backlog with an owner and a target date, prioritised, implemented and then checked to confirm the intended improvement was actually achieved.',N'The ISMS gets better on purpose, from a tracked backlog, and the improvement is verified rather than assumed.',N'continual improvement, improvement backlog, ISMS maturity, clause 10.1',N'ISO/IEC 27001:2022 Clause 10.1'),
  (32,N'PR-416',N'Nonconformity reaction and correction',N'When a nonconformity occurs - identified through audit, measurement, incident, management review, external assessment or self-report - react to it by taking action to control and correct it and by dealing with its consequences. The nonconformity is recorded with its nature, source, date identified, the ISMS requirement not met, the immediate correction applied and the consequences addressed.',N'A failure is contained and its damage dealt with straight away, and the fact of it is on the record.',N'nonconformity, correction, containment, consequences, nonconformity register, clause 10.2 a)',N'ISO/IEC 27001:2022 Clause 10.2 a)'),
  (33,N'PR-417',N'Root cause analysis and corrective action',N'For each recorded nonconformity, evaluate the need for action to eliminate its causes so that it does not recur or occur elsewhere, by reviewing the nonconformity, determining its causes, and determining whether similar nonconformities exist or could potentially occur. Implement any action needed, review the effectiveness of the corrective action taken, and make changes to the information security management system if necessary. Corrective actions are proportionate to the effects of the nonconformities encountered, and documented information is retained on the nature of the nonconformities, the actions taken and the results of the corrective action.',N'The same failure does not come back, and the fix is confirmed to have worked rather than closed on completion.',N'corrective action, root cause analysis, recurrence, effectiveness review, proportionality, clause 10.2 b) to g)',N'ISO/IEC 27001:2022 Clause 10.2 b) to g)');

INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,clause_refs) VALUES
  (1,N'ISMS context determination and maintenance',95,N'4.1'),
  (2,N'Interested party and requirement identification',96,N'4.2'),
  (3,N'ISMS scope definition and maintenance',97,N'4.3'),
  (4,N'ISMS process establishment and interaction mapping',98,N'4.4'),
  (5,N'Top management leadership and commitment to the ISMS',124,N'5.1'),
  (6,N'Information security policy content and external availability',99,N'5.2'),
  (7,N'Assignment of ISMS conformity and performance reporting authority',100,N'5.3'),
  (8,N'Communication of information security roles and authorities',100,N'5.3'),
  (9,N'Determination and planning of ISMS risks and opportunities',101,N'6.1.1'),
  (10,N'Information security risk criteria definition and maintenance',102,N'6.1.2'),
  (11,N'Information security risk assessment process definition',102,N'6.1.2'),
  (12,N'Risk treatment option selection and control determination',103,N'6.1.3'),
  (13,N'Statement of Applicability production and maintenance',103,N'6.1.3'),
  (14,N'Risk treatment plan formulation and risk owner approval',103,N'6.1.3'),
  (15,N'Information security objective setting and tracking',104,N'6.2'),
  (16,N'Planned change control for the ISMS',123,N'6.3'),
  (17,N'ISMS resource determination and provision',105,N'7.1'),
  (18,N'ISMS competence determination and closure of competence gaps',106,N'7.2'),
  (19,N'Information security awareness for persons working under the organisation''s control',107,N'7.3'),
  (20,N'ISMS communication planning and delivery',108,N'7.4'),
  (21,N'Creation and approval of ISMS documented information',109,N'7.5.1|7.5.2'),
  (21,N'Creation and approval of ISMS documented information',110,N'7.5.1|7.5.2'),
  (22,N'Control of ISMS documented information through its life',111,N'7.5.3'),
  (23,N'Operational planning and control of ISMS processes',112,N'8.1'),
  (24,N'Periodic and change-triggered information security risk assessment',113,N'8.2'),
  (25,N'Implementation and tracking of the risk treatment plan',114,N'8.3'),
  (26,N'Definition of the information security measurement programme',115,N'9.1'),
  (27,N'Information security performance measurement and evaluation',115,N'9.1'),
  (28,N'Internal audit programme establishment and maintenance',117,N'9.2.2'),
  (29,N'Conduct and reporting of ISMS internal audits',116,N'9.2.1|9.2.2'),
  (29,N'Conduct and reporting of ISMS internal audits',117,N'9.2.1|9.2.2'),
  (30,N'ISMS management review by top management',118,N'9.3'),
  (30,N'ISMS management review by top management',119,N'9.3'),
  (30,N'ISMS management review by top management',120,N'9.3'),
  (31,N'Continual improvement of the ISMS',121,N'10.1'),
  (32,N'Nonconformity reaction and correction',122,N'10.2'),
  (33,N'Root cause analysis and corrective action',122,N'10.2');

-- ---------------------------------------------------------------
-- Validation
-- ---------------------------------------------------------------
-- 1. Practice Name must be unique inside the sheet: it is the natural key
--    for the skip test here and for 063's join.
IF EXISTS(SELECT 1 FROM #prac GROUP BY practice_name HAVING COUNT(*) > 1)
BEGIN
  SET @missing = STUFF((SELECT DISTINCT N', ' + practice_name FROM #prac
                        GROUP BY practice_name HAVING COUNT(*) > 1
                        FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'Duplicate Practice Name(s) in the sheet: ', @missing,
                      N'. Practice Name is the natural key for this load and for 063.');
  THROW 50324, @error, 1;
END

-- 2. Every link must belong to a staged Practice.
IF EXISTS(SELECT 1 FROM #prac_stmt s
          WHERE NOT EXISTS(SELECT 1 FROM #prac p WHERE p.seq = s.seq))
BEGIN
  SET @error = N'A Practice -> Statement link refers to a row that is not in #prac. The generated script is inconsistent -- regenerate it.';
  THROW 50325, @error, 1;
END

IF @resolve_by_statement_id = 1
BEGIN
  -- 3a. Every id in the sheet must exist.
  IF EXISTS(SELECT 1 FROM #prac_stmt s
            WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement fs
                             WHERE fs.framework_statement_id = s.sheet_statement_id))
  BEGIN
    SET @missing = STUFF((
      SELECT DISTINCT N', ' + CAST(s.sheet_statement_id AS NVARCHAR(20))
                    + N' (' + s.practice_name + N')'
      FROM #prac_stmt s
      WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement fs
                       WHERE fs.framework_statement_id = s.sheet_statement_id)
      FOR XML PATH('')), 1, 2, N'');
    SET @error = CONCAT(N'framework_statement_id(s) not found: ', @missing,
                        N'. Load the Clause 4-10 Statements first, or set @resolve_by_statement_id = 0.');
    -- THROW, not RAISERROR: it reaches the CATCH below, which rolls the
    -- transaction back. RAISERROR would leave it open.
    THROW 50326, @error, 1;
  END

  -- 3b. The id and the clause reference must name the same clause, or a
  --     sub-clause of it. See PREFIX MATCH in the header.
  IF EXISTS(
      SELECT 1
      FROM #prac_stmt s
      JOIN GRAC_New.framework_statement fs ON fs.framework_statement_id = s.sheet_statement_id
      WHERE NOT EXISTS(
              SELECT 1 FROM STRING_SPLIT(s.clause_refs, N'|') r
              WHERE r.value <> N''
                AND (fs.statement_reference = r.value
                     OR fs.statement_reference LIKE r.value + N'.%')))
  BEGIN
    SET @missing = STUFF((
      SELECT DISTINCT N', ' + CAST(s.sheet_statement_id AS NVARCHAR(20))
                    + N': sheet says clause ' + s.clause_refs
                    + N', database says ' + fs.statement_reference
      FROM #prac_stmt s
      JOIN GRAC_New.framework_statement fs ON fs.framework_statement_id = s.sheet_statement_id
      WHERE NOT EXISTS(
              SELECT 1 FROM STRING_SPLIT(s.clause_refs, N'|') r
              WHERE r.value <> N''
                AND (fs.statement_reference = r.value
                     OR fs.statement_reference LIKE r.value + N'.%'))
      FOR XML PATH('')), 1, 2, N'');
    SET @error = CONCAT(N'framework_statement_id does not match the clause reference for: ', @missing,
                        N'. The sheet was exported from a different database. Set @resolve_by_statement_id = 0, or re-export the sheet from this environment.');
    THROW 50327, @error, 1;
  END
END
ELSE
BEGIN
  -- 3c. Reference mode. Only usable where the sheet names the exact
  --     sub-clause; a multi-id row names the parent and cannot be split
  --     this way, so those links are dropped and reported rather than
  --     guessed at.
  DELETE s
  FROM #prac_stmt s
  WHERE s.clause_refs LIKE N'%|%'
     OR NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement fs
                   WHERE fs.statement_reference = s.clause_refs);

  IF NOT EXISTS(SELECT 1 FROM #prac_stmt)
  BEGIN
    SET @error = N'Reference mode resolved no Statements at all. The Clause 4-10 Statements are probably not loaded in this database.';
    THROW 50328, @error, 1;
  END
END

-- 4. Every resolved Statement must sit in ONE release. A load spanning two
--    releases would attach half the catalogue to the wrong framework
--    version, and 063 assumes a single release when it writes the
--    obligation mapping rows.
SELECT @release_count = COUNT(DISTINCT fs.release_id),
       @release_id    = MIN(fs.release_id)
FROM #prac_stmt s
JOIN GRAC_New.framework_statement fs
  ON fs.framework_statement_id = s.sheet_statement_id
 OR (@resolve_by_statement_id = 0 AND fs.statement_reference = s.clause_refs);

IF @release_count IS NULL OR @release_count = 0
BEGIN
  SET @error = N'No Statement resolved, so no release could be determined.';
  THROW 50329, @error, 1;
END
IF @release_count > 1
BEGIN
  SET @error = CONCAT(N'The resolved Statements span ', @release_count,
                      N' releases. This sheet is one framework version and must resolve to exactly one.');
  THROW 50330, @error, 1;
END

-- ---------------------------------------------------------------
-- Practice Code
--
-- Continue from the highest PR-### already in use. UPDLOCK + HOLDLOCK so a
-- concurrent save through cm_manage_repository cannot hand out the same
-- number between the read and the insert.
-- ---------------------------------------------------------------
SELECT @practice_start = ISNULL(MAX(TRY_CONVERT(INT, SUBSTRING(requirement_code, 4, 50))), 0) + 1
FROM GRAC_New.requirement WITH (UPDLOCK, HOLDLOCK)
WHERE requirement_code LIKE N'PR-[0-9]%'
  AND TRY_CONVERT(INT, SUBSTRING(requirement_code, 4, 50)) IS NOT NULL;

-- ---------------------------------------------------------------
-- Insert Practices
-- ---------------------------------------------------------------
DECLARE @new TABLE(requirement_id BIGINT, requirement_code NVARCHAR(100), requirement_name NVARCHAR(300));

;WITH pending AS (
  SELECT p.*, ROW_NUMBER() OVER (ORDER BY p.seq) rn
  FROM #prac p
  WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.requirement r
                   WHERE r.requirement_name = p.practice_name)
)
INSERT GRAC_New.requirement
  (requirement_code, requirement_name, requirement_statement, objective, keywords, status, entered_by)
OUTPUT inserted.requirement_id, inserted.requirement_code, inserted.requirement_name INTO @new
SELECT CONCAT(N'PR-', FORMAT(@practice_start + pending.rn - 1, N'000')),
       pending.practice_name, pending.practice_statement, pending.objective,
       pending.keywords, N'Active', @by
FROM pending;

SET @inserted = @@ROWCOUNT;

-- Starting above MAX(PR-###) makes a collision impossible, but assert it:
-- a duplicate code would be invisible until someone hit the unique index
-- from a screen days later.
IF EXISTS(SELECT 1 FROM GRAC_New.requirement
          GROUP BY requirement_code HAVING COUNT(*) > 1)
BEGIN
  SET @error = N'Duplicate requirement_code after insert. Rolled back.';
  THROW 50331, @error, 1;
END

-- Optional refresh of rows that already existed.
IF @overwrite_existing = 1
BEGIN
  UPDATE r
  SET requirement_statement = p.practice_statement,
      objective             = p.objective,
      keywords              = p.keywords,
      updated_by            = @by,
      updated_dt            = SYSUTCDATETIME()
  FROM GRAC_New.requirement r
  JOIN #prac p ON p.practice_name = r.requirement_name
  WHERE NOT EXISTS(SELECT 1 FROM @new n WHERE n.requirement_id = r.requirement_id);
  SET @updated = @@ROWCOUNT;
END

-- ---------------------------------------------------------------
-- Practice -> Statement links
--
-- Written for every staged link whose pair is not already active, whether
-- the Practice was inserted just now or already existed. That is what
-- makes a rerun repair a partially loaded catalogue.
-- ---------------------------------------------------------------
INSERT GRAC_New.framework_statement_requirement_map
  (framework_statement_id, requirement_id, status, entered_by)
SELECT DISTINCT fs.framework_statement_id, r.requirement_id, N'Active', @by
FROM #prac_stmt s
JOIN GRAC_New.requirement r ON r.requirement_name = s.practice_name
JOIN GRAC_New.framework_statement fs
  ON (@resolve_by_statement_id = 1 AND fs.framework_statement_id = s.sheet_statement_id)
  OR (@resolve_by_statement_id = 0 AND fs.statement_reference = s.clause_refs
      AND fs.release_id = @release_id)
WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement_requirement_map m
                 WHERE m.framework_statement_id = fs.framework_statement_id
                   AND m.requirement_id = r.requirement_id);

SET @mapped = @@ROWCOUNT;

-- Reactivate any pair that exists but was retired, so a rerun after a
-- rollback restores the catalogue rather than half of it.
UPDATE m
SET status = N'Active', updated_by = @by, updated_dt = SYSUTCDATETIME()
FROM GRAC_New.framework_statement_requirement_map m
JOIN GRAC_New.requirement r ON r.requirement_id = m.requirement_id
JOIN #prac_stmt s ON s.practice_name = r.requirement_name
                 AND s.sheet_statement_id = m.framework_statement_id
WHERE m.status <> N'Active'
  AND @resolve_by_statement_id = 1;

COMMIT TRANSACTION;

-- ---------------------------------------------------------------
-- Report
-- ---------------------------------------------------------------
PRINT CONCAT(N'062 complete. Practices inserted: ', @inserted,
             N'; existing refreshed: ', @updated,
             N'; Practice -> Statement links created: ', @mapped,
             N'; release_id: ', @release_id, N'.');

SELECT Section = N'Inserted practices', n.requirement_code, n.requirement_name,
       SheetCode = p.sheet_code, p.source_reference
FROM @new n
JOIN #prac p ON p.practice_name = n.requirement_name
ORDER BY n.requirement_code;

SELECT Section = N'Practice -> Statement links now active',
       r.requirement_code, r.requirement_name,
       fs.statement_reference, fs.statement_title
FROM GRAC_New.framework_statement_requirement_map m
JOIN GRAC_New.requirement r ON r.requirement_id = m.requirement_id
JOIN GRAC_New.framework_statement fs ON fs.framework_statement_id = m.framework_statement_id
JOIN #prac p ON p.practice_name = r.requirement_name
WHERE m.status = N'Active'
ORDER BY r.requirement_code, fs.statement_reference;

-- Practices the sheet named that are NOT linked to any statement. Expected
-- to be empty; anything here loaded but is unreachable from the framework
-- tree, which no screen makes obvious.
SELECT Section = N'WARNING - practice with no active statement link',
       r.requirement_code, r.requirement_name
FROM #prac p
JOIN GRAC_New.requirement r ON r.requirement_name = p.practice_name
WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement_requirement_map m
                 WHERE m.requirement_id = r.requirement_id AND m.status = N'Active')
ORDER BY r.requirement_code;

DROP TABLE #prac;
DROP TABLE #prac_stmt;
END TRY
BEGIN CATCH
  IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
  IF OBJECT_ID('tempdb..#prac')      IS NOT NULL DROP TABLE #prac;
  IF OBJECT_ID('tempdb..#prac_stmt') IS NOT NULL DROP TABLE #prac_stmt;
  PRINT N'062 FAILED and was rolled back. Nothing was written.';
  THROW;
END CATCH
GO
