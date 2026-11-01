/* =====================================================================
   065_iso_27002_practices.sql

   Bulk load of the ISO/IEC 27002:2022 Practice catalogue into
   GRAC_New.requirement, and of the Practice -> Statement links into
   GRAC_New.framework_statement_requirement_map.

   Source     : GRAC_ISO27002_Complete_Practice_Obligation_Master (1).xlsx,
                sheet 'Practices' (headers row 4, data from row 5)
   Practices  : 384   (PR-001 .. PR-384 in the sheet)
   Links      : 2394  Practice -> Statement rows across 93 controls
   Follow-on  : 066_iso_27002_obligations.sql loads the five Obligation
                sheets and joins to the Practices this script creates, so
                065 must complete before 066.
   Rerunnable : yes. A Practice whose Practice Name already exists is
                skipped; its Statement links are still created if missing.
   Rollback   : 065_iso_27002_practices_rollback.sql

   Prerequisite: 064_iso_27001_annexa_2022v2_statements.sql. Every link
   resolves to one of the 93 Annex A controls in that release.

   FILE ENCODING AND SIZE
   ----------------------
   UTF-8 with BOM; several texts carry U+2019. Run with
   sqlcmd -f 65001 -i 065_iso_27002_practices.sql, or open in SSMS.
   This file is around 700 KB. SSMS will open it but is sluggish at that
   size; sqlcmd is the comfortable way to run it.

   STATEMENTS ARE RESOLVED BY CONTROL REFERENCE, NOT BY ID
   -------------------------------------------------------
   This is the opposite default to 053 and 062, and the sheet is what
   makes it safe.

   Every practice carries two parallel columns -- framework_statement_id
   ('94, 125, 127, ...') and Controls Answered ('5.1, 5.4, ...'). Across
   all 384 practices and all 2394 links these agree perfectly: the same id
   always means the same control and the same control always means the
   same id, a clean 1:1 over 93 controls. That was verified before this
   file was generated, not assumed.

   Given a reliable control reference there is no reason to key the load
   on an IDENTITY value. The ids in the sheet are also PREDICTIONS -- they
   assume 064 inserted 92 statements and they came out as 125..216, with
   5.1 already present as id 94. If 064 ran into a database that had
   anything else in flight, every one of those numbers moves and nothing
   about the control references changes.

   So @resolve_by = 'reference' is the default: each link is matched on
   statement_reference within the resolved release. The sheet's id is
   still loaded and still checked -- section 3b reports every pair where
   the id and the reference disagree -- but a disagreement does not stop
   the load in reference mode, because the reference is the side being
   trusted. Set @resolve_by = 'id' to invert that: ids become the key and
   a mismatch aborts.

   WHICH RELEASE HAS TO BE SETTLED FIRST
   -------------------------------------
   A control reference is only unique WITHIN a release. 052 loaded
   '5.1' .. '8.34' into 2022v1 and 064 loaded the same 93 into 2022v2, so
   an unqualified reference match finds two rows for every link and there
   is no way to pick between them after the fact.

   The first version of this script detected that and stopped -- correctly
   -- but offered no way to answer it. @target_release_version is that
   answer: set it to the release these practices belong to ('2022v2') and
   every reference match is scoped there, putting 2022v1's copy out of
   reach. Left NULL, the release is derived from the sheet's
   framework_statement_id values, which are unique per database and so
   name exactly one release even though the references do not.

   THE REVIEWER COLUMN IS CARRIED, NOT ACTED ON
   --------------------------------------------
   117 of the 384 practices carry a note in 'Reviewed by Aparna', and 56
   of those are instructions rather than observations:

        6  Remove ...            PR-009, PR-017, PR-039, PR-040, PR-049, PR-331
       32  merge with PR-xxx
       18  Rewrite ...
       61  informational ('explicit ISO 27001 control' and similar)

   All 384 load. Acting on a merge or a removal is a decision for a person
   on screen, and doing it here would bake one reading of an ambiguous
   note into a migration -- several say 'can be merge with', which is a
   suggestion, not an instruction.

   GRAC_New.requirement has no remarks column, so the note cannot travel
   on the row itself. It is written to the audit_trace_event remarks for
   that practice, where it stays attached and auditable, and the load
   report lists all 56 action notes grouped by category so they can be
   worked through afterwards.

   PRACTICE CODE IS NOT TAKEN FROM THE SHEET
   -----------------------------------------
   The sheet's PR-001..PR-384 are not loaded. Since migration 050 the code
   is system-generated, and 053 set the rule: continue from the highest
   PR-### already in GRAC_New.requirement.

   Note the ordering this implies. The Clause 4-10 workbook loaded by 062
   numbers its practices PR-385..PR-417, which only lines up if THIS file
   runs first. It is not a dependency -- both scripts continue from
   whatever the table holds -- but run 065 before 062 if you want the
   database codes to match the spreadsheets.

   MAKER-CHECKER
   -------------
   'requirements' is registered with is_maker_checker = 1. This is a
   controlled bulk load and writes directly, as 052/053/054/062 do.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

-- Stale temp tables -- separate batch. A leftover #prac from a different
-- revision of this file is what the INSERTs below would bind against at
-- compile time, and the load would fail on a column this file declares.
IF OBJECT_ID('tempdb..#prac')      IS NOT NULL DROP TABLE #prac;
IF OBJECT_ID('tempdb..#prac_stmt') IS NOT NULL DROP TABLE #prac_stmt;
GO

BEGIN TRY
BEGIN TRANSACTION;

-- ---------------------------------------------------------------
-- Configuration
-- ---------------------------------------------------------------
DECLARE @by                 NVARCHAR(100) = N'build@grac.in';
DECLARE @overwrite_existing BIT           = 0;   -- 1 = refresh description/objective/keywords on rerun

-- WHICH RELEASE. The same 93 control references exist in 2022v1 (from
-- 052) and 2022v2 (from 064), so matching on reference alone is ambiguous
-- and the script refuses to guess. Name the release here.
--
-- Leave it NULL to derive the release from the sheet's
-- framework_statement_id values instead -- those are IDENTITY values, so
-- they name one release even when the references do not.
DECLARE @target_release_version NVARCHAR(80) = N'2022v2';

-- 'reference' = match statements on the control reference, inside the
--               release settled above (default -- see the header)
-- 'id'        = match on the sheet's framework_statement_id, and abort on
--               any disagreement with the control reference
DECLARE @resolve_by         NVARCHAR(20)  = N'reference';

DECLARE @release_id     BIGINT, @release_count INT, @version_no NVARCHAR(80);
DECLARE @practice_start INT;
DECLARE @inserted INT = 0, @updated INT = 0, @mapped INT = 0, @mismatch INT = 0;
DECLARE @missing NVARCHAR(4000), @error NVARCHAR(4000);

-- ---------------------------------------------------------------
-- Preflight
-- ---------------------------------------------------------------
IF SCHEMA_ID('GRAC_New') IS NULL
    THROW 50700, 'Schema GRAC_New is missing. Run 001 first.', 1;
IF OBJECT_ID('GRAC_New.requirement','U') IS NULL
    THROW 50701, 'GRAC_New.requirement is missing. Run 001 first.', 1;
IF OBJECT_ID('GRAC_New.framework_statement','U') IS NULL
    THROW 50702, 'GRAC_New.framework_statement is missing. Run 064 first.', 1;
IF OBJECT_ID('GRAC_New.framework_statement_requirement_map','U') IS NULL
    THROW 50703, 'GRAC_New.framework_statement_requirement_map is missing. Run 001 first.', 1;
IF @resolve_by NOT IN (N'reference', N'id')
    THROW 50704, '@resolve_by must be ''reference'' or ''id''.', 1;

-- ---------------------------------------------------------------
-- Staging
--
-- #prac       one row per Practice (384)
-- #prac_stmt  one row per Practice -> Statement link (2394), carrying
--             BOTH the sheet's id and the control reference so the two
--             can be checked against each other
-- ---------------------------------------------------------------
CREATE TABLE #prac(
  seq                INT            NOT NULL PRIMARY KEY,
  sheet_code         NVARCHAR(60)   NULL,
  practice_name      NVARCHAR(300)  NOT NULL,
  practice_statement NVARCHAR(MAX)  NOT NULL,
  objective          NVARCHAR(MAX)  NULL,
  keywords           NVARCHAR(MAX)  NULL,
  source_reference   NVARCHAR(MAX)  NULL,
  reviewer_note      NVARCHAR(MAX)  NULL);

CREATE TABLE #prac_stmt(
  seq                INT            NOT NULL,
  practice_name      NVARCHAR(300)  NOT NULL,
  sheet_statement_id BIGINT         NOT NULL,
  control_reference  NVARCHAR(160)  NOT NULL,
  PRIMARY KEY(seq, control_reference));

INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (1,N'PR-001',N'Information security policy definition and approval',N'Define, document and maintain a single top-level information security policy (ISP) that sets out the organisation''s approach to managing information security. The ISP is derived from business strategy and requirements; applicable laws, regulations and contracts; and current and projected information security risks and threats. At minimum it contains: (a) a definition of information security; (b) information security objectives or the framework for setting them; (c) principles guiding all information security activities; (d) a commitment to satisfy applicable information security requirements; (e) a commitment to continual improvement of the ISMS; (f) assignment of information security management responsibilities to defined roles; and (g) the procedure for handling exemptions and exceptions. The ISP and every change to it are formally approved by top management and held under document control (version, owner, approval authority, approval date, next review date).',N'Provide authoritative, top-management-endorsed direction for information security that is aligned with business, legal, statutory, regulatory and contractual requirements.',N'information security policy, ISP, top management approval, policy content, security objectives, ISMS governance, document control',N'5.1 Control; 5.1 Guidance – ISP inputs (a–c), ISP content (a–g), top management approval of changes',NULL),
  (2,N'PR-002',N'Topic-specific policy development and approval',N'Identify the security topics that require a topic-specific policy (for example access control, physical and environmental security, asset management, information transfer, user endpoint devices, network security, incident management, backup, cryptography and key management, information classification and handling, technical vulnerability management and secure development) and maintain a policy framework and register for them. Each topic-specific policy has a named owner responsible for its development and review, is approved by the management level designated in the policy framework on the basis of authority and technical competence, and is aligned with and complementary to the ISP. The practice applies whatever the documents are called (policies, standards, directives) and whether they sit in one document or several.',N'Translate the ISP into specific, mandatory requirements for defined security areas and target groups, with clear ownership and consistent alignment to the top-level policy.',N'topic-specific policy, security standards, policy framework, policy register, policy owner, policy alignment, policy hierarchy',N'5.1 Control; 5.1 Guidance – topic-specific policies, allocation of responsibility for development, review and approval; Table 1',N'merge with PR-001'),
  (3,N'PR-003',N'Security policy publication and communication',N'Publish the approved ISP and topic-specific policies in a controlled repository that relevant personnel can access, ensuring that only the current approved version is available as the operative policy. Communicate new and revised policies to relevant personnel and relevant interested parties (such as contractors and suppliers) in a form that is relevant, accessible and understandable to the intended reader, with a summary of what has changed. Control any distribution of policies outside the organisation so that confidential information is not improperly disclosed.',N'Ensure everyone who must follow a security policy knows it exists, can read the current version and understands what it requires, without exposing confidential information externally.',N'policy communication, policy publication, policy portal, policy distribution, interested parties, external disclosure, awareness',N'5.1 Control (published, communicated); 5.1 Guidance – form of communication, external distribution',NULL),
  (4,N'PR-004',N'Policy acknowledgement collection',N'Require recipients of the ISP and applicable topic-specific policies to acknowledge that they have read, understood and agree to comply with them, and keep a verifiable record of each acknowledgement. Acknowledgement is obtained on joining (employees, contractors, interns and third-party users given access), after a material policy revision, and through a periodic re-attestation campaign. Non-responders are followed up and escalated.',N'Establish individual accountability for policy compliance and provide demonstrable proof that relevant personnel and interested parties have accepted the policies that apply to them.',N'policy acknowledgement, attestation, policy acceptance, declaration, onboarding, re-attestation, compliance undertaking',N'5.1 Control (acknowledged by relevant personnel and interested parties); 5.1 Guidance – recipients to acknowledge',N'merge with PR-003'),
  (5,N'PR-005',N'Security policy review and update',N'Review the ISP and each topic-specific policy at planned intervals (not exceeding twelve months unless a different interval is set in the policy framework) and whenever a significant change occurs in business strategy, the technical environment, laws, regulations or contracts, information security risks or the threat environment, or following lessons learned from information security events and incidents. Each review assesses continuing suitability, adequacy and effectiveness, takes into account the results of management reviews and audits, identifies opportunities for improvement and records an outcome (no change or revision). Revised policies are re-approved by the designated authority, and related policies are reviewed and updated so the policy set stays consistent.',N'Keep security policies current, effective and consistent as the organisation, its obligations and its threat landscape change.',N'policy review, annual policy review, change-triggered review, policy update, continual improvement, management review, policy consistency',N'5.1 Control (reviewed at planned intervals and on significant change); 5.1 Purpose; 5.1 Guidance – review triggers (a–f), management review and audit inputs, consistency',NULL),
  (6,N'PR-006',N'Policy exception and exemption management',N'Operate a defined procedure for requesting, assessing, approving, recording, monitoring and closing exceptions and exemptions from the ISP and topic-specific policies. Every exception is documented with a business justification, a risk assessment, any compensating controls, an approver with the appropriate authority and a fixed expiry date. Exceptions are held in a central register, their compensating controls verified periodically, and either closed on remediation or formally renewed before expiry.',N'Allow justified, time-bound deviations from policy under risk-based control, so that non-compliance is never unmanaged or invisible.',N'policy exception, exemption, waiver, deviation, risk acceptance, compensating control, exception register',N'5.1 Guidance – ISP content (g) procedures for handling exemptions and exceptions',NULL),
  (7,N'PR-007',N'Information security roles and responsibilities definition',N'Define and document the organisation''s information security role structure, consistent with the information security policy and topic-specific policies. The structure names an overall information security lead (for example a CISO or information security manager) and the governance forum, and defines responsibilities for: (a) protection of information and other associated assets (asset owners); (b) carrying out specific information security processes (process owners); (c) information security risk management, including acceptance of residual risks (risk owners); and (d) all personnel who use the organisation''s information and associated assets. For each role it records the security area covered, the responsibilities and the authorisation levels (what the role may approve or decide), and decisions are taken only within those levels. Site- or facility-specific responsibilities supplement the organisation-wide structure where needed. Roles may be dedicated or added to existing jobs, according to the organisation''s size. The role framework is held in the policy register, so its approval, publication and periodic review run through the policy practices (PR-002, PR-003, PR-005).',N'Establish a defined, approved and understood structure for implementing, operating and managing information security, so every security responsibility and decision right has a clear owner.',N'information security roles, responsibilities, RACI, role framework, authorisation matrix, decision rights, asset owner, risk owner, process owner, CISO',N'5.2 Control; Purpose; Guidance – allocation per 5.1 policies, responsibility areas (a–d), site / facility supplements, security areas documented, authorisation levels',NULL),
  (8,N'PR-008',N'Information security role appointment and succession',N'Allocate each defined information security role to a named individual (with a deputy where the role is critical) and formally appoint them through an appointment letter or role charter stating their security area, responsibilities and authorisation levels. Brief appointees and obtain their written acceptance. Keep the allocation current when people leave, so that no security role, ownership or authority is left orphaned. Responsibilities that apply to all personnel are communicated through the information security policy and its acknowledgement (PR-003, PR-004), not through individual appointment.',N'Make sure every security role is held by a named, accountable person who knows and has accepted what the role requires, and that roles are handed over when people leave.',N'role appointment, appointment letter, role acceptance, role register, succession, CISO appointment, asset owner appointment, role vacancy',N'5.2 Control (allocated); Guidance – security areas communicated; Other information – information security manager, asset owners',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (9,N'PR-009',N'Delegated security task oversight',N'Allow information security role holders to delegate specific security tasks while keeping accountability with the role holder. Each delegation is recorded with the task, delegate, validity period and limits, and confirms that the delegate is competent for the task. Delegation passes the task, not the accountability or any decision authority beyond the delegate''s own documented level. The accountable role holder periodically checks that delegated tasks were performed correctly.',N'Let security work be shared without losing accountability or control over how it is performed.',N'delegation, delegated task, accountability, delegation register, supervisory review, oversight',N'5.2 Guidance – role holders may assign tasks, remain accountable, determine delegated tasks are correctly performed',N'Remove -This is a micro-management task; standard operational management oversight covers this without needing a dedicated standalone policy line.'),
  (10,N'PR-010',N'Information security role competence management',N'Define the knowledge, skills, qualifications and experience required for each information security role; assess individuals against those requirements when they are nominated to a role; and close any gaps through an approved, time-bound development plan. Support role holders to keep up to date with developments relevant to their role through continuing training and professional development, and keep records of competence.',N'Ensure the people holding security roles are able to carry them out, and remain able to as threats, technology and requirements change.',N'competence, skills, qualifications, competence matrix, training, CPD, certification, development plan',N'5.2 Guidance – role holders competent in required knowledge and skills; supported to keep up to date',NULL),
  (11,N'PR-011',N'Segregation of duties rule set and role design',N'Determine which duties and areas of responsibility conflict and must be segregated, and record them in a segregation of duties (SoD) rule set. This conflict matrix covers activity-level conflicts (for example initiating, approving and executing a change; requesting, approving and implementing access; designing, implementing and reviewing code; designing, auditing and assuring security controls) and access-level conflicts (for example developing software and administering production; using and administering an application; using an application and administering its database). Each conflict is risk-rated and mapped to the system roles or entitlements that create it. Collusion is considered: for high-risk combinations the conflicting duties sit with different teams or reporting lines. System roles are designed as non-conflicting building blocks, so that assigning, removing or reassigning a role neither creates a conflict nor breaks legitimate access. The rule set is held in the policy register, so its approval, communication and periodic review follow the policy practices (PR-002, PR-003, PR-005).',N'Know precisely which combinations of duties and access create a risk of fraud, error or control bypass, so they can be prevented, detected and treated consistently.',N'segregation of duties, SoD, conflict matrix, SoD rule set, toxic combinations, role design, RBAC, collusion',N'5.3 Control; Guidance – determine duties needing segregation, examples (a–g), collusion, role definition and provisioning',NULL),
  (12,N'PR-012',N'Segregation of duties check at access provisioning',N'Check every request to grant or change access to an in-scope system against the SoD rule set before it is approved, taking into account the access the user already holds, including on other systems where the rule set defines cross-system conflicts. A request that would create a conflict is rejected, redesigned or routed to the policy exception process, and is not provisioned until one of those outcomes is recorded. Where the number of roles makes manual checking unreliable, the check is performed by an automated identity governance tool.',N'Stop conflicting access from being granted in the first place.',N'access provisioning, SoD check, preventive control, identity governance, IGA, access request, role assignment',N'5.3 Guidance – persons not granted conflicting roles in role-based access control; automated tools',N'merge with PR-011'),
  (13,N'PR-013',N'Maker-checker enforcement in workflows',N'Ensure that within any single transaction or workflow instance designated in the SoD rule set (such as a change, an access request, a code change or a control assurance activity) conflicting steps — initiate, approve, execute, review — are performed by different individuals. Where systems allow, self-approval is blocked technically; where they do not, the workflow records who performed each step so that violations can be detected.',N'Prevent one person from completing a sensitive transaction end to end on their own authority.',N'maker-checker, four-eyes principle, self-approval, dual control, change approval, code review, independence of assurance',N'5.3 Guidance – separate conflicting duties so one individual cannot execute them alone; examples (a), (b), (c), (g)',N'merge with PR-012'),
  (14,N'PR-014',N'Segregation of duties conflict detection and treatment',N'Periodically detect SoD conflicts in the access users actually hold across in-scope systems, including conflicts that arise outside the access request process (direct grants, role redefinition, legacy access, cross-system combinations). Remove each unapproved conflict, or bring it under an approved, time-bound exception with compensating controls through the policy exception process (PR-006). Where a conflict is accepted — typically because the organisation is too small to segregate — the activity performed through the conflicting access is logged and independently reviewed.',N'Find and resolve conflicts that preventive controls miss, and keep unavoidable conflicts under active supervision.',N'SoD conflict detection, SoD scan, remediation, accepted conflict, compensating controls, activity monitoring, audit trail, management supervision',N'5.3 Guidance – automated tools to identify conflicts and facilitate removal; where segregation is difficult, monitoring, audit trails and management supervision',N'merge with PR-012,PR-013'),
  (15,N'PR-015',N'Management security leadership and oversight',N'Top management and line management visibly lead information security. Top management reviews information security through a steering committee that meets on a fixed cycle, takes decisions and tracks actions, and personally communicates to all personnel that applying the information security policy, topic-specific policies and procedures is mandatory. People managers are briefed on their own security management responsibilities, so they understand their role in making sure their teams are briefed, equipped, aware and compliant.',N'Ensure management understands and demonstrates its role in information security and actively requires all personnel to apply it.',N'management commitment, tone from the top, leadership, steering committee, ISSC, line manager responsibilities, management oversight',N'5.4 Control; Purpose; Guidance – management demonstrates support of policies, procedures and controls',NULL),
  (16,N'PR-016',N'Information security resource planning',N'Each year, determine the people, skills, tools, budget and time needed to implement and operate the organisation''s security processes and controls, based on the risk treatment plan and security roadmap, and obtain top management approval of the resulting plan within the budget cycle. Shortfalls and the decisions taken on them are recorded. Security effort within individual projects is addressed by the project-level practice for information security in project management (control 5.8).',N'Make sure personnel have adequate resources and time to implement and operate the organisation''s security processes and controls.',N'security budget, resource planning, headcount, security tooling, capacity, resource adequacy',N'5.4 Guidance (h) – adequate resources and project planning time',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (17,N'PR-017',N'Role-based security expectation guidelines',N'For each job role or job family, document the information security expectations specific to that role — for example handling customer data at a branch, secure coding for developers, or dual approval of payments in finance — in the job description or a role guideline, and give it to every person on joining the role or moving into it. Organisation-wide responsibilities of all personnel are set by the information security policy, and specific information security roles by the role framework (PR-007); this practice adds the job-specific layer.',N'Give every person a clear statement of what information security expects of them in their particular job.',N'job description, role guidelines, security expectations, job family, role-based responsibilities',N'5.4 Guidance (b) – guidelines stating the information security expectations of the role',N'remove - Duplicates roles and responsibilities definition.'),
  (18,N'PR-018',N'Pre-access information security briefing',N'Before a person is granted access to the organisation''s information or other associated assets — on joining, or when moving into a role that brings new access — brief them on their information security roles and responsibilities, and record completion. Access provisioning is held until the briefing is recorded. The briefing can be delivered in the same induction session as the role guidelines and policy acknowledgement.',N'Ensure nobody handles the organisation''s information before they know their security responsibilities.',N'induction, security briefing, pre-access, onboarding, joiner, mover, access provisioning',N'5.4 Guidance (a) – personnel briefed on information security roles and responsibilities prior to being granted access',NULL),
  (19,N'PR-019',N'Confidential security violation reporting',N'Operate a confidential channel through which personnel can report violations of the information security policy, topic-specific policies or security procedures, including anonymously. Publicise it so everyone knows it exists and how to use it. Handle each report through a defined process with independent investigation, and restrict knowledge of the reporter''s identity to those who need it to deal with the report. An existing corporate whistleblower or vigil mechanism can serve as the channel if it accepts information security reports and meets these conditions.',N'Let personnel raise security violations safely, so that problems surface early rather than being hidden for fear of exposure.',N'whistleblowing, confidential reporting, anonymous reporting, vigil mechanism, speak-up, reporter protection, policy violation',N'5.4 Guidance (g) – confidential channel for reporting violations; anonymous reporting or identity restricted to those who need to know',N'explicitly unique to ISO 27001'),
  (20,N'PR-020',N'Authority contact management',N'Identify the authorities the organisation may need to contact on information security matters — regulators and supervisory bodies, the national CERT, data protection authorities, law enforcement and cybercrime units, and, for incident and continuity purposes, emergency services, utilities, electricity, telecommunication and water suppliers. Record for each: contact details and channels (including any reporting portal), when it must or may be contacted, and which named persons are authorised to contact it, together with the incident notification rules (reportable categories, timelines, format and approver). Keep the register and the authorities'' own records of the organisation''s designated contacts current, validate the details periodically, and make sure only designated persons communicate with authorities on the organisation''s behalf.',N'Ensure the right people can reach the right authority quickly, through a working channel, whenever information security requires it.',N'contact with authorities, regulator, CERT-In, law enforcement, cybercrime cell, nodal officer, point of contact, emergency services, utilities, authority register',N'5.5 Control; Guidance – when and by whom authorities are contacted; Other information – other authorities (utilities, emergency services, telecom, water)',N'explicitly unique to ISO 27001,can be merge with PR-019'),
  (21,N'PR-021',N'Regulatory incident notification',N'When an information security incident meets the reporting criteria of an authority, notify that authority within the prescribed timeframe, in the required format and through the required channel, after approval by the authorised person, and provide follow-up information until the authority closes the matter. Where an attack is under way, the notification may include a request for the authority to act against the attack source. Detection, assessment and classification of incidents belong to the incident management practices (controls 5.24 to 5.28); this practice starts once an incident is classified as reportable.',N'Meet legal and regulatory incident reporting duties on time and give authorities the information they need to act.',N'incident notification, regulatory reporting, breach notification, CERT-In reporting, reportable incident, notification timeline',N'5.5 Guidance – how identified information security incidents are reported in a timely manner; Other information – request action against the attack source',NULL),
  (22,N'PR-022',N'Regulatory expectation monitoring',N'Use contacts with authorities, and their publications, to understand current and upcoming information security expectations. Track circulars, directions, guidelines, consultation papers and supervisory communications from relevant authorities; take part in regulator meetings and consultations where invited; log each new or changed expectation and assess whether it applies. Applicable changes feed the policy review triggered by regulatory change (5.1) and the management of legal and regulatory requirements (control 5.31).',N'Anticipate and prepare for new or changing information security requirements from authorities, rather than discovering them late.',N'regulatory horizon scanning, regulatory change, circulars, directions, consultation, supervisory expectations, regulatory intelligence',N'5.5 Guidance – contacts used to understand current and upcoming expectations; Other information – anticipate changes in laws or regulations',NULL),
  (23,N'PR-023',N'Special interest group membership management',N'Identify the special interest groups, specialist security forums and professional associations that help the organisation keep its security knowledge current — for example sector information sharing and analysis centres (ISACs), national CERT advisory lists, vendor security advisory services, and professional bodies such as ISACA, (ISC)² or DSCI — and decide which to join. For each membership, record its purpose (best-practice knowledge, threat-landscape awareness, early warnings, specialist advice, information exchange, incident liaison), the named representative and deputy, the membership terms and sharing rules, who receives its alerts and advisories, and its renewal date. Representatives take part in the group''s activities, and memberships are reviewed each year for relevance and renewed or ended deliberately.',N'Keep a live, well-used connection to the security community so the organisation learns early and can get specialist help when it needs it.',N'special interest groups, ISAC, security forums, professional associations, CERT advisories, membership register, community engagement',N'5.6 Control; Guidance – membership as a means to (a–f)',N'explicitly unique to ISO 27001'),
  (24,N'PR-024',N'Security information sharing with external communities',N'Share information with special interest groups and other trusted security communities only within approved limits, contribute intelligence to them on a mutual basis, and handle information received from them — and from any other external threat intelligence source — according to its sharing rules. Before organisational information — incident details, vulnerabilities, indicators of compromise, architecture or configuration details — is shared, it is sanitised to remove anything that identifies the organisation, its customers or its weaknesses beyond what is approved, and it is approved by a designated person; routine, non-attributable indicators may be shared under a standing approval. Information received is marked and handled according to the originator''s sharing restriction or licence terms (for example the Traffic Light Protocol, the Chatham House Rule, or a commercial feed licence).',N'Gain the benefit of exchanging security information without exposing the organisation or breaching the trust of other members.',N'information sharing, traffic light protocol, TLP, Chatham House Rule, sanitisation, indicator sharing, ISAC, mutual sharing, confidentiality',N'5.6 Guidance (e); 5.7 Guidance – share threat intelligence on a mutual basis – share and exchange information about technologies, products, services, threats and vulnerabilities',N'explicitly unique to ISO 27001,can be merge with PR-023');
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (25,N'PR-025',N'Threat intelligence requirements and source management',N'Set the objectives for threat intelligence — what the organisation needs to know at the strategic layer (the changing threat landscape, types of attacker and attack), the tactical layer (attacker methods, tools and techniques) and the operational layer (specific attacks and technical indicators) — based on its business, critical assets, technology stack and sector. Identify, vet and select the internal and external sources needed to meet those objectives (for example national CERT and sector ISAC advisories, special interest group feeds, vendor advisories, commercial or open-source feeds, and internal sources such as incident records and security monitoring), recording each source''s coverage, reliability, timeliness and usage terms. Review objectives and sources each year against how relevant, insightful, contextual and actionable the intelligence produced has been.',N'Aim threat intelligence effort at what matters to the organisation and draw it from sources that can be trusted.',N'threat intelligence requirements, intelligence objectives, source vetting, source register, strategic tactical operational, threat feeds',N'5.7 Guidance – three layers; quality criteria (relevant, insightful, contextual, actionable); activities (a) objectives and (b) sources',NULL),
  (26,N'PR-026',N'Threat intelligence collection and analysis',N'Collect information from the selected sources, process it for analysis (normalising, translating, deduplicating, corroborating and enriching it), and analyse it to establish how it relates to the organisation — which assets, technologies, processes or people it affects, how likely and severe the threat is, and what should be done. Each analysed item is rated for relevance and confidence and given a disposition (not applicable, monitor or action) with a named recipient. High and critical alerts, including those from special interest groups, national CERTs and vendors, are triaged within a short, defined time.',N'Turn raw threat information into assessed intelligence about the organisation''s own exposure, quickly enough to act on it.',N'threat intelligence collection, threat intelligence platform, TIP, triage, corroboration, enrichment, advisory triage, analysis',N'5.7 Control; Guidance – activities (c) collect, (d) process, (e) analyse',N'merge with PR-025'),
  (27,N'PR-027',N'Threat intelligence reporting',N'Communicate threat intelligence to the people who need it, in a form they can understand, through a periodic threat landscape report. The report summarises strategic and tactical intelligence — relevant threat actors, campaigns, techniques and trends, what they mean for the organisation, and recommended actions — for top management, risk owners, security operations and IT leadership. Operational items are routed individually through collection and analysis (PR-026).',N'Give decision-makers a current, accurate picture of the threat environment so they can direct mitigation.',N'threat landscape report, strategic intelligence, tactical intelligence, threat briefing, management reporting, situational awareness',N'5.7 Purpose; Guidance – activity (f) communicate to relevant individuals in an understandable format',NULL),
  (28,N'PR-028',N'Threat intelligence operationalisation',N'Put threat intelligence to use. Actionable technical indicators and detection content are deployed to preventive and detective controls (firewalls, intrusion detection and prevention, anti-malware and endpoint detection, web and e-mail filtering, SIEM rules) with an expiry date so stale indicators are removed. Significant new threats trigger reassessment of the affected information security risks. Current, relevant threat scenarios are supplied to security testing so that tests reflect how the organisation is actually likely to be attacked.',N'Make sure intelligence changes what the organisation''s controls, risk decisions and tests actually do.',N'indicator deployment, detection engineering, blocklist, SIEM rule, risk reassessment, threat-led testing, operationalisation',N'5.7 Guidance – threat intelligence used in (a) risk management, (b) preventive and detective controls, (c) security testing; Other information',N'rerwite(Rewrite as "Threat intelligence integration and use." "Operationalisation" is jargon; reframing it clarifies that intelligence must be used to adjust defenses and rules.)'),
  (29,N'PR-029',N'Project security screening and planning',N'Register every project — whatever its type, size or method (ICT, business process, facility or supporting process; waterfall or agile) — with the project management office, and screen it for information security at initiation: what information and other associated assets it involves, their classification and confidentiality, integrity and availability needs, the business impact of a security failure, and its regulatory, contractual and third-party dimensions. The screening assigns a security risk tier that scales the security activities the project must perform, names the project''s security lead, and builds security activities, effort, time and budget into the project plan. The organisation checks periodically that no project is running outside this process.',N'Make sure every project starts with a clear view of its security stakes and the time, people and money to handle them.',N'project initiation, security screening, project risk tier, project security lead, PMO, project plan, security budget',N'5.8 Control; Guidance – any type of project; responsibilities allocated to roles; information determination and protection needs; Other information – approach adapted to severity; 5.4 (h) project planning time',NULL),
  (30,N'PR-030',N'Project security requirements definition',N'Determine, document and approve the information security requirements for what the project delivers, early in the project. Requirements are derived from the information security policy, topic-specific policies, laws, regulations and contracts and, depending on the project''s tier, from threat modelling, incident reviews, vulnerability thresholds and contingency planning. The determination considers: the information involved and its classification; confidentiality, integrity and availability needs; identity assurance and authentication; access provisioning and authorisation for customers, business, privileged and technical users and suppliers; informing users of their duties; business-process needs such as transaction logging, monitoring and non-repudiation; interfaces required by other controls such as logging, monitoring and data leakage detection; legal, regulatory and contractual compliance; and the assurance required from third parties, including contract clauses. Requirements are traceable to design and testing and are revisited when scope changes.',N'Build security into the deliverable from the start, where it is most effective and least costly.',N'security requirements, requirements specification, threat modelling, security by design, traceability, authentication requirements, logging requirements',N'5.8 Guidance – (b) requirements addressed early; methods for determining requirements; considerations (a–i); Other information – early consideration',NULL),
  (31,N'PR-031',N'Project security risk management',N'Assess and treat each project''s information security risks as part of its project risk management, early and then throughout the life cycle. Two kinds of risk are covered: risks to the deliverable (the product, service, process or facility being created) and risks arising from running the project itself — for example communication with internal and external parties, use of production data in testing, temporary access for project members and suppliers, and handling of project documents. Risks and their treatments are recorded in the project risk register, and treatment progress is reviewed at each stage and on a regular cycle.',N'Keep project-related security risks visible and under treatment for as long as the project runs.',N'project risk register, security risk assessment, risk treatment, project execution risk, test data, temporary access',N'5.8 Guidance – (a) risks assessed and treated early and periodically; (c) execution risks; (d) progress on treatment reviewed',NULL),
  (32,N'PR-032',N'Project security stage-gate review',N'Review the appropriateness of each project''s security considerations and activities at predefined stages, and let the project pass a stage only with a recorded security sign-off. Gate criteria are set per stage: initiation (screening, tier, security lead and planned effort in place); requirements and design (security requirements approved, security risks assessed, threat model completed where the tier requires it); go-live or release (risk treatments implemented and their effectiveness verified by testing or inspection, with critical and high findings closed or formally accepted); and closure (project access removed, project data disposed of or handed over, lessons learned recorded). For agile projects, the design and go-live criteria apply to each release. The sign-off is given by the information security function and reported to the project steering committee.',N'Give governance bodies a checkpoint at which a project cannot move forward with security unaddressed.',N'stage gate, phase gate, security sign-off, go-live approval, release gate, project steering committee, project closure',N'5.8 Guidance – follow-up at predefined stages by suitable persons or governance bodies; (d) effectiveness of treatment evaluated and tested',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (33,N'PR-033',N'Asset inventory maintenance',N'Identify the organisation''s information and other associated assets, determine their importance for information security, and record them in a set of inventories, each maintained by the function closest to the assets — for example information assets and records (business owners), hardware, software, virtual machines and cloud resources (IT), facilities (facilities management), and personnel and competence (HR). An inventory standard sets which inventories exist, who maintains each, the mandatory attributes (identifier, type, description, location, owner, classification, importance, life-cycle status and, for technology assets, the linked supporting components such as databases, storage and software), the level of granularity (short-lived assets such as auto-scaled VM instances may be recorded at template or group level), and the groupings of assets that together deliver a service. Inventories are kept accurate by checking each asset as it is commissioned and decommissioned, and by reconciling inventories regularly against discovery sources and against each other.',N'Know what information and other assets the organisation has, where they are and how important they are, so they can be protected.',N'asset inventory, CMDB, asset register, information asset register, hardware inventory, software inventory, cloud inventory, asset discovery',N'5.9 Control; Purpose; Guidance – inventory: identification and importance, accuracy options (a, b), location, set of inventories, granularity; Other information – service groupings',N'explicitly unique to ISO 27001'),
  (34,N'PR-034',N'Asset ownership assignment',N'Assign every inventoried asset to an owner — an individual or a group — when the asset is created or transferred to the organisation, and keep ownership valid when owners leave or change roles. Where assets act together to provide a service, the service owner is accountable for the service and the operation of its assets. Owners may delegate day-to-day tasks to a custodian but remain accountable, through delegated security task oversight (PR-009).',N'Give every asset an accountable owner at all times.',N'asset owner, ownership assignment, service owner, custodian, ownership reassignment',N'5.9 Control (including owners); Guidance – ownership assigned at creation or transfer, reassigned when owners leave or change roles; Other information – custodians, service owners',N'explicitly unique to ISO 27001'),
  (35,N'PR-035',N'Asset owner periodic review',N'Each asset owner reviews, at least once a year, the assets they own and attests that the inventory entries are accurate and complete, that each asset''s classification is still correct, that supporting components are listed and linked, that access restrictions still correspond to the classification, that acceptable-use requirements are in place, and that risks associated with the assets are identified and recorded. Corrections are made as part of the review. Detailed access recertification, acceptable-use rules and secure disposal are carried out through their own practices.',N'Keep owners actively managing their assets throughout the life cycle, rather than ownership being only a name in a register.',N'owner attestation, asset review, classification review, owner duties, annual review',N'5.9 Guidance – owner duties (a–i)',N'merge with PR-034'),
  (36,N'PR-036',N'Acceptable use rules',N'Establish an acceptable use policy, as a topic-specific policy, that gives everyone who uses or handles the organisation''s information and other associated assets — personnel and external party users — clear direction on how they are expected to use them. It states expected and unacceptable behaviours from an information security perspective; permitted and prohibited uses of information, systems, devices, e-mail, internet, removable media, cloud and collaboration services and any third-party assets used; and the monitoring the organisation performs on that use. Its approval, communication, acknowledgement and review run through the policy practices (PR-002 to PR-005), and users accept responsibility for their use of information processing facilities through that acknowledgement. The organisation monitors use only in the ways the policy discloses.',N'Make sure everyone knows what use of the organisation''s information and assets is acceptable, and what monitoring they are subject to.',N'acceptable use policy, AUP, permitted use, prohibited use, user behaviour, monitoring notice, collaboration tools',N'5.10 Control; Guidance – topic-specific policy on acceptable use, content (a–c); users aware and responsible; Other information – third-party assets and collaborative environments',N'explicitly unique to ISO 27001'),
  (37,N'PR-037',N'Information handling procedures by classification',N'Draw up procedures for handling information and other associated assets across the full information life cycle — creation, storage, use, copying and printing, sharing, archiving and disposal — for each level of the classification scheme and in line with determined risks. For each level the procedures set: the access restrictions that support its protection requirements; how the record of authorised users is kept; how temporary and permanent copies are protected at the same level as the original; storage conditions for associated media and equipment; marking of copies of storage media for the authorised recipient; and who authorises disposal and which deletion methods are supported. Copies are never protected below the level of the original.',N'Give people concrete, level-by-level instructions for handling information so that its protection holds wherever it goes.',N'information handling, handling matrix, classification levels, information life cycle, copies, storage media, disposal authorisation',N'5.10 Guidance – acceptable use procedures for the full information life cycle by classification and risk; considerations (a–f)',N'merge with PR-036'),
  (38,N'PR-038',N'Asset custody and return',N'Record every organisational asset issued or entrusted to a person — employee, contractor or other interested party — in a custody register: user endpoint devices, portable storage devices, specialist equipment, authentication hardware (mechanical keys, physical tokens, smartcards and access badges for systems, sites and physical archives) and physical copies of information. When the person''s employment, contract or agreement ends, verify that everything in their custody has been returned; when they change role, return whatever the new role does not need. Assets not returned are neutralised straight away — devices locked or remotely wiped, tokens and cards revoked, locks changed where keys are missing — and then recovered or written off.',N'Get back, or neutralise, every asset the organisation has put in someone''s hands when their relationship with it ends or changes.',N'asset return, custody register, offboarding, leaver, mover, keys, tokens, smartcards, access badges, laptop return',N'5.11 Control; Guidance – formalised return process; assets to be returned identified and documented (a–e)',N'rewrite(Asset tracking and return management." Combines tracking physical custody with ISO Annex A 5.11)'),
  (39,N'PR-039',N'Departure information protection',N'Protect the organisation''s information when someone is leaving. From the moment notice is given or received, access is reviewed and reduced to what the remaining duties need, removable media and personal cloud uploads are restricted, monitoring for bulk copying is applied within the limits disclosed in the acceptable use policy, and the person is reminded of their confidentiality obligations. Organisational information on equipment that leaves the organisation''s management — a personal device used for work, or organisational equipment bought or kept by the person — is transferred to the organisation and securely deleted before the device is released.',N'Stop information, including intellectual property, walking out of the door with people who are leaving.',N'notice period, leaver risk, data exfiltration, intellectual property, BYOD wipe, device buy-back, secure deletion',N'5.11 Guidance – personal or purchased equipment; prevent unauthorised copying during the notice period and thereafter; Other information – assets not owned by the organisation',N'merge with PR-038(Remove, While important for HR/Operations, it is an administrative HR process rather than a direct core security control line item.)'),
  (40,N'PR-040',N'Knowledge handover',N'When a person who holds knowledge important to ongoing operations leaves or changes role, document that knowledge — procedures, system and process know-how, open matters, key contacts, and where records and credentials are held — and transfer it to a named successor or the line manager before the person''s last day in the role. Credentials are transferred through the organisation''s credential management, never by personally handing over passwords.',N'Keep operations running when people move on, without depending on knowledge that leaves with them.',N'knowledge transfer, handover, succession, operational continuity, key-person dependency',N'5.11 Guidance – knowledge important to ongoing operations documented and transferred to the organisation',N'remove');
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (41,N'PR-041',N'Information classification scheme',N'Establish a single, organisation-wide information classification scheme as a topic-specific policy. It defines named levels based on the impact that compromise of the information would have on the organisation, and takes account of confidentiality, integrity and availability, business needs to share or restrict information, and legal, regulatory and interested-party requirements. It sets conventions for classifying — for example the default level, aggregation, derived information and information received from outside — and criteria for reviewing and changing a classification over time, including declassification. The scheme is aligned with the access control policy and applies to other associated assets according to the information they hold. Where information is regularly shared with other organisations, the correspondence between their levels and the organisation''s own is determined by comparing handling and protection methods.',N'Give everyone a common, consistent way to express how much protection information needs.',N'classification scheme, classification levels, confidentiality, integrity, availability, declassification, classification policy, scheme equivalence',N'5.12 Control; Guidance – topic-specific policy; CIA; business and legal needs; conventions and review criteria; alignment with access control; impact-based levels; consistency; other organisations'' schemes',N'explicitly unique to ISO 27001'),
  (42,N'PR-042',N'Information classification and reclassification',N'Information owners, who are accountable for classification, classify information and the assets that hold it when they are created or received, and change the classification when the value, sensitivity or criticality of the information changes — for example when it is published, an embargo ends, a transaction completes or a legal requirement changes. Classification is reviewed each year through the owner review (PR-035), and the organisation checks periodically that classification is applied consistently across units, without over- or under-classifying.',N'Keep each piece of information at the right level throughout its life cycle.',N'classification decision, reclassification, declassification, over-classification, under-classification, owner accountability, consistency',N'5.12 Guidance – owners accountable; results updated with changes in value, sensitivity and criticality; consistent across the organisation; Other information – over- and under-classification',N'merge with PR-041'),
  (43,N'PR-043',N'Information labelling procedures',N'Develop procedures for labelling information and other associated assets in every format, reflecting the classification scheme, so that labels are easy to recognise. For each level and format the procedures set the label to use and where and how it is attached — header and footer, metadata, watermark, e-mail banner, physical label, rubber stamp, media label — and how digital labels are expressed as metadata in line with the organisation''s information model and ICT architecture, so that systems can search, manage and act on them. They define where labelling may be omitted (for example public information), what to do where labelling is technically impossible (for example protecting a whole system at the highest level it holds and labelling on export), what metadata systems add when they process information, and where visible labels should be avoided because they would help attackers pick out valuable assets.',N'Make classification visible to people and readable by systems wherever information goes.',N'labelling procedures, classification labels, metadata, headers and footers, watermarking, sensitivity labels, physical labels, media labels',N'5.13 Control; Guidance – all formats; reflect the 5.12 scheme; recognisable; where and how attached; (a–c); techniques; metadata; information model; Other information',N'Explicitly unique to ISO 27001'),
  (44,N'PR-044',N'Information label application',N'Apply labels in practice. The tools in which information is created, stored and processed — office and e-mail clients, file shares, collaboration and document management platforms, and business applications — are configured to apply classification labels as metadata, to require users to label classified content, and to add security metadata automatically as information is processed. Systems label their outputs — reports, exports, extracts, printouts and data feeds — when they contain sensitive or critical information. Labelling across all formats, including physical documents and media, is sampled periodically to confirm it is correct.',N'Make sure labels are actually present and correct, so people and systems handle information at the right level.',N'sensitivity labels, mandatory labelling, auto-labelling, output labelling, report labels, export labels, label compliance',N'5.13 Control (implemented); Guidance – digital metadata; systems add metadata; output of sensitive or critical information labelled',NULL),
  (45,N'PR-045',N'Information transfer rules',N'Establish a topic-specific policy on information transfer, communicated to all relevant interested parties, that sets rules for transferring information within the organisation and with other parties by electronic means, physical storage media (including paper) and speech, in line with the information''s classification. For each classification level it states the approved transfer channels and the protection, traceability and labelling each requires; it covers acceptable use of transfer facilities, retention and disposal of messages and other business records, and legal requirements such as electronic signatures; and it gives personnel and interested parties practical rules — for example not sending critical information by SMS or instant message, the risks of fax, and when external public services such as file sharing or cloud storage may be used.',N'Keep information secure when it moves, whatever the channel.',N'information transfer policy, transfer channels, e-mail, file transfer, courier, verbal, SMS, fax, electronic signatures, message retention',N'5.14 Control; Guidance – topic-specific policy; reflect classification; types of transfer; general items (a–i); electronic (g, h)',NULL),
  (46,N'PR-046',N'Information transfer agreements',N'Before information classified above public is transferred regularly to or from an external party — customer, supplier, partner, group company or authority — put in place a transfer agreement (contract clause, data-sharing agreement, interface agreement or equivalent) covering: how the recipient is authenticated; how each side identifies and interprets the other''s classification, and the labelling used; protection in transit, including encryption where required; traceability and chain of custody; named contacts on each side; responsibilities and liabilities if an incident occurs, such as loss of media or data; reliability and availability of the transfer service; retention and disposal of transferred information; and applicable legal requirements. Agreements are kept in date and revised when the transfer changes.',N'Make sure both sides of an external transfer know and accept how the information will be protected.',N'transfer agreement, data sharing agreement, interface agreement, recipient authentication, chain of custody, liability, external transfer',N'5.14 Guidance – transfer agreements with third parties including recipient authentication; general items (a–i); 5.12 agreements identify and interpret classification',N'mergw with PR-045'),
  (47,N'PR-047',N'Electronic information transfer protection',N'Protect information sent electronically — e-mail, file transfer, messaging, collaboration sharing, APIs and interfaces. Transfer services are configured to encrypt sensitive information and attachments as its classification requires, to authenticate strongly when used over public networks, to scan transfers for malware, to warn about or block sending to wrong or unintended external recipients, to prevent automatic forwarding of e-mail to external addresses, and to log sensitive transfers so they can be traced. Organisational information is transferred only through approved services; external public services such as instant messaging, social networking, file sharing or cloud storage are used only once approved.',N'Stop information sent electronically from being intercepted, misdirected, altered or leaked.',N'e-mail security, secure file transfer, encryption in transit, misaddressing, auto-forwarding, external sharing, approved services, managed file transfer',N'5.14 Guidance – general (a) protection, (b) traceability; electronic transfer (a–f)',N'merge with PR-045'),
  (48,N'PR-048',N'Physical media transfer control',N'Control the movement of physical storage media and paper containing classified information outside controlled premises. Management approves a list of reliable couriers and transport providers for each classification level, with courier identification standards. Each dispatch is logged with its content description, protection applied, authorised recipients, handover time to the courier and receipt at the destination; packaging protects the contents from damage and environmental factors and is tamper-evident or tamper-resistant where the classification requires; addressing is checked; the courier''s identity is verified at handover; and receipt is confirmed. Shipments not confirmed as received are traced promptly and treated as a possible loss.',N'Make sure media in transit reach only the intended recipient, intact, with an unbroken record of custody.',N'courier, physical media transfer, tamper-evident packaging, chain of custody, dispatch log, receipt confirmation, tape transport',N'5.14 Guidance – physical storage media transfer (a–i); general (b) chain of custody',N'merge with PR-045');
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (49,N'PR-049',N'Verbal information protection',N'Remind personnel and other interested parties regularly how to protect information passed on by speech: not holding confidential conversations in public places or over insecure channels; not leaving confidential information in voicemail or answering-machine messages; making sure listeners are cleared for what they will hear; using rooms with suitable controls (closed doors, sound-proofing) for sensitive discussions; and opening sensitive conversations and meetings by stating the classification and handling requirements.',N'Prevent sensitive information being overheard or replayed by people who should not have it.',N'verbal transfer, conversations, voicemail, meeting confidentiality, classification statement, room controls',N'5.14 Guidance – verbal transfer (a–e)',N'remove (Too granular/untrackable as a standalone policy; adequately covered under general confidentiality agreements (NDAs) and clean desk/office policies.)'),
  (50,N'PR-050',N'Access control policy',N'Define a topic-specific policy on access control, based on the business and information security requirements that information and asset owners determine, and communicate it to all relevant interested parties. The policy sets the principles — least privilege with everything forbidden unless expressly permitted, need-to-know and need-to-use — and covers: which entities (people, and technical entities such as machines, devices and services) need which types of access; application security; physical access; information dissemination and classification; privileged access; segregation of duties, including separation of access request, authorisation and administration; legal, regulatory and contractual limits on access; formal authorisation of access requests; management of access rights; and logging. It states the access control model or models used (for example role-based or attribute-based), how granularity and dynamic factors such as location or connection type are chosen on business and risk grounds, how automatic and administrator-initiated permission changes are controlled, and when approvals are reviewed.',N'Set one clear, risk-based basis for deciding who and what may access the organisation''s information and assets.',N'access control policy, least privilege, need-to-know, need-to-use, deny by default, RBAC, ABAC, access principles',N'5.15 Control; Guidance – owners determine requirements; topic-specific policy (a–k); Other information – principles, least privilege, models, granularity',NULL),
  (51,N'PR-051',N'System access control rules',N'For each in-scope system and information repository, the owner defines access control rules that map access rights and restrictions to entities — human users and technical entities such as machines, devices and services — usually through roles or profiles for groups of entities. The rules are consistent with the classification of the information and its handling procedures, with physical perimeter requirements and with the segregation of duties rule set; they cover every way the information can be reached in a distributed environment (user interfaces, APIs, service accounts, remote and third-party connections); and they follow deny-by-default. Rules are documented in an access control matrix, approved by the owner before go-live and when changed, and reviewed through the owner''s annual attestation. Configurations that grant access by default or to everyone are not permitted.',N'Turn the access control policy into precise, owner-approved rules for each system that grant only what is needed.',N'access control matrix, role matrix, permission model, entitlements, service accounts, deny by default, open shares, public buckets',N'5.15 Guidance – rules implemented by mapping access rights to entities; roles for entity groups; considerations (a–d); Other information – least privilege',NULL),
  (52,N'PR-052',N'Identity establishment',N'Create an identity only after the business requirement for it is confirmed and the entity it represents has been verified — for a person, against an authoritative record such as the HR or contractor onboarding record and trusted identity documents. Each personal identity is linked to exactly one person, so that the person can be held accountable for actions performed with it, and each entity has only one identity within a given domain. Identity creation is driven from the authoritative source where possible, and the identity is configured and activated with its authentication set up before access rights are granted through access rights management. Identities issued by third parties — federated partner directories, external identity providers or social media credentials — are accepted only after their trust level has been assessed and the associated risks treated.',N'Make every identity traceable to one verified, accountable entity.',N'identity creation, joiner, unique identity, authoritative source, identity proofing, HR-driven provisioning, federation, social login',N'5.16 Control; Guidance (a), (e); third-party identities; Other information – life-cycle steps (a–d)',NULL),
  (53,N'PR-053',N'Shared and non-human identity control',N'Permit shared identities — used by more than one person — only where there is a business or operational need that individual identities cannot meet, with dedicated approval and documentation of who uses them and why. Give every non-human identity — service accounts, application and system accounts, bots and robotic process automation, device identities and API identities — a named human owner, approve it through a process in which the requester and approver are different people, and keep it under independent ongoing oversight: a periodic review, by someone other than the owner, that it is still needed, still owned and not holding more access than it needs.',N'Keep identities that are not tied to one person from becoming anonymous, orphaned or over-privileged.',N'shared accounts, generic accounts, service accounts, non-human identities, bots, RPA, API identities, machine identities, account owner',N'5.16 Guidance (b), (c)',N'explicitly unique to ISO 27001'),
  (54,N'PR-054',N'Identity deactivation',N'Disable or remove identities as soon as they are no longer required: when the person has left the organisation; when a person changes role and role-specific identities (such as separate administrative identities) are no longer needed; when the system, device or service behind a non-human identity is decommissioned; and when an identity has not been used for a defined period. Disabling the identity is the first step; removal of the individual access rights it held is managed through access rights management (5.18).',N'Leave no active identity behind that nobody needs or is accountable for.',N'leaver, account disablement, deprovisioning, dormant accounts, inactive accounts, orphan accounts, mover, decommissioned systems',N'5.16 Guidance (d)',NULL),
  (55,N'PR-055',N'Identity records and change management',N'Keep records of all significant events in the management and use of identities and authentication information — creation, modification, enabling, disabling, deletion, privilege changes, authentication resets and failed or unusual use — and retain them for the defined period. Changes to the information that identifies a person (name, identifying numbers, recovery contact details used for authentication) go through a supporting process that re-verifies trusted documents and updates the authoritative source first.',N'Be able to show who each identity belonged to and what happened to it, and stop identity details being changed fraudulently.',N'identity audit trail, directory logs, IAM logs, identity change, re-verification, recovery details, SIM swap',N'5.16 Guidance (f); supporting process for changes to identity information',N'Rewrite (rewrite  as "Identity lifecycle and audit logging." Tracks the administrative history of user identity creations, modifications, and deletions)'),
  (56,N'PR-056',N'Authentication information allocation',N'Control how authentication information — passwords, PINs, tokens, smartcards, certificates and similar — is allocated. The identity of the user is verified before any new, replacement or temporary authentication information is provided. Temporary passwords and PINs are generated so that they are unique and cannot be guessed, delivered over an authenticated and protected channel rather than clear-text e-mail, acknowledged by the user, and must be changed at first use. Default authentication information supplied by vendors is changed immediately after systems or software are installed.',N'Make sure authentication information reaches only its rightful holder and never starts life weak, shared or known to others.',N'password issuance, temporary password, password reset, PIN, token issue, identity verification, default credentials, onboarding credentials',N'5.17 Control; Guidance – allocation (a)–(e); password management system (c)',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (57,N'PR-057',N'Password management system configuration',N'Where passwords are used, configure the systems that manage them to: let users choose and change their own passwords with a confirmation step; enforce strong passwords or passphrases of a minimum length; block commonly used passwords and credentials known from breaches; prevent re-use of previous passwords; force a change at first login and whenever compromise is indicated, rather than on an arbitrary fixed schedule; hide passwords as they are entered; and store and transmit them only in protected form, hashed or encrypted with approved cryptographic techniques. Single sign-on and password vaults are used where they reduce the number of secrets users must protect, with their own higher protection.',N'Make strong password practice the default the system enforces, not something left to each user.',N'password policy, password length, breached password screening, password history, password hashing, SSO, passphrases',N'5.17 Guidance – password management system (a)–(h); Other information – frequent change, SSO and vaults',NULL),
  (58,N'PR-058',N'Secret authentication information safekeeping',N'Keep secret authentication information confidential. Personnel are advised, through the acceptable use policy and its acknowledgement, of their responsibilities: never sharing personal secrets, choosing strong passwords, not re-using passwords across services, and changing a secret immediately if it may be compromised. Secrets for shared, privileged, emergency and non-personal identities are held only in an approved password vault or secrets manager, disclosed only to persons authorised for that identity, with retrieval recorded.',N'Stop secrets being disclosed, re-used or kept where others can find them.',N'password vault, secrets manager, shared secrets, privileged passwords, confidentiality, password re-use, user responsibilities',N'5.17 Control – advising personnel; Guidance – user responsibilities (a)–(e); allocation (f) approved record-keeping method',NULL),
  (59,N'PR-059',N'Authentication information compromise response and rotation',N'Change authentication information promptly when it may no longer be secret: on notification or any indication of compromise — a phishing report, a match against breached-credential data, a lost token, a security incident — and when a person who knew the secret of a shared or non-personal identity leaves or changes role.',N'Close the window in which exposed or known secrets can be misused.',N'credential compromise, password reset, token revocation, shared secret rotation, leaver, breached credentials',N'5.17 Guidance – user responsibilities (b); password management system (d)',NULL),
  (60,N'PR-060',N'Access rights provisioning',N'Grant access rights — logical and physical — to an authenticated identity only through a provisioning process: the request states the business need; the owner of the information or asset authorises it (with line management approval where required); the requested rights are checked against the system''s access control matrix and the segregation of duties rule set; rights are assigned by role rather than by copying another user''s access; and they are activated — by internal administrators or service providers — only after authorisation is complete. Temporary access carries an expiry date and is revoked when it expires. Every right granted to each user identifier, and every change, is held in a central record.',N'Make sure every access right in place was asked for, justified, authorised and recorded.',N'access request, access provisioning, owner approval, role-based access, temporary access, access register, IGA, physical access rights',N'5.18 Control; Guidance – provisioning (a)–(c), (e)–(h), (k); Other information – roles, cloning',N'explicitly unique to ISO 27001'),
  (61,N'PR-061',N'Access rights modification and removal',N'Adjust access rights when people''s needs change and remove them when they are no longer needed. On a change of role or job, rights needed only for the old role are removed and new rights are requested through provisioning. When someone leaves, their physical access rights (cards, biometric enrolments, zone permissions), subscriptions and entitlements on external services, and any remaining group memberships and application rights are removed promptly, complementing the disabling of their identities and the return of their assets. Before a change or termination, rights are reviewed and reduced on the basis of risk — who initiated it and why, the person''s current responsibilities and the value of what they can reach.',N'Keep each person''s access matched to their current role, and end it cleanly when they go.',N'mover, leaver, access removal, deprovisioning, physical access revocation, subscriptions, access adjustment',N'5.18 Guidance – provisioning (d), (i), (j); consideration before change or termination',NULL),
  (62,N'PR-062',N'Access rights review',N'Review physical and logical access rights regularly. Owners, with line managers, reconfirm each user''s access on each in-scope system at a frequency set by the sensitivity of the information, taking account of job changes, leavers and segregation of duties results; privileged access authorisations are reviewed more often. Rights that are not reconfirmed, or are found excessive, are removed promptly.',N'Catch access that has drifted beyond what people need before it is misused.',N'user access review, access recertification, entitlement review, privileged access review, access certification campaign',N'5.18 Guidance – review of access rights (a), (b)',N'explicitly unique to ISO 27001'),
  (63,N'PR-063',N'Supplier security policy',N'Establish a topic-specific policy on supplier relationships, communicated to all relevant interested parties, that sets how the organisation manages information security risks from the use of suppliers'' products and services, including cloud service providers. It identifies the types of supplier that can affect the confidentiality, integrity or availability of the organisation''s information (for example ICT services, ICT infrastructure components, cloud, outsourcing, logistics, utilities and financial services) and the types of ICT infrastructure and services they provide; defines security tiers based on the sensitivity of the information and criticality of the services involved; sets how suppliers are evaluated and selected for each tier (market analysis, references, document review, certifications, on-site assessment); sets the levels of personnel and physical security expected; states what the organisation does when it cannot place requirements on a supplier; and requires exit and contingency planning for critical suppliers.',N'Give one consistent, risk-based approach to bringing suppliers in, managing them and letting them go.',N'supplier security policy, third-party risk, vendor risk management, supplier tiering, outsourcing, cloud providers, TPRM',N'5.19 Control; Guidance – topic-specific policy; processes (a), (b), (e), (n); Other information – where requirements cannot be placed on a supplier',NULL),
  (64,N'PR-064',N'Supplier security assessment and onboarding',N'Before a supplier''s product or service is used, record the supplier in the supplier security register with its type, security tier, relationship owner, the organisation''s information, ICT services and physical infrastructure it will access, monitor, control or use, and the ICT components or services it provides; then assess it in proportion to its tier. The assessment evaluates the supplier''s security controls and those of its product or service — including the accuracy and completeness of controls that protect the integrity of its information and processing — and assesses the risks of the supplier''s use of the organisation''s information (including malicious supplier personnel) and of malfunctions or vulnerabilities in its products, including software components. Risks are treated, with compensating controls where the supplier cannot be required to act, and accepted by the authorised risk owner before contract signature or any access. The organisation also checks periodically that no supplier is being used outside this process.',N'Know every supplier that can affect the organisation''s information, and take each one on only with its risks understood and accepted.',N'supplier due diligence, vendor assessment, security questionnaire, supplier register, supplier risk assessment, onboarding, SOC 2, ISO 27001 certificate',N'5.19 Guidance – processes (a)–(f); commencement of use; Other information – compensating controls, confidentiality, cross-border data',N'explicitly unique to ISO 27001');
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (65,N'PR-065',N'Supplier exit and contingency',N'Plan for the end of each critical supplier relationship before it starts, and carry out every supplier exit securely. For each critical supplier, an exit and contingency plan sets out how information processing would continue if the supplier could not deliver — alternative suppliers identified in advance or used in parallel, information portability and transition steps — and is kept current. When any supplier relationship ends, is not renewed or is replaced, the organisation removes the supplier''s access, recovers or transfers its information in a usable form, confirms ownership of intellectual property developed during the engagement, manages records, recovers assets, obtains assurance of secure disposal, confirms continuing confidentiality obligations, and keeps information secure throughout the transition.',N'Make sure the organisation can survive a supplier''s failure and can leave any supplier without leaving information or access behind.',N'supplier exit, termination, exit plan, contingency, alternative supplier, data portability, transition, vendor offboarding',N'5.19 Guidance – processes (j), (l), (m); continuing processing if the supplier becomes unable to supply',NULL),
  (66,N'PR-066',N'Supplier security requirements baseline',N'Maintain a baseline of minimum information security requirements for suppliers, set by supplier type, security tier and type of access, and expressed as standard contract clauses or a security schedule that individual agreements draw on. As relevant to each type, the baseline covers: the information provided or accessed and how; its classification and mapping to the supplier''s scheme; legal and regulatory requirements including data protection, personal data and intellectual property; each party''s control obligations and the supplier''s compliance with the organisation''s requirements; acceptable use; authorisation and removal of supplier personnel; security of the supplier''s ICT infrastructure; indemnities, remediation and sanctions; incident notification and collaboration; training; sub-contracting; security contacts; personnel screening; third-party attestations, independent control reports and the right to audit; defect and conflict resolution; backup and alternate facilities; change notification with the right to refuse changes; physical security; information transfer; and termination, secure destruction and handover support.',N'Make sure every supplier agreement starts from a complete, risk-appropriate set of security terms.',N'supplier security schedule, security clauses, contract template, right to audit, incident notification, sub-contracting, data protection clauses',N'5.20 Control; Guidance – terms (a)–(z), in particular (h) minimum requirements per information and access type; Other information',N'explicitly unique to ISO 27001'),
  (67,N'PR-067',N'Supplier agreement security terms',N'Establish and document an agreement with each supplier, based on the type of relationship, that includes the security terms the baseline requires for its tier, so that both parties clearly understand their security obligations. Terms are agreed and signed before the supplier''s product or service is used or any access is given. Where a supplier will not accept a required term, the gap is risk-assessed and either compensated or accepted by the authorised risk owner before signature.',N'Make both parties'' security obligations explicit and enforceable before any information is put at risk.',N'supplier contract, security terms, contract negotiation, deviation, outsourcing agreement, SLA',N'5.20 Control; Guidance – agreements established and documented so both parties understand their obligations',NULL),
  (68,N'PR-068',N'External agreement register and review',N'Keep a register of all agreements with external parties under which information is shared, transferred or accessed — supplier contracts, outsourcing agreements, memoranda of understanding, information-sharing and data-transfer agreements, and non-disclosure agreements — so the organisation knows where its information is going. Review the agreements regularly to confirm they are still needed and still fit for purpose, with security clauses that reflect the current baseline, and update them where they are not.',N'Keep track of where the organisation''s information goes, and keep the terms that protect it current.',N'contract register, agreement register, MoU, information-sharing agreement, contract review, contract renewal',N'5.20 Guidance – register of agreements with external parties; regular review, validation and update',N'explicitly unique to ISO 27001'),
  (69,N'PR-069',N'ICT acquisition security requirements',N'Define the information security requirements that apply when ICT products and services are acquired, by category and criticality, and build them into requests for proposal, purchase terms and contracts. They cover: acquisition from reputable sources and authorised channels; the security certifications or evaluation levels required (for example Common Criteria or recognised product certifications); supplier provision of a description of the software components used (a software bill of materials) and of the product''s security functions and the configuration needed to operate it securely; propagation of the organisation''s security requirements to sub-contracted parts of ICT services, and of appropriate security practices to component suppliers; traceability of critical components to their origin; notification and information sharing on supply chain issues and compromises; and advance notice of end of support or discontinuation, with escrow or transfer arrangements where continuity requires them. They apply to cloud services as part of the ICT supply chain.',N'Buy ICT whose supply chain can be understood, trusted and sustained.',N'ICT procurement, SBOM, software bill of materials, secure configuration guide, Common Criteria, flow-down, escrow, reputable source',N'5.21 Control; Guidance (a)–(e), (h), (k), (l), (m); Other information – reputable sources, cloud services',NULL),
  (70,N'PR-070',N'ICT product integrity and acceptance',N'Make sure ICT products and updates are genuine and do what they should before they are used. Every ICT product, firmware and software update is verified as genuine and unaltered from its specification — by digital signature, cryptographic hash, anti-tamper labels or seals — and obtained through an authorised channel before it is deployed. Each newly commissioned ICT product is checked for the supply chain deliverables required at acquisition (component description, security functions and secure configuration guidance, certification evidence), is configured according to that guidance, and has passed acceptance testing showing it functions as expected without unexpected or unwanted features.',N'Keep counterfeit, tampered or unexpectedly behaving ICT out of the organisation''s environment.',N'code signing, hash verification, tamper-evident, counterfeit hardware, acceptance testing, secure configuration, firmware integrity, update integrity',N'5.21 Guidance (d), (e), (i), (j), (k)',NULL),
  (71,N'PR-071',N'Critical ICT component supply chain oversight',N'Identify and document the ICT product and service components that are critical to maintaining functionality — particularly those built outside the organisation or outsourced by the supplier to further suppliers — with their origin, sub-suppliers and software component descriptions, so they can be traced through the supply chain and given closer scrutiny. When a compromise or serious issue in the supply chain is reported — a malicious or vulnerable library, a compromised update channel, a breached sub-supplier — use that record to find affected components quickly, contain the exposure and exchange information with the suppliers concerned under the agreed sharing rules.',N'Know where critical components come from, and act fast when their supply chain is compromised.',N'critical components, component register, SBOM, provenance, supply chain attack, dependency, sub-supplier, compromise response',N'5.21 Guidance (g), (h), (l)',N'explicitly unique to ISO 27001'),
  (72,N'PR-072',N'ICT component life cycle management',N'Manage the risk of ICT components becoming unavailable or unsupported. End-of-sale, end-of-support and discontinuation notices, and supplier exits from the market, are tracked; when one affects a component the organisation relies on, a replacement or alternative-supplier plan — including transfer of software and competence where needed — is made in good time. Critical components are not left running after vendor support ends unless an exception with compensating controls and a replacement date has been approved.',N'Avoid being stranded on components nobody can support or supply.',N'end of life, end of support, obsolescence, legacy systems, discontinuation, alternative supplier, escrow, technology refresh',N'5.21 Guidance (m)',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (73,N'PR-073',N'Supplier service performance monitoring',N'Monitor each supplier''s service delivery and security performance against its agreement on a cycle set by its tier. The designated relationship owner reviews the supplier''s service reports, performance against service levels and security obligations, information on security incidents and problems and — where the agreement provides for them — the supplier''s audit trails and records of security events, failures and disruptions affecting the service, and holds the progress meetings the agreement requires, with actions recorded and tracked.',N'See early when a supplier is slipping on service or security, rather than finding out from an incident.',N'supplier performance review, SLA monitoring, service review meeting, supplier KPIs, vendor governance, supplier reports',N'5.22 Control; Guidance (a), (d), (f), (g); designated responsibility',NULL),
  (74,N'PR-074',N'Periodic supplier security evaluation',N'Re-evaluate each supplier''s information security on a cycle set by its tier. The evaluation obtains and validates current third-party attestations and independent auditors'' reports; for critical suppliers exercises the right to audit, including sub-suppliers where the agreement allows, and — for ICT services — validates delivery through methods such as penetration testing; and reviews how the supplier manages security with its own suppliers, its continuity capability and plans, the responsibilities it has assigned for enforcing the agreement, its handling of vulnerabilities, and changes in its business status. Findings are followed up to closure.',N'Confirm that each supplier still maintains the security level the organisation relied on when it engaged them.',N'supplier re-assessment, SOC 2 review, ISO 27001 certificate validation, supplier audit, right to audit, fourth-party risk, supplier BCP review',N'5.22 Guidance (e), (i), (j), (k), (l), (m); 5.21 (f) validation of delivered ICT products and services',NULL),
  (75,N'PR-075',N'Supplier change management',N'Assess the security impact of changes made by or at suppliers before they affect the organisation. Changes the supplier notifies, or that the organisation learns of — service enhancements, new applications and systems, changes to its policies and controls, changes to networks, technologies, product versions or development tools, relocation of service facilities, and new or changed sub-suppliers or sub-contracting — are assessed and accepted, accepted with conditions or refused, as the agreement allows. Significant changes in a supplier''s business status — acquisition, financial distress, sanctions or a major breach — trigger reassessment and, where needed, activation of the contingency plan.',N'Stop supplier changes from quietly lowering the security or availability of the organisation''s services.',N'supplier change notification, change impact assessment, sub-contractor change, data centre relocation, supplier acquisition, financial distress',N'5.22 Guidance (b), (c); changes in supplier services or business status do not affect service delivery',N'Rewrite (rewrite  as "Supplier change oversight and notification." Tracks how third parties notify your organization of major architectural or service alterations.'),
  (76,N'PR-076',N'Supplier deficiency management',N'Act on deficiencies in supplier security or service delivery — non-compliance with security terms, missed service levels, audit or assessment findings, unapproved changes, repeated incidents. A remediation plan with dates is agreed with the supplier, tracked by the relationship owner and escalated when it slips; where the deficiency cannot be resolved, the residual risk is formally accepted, contractual remedies are used, or the relationship is ended through the exit process.',N'Make sure supplier shortfalls get fixed, or the risk is consciously owned, instead of lingering.',N'supplier non-compliance, remediation plan, corrective action, escalation, contractual remedies, supplier issue tracking',N'5.22 Guidance – appropriate actions when deficiencies are observed; (e) follow-up of issues; 5.19 (h) mitigating non-compliance',NULL),
  (77,N'PR-077',N'Cloud security policy',N'Establish a topic-specific policy on the use of cloud services, communicated to all relevant interested parties, as an extension of the supplier approach. It defines: the security requirements for using cloud services; selection criteria and the permitted scope of use (service models, data classifications, and approved regions and jurisdictions); roles and responsibilities for using and managing cloud services; the principle that, for each service, the controls managed by the provider and by the organisation are defined; how the provider''s security capabilities are obtained and used; how assurance over the provider''s controls is obtained; how controls, interfaces and changes are managed across multiple cloud services and providers; how cloud-related incidents are handled; how ongoing use is monitored, reviewed and evaluated; and how use of a cloud service is changed or stopped, including exit strategies.',N'Give the organisation one clear, risk-based basis for adopting, running and leaving cloud services.',N'cloud policy, cloud security, cloud adoption, SaaS, IaaS, PaaS, multi-cloud, cloud governance, shared responsibility',N'5.23 Control; Guidance – topic-specific policy; approach as an extension of supplier management; definitions (a)–(j)',NULL),
  (78,N'PR-078',N'Cloud service responsibility and exit readiness',N'Before each cloud service is used, record how security is shared for that service: a shared responsibility matrix showing which controls the provider manages and which the organisation manages, the named owners of the organisation''s controls, the provider security capabilities the organisation will use, the regions and jurisdictions where data will be processed and stored, interfaces with other cloud services, and the exit approach — how data, configuration and code would be retrieved and moved. For cloud services holding sensitive information, test periodically that the organisation''s data, configuration and code can actually be exported in a usable form.',N'Leave no gap between what the provider does and what the organisation must do, and keep the ability to leave.',N'shared responsibility matrix, cloud service record, customer responsibilities, exit strategy, data portability, export test',N'5.23 Guidance – shared responsibility; (c), (d), (e), (g), (j); agreement provisions (h), (j)',N'explicitly unique to ISO 27001'),
  (79,N'PR-079',N'Cloud tenancy security configuration',N'Configure each cloud tenancy, subscription and SaaS service to the organisation''s cloud security configuration baseline, using the security capabilities the provider offers — identity and access management with multi-factor authentication, logging and monitoring, encryption and key management, network restriction, malware protection, backup, and data residency settings — and keep it there. Configuration is monitored continuously for drift, and critical deviations are corrected quickly.',N'Make sure the organisation''s share of cloud security is actually configured, and stays configured.',N'cloud security posture management, CSPM, cloud baseline, misconfiguration, tenant configuration, SaaS security posture, CIS benchmarks',N'5.23 Guidance (d), (e), (i); agreement provisions (b), (c), (i)',N'merge with PR-077'),
  (80,N'PR-080',N'Cloud data residency control',N'Keep sensitive information processed and stored by cloud services only in the regions and jurisdictions the organisation has approved — as required by law, regulation, contract or risk appetite — and check that provider settings, backups, replicas and support access respect those limits.',N'Keep sensitive information within the legal and geographic boundaries the organisation has committed to.',N'data residency, data localisation, cloud regions, jurisdiction, cross-border transfer',N'5.23 Guidance – agreement provision (d) approved locations and jurisdictions; change notification (b) new jurisdiction',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (81,N'PR-081',N'Incident management framework',N'Establish the information security incident management and incident response processes, and the plan that carries them out. Objectives and priorities for handling incidents — including resolution timeframes based on potential consequences and severity — are agreed with management. The plan covers a range of scenarios and sets procedures for: evaluating events against criteria for what constitutes an incident; monitoring, detecting, classifying, analysing and reporting events and incidents; managing incidents to conclusion, including response, escalation by type and category, possible activation of crisis management and continuity plans, controlled recovery and communication to internal and external interested parties; coordination with authorities, forums, suppliers and clients; logging incident management activities; handling evidence; root cause analysis; and identifying lessons learned and improvements. It also accounts for external reporting duties and their timeframes.',N'Have a decided, management-endorsed way of handling incidents before one happens.',N'incident management plan, incident response process, incident objectives, severity, resolution timeframes, scenarios, escalation',N'5.24 Control; Guidance – processes (b), (c); objectives and priorities agreed with management; plan activities (a)–(h); external reporting requirements',NULL),
  (82,N'PR-082',N'Incident roles and competence',N'Determine the roles and responsibilities for carrying out the incident management procedures and communicate them to relevant internal and external interested parties. Only competent personnel handle information security incidents; they are given the procedure documentation and periodic training, and the training, certification and continuing professional development each incident response role requires is identified and provided.',N'Put incidents in the hands of people who are named, prepared and trained for the job.',N'incident response team, CSIRT, incident roles, on-call roster, responder competence, incident training, certification',N'5.24 Control; Guidance – roles and responsibilities determined and communicated; (d) competent personnel with documentation and periodic training; (e) training, certification and development',N'merge with PR-081'),
  (83,N'PR-083',N'Event reporting channel and procedures',N'Operate a common method for reporting information security events, with a published point of contact, and reporting procedures that tell people what to do when an event occurs: note all pertinent details immediately (such as a malfunction and any messages on screen), report to the point of contact at once, and take only coordinated actions. Incident forms guide reporters through the necessary details, and those who report an event are told, as far as possible, the outcome once it has been addressed and closed.',N'Make reporting an event easy, consistent and worth doing.',N'event reporting, point of contact, incident form, reporter feedback, report an incident, single channel',N'5.24 Guidance – (a) common method for reporting including point of contact; reporting procedures (a)–(c)',NULL),
  (84,N'PR-084',N'Incident record keeping and reporting',N'Log incident management activities as they happen and produce incident reports. Every reported event and incident is recorded in the incident register, with classification, severity, timeline of actions and decisions, people involved, evidence references, external notifications and closure, so that the handling of each incident can be reconstructed. Each incident above the defined severity produces an incident report covering what happened, impact, actions, root cause and lessons.',N'Keep a complete, reconstructable account of every incident and what was learned.',N'incident register, incident log, incident report, audit trail, timeline, post-incident report',N'5.24 Guidance – plan activities (e) logging incident management activities; reporting procedures (d) creation of incident reports',NULL),
  (85,N'PR-085',N'Event categorisation and prioritisation scheme',N'Agree a scheme for categorising and prioritising information security events and incidents, so that the consequences and priority of an incident can be identified consistently. The scheme sets the criteria by which an event is categorised as an information security incident, the incident categories, and the severity or priority levels with the consequences that place an incident at each level. It is aligned with the resolution timeframes and escalation in the incident management plan, and with the reportable-incident criteria in the authority notification rules, and is reviewed against actual incidents so that categorisation stays accurate.',N'Give everyone one agreed basis for deciding what counts as an incident and how urgent it is.',N'categorisation scheme, incident criteria, severity levels, prioritisation, consequences, triage criteria, incident categories',N'5.25 Control; Guidance – categorisation and prioritisation scheme agreed, including criteria to categorise events as incidents',N'merge with PR-081'),
  (86,N'PR-086',N'Event assessment and decision',N'Assess every reported or detected information security event against the agreed scheme and decide whether it is an information security incident, in what category and at what priority. The point of contact performs the initial assessment; the personnel responsible for coordinating and responding to incidents make the assessment and the decision. Events assessed as not being incidents are closed with the reason recorded; those categorised as incidents are prioritised and passed to incident response. Categorisation is revisited as new information emerges. The results of each assessment and decision are recorded in detail, for future reference and verification.',N'Decide quickly and consistently what each event is, and be able to show why.',N'triage, event assessment, incident decision, categorisation, prioritisation, false positive, re-categorisation, decision record',N'5.25 Control; Guidance – point of contact assesses each event using the scheme; responders perform the assessment and decision; results recorded in detail',NULL),
  (87,N'PR-087',N'Incident response procedures',N'Establish procedures for responding to information security incidents and communicate them to all relevant interested parties. The procedures set out, for each incident type and severity, what response requires: containing affected systems where consequences can spread; collecting evidence as soon as possible after the occurrence; escalation, including crisis management activities and possible invocation of business continuity plans; logging all response activities for later analysis; communicating the incident and relevant details to internal and external interested parties on a need-to-know basis; coordination with authorities, interest groups and forums, suppliers and clients; formal closure and recording once the incident has been addressed; forensic analysis where required; post-incident analysis to identify root cause, documented and communicated; and identification and management of the vulnerabilities and control weaknesses that caused, contributed to or failed to prevent the incident. Incidents are responded to by the designated team with the required competency.',N'Have the response steps decided, written and known before they are needed.',N'incident response procedures, playbooks, containment, escalation, crisis management, need-to-know communication, closure, response team',N'5.26 Control; Guidance – procedures established and communicated; designated competent team; response items (a)–(j)',NULL),
  (88,N'PR-088',N'Incident containment and recovery',N'Act on each incident according to the procedures: contain the affected systems promptly where the consequences can spread, preserve and collect evidence before containment destroys it, eradicate the cause, and recover services in a controlled way with confirmation that the incident has been resolved before normal operation resumes. Escalation follows the severity assigned at assessment, including activation of crisis management and business continuity plans where the criteria are met.',N'Stop the damage spreading, then restore service deliberately rather than in haste.',N'containment, isolation, eradication, controlled recovery, escalation, crisis activation, restore service',N'5.26 Guidance – (a) containing affected systems, (b) collecting evidence, (c) escalation and continuity plans',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (89,N'PR-089',N'Incident communication and coordination',N'Communicate during an incident on a need-to-know basis, and coordinate with the parties who can help or must be told. Internal and external interested parties — management, affected business owners, customers, authorities, sector forums and suppliers — are informed of the existence of the incident and the details they need, by the designated spokespeople and channels, without disclosing more than the recipient needs. Coordination with authorities, interest groups, suppliers and clients is used to improve the effectiveness of the response and to help limit consequences for other organisations.',N'Tell the right people the right amount at the right time, and get help from those who can give it.',N'incident communication, need-to-know, stakeholder notification, customer notification, coordination, spokesperson, information sharing',N'5.26 Guidance – (e) communicating on a need-to-know basis, (f) coordinating with internal and external parties',N'merge with PR-087'),
  (90,N'PR-090',N'Incident closure and post-incident analysis',N'Close each incident deliberately. An incident is formally closed and recorded only once it has been successfully addressed — the cause removed, services verified as restored and any interim measures resolved or converted into tracked actions. Post-incident analysis identifies the root cause, is documented and communicated according to the defined procedures, and identifies the information security vulnerabilities and control weaknesses that caused, contributed to or failed to prevent the incident, which are then managed to closure.',N'Finish an incident properly: closed on evidence, understood at root, and with the weaknesses it exposed fixed.',N'incident closure, post-incident review, root cause analysis, control weakness, corrective action, post-mortem',N'5.26 Guidance – (g) formally closing and recording, (i) post-incident analysis and root cause, (j) identifying and managing vulnerabilities and control weaknesses',NULL),
  (91,N'PR-091',N'Incident data quantification and monitoring',N'Quantify and monitor information security incidents so that patterns can be seen rather than guessed at. Each incident record carries the data needed for analysis — type and category, severity, affected assets and services, root cause, detection source, response and recovery times, and the estimated cost, including business disruption, recovery effort, third-party costs and any regulatory or contractual penalties. The organisation reports periodically on the types, volumes and costs of incidents and on trends, and uses that reporting to identify recurring or serious incidents and their causes.',N'Turn individual incidents into evidence about where security is actually failing.',N'incident metrics, incident volumes, incident cost, trend analysis, recurring incidents, incident reporting, KPIs',N'5.27 Guidance – procedures to quantify and monitor the types, volumes and costs of incidents; (b) collecting, quantifying and monitoring as the mechanism',N'Rewrite (rerwite as "Incident metrics and impact tracking." Simplifies jargon to focus on measuring downtime, data loss, and financial impact.'),
  (92,N'PR-092',N'Incident-driven control and risk improvement',N'Use what incidents reveal to strengthen security. Recurring or serious incidents and their causes trigger an update of the information security risk assessment for the risks concerned, and the additional controls needed to reduce the likelihood or consequences of similar incidents in future are determined, approved and implemented. Improvements arising from individual incidents — the weaknesses identified in post-incident analysis — and from trend analysis are tracked to closure in one place, and their effect is checked at the next review.',N'Make each incident buy a lasting improvement rather than just a fix.',N'lessons learned, control improvement, risk reassessment, recurring incidents, corrective action, improvement backlog',N'5.27 Control; Guidance (b) update the risk assessment, determine and implement additional controls',N'Explicit ISO evidence control.'),
  (93,N'PR-093',N'Incident-driven plan and awareness improvement',N'Feed incident experience back into preparation and into people. The incident management plan, its scenarios and its procedures are updated with what incidents and exercises show — gaps in playbooks, escalation paths, contacts, tooling and timing. Awareness and training material is enhanced with examples drawn from real incidents, sanitised as needed, showing what can happen, how to respond and how to avoid a repeat, and targeted at the groups the incidents involved.',N'Keep the response plan and people''s behaviour learning from what actually happened.',N'plan update, scenario update, playbook improvement, awareness examples, targeted training, exercise findings',N'5.27 Guidance (a) enhance the incident management plan including scenarios and procedures; (c) enhance user awareness and training with examples',NULL),
  (94,N'PR-094',N'Evidence management procedures',N'Develop and follow internal procedures for handling evidence related to information security events, for the purposes of disciplinary and legal action. The procedures give instructions for identifying, collecting, acquiring and preserving evidence across the different types of storage media and devices, and for devices in different states (powered on or off, including volatile memory), and are designed so that evidence is collected in a way admissible in the relevant national courts or another disciplinary forum. They take account of the requirements of the different jurisdictions involved, so as to maximise the chance of admission, and set out when to involve legal advice or law enforcement early, since it is rarely obvious at first detection whether an event will lead to court action.',N'Have evidence handled correctly from the first moment, so it still counts when it matters.',N'evidence procedures, forensic readiness, identification collection acquisition preservation, admissibility, jurisdictions, media types, volatile memory',N'5.28 Control; Guidance – internal procedures developed and followed; jurisdictions considered; instructions per media, device and device state; Other information – involve legal advice or law enforcement early',N'explicitly  unique to ISO 27001'),
  (95,N'PR-095',N'Evidence integrity and chain of custody',N'Preserve evidence so that its integrity can be demonstrated. Every item is recorded on acquisition, with what it is, where and when it came from, who acquired it and how; electronic evidence is acquired as a verifiable copy, with a cryptographic hash taken at acquisition and re-verified whenever the item is used, so that copies can be shown to be identical to the originals; records are stored so they cannot be altered, with every transfer and access logged in an unbroken chain of custody; and the correct operation at the relevant time of any system from which evidence was gathered is evidenced.',N'Be able to show that the evidence is complete, unaltered, faithful to the original and reliably sourced.',N'chain of custody, hash verification, forensic image, tamper-proof storage, evidence log, system correct operation',N'5.28 Guidance – show that (a) records are complete and untampered, (b) copies are identical to originals, (c) the source system was operating correctly',NULL),
  (96,N'PR-096',N'Forensic competence and tooling',N'Use qualified people and validated tools for evidence work. Personnel who identify, collect, acquire or preserve evidence hold the certification or other relevant qualification the organisation has determined for the task, and the tools used are of a recognised, validated kind, so that the value of the preserved evidence is strengthened. Where in-house capability is insufficient, a qualified external forensic provider is engaged under an agreement made before it is needed.',N'Keep evidence work in the hands of people and tools whose competence can be demonstrated.',N'forensic qualification, certification, validated tools, forensic provider, retainer, competence of examiner',N'5.28 Guidance – certification or other qualification of personnel and tools sought where available, to strengthen the value of preserved evidence',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (97,N'PR-097',N'Cross-border evidence entitlement',N'Confirm the right to collect before collecting. Digital evidence can cross organisational and jurisdictional boundaries, so before evidence is gathered from a system, service or location outside the organisation''s direct control — a supplier''s or cloud provider''s environment, a personal device used for work, or a system in another country — the organisation confirms that it is entitled to collect the information as digital evidence, relying on the rights in the relevant agreement and on legal advice about the jurisdictions involved.',N'Collect only what the organisation is entitled to collect, so the evidence is usable and the collection is lawful.',N'cross-border evidence, jurisdiction, entitlement to collect, cloud evidence, supplier environment, BYOD, legal advice',N'5.28 Guidance – digital evidence can transcend organisational or jurisdictional boundaries; ensure the organisation is entitled to collect the required information as digital evidence',N'Explicitly unique to ISO 27001'),
  (98,N'PR-098',N'Security requirements in business continuity',N'Determine what the organisation requires of its information security controls during disruption, and include those requirements in the business continuity management processes. The business impact analysis and risk assessment carried out for business continuity consider and prioritise the consequences of loss of confidentiality and integrity as well as the need to maintain availability, and record, for each critical business process, the level at which security must be maintained during disruption and the timeframe in which it must be restored — recognising that security requirements can legitimately be adapted, but not abandoned, according to the type of disruption.',N'Decide in advance how much security must hold during a disruption, and by when it must be back.',N'business continuity, BIA, security requirements during disruption, confidentiality and integrity in BIA, restoration level, recovery timeframe',N'5.29 Control; Guidance – requirements for adapting controls during disruption; security requirements included in business continuity management; Other information – consequences of loss of confidentiality and integrity considered in the BIA',NULL),
  (99,N'PR-099',N'Security controls in continuity plans',N'Build information security into the continuity plans themselves. Business continuity and ICT continuity plans include the information security controls, supporting systems and tools needed at the alternate site or in the recovery configuration — access control and identity, logging and monitoring, encryption and key availability, malware protection, network protection and secure communications — and set out the processes that keep existing controls operating through the disruption. Where a control genuinely cannot be maintained, a compensating control is defined, approved and included in the plan, together with how normal control is resumed.',N'Make sure the recovery configuration is as protected as the one it replaces, or knowingly compensated where it cannot be.',N'continuity plan controls, alternate site security, recovery configuration, compensating controls during disruption, key availability, emergency access',N'5.29 Guidance – implement and maintain (a) controls, supporting systems and tools within continuity plans, (b) processes to maintain existing controls during disruption, (c) compensating controls where controls cannot be maintained',NULL),
  (100,N'PR-100',N'Continuity security testing and review',N'Test, review and evaluate the plans so that security during disruption is proven rather than assumed. Continuity and recovery exercises include verification that the required information security controls operate in the recovery configuration, that compensating controls work as intended, and that security is restored to the required level within the required timeframe. Findings are recorded and corrected, and the plans are reviewed and updated when the business impact analysis, technology, threats or the organisation change.',N'Prove that security holds in the recovery configuration before a real disruption tests it.',N'continuity exercise, DR test, security in DR test, plan review, exercise findings, restoration verification',N'5.29 Guidance – plans developed, implemented, tested, reviewed and evaluated; security restored at the required level and in the required timeframes',NULL),
  (101,N'PR-101',N'ICT continuity requirements from business impact analysis',N'Derive the ICT continuity requirements from the business impact analysis. The analysis uses defined impact types and criteria to assess how impacts grow over time when the delivery of products and services is disrupted, and uses the magnitude and duration of that impact to identify the prioritised activities and assign each a recovery time objective. It then determines the resources needed to support those activities, with a recovery time objective for each, including the ICT services among them, and is extended for ICT to define the performance and capacity requirements of the systems involved and the recovery point objectives of the information needed to support the activities during disruption.',N'Base ICT recovery targets on measured business impact rather than on what the technology happens to allow.',N'business impact analysis, BIA, prioritised activities, RTO, RPO, performance and capacity requirements, ICT continuity requirements',N'5.30 Guidance – ICT continuity requirements are the outcome of the BIA; impact types and criteria; prioritised activities and RTO; resources and their RTO including ICT services; performance, capacity and RPO',N'explicitly unique to ISO 27001'),
  (102,N'PR-102',N'ICT continuity strategy and plans',N'Select ICT continuity strategies and turn them into plans. Strategies are identified and selected from the outputs of the business impact analysis and the risk assessment covering ICT services, considering options for before, during and after a disruption, and one requirement may be met by more than one solution. Based on the strategies, ICT continuity plans are developed and implemented, including response and recovery procedures setting out how an ICT service disruption is to be managed, and recording the performance and capacity specifications needed to meet the business continuity objectives, the recovery time objective of each prioritised ICT service with the procedures for restoring its components, and the recovery point objective of each prioritised information resource with the procedures for restoring the information. The plans are approved by management.',N'Have a chosen, approved and workable route back for each prioritised ICT service.',N'ICT continuity strategy, ICT continuity plan, recovery procedures, RTO per service, RPO per resource, management approval, restoration procedures',N'5.30 Control; Guidance – strategies identified and selected considering before, during and after disruption; plans developed and implemented; (b)(2) approved by management; (c) ICT continuity information',N'merge with PR-101'),
  (103,N'PR-103',N'ICT continuity organisation',N'Put in place an organisational structure able to prepare for, mitigate and respond to a disruption, staffed by personnel with the necessary responsibility, authority and competence. The structure covers the roles that declare a disruption, lead recovery and decide on restoration, with deputies and out-of-hours arrangements, and the authority each holds — including authority to invoke the plans and to accept the consequences of recovery decisions.',N'Make sure there are named, empowered people ready to run a recovery.',N'recovery organisation, invocation authority, recovery team, deputies, competence, out-of-hours, declare disruption',N'5.30 Guidance – (a) adequate organisational structure to prepare for, mitigate and respond to a disruption, supported by personnel with the necessary responsibility, authority and competence',N'Explicitly Unique ISO 27001'),
  (104,N'PR-104',N'ICT continuity exercising',N'Evaluate the ICT continuity plans regularly through exercises and tests, so that response and recovery procedures are known to work and the recovery time and recovery point objectives are known to be achievable. Exercises cover the prioritised ICT services, use realistic scenarios, measure actual recovery time and data loss against the objectives, and produce findings that are tracked to closure and fed back into the plans and, where objectives cannot be met, into the strategy or the objectives themselves.',N'Find out whether the recovery targets can actually be met before a real disruption decides it.',N'DR exercise, failover test, recovery test, RTO achieved, RPO achieved, exercise findings, plan validation',N'5.30 Guidance – (b)(1) ICT continuity plans regularly evaluated through exercises and tests; plans tested to meet the required availability level and time frames',N'merge with PR-103');
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (105,N'PR-105',N'Legal and regulatory requirements register',N'Identify all legislation and regulations relevant to the organisation''s information security, so that the requirements applying to its type of business are known, and record them in a register with, for each, the source, the obligations it imposes, the parts of the organisation and the information affected, the owner responsible for meeting it, and the processes and individual responsibilities through which it is met. Compliance in all relevant countries is taken into account where the organisation does business abroad, uses products or services from other countries whose laws can affect it, or transfers information across jurisdictional borders. The register is reviewed regularly to keep up to date with changes and to identify new legislation, drawing on the monitoring of authorities'' publications.',N'Know exactly which laws and regulations apply to the organisation''s information security, and who has to satisfy each one.',N'legal register, regulatory requirements, applicable law, multi-jurisdiction, cross-border, compliance obligations, obligation owner',N'5.31 Control; Guidance – Legislation and regulations (a) identify all relevant legislation, (b) compliance in all relevant countries, (c) regular review, (d) processes and individual responsibilities',NULL),
  (106,N'PR-106',N'Contractual security requirements identification',N'Identify the information security requirements the organisation has accepted in its contracts — with clients, with suppliers and in its insurance contracts — and record them with the obligation they impose and the owner who must meet them, so that commitments made in negotiation become commitments that are actually delivered. Client commitments are captured when the contract is signed and on amendment, supplier requirements are those carried in the supplier agreements, and insurance conditions that require particular security measures or notifications are captured from the policies.',N'Make sure the security promises in contracts and the conditions in insurance policies are known and owned.',N'contractual security requirements, client commitments, insurance conditions, supplier obligations, obligation owner, contract commitments',N'5.31 Guidance – Contracts: requirements stated in contracts with clients, with suppliers (see 5.20) and insurance contracts',NULL),
  (107,N'PR-107',N'Requirements applied in security decisions',N'Apply the identified external requirements wherever security decisions are made. Legal, statutory, regulatory and contractual requirements are taken into consideration when policies and procedures are developed, when controls are designed, implemented or changed, when information and assets are classified and security requirements are set for internal needs or supplier agreements, when risk assessments and risk treatment are performed, when processes and the related roles and responsibilities are determined, and when suppliers'' contractual requirements and the scope of supply are determined. Where a decision engages a requirement in the register, the requirement is cited and how it is met is recorded.',N'Stop external requirements from being remembered only at audit time.',N'requirements in design, compliance by design, policy development, control design, risk treatment, supplier scope, traceability',N'5.31 Guidance – General: external requirements taken into consideration when (a)–(f)',N'Rewrite(rewrite  as "Legal and regulatory compliance implementation." Clarifies that legal requirements must actively shape technical and organizational security controls.)'),
  (108,N'PR-108',N'Cryptographic compliance',N'Treat cryptography as an area with its own legal constraints. The organisation identifies and complies with the agreements, laws and regulations that apply to it regarding restrictions on the import or export of hardware and software performing cryptographic functions or designed to have them added; restrictions on the use of cryptography; mandatory or discretionary methods of access by the countries'' authorities to encrypted information; and the validity of digital signatures, seals and certificates. Legal advice is obtained when ensuring compliance, and especially before encrypted information or cryptographic tools are moved across jurisdictional borders.',N'Keep the organisation''s use and movement of cryptography lawful in every country it touches.',N'cryptographic regulation, export control, import restriction, encryption law, lawful access, digital signature validity, cross-border crypto',N'5.31 Guidance – Cryptography (a)–(e); legal advice recommended, especially when encrypted information or cryptography tools move across jurisdictional borders',NULL),
  (109,N'PR-109',N'Intellectual property rights policy and procedures',N'Define and communicate a topic-specific policy on the protection of intellectual property rights, and publish the procedures for complying with them. The procedures define what counts as compliant use of software and information products, how software is acquired — only through known and reputable sources so that copyright is not infringed — how licence conditions are maintained, how software is disposed of or transferred to others, and the rules for material obtained from public networks and outside sources, for commercial recordings, and for standards, books, articles and reports. They also address the organisation''s own intellectual property and the risk of personnel or third parties failing to uphold it.',N'Tell everyone, in one place, what may and may not be done with software, content and the organisation''s own intellectual property.',N'intellectual property policy, IPR procedures, copyright, licence compliance, reputable sources, software disposal, own IP protection',N'5.32 Control; Guidance (a) topic-specific policy, (b) procedures defining compliant use, (c) reputable sources, (h) licence conditions, (i) disposal or transfer, (j)–(l) outside material, recordings and documents; Other information – the organisation''s own IPR',N'explicitly unoque to ISO 27001'),
  (110,N'PR-110',N'Software and licence asset management',N'Maintain the asset registers needed to demonstrate intellectual property compliance. Assets carrying intellectual property requirements are identified in the inventory, and a licence register records, for each licensed product, the licence held and its terms, the entitlement (number of users, devices, processors or other metric), the proof of ownership — licence certificates, agreements, invoices and manuals — and where that proof is kept. Entitlement is reconciled against actual deployment and use so that the permitted maximum is not exceeded, and the register is kept current as products are acquired, redeployed, disposed of or transferred.',N'Be able to prove, at any time, what the organisation is entitled to use and that it is not using more.',N'licence register, software asset management, SAM, entitlement, proof of ownership, licence certificates, true-up, over-deployment',N'5.32 Guidance (d) asset registers identifying assets with IPR requirements, (e) proof and evidence of ownership, (f) maximum users or resources not exceeded',N'merge with PR-109'),
  (111,N'PR-111',N'Authorised software control',N'Ensure that only authorised and properly licensed software is installed and used. Software installed across the organisation''s endpoints, servers and cloud workloads is reviewed regularly against the approved software list and the licence register, and unauthorised or unlicensed software found is removed or licensed. This complements the technical restriction of software installation, which is governed by control 8.19.',N'Keep unlicensed and unapproved software out of the estate, and prove it.',N'software review, unauthorised software, unlicensed software, approved software list, software discovery, removal',N'5.32 Guidance (g) reviews to ensure that only authorised software and licensed products are installed',N'merge with PR-111'),
  (112,N'PR-112',N'Third-party content and data rights compliance',N'Respect the rights attaching to content and data the organisation takes in. Material obtained from public networks and outside sources is used only within its terms and conditions; commercial recordings are not duplicated, converted to another format or extracted from beyond what copyright law or the applicable licence permits; and standards, books, articles, reports and other documents are not copied, in whole or in part, beyond what the law or licence allows. Data acquired from outside sources is obtained under a data sharing agreement or similar instrument that states clearly what processing is permitted and the provenance of the data, and is used only on those terms.',N'Use other people''s content and data only in the ways the organisation is actually permitted to.',N'copyright, open source licences, data sharing agreement, provenance, permitted processing, standards copying, commercial recordings',N'5.32 Guidance (j) terms for material from public networks and outside sources, (k) commercial recordings, (l) standards, books, articles and reports; Other information – data sharing agreements, permitted processing and provenance',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (113,N'PR-113',N'Records management framework and retention schedule',N'Maintain a topic-specific policy on records management, guidelines on the storage, handling, chain of custody and disposal of records — including prevention of their manipulation — and a retention schedule that defines the records held and how long each must be kept. Records are categorised into record types, such as accounting records, business transaction records, personnel records and legal records, each with its retention period and the types of storage media allowed, physical or electronic. Retention periods take account of national and regional legislation and regulations, contractual requirements and, where applicable, community or societal expectations, and each record type is linked to its information security classification so that the protection applied matches it.',N'Know what records the organisation holds, how long each must be kept and how each must be handled.',N'records management policy, retention schedule, record types, retention periods, storage media, chain of custody, classification of records',N'5.33 Guidance – (a) guidelines on storage, handling chain of custody and disposal, aligned with the records management policy; (b) retention schedule; record types with retention periods and allowable media; classification considered',NULL),
  (114,N'PR-114',N'Record identification, retrieval and disposal',N'Operate the storage and handling system so that records and their retention periods can be identified, records can be retrieved in an acceptable time frame and format for the purpose they must serve, and records are appropriately destroyed once their retention period ends and the organisation no longer needs them. Disposal is authorised, recorded and suspended where a legal hold, investigation or regulatory requirement applies.',N'Be able to find a record when it is needed, and to dispose of it properly when it is not.',N'record identification, retrieval time, retrieval format, disposal, destruction, legal hold, retention expiry',N'5.33 Guidance – system of storage and handling ensures identification of records and retention periods, and permits appropriate destruction after the period; storage systems chosen so records can be retrieved in an acceptable time frame and format',NULL),
  (115,N'PR-115',N'Long-term readability of electronic records',N'Keep electronic records readable for as long as they must be kept. Where electronic storage media are used, procedures ensure continued access to the records throughout the retention period — both the readability of the media and of the format — so that they are not lost through future technology change, by migration, format conversion or retention of the means to read them. Cryptographic keys and the programs associated with encrypted archives and digital signatures are retained for as long as the records themselves, so that they can still be decrypted and verified.',N'Make sure a record that must be kept for years can still be opened, read and verified years later.',N'digital preservation, format obsolescence, media readability, migration, archive keys, digital signature verification, long-term retention',N'5.33 Guidance – procedures to ensure the ability to access records (media and format readability) throughout the retention period; cryptographic keys and programs associated with encrypted archives or digital signatures retained for as long as the records',NULL),
  (116,N'PR-116',N'Records storage media care',N'Store and handle records media according to the manufacturers'' recommendations, and manage the deterioration of media used to store records. Environmental conditions, handling and rotation follow the manufacturer''s specification; media used for long-term retention are checked periodically for readability and degradation, and are refreshed or migrated before they fail.',N'Prevent the physical decay of media from quietly destroying records the organisation is required to keep.',N'media storage conditions, manufacturer specification, media deterioration, media refresh, readability check, archive media',N'5.33 Guidance – storage and handling procedures implemented in accordance with manufacturers'' recommendations; consideration given to deterioration of media used for storage of records',NULL),
  (117,N'PR-117',N'Privacy and PII protection policy and procedures',N'Establish a topic-specific policy on privacy and the protection of personally identifiable information, communicated to all relevant interested parties, and develop and implement the procedures that preserve privacy and protect that information in practice, communicating them to everyone involved in its processing — personnel, service providers and other interested parties. The requirements are identified from the applicable laws and regulations and from contractual requirements, which are recorded in the legal and contractual registers, and cover the collection, processing, transmission and deletion of personally identifiable information and any restrictions on transferring it to other countries.',N'Set out, and make known, how the organisation preserves privacy and protects personal information.',N'privacy policy, PII protection, personal data, processing procedures, cross-border transfer, collection and deletion, interested parties',N'5.34 Control; Guidance – topic-specific policy established and communicated; procedures developed, implemented and communicated to all involved in processing PII; Other information – legislation on collection, processing, transmission, deletion and cross-border transfer',NULL),
  (118,N'PR-118',N'Privacy responsibility and guidance',N'Assign responsibility for privacy and the protection of personally identifiable information, taking relevant legislation and regulations into account, and give the people who handle it the guidance they need. A person is appointed as responsible — a privacy officer or equivalent — to guide personnel, service providers and other interested parties on their individual responsibilities and the specific procedures to follow, and the roles and responsibilities for handling personal information across the organisation are defined so that compliance with the procedures and the applicable law is owned rather than assumed.',N'Give privacy a named owner and give everyone who handles personal information someone to ask.',N'privacy officer, data protection officer, privacy responsibilities, guidance to personnel, service providers, accountability',N'5.34 Guidance – compliance requires appropriate roles, responsibilities and controls, often best achieved by appointing a person responsible such as a privacy officer, who provides guidance; responsibility for handling PII dealt with taking legislation into account',NULL),
  (119,N'PR-119',N'Technical and organisational measures for PII',N'Implement technical and organisational measures appropriate to the personal information the organisation processes. Processing activities are identified with the categories of information, purposes, lawful basis, retention and locations involved, and each is assessed for privacy risk; the measures determined — access restriction, encryption or pseudonymisation, minimisation, retention limits, logging of access, and controls on transfers and on processors — are implemented and their operation confirmed. Measures are reassessed when processing changes or a new processing activity is introduced.',N'Protect personal information with measures chosen for the risk it actually carries.',N'processing inventory, ROPA, privacy impact assessment, PIA, DPIA, technical and organisational measures, pseudonymisation, minimisation',N'5.34 Guidance – appropriate technical and organisational measures to protect PII implemented; Other information – privacy impact assessment identifies privacy risks and possible mitigations',NULL),
  (120,N'PR-120',N'Independent review programme',N'Have a process for conducting independent reviews of the organisation''s approach to managing information security and its implementation across people, processes and technologies. Management plans and initiates the reviews at planned intervals, setting a programme that states what is reviewed, by whom and how often, so that the whole approach is covered over a defined cycle. Reviews are carried out by individuals independent of the area under review — the internal audit function, an independent manager or an external organisation specialising in such reviews — who hold the appropriate competence and are not in the line of authority over what they review, so that their assessment is genuinely independent.',N'Have someone outside the line look honestly at whether the organisation''s security approach is working.',N'independent review, internal audit, review programme, independence, competence, line of authority, external reviewer',N'5.35 Control; Guidance – processes to conduct independent reviews; management plans and initiates periodic reviews; carried out by independent, competent individuals not in the line of authority',N'Rewrite (rewrite as Establish an independent information security review programme)');
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (121,N'PR-121',N'Change-triggered independent review',N'Consider an independent review whenever something significant changes, not only on the calendar. The triggers considered are: changes in laws and regulations affecting the organisation; significant incidents; starting a new business or changing a current one; starting to use a new product or service, or changing how a current one is used; and significant changes to the information security controls and procedures. For each trigger the organisation decides whether a review is warranted and records the decision either way.',N'Review the approach when the ground shifts, rather than waiting for the next scheduled cycle.',N'change-triggered review, regulatory change, significant incident, new business, new product or service, control change',N'5.35 Guidance – in addition to periodic reviews, consider conducting independent reviews when (a)–(e)',N'explicitly unique to ISO 27001'),
  (122,N'PR-122',N'Review reporting and corrective action',N'Report the results of each independent review to the management who initiated it and, where appropriate, to top management, and keep the records. The review assesses opportunities for improvement and the need for changes to the approach to information security, including the information security policy, topic-specific policies and other controls. Where a review finds the approach or its implementation inadequate — for example documented objectives and requirements are not met, or are not consistent with the direction set in the policies — management initiates corrective actions, which are tracked to closure and verified.',N'Make sure review findings reach the people who can act, and that they act.',N'review report, top management reporting, corrective action, improvement opportunities, findings tracking, records of reviews',N'5.35 Guidance – results reported to the management who initiated the reviews and, if appropriate, to top management; records maintained; reviews assess opportunities for improvement and the need for changes; management initiates corrective actions where the approach is inadequate',NULL),
  (123,N'PR-123',N'Compliance review method definition',N'Managers and service, product or information owners identify how they will review that the information security requirements defined in the information security policy, topic-specific policies, rules, standards and other applicable regulations are met within their area of responsibility. For each area the review method is recorded — what is checked, against which requirements, on what frequency, using what evidence and by whom — and automatic measurement and reporting tools are considered so that regular review is efficient rather than a manual exercise nobody can sustain.',N'Have each owner decide, in advance, how they will know whether their area actually complies.',N'compliance review method, self-assessment, control checks, automated measurement, reporting tools, owner responsibility',N'5.36 Guidance – managers and service, product or information owners identify how to review that requirements are met; automatic measurement and reporting tools considered for efficient regular review',N'Rewrite (rewrite as Define compliance review methodology)'),
  (124,N'PR-124',N'Regular compliance review',N'Review compliance with the information security policy, topic-specific policies, rules and standards regularly, within each area of responsibility, using the method defined for it. The review establishes whether the requirements are met, records the result including instances of non-compliance, and is repeated on the frequency set for the area, with the results made available to management.',N'Check regularly, and on the record, whether the rules are being followed.',N'compliance review, periodic check, non-compliance identification, first-line review, control self-assessment',N'5.36 Control – compliance with the policy, topic-specific policies, rules and standards regularly reviewed; Guidance – results recorded',NULL),
  (125,N'PR-125',N'Non-compliance correction',N'Act on each non-compliance found. The manager or owner identifies the causes, evaluates whether corrective action is needed to achieve compliance, implements the appropriate corrective actions, and then reviews those actions to verify their effectiveness and to identify any remaining deficiencies or weaknesses. Corrective actions are completed in a time frame appropriate to the risk, and where one is not completed before the next scheduled review, its progress is addressed at that review.',N'Turn a finding into a fix, and check the fix worked.',N'non-compliance, root cause, corrective action, effectiveness verification, timeliness by risk, overdue actions',N'5.36 Guidance – if non-compliance is found, managers should (a) identify causes, (b) evaluate the need for corrective actions, (c) implement them, (d) review them to verify effectiveness and identify deficiencies; corrective actions completed in a timely manner appropriate to the risk; progress addressed at the next scheduled review',N'Rewrite (rewrite as Correct and track non-compliance findings)'),
  (126,N'PR-126',N'Compliance records and reporting',N'Record the results of compliance reviews and the corrective actions taken, and maintain those records. Managers and owners report their results to management, and to the persons carrying out an independent review when one takes place in their area of responsibility, so that independent reviewers can see what has already been found and done.',N'Keep the evidence, and put it in front of those who need it.',N'compliance records, review results, reporting to management, input to independent review, records maintained',N'5.36 Guidance – results of reviews and corrective actions recorded and the records maintained; managers report the results to the persons carrying out independent reviews when one takes place in their area',N'explicitly unique to ISO 27001'),
  (127,N'PR-127',N'Operating procedure identification and authoring',N'Prepare documented operating procedures for the organisation''s operational activities associated with information security, and make them available to the personnel who need them. A procedure is prepared when the activity needs to be performed in the same way by many people, when it is performed rarely and is likely to have been forgotten by the time it is next needed, when it is new and presents a risk if performed incorrectly, and before the activity is handed over to new personnel. Each procedure specifies the responsible individuals; the secure installation and configuration of the systems involved; the processing and handling of information, automated and manual; backup and resilience; scheduling requirements, including interdependencies with other systems; instructions for handling errors and other exceptional conditions during job execution; support and escalation contacts, including external support contacts for unexpected operational or technical difficulties; storage media handling instructions; system restart and recovery procedures for use after a failure; the management of audit trail, system log and video monitoring information; monitoring procedures such as capacity, performance and security; and maintenance instructions.',N'Make sure the activities that keep information processing running securely are written down, complete and to hand.',N'operating procedures, runbooks, standard operating procedure, procedure content, escalation contacts, restart and recovery, handover',N'5.37 Control; Guidance – procedures prepared for operational activities (a)–(d); procedures specify (a)–(l); made available to personnel who need them',NULL),
  (128,N'PR-128',N'Operating procedure control and currency',N'Keep operating procedures current and under control. Procedures are reviewed and updated when needed — after a change to the system or activity, after an incident or error that the procedure did not handle, and on a periodic cycle — and every change to a documented operating procedure is authorised before it takes effect. Procedures are version controlled, and the version available to operators is the current authorised one.',N'Prevent operators from working to an out-of-date or unauthorised procedure.',N'procedure review, authorised change, version control, currency, operator access to current version',N'5.37 Guidance – documented operating procedures reviewed and updated when needed; changes to documented operating procedures authorised',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (129,N'PR-129',N'Consistent system management',N'Manage information systems consistently, using the same procedures, tools and utilities wherever it is technically feasible, so that the same activity is performed the same way across platforms and teams. Where consistency is not technically feasible, the divergence and its reason are recorded, and the alternative procedure, tool or utility is authorised on the same basis as any other procedure.',N'Keep one way of doing each operational task, so it is done the same way everywhere.',N'consistent management, common tooling, standard utilities, divergence recorded, platform differences',N'5.37 Guidance – where technically feasible, information systems should be managed consistently, using the same procedures, tools and utilities',N'Rewrite(rewrite as "Standardized IT administration enforcement." Reframes the vague title to mean enforcing standard operational procedures across IT infrastructure.)'),
  (130,N'PR-130',N'Screening framework and criteria',N'Define the procedures for background verification of candidates to become personnel, setting the criteria and limitations for verification reviews — who is eligible to screen people, how, when and why reviews are carried out — with the level of screening proportional to the business requirements, the classification of the information to be accessed and the perceived risks. The framework covers full-time, part-time and temporary staff and, for individuals contracted through suppliers of services, places the screening requirements in the contractual agreements with those suppliers. It defines the checks applied at each level, the re-verification cycle by criticality of role, and the mitigating controls available where verification cannot be completed in time.',N'Decide in advance who is screened, how deeply, by whom and how often.',N'screening framework, verification criteria, proportionality, levels of screening, eligibility to screen, contractor screening, re-verification cycle',N'6.1 Control – proportional to business requirements, classification of information and perceived risks; Guidance – screening for all personnel including full-time, part-time and temporary; supplier contractual agreements; procedures define criteria and limitations; repeated periodically depending on criticality',NULL),
  (131,N'PR-131',N'Candidate background verification',N'Carry out background verification on candidates before they join, taking into account applicable laws, regulations and ethics, and all relevant privacy, personally identifiable information protection and employment legislation. Where permitted, verification includes satisfactory business and personal references, verification of the curriculum vitae for completeness and accuracy, confirmation of claimed academic and professional qualifications, and independent identity verification against a passport or other acceptable document issued by an appropriate authority; for candidates taking on a critical role, more detailed verification such as a credit review or review of criminal records. Information on candidates is collected and handled under the legislation of the relevant jurisdiction, and candidates are informed beforehand about the screening activities where the law requires it.',N'Confirm that a candidate is who and what they claim to be, within the law.',N'background check, references, CV verification, qualification check, identity verification, criminal record check, credit check, candidate notice',N'6.1 Control – checks carried out prior to joining, taking into consideration applicable laws, regulations and ethics; Guidance – information collected and handled under applicable legislation; candidates informed beforehand where legally required; verification includes (a)–(e)',NULL),
  (132,N'PR-132',N'Enhanced verification for sensitive and security roles',N'Apply deeper verification where the role warrants it. Where a job, on initial appointment or on promotion, involves access to information processing facilities and in particular the handling of confidential information such as financial, personal or health care information, further and more detailed verification is considered and applied. Where an individual is hired for a specific information security role, the organisation satisfies itself that the candidate has the necessary competence to perform the role and can be trusted to take it on, especially where the role is critical.',N'Look harder before trusting someone with confidential information or a security role.',N'enhanced screening, confidential information roles, promotion, security role, competence, trustworthiness, critical role',N'6.1 Guidance – for a specific information security role, make sure the candidate (a) has the necessary competence and (b) can be trusted, especially for critical roles; where a job involves access to information processing facilities and handling of confidential information, consider further, more detailed verifications',NULL),
  (133,N'PR-133',N'Screening exceptions and ongoing suitability',N'Manage the cases where screening is incomplete, and confirm suitability over time. Where verification cannot be completed in a timely manner, mitigating controls are implemented until the review is finished — delayed onboarding, delayed deployment of corporate assets, onboarding with reduced access, or termination of employment — chosen according to the risk and recorded. Verification checks are repeated periodically to confirm the ongoing suitability of personnel, at a frequency depending on the criticality of the person''s role, and an adverse result at any time is assessed and acted on.',N'Never let an unfinished or stale check pass unnoticed.',N'incomplete screening, mitigating controls, reduced access, delayed onboarding, re-screening, ongoing suitability, adverse result',N'6.1 Guidance – where verification cannot be completed in a timely manner, mitigating controls implemented until finished (a)–(d); verification checks repeated periodically to confirm ongoing suitability depending on the criticality of the role',NULL),
  (134,N'PR-134',N'Employment security terms',N'State the personnel''s and the organisation''s responsibilities for information security in the employment contractual agreements. The contractual obligations take the information security policy and relevant topic-specific policies into account and, in addition, clarify and state: the confidentiality or non-disclosure agreement that personnel given access to confidential information sign before being given access to information and other associated assets; legal responsibilities and rights, for example regarding copyright law and data protection legislation; responsibilities for the classification of information and for the management of the organisation''s information and other associated assets, information processing facilities and information services that the person handles; responsibilities for handling information received from interested parties; and the actions to be taken if personnel disregard the organisation''s security requirements. The terms are appropriate to the nature and extent of the access the person will have, and a code of conduct may be used to state responsibilities on confidentiality, protection of personal information, ethics, appropriate use and the reputable practices the organisation expects.',N'Put each person''s security responsibilities, and the organisation''s, into the agreement that binds them.',N'employment contract, terms and conditions, security responsibilities, code of conduct, NDA, legal rights and duties, disregard of requirements',N'6.2 Control; Guidance – contractual obligations take the ISP and topic-specific policies into account and clarify (a)–(e); terms appropriate to the nature and extent of access; Other information – code of conduct',NULL),
  (135,N'PR-135',N'Pre-employment communication and agreement',N'Communicate the information security roles and responsibilities to candidates during the pre-employment process, and make sure personnel agree to the terms and conditions concerning information security before or on joining. Agreement is recorded, and where the individual is supplied through an external party, that party may be required to enter into the contractual agreements on behalf of the contracted individual. Where the organisation is not a legal entity and has no employees, an equivalent agreement is used.',N'Make sure people know and accept their security responsibilities before they start, not after.',N'pre-employment communication, offer stage, agreement to terms, signed acceptance, supplier personnel, equivalent agreement',N'6.2 Guidance – information security roles and responsibilities communicated to candidates during the pre-employment process; the organisation should ensure personnel agree to terms and conditions concerning information security; Other information – external party can contract on behalf of the individual; equivalent arrangements where there is no legal entity',N'merge with PR-134'),
  (136,N'PR-136',N'Employment terms currency and post-employment duties',N'Keep the security terms current and make the right duties outlast the employment. The terms and conditions concerning information security are reviewed when laws, regulations, the information security policy or topic-specific policies change, and revised terms are agreed with existing personnel where the change is material. Where appropriate, the responsibilities contained in the terms and conditions continue for a defined period after the end of the employment, and that period is stated in the agreement.',N'Keep the contractual security terms in step with the rules, and keep the ones that must survive departure.',N'terms review, regulatory change, revised terms, re-agreement, post-employment duties, survival period',N'6.2 Guidance – terms and conditions concerning information security reviewed when laws, regulations, the ISP or topic-specific policies change; where appropriate, responsibilities continue for a defined period after the end of employment',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (137,N'PR-137',N'Awareness, education and training programme',N'Establish an information security awareness, education and training programme in line with the information security policy, topic-specific policies and relevant procedures, taking into consideration the information the organisation has to protect and the security controls implemented to protect it. The programme is planned around the roles of personnel, including internal and external personnel such as external consultants and supplier personnel; its activities are scheduled over time, preferably regularly, so that they are repeated and cover new personnel; and it is built on lessons learnt from information security incidents. It uses a range of awareness-raising activities through appropriate physical or virtual channels — campaigns, booklets, posters, newsletters, websites, information sessions, briefings, e-learning modules and e-mails — and explains not only what and how, but why, so that people understand the aim of information security and the effect, positive and negative, of their own behaviour. It may be run as part of, or with, other activities such as general information management, ICT, security, privacy or safety training.',N'Have a planned, repeating programme that reaches everyone who handles the organisation''s information.',N'awareness programme, education and training plan, channels, campaigns, e-learning, role-based planning, external personnel, lessons learnt, the why',N'6.3 Control; Guidance – General: programme established in line with the policies and procedures; Awareness: planned around roles including external personnel, scheduled and repeated, built on lessons learnt, delivered through varied channels; Other information – the why, and combination with other training',NULL),
  (138,N'PR-138',N'Awareness content coverage',N'Cover the general aspects that awareness must reach: management''s commitment to information security throughout the organisation; familiarity with and the need to comply with applicable information security rules and obligations, taking into account the information security policy and topic-specific policies, standards, laws, statutes, regulations, contracts and agreements; personal accountability for one''s own actions and inactions, and general responsibilities towards securing or protecting information belonging to the organisation and to interested parties; basic information security procedures such as reporting an information security event, and baseline controls such as password security; and the contact points and resources for further information, advice and awareness material.',N'Make sure the awareness content says what the standard requires it to say.',N'awareness content, management commitment, compliance obligations, personal accountability, event reporting, password security, contact points',N'6.3 Guidance – Awareness: information security awareness should cover general aspects (a)–(e)',NULL),
  (139,N'PR-139',N'Role-based education and training',N'Identify, prepare and implement an appropriate training plan for technical teams whose roles require specific skill sets and expertise, so that they have the skills for configuring and maintaining the required security level for devices, systems, applications and services; where skills are missing, the organisation acts to acquire them, through training, mentoring, staff rotation, recruitment of already skilled people or engagement of consultants. The education and training programme considers different forms — lectures, self-study, mentoring by expert staff or consultants, on-the-job training, rotation — and different means of delivery, classroom-based, distance, web-based and self-paced. Technical personnel keep their knowledge up to date through newsletters, magazines, conferences and events aimed at technical and professional improvement.',N'Give the people who build and run the controls the skills the controls actually need.',N'technical training plan, skills gap, mentoring, on-the-job training, rotation, delivery methods, keeping knowledge current, conferences',N'6.3 Guidance – Education and training: training plan for technical teams; skills for configuring and maintaining the required security level; acquire missing skills; different forms and means of delivery; technical personnel keep knowledge up to date',NULL),
  (140,N'PR-140',N'Awareness delivery and effectiveness',N'Deliver the programme periodically, including initial awareness, education and training for new personnel and for those who transfer to new positions or roles with substantially different information security requirements, and assess personnel''s understanding at the end of an awareness, education or training activity to test knowledge transfer and the effectiveness of the programme. Completion is tracked against the population in scope, non-completion is followed up, and the assessment results and other measures are used to improve the programme.',N'Check that the message landed, and fix the programme where it did not.',N'initial awareness, joiners and movers, completion tracking, understanding assessed, knowledge transfer, programme effectiveness, improvement',N'6.3 Control – regular updates as relevant for the job function; Guidance – General: awareness, education and training take place periodically; initial activity for new personnel and those who transfer to roles with substantially different requirements; understanding assessed at the end of an activity to test knowledge transfer and programme effectiveness',N'merge with PR-138'),
  (141,N'PR-141',N'Disciplinary process for security violations',N'Formalise a disciplinary process for taking action against personnel and other relevant interested parties who have committed an information security policy violation, and communicate it so that people understand the consequences of violation and are deterred from it. The process provides for a graduated response, taking into consideration the nature of the breach — who, what, when and how — its gravity and consequences, whether the offence was intentional or unintentional, whether it is a first or a repeated offence, and whether the violator was properly trained. It takes account of relevant legal, statutory, regulatory, contractual and business requirements, and provides for immediate action where a violation is deliberate. Equivalent arrangements apply to other relevant interested parties, such as contractors and supplier personnel, through their agreements.',N'Have one fair, graduated and known response to security policy violations.',N'disciplinary process, graduated response, intentional or accidental, repeat offence, deterrence, immediate action, interested parties',N'6.4 Control; Guidance – graduated response taking into consideration (a)–(d); legal, statutory, regulatory, contractual and business requirements; used as a deterrent; deliberate violations can require immediate actions',NULL),
  (142,N'PR-142',N'Violation verification before disciplinary action',N'Verify that an information security policy violation has occurred before the disciplinary process is initiated. The verification establishes the facts on the basis of evidence gathered and preserved under the evidence obligations, identifies who was involved and what occurred, and is recorded; where the facts are not established, the matter is closed without disciplinary action and any underlying control weakness is dealt with through the incident and improvement obligations.',N'Never start a disciplinary process on suspicion alone.',N'verification before action, evidence, facts established, false accusation, closure without action, due process',N'6.4 Guidance – the disciplinary process should not be initiated without prior verification that an information security policy violation has occurred (see 5.28)',NULL),
  (143,N'PR-143',N'Disciplinary case handling and confidentiality',N'Handle each case so that the response is proportionate and the person''s identity is protected. The response takes account of the graduated factors and of the applicable legal, statutory, regulatory, contractual and business requirements, and is decided by the authority the process designates. Where possible, the identity of individuals subject to disciplinary action is protected in line with applicable requirements, case information is restricted to those who need it, and records are held confidentially.',N'Reach a proportionate outcome without exposing the person to the whole organisation.',N'case handling, proportionality, decision authority, identity protection, confidentiality of case records, need to know',N'6.4 Guidance – the response should take into consideration relevant legal, statutory, regulatory, contractual and business requirements; Other information – where possible, the identity of individuals subject to disciplinary action should be protected in line with applicable requirements',NULL),
  (144,N'PR-144',N'Deterrence and positive recognition',N'Use the process to change behaviour, in both directions. Personnel and other relevant interested parties are made aware that a disciplinary process exists and what the consequences of violating the information security policy, topic-specific policies and procedures are, so that it acts as a deterrent; and where individuals demonstrate excellent behaviour with regard to information security, they may be recognised or rewarded to promote information security and encourage good behaviour.',N'Make the consequences known, and make good behaviour worth showing.',N'deterrence, consequences communicated, awareness of sanctions, recognition, reward, positive reinforcement',N'6.4 Purpose – personnel understand the consequences of violation; Guidance – the disciplinary process should also be used as a deterrent; Other information – individuals demonstrating excellent behaviour can be rewarded',N'Rewrite');
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (145,N'PR-145',N'Post-employment responsibilities definition',N'Define, in the process for managing termination or change of employment, which information security responsibilities and duties remain valid after the termination or change. These can include confidentiality of information, intellectual property and other knowledge obtained, and the responsibilities contained within any confidentiality agreement. The responsibilities and duties still valid after termination are contained in the individual''s terms and conditions of employment, contract or agreement, and other contracts or agreements that continue for a defined period after the end of the employment can also contain information security responsibilities. The same definitions apply to external personnel supplied through a supplier, through the contract between the organisation and that external party.',N'Decide which duties survive a departure or a move, and put them where they can be enforced.',N'post-employment duties, surviving responsibilities, confidentiality, intellectual property, knowledge obtained, contracts, external personnel',N'6.5 Control – responsibilities and duties that remain valid after termination or change defined; Guidance – the process defines which responsibilities remain valid; contained in the terms and conditions, contract or agreement; other continuing contracts can also contain them; applies to external personnel',NULL),
  (146,N'PR-146',N'Termination and change process execution',N'Run termination and change of employment through one process, treating a change of responsibility or employment as the termination of the current responsibility or employment combined with the initiation of the new one. The process covers employees and external personnel, is triggered whenever personnel leave, a contract ends or a job changes within the organisation, and brings together the security steps that belong to it — identifying and transferring the security roles held, recovering assets and access, and confirming the duties that continue. The human resources function is generally responsible for the overall process and works with the supervising manager of the person transitioning; for personnel provided through an external party, the process is undertaken by that party in accordance with its contract.',N'Treat every departure and every internal move as one controlled security event.',N'termination process, change of employment, mover as leaver plus joiner, HR ownership, supervising manager, external personnel, one process',N'6.5 Guidance – changes of responsibility or employment managed as the termination of the current combined with the initiation of the new; the process applied to external personnel on termination of personnel, contract or job, or on a change of job; Other information – HR generally responsible, working with the supervising manager; for personnel provided through an external party, the process is undertaken by that party',NULL),
  (147,N'PR-147',N'Communication of departures and changes',N'Communicate the change and the consequent operating procedures to the people who need to know. When a person leaves or changes role, personnel, other interested parties and relevant contact persons — including customers and suppliers where the person was their contact — are informed of the change and of any new contact or procedure that applies, so that requests are not still being directed to someone who has left or moved, and so that no one continues to act on the person''s authority.',N'Make sure the organisation and its counterparties know who is no longer the person to ask.',N'change communication, contact person update, customers and suppliers informed, successor announced, operating procedure change',N'6.5 Guidance – a process should be established for the communication of the changes and of operating procedures to personnel, other interested parties and relevant contact persons, for example customers and suppliers',N'merge with PR-146'),
  (148,N'PR-148',N'Confidentiality agreement terms',N'Identify and document the confidentiality or non-disclosure agreements the organisation needs to protect its information, using legally enforceable terms. The terms are determined from the organisation''s information security requirements, taking into consideration the type of information that will be handled, its classification level, its use and the permissible access by the other party, and the following elements are considered: a definition of the information to be protected; the expected duration of the agreement, including where confidentiality must be maintained indefinitely or until the information becomes publicly available; the required actions when the agreement is terminated; the responsibilities and actions of signatories to avoid unauthorised disclosure; the ownership of information, trade secrets and intellectual property and how it relates to the protection of confidential information; the permitted use of the information and the signatory''s rights to use it; the right to audit and monitor activities involving confidential information in highly sensitive circumstances; the process for notification and reporting of unauthorised disclosure or leakage; the terms for information to be returned or destroyed at termination; and the expected actions in the case of non-compliance. Compliance with confidentiality and non-disclosure agreements for the jurisdiction to which they apply is taken into consideration.',N'Have agreement terms that actually protect the information and would hold up where they are used.',N'NDA terms, confidentiality agreement, definition of confidential information, duration, permitted use, return or destruction, audit rights, jurisdiction',N'6.6 Control; Guidance – legally enforceable terms; terms determined by type of information, classification, use and permissible access; elements (a)–(j); compliance with the jurisdiction to which they apply',NULL),
  (149,N'PR-149',N'Confidentiality agreement execution',N'Have confidentiality or non-disclosure agreements signed by personnel and other relevant interested parties before they are given access to confidential information. Which agreement applies is decided by the type of information, its classification and the access the party will have; personnel sign as part of their terms and conditions or as a separate agreement, and external parties — suppliers, consultants, partners, prospective clients, visitors to sensitive areas and others — sign before information is disclosed to them. Executed agreements are recorded so that the organisation knows who is bound, to what and until when.',N'Get the agreement signed before the information moves, and know who is bound.',N'NDA signed before access, personnel, external parties, mutual NDA, register of agreements, prospective clients, visitors',N'6.6 Control – signed by personnel and other relevant interested parties; Guidance – applicable to interested parties and personnel; terms determined by the permissible access by the other party',NULL),
  (150,N'PR-150',N'Confidentiality agreement review and enforcement',N'Review the requirements for confidentiality and non-disclosure agreements periodically and when changes occur that influence those requirements, updating the standard terms and, where the change is material, the agreements themselves. Where an unauthorised disclosure or leakage of confidential information occurs or is reported, the notification and reporting process in the agreement is followed and the actions the agreement provides for non-compliance are considered and taken, with legal advice where appropriate.',N'Keep the agreements current, and use them when they are broken.',N'NDA review, requirements change, updated terms, breach of confidentiality, notification, enforcement, legal advice',N'6.6 Control – regularly reviewed; Guidance – requirements reviewed periodically and when changes occur that influence them; (h) process for notification and reporting of unauthorised disclosure or leakage; (j) expected actions in the case of non-compliance',N'merge with PR-149'),
  (151,N'PR-151',N'Remote working policy',N'Issue a topic-specific policy on remote working that defines the relevant conditions and restrictions, covering every form of working from a location outside the organisation''s premises where information is accessed in hardcopy or electronically — teleworking, telecommuting, flexible workplace, virtual work environments and remote maintenance. Where applicable the policy considers: the physical security of the remote working site and its local environment, including the different jurisdictions where personnel are located; rules and security mechanisms for the remote physical environment, such as lockable filing cabinets, secure transportation between locations, and rules for remote access, clear desk, printing, disposal and event reporting; the expected physical remote working environments; the communications security requirements, taking account of the need for remote access, the sensitivity of the information passed over the link and the sensitivity of the systems and applications; the use of remote access such as virtual desktop that supports processing and storage on privately owned equipment; the threat of unauthorised access by other persons at the remote site, such as family and friends, and by others in public places; the use of home and public networks and restrictions on wireless network configuration; the use of firewalls and protection against malware; secure mechanisms for deploying and initialising systems remotely; and secure authentication and enablement of access privileges, taking into account the vulnerability of single-factor authentication for remote access.',N'Set out where remote working is allowed, on what terms and with what protections.',N'remote working policy, teleworking, home working, remote maintenance, jurisdictions, home and public networks, BYOD, virtual desktop, remote access',N'6.7 Control; Guidance – topic-specific policy defining conditions and restrictions, considering (a)–(k); remote working includes teleworking, telecommuting, flexible workplace, virtual work environments and remote maintenance',N'explicit ISO 27001 control'),
  (152,N'PR-152',N'Remote working authorisation and equipment',N'Authorise remote working arrangements individually against the policy, and equip them properly. Each arrangement defines the work permitted, the classification of information that may be held remotely and the internal systems and services the remote worker is authorised to access. Suitable equipment and storage furniture are provided for the activity where the use of privately owned equipment not under the organisation''s control is not allowed; suitable communication equipment is provided, with screen locks and inactivity timers, device location tracking where used, and remote wipe capability; and hardware and software support and maintenance, insurance and backup and continuity arrangements are provided for.',N'Say what each remote worker may do, and give them the means to do it safely.',N'remote working authorisation, permitted work, classification allowed, organisation equipment, screen lock, inactivity timer, remote wipe, insurance, support',N'6.7 Guidance – measures include (a) provision of suitable equipment and storage furniture, (b) definition of the work permitted, classification of information and systems authorised, (d) suitable communication equipment including screen locks, inactivity timers, location tracking and remote wipe, (g) hardware and software support and maintenance, (h) insurance, (i) backup and business continuity',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (153,N'PR-153',N'Remote working environment protection',N'Protect the information in the remote environment itself. Remote workers follow the rules for the physical environment — securing hardcopy in lockable storage, clear desk and screen, secure transportation between locations, and controlled printing and disposal — and the rules on access by family, visitors and others at the site or in public places. Technical protections are applied to the remote connection and device: secure remote access with multi-factor authentication, encryption of the link and of information at rest, firewall and malware protection on the device, restrictions on the use of home and public networks and on wireless configuration, and secure mechanisms for deploying and initialising systems remotely.',N'Make the remote setting as protected as the office, technically and physically.',N'clear desk, lockable storage, shoulder surfing, family and visitors, public places, VPN, multi-factor authentication, encryption, home wifi, malware protection',N'6.7 Guidance – (a)–(k) of the matters considered, in particular physical security of the site, rules for the remote physical environment, threats from other persons at the site and in public places, home and public networks, firewalls and malware protection, secure deployment and initialisation, and secure authentication; measures (e) physical security, (f) rules on family and visitor access',N'merge with PR-153'),
  (154,N'PR-154',N'Remote working training, monitoring and termination',N'Support and close out remote working properly. Training is provided for those working remotely and for those who support them, covering how to conduct business securely while working remotely; audit and security monitoring extend to remote working within the limits the acceptable use policy discloses; and when a remote working arrangement is terminated, the authority and access rights granted for it are revoked and the equipment is returned.',N'Train remote workers, keep sight of the arrangement, and close it cleanly.',N'remote working training, support staff training, monitoring, audit, termination of arrangement, revocation, equipment return',N'6.7 Guidance – measures include (c) provision of training for those working remotely and those providing support, (j) audit and security monitoring, (k) revocation of authority and access rights and return of equipment when remote working activities are terminated',NULL),
  (155,N'PR-155',N'Event reporting responsibility and awareness',N'Make all personnel and users aware of their responsibility to report information security events as quickly as possible, in order to prevent or minimise the effect of information security incidents, and aware of the procedure for reporting and the point of contact to which events are reported. Awareness covers what counts as an information security event — incidents, breaches and vulnerabilities — and the situations to report, including ineffective security controls, breaches of confidentiality, integrity or availability expectations, human errors, non-compliance with the information security policy, topic-specific policies or applicable standards, breaches of physical security measures, system changes that have not gone through the change management process, malfunctions or other anomalous behaviour of software or hardware, access violations, vulnerabilities and suspected malware infection.',N'Make sure everyone knows what to report, to whom, and that reporting quickly matters.',N'reporting responsibility, what to report, situations, point of contact, awareness, incidents breaches and vulnerabilities, prompt reporting',N'6.8 Guidance – all personnel and users made aware of their responsibility to report as quickly as possible, of the procedure and of the point of contact; events include incidents, breaches and vulnerabilities; situations (a)–(j)',NULL),
  (156,N'PR-156',N'Accessible reporting mechanism',N'Provide a mechanism for personnel to report observed or suspected information security events through appropriate channels in a timely manner, made as easy, accessible and available as possible — reachable by everyone who may need it, including people working remotely, in branches or outside office hours, and by users who are not employees. The mechanism is publicised alongside the point of contact, and reporting is possible even when the person''s usual systems are unavailable or suspect.',N'Make reporting the easiest thing a person can do when something looks wrong.',N'reporting mechanism, easy and accessible, always available, out of hours, remote workers, alternative channel, point of contact publicised',N'6.8 Control – provide a mechanism for personnel to report observed or suspected events through appropriate channels in a timely manner; Guidance – the reporting mechanism should be as easy, accessible and available as possible',NULL),
  (157,N'PR-157',N'Reporting without investigation by the reporter',N'Advise personnel and users not to attempt to prove suspected information security vulnerabilities. Testing vulnerabilities can be interpreted as potential misuse of the system, can damage the information system or service, can corrupt or obscure digital evidence, and can ultimately result in legal liability for the individual performing the testing. Personnel report what they observe or suspect and leave verification to those authorised to perform it.',N'Keep well-meaning people from turning a report into an incident.',N'do not test vulnerabilities, no self-investigation, misuse, evidence corruption, legal liability, report and stop',N'6.8 Guidance – personnel and users should be advised not to attempt to prove suspected information security vulnerabilities; testing can be interpreted as potential misuse, can cause damage, can corrupt or obscure digital evidence and can result in legal liability',N'Rewrite (rewrite as "Non-punitive incident reporting procedures." Simplifies the term to reflect standard whistleblower/reporting safeguards)'),
  (158,N'PR-158',N'Security perimeter definition',N'Define security perimeters and use them to protect areas that contain information and other associated assets. The siting and strength of each perimeter is set in accordance with the information security requirements of the assets within it, so that a data centre, a cash-handling area and a general office are not protected to the same standard. Physical protection is achieved by creating one or more physical barriers around the premises and information processing facilities; a secure area can be a lockable office or several rooms surrounded by a continuous internal physical security barrier, and additional barriers and perimeters are used to control physical access between areas with different security requirements inside a perimeter.',N'Decide where the boundaries are and how strong each one needs to be.',N'security perimeter, siting and strength, barriers, secure area, internal perimeter, layered protection, areas of differing sensitivity',N'7.1 Control; Guidance (a) defining security perimeters and the siting and strength of each in accordance with the information security requirements of the assets within; Other information – one or more physical barriers; secure area; additional barriers between areas with different requirements',NULL),
  (159,N'PR-159',N'Perimeter physical soundness',N'Keep the perimeters of buildings and sites containing information processing facilities physically sound, with no gaps and no areas where a break-in can easily occur. Exterior roofs, walls, ceilings and flooring are of solid construction; all external doors are suitably protected against unauthorised access with control mechanisms such as bars, alarms and locks; doors and windows are locked when unattended; external protection is considered for windows, particularly at ground level; and ventilation points are considered.',N'Leave no easy way in through the fabric of the building.',N'physical soundness, no gaps, solid construction, external doors, locks and bars, windows locked, ground floor, ventilation points',N'7.1 Guidance (b) physically sound perimeters for a building or site containing information processing facilities; solid construction; external doors protected; doors and windows locked when unattended; external protection for windows; ventilation points',NULL),
  (160,N'PR-160',N'Fire door and perimeter integrity assurance',N'Alarm, monitor and test all fire doors on a security perimeter, in conjunction with the walls, to establish the required level of resistance in accordance with suitable standards, and make sure they operate in a failsafe manner. The condition of the perimeter as a whole is inspected on a cycle, so that damage, propped doors, failed locks, defeated alarms and new openings are found and corrected rather than discovered by an intruder.',N'Prove the perimeter still holds, especially where fire safety and security meet.',N'fire doors, alarmed and monitored, resistance testing, failsafe, perimeter inspection, propped doors, defects corrected',N'7.1 Guidance (c) alarming, monitoring and testing all fire doors on a security perimeter in conjunction with the walls to establish the required level of resistance in accordance with suitable standards; they should operate in a failsafe manner',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (161,N'PR-161',N'Perimeter strengthening under increased threat',N'Have physical security measures that can be strengthened during increased threat situations. The measures available at each perimeter — additional guarding, closing secondary entrances, tightened access approval, increased patrols and monitoring, and restrictions on visitors and deliveries — are decided in advance, with who may invoke them and on what trigger, so that the response to a heightened threat is a prepared step rather than an improvisation.',N'Know in advance how to tighten a perimeter when the threat rises.',N'heightened threat, escalation of physical measures, additional guarding, entrance closure, patrols, invocation authority, prepared response',N'7.1 Other information – the organisation should consider having physical security measures that can be strengthened during increased threat situations',N'explicit ISO 27001 control'),
  (162,N'PR-162',N'Physical access rights management',N'Restrict access to sites and buildings to authorised personnel only, and manage physical access rights through the same discipline as logical ones — provision, periodic review, update and revocation of authorisations. Access to areas where information is processed or stored is controlled by a defined process and technical mechanisms; authentication mechanisms include access cards, biometrics or two-factor authentication such as a card and a secret PIN, and double security doors are considered for sensitive areas. Supplier personnel are granted restricted access to secure areas or information processing facilities only when required, and that access is authorised and monitored.',N'Let only the people who should be there in, and keep their rights current.',N'physical access rights, authorised personnel, provisioning and revocation, periodic review, access cards, biometrics, two-factor, mantrap, supplier access',N'7.2 Guidance – General (a) restricting access to authorised personnel, with provision, periodic review, update and revocation of authorisations; (c) process and technical mechanisms for managing access to areas where information is processed or stored, authentication mechanisms, double security doors for sensitive areas; (g) supplier personnel granted restricted access only when required, authorised and monitored',NULL),
  (163,N'PR-163',N'Entry point control and identification',N'Control every way in. Access points such as delivery and loading areas, and other points where unauthorised persons can enter the premises, are controlled and, where possible, isolated from information processing facilities; other entry points such as emergency exits are secured against unauthorised access; and a reception area monitored by personnel, or another means of controlling physical access to the site or building, is provided. All personnel and interested parties wear some form of visible identification, with easily distinguishable badges to tell permanent employees, suppliers and visitors apart, and are required to notify security personnel immediately if they encounter an unescorted visitor or anyone not wearing visible identification. Personal belongings may be inspected on entry and exit where local legislation permits, and special attention is given to physical access security in buildings holding assets for multiple organisations. Physical security measures are designed so that they can be strengthened when the likelihood of physical incidents increases.',N'Make every entry point controlled and every person visibly identifiable.',N'access points, loading bay isolation, emergency exits, reception, visible identification, badges, challenge unescorted visitors, bag inspection, shared buildings',N'7.2 Guidance – General: access points controlled and isolated where possible; (d) reception area monitored by personnel; (e) inspecting personal belongings on entry and exit; (f) visible identification and immediate notification of unescorted visitors; (h) special attention in multi-tenant buildings; (i) measures that can be strengthened; (j) securing emergency exits',NULL),
  (164,N'PR-164',N'Physical access logging and key management',N'Keep an auditable record of who went where, and control the means of entry. A physical logbook or electronic audit trail of all access is securely maintained and monitored, and the logs and any sensitive authentication information are protected. A key management process manages physical keys and authentication information such as lock codes and combination locks for offices, rooms and facilities including key cabinets, with a logbook or annual key audit, and access to physical keys and authentication information is controlled.',N'Know who entered, and know where every key and code is.',N'access logs, audit trail, log protection, key management, key register, lock codes, combination locks, key cabinet, annual key audit',N'7.2 Guidance – General (b) securely maintaining and monitoring a physical logbook or electronic audit trail of all access and protecting all logs and sensitive authentication information; (k) key management process for physical keys or authentication information, log book or annual key audit, and controlled access to keys',NULL),
  (165,N'PR-165',N'Visitor management',N'Manage visitors so that their presence is authorised, known and supervised. The identity of visitors is authenticated by an appropriate means; the date and time of entry and departure are recorded; access is granted only for specific, authorised purposes, with instructions on the security requirements of the area and on emergency procedures; and all visitors are supervised unless an explicit exception is granted.',N'Know who each visitor is, why they are here, and keep them accompanied.',N'visitor identity, visitor log, entry and departure times, authorised purpose, security briefing, emergency procedures, escort, exception',N'7.2 Guidance – Visitors (a) authenticating the identity of visitors, (b) recording date and time of entry and departure, (c) access only for specific authorised purposes with instructions on security requirements and emergency procedures, (d) supervising all visitors unless an explicit exception is granted',NULL),
  (166,N'PR-166',N'Delivery and loading area control',N'Control deliveries so that goods can arrive without people or materials getting where they should not. Access to delivery and loading areas from outside the building is restricted to identified and authorised personnel; the areas are designed so that deliveries can be loaded and unloaded without delivery personnel gaining unauthorised access to other parts of the building; external doors of delivery and loading areas are secured when doors to restricted areas are opened; incoming deliveries are inspected and examined for explosives, chemicals or other hazardous materials before being moved from the area; incoming deliveries are registered in accordance with asset management procedures on entry to the site; incoming and outgoing shipments are physically segregated where possible; and incoming deliveries are inspected for evidence of tampering on the way, with any tampering reported immediately to security personnel.',N'Take deliveries without opening a route into the building.',N'loading bay, delivery access, airlock doors, hazardous materials screening, delivery registration, segregation of shipments, tamper inspection',N'7.2 Guidance – Delivery and loading areas (a)–(g)',NULL),
  (167,N'PR-167',N'Siting of critical facilities',N'Site critical facilities so as to avoid access by the public. Where information processing facilities and other critical facilities are located within a building or campus, their position is chosen so that public routes, public-facing counters, shared lobbies and unsupervised circulation do not pass through or adjoin them, and so that reaching them requires passing the controlled entry points. Siting is decided when a facility is established, relocated or a building is refitted, and reconsidered when the use of the surrounding space changes.',N'Put the critical rooms where the public cannot reach or pass them.',N'siting, critical facilities, public access, location choice, relocation, adjacency, circulation routes',N'7.3 Guidance (a) siting critical facilities to avoid access by the public',NULL),
  (168,N'PR-168',N'Facility discretion and signage',N'Keep buildings unobtrusive and give minimum indication of their purpose where applicable, with no obvious signs, outside or inside the building, identifying the presence of information processing activities. Signage, wayfinding, external branding and building directories are reviewed so that they guide the people who need to be there without advertising to everyone else where the information processing facilities are.',N'Do not signpost the room worth breaking into.',N'unobtrusive building, signage, no obvious signs, wayfinding, external branding, minimum indication of purpose',N'7.3 Guidance (b) where applicable, ensuring buildings are unobtrusive and give minimum indication of their purpose, with no obvious signs outside or inside identifying the presence of information processing activities',N'Rewrite (rewrite as "Facility low-profile discretion and unbranded signage." Clarifies the goal of avoiding attractive-nuisance indicators on buildings)');
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (169,N'PR-169',N'Prevention of visual and audible exposure',N'Configure facilities to prevent confidential information or activities from being visible and audible from the outside, considering electromagnetic shielding as appropriate. Room layout, screen orientation, window treatment, blinds, glazing, partitioning and acoustic treatment are chosen so that what is displayed, written or discussed inside cannot be seen or overheard from outside the area, from adjoining tenancies, or from public space; and where the sensitivity warrants it, shielding against electromagnetic emanation is applied.',N'Keep what is inside from being seen or heard outside.',N'visual exposure, overlooking, screen orientation, blinds and glazing, acoustic treatment, overhearing, electromagnetic shielding, emanation',N'7.3 Guidance (c) configuring facilities to prevent confidential information or activities from being visible and audible from the outside; electromagnetic shielding should also be considered as appropriate',N'explicit ISO 27001 control'),
  (170,N'PR-170',N'Restriction of facility location information',N'Do not make directories, internal telephone books and online accessible maps identifying the locations of confidential information processing facilities readily available to any unauthorised person. Such information is classified and its distribution restricted, including on the organisation''s public website, in tender and marketing material, in building directories and floor plans, and in documents given to suppliers and visitors.',N'Keep the location of sensitive facilities out of documents that circulate freely.',N'directories, floor plans, online maps, internal telephone book, location disclosure, public website, tender documents, restricted distribution',N'7.3 Guidance (d) not making directories, internal telephone books and online accessible maps identifying locations of confidential information processing facilities readily available to any unauthorized person',NULL),
  (171,N'PR-171',N'Physical surveillance and intruder detection',N'Monitor physical premises by surveillance systems, which can include guards, intruder alarms, video monitoring systems such as closed-circuit television and physical security information management software, managed either internally or by a monitoring service provider. Access to buildings that house critical systems is continuously monitored to detect unauthorised access or suspicious behaviour: video monitoring systems view and record access to sensitive areas within and outside the premises; contact, sound or motion detectors are installed according to relevant applicable standards to trigger an intruder alarm — contact detectors where a contact can be made or broken, such as windows, doors and underneath objects, usable as a panic alarm; infra-red motion detectors triggering when an object passes through their field of view; and sensors sensitive to the sound of breaking glass. Those alarms cover all external doors and accessible windows; unoccupied areas are alarmed at all times, and cover is also provided for other areas such as computer and communications rooms.',N'See and detect unauthorised entry, continuously, where it matters most.',N'CCTV, video monitoring, intruder alarm, guards, contact detectors, motion detectors, glass break sensors, continuous monitoring, unoccupied areas',N'7.4 Control; Guidance – monitoring by surveillance systems including guards, intruder alarms, video monitoring and PSIM; continuous monitoring of buildings housing critical systems; (a) video monitoring of sensitive areas; (b) contact, sound or motion detectors per applicable standards; (c) alarms covering all external doors and accessible windows, unoccupied areas alarmed at all times, cover for computer and communications rooms',NULL),
  (172,N'PR-172',N'Monitoring system protection and confidentiality',N'Protect the monitoring capability itself. The design of monitoring systems is kept confidential, because disclosure can facilitate undetected break-ins. Monitoring systems are protected from unauthorised access, so that surveillance information such as video feeds cannot be reached by unauthorised persons and the systems cannot be disabled remotely. The alarm system control panel is placed in an alarmed zone and, for safety alarms, in a place that allows an easy exit route for the person who sets the alarm, and the control panel and the detectors have tamperproof mechanisms.',N'Keep the watching system out of reach and out of sight of those it watches for.',N'monitoring design confidential, protect video feeds, remote disablement, control panel siting, alarmed zone, exit route, tamperproof, PSIM access',N'7.4 Guidance – the design of monitoring systems should be kept confidential; monitoring systems protected from unauthorised access to prevent surveillance information being accessed or systems disabled remotely; control panel placed in an alarmed zone and, for safety alarms, allowing an easy exit route; control panel and detectors tamperproof',NULL),
  (173,N'PR-173',N'Monitoring system testing',N'Test the monitoring and detection systems regularly to make sure they work as intended, with particular attention where components are battery powered. Detectors, alarms, video recording and the transmission of alarms to whoever responds are tested on a defined cycle and after any change, failures are corrected and re-tested, and battery-powered components are checked and replaced before they fail.',N'Prove the alarms and cameras still work before an intruder does.',N'alarm testing, detector test, camera check, recording verified, transmission to responder, battery powered components, periodic test',N'7.4 Guidance – the system should regularly be tested to ensure that it is working as intended, particularly if its components are battery powered; (b) periodically testing contact, sound or motion detectors',N'merge with PR-172'),
  (174,N'PR-174',N'Lawful monitoring and recording',N'Use monitoring and recording mechanisms within the law. Any monitoring and recording mechanism is used taking into consideration local laws and regulations including data protection and personally identifiable information protection legislation, especially regarding the monitoring of personnel and recorded video retention periods. The legal basis, the notice given to those monitored, the permitted uses of the recordings, who may view them and how long they are kept are determined and recorded before monitoring begins, and reviewed when the law or the deployment changes.',N'Keep surveillance lawful, disclosed and time-bounded.',N'lawful monitoring, data protection, PII, employee monitoring, notice and signage, video retention period, access to footage, legal basis',N'7.4 Guidance – any monitoring and recording mechanism should be used taking into consideration local laws and regulations including data protection and PII protection legislation, especially regarding the monitoring of personnel and recorded video retention periods',N'explicit ISO 27001 Control'),
  (175,N'PR-175',N'Physical and environmental threat assessment',N'Perform risk assessments to identify the potential consequences of physical and environmental threats before beginning critical operations at a physical site, and at regular intervals thereafter, implementing the necessary safeguards and monitoring changes to threats. Specialist advice is obtained on how to manage risks arising from threats such as fire, flood, earthquake, explosion, civil unrest, toxic waste, environmental emissions and other forms of natural disaster or disaster caused by human beings.',N'Know what the site is exposed to before operations begin there, and keep watching.',N'physical threat assessment, environmental risk, before critical operations, regular intervals, specialist advice, fire flood earthquake, civil unrest, monitoring changes',N'7.5 Control; Guidance – risk assessments to identify potential consequences performed prior to beginning critical operations at a physical site and at regular intervals; necessary safeguards implemented and changes to threats monitored; specialist advice obtained',NULL),
  (176,N'PR-176',N'Site location and construction considerations',N'Take physical and environmental exposure into account when choosing and constructing premises. Location and construction consider local topography, such as appropriate elevation, bodies of water and tectonic fault lines, and urban threats, such as locations with a high profile for attracting political unrest, criminal activity or terrorist attacks. Where a site is already occupied and the exposure cannot be removed, the compensating protections are identified and implemented.',N'Choose and build where the ground and the neighbourhood work for you, or compensate where they do not.',N'site selection, topography, elevation, flood plain, fault lines, urban threats, political unrest, terrorism, construction, compensating protection',N'7.5 Guidance – physical premises location and construction should take account of (a) local topography such as appropriate elevation, bodies of water and tectonic fault lines, (b) urban threats such as locations with a high profile for attracting political unrest, criminal activity or terrorist attacks',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (177,N'PR-177',N'Environmental protection systems',N'Implement the protective systems the risk assessment calls for. Fire detection systems able to detect fires at an early stage send alarms or trigger fire suppression to prevent fire damage to storage media and related information processing systems, with suppression performed using the most appropriate substance for the surrounding environment, such as gas in confined spaces. Flood detection systems detect flooding at an early stage under the floors of areas containing storage media or information processing systems, and water pumps or equivalent means are readily available in case flooding occurs. Systems protect both server and client information systems against electrical surges or similar events to minimise their consequences. The systems are maintained and tested so that they work when needed.',N'Detect fire, water and electrical events early and act before the damage is done.',N'fire detection, early stage, fire suppression, gas suppression, flood detection, under floor, water pumps, surge protection, maintained and tested',N'7.5 Guidance – (a) fire: systems able to detect fires at an early stage to send alarms or trigger fire suppression, suppression using the most appropriate substance for the environment; (b) flooding: systems able to detect flooding at an early stage under the floors of areas containing storage media or information processing systems, with water pumps or equivalent readily available; (c) electrical surges: systems protecting server and client information systems',NULL),
  (178,N'PR-178',N'Screening for explosives and weapons, and secure storage',N'Reduce the threat from what people bring in, and protect what must survive a disaster. Random inspections are performed for the presence of explosives or weapons on personnel, vehicles or goods entering sensitive information processing facilities. Safes or other forms of secure storage facilities are used to protect information stored in them against disasters such as fire, earthquake, flood or explosion. Crime prevention through environmental design is considered when designing controls to secure the environment and reduce urban threats — for example, statues or water features serving as both a feature and a physical barrier instead of bollards.',N'Screen what comes in, and give critical information a container that survives the event.',N'random inspection, explosives, weapons, vehicles and goods, safes, fire-rated storage, secure storage, CPTED, hostile vehicle mitigation, barriers',N'7.5 Guidance – (d) explosives and weapons: performing random inspections for the presence of explosives or weapons on personnel, vehicles or goods entering sensitive information processing facilities; Other information – safes or other secure storage facilities can protect information against fire, earthquake, flood or explosion; crime prevention through environmental design can be considered',N'explicit ISO 27001 Control'),
  (179,N'PR-179',N'Secure area working rules',N'Design and implement security measures for working in secure areas, applying to all personnel and covering all activities taking place in the area. The measures are set per secure area and made known to those who work in it, so that the protection of the area does not end at the door.',N'Set the rules for what may be done inside a secure area, for everyone who enters it.',N'secure area rules, all personnel, all activities, working practices, area-specific measures',N'7.6 Control; Guidance – the security measures for working in secure areas should apply to all personnel and cover all activities taking place in the secure area',NULL),
  (180,N'PR-180',N'Secure area discretion and supervision',N'Keep secure areas discreet and attended. Personnel are made aware of the existence of, or the activities within, a secure area only on a need-to-know basis; unsupervised work in secure areas is avoided, both for safety reasons and to reduce the chance of malicious activity; and vacant secure areas are physically locked and periodically inspected.',N'Limit who knows what happens inside, avoid lone working, and check the area when empty.',N'need to know, existence of the area, unsupervised work, two-person rule, lone working, vacant areas locked, periodic inspection',N'7.6 Guidance (a) making personnel aware only of the existence of, or activities within, a secure area on a need-to-know basis; (b) avoiding unsupervised work in secure areas both for safety reasons and to reduce chances for malicious activities; (c) physically locking and periodically inspecting vacant secure areas',NULL),
  (181,N'PR-181',N'Recording and endpoint device control in secure areas',N'Control what can capture or carry information out of a secure area. Photographic, video, audio and other recording equipment, including cameras in user endpoint devices, is not allowed in secure areas unless authorised, and the carrying and use of user endpoint devices in secure areas is appropriately controlled — which devices may be brought in, by whom, in what state and for what purpose.',N'Keep cameras and uncontrolled devices out of the areas where the sensitive work happens.',N'recording equipment, cameras, mobile phones, authorisation, user endpoint devices, device control in secure areas, capture prevention',N'7.6 Guidance (d) not allowing photographic, video, audio or other recording equipment, such as cameras in user endpoint devices, unless authorized; (e) appropriately controlling the carrying and use of user endpoint devices in secure areas',NULL),
  (182,N'PR-182',N'Emergency procedures in secure areas',N'Post emergency procedures in a readily visible or accessible manner in secure areas, so that people who may rarely be there — and people working alone or out of hours — know what to do and how to leave. The procedures are kept current with the area''s layout, exits and contacts.',N'Make sure anyone in a secure area can see how to get out and who to call.',N'emergency procedures, posted visibly, evacuation, exits, contacts, out of hours, kept current',N'7.6 Guidance (f) posting emergency procedures in a readily visible or accessible manner',NULL),
  (183,N'PR-183',N'Equipment siting and positioning',N'Site equipment so that it is not unnecessarily exposed. Equipment is positioned to minimise unnecessary access into work areas and to avoid unauthorised access; information processing facilities handling sensitive data are positioned carefully to reduce the risk of information being viewed by unauthorised persons during their use; and information processing facilities managed by the organisation are physically separated from those not managed by it.',N'Put equipment where it does not draw traffic, cannot be overlooked, and is not mixed with equipment the organisation does not control.',N'equipment siting, minimise access to work areas, overlooking, screen positioning, separation from unmanaged facilities, shared racks',N'7.8 Control; Guidance (a) siting equipment to minimise unnecessary access into work areas and to avoid unauthorized access; (b) carefully positioning information processing facilities handling sensitive data to reduce the risk of being viewed by unauthorized persons; (i) physically separating information processing facilities managed by the organization from those not managed by it',NULL),
  (184,N'PR-184',N'Equipment protection against physical and environmental threats',N'Adopt controls to minimise the risk of potential physical and environmental threats to equipment — theft, fire, explosives, smoke, water or water supply failure, dust, vibration, chemical effects, electrical supply interference, communications interference, electromagnetic radiation and vandalism. Lightning protection is applied to all buildings and lightning protection filters fitted to all incoming power and communications lines, and special protection methods such as keyboard membranes are considered for equipment in industrial environments.',N'Protect the equipment itself from the things that damage or destroy it.',N'theft, fire, smoke, water, dust, vibration, chemical, power interference, vandalism, lightning protection, surge filters, keyboard membranes',N'7.8 Guidance (c) adopting controls to minimize the risk of potential physical and environmental threats; (f) applying lightning protection to all buildings and fitting lightning protection filters to all incoming power and communications lines; (g) considering special protection methods, such as keyboard membranes, for equipment in industrial environments',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (185,N'PR-185',N'Environmental conditions monitoring and area conduct',N'Watch the conditions equipment runs in, and set the rules for behaviour around it. Environmental conditions such as temperature and humidity are monitored for conditions which can adversely affect the operation of information processing facilities, and guidelines are established for eating, drinking and smoking in proximity to those facilities.',N'Keep the room within limits, and keep food, drink and smoke away from the equipment.',N'temperature and humidity monitoring, environmental alerts, thresholds, eating and drinking rules, smoking, proximity to equipment',N'7.8 Guidance (d) establishing guidelines for eating, drinking and smoking in proximity to information processing facilities; (e) monitoring environmental conditions, such as temperature and humidity, for conditions which can adversely affect the operation of information processing facilities',NULL),
  (186,N'PR-186',N'Protection against electromagnetic emanation',N'Protect equipment processing confidential information so as to minimise the risk of information leakage due to electromagnetic emanation, selecting the measures — shielded equipment, shielded rooms or enclosures, filtered power and signal lines, separation distances — according to the sensitivity of the information and the exposure of the location.',N'Stop confidential information leaking through the equipment''s own emissions.',N'electromagnetic emanation, emission security, shielding, TEMPEST, filtered lines, separation distance, confidential processing',N'7.8 Guidance (h) protecting equipment processing confidential information to minimize the risk of information leakage due to electromagnetic emanation',N'explicit ISO 27001 control'),
  (187,N'PR-187',N'Clear desk and clear screen policy',N'Establish and communicate a topic-specific policy on clear desk and clear screen to all relevant interested parties, defining the rules for papers and removable storage media and the rules for information processing facilities, and enforcing them appropriately. The policy sets what must be locked away and when, how devices and screens are protected when unattended, how printed output is handled, how documents and media are stored and discarded, the configuration rules for on-screen pop-ups, and the clearing of whiteboards and other displays.',N'Set one known rule for what may be left out, on a desk or on a screen.',N'clear desk policy, clear screen policy, topic-specific policy, communicated, enforcement, papers and media, displays',N'7.7 Control – clear desk rules for papers and removable storage media and clear screen rules for information processing facilities defined and appropriately enforced; Guidance – establish and communicate a topic-specific policy on clear desk and clear screen to all relevant interested parties',NULL),
  (188,N'PR-188',N'Securing information and media when unattended',N'Lock away sensitive or critical business information, on paper or on electronic storage media, when it is not required and especially when the office is vacated, ideally in a safe, cabinet or other form of security furniture; store documents and removable storage media containing sensitive information securely and, when no longer required, discard them using secure disposal mechanisms.',N'Put the paper and the media away, and destroy them properly when done.',N'lock away, safe, cabinet, security furniture, office vacated, removable media, secure storage, secure disposal',N'7.7 Guidance (a) locking away sensitive or critical business information when not required, especially when the office is vacated, ideally in a safe, cabinet or other form of security furniture; (e) securely storing documents and removable storage media containing sensitive information and, when no longer required, discarding them using secure disposal mechanisms',NULL),
  (189,N'PR-189',N'Protecting unattended devices and screens',N'Protect user endpoint devices by key locks or other security means when not in use or unattended, and leave them logged off or protected with a screen and keyboard locking mechanism controlled by a user authentication mechanism when unattended. All computers and systems are configured with a timeout or automatic logout feature.',N'Leave nothing usable on an unattended machine.',N'device lock, cable lock, screen lock, keyboard lock, log off, authentication to unlock, inactivity timeout, automatic logout',N'7.7 Guidance (b) protecting user endpoint devices by key locks or other security means when not in use or unattended; (c) leaving user endpoint devices logged off or protected with a screen and keyboard locking mechanism controlled by a user authentication mechanism when unattended; all computers and systems configured with a timeout or automatic logout feature',NULL),
  (190,N'PR-190',N'Controlling output, displays and on-screen exposure',N'Control what is left visible or collectable. Originators collect outputs from printers or multi-function devices immediately, with printers having an authentication function used so that originators are the only ones who can get their printouts and only when standing next to the printer; rules and guidance are established and communicated for the configuration of on-screen pop-ups, such as turning off new email and messaging pop-ups during presentations, screen sharing or in a public area; and sensitive or critical information on whiteboards and other types of display is cleared when no longer required.',N'Nothing left in the printer tray, popping up in a presentation or written on a board.',N'printer output, pull printing, authentication at the printer, pop-up configuration, screen sharing, presentations, whiteboards, displays cleared',N'7.7 Guidance (d) making the originator collect outputs from printers or multi-function devices immediately, and the use of printers with an authentication function; (f) establishing and communicating rules and guidance for the configuration of pop-ups on screens; (g) clearing sensitive or critical information on whiteboards and other types of display when no longer required',NULL),
  (191,N'PR-191',N'Final sweep when vacating facilities',N'Have procedures in place when vacating facilities, including conducting a final sweep prior to leaving to ensure the organisation''s assets are not left behind — for example documents fallen behind drawers or furniture. The sweep covers paper, removable media, equipment, keys and access devices, and whiteboards and displays, and its completion is recorded before the space is handed back.',N'Leave nothing behind when the organisation leaves a space.',N'vacating facilities, final sweep, left behind, behind furniture, handover of premises, media and keys recovered, recorded completion',N'7.7 Guidance – the organisation should have procedures in place when vacating facilities including conducting a final sweep prior to leaving to ensure the organisation''s assets are not left behind',N'explicit ISO 27001 control'),
  (192,N'PR-192',N'Authorisation of off-premises device use',N'Authorise by management the use of any device outside the organisation''s premises that stores or processes information, including mobile devices, devices owned by the organisation and devices owned privately and used on its behalf. The authorisation states which devices may be used off premises, by whom and for what information, and is the basis on which the protections for off-site use apply.',N'Decide, in advance and by name, which devices may hold the organisation''s information outside its walls.',N'off-premises authorisation, management approval, mobile devices, BYOD, privately owned devices, scope of use',N'7.9 Guidance – any device used outside the organisation''s premises which stores or processes information, including devices owned by the organisation and devices owned privately and used on behalf of the organisation (BYOD), needs protection; the use of these devices should be authorized by management',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (193,N'PR-193',N'Protection of devices and media taken off premises',N'Protect devices and storage media while they are away from the organisation''s premises. Equipment and storage media taken off premises are not left unattended in public and unsecured places; manufacturers'' instructions for protecting equipment are observed at all times, including protection against exposure to strong electromagnetic fields, water, heat, humidity and dust; information on a device is protected from being viewed on public transport and from shoulder surfing; and location tracking and the ability to wipe devices remotely are implemented.',N'Keep the device safe, unread and recoverable while it is out of the building.',N'unattended in public, manufacturer instructions, electromagnetic fields, water heat humidity dust, shoulder surfing, public transport, location tracking, remote wipe',N'7.9 Guidance (a) not leaving equipment and storage media taken off premises unattended in public and unsecured places; (b) observing manufacturers'' instructions for protecting equipment at all times; (e) protecting against viewing information on a device on public transport and the risks associated with shoulder surfing; (f) implementing location tracking and ability for remote wiping of devices',NULL),
  (194,N'PR-194',N'Removal authorisation and custody off premises',N'Control the movement of equipment and media out of the premises and between hands. Where necessary and practical, authorisation is required for equipment and media to be removed from the organisation''s premises and a record of such removals is kept in order to maintain an audit trail; and when off-premises equipment is transferred among different individuals or interested parties, a log is maintained defining the chain of custody, including at least the names and organisations of those responsible for the equipment, with information that does not need to be transferred with the asset securely deleted before the transfer.',N'Know what left, who authorised it, and who holds it now.',N'removal authorisation, audit trail of removals, chain of custody log, transfer between holders, names and organisations, secure deletion before transfer',N'7.9 Guidance (c) maintaining a log defining the chain of custody when off-premises equipment is transferred among different individuals or interested parties, including at least names and organisations of those responsible, with information that does not need to be transferred securely deleted before transfer; (d) where necessary and practical, requiring authorization for equipment and media to be removed from the premises and keeping a record of such removals to maintain an audit trail',NULL),
  (195,N'PR-195',N'Protection of permanently installed off-premises equipment',N'Treat equipment permanently installed outside the organisation''s premises — such as antennas and automated teller machines — as subject to a higher risk of damage, theft or eavesdropping, with risks varying considerably between locations and taken into account in determining the most appropriate measures. The measures considered when siting such equipment are physical security monitoring, protection against physical and environmental threats, physical access and tamper proofing controls, and logical access controls.',N'Give the equipment standing outside the fence protection matched to where it stands.',N'ATM, antenna, permanently installed, outdoor equipment, eavesdropping, tamper proofing, physical access control, logical access, per-location risk',N'7.9 Guidance – permanent installation of equipment outside the organisation''s premises, such as antennas and ATMs, can be subject to higher risk of damage, theft or eavesdropping; risks vary between locations; guidelines (a) physical security monitoring, (b) protecting against physical and environmental threats, (c) physical access and tamper proofing controls, (d) logical access controls',NULL),
  (196,N'PR-196',N'Removable storage media policy and registration',N'Establish a topic-specific policy on the management of removable storage media and communicate it to anyone who uses or handles such media, and consider registering removable storage media to limit the chance of information loss. The policy covers acquisition, use, storage, transport and disposal across the life cycle, in accordance with the organisation''s classification scheme and handling requirements, and states which media types are permitted, who may use them and for what.',N'Have one known rule for removable media, and know which pieces exist.',N'removable media policy, communicated to handlers, media registration, life cycle, classification, permitted media types',N'7.10 Control – storage media managed through their life cycle of acquisition, use, transportation and disposal in accordance with the classification scheme and handling requirements; Guidance – Removable storage media (a) establishing a topic-specific policy and communicating it to anyone who uses or handles removable storage media; (g) considering the registration of removable storage media to limit the chance for information loss',NULL),
  (197,N'PR-197',N'Media storage, protection and refresh',N'Store and protect storage media according to what they hold and what they are. All storage media are stored in a safe, secure environment according to their information classification and protected against environmental threats such as heat, moisture, humidity, electronic fields and ageing, in accordance with manufacturers'' specifications; where information confidentiality or integrity are important considerations, cryptographic techniques are used to protect the information on removable media, and where confidential information on media is not encrypted, additional physical protection is considered; information is transferred to fresh storage media before the media degrade to the point of becoming unreadable; and multiple copies of valuable information are stored on separate storage media to reduce the risk of coincidental damage or loss.',N'Keep media in the right conditions, encrypted where it matters, and readable for as long as needed.',N'media storage conditions, environmental threats, manufacturer specification, encryption of removable media, additional physical protection, media refresh, multiple copies',N'7.10 Guidance – Removable storage media (c) storing all storage media in a safe, secure environment according to their information classification and protecting against environmental threats in accordance with manufacturers'' specifications; (d) using cryptographic techniques where confidentiality or integrity are important; (e) transferring information to fresh storage media before it becomes unreadable; (f) storing multiple copies of valuable information on separate storage media; Other information – additional physical protection where confidential information is not encrypted',NULL),
  (198,N'PR-198',N'Media port control and transfer monitoring',N'Control the routes by which information reaches removable media. Removable storage media ports, such as SD card slots and USB ports, are only enabled where there is an organisational reason for their use; and where there is a need to use removable storage media, the transfer of information to such media is monitored.',N'Open the port only where there is a reason, and watch what goes through it.',N'USB port control, SD card slots, ports disabled by default, organisational reason, transfer monitoring, information copied to media',N'7.10 Guidance – Removable storage media (h) only enabling removable storage media ports if there is an organizational reason for their use; (i) where there is a need to use removable storage media, monitoring the transfer of information to such storage media',NULL),
  (199,N'PR-199',N'Media removal authorisation and physical transport',N'Control media leaving the organisation and protect it in transit. Where necessary and practical, authorisation is required for storage media to be removed from the organisation and a record of such removals is kept in order to maintain an audit trail; and because information can be vulnerable to unauthorised access, misuse or corruption during physical transport, for instance when sending storage media by post or courier, the transfer security measures for physical media are applied.',N'Approve and record what leaves, and protect it on the journey.',N'media removal authorisation, audit trail, physical transport, postal service, courier, transfer measures, protection in transit',N'7.10 Guidance – Removable storage media (b) where necessary and practical, requiring authorization for storage media to be removed from the organization and keeping a record of such removals in order to maintain an audit trail; (j) information can be vulnerable to unauthorized access, misuse or corruption during physical transport; when transferring physical storage media, apply the security measures in 5.14',NULL),
  (200,N'PR-200',N'Secure reuse and disposal of storage media',N'Establish procedures for the secure reuse or disposal of storage media to minimise the risk of confidential information leaking to unauthorised persons, proportional to the sensitivity of the information concerned. Media containing confidential information that is to be reused within the organisation is securely deleted or formatted before reuse; media no longer needed is disposed of securely by destroying, shredding or securely deleting the content; procedures identify the items that can require secure disposal; where a collection and disposal service is used, care is taken in selecting a supplier with adequate controls and experience; the disposal of sensitive items is logged to maintain an audit trail; and when media accumulate for disposal, the aggregation effect is considered, which can cause a large quantity of non-sensitive information to become sensitive.',N'Make sure nothing readable survives a reuse or a disposal.',N'secure reuse, secure deletion, formatting before reuse, destruction, shredding, identify items for disposal, disposal supplier, disposal log, aggregation effect',N'7.10 Guidance – Secure reuse or disposal (a)–(f); procedures proportional to the sensitivity of the information',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (201,N'PR-201',N'Assessment of damaged media',N'Perform a risk assessment on damaged devices containing sensitive data to determine whether the items should be physically destroyed rather than sent for repair or discarded, taking into account whether the data can still be recovered from them and whether a repairer would have access to it.',N'Decide whether a damaged device can safely leave, or must be destroyed.',N'damaged device, sensitive data, repair versus destruction, data recoverable, warranty return, risk assessment',N'7.10 Guidance – a risk assessment should be performed on damaged devices containing sensitive data to determine whether the items should be physically destroyed rather than sent for repair or discarded',NULL),
  (202,N'PR-202',N'Supporting utilities identification and maintenance',N'Identify the utilities the organisation depends on to support its information processing facilities — electricity, telecommunications, water supply, gas, sewage, ventilation and air conditioning — and ensure the equipment supporting them is configured, operated and maintained in accordance with the relevant manufacturer''s specifications. Each utility and its supporting equipment has an owner, a maintenance regime and a record of what depends on it.',N'Know which utilities the facilities depend on, and run their equipment as the manufacturer intended.',N'supporting utilities, electricity, telecommunications, water, gas, sewage, HVAC, manufacturer specification, maintenance regime, dependency record',N'7.11 Control; Guidance – organisations depend on utilities such as electricity, telecommunications, water supply, gas, sewage, ventilation and air conditioning; (a) ensure equipment supporting the utilities is configured, operated and maintained in accordance with the relevant manufacturer''s specifications',NULL),
  (203,N'PR-203',N'Utility capacity appraisal, inspection and testing',N'Appraise utilities regularly for their capacity to meet business growth and their interactions with other supporting utilities, and inspect and test the equipment supporting them regularly to ensure proper functioning. Where necessary, alarms are raised to detect utility malfunctions, so that a failure is known about before it becomes an outage.',N'Check the utilities can still carry the load, still work, and will announce it when they do not.',N'capacity appraisal, business growth, interaction between utilities, inspection and testing, proper functioning, malfunction alarms',N'7.11 Guidance (b) ensure utilities are appraised regularly for their capacity to meet business growth and interactions with other supporting utilities; (c) ensure equipment supporting the utilities is inspected and tested regularly to ensure their proper functioning; (d) if necessary, raise alarms to detect utilities malfunctions',NULL),
  (204,N'PR-204',N'Utility resilience and network separation',N'Build resilience into the supply and keep the control equipment apart from the systems it supports. Where necessary, utilities have multiple feeds with diverse physical routing, and additional redundancy for network connectivity can be obtained through multiple routes from more than one utility provider; equipment supporting the utilities, where connected to a network, is on a separate network from the information processing facilities; and such equipment is connected to the internet only when needed and only in a secure manner.',N'Two ways in for the supply, and the building systems kept off the business network.',N'multiple feeds, diverse routing, multiple providers, redundancy, separate network for building systems, BMS and UPS management, restricted internet connection',N'7.11 Guidance (e) if necessary, ensure utilities have multiple feeds with diverse physical routing; (f) ensure equipment supporting the utilities is on a separate network from the information processing facilities if connected to a network; (g) ensure equipment supporting the utilities is connected to the internet only when needed and only in a secure manner; Other information – additional redundancy for network connectivity can be obtained by means of multiple routes from more than one utility provider',NULL),
  (205,N'PR-205',N'Emergency provisions for utility failure',N'Provide for what happens when a utility fails. Emergency lighting and communications are provided; emergency switches and valves to cut off power, water, gas or other utilities are located near emergency exits or equipment rooms; and emergency contact details are recorded and available to personnel in the event of an outage.',N'Make sure people can see, communicate, cut the supply and call someone when a utility fails.',N'emergency lighting, emergency communications, cut-off switches, valves, near exits, equipment rooms, emergency contacts available',N'7.11 Guidance – emergency lighting and communications should be provided; emergency switches and valves to cut off power, water, gas or other utilities should be located near emergency exits or equipment rooms; emergency contact details should be recorded and available to personnel in the event of an outage',NULL),
  (206,N'PR-206',N'Cable routing and physical protection',N'Route and protect cables so they cannot easily be cut, tapped or interfered with. Power and telecommunications lines into information processing facilities are underground where possible, or subject to adequate alternative protection such as floor cable protectors and utility poles; where cables are underground they are protected from accidental cuts, for example with armoured conduits or signals of presence; and power cables are segregated from communications cables to prevent interference.',N'Put the cable where it cannot be reached, and keep power away from data.',N'underground cabling, alternative protection, floor cable protector, utility pole, armoured conduit, signals of presence, accidental cuts, power and data segregation',N'7.12 Control; Guidance (a) power and telecommunications lines into information processing facilities being underground where possible, or subject to adequate alternative protection; if underground, protecting them from accidental cuts; (b) segregating power cables from communications cables to prevent interference',NULL),
  (207,N'PR-207',N'Additional cabling controls for sensitive and critical systems',N'Apply further controls to the cabling of sensitive or critical systems: armoured conduit and locked rooms or boxes and alarms at inspection and termination points; electromagnetic shielding to protect the cables; controlled access to patch panels and cable rooms, for example with mechanical keys or PINs; and the use of fibre-optic cables. Which controls apply is decided from the sensitivity and criticality of what the cabling carries.',N'Give the cabling that carries the important traffic the protection that traffic deserves.',N'armoured conduit, locked cable boxes, alarms at termination points, electromagnetic shielding, patch panel access, cable room keys, fibre-optic',N'7.12 Guidance (c) for sensitive or critical systems, further controls to consider include (1) armoured conduit and locked rooms or boxes and alarms at inspection and termination points, (2) electromagnetic shielding, (4) controlled access to patch panels and cable rooms, (5) use of fibre-optic cables',NULL),
  (208,N'PR-208',N'Cable inspection and technical sweeps',N'Detect interference with the cabling rather than assume its absence. For sensitive or critical systems, periodical technical sweeps and physical inspections are performed to detect unauthorised devices being attached to the cables, at inspection and termination points, in cable rooms and along accessible runs, with findings acted on.',N'Look for the device that should not be on the cable.',N'technical sweep, physical inspection, unauthorised device, tap, inline device, termination points, cable rooms, periodic',N'7.12 Guidance (c)(3) periodical technical sweeps and physical inspections to detect unauthorized devices being attached to the cables',N'explicit ISO 27001 control');
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (209,N'PR-209',N'Cable labelling and specialist advice',N'Make the cabling identifiable and get expert help with its risks. Cables are labelled at each end with sufficient source and destination details to enable the physical identification and inspection of the cable, and specialist advice is sought on how to manage risks arising from cabling incidents or malfunctions. Where power and telecommunications cabling are shared resources with other organisations in co-located premises, the shared arrangement and its demarcation are established with them.',N'Know which cable is which, and take advice on the risks they carry.',N'cable labelling, both ends, source and destination, identification and inspection, specialist advice, shared cabling, co-located premises, demarcation',N'7.12 Guidance (d) labelling cables at each end with sufficient source and destination details to enable the physical identification and inspection of the cable; specialist advice should be sought on how to manage risks arising from cabling incidents or malfunctions; Other information – sometimes power and telecommunications cabling are shared resources for more than one organisation occupying co-located premises',NULL),
  (210,N'PR-210',N'Equipment maintenance programme',N'Implement and monitor a maintenance programme covering the organisation''s equipment, maintaining each item in accordance with the supplier''s recommended service frequency and specifications, and complying with all maintenance requirements imposed by insurance. Equipment here includes the technical components of information processing facilities and also uninterruptible power supplies and batteries, power generators, alternators and converters, physical intrusion detection systems and alarms, smoke detectors, fire extinguishers, air conditioning and lifts.',N'Maintain everything the organisation depends on, on the schedule its supplier and insurer require.',N'maintenance programme, supplier service frequency, manufacturer specification, insurance requirements, UPS, generators, alarms, fire extinguishers, HVAC, lifts',N'7.13 Control; Guidance (a) maintaining equipment in accordance with the supplier''s recommended service frequency and specifications; (b) implementing and monitoring of a maintenance programme by the organization; (i) complying with all maintenance requirements imposed by insurance; Other information – the scope of equipment',NULL),
  (211,N'PR-211',N'Maintenance authorisation and supervision',N'Control who touches the equipment and how. Only authorised maintenance personnel carry out repairs and maintenance; appropriate controls are implemented when equipment is scheduled for maintenance, taking into account whether the maintenance is performed by personnel on site or external to the organisation, with maintenance personnel subject to a suitable confidentiality agreement; maintenance personnel are supervised when carrying out maintenance on site; and access for remote maintenance is authorised and controlled.',N'Let only approved people work on the equipment, watched while they do it.',N'authorised maintenance personnel, confidentiality agreement, on-site supervision, escorting, remote maintenance authorisation, controlled access, scheduled maintenance controls',N'7.13 Guidance (c) only authorized maintenance personnel carrying out repairs and maintenance on equipment; (e) implementing appropriate controls when equipment is scheduled for maintenance, taking into account whether performed by personnel on site or external; subjecting maintenance personnel to a suitable confidentiality agreement; (f) supervising maintenance personnel when carrying out maintenance on site; (g) authorizing and controlling access for remote maintenance',NULL),
  (212,N'PR-212',N'Maintenance records and fault history',N'Keep records of all suspected or actual faults, and of all preventive and corrective maintenance, so that the condition and history of each item of equipment is known, recurring faults are visible, and the maintenance actually performed can be shown against what was required.',N'Have a record of every fault and every intervention, per item.',N'fault records, suspected faults, preventive maintenance, corrective maintenance, maintenance history, recurring faults, evidence of service',N'7.13 Guidance (d) keeping records of all suspected or actual faults, and of all preventive and corrective maintenance',N'merge with PR- 211'),
  (213,N'PR-213',N'Equipment removal for maintenance and return to service',N'Protect the information when equipment leaves for maintenance and check the equipment when it comes back. Where equipment containing information is taken off premises for maintenance, the security measures for assets off-premises are applied; before putting equipment back into operation after maintenance, it is inspected to ensure that it has not been tampered with and is functioning properly; and where it is determined that equipment is to be disposed of, the measures for secure disposal or re-use of equipment are applied.',N'Nothing readable leaves unprotected, and nothing returns unchecked.',N'off-premises maintenance, information removed or protected, return to service inspection, tamper check, functioning properly, disposal decision',N'7.13 Guidance (h) applying security measures for assets off-premises if equipment containing information is taken off premises for maintenance; (j) before putting equipment back into operation after maintenance, inspecting it to ensure that the equipment has not been tampered with and is functioning properly; (k) applying measures for secure disposal or re-use of equipment if it is determined that equipment is to be disposed of',NULL),
  (214,N'PR-214',N'Verification of equipment before disposal or re-use',N'Verify each item of equipment, before disposal or re-use, to establish whether it contains storage media, and ensure that any sensitive data and licensed software has been removed or securely overwritten. Verification is a step in its own right, because storage media is present in more equipment than is obvious — multi-function devices, network equipment, controllers, point-of-sale and card devices, cameras and building systems as well as computers.',N'Check what is inside the box before it leaves, every time.',N'verification before disposal, storage media present, hidden media, multi-function devices, network equipment, licensed software removed, sensitive data',N'7.14 Control – items of equipment containing storage media verified to ensure that any sensitive data and licensed software has been removed or securely overwritten prior to disposal or re-use; Guidance – equipment should be verified to ensure whether or not storage media is contained prior to disposal or re-use',NULL),
  (215,N'PR-215',N'Destruction or non-retrievable erasure of information',N'Make the information on storage media non-retrievable before the equipment leaves. Storage media containing confidential or copyrighted information is physically destroyed, or the information is destroyed, deleted or overwritten using techniques that make the original information non-retrievable, rather than the standard delete function; the technique is chosen for the storage media technology and the classification level of the information, and overwriting tools are reviewed to make sure they are applicable to that technology. Full-disk encryption reduces the risk when equipment is disposed of or redeployed, provided the encryption is strong and covers the entire disk including slack space and swap files, the keys are long enough to resist brute force, and the keys are themselves kept confidential and never stored on the same disk.',N'Leave nothing recoverable, by a method that actually works on that media.',N'physical destruction, secure overwrite, non-retrievable, not standard delete, technique by media technology, overwriting tools reviewed, full-disk encryption, key confidentiality',N'7.14 Guidance – storage media containing confidential or copyrighted information should be physically destroyed or the information destroyed, deleted or overwritten using techniques to make the original information non-retrievable rather than using the standard delete function; Other information – full-disk encryption reduces the risk provided (a)–(c); techniques for securely overwriting differ according to the storage media technology and the classification level; overwriting tools should be reviewed',NULL),
  (216,N'PR-216',N'Removal of identifying labels and markings',N'Remove labels and markings identifying the organisation or indicating the classification, owner, system or network before disposal, including when reselling or donating to charity. This covers asset tags, classification labels, hostname and network markings, rack and port labels, engraved or printed identifiers and any accompanying documentation.',N'Let nothing leave the organisation still announcing whose it was and what it held.',N'asset tags removed, classification labels, hostname, network markings, engraved identifiers, resale, donation, documentation',N'7.14 Guidance – labels and markings identifying the organization or indicating the classification, owner, system or network should be removed prior to disposal, including reselling or donating to charity',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (217,N'PR-217',N'Removal of security controls when leaving premises',N'Consider the removal of security controls such as access controls or surveillance equipment at the end of a lease or when moving out of premises, deciding on the basis of the lease agreement to return the facility to its original condition, the need to minimise the risk of leaving systems holding sensitive information for the next tenant — such as user access lists, video or image files — and the ability to reuse the controls at the next facility.',N'Take the access system and the cameras with you, or clear what they hold.',N'end of lease, moving out, access control system removal, surveillance equipment, user access lists, video and image files, next tenant, reinstatement, reuse',N'7.14 Guidance – the organization should consider the removal of security controls such as access controls or surveillance equipment at the end of lease or when moving out of premises, depending on (a) the lease agreement to return the facility to original condition, (b) minimizing the risk of leaving systems with sensitive information on them for the next tenant, (c) the ability to reuse the controls at the next facility',N'Rewrite,explicit ISO 27001 control'),
  (218,N'PR-218',N'User endpoint device policy',N'Establish a topic-specific policy on the secure configuration and handling of user endpoint devices and communicate it to all relevant personnel. The policy considers the type of information and classification level the devices may handle, process, store or support; registration of devices; requirements for physical protection; restriction of software installation; requirements for device software including versions and the application of updates; rules for connection to information services, public networks and other networks off premises; access controls; storage device encryption; protection against malware; remote disabling, deletion or lockout; backups; usage of web services and web applications; end user behaviour analytics; the use of removable devices including removable memory and the possibility of disabling physical ports; and the use of partitioning capabilities where supported, to separate the organisation''s information and software from other information on the device.',N'Set out, in one policy, how endpoint devices must be configured and handled.',N'endpoint policy, classification handled, device registration, software installation, updates, network connection rules, encryption, malware, remote wipe, backups, partitioning, ports',N'8.1 Control; Guidance – General: the organisation should establish a topic-specific policy on secure configuration and handling of user endpoint devices, communicated to all relevant personnel, considering (a)–(o)',NULL),
  (219,N'PR-219',N'Enforced endpoint configuration',N'Enforce the policy''s requirements through configuration management or automated tools as far as possible, rather than relying on the user to apply them, and give consideration to whether certain information is so sensitive that it can only be accessed via user endpoint devices but not stored on them, in which case additional technical safeguards are applied — for example disabling the downloading of files for offline working and disabling local storage such as SD cards.',N'Make the configuration hold by itself, and keep the most sensitive information off the device entirely.',N'configuration management, automated enforcement, no local storage, downloads disabled, SD card disabled, access without storage, additional safeguards',N'8.1 Guidance – consideration should be given as to whether certain information is so sensitive that it can only be accessed via user endpoint devices but not stored on such devices, in which case additional technical safeguards can be required; as far as possible the recommendations on this control should be enforced through configuration management or automated tools',NULL),
  (220,N'PR-220',N'User responsibilities for endpoint devices',N'Make all users aware of the security requirements and procedures for protecting user endpoint devices and of their responsibilities for implementing those measures, advising them to log off active sessions and terminate services when no longer needed; to protect devices from unauthorised use with a physical control such as a key lock and a logical control such as password access when not in use, and not to leave devices carrying important, sensitive or critical business information unattended; to use devices with special care in public places, open offices, meeting places and other unprotected areas, avoiding reading confidential information where people can read from behind and using privacy screen filters; and to physically protect devices against theft, for example in cars and other transport, hotel rooms, conference centres and meeting places.',N'Tell users what protecting the device actually requires of them.',N'user responsibilities, log off, terminate services, key lock, password, unattended devices, public places, privacy screen, theft protection, cars and hotel rooms',N'8.1 Guidance – User responsibility: all users should be made aware of the security requirements and procedures and of their responsibilities; users should be advised to (a)–(d)',N'merge with PR-218'),
  (221,N'PR-221',N'Theft or loss of a user endpoint device',N'Establish a specific procedure for cases of theft or loss of user endpoint devices, taking into account the legal, statutory, regulatory, contractual — including insurance — and other security requirements of the organisation. The procedure sets out what the user must do, who is notified, what is done to the device and to the access it holds, and what reporting obligations arise.',N'Have one prepared response for a device that is stolen or lost.',N'theft or loss procedure, reporting, remote wipe, access revoked, insurance, regulatory notification, contractual requirements',N'8.1 Guidance – a specific procedure taking into account legal, statutory, regulatory, contractual (including insurance) and other security requirements of the organisation should be established for cases of theft or loss of user endpoint devices',NULL),
  (222,N'PR-222',N'Use of personal devices',N'Where the use of personal devices is allowed, address what ownership of the device changes. Personal and business use are separated, including by using software that supports such separation and protects business data on a private device; access to business information is provided only after users have acknowledged their duties, waived ownership of business data and allowed remote wiping of data by the organisation in case of theft or loss or when no longer authorised, with personally identifiable information protection legislation taken into account; topic-specific policies and procedures prevent disputes concerning rights to intellectual property developed on privately owned equipment; access to privately owned equipment to verify the security of the machine or during an investigation is addressed, recognising that it can be prevented by legislation; and software licensing agreements are considered, since the organisation can become liable for licensing of client software on devices owned privately by personnel or external party users.',N'Settle separation, consent, intellectual property, inspection rights and licensing before a personal device touches business information.',N'BYOD, separation of personal and business, containerisation, acknowledgement of duties, waiver, remote wipe consent, PII legislation, intellectual property disputes, inspection rights, licensing liability',N'8.1 Guidance – Use of personal devices: where the organisation allows the use of personal devices, the following should be considered (a)–(e)',NULL),
  (223,N'PR-223',N'Wireless connection configuration and bandwidth',N'Establish procedures for the configuration of wireless connections on devices, including disabling vulnerable protocols, and for using wireless or wired connections with appropriate bandwidth in accordance with the relevant topic-specific policies, recognising that backups of information on user endpoint devices can fail because of limited network bandwidth or because devices are not connected when backups are scheduled.',N'Configure the wireless connection safely, and make sure the link can carry what the device needs to do.',N'wireless configuration, vulnerable protocols disabled, wired or wireless choice, bandwidth, backup failure, update delivery, not connected at schedule',N'8.1 Guidance – Wireless connections: the organisation should establish procedures for (a) the configuration of wireless connections on devices, e.g. disabling vulnerable protocols, (b) using wireless or wired connections with appropriate bandwidth in accordance with relevant topic-specific policies; Other information – backup of information stored on user endpoint devices can fail because of limited bandwidth or devices not being connected when backups are scheduled',NULL),
  (224,N'PR-224',N'Privileged access identification and authorisation',N'Control the allocation of privileged access rights through an authorisation process in accordance with the topic-specific policy on access control. The users who need privileged access rights are identified for each system or process — operating systems, database management systems and applications; rights are allocated as needed and on an event-by-event basis, only to individuals with the necessary competence to carry out activities requiring privileged access and on the minimum requirement for their functional roles; an authorisation process determines who can approve privileged access rights, with rights not granted until that process is complete; a record of all privileges allocated is maintained; and requirements for the expiry of privileged access rights are defined and implemented.',N'Grant privilege deliberately, to competent people, for the minimum the role needs, and let it expire.',N'privileged access, authorisation process, approver defined, identified per system, competence, minimum requirement, record of privileges, expiry',N'8.2 Control; Guidance – allocation controlled through an authorisation process in accordance with the topic-specific policy on access control; (a) identifying users who need privileged access rights for each system or process; (b) allocating as needed and on an event-by-event basis, to individuals with the necessary competence and on the minimum requirement for their functional roles; (c) maintaining an authorisation process and a record of all privileges allocated; (d) defining and implementing requirements for expiry',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (225,N'PR-225',N'Privileged identity separation and awareness',N'Keep privileged identities separate and make their use visible. Specific rules avoid the use of generic administration user IDs such as root, depending on the systems'' configuration capabilities, and the authentication information of such identities is managed and protected; identities with privileged access rights are not shared or linked to multiple persons, each person being assigned a separate identity to which specific privileged access rights can be assigned, with identities grouped where that simplifies management; identities with privileged access rights are used only for administrative tasks and not for day-to-day general activity such as checking email or accessing the web, for which the user has a separate normal identity; and measures are taken so that users are aware of their privileged access rights and when they are in privileged access mode, such as specific user identities, user interface settings or specific equipment.',N'One administrator, one named identity, used only for administration and visibly so.',N'generic administrator IDs, root, shared identities, separate admin identity, admin groups, no day-to-day use, awareness of privileged mode, interface indication, dedicated equipment',N'8.2 Guidance – (e) taking measures to ensure that users are aware of their privileged access rights and when they are in privileged access mode; (h) establishing specific rules in order to avoid the use of generic administration user IDs such as root, and managing and protecting authentication information of such identities; (k) not sharing or linking identities with privileged access rights to multiple persons, assigning each person a separate identity; identities can be grouped; (l) only using identities with privileged access rights for administrative tasks and not for day-to-day general tasks',NULL),
  (226,N'PR-226',N'Privileged authentication and time-limited elevation',N'Authenticate privilege more strongly and grant it for as short a time as possible. The authentication requirements for privileged access rights can be higher than those for normal access rights, with re-authentication or authentication step-up before doing work with privileged access rights; and temporary privileged access is granted just for the time window necessary to implement approved changes or activities, such as maintenance or critical changes, rather than permanently granting privileged access rights — the break glass approach, often automated by privilege access management technologies.',N'Prove it again before you use it, and hold it only while the work lasts.',N'step-up authentication, re-authentication, multi-factor for privilege, just-in-time access, time window, break glass, privileged access management, temporary elevation',N'8.2 Guidance – (f) authentication requirements for privileged access rights can be higher than the requirements for normal access rights; re-authentication or authentication step-up can be necessary before doing work with privileged access rights; (i) granting temporary privileged access just for the time window necessary to implement approved changes or activities rather than permanently granting privileged access rights; often referred to as break glass and often automated by privilege access management technologies',NULL),
  (227,N'PR-227',N'Privileged access logging and review',N'Watch privileged access and confirm it is still warranted. All privileged access to systems is logged for audit purposes; and users working with privileged access rights are reviewed regularly, and after any organisational change, to verify that their duties, roles, responsibilities and competence still qualify them for working with privileged access rights.',N'Log every privileged action, and re-check periodically who should still hold the privilege.',N'privileged access logging, audit trail, session recording, periodic review of privilege, after organisational change, duties and competence still qualify',N'8.2 Guidance – (g) regularly, and after any organizational change, reviewing users working with privileged access rights in order to verify if their duties, roles, responsibilities and competence still qualify them for working with privileged access rights; (j) logging all privileged access to systems for audit purposes',NULL),
  (228,N'PR-228',N'Technical enforcement of access restriction',N'Restrict access to information and other associated assets in accordance with the established topic-specific policy on access control, using the configuration mechanisms the systems, applications and services provide. What is controlled is which data can be accessed by a particular user, and which identities or groups of identities have which access — read, write, delete and execute — with the mechanisms configured to enforce the access rules rather than leaving them to be applied by hand.',N'Make the systems themselves enforce who may see and do what.',N'access restriction, configuration mechanisms, per-user data access, read write delete execute, groups, enforcement of access rules',N'8.3 Control; Guidance – (b) providing configuration mechanisms to control access to information in systems, applications and services; (c) controlling which data can be accessed by a particular user; (d) controlling which identities or group of identities have which access, such as read, write, delete and execute',NULL),
  (229,N'PR-229',N'Anonymous and unknown identity restriction',N'Do not allow access to sensitive information by unknown user identities or anonymously. Public or anonymous access is granted only to storage locations that do not contain any sensitive information, and those locations are identified, kept free of sensitive information and checked.',N'Anonymous access only where there is nothing sensitive to reach.',N'anonymous access, unknown identities, public storage locations, no sensitive information, public shares, guest access',N'8.3 Guidance – (a) not allowing access to sensitive information by unknown user identities or anonymously; public or anonymous access should only be granted to storage locations that do not contain any sensitive information',NULL),
  (230,N'PR-230',N'Isolation of sensitive applications and data',N'Provide physical or logical access controls for the isolation of sensitive applications, application data or systems, so that a sensitive application or its data is separated from other environments and from users who have no business with it, by dedicated infrastructure, network or platform separation, separate directories or tenancies, or equivalent logical partitioning.',N'Keep the sensitive application or data apart from everything that does not need it.',N'isolation, sensitive applications, dedicated infrastructure, network separation, separate tenancy, logical partitioning, application data isolation',N'8.3 Guidance – (e) providing physical or logical access controls for the isolation of sensitive applications, application data, or systems',NULL),
  (231,N'PR-231',N'Dynamic access management for high-value information',N'Consider dynamic access management techniques and processes to protect sensitive information of high value, where the organisation needs granular control over who can access it during what period and in what way, wants to share it outside the organisation while keeping control over who can access it, wants to manage its use and distribution dynamically in real time, wants to protect it against unauthorised changes, copying and distribution including printing, wants to monitor its use, and wants to record any changes for a future investigation. Rules for dynamic access are established for specific use cases, granting permissions based on identity, device, location or application and using the classification scheme to determine what needs such protection, supported by operational, monitoring and reporting processes and technical infrastructure; and the systems protect information by requiring authentication, appropriate credentials or a certificate, restricting access to a specified time frame, using encryption, defining printing permissions, recording who accesses the information and how it is used, and raising alerts when attempts to misuse it are detected.',N'For the most valuable information, keep control of it even after it leaves.',N'dynamic access management, rights management, granular control, time-limited access, external sharing, printing permissions, usage recorded, misuse alerts, revocation',N'8.3 Guidance – dynamic access management techniques and processes should be considered when the organisation (a)–(f); techniques should protect information throughout its life cycle including (a) rules based on specific use cases, (b) operational, monitoring and reporting processes and supporting technical infrastructure; dynamic access management systems should protect information by (a)–(f)',N'Rewrite'),
  (232,N'PR-232',N'Source code and development asset access control',N'Control access to source code and associated items — designs, specifications, verification plans and validation plans — and to development tools such as compilers, builders, integration tools, test platforms and environments. Access is managed according to established procedures, with read and write access granted on business need and managed to address the risks of alteration or misuse; read access to source code can be broadly provided inside the organisation while write access is made available only to privileged personnel or designated owners, and where code components are used by several developers a centralised code repository provides the read access. Where open source or third-party code components are used, read access to such external repositories can be broadly provided but write access is still restricted.',N'Decide who may read and who may write, for code, its supporting documents and the tools that build it.',N'source code access, designs and specifications, verification and validation plans, development tools, compilers, read access, write access, designated owners, external repositories',N'8.4 Control; Guidance – access to source code and associated items and development tools should be strictly controlled; read and write access can differ based on role; (a) managing access according to established procedures; (b) granting read and write access based on business needs and managed to address risks of alteration or misuse',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (233,N'PR-233',N'Central source code management and controlled developer access',N'Hold source code centrally, preferably in a source code management system, and route developer activity through tools rather than direct repository access. Developers are not granted direct access to the source code repository but work through developer tools that control activities and authorisations on the source code, and program listings are held in a secure environment where read and write access is appropriately managed and assigned.',N'One controlled repository, reached through tools that enforce what may be done.',N'source code management system, central storage, no direct repository access, developer tooling, controlled activities, program listings, secure environment',N'8.4 Guidance – for source code, this can be achieved by controlling central storage of such code, preferably in source code management system; (d) not granting developers direct access to the source code repository, but through developer tools that control activities and authorizations on the source code; (e) holding program listings in a secure environment, where read and write access should be appropriately managed and assigned',NULL),
  (234,N'PR-234',N'Authorised change to source code',N'Update source code and associated items, and grant access to source code, in accordance with change control procedures, and only after appropriate authorisation has been received, so that what enters the code base is deliberate and attributable.',N'Nothing changes in the code base without authorisation under change control.',N'change control, authorisation before change, source code update, access granted under change control, attributable commits, approval',N'8.4 Guidance – (c) updating of source code and associated items and granting of access to source code in accordance with change control procedures (see 8.32) and only performing it after appropriate authorization has been received',NULL),
  (235,N'PR-235',N'Source code audit logging and published code integrity',N'Maintain an audit log of all accesses to and all changes to source code, and where program source code is intended to be published, consider additional controls to provide assurance on its integrity, such as digital signature.',N'Keep a record of every access and change, and let published code prove it is unaltered.',N'audit log, source code access log, change history, published source code, integrity assurance, digital signature, code signing',N'8.4 Guidance – (f) maintaining an audit log of all accesses and of all changes to source code; if the program source code is intended to be published, additional controls to provide assurance on its integrity should be considered',N'explicit ISO 27001 control'),
  (236,N'PR-236',N'Authentication technique selection by classification',N'Choose a suitable authentication technique to substantiate the claimed identity of a user, software, messages and other entities, with the strength of authentication appropriate for the classification of the information to be accessed. Where strong authentication and identity verification is required, authentication methods alternative to passwords are used — digital certificates, smart cards, tokens or biometric means.',N'Match the strength of the authentication to what it protects.',N'authentication technique, claimed identity, users software and messages, strength by classification, digital certificates, smart cards, tokens, biometrics, alternatives to passwords',N'8.5 Control; Guidance – a suitable authentication technique should be chosen to substantiate the claimed identity of a user, software, messages and other entities; the strength of authentication should be appropriate for the classification of the information to be accessed; where strong authentication and identity verification is required, authentication methods alternative to passwords, such as digital certificates, smart cards, tokens or biometric means, should be used',N'explicit ISO 27001 control'),
  (237,N'PR-237',N'Multi-factor and adaptive authentication',N'Accompany authentication information with additional authentication factors for accessing critical information systems, combining factors of different kinds — what you know, what you have and what you are — to reduce the possibilities for unauthorised access. Multi-factor authentication can be combined with other techniques to require additional factors under specific circumstances, based on predefined rules and patterns, such as access from an unusual location, from an unusual device or at an unusual time.',N'Ask for more than one kind of proof where it matters, and for more when the circumstances are odd.',N'multi-factor authentication, what you know have and are, critical systems, adaptive authentication, step-up, unusual location, unusual device, unusual time, predefined rules',N'8.5 Guidance – authentication information should be accompanied by additional authentication factors for accessing critical information systems (multi-factor authentication); using a combination of multiple authentication factors reduces the possibilities for unauthorised accesses; multi-factor authentication can be combined with other techniques to require additional factors under specific circumstances, based on predefined rules and patterns',NULL),
  (238,N'PR-238',N'Biometric authentication safeguards',N'Handle biometric authentication with its particular failure modes in mind. Biometric authentication information is invalidated if it is ever compromised, and because biometric authentication can be unavailable depending on the conditions of use, such as moisture or ageing, it is accompanied by at least one alternative authentication technique.',N'Have a fallback for biometrics, and a way to retire a compromised one.',N'biometric authentication, invalidated on compromise, unavailability, moisture, ageing, alternative technique, enrolment, fallback',N'8.5 Guidance – biometric authentication information should be invalidated if it is ever compromised; biometric authentication can be unavailable depending on the conditions of use, such as moisture or ageing; to prepare for these issues, biometric authentication should be accompanied with at least one alternative authentication technique',NULL),
  (239,N'PR-239',N'Secure log-on procedure design',N'Design the procedure for logging into a system or application to minimise the risk of unauthorised access, implementing log-on procedures and technologies that: do not display sensitive system or application information until the log-on process has been successfully completed; display a general notice warning that the system, application or service should only be accessed by authorised users; do not provide help messages during log-on that would aid an unauthorised user; validate the log-on information only on completion of all input data; protect against brute force log-on attempts on usernames and passwords; do not display a password in clear text when it is entered, except where that must be de-activated for accessibility or to avoid blocking users through repeated errors; and do not transmit passwords in clear text over a network.',N'Give an attacker nothing at the log-on screen, and nothing on the wire.',N'log-on procedure, no information before log-on, warning banner, no help messages, validate after all input, brute force protection, CAPTCHA, lockout, password not displayed, not transmitted in clear',N'8.5 Guidance – the procedure for logging into a system or application should be designed to minimise the risk of unauthorised access; (a) not displaying sensitive system or application information until log-on is successfully completed; (b) displaying a general notice warning; (c) not providing help messages during log-on; (d) validating log-on information only on completion of all input data; (e) protecting against brute force log-on attempts; (i) not displaying a password in clear text when entered; (j) not transmitting passwords in clear text over a network',NULL),
  (240,N'PR-240',N'Log-on event detection and user notification',N'Detect and report what happens at log-on. Unsuccessful and successful attempts are logged; a security event is raised if a potential attempted or successful breach of log-on controls is detected, such as sending an alert to the user and the organisation''s system administrators when a certain number of wrong password attempts has been reached; and on completion of a successful log-on the date and time of the previous successful log-on and details of any unsuccessful attempts since it are displayed or sent on a separate channel.',N'Log every attempt, alert on attack, and tell the user what happened on their account.',N'log-on logging, successful and unsuccessful attempts, security event raised, alert to user and administrators, previous log-on displayed, failed attempts since, separate channel',N'8.5 Guidance – (f) logging unsuccessful and successful attempts; (g) raising a security event if a potential attempted or successful breach of log-on controls is detected; (h) displaying or sending on a separate channel on completion of a successful log-on (1) date and time of the previous successful log-on, (2) details of any unsuccessful log-on attempts since the last successful log-on',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (241,N'PR-241',N'Session inactivity and duration limits',N'Limit how long a session can stay open. Inactive sessions are terminated after a defined period of inactivity, especially in high risk locations such as public or external areas outside the organisation''s security management or on user endpoint devices; and connection duration times are restricted to provide additional security for high-risk applications and reduce the window of opportunity for unauthorised access.',N'Close the session when it is idle, and cap how long it may run at all.',N'inactive session termination, idle timeout, high risk locations, public areas, endpoint devices, connection duration, maximum session length, high-risk applications',N'8.5 Guidance – (k) terminating inactive sessions after a defined period of inactivity, especially in high risk locations such as public or external areas outside the organisation''s security management or on user endpoint devices; (l) restricting connection duration times to provide additional security for high-risk applications and reduce the window of opportunity for unauthorised access',NULL),
  (242,N'PR-242',N'Capacity requirements identification',N'Identify the capacity requirements for information processing facilities, human resources, offices and other facilities, taking into account the business criticality of the systems and processes concerned, so that what each must be able to carry is known before demand tests it.',N'Know what capacity each critical system, team and facility is required to have.',N'capacity requirements, information processing facilities, human resources, offices, business criticality, requirement per system',N'8.6 Control; Guidance – capacity requirements for information processing facilities, human resources, offices and other facilities should be identified, taking into account the business criticality of the concerned systems and processes',NULL),
  (243,N'PR-243',N'Resource monitoring, tuning and detection',N'Monitor the use of resources and act on what it shows. System tuning and monitoring are applied to ensure and, where necessary, improve the availability and efficiency of systems; detective controls are put in place to indicate problems in due time; and managers, service and product owners monitor the utilisation of key system resources, paying particular attention to any resources with long procurement lead times or high costs.',N'Watch the utilisation, tune what is inefficient, and be told before it becomes an outage.',N'resource monitoring, utilisation, system tuning, availability and efficiency, detective controls, thresholds, long lead time resources, high cost resources, owners monitor',N'8.6 Control – the use of resources monitored and adjusted in line with current and expected capacity requirements; Guidance – system tuning and monitoring should be applied to ensure and, where necessary, improve the availability and efficiency of systems; detective controls should be put in place to indicate problems in due time; particular attention should be paid to any resources with long procurement lead times or high costs, and managers, service or product owners should monitor the utilization of key system resources',NULL),
  (244,N'PR-244',N'Capacity stress testing',N'Perform stress tests of systems and services to confirm that sufficient system capacity is available to meet peak performance requirements, rather than inferring capacity from normal running.',N'Prove the system carries its peak before the peak arrives.',N'stress test, peak performance, load testing, capacity confirmed, systems and services, before peak',N'8.6 Guidance – the organisation should perform stress-tests of systems and services to confirm that sufficient system capacity is available to meet peak performance requirements',NULL),
  (245,N'PR-245',N'Capacity projection and action',N'Project future capacity requirements and act on the projection. Projections take account of new business and system requirements and of current and projected trends in the organisation''s information processing capabilities; managers use capacity information to identify and avoid potential resource limitations and dependency on key personnel which can present a threat to system security or services, and plan appropriate action. Sufficient capacity is achieved by increasing capacity — hiring new personnel, obtaining new facilities or space, acquiring more powerful processing systems, memory and storage, or making use of cloud computing and its elasticity and scalability — or by reducing demand, through deletion of obsolete data, disposal of hardcopy records that have met their retention period, decommissioning of applications, systems, databases or environments, optimising batch processes and schedules, optimising application code or database queries, and denying or restricting bandwidth for non-critical resource-consuming services.',N'See the constraint coming, and decide whether to add capacity or cut demand.',N'capacity projection, new business requirements, trends, resource limitations, key personnel dependency, increase capacity, cloud elasticity, reduce demand, decommissioning, optimisation, bandwidth restriction',N'8.6 Guidance – projections of future capacity requirements should take account of new business and system requirements and current and projected trends; managers should use capacity information to identify and avoid potential resource limitations and dependency on key personnel and plan appropriate action; providing sufficient capacity can be achieved by increasing capacity (a)–(d) or by reducing demand (a)–(f)',NULL),
  (246,N'PR-246',N'Capacity management planning for mission critical systems',N'Consider a documented capacity management plan for mission critical systems, setting out the capacity requirements, the monitoring and thresholds in place, the projection horizon, the options available to add capacity or reduce demand, the lead times involved and the owner of each action.',N'Give the systems that cannot fail a written capacity plan.',N'capacity management plan, mission critical systems, documented, thresholds, projection horizon, options, lead times, owners',N'8.6 Guidance – a documented capacity management plan should be considered for mission critical systems',N'explicit ISO 27001 control'),
  (247,N'PR-247',N'Malware detection and repair tooling',N'Install and regularly update malware detection and repair software to scan computers and electronic storage media, and determine the placement and configuration of the tools on the basis of risk assessment outcomes, applying defence in depth where it would be most effective — malware detection at a network gateway across application protocols such as email, file transfer and web, as well as on user endpoint devices and servers — and taking account of the evasive techniques of attackers, such as the use of encrypted files to deliver malware or of encryption protocols to transmit it.',N'Put detection where it catches most, keep it current, and expect the attacker to try to hide.',N'malware detection and repair software, regularly updated, placement by risk, defence in depth, gateway, endpoints and servers, evasive techniques, encrypted files',N'8.7 Guidance – (f) installing and regularly updating malware detection and repair software to scan computers and electronic storage media; (g) determining the placement and configuration of malware detection and repair tools based on risk assessment outcomes and considering (1) defence in depth principles, (2) the evasive techniques of attackers',NULL),
  (248,N'PR-248',N'Scanning of incoming content and stored systems',N'Scan what arrives and what is already there. Regular scans are carried out that include scanning any data received over networks or via any form of electronic storage media for malware before use; scanning email and instant messaging attachments and downloads for malware before use, carried out at different places such as email servers and desktop computers and when entering the network of the organisation; and scanning webpages for malware when accessed. Regular automated validation of the software and data content of systems is conducted, especially for systems supporting critical business processes, and the presence of any unapproved files or unauthorised amendments is investigated.',N'Check everything that comes in, and periodically check that what is installed is what should be.',N'scan on receipt, network data, storage media, email attachments, instant messaging, downloads, web pages, multiple scan points, automated validation, unapproved files, unauthorised amendments',N'8.7 Guidance – (d) conducting regular automated validation of the software and data content of systems, especially for systems supporting critical business processes, investigating the presence of any unapproved files or unauthorized amendments; (f)(1) scanning any data received over networks or via any form of electronic storage media before use, (2) scanning email and instant messaging attachments and downloads before use at different places, (3) scanning webpages for malware when accessed',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (249,N'PR-249',N'Preventive controls around malware entry',N'Reduce the ways malware gets in and takes hold. Rules and controls prevent or detect the use of unauthorised software, such as application allowlisting; controls prevent or detect the use of known or suspected malicious websites, such as blocklisting; vulnerabilities that can be exploited by malware are reduced through technical vulnerability management; protective measures are established against the risks associated with obtaining files and software from or via external networks or on any other medium; care is taken to protect against the introduction of malware during maintenance and emergency procedures, which can bypass normal controls; and environments where catastrophic consequences can occur are isolated.',N'Close the routes in, and quarantine what would be catastrophic to lose.',N'application allowlisting, unauthorised software, website blocklisting, vulnerability reduction, files from external networks, maintenance bypass, emergency procedures, isolation of critical environments',N'8.7 Guidance – (a) implementing rules and controls that prevent or detect the use of unauthorized software, e.g. application allowlisting; (b) implementing controls that prevent or detect the use of known or suspected malicious websites, e.g. blocklisting; (c) reducing vulnerabilities that can be exploited by malware; (e) establishing protective measures against risks associated with obtaining files and software either from or via external networks or on any other medium; (h) taking care to protect against the introduction of malware during maintenance and emergency procedures, which can bypass normal controls against malware; (k) isolating environments where catastrophic consequences can occur',NULL),
  (250,N'PR-250',N'Malware protection procedures, responsibilities and recovery',N'Define procedures and responsibilities to deal with protection against malware on systems, including training in their use, reporting and recovering from malware attacks; implement a process to authorise the temporary or permanent disabling of some or all measures against malware, with exception approval authorities, documented justification and a review date, which can be necessary when the protection causes disruption to normal operations; and prepare appropriate business continuity plans for recovering from malware attacks, including all necessary data and software backup, both online and offline, and recovery measures.',N'Say who does what, allow disabling only by exception, and be able to recover.',N'malware procedures, responsibilities, training in use, reporting, recovery, disabling protection, exception approval, justification, review date, continuity plans, online and offline backup',N'8.7 Guidance – (i) implementing a process to authorize temporarily or permanently disable some or all measures against malware, including exception approval authorities, documented justification and review date; (j) preparing appropriate business continuity plans for recovering from malware attacks, including all necessary data and software backup (including both online and offline backup) and recovery measures; (l) defining procedures and responsibilities to deal with protection against malware on systems, including training in their use, reporting and recovering from malware attacks',NULL),
  (251,N'PR-251',N'Malware awareness and threat information',N'Support the technical controls with people and current knowledge. Awareness or training is provided to all users on how to identify and potentially mitigate the receipt, sending or installation of malware-infected emails, files or programs; procedures are implemented to collect information about new malware regularly, such as subscribing to mailing lists or reviewing relevant websites; and information relating to malware, such as warning bulletins, is verified as coming from qualified and reputable sources, such as reliable internet sites or suppliers of malware detection software, and as accurate and informative, with what is collected used to keep the awareness and training current.',N'Keep users able to spot it, and keep the organisation informed from sources worth trusting.',N'malware awareness, identify infected emails, new malware information, mailing lists, warning bulletins, qualified and reputable sources, accuracy verified, training kept current',N'8.7 Guidance – (m) providing awareness or training to all users on how to identify and potentially mitigate the receipt, sending or installation of malware infected emails, files or programs; (n) implementing procedures to regularly collect information about new malware; (o) verifying that information relating to malware comes from qualified and reputable sources and is accurate and informative',NULL),
  (252,N'PR-252',N'Vulnerability management roles and information sources',N'Define and establish the roles and responsibilities associated with technical vulnerability management, including vulnerability monitoring, vulnerability risk assessment, updating, asset tracking and any coordination responsibilities required; and, for the software and other technologies in the asset inventory, identify the information resources that will be used to identify relevant technical vulnerabilities and maintain awareness about them, updating that list as the inventory changes or as new or useful resources are found. An accurate inventory of assets is a prerequisite, including the software vendor, software name, version numbers, current state of deployment and the persons responsible for the software.',N'Know who does what, what you run, and where you will hear about its weaknesses.',N'vulnerability roles, monitoring, risk assessment, updating, asset tracking, coordination, information resources, vendor name version deployment, responsible person, inventory prerequisite',N'8.8 Guidance – Identifying technical vulnerabilities: an accurate inventory of assets is a prerequisite, including software vendor, software name, version numbers, current state of deployment and persons responsible; (a) defining and establishing roles and responsibilities including vulnerability monitoring, risk assessment, updating, asset tracking and coordination; (b) identifying information resources used to identify relevant technical vulnerabilities and maintaining awareness, updating the list as the inventory changes',NULL),
  (253,N'PR-253',N'Vulnerability identification through scanning and testing',N'Find the vulnerabilities rather than wait for them. Vulnerability scanning tools suitable for the technologies in use are used to identify vulnerabilities and to verify whether patching was successful; planned, documented and repeatable penetration tests or vulnerability assessments are conducted by competent and authorised persons, with caution because such activities can lead to a compromise of the security of the system; the usage of third-party libraries and source code is tracked for vulnerabilities; and suppliers of information systems, including their components, are required to ensure vulnerability reporting, handling and disclosure, with the requirements in the applicable contracts.',N'Scan, test and track what others wrote, and make suppliers tell you.',N'vulnerability scanning, suitable for the technology, patch verification, penetration test, vulnerability assessment, competent and authorised, third-party libraries, dependency tracking, supplier disclosure',N'8.8 Guidance – (c) requiring suppliers of information system to ensure vulnerability reporting, handling and disclosure, including the requirements in applicable contracts; (d) using vulnerability scanning tools suitable for the technologies in use to identify vulnerabilities and verify whether patching was successful; (e) conducting planned, documented and repeatable penetration tests or vulnerability assessments by competent and authorised persons, exercising caution; (f) tracking the usage of third-party libraries and source code for vulnerabilities',NULL),
  (254,N'PR-254',N'Vulnerability reporting and disclosure',N'Be able to detect and receive vulnerability reports about the organisation''s own products and services. Procedures and capabilities are developed to detect the existence of vulnerabilities in the organisation''s products and services, including any external component used in them, and to receive vulnerability reports from internal or external sources; a public point of contact is provided as part of a topic-specific policy on vulnerability disclosure so that researchers and others can report issues; vulnerability reporting procedures and online reporting forms are established, and use is made of appropriate threat intelligence or information sharing forums; bug bounty programmes are considered as an incentive; and information is shared with competent industry bodies and other interested parties.',N'Give researchers somewhere to report, and be ready to act on what arrives.',N'vulnerability disclosure policy, public point of contact, reporting form, external reports, own products and services, external components, bug bounty, industry bodies, information sharing',N'8.8 Guidance – the organisation should develop procedures and capabilities to (a) detect the existence of vulnerabilities in its products and services including any external component used, (b) receive vulnerability reports from internal or external sources; provide a public point of contact as part of a topic-specific policy on vulnerability disclosure; establish vulnerability reporting procedures and online reporting forms; make use of threat intelligence or information sharing forums; consider bug bounty programmes; share information with competent industry bodies or other interested parties',NULL),
  (255,N'PR-255',N'Vulnerability evaluation and prioritisation',N'Evaluate what is found before acting on it. Reports are analysed and verified to determine what response and remediation activity is needed; once a potential technical vulnerability has been identified, the associated risks and the actions to be taken are identified, which can involve updating vulnerable systems or applying other controls; and care is taken in reviewing and acting on vulnerability reports, because vulnerability scanning does not fully account for defence in depth and can report components as vulnerable where the composite countermeasure is not.',N'Verify the finding, weigh the risk, then decide what to do.',N'analyse and verify reports, false positives, associated risks, actions to be taken, prioritisation, defence in depth masking, composite countermeasure, care in acting',N'8.8 Guidance – Evaluating technical vulnerabilities: (a) analyse and verify reports to determine what response and remediation activity is needed; (b) once a potential technical vulnerability has been identified, identifying the associated risks and the actions to be taken; Other information – vulnerability scanning does not fully account for defence in depth, and the organisation should take care in reviewing and acting on vulnerability reports',NULL),
  (256,N'PR-256',N'Software update and remediation management',N'Operate a software update management process so that the most up-to-date approved patches and application updates are installed for all authorised software, with timely action in response to identified vulnerabilities against a defined timeline; action taken either through change management or, where urgency requires, through incident response procedures; updates taken only from legitimate sources, whether internal or external; updates tested and evaluated before installation so that they are effective and do not cause intolerable side effects, weighing the risk of the vulnerability against the risk of installing the update; systems at high risk addressed first; remediation developed, tested to confirm it is effective, and its authenticity verifiable. Where changes to software are necessary, the original software is retained and the changes applied to a designated copy, with all changes fully tested and documented so they can be reapplied to future upgrades, and validated by an independent evaluation body if required. For acquired software where the vendor offers automatic updates, the organisation decides whether to use them.',N'Patch deliberately: from a legitimate source, tested, highest risk first, with a decision on automation.',N'software update management, timeline to react, change management or incident route, legitimate sources, tested before installation, side effects, high risk first, remediation tested, authenticity verified, original retained, designated copy, automatic updates decision',N'8.8 Guidance – a software update management process should be implemented; if changes are necessary the original software should be retained and changes applied to a designated copy, fully tested and documented, validated by an independent evaluation body if required; (a) taking appropriate and timely action and defining a timeline to react; (b) carrying out the action according to change management or incident response procedures depending on urgency; (c) only using updates from legitimate sources; (d) testing and evaluating updates before installation; (e) addressing systems at high risk first; (f) develop remediation; (g) test to confirm effectiveness; (h) provide mechanisms to verify the authenticity of remediation; for acquired software, deciding whether to use vendor automatic updates',N'explicit ISO 27001 control');
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (257,N'PR-257',N'Alternative controls where no update can be applied',N'Have something to do when patching is not possible. Where no update is available or the update cannot be installed, other controls are considered: applying any workaround suggested by the software vendor or other relevant sources; turning off services or capabilities related to the vulnerability; adapting or adding access controls such as firewalls at network borders; shielding vulnerable systems, devices or applications from attack through deployment of suitable traffic filters, sometimes called virtual patching; increasing monitoring to detect actual attacks; and raising awareness of the vulnerability.',N'When you cannot patch, reduce the exposure by other means and watch it.',N'no patch available, vendor workaround, disable service, firewall rules, network borders, virtual patching, traffic filters, increased monitoring, awareness of the vulnerability',N'8.8 Guidance – (i) if no update is available or the update cannot be installed, considering other controls such as (1) applying any workaround suggested by the software vendor or other relevant sources, (2) turning off services or capabilities related to the vulnerability, (3) adapting or adding access controls at network borders, (4) shielding vulnerable systems, devices or applications through deployment of suitable traffic filters, sometimes called virtual patching, (5) increasing monitoring to detect actual attacks, (6) raising awareness of the vulnerability',N'explicit ISO 27001 control'),
  (258,N'PR-258',N'Vulnerability process logging, evaluation and alignment',N'Keep the process accountable and connected. An audit log is kept for all steps undertaken in technical vulnerability management; the process is regularly monitored and evaluated to ensure its effectiveness and efficiency; it is aligned with incident management activities, communicating data on vulnerabilities to the incident response function and providing technical procedures to be carried out in case an incident occurs; and where a cloud service is used, technical vulnerability management of the provider''s resources is ensured by the provider, with its responsibilities part of the cloud service agreement including reporting of its actions, while the customer remains responsible for vulnerability management of its own assets used for the service.',N'Log the whole process, check it works, and join it to incident response and the cloud agreement.',N'audit log of steps, process monitored and evaluated, effectiveness and efficiency, alignment with incident management, cloud provider responsibility, cloud agreement, shared responsibility, customer assets',N'8.8 Other considerations – an audit log should be kept for all steps undertaken in technical vulnerability management; the process should be regularly monitored and evaluated to ensure its effectiveness and efficiency; the process should be aligned with incident management activities; where a cloud service is used, technical vulnerability management of cloud service provider resources should be ensured by the provider, with responsibilities part of the cloud service agreement including reporting, while the customer is responsible for its own assets',NULL),
  (259,N'PR-259',N'Configuration management process and enforcement',N'Define and implement processes and tools to enforce the defined configurations, including security configurations, for hardware, software, services such as cloud services, and networks — for newly installed systems as well as for operational systems over their lifetime — with roles, responsibilities and procedures in place to ensure satisfactory control of all configuration changes.',N'Have a way of making the intended configuration actually hold, from build through operation.',N'configuration management process, enforcement tools, hardware software services networks, cloud services, new and operational systems, roles and responsibilities, control of changes',N'8.9 Control; Guidance – General: the organisation should define and implement processes and tools to enforce the defined configurations for hardware, software, services and networks, for newly installed systems as well as for operational systems over their lifetime; roles, responsibilities and procedures should be in place to ensure satisfactory control of all configuration changes',NULL),
  (260,N'PR-260',N'Secure configuration templates',N'Define standard templates for the secure configuration of hardware, software, services and networks, using publicly available guidance such as pre-defined templates from vendors and independent security organisations, considering the level of protection needed to determine a sufficient level of security, supporting the organisation''s information security policy, topic-specific policies, standards and other security requirements, and considering the feasibility and applicability of security configurations in the organisation''s context. The templates address minimising the number of identities with privileged or administrator level access rights; disabling unnecessary, unused or insecure identities; disabling or restricting unnecessary functions and services; restricting access to powerful utility programs and host parameter settings; synchronising clocks; changing vendor default authentication information immediately after installation and reviewing other important default security-related parameters; invoking time-out facilities that automatically log off devices after a predetermined period of inactivity; and verifying that licence requirements have been met. Templates are reviewed periodically and updated when new threats or vulnerabilities need to be addressed or new software or hardware versions are introduced.',N'Write down what a securely configured system looks like, and keep it current.',N'secure configuration template, hardening baseline, vendor and independent guidance, level of protection, privileged identities minimised, unused identities disabled, unnecessary services, utility programs, clock synchronisation, default passwords changed, inactivity timeout, licence verification, periodic review',N'8.9 Guidance – Standard templates: templates should be defined (a) using publicly available guidance, (b) considering the level of protection needed, (c) supporting the organisation''s policies, standards and other security requirements, (d) considering feasibility and applicability in context; templates reviewed periodically and updated for new threats, vulnerabilities or versions; considerations (a)–(h)',NULL),
  (261,N'PR-261',N'Configuration recording and change control',N'Record the established configurations of hardware, software, services and networks and maintain a log of all configuration changes, storing those records securely, whether as a configuration database or as configuration templates. Changes to configurations follow the change management process. Configuration records contain, as relevant, up-to-date owner or point of contact information for the asset, the date of the last change of configuration, the version of the configuration template, and the relation to the configurations of other assets.',N'Know what each system is configured as, what changed and when, and who owns it.',N'configuration records, change log, securely stored, configuration database, templates, change management, owner and contact, date of last change, template version, relation to other assets',N'8.9 Guidance – Managing configurations: established configurations should be recorded and a log maintained of all configuration changes, securely stored, achieved through configuration databases or configuration templates; changes should follow the change management process; configuration records can contain (a) owner or point of contact, (b) date of the last change, (c) version of configuration template, (d) relation to configurations of other assets',NULL),
  (262,N'PR-262',N'Configuration monitoring and deviation correction',N'Monitor configurations with a comprehensive set of system management tools — maintenance utilities, remote support, enterprise management tools, backup and restore software — and review them on a regular basis to verify configuration settings, evaluate password strengths and assess activities performed, comparing actual configurations with the defined target templates. Any deviations are addressed, either by automatic enforcement of the defined target configuration or by manual analysis of the deviation followed by corrective actions.',N'Compare what is running against what was intended, and correct the difference.',N'configuration monitoring, system management tools, regular review, verify settings, password strength, drift, comparison with target template, automatic enforcement, manual analysis, corrective action',N'8.9 Guidance – Monitoring configurations: configurations should be monitored with a comprehensive set of system management tools and reviewed on a regular basis to verify configuration settings, evaluate password strengths and assess activities performed; actual configurations can be compared with the defined target templates; any deviations should be addressed either by automatic enforcement of the defined target configuration or by manual analysis of the deviation followed by corrective actions',NULL),
  (263,N'PR-263',N'Protection of configuration templates and records',N'Treat configuration templates and targets as information that needs protecting, since they can be confidential and should be protected from unauthorised access accordingly, along with the configuration records and the system documentation that describes hardware and software configuration.',N'The hardening baseline is a map of the defences; keep it restricted.',N'configuration templates confidential, targets protected, unauthorised access, configuration records, system documentation, classification, access restricted',N'8.9 Other information – configuration templates and targets can be confidential information and should be protected from unauthorized access accordingly; documentation for systems often records details about the configuration of both hardware and software',NULL),
  (264,N'PR-264',N'Deletion when information is no longer required',N'Delete information stored in information systems, devices or any other storage media when it is no longer required, so that sensitive information is not kept for longer than it is needed and the risk of undesirable disclosure is reduced. Deletion is performed in accordance with the topic-specific policy on data retention and takes into consideration the relevant legislation and regulations, and is triggered both by the expiry of the retention period and by requests such as a subject access request.',N'Get rid of information once it has served its purpose, on the retention policy''s terms.',N'delete when no longer required, retention policy, legislation and regulations, not kept longer than needed, undesirable disclosure, subject request, expiry of retention',N'8.10 Control; Purpose; Guidance – General: sensitive information should not be kept for longer than it is required to reduce the risk of undesirable disclosure; Deletion methods: in accordance with the organisation''s topic-specific policy on data retention and taking into consideration relevant legislation and regulations, sensitive information should be deleted when no longer required',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (265,N'PR-265',N'Deletion method selection and execution',N'Select and apply a deletion method in accordance with business requirements and taking into consideration relevant laws and regulations — for example electronic overwriting or cryptographic erasure — and delete by configuring systems to securely destroy information when no longer required, deleting obsolete versions, copies and temporary files wherever they are located, using approved secure deletion software so that information cannot be recovered with specialist recovery or forensic tools, using approved certified providers of secure disposal services, and using disposal mechanisms appropriate for the type of storage media, such as degaussing magnetic media. Deletion processes are automated in accordance with the topic-specific policies where available and applicable.',N'Choose a method that actually works on that medium, and let the system do it.',N'deletion method, electronic overwriting, cryptographic erasure, automated destruction, obsolete versions and copies, temporary files, approved deletion software, certified disposal providers, degaussing, media appropriate',N'8.10 Guidance – (a) selecting a deletion method in accordance with business requirements and taking into consideration relevant laws and regulations; Deletion methods (a) configuring systems to securely destroy information when no longer required, (b) deleting obsolete versions, copies and temporary files wherever they are located, (c) using approved, secure deletion software, (d) using approved, certified providers of secure disposal services, (e) using disposal mechanisms appropriate for the type of storage media; these deletion processes should be automated in accordance with topic-specific policies, when available and applicable',NULL),
  (266,N'PR-266',N'Evidence and records of deletion',N'Record the results of deletion as evidence, and where service suppliers of information deletion are used, obtain evidence of information deletion from them. Depending on the sensitivity of the information deleted, logs track or verify that the deletion processes have happened, and an official record of information deletion is kept because it is useful when analysing the cause of a possible information leakage event.',N'Be able to show what was deleted, when and by what means.',N'evidence of deletion, results recorded, supplier certificate of deletion, deletion logs, verification, official record, leakage investigation',N'8.10 Guidance – (b) recording the results of deletion as evidence; (c) when using service suppliers of information deletion, obtaining evidence of information deletion from them; depending on the sensitivity of information deleted, logs can track or verify that these deletion processes have happened; an official record of information deletion is useful when analysing the cause of a possible information leakage event',N'merge with PR-267'),
  (267,N'PR-267',N'Deletion by third parties and cloud services',N'Where third parties store the organisation''s information on its behalf, include requirements on information deletion in the third-party agreements so that deletion is enforced during and upon termination of those services. Where cloud services are used, verify whether the deletion method provided by the cloud service provider is acceptable and, if so, use it, or otherwise request that the provider delete the information.',N'Make deletion an obligation of whoever holds the information, and check their method works.',N'third-party agreements, deletion requirements, during and upon termination, cloud service provider deletion method, acceptability verified, request deletion, evidence from provider',N'8.10 Guidance – where third parties store the organisation''s information on its behalf, the organisation should consider the inclusion of requirements on information deletion into the third-party agreements to enforce it during and upon termination of such services; where cloud services are used, the organisation should verify if the deletion method provided by the cloud service provider is acceptable and, if it is the case, use it, or request that the cloud service provider delete the information',NULL),
  (268,N'PR-268',N'Deletion from devices and equipment leaving the organisation',N'Protect sensitive information on equipment that leaves the organisation. To avoid unintentional exposure when equipment is sent back to vendors, sensitive information is protected by removing auxiliary storage such as hard disk drives and memory before the equipment leaves the organisation''s premises; and, recognising that secure deletion of some devices such as smartphones can only be achieved through destruction or through functions embedded in the device such as restore factory settings, the appropriate method is chosen according to the classification of information handled by such devices.',N'Take the storage out, or destroy the device, before it goes back to the vendor.',N'equipment returned to vendor, auxiliary storage removed, hard disk drives, memory modules, before leaving premises, smartphones, factory reset, destruction, method by classification',N'8.10 Guidance – to avoid the unintentional exposure of sensitive information when equipment is being sent back to vendors, sensitive information should be protected by removing auxiliary storages and memory before equipment leaves the organisation''s premises; considering that the secure deletion of some devices can only be achieved through destruction or using the functions embedded in these devices, the organisation should choose the appropriate method according to the classification of information handled by such devices; control measures described in 7.14 should be applied to physically destroy the storage device and simultaneously delete the information it contains',NULL),
  (269,N'PR-269',N'Selection of masking, pseudonymization and anonymization',N'Use data masking in accordance with the topic-specific policy on access control and other related topic-specific policies and business requirements, taking applicable legislation into consideration. Where the protection of sensitive data such as personally identifiable information is a concern, consider hiding such data using techniques such as data masking, pseudonymization or anonymization, which can hide PII, disguise the true identity of PII principals or other sensitive information, and disconnect the link between PII and the identity of the PII principal. Additional masking techniques include encryption requiring authorised users to hold a key, nulling or deleting characters, varying numbers and dates, substitution of one value for another, and replacing values with their hash.',N'Decide where sensitive data should be hidden rather than shown, and by which technique.',N'data masking, pseudonymization, anonymization, encryption, nulling characters, varying numbers and dates, substitution, hashing, access control policy, applicable legislation, PII',N'8.11 Control; Guidance – where the protection of sensitive data (e.g. PII) is a concern, the organisation should consider hiding such data by using techniques such as data masking, pseudonymization or anonymization; additional techniques for data masking include (a) encryption, (b) nulling or deleting characters, (c) varying numbers and dates, (d) substitution, (e) replacing values with their hash',NULL),
  (270,N'PR-270',N'Verification that data is adequately de-identified',N'Verify, when using pseudonymization or anonymization techniques, that the data has been adequately pseudonymized or anonymized. Data anonymization considers all the elements of the sensitive information to be effective, because a person can be identified even where directly identifying data is anonymised, through the presence of further data that allows indirect identification. Anonymization irreversibly alters PII so that the principal can no longer be identified directly or indirectly, whereas pseudonymization replaces identifying information with an alias and knowledge of the algorithm — the additional information — allows at least some identification, so that additional information is kept separate and protected. Hash functions used to anonymize PII are always combined with a salt function to prevent enumeration attacks.',N'Check that what you call anonymous actually is, including by indirect identification.',N'verification of de-identification, indirect identification, quasi-identifiers, re-identification risk, anonymization irreversible, pseudonymization alias, additional information kept separate, salted hash, enumeration attacks',N'8.11 Guidance – when using pseudonymization or anonymization techniques, it should be verified that data has been adequately pseudonymized or anonymized; data anonymization should consider all the elements of the sensitive information to be effective; Other information – anonymization irreversibly alters PII so the principal can no longer be identified directly or indirectly; pseudonymization replaces identifying information with an alias, and the additional information should be kept separate and protected; hash functions should always be combined with a salt function to prevent enumeration attacks',NULL),
  (271,N'PR-271',N'Masking design in applications and queries',N'Design what each user sees. Not all users are granted access to all data, so queries and masks are designed to show only the minimum required data to the user; where some data should not be visible for some records out of a set, a mechanism for obfuscation of data is designed and implemented so that partially obfuscated data is presented and the full data can be accessed only by staff with specific roles where it contains useful information; where data are obfuscated, the PII principal is given the possibility to require that users cannot see that the data are obfuscated; and any legal or regulatory requirements are met, such as requirements to mask payment card information during processing or storage. PII in resource identifiers and their attributes, such as file names and URLs, is either avoided or appropriately anonymized.',N'Show the minimum, hide the rest, and sometimes hide that anything is hidden.',N'minimum required data, query and mask design, record-level obfuscation, role-based reveal, obfuscation of the obfuscation, payment card masking, legal requirements, PII in file names and URLs',N'8.11 Guidance – the following should be considered when implementing data masking techniques: (a) not granting all users access to all data, therefore designing queries and masks in order to show only the minimum required data; (b) designing and implementing a mechanism for obfuscation of data where some data should not be visible for some records; (c) giving the PII principal the possibility to require that users cannot see if the data are obfuscated; (d) any legal or regulatory requirements, e.g. requiring the masking of payment cards'' information during processing or storage; Other information – PII in resource identifiers and their attributes should be either avoided or appropriately anonymized',NULL),
  (272,N'PR-272',N'Governing the use of masked and de-identified data',N'Govern the processed data once it has been masked, pseudonymized or anonymized: the level of strength of the masking, pseudonymization or anonymization is set according to the usage of the processed data; access controls apply to the processed data; agreements or restrictions govern its usage; collating the processed data with other information in order to identify the PII principal is prohibited; and track is kept of providing and receiving the processed data.',N'De-identified is not unowned — control its strength, its use and where it goes.',N'strength by usage, access controls on processed data, usage agreements and restrictions, no re-identification, prohibition on collating, tracking provision and receipt, recipients recorded',N'8.11 Guidance – the following should be considered when using data masking, pseudonymization or anonymization: (a) level of strength according to the usage of the processed data; (b) access controls to the processed data; (c) agreements or restrictions on usage of the processed data; (d) prohibiting collating the processed data with other information in order to identify the PII principal; (e) keeping track of providing and receiving the processed data',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (273,N'PR-273',N'Identification of information to protect and leakage channels',N'Reduce the risk of data leakage by identifying and classifying the information to protect against leakage — such as personal information, pricing models and product designs — and monitoring the channels through which data can leak, such as email, file transfers, mobile devices and portable storage devices, acting to prevent information from leaking, for example by quarantining emails containing sensitive information.',N'Know what must not leave and by which route it would go.',N'information to protect, classification, personal information, pricing models, product designs, leakage channels, email, file transfer, mobile devices, portable storage, quarantine',N'8.12 Control; Guidance – the organisation should consider the following to reduce the risk of data leakage: (a) identifying and classifying information to protect against leakage, (b) monitoring channels of data leakage, (c) acting to prevent information from leaking',NULL),
  (274,N'PR-274',N'Data leakage prevention tooling',N'Use data leakage prevention tools to identify and monitor sensitive information at risk of unauthorised disclosure, including in unstructured data on a user''s system; to detect the disclosure of sensitive information, such as when information is uploaded to untrusted third-party cloud services or sent via email; and to block user actions or network transmissions that expose sensitive information, such as preventing the copying of database entries into a spreadsheet.',N'Deploy tooling that can see the sensitive data, notice it moving, and stop it.',N'data leakage prevention tools, identify sensitive information, unstructured data, detect disclosure, untrusted cloud services, email, block user actions, block transmissions, database extraction',N'8.12 Guidance – data leakage prevention tools should be used to (a) identify and monitor sensitive information at risk of unauthorized disclosure, (b) detect the disclosure of sensitive information, (c) block user actions or network transmissions that expose sensitive information',N'explicit ISO 27001 control'),
  (275,N'PR-275',N'Restriction and approval of data export',N'Determine whether it is necessary to restrict a user''s ability to copy and paste or upload data to services, devices and storage media outside the organisation and, where it is, implement technology such as data leakage prevention tools or the configuration of existing tools that allow users to view and manipulate data held remotely but prevent copy and paste outside the organisation''s control. Where data export is required, the data owner is allowed to approve the export and users are held accountable for their actions; and taking screenshots or photographs of the screen is addressed through terms and conditions of use, training and auditing.',N'Stop the copy where you can, approve it where you must, and cover the camera by rule.',N'copy and paste restriction, upload restriction, view without extract, remote data manipulation, export approval by data owner, user accountability, screenshots, photographs of screen, terms and conditions, training, auditing',N'8.12 Guidance – the organisation should determine if it is necessary to restrict a user''s ability to copy and paste or upload data to services, devices and storage media outside of the organisation, and if so implement technology such as data leakage prevention tools or configuration of existing tools that allow users to view and manipulate data held remotely but prevent copy and paste outside the organisation''s control; if data export is required, the data owner should be allowed to approve the export and hold users accountable for their actions; taking screenshots or photographs of the screen should be addressed through terms and conditions of use, training and auditing',NULL),
  (276,N'PR-276',N'Protection of backed-up sensitive information',N'Where data is backed up, take care that sensitive information is protected, using measures such as encryption, access control and physical protection of the storage media holding the backup, so that the backup copy does not become the easier route to the information.',N'The backup holds the same information; protect it to the same standard.',N'backup protection, encryption of backups, access control, physical protection of backup media, sensitive information in backups, offsite copies',N'8.12 Guidance – where data is backed up, care should be taken to ensure sensitive information is protected using measures such as encryption, access control and physical protection of the storage media holding the backup',NULL),
  (277,N'PR-277',N'Legal basis and limits of leakage monitoring',N'Consider the legal position before deploying data leakage prevention, because such tooling inherently involves monitoring personnel''s communications and online activities and, by extension, external party messages, and a variety of legislation relating to privacy, data protection, employment, interception of data and telecommunications applies to monitoring and data processing in this context. Data leakage prevention is supported by standard security controls such as the topic-specific policies on access control and on secure document management.',N'Settle the legality and the disclosure before the tool starts reading messages.',N'legal concerns, monitoring of communications, online activities, external party messages, privacy legislation, employment law, interception, telecommunications, disclosure to personnel, supported by access control policy',N'8.12 Other information – data leakage prevention inherently involves monitoring personnel''s communications and online activities, and by extension external party messages, which raises legal concerns that should be considered prior to deploying data leakage prevention tools; there is a variety of legislation relating to privacy, data protection, employment, interception of data and telecommunications applicable to monitoring and data processing in this context; data leakage prevention can be supported by standard security controls such as topic-specific policies on access control and secure document management',N'explicit ISO 27001 control'),
  (278,N'PR-278',N'Deception measures against adversary intelligence',N'Consider data leakage prevention as protection against the intelligence actions of an adversary seeking confidential or secret information — geopolitical, human, financial, commercial, scientific or otherwise — which may be of interest for espionage or critical for the community, orienting actions to confuse the adversary''s decisions, for example by replacing authentic information with false information, either as an independent action or in response to the adversary''s intelligence actions, such as reverse social engineering or the use of honeypots to attract attackers.',N'Where an adversary is collecting, consider giving them something that misleads.',N'adversary intelligence, espionage, confuse decisions, false information, deception, reverse social engineering, honeypots, authorised and lawful, scope agreed',N'8.12 Guidance – data leakage prevention should also be considered to protect against the intelligence actions of an adversary from obtaining confidential or secret information which can be of interest for espionage or can be critical for the community; the actions should be oriented to confuse the adversary''s decisions, for example by replacing authentic information with false information, either as an independent action or as response to the adversary''s intelligence actions; examples are reverse social engineering or the use of honeypots',N'explicitly unique to ISO 27001'),
  (279,N'PR-279',N'Backup policy and facilities',N'Establish a topic-specific policy on backup that addresses the organisation''s data retention and information security requirements, and provide adequate backup facilities to ensure that all essential information and software can be recovered following an incident, a failure or the loss of storage media.',N'Say what must be backed up and how long it is kept, and have the means to do it.',N'backup policy, data retention requirements, information security requirements, adequate backup facilities, essential information and software, recovery after incident or failure, loss of storage media',N'8.13 Control; Guidance – a topic-specific policy on backup should be established to address the organisation''s data retention and information security requirements; adequate backup facilities should be provided to ensure that all essential information and software can be recovered following an incident or failure or loss of storage media',NULL),
  (280,N'PR-280',N'Backup plan design',N'Develop and implement plans for how the organisation will back up information, software and systems to address the backup policy. The plan design produces accurate and complete records of the backup copies and documented restoration procedures; reflects the business requirements such as the recovery point objective, the security requirements of the information involved and its criticality to continued operation, in the extent and frequency of backups, whether full or differential; stores the backups in a safe and secure remote location at a sufficient distance to escape damage from a disaster at the main site; gives backup information physical and environmental protection consistent with the standards applied at the main site; protects backups by encryption according to the identified risks; and takes care that inadvertent data loss is detected before backup is taken.',N'Design the backup around the recovery point, the criticality and the distance from the disaster.',N'backup plan, records of copies, restoration procedures documented, recovery point objective, criticality, full or differential, frequency, remote location, sufficient distance, physical and environmental protection, encryption, data loss detected before backup',N'8.13 Guidance – plans should be developed and implemented for how the organisation will back up information, software and systems; when designing a backup plan, the following should be taken into consideration: (a) producing accurate and complete records of the backup copies and documented restoration procedures, (b) reflecting the business requirements, the security requirements of the information involved and the criticality of the information in the extent and frequency of backups, (c) storing the backups in a safe and secure remote location at a sufficient distance, (d) giving backup information an appropriate level of physical and environmental protection consistent with the standards applied at the main site, (f) protecting backups by means of encryption according to the identified risks, (g) taking care to ensure that inadvertent data loss is detected before backup is taken',N'merge with PR-279');
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (281,N'PR-281',N'Backup execution monitoring',N'Have operational procedures monitor the execution of backups and address failures of scheduled backups, to ensure the completeness of backups according to the backup policy.',N'Watch the backups run, and chase the ones that did not.',N'backup execution monitoring, scheduled backups, failures addressed, completeness, operational procedures, missed backup, rerun',N'8.13 Guidance – operational procedures should monitor the execution of backups and address failures of scheduled backups to ensure completeness of backups according to the topic-specific policy on backups',NULL),
  (282,N'PR-282',N'Backup and restoration testing',N'Test backup media regularly to ensure they can be relied on for emergency use, testing the ability to restore backed-up data onto a test system rather than by overwriting the original storage media, in case the backup or restoration process fails and causes irreparable data damage or loss. Backup measures for individual systems and services are regularly tested to ensure they meet the objectives of the incident response and business continuity plans, combined with a test of the restoration procedures and checked against the restoration time required by the business continuity plan; and for critical systems and services the backup measures cover all systems information, applications and data necessary to recover the complete system in the event of a disaster.',N'Prove the restore works, onto a test system, within the time the continuity plan assumes.',N'backup media testing, restoration testing, test system not overwriting original, meets continuity objectives, restoration time, recovery time objective, critical systems, complete system recovery',N'8.13 Guidance – (e) regularly testing backup media to ensure that they can be relied on for emergency use when necessary; testing the ability to restore backed-up data onto a test system, not by overwriting the original storage media in case the backup or restoration process fails and causes irreparable data damage or loss; backup measures for individual systems and services should be regularly tested to ensure that they meet the objectives of incident response and business continuity plans, combined with a test of the restoration procedures and checked against the restoration time required by the business continuity plan; in the case of critical systems and services, backup measures should cover all systems information, applications and data necessary to recover the complete system in the event of a disaster',NULL),
  (283,N'PR-283',N'Backup of information in cloud services',N'Take backup copies of the organisation''s information, applications and systems in the cloud service environment when a cloud service is used, and determine whether and how the requirements for backup are fulfilled when using the information backup service provided as part of the cloud service.',N'Cloud data still needs a backup, and the provider''s own service may not be it.',N'cloud backup, information applications and systems in cloud, provider backup service, requirements fulfilled, independent copy, portability, verification',N'8.13 Guidance – when the organisation uses a cloud service, backup copies of the organisation''s information, applications and systems in the cloud service environment should be taken; the organisation should determine if and how requirements for backup are fulfilled when using the information backup service provided as part of the cloud service',NULL),
  (284,N'PR-284',N'Backup retention and expiry',N'Determine the retention period for essential business information, taking into account any requirement for retention of archive copies, and consider the deletion of information in storage media used for backup once the information''s retention period expires, taking legislation and regulations into consideration.',N'Decide how long the backup keeps it, and delete when the period ends.',N'backup retention period, essential business information, archive copies, deletion from backup media, retention expiry, legislation and regulations',N'8.13 Guidance – the retention period for essential business information should be determined, taking into account any requirement for retention of archive copies; the organisation should consider the deletion of information in storage media used for backup once the information''s retention period expires and should take into consideration legislation and regulations',N'merge with PR-280'),
  (285,N'PR-285',N'Availability requirements and redundant architecture',N'Identify the requirements for the availability of business services and information systems, and design and implement a systems architecture with appropriate redundancy to meet those requirements. Redundancy can be introduced by duplicating information processing facilities in part or in their entirety, whether spare components or two of everything.',N'Know what availability is required, then build the architecture that delivers it.',N'availability requirements, business services, information systems, systems architecture, redundancy, duplicated facilities, spare components, partial or full duplication',N'8.14 Control; Guidance – the organisation should identify requirements for the availability of business services and information systems; the organisation should design and implement systems architecture with appropriate redundancy to meet these requirements; redundancy can be introduced by duplicating information processing facilities in part or in their entirety',NULL),
  (286,N'PR-286',N'Activation procedures for redundant components',N'Plan and implement procedures for the activation of redundant components and processing facilities, establishing whether they are always activated or activated in case of emergency, automatically or manually, and ensure that mechanisms are in place to alert the organisation to any failure in the information processing facilities, to enable execution of the planned procedure and to allow continued availability while the facilities are repaired or replaced.',N'Decide how the spare takes over, and make sure someone is told when it must.',N'activation procedures, always active, active-passive, emergency activation, automatic or manual failover, failure alerting, execute the procedure, continued availability, repair or replace',N'8.14 Guidance – the organisation should plan and implement procedures for the activation of the redundant components and processing facilities; the procedures should establish if the redundant components and processing activities are always activated, or in case of emergency, automatically or manually activated; mechanisms should be in place to alert the organisation to any failure in the information processing facilities, enable executing the planned procedure and allow continued availability while the information processing facilities are repaired or replaced',NULL),
  (287,N'PR-287',N'Security equivalence of redundant facilities',N'Ensure the redundant components and information processing facilities provide the same security level as the primary ones, recognising that implementing redundancy can introduce risks to the integrity of information — for example where processes of copying data to duplicated components introduce errors — or to its confidentiality, where weak security control of duplicated components leads to compromise, and that these risks need to be considered when designing information systems.',N'The standby must be as secure as the primary, and copying between them must not corrupt.',N'same security level, secondary site controls, duplicated components, integrity of replication, copying errors, confidentiality of duplicates, weak control on standby, considered in design',N'8.14 Guidance – the redundant components and information processing facilities should ensure the same security level as the primary ones; Other information – the implementation of redundancies can introduce risks to the integrity (e.g. processes of copying data to duplicated components can introduce errors) or confidentiality (e.g. weak security control of duplicated components can lead to compromise) of information and information systems, which need to be considered when designing information systems',N'explicit ISO 27001 control'),
  (288,N'PR-288',N'Redundancy implementation options',N'Consider the available means of redundancy when implementing redundant systems: contracting with two or more suppliers of network and critical information processing facilities such as internet service providers; using redundant networks; using two geographically separate data centres with mirrored systems; using physically redundant power supplies or sources; using multiple parallel instances of software components with automatic load balancing between them, whether in the same or different data centres; and having duplicated components in systems such as processors, disks and memory, or in networks such as firewalls, routers and switches.',N'Choose the level at which duplication actually removes the single point of failure.',N'multiple suppliers, internet service providers, redundant networks, two data centres, mirrored systems, redundant power, parallel instances, load balancing, duplicated components, firewalls routers switches',N'8.14 Guidance – the organisation should consider the following when implementing redundant systems: (a) contracting with two or more suppliers of network and critical information processing facilities, (b) using redundant networks, (c) using two geographically separate data centres with mirrored systems, (d) using physically redundant power supplies or sources, (e) using multiple parallel instances of software components with automatic load balancing, (f) having duplicated components in systems or in networks',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (289,N'PR-289',N'Failover testing',N'Test redundant information systems, where applicable and preferably in production mode, to ensure the failover from one component to another works as intended, rather than relying on the design to be correct.',N'Fail it over on purpose, before it fails over on its own.',N'failover test, production mode, switchover, works as intended, redundant systems, planned failure, result recorded, shortfalls',N'8.14 Guidance – where applicable, preferably in production mode, redundant information systems should be tested to ensure the failover from one component to another component works as intended',NULL),
  (290,N'PR-290',N'Logging policy and event content',N'Determine the purpose for which logs are created, what data is collected and logged, and any log-specific requirements for protecting and handling the log data, documented in a topic-specific policy on logging. Event logs include for each event, as applicable, user IDs, system activities, dates, times and details of relevant events such as log-on and log-off, device identity, system identifier and location, and network addresses and protocols.',N'Say why you log, what you log, and what every entry must contain.',N'logging policy, purpose of logs, data collected, protection and handling requirements, user IDs, system activities, dates and times, device identity, system identifier, location, network addresses, protocols',N'8.15 Control; Guidance – General: the organisation should determine the purpose for which logs are created, what data is collected and logged, and any log-specific requirements for protecting and handling the log data, documented in a topic-specific policy on logging; event logs should include for each event, as applicable, (a) user IDs, (b) system activities, (c) dates, times and details of relevant events, (d) device identity, system identifier and location, (e) network addresses and protocols',NULL),
  (291,N'PR-291',N'Events selected for logging',N'Consider for logging: successful and rejected system access attempts; successful and rejected data and other resource access attempts; changes to system configuration; use of privileges; use of utility programs and applications; files accessed and the type of access, including deletion of important data files; alarms raised by the access control system; activation and de-activation of security systems such as anti-virus and intrusion detection systems; creation, modification or deletion of identities; and transactions executed by users in applications, including where the application is a service or product provided or run by a third party. All systems have synchronized time sources, allowing correlation of logs between systems for analysis, alerting and investigation.',N'Log the events that would matter afterwards, on clocks that agree.',N'access attempts, data access, configuration changes, use of privileges, utility programs, file access and deletion, access control alarms, security systems enabled or disabled, identity lifecycle, application transactions, third-party applications, synchronized time',N'8.15 Guidance – the following events should be considered for logging: (a) successful and rejected system access attempts, (b) successful and rejected data and other resource access attempts, (c) changes to system configuration, (d) use of privileges, (e) use of utility programs and applications, (f) files accessed and the type of access including deletion of important data files, (g) alarms raised by the access control system, (h) activation and de-activation of security systems, (i) creation, modification or deletion of identities, (j) transactions executed by users in applications; it is important for all systems to have synchronized time sources',NULL),
  (292,N'PR-292',N'Protection and retention of logs',N'Protect the logs against unauthorised change and against operational problems with the logging facility, including alterations to the message types recorded, log files being edited or deleted, and failure to record events or over-writing of past recorded events where the storage media holding a log file is exceeded. Users, including those with privileged access rights, do not have permission to delete or de-activate logs of their own activities, since they can potentially manipulate the logs on facilities under their direct control, so the logs are protected and reviewed to maintain accountability for privileged users. Techniques considered for protection include cryptographic hashing, recording in an append-only and read-only file, and recording in a public transparency file. Some audit logs are archived because of data retention requirements or requirements to collect and retain evidence.',N'Make the log something its subject cannot quietly edit, and keep it as long as it is needed.',N'log protection, no deletion by own users, privileged users accountable, message types altered, log files edited or deleted, storage exceeded, overwriting, cryptographic hashing, append-only, read-only, transparency file, archival, evidence retention',N'8.15 Guidance – Protection of logs: users, including those with privileged access rights, should not have permission to delete or de-activate logs of their own activities; it is necessary to protect and review the logs to maintain accountability for the privileged users; controls should aim to protect against unauthorized changes to log information and operational problems with the logging facility including (a) alterations to the message types that are recorded, (b) log files being edited or deleted, (c) failure to record events or over-writing of past recorded events if the storage media holding a log file is exceeded; for protection of logs, the use of cryptographic hashing, recording in an append-only and read-only file, recording in a public transparency file should be considered; some audit logs can be required to be archived because of requirements on data retention or requirements to collect and retain evidence',NULL),
  (293,N'PR-293',N'Privacy and disclosure of log content',N'Handle the content of logs as the information it is. Event logs can contain sensitive data and personally identifiable information, and appropriate privacy protection measures are taken. Where the organisation needs to send system or application logs to a vendor to assist with debugging or troubleshooting errors, the logs are de-identified where possible using data masking techniques for information such as usernames, IP addresses, hostnames or the organisation name before sending.',N'Logs hold personal data; mask them before they go to a vendor.',N'logs contain PII, privacy protection measures, sending logs to vendor, debugging, de-identification, data masking, usernames, IP addresses, hostnames, organisation name',N'8.15 Guidance – where the organisation needs to send system or application logs to a vendor to assist with debugging or troubleshooting errors, logs should be de-identified where possible using data masking techniques for information such as usernames, IP addresses, hostnames or organisation name, before sending to the vendor; event logs can contain sensitive data and personally identifiable information and appropriate privacy protection measures should be taken',NULL),
  (294,N'PR-294',N'Log analysis',N'Cover in log analysis the analysis and interpretation of information security events, to help identify unusual activity or anomalous behaviour which can represent indicators of compromise, taking into account the necessary skills for the experts performing the analysis, the determined procedure of log analysis, the required attributes of each security-related event, exceptions identified through predetermined rules such as security information and event management or firewall rules and intrusion detection or malware signatures, known behaviour patterns and standard network traffic compared with anomalous activity and behaviour, the results of trend or pattern analysis, and available threat intelligence.',N'Read the logs with skill, a procedure, rules and knowledge of what normal looks like.',N'log analysis, interpretation, unusual activity, anomalous behaviour, indicators of compromise, analyst skills, analysis procedure, event attributes, SIEM rules, firewall rules, intrusion detection, malware signatures, behaviour analytics, trend analysis, threat intelligence',N'8.15 Guidance – Log analysis: log analysis should cover the analysis and interpretation of information security events, to help identify unusual activity or anomalous behaviour which can represent indicators of compromise; analysis of events should be performed taking into account (a) the necessary skills for the experts performing the analysis, (b) determining the procedure of log analysis, (c) the required attributes of each security-related event, (d) exceptions identified through the use of predetermined rules, (e) known behaviour patterns and standard network traffic compared to anomalous activity and behaviour, (f) results of trend or pattern analysis, (g) available threat intelligence',NULL),
  (295,N'PR-295',N'Supporting monitoring activities and correlation',N'Support log analysis with specific monitoring activities that help identify and analyse anomalous behaviour: reviewing successful and unsuccessful attempts to access protected resources such as DNS servers, web portals and file shares; checking DNS logs to identify outbound network connections to malicious servers such as botnet command and control servers; examining usage reports from service providers such as invoices or service reports for unusual activity within systems and networks; including event logs of physical monitoring such as entrance and exit for more accurate detection and incident analysis; and correlating logs to enable efficient and highly accurate analysis. Suspected and actual information security incidents are identified and subject to further investigation.',N'Look in the specific places where compromise shows, and join the logs together.',N'protected resource access review, DNS logs, outbound connections, command and control, service provider usage reports, invoices, physical access logs correlated, log correlation, suspected incidents identified, investigation',N'8.15 Guidance – log analysis should be supported by specific monitoring activities to help identify and analyse anomalous behaviour, which includes (a) reviewing successful and unsuccessful attempts to access protected resources, (b) checking DNS logs to identify outbound network connections to malicious servers, (c) examining usage reports from service providers for unusual activity, (d) including event logs of physical monitoring such as entrance and exit, (e) correlating logs to enable efficient and highly accurate analysis; suspected and actual information security incidents should be identified and subject to further investigation',NULL),
  (296,N'PR-296',N'Log management tooling and cloud responsibilities',N'Use a security information and event management tool or equivalent service to store, correlate, normalize and analyse log information and to generate alerts, recognising that such tools require careful configuration to optimize their benefits, including identification and selection of appropriate log sources, tuning and testing of rules, and development of use cases; and where suitable, use utility programs or audit tools to perform file interrogation to identify significant events among the large volume of system log information. In cloud environments, log management responsibilities can be shared between the cloud service customer and the cloud service provider, varying with the type of cloud service used.',N'Run the log platform deliberately — sources, rules and use cases — and settle who logs what in the cloud.',N'SIEM, store correlate normalize analyse, alerts, log source selection, rule tuning and testing, use case development, audit tools, file interrogation, extraneous volume, cloud shared log management responsibility',N'8.15 Other information – system logs often contain a large volume of information, much of which is extraneous to information security monitoring, and the use of suitable utility programs or audit tools to perform file interrogation can be considered; a SIEM tool or equivalent service can be used to store, correlate, normalize and analyse log information and to generate alerts; SIEMs tend to require careful configuration, including identification and selection of appropriate log sources, tuning and testing of rules and development of use cases; in cloud environments, log management responsibilities can be shared between the cloud service customer and the cloud service provider',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (297,N'PR-297',N'Monitoring scope and inclusions',N'Determine the monitoring scope and level in accordance with business and information security requirements and taking relevant laws and regulations into consideration, and maintain monitoring records for defined retention periods. Consider for inclusion within the monitoring system: outbound and inbound network, system and application traffic; access to systems, servers, networking equipment, the monitoring system itself and critical applications; critical or admin level system and network configuration files; logs from security tools such as antivirus, intrusion detection and prevention, web filters, firewalls and data leakage prevention; event logs relating to system and network activity; checking that the code being executed is authorised to run in the system and has not been tampered with, for example by recompilation to add unwanted code; and use of the resources such as processor, disk, memory and bandwidth, and their performance.',N'Decide what is watched, to what depth, and for how long the records are kept.',N'monitoring scope and level, business and security requirements, laws and regulations, retention of monitoring records, inbound and outbound traffic, access to systems and the monitoring system, configuration files, security tool logs, event logs, code integrity, resource use and performance',N'8.16 Control; Guidance – the monitoring scope and level should be determined in accordance with business and information security requirements and taking into consideration relevant laws and regulations; monitoring records should be maintained for defined retention periods; the following should be considered for inclusion within the monitoring system: (a) outbound and inbound network, system and application traffic, (b) access to systems, servers, networking equipment, monitoring system, critical applications, (c) critical or admin level system and network configuration files, (d) logs from security tools, (e) event logs relating to system and network activity, (f) checking that the code being executed is authorized to run and has not been tampered with, (g) use of the resources and their performance',NULL),
  (298,N'PR-298',N'Baseline of normal behaviour',N'Establish a baseline of normal behaviour and monitor against it for anomalies, considering when establishing the baseline the utilisation of systems at normal and peak periods, and the usual time of access, location of access and frequency of access for each user or group of users.',N'Know what normal looks like before trying to spot what is not.',N'baseline of normal behaviour, normal and peak utilisation, usual time of access, location of access, frequency of access, per user or group, anomaly detection',N'8.16 Guidance – the organisation should establish a baseline of normal behaviour and monitor against this baseline for anomalies; when establishing a baseline, the following should be considered: (a) reviewing utilization of systems at normal and peak periods, (b) usual time of access, location of access, frequency of access for each user or group of users',NULL),
  (299,N'PR-299',N'Anomalous behaviour detection',N'Configure the monitoring system against the established baseline to identify anomalous behaviour, such as unplanned termination of processes or applications; activity typically associated with malware or traffic originating from known malicious addresses or network domains, such as those associated with botnet command and control servers; known attack characteristics such as denial of service and buffer overflows; unusual system behaviour such as keystroke logging, process injection and deviations in the use of standard protocols; bottlenecks and overloads such as network queuing, latency and jitter; unauthorised access, actual or attempted, to systems or information; unauthorised scanning of business applications, systems and networks; successful and unsuccessful attempts to access protected resources; and unusual user and system behaviour in relation to expected behaviour.',N'Tell the system which departures from normal matter.',N'anomalous behaviour, process termination, malware activity, malicious IP addresses and domains, botnet command and control, denial of service, buffer overflow, keystroke logging, process injection, protocol deviation, bottlenecks and latency, unauthorised access, scanning, protected resources, unusual user behaviour',N'8.16 Guidance – the monitoring system should be configured against the established baseline to identify anomalous behaviour, such as (a) unplanned termination of processes or applications, (b) activity typically associated with malware or traffic originating from known malicious IP addresses or network domains, (c) known attack characteristics, (d) unusual system behaviour, (e) bottlenecks and overloads, (f) unauthorized access actual or attempted, (g) unauthorized scanning, (h) successful and unsuccessful attempts to access protected resources, (i) unusual user and system behaviour in relation to expected behaviour',NULL),
  (300,N'PR-300',N'Continuous monitoring tooling and capability',N'Use continuous monitoring via a monitoring tool, performed in real time or at periodic intervals subject to organisational need and capability. The tools include the ability to handle large amounts of data, adapt to a constantly changing threat landscape and allow real-time notification, and are able to recognise specific signatures and data, network or application behaviour patterns. Security monitoring is enhanced by leveraging threat intelligence systems, machine learning and artificial intelligence capabilities, blocklists or allowlists, a range of technical security assessments such as vulnerability assessments, penetration testing, cyber-attack simulations and cyber response exercises whose results help determine baselines or acceptable behaviour, performance monitoring systems, and logs used in combination with monitoring systems. Technologies are employed to monitor for anomalous communications, which helps identify botnets, since a device under external control communicates with its controller.',N'Run monitoring continuously, with tooling that can keep up and learn.',N'continuous monitoring, real time or periodic, large data volumes, changing threat landscape, real-time notification, signatures, behaviour patterns, threat intelligence, machine learning, blocklists and allowlists, technical assessments inform baselines, performance monitoring, anomalous communications, botnet detection',N'8.16 Guidance – continuous monitoring via a monitoring tool should be used; monitoring should be done in real time or in periodic intervals, subject to organizational need and capabilities; monitoring tools should include the ability to handle large amounts of data, adapt to a constantly changing threat landscape, and allow for real-time notification; the tools should also be able to recognize specific signatures and data or network or application behaviour patterns; Other information – security monitoring can be enhanced by (a) threat intelligence systems, (b) machine learning and artificial intelligence, (c) blocklists or allowlists, (d) technical security assessments, (e) performance monitoring systems, (f) logs in combination with monitoring systems; monitoring for anomalous communications helps in the identification of botnets',NULL),
  (301,N'PR-301',N'Alerting, response and false positive handling',N'Configure automated monitoring software to generate alerts based on predefined thresholds, for example via management consoles, email messages or instant messaging systems, with the alerting system tuned and trained on the organisation''s baseline to minimise false positives. Personnel are dedicated to respond to alerts and properly trained to interpret potential incidents accurately, and there are redundant systems and processes in place to receive and respond to alert notifications. Procedures are in place to respond to positive indicators from the monitoring system in a timely manner to minimise the effect of adverse events, and to identify and address false positives, including tuning the monitoring software to reduce future false positives. Abnormal events are communicated to relevant parties in order to improve auditing, security evaluation, vulnerability scanning and monitoring.',N'Alert on the right things, to trained people who will act, and tune away the noise.',N'alert generation, predefined thresholds, management console, email, instant messaging, tuned on baseline, minimise false positives, dedicated trained responders, redundant alert receipt, timely response, false positive procedures, tuning, abnormal events communicated',N'8.16 Guidance – automated monitoring software should be configured to generate alerts based on predefined thresholds; the alerting system should be tuned and trained on the organisation''s baseline to minimize false positives; personnel should be dedicated to respond to alerts and should be properly trained to accurately interpret potential incidents; there should be redundant systems and processes in place to receive and respond to alert notifications; abnormal events should be communicated to relevant parties in order to improve auditing, security evaluation, vulnerability scanning and monitoring; procedures should be in place to respond to positive indicators from the monitoring system in a timely manner; procedures should also be established to identify and address false positives including tuning the monitoring software',N'explicit ISO 27001 control'),
  (302,N'PR-302',N'Time requirements and standard reference time',N'Document and implement the external and internal requirements for time representation, reliable synchronization and accuracy, which can arise from legal, statutory, regulatory, contractual, standards and internal monitoring needs; and define a standard reference time for use within the organisation, considered for all systems including building management systems, entry and exit systems and others that can be used to aid investigations.',N'Fix what time means for the organisation, and which systems must keep it.',N'time representation, synchronization accuracy, legal statutory regulatory contractual requirements, standards, monitoring needs, standard reference time, all systems, building management, entry and exit systems, investigations',N'8.17 Control; Guidance – external and internal requirements for time representation, reliable synchronization and accuracy should be documented and implemented; such requirements can be from legal, statutory, regulatory, contractual, standards and internal monitoring needs; a standard reference time for use within the organisation should be defined and considered for all systems, including building management systems, entry and exit systems and others that can be used to aid investigations',N'explicit ISO 27001 control'),
  (303,N'PR-303',N'Reference clock and synchronization protocols',N'Use a clock linked to a radio time broadcast from a national atomic clock or a global positioning system as the reference clock for logging systems, providing a consistent, trusted date and time source so that time-stamps are accurate; use protocols such as network time protocol or precision time protocol to keep all networked systems synchronized with the reference clock; and consider using two external time sources at the same time to improve the reliability of external clocks, managing any variance appropriately.',N'Take the time from a trusted source and distribute it to everything on the network.',N'reference clock, national atomic clock, GPS, radio time broadcast, trusted time source, accurate timestamps, network time protocol, precision time protocol, two external sources, variance managed',N'8.17 Guidance – a clock linked to a radio time broadcast from a national atomic clock or global positioning system should be used as the reference clock for logging systems; a consistent, trusted date and time source to ensure accurate time-stamps; protocols such as network time protocol or precision time protocol should be used to keep all networked systems in synchronization with a reference clock; the organisation can use two external time sources at the same time in order to improve the reliability of external clocks, and appropriately manage any variance',N'explicit ISO 27001 CONTROL'),
  (304,N'PR-304',N'Clock monitoring across cloud and on-premises services',N'Recognise that clock synchronization can be difficult when using multiple cloud services or when using both cloud and on-premises services, and in that case monitor the clock of each service and record the difference, in order to mitigate the risks arising from discrepancies. The correct setting of clocks matters because inaccurate audit logs can hinder investigations and damage the credibility of evidence in legal and disciplinary cases.',N'Where you cannot control the clock, at least know how far out it is.',N'multiple cloud services, cloud and on-premises, clock monitored per service, difference recorded, discrepancy risk mitigated, timestamp credibility, evidence in legal and disciplinary cases',N'8.17 Guidance – clock synchronization can be difficult when using multiple cloud services or when using both cloud and on-premises services; in this case, the clock of each service should be monitored and the difference recorded in order to mitigate risks arising from discrepancies; Other information – the correct setting of computer clocks is important to ensure the accuracy of event logs, which can be required for investigations or as evidence in legal and disciplinary cases; inaccurate audit logs can hinder such investigations and damage the credibility of such evidence',N'explicit ISO 27001 control');
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (305,N'PR-305',N'Identification and reduction of privileged utility programs',N'Identify the utility programs present that can be capable of overriding system and application controls — diagnostics, patching tools, antivirus, disk defragmenters, debuggers, backup and network tools among them — and remove or disable all those that are unnecessary, keeping only what the organisation has a reason to retain.',N'Know which tools can override the controls, and get rid of the ones you do not need.',N'utility programs, override system and application controls, diagnostics, patching, antivirus, defragmenters, debuggers, backup tools, network tools, unnecessary removed or disabled, inventory',N'8.18 Control; Guidance – (f) removing or disabling all unnecessary utility programs; Other information – most information systems have one or more utility programs capable of overriding system and application controls, for example diagnostics, patching, antivirus, disk defragmenters, debuggers, backup and network tools',N'explicit ISO 27001 control'),
  (306,N'PR-306',N'Authorisation and control of utility program use',N'Restrict and tightly control the use of utility programs capable of overriding system and application controls: limit their use to the minimum practical number of trusted, authorised users; apply identification, authentication and authorisation procedures for utility programs, including unique identification of the person who uses them; define and document the authorisation levels for utility programs; require authorisation for ad hoc use; and limit the availability of utility programs, for example to the duration of an authorised change.',N'Few people, named individually, authorised deliberately, and only while the work lasts.',N'minimum number of users, trusted and authorised, identification and authentication for utility programs, unique identification of user, authorisation levels documented, ad hoc authorisation, availability limited, duration of authorised change',N'8.18 Control – the use of utility programs that can be capable of overriding system and application controls should be restricted and tightly controlled; Guidance – (a) limitation of the use of utility programs to the minimum practical number of trusted, authorized users, (b) use of identification, authentication and authorization procedures for utility programs, including unique identification of the person who uses the utility program, (c) defining and documenting of authorization levels for utility programs, (d) authorization for ad hoc use of utility programs, (h) limitation of the availability of utility programs',NULL),
  (307,N'PR-307',N'Segregation of utility programs',N'Keep utility programs apart from the applications they could override. Utility programs are not made available to users who have access to applications on systems where segregation of duties is required; at a minimum there is logical segregation of utility programs from application software; and where practical the network communications for such programs are segregated from application traffic.',N'Do not put the override tool in the hands that run the application.',N'segregation of duties, not available to application users, logical segregation from application software, network communications segregated, management traffic separation',N'8.18 Guidance – (e) not making utility programs available to users who have access to applications on systems where segregation of duties is required; (g) at a minimum, logical segregation of utility programs from application software; where practical, segregating network communications for such programs from application traffic',NULL),
  (308,N'PR-308',N'Logging of utility program use',N'Log all use of utility programs, so that every invocation of a tool capable of overriding system and application controls is attributable and reviewable.',N'Record every use of a tool that can bypass the controls.',N'logging of utility program use, all invocations, attributable, reviewed, override of controls recorded',N'8.18 Guidance – (i) logging of all use of utility programs',NULL),
  (309,N'PR-309',N'Controlled installation and update of operational software',N'Implement procedures and measures to manage software installation on operational systems securely: updates of operational software are performed only by trained administrators upon appropriate management authorisation; only approved executable code, and no development code or compilers, is installed on operational systems; software is installed and updated only after extensive and successful testing; all corresponding program source libraries are updated; a configuration control system keeps control of all operational software and the system documentation; a rollback strategy is defined before changes are implemented; and an audit log is maintained of all updates to operational software.',N'Install into production only what is approved, tested, reversible and recorded.',N'operational software installation, trained administrators, management authorisation, approved executable code, no development code or compilers, tested before installation, source libraries updated, configuration control system, rollback strategy, audit log of updates',N'8.19 Control; Guidance – (a) performing updates of operational software only by trained administrators upon appropriate management authorization, (b) ensuring that only approved executable code and no development code or compilers is installed on operational systems, (c) only installing and updating software after extensive and successful testing, (d) updating all corresponding program source libraries, (e) using a configuration control system to keep control of all operational software as well as the system documentation, (f) defining a rollback strategy before changes are implemented, (g) maintaining an audit log of all updates to operational software',N'explicit ISO 27001 control'),
  (310,N'PR-310',N'Archiving of superseded software versions',N'Archive old versions of software, together with all required information and parameters, procedures, configuration details and supporting software, as a contingency measure and for as long as the software is required to read or process archived data.',N'Keep the old version and what it needs to run, while archived data still depends on it.',N'archiving old software versions, parameters, procedures, configuration details, supporting software, contingency, reading archived data, retention tied to data',N'8.19 Guidance – (h) archiving old versions of software, together with all required information and parameters, procedures, configuration details and supporting software as a contingency measure, and for as long as the software is required to read or process archived data',NULL),
  (311,N'PR-311',N'Version currency and supportability',N'Take into account, in any decision to upgrade to a new release, the business requirements for the change and the security of the release — such as the introduction of new information security functionality or the number and severity of information security vulnerabilities affecting the current version — and apply software patches when they can help to remove or reduce information security vulnerabilities. Vendor supplied software used in operational systems is maintained at a level supported by the supplier, recognising that vendors cease to support older versions over time and that the risks of relying on unsupported software must be considered; open source software used in operational systems is maintained to the latest appropriate release, recognising that open source code can cease to be maintained while remaining available in a repository, and that the risks of relying on unmaintained open source software must also be considered.',N'Stay on a version somebody still supports, and know the risk when you cannot.',N'upgrade decision, business requirements, security of the release, new security functionality, vulnerabilities in current version, patches applied, vendor supported level, unsupported software risk, open source latest appropriate release, unmaintained open source',N'8.19 Guidance – any decision to upgrade to a new release should take into account the business requirements for the change and the security of the release; software patches should be applied when they can help to remove or reduce information security vulnerabilities; vendor supplied software used in operational systems should be maintained at a level supported by the supplier; the organisation should consider the risks of relying on unsupported software; open source software used in operational systems should be maintained to the latest appropriate release; the organisation should also consider the risks of relying on unmaintained open source software',NULL),
  (312,N'PR-312',N'Control of externally supplied software components',N'Monitor and control the externally supplied software and packages that computer software can rely on — for example software programs using modules hosted on external sites — to avoid unauthorised changes, because they can introduce information security vulnerabilities.',N'Know which external modules your software pulls in, and that they have not changed under you.',N'externally supplied software, packages, modules hosted externally, unauthorised changes avoided, dependency monitoring, integrity verification, introduced vulnerabilities',N'8.19 Guidance – computer software can rely on externally supplied software and packages (e.g. software programs using modules which are hosted on external sites), which should be monitored and controlled to avoid unauthorized changes, because they can introduce information security vulnerabilities',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (313,N'PR-313',N'Supplier involvement in software installation',N'Give physical or logical access to suppliers involved in installing or updating software only when necessary and with appropriate authorisation, and monitor the supplier''s activities.',N'Let the supplier in only when needed, with authorisation, and watch what they do.',N'supplier installs software, physical or logical access, only when necessary, appropriate authorisation, activities monitored, supervision, access withdrawn',N'8.19 Guidance – when suppliers are involved in installing or updating software, physical or logical access should only be given when necessary and with appropriate authorization; the supplier''s activities should be monitored',NULL),
  (314,N'PR-314',N'Rules on software users may install',N'Define and enforce strict rules on which types of software users can install, applying the principle of least privilege to software installation on operational systems, and identify what types of installation are permitted — such as updates and security patches to existing software — and what types are prohibited — such as software only for personal use and software whose pedigree with regard to being potentially malicious is unknown or suspect — with these privileges granted based on the roles of the users concerned.',N'Say what a user may install, if anything, and grant that by role.',N'rules on user software installation, least privilege, permitted installations, updates and security patches, prohibited installations, personal use software, unknown pedigree, potentially malicious, granted by role',N'8.19 Guidance – the organisation should define and enforce strict rules on which types of software users can install; the principle of least privilege should be applied to software installation on operational systems; the organisation should identify what types of software installations are permitted and what types of installations are prohibited; these privileges should be granted based on the roles of the users concerned',NULL),
  (315,N'PR-315',N'Network management responsibilities and documentation',N'Establish responsibilities and procedures for the management of networking equipment and devices; maintain up to date documentation including network diagrams and the configuration files of devices such as routers and switches; determine the type and classification level of information that the network can support; separate operational responsibility for networks from ICT system operations where appropriate; and closely coordinate network management activities, both to optimize the service to the organisation and to ensure controls are consistently applied across the information processing infrastructure.',N'Know who runs the network, what it may carry, and keep the diagrams true.',N'network management responsibilities, procedures, network diagrams, device configuration files, up to date documentation, classification the network supports, separation from ICT operations, coordination, consistent controls',N'8.20 Control; Guidance – (a) the type and classification level of information that the network can support, (b) establishing responsibilities and procedures for the management of networking equipment and devices, (c) maintaining up to date documentation including network diagrams and configuration files of devices, (d) separating operational responsibility for networks from ICT system operations where appropriate, (g) closely coordinating network management activities both to optimize the service and to ensure that controls are consistently applied',NULL),
  (316,N'PR-316',N'Protection of data in transit across networks',N'Establish controls to safeguard the confidentiality and integrity of data passing over public networks, third-party networks or wireless networks, and to protect the connected systems and applications, recognising that additional controls can also be required to maintain the availability of the network services and the computers connected to the network.',N'Protect what crosses a network you do not control.',N'confidentiality and integrity in transit, public networks, third-party networks, wireless networks, connected systems protected, availability of network services, encryption in transit',N'8.20 Guidance – (e) establishing controls to safeguard the confidentiality and integrity of data passing over public networks, third-party networks or over wireless networks and to protect the connected systems and applications; additional controls can also be required to maintain the availability of the network services and computers connected to the network',N'explicit ISO 27001 control'),
  (317,N'PR-317',N'Control of connection to the network',N'Control what connects and what may pass: authenticate systems on the network; restrict and filter systems connection to the network, for example using firewalls; detect, restrict and authenticate the connection of equipment and devices to the network; harden network devices; disable vulnerable network protocols; and segregate network administration channels from other network traffic.',N'Let only known devices on, filter what they may reach, and keep management traffic apart.',N'system authentication on network, connection restriction and filtering, firewalls, device connection detected and authenticated, network access control, hardening of network devices, vulnerable protocols disabled, administration channel segregated',N'8.20 Guidance – (h) authenticating systems on the network, (i) restricting and filtering systems connection to the network (e.g. using firewalls), (j) detecting, restricting and authenticating the connection of equipment and devices to the network, (k) hardening of network devices, (l) segregating network administration channels from other network traffic, (n) disabling vulnerable network protocols',NULL),
  (318,N'PR-318',N'Network logging, monitoring and isolation under attack',N'Log and monitor the network appropriately to enable recording and detection of actions that can affect, or are relevant to, information security; and be able to isolate critical subnetworks temporarily, for example with drawbridges, if the network is under attack.',N'Watch the network, and be able to close a gate when it is attacked.',N'network logging, monitoring, detection of relevant actions, temporary isolation, drawbridge, critical subnetworks, network under attack, containment',N'8.20 Guidance – (f) appropriately logging and monitoring to enable recording and detection of actions that can affect, or are relevant to, information security; (m) temporarily isolating critical subnetworks (e.g. with drawbridges) if the network is under attack',NULL),
  (319,N'PR-319',N'Security of virtualized networks',N'Ensure that appropriate security controls are applied to the use of virtualized networks, which also cover software-defined networking and software-defined wide area networking, recognising that virtualized networks can be desirable from a security viewpoint since they permit logical separation of communication taking place over physical networks, particularly for systems and applications implemented using distributed computing.',N'Apply the same network controls to the virtual network as to the physical one.',N'virtualized networks, software-defined networking, SD-WAN, logical separation over physical networks, distributed computing, controls applied to the overlay, control plane protected',N'8.20 Guidance – the organisation should ensure that appropriate security controls are applied to the use of virtualized networks; virtualized networks also cover software-defined networking (SDN, SD-WAN); virtualized networks can be desirable from a security viewpoint, since they can permit logical separation of communication taking place over physical networks, particularly for systems and applications that are implemented using distributed computing',NULL),
  (320,N'PR-320',N'Identification and implementation of network service security measures',N'Identify and implement the security measures necessary for particular network services — security features, service levels and service requirements — whether the services are provided by internal or external network service providers, and ensure that network service providers implement those measures.',N'Say what each network service must provide in security terms, and get it delivered.',N'network service security measures, security features, service levels, service requirements, internal and external providers, provider implements the measures',N'8.21 Control; Guidance – the security measures necessary for particular services, such as security features, service levels and service requirements, should be identified and implemented (by internal or external network service providers); the organisation should ensure that network service providers implement these measures',N'explicit ISO 27001 control');
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (321,N'PR-321',N'Assurance over network service providers',N'Determine and regularly monitor the ability of the network service provider to manage the agreed services in a secure way; agree the right to audit between the organisation and the provider; and consider third-party attestations provided by service providers to demonstrate that they maintain appropriate security measures.',N'Check the provider can actually run the service securely, and keep the right to look.',N'provider capability determined, regularly monitored, right to audit agreed, third-party attestations, assurance reports, managed network security services',N'8.21 Guidance – the ability of the network service provider to manage agreed services in a secure way should be determined and regularly monitored; the right to audit should be agreed between the organisation and the provider; the organisation should also consider third-party attestations provided by service providers to demonstrate they maintain appropriate security measures',NULL),
  (322,N'PR-322',N'Rules on the use of networks and network services',N'Formulate and implement rules on the use of networks and network services covering: the networks and network services which are allowed to be accessed; the authentication requirements for accessing various network services; the authorisation procedures determining who is allowed to access which networks and networked services; the network management and technological controls and procedures that protect access to network connections and network services; the means used to access networks and network services, such as a virtual private network or a wireless network; the time, location and other attributes of the user at the time of access; and the monitoring of the use of network services.',N'Write down who may reach which network service, how, from where and when.',N'rules on use of networks, services allowed to be accessed, authentication requirements, authorisation procedures, technological controls, means of access, VPN, wireless, time and location attributes, monitoring of use',N'8.21 Guidance – rules on the use of networks and network services should be formulated and implemented to cover: (a) the networks and network services which are allowed to be accessed, (b) authentication requirements for accessing various network services, (c) authorization procedures for determining who is allowed to access which networks and networked services, (d) network management and technological controls and procedures to protect access to network connections and network services, (e) the means used to access networks and network services, (f) time, location and other attributes of the user at the time of the access, (g) monitoring of the use of network services',NULL),
  (323,N'PR-323',N'Security features of network services',N'Consider the security features of network services: the technology applied for the security of network services, such as authentication, encryption and network connection controls; the technical parameters required for a secured connection with the network services in accordance with the security and network connection rules; caching, for example in a content delivery network, and its parameters, allowing users to choose the use of caching in accordance with performance, availability and confidentiality requirements; and procedures for network service usage to restrict access to network services or applications where necessary.',N'Settle the technical parameters of each service, including where its content is cached.',N'security technology, authentication, encryption, connection controls, technical parameters for secured connection, caching, content delivery network, cache parameters, performance availability confidentiality, restriction procedures',N'8.21 Guidance – the following security features of network services should be considered: (a) technology applied for security of network services, such as authentication, encryption and network connection controls, (b) technical parameters required for secured connection with the network services in accordance with the security and network connection rules, (c) caching (e.g. in a content delivery network) and its parameters that allow users to choose the use of caching in accordance with performance, availability and confidentiality requirements, (d) procedures for the network service usage to restrict access to network services or applications, where necessary',NULL),
  (324,N'PR-324',N'Network domain definition and segregation',N'Manage the security of large networks by dividing them into separate network domains and separating them from the public network. The domains are chosen on levels of trust, criticality and sensitivity — such as a public access domain, a desktop domain, a server domain, and low- and high-risk systems — along organisational units such as human resources, finance and marketing, or some combination such as a server domain connecting to multiple organisational units; and the segregation is achieved using either physically different networks or different logical networks.',N'Divide the network into domains that reflect trust, criticality and business unit.',N'network domains, separation from public network, levels of trust, criticality, sensitivity, public access domain, desktop domain, server domain, high and low risk, organisational units, physical or logical segregation',N'8.22 Control; Guidance – the organisation should consider managing the security of large networks by dividing them into separate network domains and separating them from the public network; the domains can be chosen based on levels of trust, criticality and sensitivity, along organizational units or some combination; the segregation can be done using either physically different networks or by using different logical networks',N'explicit ISO 27001 control'),
  (325,N'PR-325',N'Domain perimeters and gateway control',N'Define the perimeter of each domain well, and where access between network domains is allowed, control it at the perimeter using a gateway such as a firewall or filtering router. The criteria for segregating networks into domains, and the access allowed through the gateways, are based on an assessment of the security requirements of each domain, made in accordance with the topic-specific policy on access control and the access requirements, the value and classification of the information processed, and taking account of the relative cost and performance impact of incorporating suitable gateway technology.',N'Draw the boundary, put a gateway on it, and decide what may cross on assessed need.',N'domain perimeter defined, gateway, firewall, filtering router, criteria for segregation, access allowed through gateways, assessment of security requirements, access control policy, value and classification, cost and performance impact',N'8.22 Guidance – the perimeter of each domain should be well-defined; if access between network domains is allowed, it should be controlled at the perimeter using a gateway (e.g. firewall, filtering router); the criteria for segregation of networks into domains, and the access allowed through the gateways, should be based on an assessment of the security requirements of each domain; the assessment should be in accordance with the topic-specific policy on access control, access requirements, value and classification of information processed and take account of the relative cost and performance impact of incorporating suitable gateway technology',NULL),
  (326,N'PR-326',N'Segregation of wireless networks',N'Give wireless networks special treatment because of their poorly-defined network perimeter: consider radio coverage adjustment for the segregation of wireless networks; in sensitive environments consider treating all wireless access as external connections and segregating that access from internal networks until it has passed through a gateway in accordance with the network controls before internal systems are reached; segregate the guest wireless access network from that for personnel where personnel use only controlled user endpoint devices compliant with the organisation''s policies; and give guest WiFi at least the same restrictions as personnel WiFi, in order to discourage the use of guest WiFi by personnel.',N'Treat wireless as outside until it has passed a gateway, and do not make guest WiFi the easier route.',N'wireless segregation, poorly-defined perimeter, radio coverage adjustment, wireless treated as external, gateway before internal access, guest network segregated, controlled endpoint devices, guest WiFi restrictions, discourage personnel use of guest WiFi',N'8.22 Guidance – wireless networks require special treatment due to the poorly-defined network perimeter; radio coverage adjustment should be considered for segregation of wireless networks; for sensitive environments, consideration should be made to treat all wireless access as external connections and to segregate this access from internal networks until the access has passed through a gateway in accordance with network controls before granting access to internal systems; wireless access network for guests should be segregated from those for personnel if personnel only use controlled user endpoint devices compliant to the organisation''s topic-specific policies; WiFi for guests should have at least the same restrictions as WiFi for personnel, in order to discourage the use of guest WiFi by personnel',NULL),
  (327,N'PR-327',N'Segregation of networks extending beyond the organisation',N'Recognise that networks often extend beyond organisational boundaries as business partnerships are formed that require the interconnection or sharing of information processing and networking facilities, that such extensions can increase the risk of unauthorised access to the organisation''s information systems that use the network, and that some of those systems require protection from other network users because of their sensitivity or criticality.',N'An interconnection with a partner is a new boundary; treat it as one.',N'networks extending beyond the organisation, business partnerships, interconnection, shared networking facilities, increased risk of unauthorised access, protection from other network users, sensitivity and criticality',N'8.22 Other information – networks often extend beyond organizational boundaries, as business partnerships are formed that require the interconnection or sharing of information processing and networking facilities; such extensions can increase the risk of unauthorized access to the organisation''s information systems that use the network, some of which require protection from other network users because of their sensitivity or criticality',NULL),
  (328,N'PR-328',N'Rules for safe and appropriate use of online resources',N'Establish, before deploying web filtering, rules for the safe and appropriate use of online resources, including any restriction to undesirable or inappropriate websites and web-based applications, and keep those rules up to date.',N'Write the rules on web use before the tool starts enforcing them.',N'rules for online resource use, safe and appropriate use, restrictions, undesirable or inappropriate websites, web-based applications, established before deployment, kept up to date',N'8.23 Guidance – prior to deploying this control, the organisation should establish rules for safe and appropriate use of online resources, including any restriction to undesirable or inappropriate websites and web-based applications; the rules should be kept up-to-date',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (329,N'PR-329',N'Identification and blocking of website categories',N'Reduce the risks of personnel accessing websites that contain illegal information or are known to contain viruses or phishing material, by identifying the types of websites to which personnel should or should not have access and blocking, where appropriate, websites that have an information upload function unless permitted for valid business reasons, known or suspected malicious websites such as those distributing malware or phishing content, command and control servers, malicious websites acquired from threat intelligence, and websites sharing illegal content. Blocking can be achieved by blocking the IP address or domain of the websites concerned, and some browsers and anti-malware technologies do this automatically or can be configured to do so.',N'Decide which categories are blocked, and block them by address or domain.',N'website types identified, blocking, upload function, malicious websites, malware distribution, phishing, command and control servers, threat intelligence sources, illegal content, IP or domain blocking, browser and anti-malware configuration',N'8.23 Control; Guidance – the organisation should reduce the risks of its personnel accessing websites that contain illegal information or are known to contain viruses or phishing material; a technique works by blocking the IP address or domain of the websites concerned; some browsers and anti-malware technologies do this automatically or can be configured to do so; the organisation should identify the types of websites to which personnel should or should not have access and consider blocking (a) websites with an information upload function unless permitted for valid business reasons, (b) known or suspected malicious websites, (c) command and control servers, (d) malicious websites acquired from threat intelligence, (e) websites sharing illegal content',NULL),
  (330,N'PR-330',N'Web filtering techniques',N'Use a range of web filtering techniques as appropriate, including signatures, heuristics, a list of acceptable websites or domains, a list of prohibited websites or domains and bespoke configuration, to help prevent malicious software and other malicious activity from attacking the organisation''s network and systems.',N'Combine the filtering methods rather than relying on one list.',N'web filtering techniques, signatures, heuristics, allowlist of acceptable domains, blocklist of prohibited domains, bespoke configuration, prevent malicious software and activity',N'8.23 Other information – web filtering can include a range of techniques including signatures, heuristics, list of acceptable websites or domains, list of prohibited websites or domains and bespoke configuration to help prevent malicious software and other malicious activity from attacking the organisation''s network and systems',N'explicit ISO 27001 control'),
  (331,N'PR-331',N'Training on the use of online resources',N'Give training to personnel on the secure and appropriate use of online resources, including access to the web, covering the organisation''s rules, the contact point for raising security concerns, and the exception process for when restricted web resources need to be accessed for legitimate business reasons; and train personnel not to overrule any browser advisory reporting that a website is not secure but allowing the user to proceed.',N'Teach the rules, where to ask, how to get an exception, and never to click through the warning.',N'training on online resources, organisation''s rules, contact point for concerns, exception process, legitimate business reasons, browser advisory not overruled, proceed anyway warning',N'8.23 Guidance – training should be given to personnel on the secure and appropriate use of online resources including access to the web; the training should include the organisation''s rules, contact point for raising security concerns, and exception process when restricted web resources need to be accessed for legitimate business reasons; training should also be given to personnel to ensure that they do not overrule any browser advisory that reports that a website is not secure but allows the user to proceed',N'remove (Awareness activity, not a standalone control objective. Should be covered by security awareness practices.)'),
  (332,N'PR-332',N'Cryptography policy and approved algorithms',N'Define and implement rules for the effective use of cryptography, in a topic-specific policy on cryptography including the general principles for the protection of information, so as to maximize the benefits and minimize the risks of using cryptographic techniques and avoid inappropriate or incorrect use. The rules identify the required level of protection and the classification of the information and establish the type, strength and quality of the cryptographic algorithms required; set out the standards to be adopted and the cryptographic algorithms, cipher strength, cryptographic solutions and usage practices approved or required for use in the organisation; address the use of cryptography for protection of information held on mobile user endpoint devices or storage media and transmitted over networks to such devices or media; and define roles and responsibilities for implementing the rules and for key management including key generation.',N'Say which algorithms and strengths are approved, for what, and who owns the rules.',N'cryptography policy, general principles, level of protection, classification, type strength and quality of algorithms, approved algorithms, cipher strength, approved solutions, usage practices, mobile devices and media, roles and responsibilities, key management ownership',N'8.24 Control; Guidance – General (a) the topic-specific policy on cryptography defined by the organization, including the general principles for the protection of information; (b) identifying the required level of protection and the classification of the information and consequently establishing the type, strength and quality of the cryptographic algorithms required; (c) the use of cryptography for protection of information held on mobile user endpoint devices or storage media and transmitted over networks to such devices or storage media; (e) roles and responsibilities for (1) the implementation of the rules for the effective use of cryptography, (2) the key management, including key generation; (f) the standards to be adopted, as well as cryptographic algorithms, cipher strength, cryptographic solutions and usage practices that are approved or required for use in the organization',N'explicit ISO 27001 control'),
  (333,N'PR-333',N'Legal and operational constraints on cryptography',N'Take into consideration, when implementing the rules for the effective use of cryptography, the regulations and national restrictions that can apply to the use of cryptographic techniques in different parts of the world and the issues of trans-border flow of encrypted information; consider the impact of using encrypted information on controls that rely on content inspection, such as malware detection or content filtering; and ensure that service level agreements or contracts with external suppliers of cryptographic services, such as a certification authority, cover liability, reliability of services and response times for the provision of services.',N'Account for the law, for what encryption hides from your own controls, and for the provider''s terms.',N'national restrictions on cryptography, regulations by jurisdiction, trans-border flow of encrypted information, impact on content inspection, malware detection, content filtering, certification authority agreements, liability, reliability, response times',N'8.24 Guidance – (g) the impact of using encrypted information on controls that rely on content inspection; when implementing the organisation''s rules, the regulations and national restrictions that can apply to the use of cryptographic techniques in different parts of the world should be taken into consideration as well as the issues of trans-border flow of encrypted information; the contents of service level agreements or contracts with external suppliers of cryptographic services should cover issues of liability, reliability of services and response times',NULL),
  (334,N'PR-334',N'Key management system and processes',N'Base key management on an agreed set of standards, procedures and secure methods, with secure processes for generating, storing, archiving, retrieving, distributing, retiring and destroying cryptographic keys, covering: generating keys for different cryptographic systems and applications; issuing and obtaining public key certificates; distributing keys to intended entities including how to activate keys when received; storing keys including how authorised users obtain access to them; changing or updating keys including when and how; dealing with compromised keys; revoking keys including how to withdraw or deactivate them, for example when compromised or when a user leaves, in which case keys are also archived; recovering keys that are lost or corrupted; backing up or archiving keys; destroying keys; logging and auditing key management activities; setting activation and deactivation dates so keys can be used only for the period the rules allow; and handling legal requests for access to cryptographic keys.',N'Run the whole key life cycle on defined methods, from generation to destruction.',N'key management system, standards and procedures, key generation, public key certificates, distribution and activation, storage and access, change and update, compromised keys, revocation, archival on departure, recovery, backup, destruction, logging and audit, activation and deactivation dates, legal requests for keys',N'8.24 Guidance – Key management: appropriate key management requires secure processes for generating, storing, archiving, retrieving, distributing, retiring and destroying cryptographic keys; a key management system should be based on an agreed set of standards, procedures and secure methods for (a) to (m)',N'explicit ISO 27001 control'),
  (335,N'PR-335',N'Protection of keys and key equipment',N'Protect all cryptographic keys against modification and loss; protect secret and private keys additionally against unauthorised use and disclosure; physically protect the equipment used to generate, store and archive keys; and consider, in addition to integrity, the authenticity of public keys, usually addressed by public key management processes using certificate authorities and public key certificates, though it can also be addressed by other means such as manual processes for a small number of keys.',N'Keys must not be altered, lost, used by the wrong person, or trusted without provenance.',N'keys protected against modification and loss, secret and private keys, unauthorised use and disclosure, key equipment physically protected, hardware security module, authenticity of public keys, certificate authorities, public key certificates, manual verification',N'8.24 Guidance – all cryptographic keys should be protected against modification and loss; secret and private keys need protection against unauthorized use as well as disclosure; equipment used to generate, store and archive keys should be physically protected; in addition to integrity, for many use cases, the authenticity of public keys should also be considered; Other information – the authenticity of public keys is usually addressed by public key management processes using certificate authorities and public key certificates, but it is also possible to address it by using technologies such as applying manual processes for a small number of keys',NULL),
  (336,N'PR-336',N'Cryptography applied to its security objective',N'Use cryptography to achieve the information security objective intended: confidentiality, by encrypting sensitive or critical information stored or transmitted; integrity or authenticity, by using digital signatures or message authentication codes to verify the authenticity or integrity of stored or transmitted sensitive or critical information and algorithms for file integrity checking; non-repudiation, by using cryptographic techniques to provide evidence of the occurrence or non-occurrence of an event or action; and authentication, by using cryptographic techniques to authenticate users and other system entities requesting access to or transacting with system users, entities and resources.',N'Match the cryptographic technique to what it is meant to prove, not only to what it hides.',N'confidentiality by encryption, integrity and authenticity, digital signatures, message authentication codes, file integrity checking, non-repudiation, evidence of occurrence, authentication of users and entities, objective driven selection',N'8.24 Other information – cryptography can be used to achieve different information security objectives, for example (a) confidentiality, (b) integrity or authenticity, (c) non-repudiation, (d) authentication',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (337,N'PR-337',N'Secure development rules',N'Establish and apply rules for the secure development of software and systems, so that information security is designed and implemented within the development life cycle rather than added afterwards. The rules address the separation of development, test and production environments; guidance on security in the software development life cycle, covering security in the development methodology and secure coding guidelines for each programming language used; security requirements in the specification and design phase; security checkpoints in projects; system and security testing such as regression testing, code scanning and penetration tests; secure repositories for source code and configuration; security in version control; the application security knowledge and training required; developers'' capability for preventing, finding and fixing vulnerabilities; and licensing requirements and alternatives that ensure cost-effective solutions while avoiding future licensing issues.',N'Write the rules that make security part of how software is built here.',N'secure development rules, environment separation, development methodology, secure coding guidelines per language, security requirements in specification and design, security checkpoints, testing, secure repositories, version control, knowledge and training, developer capability, licensing',N'8.25 Control; Guidance – secure development is a requirement to build up a secure service, architecture, software and system; the following aspects should be considered: (a) separation of development, test and production environments, (b) guidance on security in the software development life cycle including security in the methodology and secure coding guidelines for each programming language used, (c) security requirements in the specification and design phase, (d) security checkpoints in projects, (e) system and security testing such as regression testing, code scan and penetration tests, (f) secure repositories for source code and configuration, (g) security in the version control, (h) required application security knowledge and training, (i) developers'' capability for preventing, finding and fixing vulnerabilities, (j) licensing requirements and alternatives',N'explicit ISO 27001 control'),
  (338,N'PR-338',N'Application of the rules across all development activity',N'Apply the secure development rules to development wherever it takes place, recognising that development can also take place inside applications — such as office applications, scripting, browsers and databases — and not only in a formal software engineering function.',N'The rules follow the development, including the kind nobody calls development.',N'scope of development, office applications, scripting, macros, browser extensions, database development, low-code, shadow development, rules applied wherever development occurs',N'8.25 Other information – development can also take place inside applications, such as office applications, scripting, browsers and databases',NULL),
  (339,N'PR-339',N'Assurance over outsourced development',N'Obtain assurance, where development is outsourced, that the supplier complies with the organisation''s rules for secure development.',N'If someone else writes it, get proof they built it your way.',N'outsourced development, supplier complies with secure development rules, assurance obtained, evidence, contractual requirement, verification',N'8.25 Guidance – if development is outsourced, the organisation should obtain assurance that the supplier complies with the organisation''s rules for secure development',NULL),
  (340,N'PR-340',N'Identification and specification of application security requirements',N'Identify and specify the information security requirements when developing or acquiring applications, usually determined through a risk assessment and developed with the support of information security specialists, so that all the requirements are identified and addressed. The requirements can cover a wide range of topics depending on the purpose of the application, and include as applicable the level of trust in the identity of entities; the type of information and classification level to be processed; the need for segregation of access and the level of access to data and functions; resilience against malicious attacks or unintentional disruptions such as protection against buffer overflow or SQL injection; the legal, statutory and regulatory requirements in the jurisdiction where the transaction is generated, processed, completed or stored; the need for privacy for all parties involved; the protection requirements of any confidential information; the protection of data while being processed, in transit and at rest; the need to securely encrypt communications between all involved parties; input controls including integrity checks and input validation; automated controls such as approval limits or dual approvals; output controls, including who can access outputs and their authorisation; restrictions around the content of free-text fields, which can lead to uncontrolled storage of confidential data; requirements derived from the business process such as transaction logging and monitoring and non-repudiation; requirements mandated by other security controls, such as interfaces to logging and monitoring or data leakage detection systems; and error message handling.',N'Work out what the application must do about security before it is built or bought.',N'application security requirements, risk assessment, information security specialists, identity trust level, classification processed, segregation of access, resilience against attack, buffer overflow, SQL injection, jurisdiction requirements, privacy, confidential information, data in processing transit and at rest, encryption between parties, input validation, automated controls, approval limits, dual approval, output controls, free-text restrictions, transaction logging, non-repudiation, interfaces to security controls, error message handling',N'8.26 Control; Guidance – General: application security requirements should be identified and specified, usually determined through a risk assessment, developed with the support of information security specialists; requirements should include as applicable (a) to (p)',N'explicit ISO 27001 control'),
  (341,N'PR-341',N'Security requirements for transactional services',N'Consider additionally, for applications offering transactional services between the organisation and a partner, the level of trust each party requires in the other''s claimed identity; the level of trust required in the integrity of information exchanged or processed and the mechanisms for identifying a lack of integrity, such as cyclic redundancy check, hashing or digital signatures; the authorisation processes associated with who can approve the contents of, issue or sign key transactional documents; the confidentiality, integrity, proof of dispatch and receipt of key documents and non-repudiation; the confidentiality and integrity of any transactions such as orders, delivery address details and confirmation of receipts; requirements on how long to maintain a transaction confidential; and insurance and other contractual requirements.',N'For a transaction with a partner, settle identity, integrity, authorisation and proof.',N'transactional services, trust in claimed identity, integrity of information exchanged, cyclic redundancy check, hashing, digital signatures, authorisation to approve issue or sign, proof of dispatch and receipt, non-repudiation, confidentiality of transactions, how long confidential, insurance and contractual requirements',N'8.26 Guidance – Transactional services: for applications offering transactional services between the organisation and a partner, the following should be considered when identifying information security requirements: (a) the level of trust each party requires in each other''s claimed identity, (b) the level of trust required in the integrity of information exchanged or processed and the mechanisms for identification of lack of integrity, (c) authorization processes associated with who can approve contents of, issue or sign key transactional documents, (d) confidentiality, integrity, proof of dispatch and receipt of key documents and the non-repudiation, (e) the confidentiality and integrity of any transactions, (f) requirements on how long to maintain a transaction confidential, (g) insurance and other contractual requirements',NULL),
  (342,N'PR-342',N'Security requirements for electronic ordering and payment applications',N'Consider additionally, for applications involving electronic ordering and payment, the requirements for maintaining the confidentiality and integrity of order information; the degree of verification appropriate to verify payment information supplied by a customer; the avoidance of loss or duplication of transaction information; the storing of transaction details outside any publicly accessible environment, for example on a storage platform existing on the organisational intranet rather than retained and exposed on electronic storage media directly accessible from the internet; and, where a trusted authority is used for purposes such as issuing and maintaining digital signatures or digital certificates, that security is integrated and embedded throughout the entire end-to-end certificate or signature management process.',N'For ordering and payment, protect the order, verify the payment, and keep the transaction off the public side.',N'electronic ordering and payment, confidentiality and integrity of order information, verification of payment information, loss or duplication of transactions, transaction details stored outside publicly accessible environment, trusted authority, end-to-end certificate and signature management',N'8.26 Guidance – Electronic ordering and payment applications: for applications involving electronic ordering and payment, the following should be considered: (a) requirements for maintaining the confidentiality and integrity of order information, (b) the degree of verification appropriate to verify payment information supplied by a customer, (c) avoidance of loss or duplication of transaction information, (d) storing transaction details outside of any publicly accessible environment, (e) where a trusted authority is used, security is integrated and embedded throughout the entire end-to-end certificate or signature management process',NULL),
  (343,N'PR-343',N'Approval of application security requirements',N'Have the identified and specified information security requirements approved when developing or acquiring applications, so that what the application is required to do about security is settled and agreed rather than left to the implementer, recognising that several of the requirements can be addressed by the application of cryptography, taking legal requirements into consideration, and that applications accessible via networks are subject to a range of network related threats making detailed risk assessment and careful determination of controls indispensable.',N'Get the security requirements signed off before the build or the purchase.',N'requirements approved, developing or acquiring, settled before build or purchase, addressed by cryptography, legal requirements, network accessible applications, network related threats, fraudulent activity, contract disputes, misrouting, message alteration, duplication or replay, detailed risk assessment',N'8.26 Control – information security requirements should be identified, specified and approved when developing or acquiring applications; Guidance – several of the above considerations can be addressed by the application of cryptography, taking into consideration legal requirements; Other information – applications accessible via networks are subject to a range of network related threats, such as fraudulent activities, contract disputes or disclosure of information to the public, incomplete transmission, mis-routing, unauthorized message alteration, duplication or replay; detailed risk assessments and careful determination of controls are indispensable',NULL),
  (344,N'PR-344',N'Security engineering principles established and documented',N'Establish, document, maintain and apply principles for engineering secure systems to any information system development activity, designing security into all architecture layers — business, data, applications and technology — analysing new technology for security risks and reviewing the design against known attack patterns. The principles give guidance on user authentication techniques, secure session control, and data validation and sanitisation.',N'Write down the engineering principles, and design security into every architecture layer.',N'security engineering principles, documented and maintained, applied to development activity, all architecture layers, business data applications technology, new technology analysed, design reviewed against attack patterns, authentication techniques, session control, data validation and sanitisation',N'8.27 Control; Guidance – security engineering principles should be established, documented and applied to information system engineering activities; security should be designed into all architecture layers (business, data, applications and technology); new technology should be analysed for security risks and the design should be reviewed against known attack patterns; secure engineering principles provide guidance on user authentication techniques, secure session control and data validation and sanitisation',N'explicit ISO 27001 control');
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (345,N'PR-345',N'Analysis and context within the engineering principles',N'Include in the secure system engineering principles analysis of the full range of security controls required to protect information and systems against identified threats; the capabilities of security controls to prevent, detect or respond to security events; the specific security controls required by particular business processes, such as encryption of sensitive information, integrity checking and digitally signing information; where and how security controls are to be applied, for example by integrating with a security architecture and the technical infrastructure; and how individual security controls, manual and automated, work together to produce an integrated set of controls. Take account of the need to integrate with a security architecture; the technical security infrastructure such as public key infrastructure, identity and access management, data leakage prevention and dynamic access management; the capability of the organisation to develop and support the chosen technology; the cost, time and complexity of meeting security requirements; and current good practices.',N'Reason about which controls, what they can do, where they sit and how they work together.',N'full range of controls, prevent detect or respond, controls required by business processes, encryption, integrity checking, digital signing, where and how applied, security architecture, technical infrastructure, PKI, identity and access management, capability to support the technology, cost time and complexity, current good practice',N'8.27 Guidance – secure system engineering principles should include analysis of (a) the full range of security controls required to protect information and systems against identified threats, (b) the capabilities of security controls to prevent, detect or respond to security events, (c) specific security controls required by particular business processes, (d) where and how security controls are to be applied, (e) how individual security controls (manual and automated) work together to produce an integrated set of controls; security engineering principles should take account of (a) the need to integrate with a security architecture, (b) technical security infrastructure, (c) capability of the organisation to develop and support the chosen technology, (d) cost, time and complexity of meeting security requirements, (e) current good practices',NULL),
  (346,N'PR-346',N'Secure engineering in practice',N'Involve in secure system engineering the use of security architecture principles such as security by design, defence in depth, security by default, default deny, fail securely, distrust input from external applications, security in deployment, assume breach, least privilege, usability and manageability, and least functionality; a security-oriented design review to help identify information security vulnerabilities, ensure security controls are specified and confirm they meet the security requirements; documentation and formal acknowledgement of security controls that do not fully meet requirements, for example because of overriding safety requirements; and the hardening of systems.',N'Apply the named principles, review the design, record what falls short, harden what is built.',N'security by design, defence in depth, security by default, default deny, fail securely, distrust external input, security in deployment, assume breach, least privilege, usability and manageability, least functionality, security-oriented design review, controls not fully meeting requirements acknowledged, hardening',N'8.27 Guidance – secure system engineering should involve (a) the use of security architecture principles, such as security by design, defence in depth, security by default, default deny, fail securely, distrust input from external applications, security in deployment, assume breach, least privilege, usability and manageability and least functionality, (b) a security-oriented design review to help identify information security vulnerabilities, ensure security controls are specified and meet security requirements, (c) documentation and formal acknowledgement of security controls that do not fully meet requirements, (d) hardening of systems',NULL),
  (347,N'PR-347',N'Zero trust principles',N'Consider zero trust principles: assuming the organisation''s information systems are already breached and so not relying on network perimeter security alone; employing a never trust and always verify approach for access to information systems; ensuring that requests to information systems are encrypted end-to-end; verifying each request as if it originated from an open, external network even where it originated internally, so that nothing inside or outside the perimeter is automatically trusted; using least privilege and dynamic access control techniques, authenticating and authorising requests on contextual information such as authentication information, user identities, data about the user endpoint device and data classification; and always authenticating requesters and always validating authorisation requests on that information, for example by enforcing strong authentication such as multi-factor.',N'Assume the perimeter has failed and verify every request on its context.',N'zero trust, assume already breached, not reliant on perimeter, never trust always verify, end-to-end encryption of requests, verify internal requests as external, least privilege, dynamic access control, contextual authentication, user identity, endpoint device data, data classification, strong authentication, multi-factor',N'8.27 Guidance – the organisation should consider zero trust principles such as (a) assuming the organisation''s information systems are already breached and thus not be reliant on network perimeter security alone, (b) employing a never trust and always verify approach for access to information systems, (c) ensuring that requests to information systems are encrypted end-to-end, (d) verifying each request to an information system as if it originated from an open, external network even if internal, (e) using least privilege and dynamic access control techniques including authenticating and authorizing requests based on contextual information, (f) always authenticating requesters and always validating authorization requests based on authentication information, user identities, data about the user endpoint device, and data classification',N'rewrite'),
  (348,N'PR-348',N'Engineering principles in outsourced development and their review',N'Apply the established security engineering principles, where applicable, to outsourced development of information systems through the contracts and other binding agreements between the organisation and the supplier, ensuring that suppliers'' security engineering practices align with the organisation''s needs; and review the security engineering principles and the established engineering procedures regularly to ensure they are effectively contributing to enhanced standards of security within the engineering process and that they remain up to date in combatting new potential threats and applicable to advances in the technologies and solutions being applied.',N'Bind the supplier to the principles, and keep the principles current.',N'outsourced development, contracts and binding agreements, supplier engineering practices aligned, regular review of principles and procedures, effectiveness in the engineering process, new threats, advances in technology and solutions',N'8.27 Guidance – the established security engineering principles should be applied, where applicable, to outsourced development of information systems through the contracts and other binding agreements between the organisation and the supplier; the organisation should ensure that suppliers'' security engineering practices align with the organisation''s needs; the security engineering principles and the established engineering procedures should be regularly reviewed to ensure that they are effectively contributing to enhanced standards of security within the engineering process, and that they remain up-to-date in terms of combatting any new potential threats and in remaining applicable to advances in the technologies and solutions being applied',NULL),
  (349,N'PR-349',N'Resilience, segregation and tamper resistance techniques',N'Apply secure engineering principles to the design or configuration of techniques such as fault tolerance and other resilience techniques, segregation for example through virtualization or containerization, and tamper resistance. Secure virtualization techniques can prevent interference between applications running on the same physical device, so that if a virtual instance is compromised only that instance is affected; and tamper resistance techniques can detect tampering of information containers, whether physical such as a burglar alarm or logical such as a data file, leaving a record of the attempt and, in addition, preventing successful extraction of data through its destruction, for example by deleting device memory.',N'Design in fault tolerance, isolation between workloads, and evidence that something was tampered with.',N'fault tolerance, resilience techniques, segregation, virtualization, containerization, interference between applications prevented, blast radius limited, tamper resistance, physical and logical containers, record of tamper attempt, destruction to prevent extraction, memory wipe',N'8.27 Other information – secure engineering principles can be applied to the design or configuration of a range of techniques, such as fault tolerance and other resilience techniques, segregation (e.g. through virtualization or containerization) and tamper resistance; secure virtualization techniques can be used to prevent interference between applications running on the same physical device; if a virtual instance of an application is compromised by an attacker, only that instance is affected; tamper resistance techniques can be used to detect tampering of information containers, whether physical or logical; a characteristic of such techniques is that there is a record of the attempt to tamper with the container; in addition, the control can prevent the successful extraction of data through its destruction',NULL),
  (350,N'PR-350',N'Secure coding governance and baseline',N'Establish organisation-wide processes to provide good governance for secure coding, with a minimum secure baseline established and applied, and extend those processes and that governance to cover software components from third parties and open source software. Monitor real world threats and up-to-date advice and information on software vulnerabilities to guide the secure coding principles through continual improvement and learning, so that effective practices are implemented against a fast-changing threat landscape.',N'Govern secure coding across the organisation, with a baseline and current threat knowledge.',N'secure coding governance, organisation-wide processes, minimum secure baseline, third-party components, open source, real world threats monitored, vulnerability advice, continual improvement, fast-changing threat landscape',N'8.28 Control; Guidance – General: the organisation should establish organization-wide processes to provide good governance for secure coding; a minimum secure baseline should be established and applied; such processes and governance should be extended to cover software components from third parties and open source software; the organisation should monitor real world threats and up-to-date advice and information on software vulnerabilities to guide the organisation''s secure coding principles through continual improvement and learning',N'explicit ISO 27001 control'),
  (351,N'PR-351',N'Planning and prerequisites before coding',N'Use secure coding principles both for new developments and in reuse scenarios, applying them to development within the organisation and to products and services the organisation supplies to others. Planning and prerequisites before coding include organisation-specific expectations and approved principles for secure coding, for both in-house and outsourced development; common and historical coding practices and defects that lead to information security vulnerabilities; configuring development tools such as integrated development environments to help enforce the creation of secure code; following guidance issued by the providers of development tools and execution environments; maintenance and use of updated development tools such as compilers; qualification of developers in writing secure code; secure design and architecture including threat modelling; secure coding standards and, where relevant, mandating their use; and the use of controlled environments for development.',N'Set up the standards, tools, environments and people before the first line is written.',N'secure coding principles, new development and reuse, in-house and outsourced, historical defects, IDE configured to enforce secure code, tool provider guidance, updated compilers and tools, developer qualification, secure design and architecture, threat modelling, secure coding standards mandated, controlled development environments',N'8.28 Guidance – Planning and before coding: secure coding principles should be used both for new developments and in reuse scenarios; these principles should be applied to development activities both within the organisation and for products and services supplied by the organisation to others; planning and prerequisites before coding should include (a) to (i)',NULL),
  (352,N'PR-352',N'Practices during coding',N'Apply during coding the secure coding practices specific to the programming languages and techniques being used; secure programming techniques such as pair programming, refactoring, peer review, security iterations and test-driven development; structured programming techniques; the documenting of code and removal of programming defects that can allow information security vulnerabilities to be exploited; and the prohibition of insecure design techniques such as hard-coded passwords, unapproved code samples and unauthenticated web services.',N'Write it the way the language requires, review it, and forbid the known-bad shortcuts.',N'language-specific secure coding, pair programming, refactoring, peer review, security iterations, test-driven development, structured programming, code documented, defects removed, hard-coded passwords prohibited, unapproved code samples, unauthenticated web services',N'8.28 Guidance – During coding: considerations during coding should include (a) secure coding practices specific to the programming languages and techniques being used, (b) using secure programming techniques such as pair programming, refactoring, peer review, security iterations and test-driven development, (c) using structured programming techniques, (d) documenting code and removing programming defects which can allow information security vulnerabilities to be exploited, (e) prohibiting the use of insecure design techniques, e.g. the use of hard-coded passwords, unapproved code samples and unauthenticated web services',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (353,N'PR-353',N'Evaluation before software is made operational',N'Conduct testing during and after development, using processes such as static application security testing to identify security vulnerabilities in software; and evaluate, before software is made operational, the attack surface and the principle of least privilege, and conduct an analysis of the most common programming errors documenting that these have been mitigated.',N'Before it goes live, test it and show the common errors have been dealt with.',N'testing during and after development, static application security testing, attack surface evaluated, least privilege, analysis of common programming errors, mitigation documented, before operational',N'8.28 Guidance – testing should be conducted during and after development; static application security testing (SAST) processes can identify security vulnerabilities in software; before software is made operational, the following should be evaluated: (a) attack surface and the principle of least privilege, (b) conducting an analysis of the most common programming errors and documenting that these have been mitigated',NULL),
  (354,N'PR-354',N'Review and maintenance after code is operational',N'After code has been made operational, ensure that updates are securely packaged and deployed; that reported information security vulnerabilities are handled; that errors and suspected attacks are logged and the logs regularly reviewed so that adjustments are made to the code as necessary; and that source code is protected against unauthorised access and tampering, for example by using configuration management tools which typically provide access control and version control features.',N'Keep the live code maintained: packaged updates, handled vulnerabilities, watched logs, protected source.',N'updates securely packaged and deployed, reported vulnerabilities handled, errors and suspected attacks logged, logs reviewed, code adjusted, source code protected, configuration management tools, access control, version control',N'8.28 Guidance – Review and maintenance: after code has been made operational, (a) updates should be securely packaged and deployed, (b) reported information security vulnerabilities should be handled, (c) errors and suspected attacks should be logged and logs regularly reviewed to make adjustments to the code as necessary, (d) source code should be protected against unauthorized access and tampering',NULL),
  (355,N'PR-355',N'Use of external tools and libraries',N'Consider, when using external tools and libraries, that external libraries are managed, for example by maintaining an inventory of libraries used and their versions, and regularly updated with release cycles; the selection, authorisation and reuse of well-vetted components, particularly authentication and cryptographic components; the licence, security and history of external components; that software is maintainable, tracked and originates from proven, reputable sources; and sufficiently long-term availability of development resources and artefacts.',N'Know which external libraries you depend on, that they are sound, and that they will still be there.',N'external libraries managed, inventory with versions, updated with release cycles, well-vetted components, authentication and cryptographic components, licence security and history, proven reputable sources, maintainable and tracked, long-term availability of resources and artefacts',N'8.28 Guidance – if using external tools and libraries, the organisation should consider (a) ensuring that external libraries are managed and regularly updated with release cycles, (b) selection, authorization and reuse of well-vetted components particularly authentication and cryptographic components, (c) the licence, security and history of external components, (d) ensuring that software is maintainable, tracked and originates from proven, reputable sources, (e) sufficiently long-term availability of development resources and artefacts',NULL),
  (356,N'PR-356',N'Modification of software packages',N'Consider, where a software package needs to be modified, the risk of built-in controls and integrity processes being compromised; whether to obtain the consent of the vendor; the possibility of obtaining the required changes from the vendor as standard program updates; the impact if the organisation becomes responsible for the future maintenance of the software as a result of the changes; and compatibility with other software in use.',N'Before changing a vendor''s package, work out what it costs you to own the change.',N'modification of software package, built-in controls compromised, integrity processes, vendor consent, changes as standard updates, future maintenance responsibility, compatibility with other software',N'8.28 Guidance – where a software package needs to be modified the following points should be considered: (a) the risk of built-in controls and integrity processes being compromised, (b) whether to obtain the consent of the vendor, (c) the possibility of obtaining the required changes from the vendor as standard program updates, (d) the impact if the organisation becomes responsible for the future maintenance of the software as a result of changes, (e) compatibility with other software in use',NULL),
  (357,N'PR-357',N'Protection of security-relevant and interpreted code',N'Ensure security-relevant code is invoked when necessary and is tamper-resistant, recognising that programs installed from compiled binary code have these properties only for data held within the application, and that for interpreted languages the concept works only when the code is executed on a server otherwise inaccessible by the users and processes that use it and its data is held in a similarly protected database — for example interpreted code run on a cloud service where access to the code itself requires administrator privileges, that administrator access being protected by mechanisms such as just-in-time administration and strong authentication, since if the application owner can access scripts by direct remote access to the server then in principle so can an attacker, and webservers being configured to prevent directory browsing in such cases. Design application code on the assumption that it is always subject to attack through error or malicious action, and design critical applications to be tolerant of internal faults, for example by checking that the output of a complex algorithm lies within safe bounds before the data is used in a safety or financial critical application, with the boundary-checking code kept simple so its correctness is easier to prove.',N'Make the security code unreachable and unalterable, and check the answers before trusting them.',N'security-relevant code invoked and tamper-resistant, compiled binary, interpreted languages, server inaccessible to users, protected database, administrator privileges, just-in-time administration, strong authentication, directory browsing prevented, assume always under attack, tolerant of internal faults, output bounds checking, simple boundary code',N'8.28 Other information – a guiding principle is to ensure security-relevant code is invoked when necessary and is tamper-resistant; programs installed from compiled binary code also have these properties but only for data held within the application; for interpreted languages the concept only works when the code is executed on a server that is otherwise inaccessible by the users and processes that use it, and that its data is held in a similarly protected database; such administrator access should be protected by security mechanisms such as just-in-time administration principles and strong authentication; webservers should be configured to prevent directory browsing; application code is best designed on the assumption that it is always subject to attack; critical applications can be designed to be tolerant of internal faults; some web applications are susceptible to vulnerabilities introduced by poor design and coding, such as database injection and cross-site scripting',NULL),
  (358,N'PR-358',N'Security testing within development',N'Define and implement security testing processes in the development life cycle, testing and verifying new information systems, upgrades and new versions thoroughly during the development processes, with security testing an integral part of the testing for systems or components rather than a separate exercise. Security testing is conducted against a set of requirements, which can be expressed as functional or non-functional, and includes testing of security functions such as user authentication, access restriction and use of cryptography; of secure coding; and of secure configurations, including those of operating systems, firewalls and other security components.',N'Test the security of what is built, against the requirements it was given.',N'security testing processes, development life cycle, new systems upgrades and versions, integral part of testing, functional and non-functional requirements, security functions, authentication, access restriction, cryptography, secure coding, secure configurations, operating systems, firewalls',N'8.29 Control; Guidance – new information systems, upgrades and new versions should be thoroughly tested and verified during the development processes; security testing should be an integral part of the testing for systems or components; security testing should be conducted against a set of requirements, which can be expressed as functional or non-functional; security testing should include testing of (a) security functions, (b) secure coding, (c) secure configurations including that of operating systems, firewalls and other security components',N'explicit ISO 27001 control'),
  (359,N'PR-359',N'Test planning and proportionality',N'Determine test plans using a set of criteria, with the extent of testing in proportion to the importance and nature of the system and the potential impact of the change being introduced. The test plan includes a detailed schedule of activities and tests; the inputs and expected outputs under a range of conditions; the criteria by which the results are evaluated; and the decision for further actions as necessary.',N'Plan the tests in proportion to what the system is worth and what the change could break.',N'test plan, criteria, extent proportionate to importance and nature, potential impact of the change, schedule of activities and tests, inputs and expected outputs, range of conditions, evaluation criteria, decision for further action',N'8.29 Guidance – test plans should be determined using a set of criteria; the extent of testing should be in proportion to the importance, nature of the system and the potential impact of the change being introduced; the test plan should include (a) detailed schedule of activities and tests, (b) inputs and expected outputs under a range of conditions, (c) criteria to evaluate the results, (d) decision for further actions as necessary',NULL),
  (360,N'PR-360',N'Automated testing tools and remediation verification',N'Leverage automated tools such as code analysis tools or vulnerability scanners, and verify the remediation of security related defects rather than accepting a report that they were fixed.',N'Use the tools, and re-test what was said to be fixed.',N'automated tools, code analysis, vulnerability scanners, security related defects, remediation verified, re-test, not accepted on assertion',N'8.29 Guidance – the organisation can leverage automated tools, such as code analysis tools or vulnerability scanners, and should verify the remediation of security related defects',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (361,N'PR-361',N'Independent acceptance testing for in-house development',N'Have such tests initially performed by the development team for in-house developments, and then undertake independent acceptance testing to ensure that the system works as expected and only as expected. Consider performing code review activities as a relevant element of testing for security flaws, including unanticipated inputs and conditions; performing vulnerability scanning to identify insecure configurations and system vulnerabilities; and performing penetration testing to identify insecure code and design.',N'Let the builders test first, then have someone independent confirm it does only what it should.',N'development team tests first, independent acceptance testing, works as expected and only as expected, code review for security flaws, unanticipated inputs and conditions, vulnerability scanning, insecure configurations, penetration testing, insecure code and design',N'8.29 Guidance – for in-house developments, such tests should initially be performed by the development team; independent acceptance testing should then be undertaken to ensure that the system works as expected and only as expected; the following should be considered: (a) performing code review activities as a relevant element for testing for security flaws, including un-anticipated inputs and conditions, (b) performing vulnerability scanning to identify insecure configurations and system vulnerabilities, (c) performing penetration testing to identify insecure code and design',NULL),
  (362,N'PR-362',N'Evaluation of outsourced development and purchased components',N'Follow an acquisition process for outsourced development and the purchasing of components, address the identified security requirements in the contracts with the supplier, and evaluate products and services against those criteria before acquisition.',N'Evaluate what you are buying against the security requirements before you buy it.',N'acquisition process, outsourced development, purchased components, security requirements in contracts, products and services evaluated against criteria, before acquisition',N'8.29 Guidance – for outsourced development and purchasing components, an acquisition process should be followed; contracts with the supplier should address the identified security requirements; products and services should be evaluated against these criteria before acquisition',NULL),
  (363,N'PR-363',N'Test environments and meta-testing',N'Perform testing in a test environment that matches the target production environment as closely as possible, so that the system does not introduce vulnerabilities to the organisation''s environment and the tests are reliable. Multiple test environments can be established for different kinds of testing, such as functional and performance testing, and these can be virtual with individual configurations simulating a variety of operating environments. Consider the testing and monitoring of test environments, tools and technologies themselves to ensure effective testing, and the same for the monitoring systems deployed in development, test and production settings, using judgement guided by the sensitivity of the systems and data to determine how many layers of meta-testing are useful.',N'Test somewhere that resembles production, and check the test machinery itself works.',N'test environment matches production, reliable tests, no vulnerabilities introduced, multiple test environments, functional and performance testing, virtual environments, testing of test environments and tools, monitoring of monitoring systems, meta-testing, judgement by sensitivity',N'8.29 Guidance – testing should be performed in a test environment that matches the target production environment as closely as possible to ensure that the system does not introduce vulnerabilities to the organisation''s environment and that the tests are reliable; Other information – multiple test environments can be established, which can be used for different kinds of testing; these different environments can be virtual, with individual configurations to simulate a variety of operating environments; testing and monitoring of test environments, tools and technologies also needs to be considered to ensure effective testing; the same considerations apply to monitoring of the monitoring systems deployed in development, test and production settings; judgement is needed, guided by the sensitivity of the systems and data, to determine how many layers of meta-testing are useful',NULL),
  (364,N'PR-364',N'Direction, monitoring and review of outsourced development',N'Direct, monitor and review the activities related to outsourced system development, communicating and agreeing requirements and expectations where system development is outsourced, and continually monitoring and reviewing whether the delivery of outsourced work meets those expectations, across the organisation''s entire external supply chain.',N'Set the expectations, then keep checking the work against them.',N'direct monitor and review, outsourced system development, requirements and expectations communicated and agreed, continual monitoring, delivery meets expectations, entire external supply chain',N'8.30 Control; Guidance – where system development is outsourced, the organisation should communicate and agree requirements and expectations, and continually monitor and review whether the delivery of outsourced work meets these expectations; the following points should be considered across the organisation''s entire external supply chain',N'Rewrite,explicit ISO 27001 control'),
  (365,N'PR-365',N'Contractual and ownership position for outsourced development',N'Address in the arrangement the licensing agreements, code ownership and intellectual property rights related to the outsourced content; the contractual requirements for secure design, coding and testing practices; escrow agreements for the software source code, for example if the supplier goes out of business; the contractual right to audit development processes and controls; and applicable legislation, such as on the protection of personal data.',N'Settle who owns the code, how it must be built, and what happens if the supplier disappears.',N'licensing agreements, code ownership, intellectual property rights, contractual requirements for secure design coding and testing, source code escrow, supplier goes out of business, right to audit development processes and controls, applicable legislation, personal data protection',N'8.30 Guidance – (a) licensing agreements, code ownership and intellectual property rights related to the outsourced content, (b) contractual requirements for secure design, coding and testing practices, (h) escrow agreements for the software source code, (i) contractual right to audit development processes and controls, (k) taking consideration of applicable legislation',NULL),
  (366,N'PR-366',N'Threat model and development environment requirements provided to the developer',N'Provide the threat model for the external developers to consider, and set the security requirements for the development environment in which the outsourced work is performed.',N'Give the developer the threat picture, and say how their environment must be secured.',N'threat model provided, external developers, security requirements for the development environment, supplier environment, controls required of the developer''s environment',N'8.30 Guidance – (c) provision of the threat model to consider by external developers, (j) security requirements for the development environment',NULL),
  (367,N'PR-367',N'Evidence and acceptance of outsourced deliverables',N'Require acceptance testing for the quality and accuracy of the deliverables; the provision of evidence that minimum acceptable levels of security and privacy capabilities are established, such as assurance reports; the provision of evidence that sufficient testing has been applied to guard against the presence of malicious content, both intentional and unintentional, upon delivery; and the provision of evidence that sufficient testing has been applied to guard against the presence of known vulnerabilities.',N'Accept nothing without testing it and without evidence of what the supplier tested.',N'acceptance testing, quality and accuracy of deliverables, evidence of minimum security and privacy capabilities, assurance reports, evidence of testing against malicious content, intentional and unintentional, evidence of testing against known vulnerabilities',N'8.30 Guidance – (d) acceptance testing for the quality and accuracy of the deliverables, (e) provision of evidence that minimum acceptable levels of security and privacy capabilities are established (e.g. assurance reports), (f) provision of evidence that sufficient testing has been applied to guard against the presence of malicious content (both intentional and unintentional) upon delivery, (g) provision of evidence that sufficient testing has been applied to guard against the presence of known vulnerabilities',NULL),
  (368,N'PR-368',N'Separation of environments and deployment rules',N'Identify and implement the level of separation between production, testing and development environments that is necessary to prevent production problems: adequately separating development and production systems and operating them in different domains, for example in separate virtual or physical environments; defining, documenting and implementing rules and authorisation for the deployment of software from development to production status; and displaying appropriate environment identification labels in menus to reduce the risk of error.',N'Keep the environments apart, and make it obvious which one you are in.',N'separation of production test and development, level of separation identified, different domains, separate virtual or physical environments, deployment rules from development to production, authorisation, environment identification labels, risk of error',N'8.31 Control; Guidance – the level of separation between production, testing and development environments that is necessary to prevent production problems should be identified and implemented; (a) adequately separating development and production systems and operating them in different domains, (b) defining, documenting and implementing rules and authorization for the deployment of software from development to production status, (f) displaying appropriate environment identification labels in menus to reduce the risk of error',N'explicit ISO 27001 control');
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (369,N'PR-369',N'Testing outside production and removal of development tools',N'Test changes to production systems and applications in a testing or staging environment prior to applying them to production systems; do not test in production environments except in circumstances that have been defined and approved; and ensure compilers, editors and other development tools or utility programs are not accessible from production systems when not required.',N'Test it somewhere else first, and leave the build tools out of production.',N'testing before production, testing or staging environment, no testing in production, defined and approved exceptions, compilers editors and development tools not accessible from production, utility programs',N'8.31 Guidance – (c) testing changes to production systems and applications in a testing or staging environment prior to being applied to production systems, (d) not testing in production environments except in circumstances that have been defined and approved, (e) compilers, editors and other development tools or utility programs not being accessible from production systems when not required',NULL),
  (370,N'PR-370',N'Protection of development and testing environments',N'Protect development and testing environments in all cases, considering the patching and updating of all the development, integration and testing tools including builders, integrators, compilers, configuration systems and libraries; the secure configuration of systems and software; the control of access to the environments; the monitoring of change to the environment and the code stored in it; the secure monitoring of the environments; and the taking of backups of the environments.',N'The development environment is a real environment; patch it, configure it, control it, watch it, back it up.',N'development and testing environments protected, patching of development integration and testing tools, builders integrators compilers configuration systems libraries, secure configuration, access control, monitoring of change to environment and code, secure monitoring, backups',N'8.31 Guidance – in all cases, development and testing environments should be protected considering (a) patching and updating of all the development, integration and testing tools (including builders, integrators, compilers, configuration systems and libraries), (b) secure configuration of systems and software, (c) control of access to the environments, (d) monitoring of change to the environment and code stored therein, (e) secure monitoring of the environments, (f) taking backups of the environments',NULL),
  (371,N'PR-371',N'Segregation between development and production change',N'Ensure a single person does not have the ability to make changes to both development and production without prior review and approval, achieved for example through segregation of access rights or through rules that are monitored; and in exceptional situations implement additional measures such as detailed logging and real-time monitoring in order to detect and act on unauthorised changes. Measures and procedures include carefully designed roles in conjunction with implementing segregation of duty requirements and adequate monitoring processes, recognising that developers and testers having access to production systems can introduce significant risks and that a known and stable environment is needed in which to perform meaningful testing.',N'No one person changes both sides without review, and where that cannot hold, watch it closely.',N'single person cannot change development and production, prior review and approval, segregation of access rights, monitored rules, exceptional situations, detailed logging, real-time monitoring, unauthorised changes detected, designed roles, segregation of duties, developer access to production, known and stable environment',N'8.31 Guidance – a single person should not have the ability to make changes to both development and production without prior review and approval; this can be achieved for example through segregation of access rights or through rules that are monitored; in exceptional situations, additional measures such as detailed logging and real-time monitoring should be implemented in order to detect and act on unauthorized changes; Other information – without adequate measures and procedures, developers and testers having access to production systems can introduce significant risks; measures and procedures include carefully designed roles in conjunction with implementing segregation of duty requirements and having adequate monitoring processes in place',NULL),
  (372,N'PR-372',N'Sensitive information and blurred or specialised environments',N'Do not copy sensitive information into the development and testing system environments unless equivalent controls are provided for those systems, recognising that development and testing personnel pose a threat to the confidentiality of production information. Where the distinction between development, test and production environments is deliberately blurred — testing carried out in a development environment, controlled rollouts to live users or servers such as a small population of pilot users, product testing through live use inside the organisation, or two identical production environments of which only one is live at any time — treat those arrangements deliberately, and apply the same considerations to training environments used for end user training.',N'Sensitive data only where the controls match, and think through the cases where the line is deliberately blurred.',N'sensitive information not copied to development and test, equivalent controls, confidentiality threat from development personnel, blurred environments, pilot users, controlled rollout, live use product testing, two identical production environments, blue-green, training environments, end user training',N'8.31 Guidance – (g) not copying sensitive information into the development and testing system environments unless equivalent controls are provided for the development and testing systems; Other information – development and testing personnel also pose a threat to the confidentiality of production information; in some cases the distinction between development, test and production environments can be deliberately blurred and testing can be carried out in a development environment or through controlled rollouts to live users or servers; in some cases product testing can occur through live use of the product inside the organisation; to reduce downtime of live deployments two identical production environments can be supported where only one is live at any one time; organisations can also consider the guidance provided in this section for training environments when conducting end user training',NULL),
  (373,N'PR-373',N'Change management rules and documented procedures',N'Subject changes to information processing facilities and information systems to change management procedures. The introduction of new systems and major changes to existing systems follow agreed rules and a formal process of documentation, specification, testing, quality control and managed implementation; management responsibilities and procedures are in place to ensure satisfactory control of all changes; and the change control procedures are documented and enforced to ensure the confidentiality, integrity and availability of information in information processing facilities and information systems, for the entire system development life cycle from the early design stages through all subsequent maintenance efforts. Wherever practicable, change control procedures for ICT infrastructure and software are integrated.',N'One documented, enforced change process covering the whole life of the system.',N'change management procedures, new systems and major changes, agreed rules, documentation specification testing quality control, managed implementation, management responsibilities, documented and enforced, confidentiality integrity availability, entire system development life cycle, infrastructure and software procedures integrated',N'8.32 Control; Guidance – introduction of new systems and major changes to existing systems should follow agreed rules and a formal process of documentation, specification, testing, quality control and managed implementation; management responsibilities and procedures should be in place to ensure satisfactory control of all changes; change control procedures should be documented and enforced to ensure the confidentiality, integrity and availability of information in information processing facilities and information systems, for the entire system development life cycle from the early design stages through all subsequent maintenance efforts; wherever practicable, change control procedures for ICT infrastructure and software should be integrated',N'explicit ISO 27001 control'),
  (374,N'PR-374',N'Planning, authorisation and communication of changes',N'Include in the change control procedures the planning and assessment of the potential impact of changes considering all dependencies; the authorisation of changes; and the communication of changes to the relevant interested parties.',N'Work out what the change touches, get it authorised, and tell the people affected.',N'planning of changes, potential impact assessed, all dependencies considered, authorisation of changes, communication to interested parties, affected parties informed',N'8.32 Guidance – the change control procedures should include (a) planning and assessing the potential impact of changes considering all dependencies, (b) authorization of changes, (c) communicating changes to relevant interested parties',NULL),
  (375,N'PR-375',N'Testing, implementation and fall-back',N'Include in the change control procedures the tests and acceptance of tests for the changes; the implementation of changes including deployment plans; and emergency and contingency considerations including fall-back procedures.',N'Test it, plan the deployment, and know how to get back.',N'tests and acceptance of tests, implementation of changes, deployment plans, emergency considerations, contingency, fall-back procedures, rollback',N'8.32 Guidance – the change control procedures should include (d) tests and acceptance of tests for the changes, (e) implementation of changes including deployment plans, (f) emergency and contingency considerations including fall-back procedures',NULL),
  (376,N'PR-376',N'Change records and consequential documentation',N'Maintain records of changes that include the planning and impact assessment, the authorisation, the communication, the tests and their acceptance, the implementation and the emergency and fall-back considerations; and ensure that operating documentation and user procedures are changed as necessary to remain appropriate, and that ICT continuity plans and response and recovery procedures are changed as necessary to remain appropriate.',N'Record the change, and update everything that describes how the system now works.',N'records of changes, planning impact authorisation communication tests implementation fall-back, operating documentation updated, user procedures updated, ICT continuity plans updated, response and recovery procedures updated, remain appropriate',N'8.32 Guidance – the change control procedures should include (g) maintaining records of changes that include all of the above, (h) ensuring that operating documentation and user procedures are changed as necessary to remain appropriate, (i) ensuring that ICT continuity plans and response and recovery procedures are changed as necessary to remain appropriate',NULL);
INSERT #prac
  (seq,sheet_code,practice_name,practice_statement,objective,keywords,source_reference,reviewer_note) VALUES
  (377,N'PR-377',N'Scope of change control across the production environment',N'Apply the control to changes of applications and infrastructures, recognising that the production environment includes operating systems, databases and middleware platforms; that changing software can impact the production environment and vice versa; and that good practice includes testing ICT components in an environment segregated from both the production and development environments, which provides control over new software and additional protection of operational information used for testing purposes, and which includes patches, service packs and other updates.',N'Change control covers the platforms too, not only the application, and patches are changes.',N'applications and infrastructures, production environment includes operating systems databases and middleware, software and environment impact each other, testing in a segregated environment, control over new software, protection of operational information used for testing, patches service packs and other updates',N'8.32 Other information – inadequate control of changes to information processing facilities and information systems is a common cause of system or security failures; changes to the production environment, especially when transferring software from development to operational environment, can impact on the integrity and availability of applications; changing software can impact the production environment and vice versa; good practice includes the testing of ICT components in an environment segregated from both the production and development environments; this should include patches, service packs and other updates; production environment includes operating systems, databases and middleware platforms; the control should be applied for changes of applications and infrastructures',NULL),
  (378,N'PR-378',N'Selection of test information',N'Select test information so as to ensure the reliability of test results and the confidentiality of the relevant operational information, recognising that system and acceptance testing can require substantial volumes of test information as close as possible to operational information. Sensitive information, including personally identifiable information, is not copied into the development and testing environments.',N'Choose test data that makes the test valid without exposing what it came from.',N'test information selected, reliability of test results, confidentiality of operational information, substantial volumes, close to operational information, sensitive information not copied, personally identifiable information, development and testing environments',N'8.33 Control; Guidance – test information should be selected to ensure the reliability of tests results and the confidentiality of the relevant operational information; sensitive information (including personally identifiable information) should not be copied into the development and testing environments; Other information – system and acceptance testing can require substantial volumes of test information that are as close as possible to operational information',N'Rewrite,explicit ISO 27001 control'),
  (379,N'PR-379',N'Controls over copies of operational information used for testing',N'Apply the following to protect copies of operational information used for testing purposes, whether the test environment is built in-house or on a cloud service: applying the same access control procedures to test environments as those applied to operational environments; having a separate authorisation each time operational information is copied to a test environment; logging the copying and use of operational information to provide an audit trail; protecting sensitive information by removal or masking if it is used for testing; and properly deleting operational information from a test environment immediately after the testing is complete, to prevent unauthorised use of test information.',N'Same access controls, fresh authorisation each time, logged, masked, and deleted when done.',N'copies of operational information, in-house or cloud test environment, same access control procedures as operational, separate authorisation each copy, logging of copying and use, audit trail, removal or masking of sensitive information, deletion immediately after testing, unauthorised use prevented',N'8.33 Guidance – the following guidelines should be applied to protect the copies of operational information, when used for testing purposes, whether the test environment is built in-house or on a cloud service: (a) applying the same access control procedures to test environments as those applied to operational environments, (b) having a separate authorization each time operational information is copied to a test environment, (c) logging the copying and use of operational information to provide an audit trail, (d) protecting sensitive information by removal or masking if used for testing, (e) properly deleting operational information from a test environment immediately after the testing is complete to prevent unauthorized use of test information',NULL),
  (380,N'PR-380',N'Secure storage and restricted use of test information',N'Store test information securely, to prevent tampering which can otherwise lead to invalid results, and use it only for testing purposes.',N'Keep the test data safe from alteration, and use it for nothing else.',N'test information securely stored, tampering prevented, invalid results, integrity of test data, used only for testing purposes, no secondary use',N'8.33 Guidance – test information should be securely stored (to prevent tampering, which can otherwise lead to invalid results) and only used for testing purposes',NULL),
  (381,N'PR-381',N'Planning and agreement of audit and assurance activity',N'Plan and agree audit tests and other assurance activities involving the assessment of operational systems between the tester and appropriate management, so as to minimise their impact on operational systems and business processes: agreeing audit requests for access to systems and data with appropriate management; agreeing and controlling the scope of technical audit tests; identifying and agreeing requests for special or additional processing, such as running audit tools; and running audit tests that can affect system availability outside business hours.',N'Agree what the tester will do, to what, with which tools and when, before they start.',N'audit tests and assurance activities, planned and agreed with management, access to systems and data agreed, scope of technical tests agreed and controlled, special or additional processing, audit tools, tests affecting availability outside business hours',N'8.34 Control; Guidance – (a) agreeing audit requests for access to systems and data with appropriate management, (b) agreeing and controlling the scope of technical audit tests, (f) identifying and agreeing on requests for special or additional processing, such as running audit tools, (g) running audit tests that can affect system availability outside business hours',N'explicit ISO 27001 control'),
  (382,N'PR-382',N'Read-only access and controlled handling of extracted files',N'Limit audit tests to read-only access to software and data, and where read-only access is not available to obtain the necessary information, have the test executed by an experienced administrator who has the necessary access rights on behalf of the auditor. Allow access other than read-only only for isolated copies of system files, deleting them when the audit is completed or giving them appropriate protection where there is an obligation to keep such files under audit documentation requirements.',N'Read-only where possible, an experienced administrator where not, and isolated copies otherwise.',N'read-only access to software and data, experienced administrator executes on behalf of the auditor, necessary access rights, non-read-only only on isolated copies, deleted when the audit completes, protected where audit documentation requires retention',N'8.34 Guidance – (c) limiting audit tests to read-only access to software and data; if read-only access is not available to obtain the necessary information, executing the test by an experienced administrator who has the necessary access rights on behalf of the auditor; (e) only allowing access other than read-only for isolated copies of system files, deleting them when the audit is completed, or giving them appropriate protection if there is an obligation to keep such files under audit documentation requirements',NULL),
  (383,N'PR-383',N'Security of the devices used for audit access and logging of that access',N'Establish and verify the security requirements of the devices used for accessing the systems, such as laptops or tablets, before allowing access where access is granted — for example antivirus and patching — and monitor and log all access for audit and test purposes.',N'Check the auditor''s device before it connects, and log everything it does.',N'devices used for audit access, laptops and tablets, security requirements established and verified before access, antivirus, patching, access monitored and logged, audit and test purposes',N'8.34 Guidance – (d) if access is granted, establishing and verifying the security requirements (e.g. antivirus and patching) of the devices used for accessing the systems (e.g. laptops or tablets) before allowing the access, (h) monitoring and logging all access for audit and test purposes',NULL),
  (384,N'PR-384',N'Audit testing on development and test systems',N'Recognise that audit tests and other assurance activities can also happen on development and test systems, where such tests can impact for example the integrity of code or lead to the disclosure of any sensitive information held in those environments, and apply the same planning, agreement and control to them.',N'The same rules apply when the auditor tests the development and test systems.',N'audit tests on development and test systems, integrity of code impacted, disclosure of sensitive information in those environments, same planning agreement and control applied',N'8.34 Other information – audit tests and other assurance activities can also happen on development and test systems, where such tests can impact for example the integrity of code or lead to disclosure of any sensitive information held in such environments',NULL);

INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (1,N'Information security policy definition and approval',94,N'5.1'),
  (1,N'Information security policy definition and approval',125,N'5.2'),
  (1,N'Information security policy definition and approval',127,N'5.4'),
  (1,N'Information security policy definition and approval',154,N'5.31'),
  (1,N'Information security policy definition and approval',159,N'5.36'),
  (1,N'Information security policy definition and approval',162,N'6.2'),
  (1,N'Information security policy definition and approval',163,N'6.3'),
  (1,N'Information security policy definition and approval',191,N'8.9'),
  (1,N'Information security policy definition and approval',195,N'8.13'),
  (1,N'Information security policy definition and approval',197,N'8.15'),
  (1,N'Information security policy definition and approval',206,N'8.24'),
  (2,N'Topic-specific policy development and approval',94,N'5.1'),
  (2,N'Topic-specific policy development and approval',125,N'5.2'),
  (2,N'Topic-specific policy development and approval',126,N'5.3'),
  (2,N'Topic-specific policy development and approval',133,N'5.10'),
  (2,N'Topic-specific policy development and approval',135,N'5.12'),
  (2,N'Topic-specific policy development and approval',137,N'5.14'),
  (2,N'Topic-specific policy development and approval',138,N'5.15'),
  (2,N'Topic-specific policy development and approval',142,N'5.19'),
  (2,N'Topic-specific policy development and approval',146,N'5.23'),
  (2,N'Topic-specific policy development and approval',149,N'5.26'),
  (2,N'Topic-specific policy development and approval',154,N'5.31'),
  (2,N'Topic-specific policy development and approval',155,N'5.32'),
  (2,N'Topic-specific policy development and approval',157,N'5.34'),
  (2,N'Topic-specific policy development and approval',159,N'5.36'),
  (2,N'Topic-specific policy development and approval',162,N'6.2'),
  (2,N'Topic-specific policy development and approval',163,N'6.3'),
  (2,N'Topic-specific policy development and approval',167,N'6.7'),
  (2,N'Topic-specific policy development and approval',175,N'7.7'),
  (2,N'Topic-specific policy development and approval',178,N'7.10'),
  (2,N'Topic-specific policy development and approval',190,N'8.8'),
  (2,N'Topic-specific policy development and approval',191,N'8.9'),
  (2,N'Topic-specific policy development and approval',195,N'8.13'),
  (2,N'Topic-specific policy development and approval',197,N'8.15'),
  (2,N'Topic-specific policy development and approval',206,N'8.24'),
  (3,N'Security policy publication and communication',94,N'5.1'),
  (3,N'Security policy publication and communication',125,N'5.2'),
  (3,N'Security policy publication and communication',126,N'5.3'),
  (3,N'Security policy publication and communication',129,N'5.6'),
  (3,N'Security policy publication and communication',133,N'5.10'),
  (3,N'Security policy publication and communication',135,N'5.12'),
  (3,N'Security policy publication and communication',136,N'5.13'),
  (3,N'Security policy publication and communication',137,N'5.14'),
  (3,N'Security policy publication and communication',138,N'5.15'),
  (3,N'Security policy publication and communication',142,N'5.19'),
  (3,N'Security policy publication and communication',146,N'5.23'),
  (3,N'Security policy publication and communication',149,N'5.26'),
  (3,N'Security policy publication and communication',155,N'5.32'),
  (3,N'Security policy publication and communication',157,N'5.34'),
  (3,N'Security policy publication and communication',163,N'6.3'),
  (3,N'Security policy publication and communication',167,N'6.7'),
  (3,N'Security policy publication and communication',175,N'7.7'),
  (3,N'Security policy publication and communication',178,N'7.10'),
  (4,N'Policy acknowledgement collection',94,N'5.1'),
  (4,N'Policy acknowledgement collection',125,N'5.2'),
  (4,N'Policy acknowledgement collection',127,N'5.4'),
  (4,N'Policy acknowledgement collection',133,N'5.10'),
  (4,N'Policy acknowledgement collection',135,N'5.12'),
  (4,N'Policy acknowledgement collection',137,N'5.14'),
  (4,N'Policy acknowledgement collection',138,N'5.15');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (4,N'Policy acknowledgement collection',140,N'5.17'),
  (4,N'Policy acknowledgement collection',142,N'5.19'),
  (4,N'Policy acknowledgement collection',146,N'5.23'),
  (4,N'Policy acknowledgement collection',155,N'5.32'),
  (4,N'Policy acknowledgement collection',157,N'5.34'),
  (4,N'Policy acknowledgement collection',162,N'6.2'),
  (4,N'Policy acknowledgement collection',163,N'6.3'),
  (4,N'Policy acknowledgement collection',167,N'6.7'),
  (4,N'Policy acknowledgement collection',175,N'7.7'),
  (4,N'Policy acknowledgement collection',178,N'7.10'),
  (5,N'Security policy review and update',94,N'5.1'),
  (5,N'Security policy review and update',125,N'5.2'),
  (5,N'Security policy review and update',126,N'5.3'),
  (5,N'Security policy review and update',128,N'5.5'),
  (5,N'Security policy review and update',149,N'5.26'),
  (5,N'Security policy review and update',152,N'5.29'),
  (5,N'Security policy review and update',154,N'5.31'),
  (5,N'Security policy review and update',158,N'5.35'),
  (5,N'Security policy review and update',162,N'6.2'),
  (5,N'Security policy review and update',195,N'8.13'),
  (5,N'Security policy review and update',197,N'8.15'),
  (5,N'Security policy review and update',206,N'8.24'),
  (6,N'Policy exception and exemption management',94,N'5.1'),
  (6,N'Policy exception and exemption management',125,N'5.2'),
  (6,N'Policy exception and exemption management',126,N'5.3'),
  (6,N'Policy exception and exemption management',152,N'5.29'),
  (6,N'Policy exception and exemption management',159,N'5.36'),
  (6,N'Policy exception and exemption management',173,N'7.5'),
  (6,N'Policy exception and exemption management',189,N'8.7'),
  (6,N'Policy exception and exemption management',190,N'8.8'),
  (6,N'Policy exception and exemption management',209,N'8.27'),
  (6,N'Policy exception and exemption management',213,N'8.31'),
  (7,N'Information security roles and responsibilities definition',125,N'5.2'),
  (7,N'Information security roles and responsibilities definition',127,N'5.4'),
  (7,N'Information security roles and responsibilities definition',128,N'5.5'),
  (7,N'Information security roles and responsibilities definition',129,N'5.6'),
  (7,N'Information security roles and responsibilities definition',131,N'5.8'),
  (7,N'Information security roles and responsibilities definition',138,N'5.15'),
  (7,N'Information security roles and responsibilities definition',142,N'5.19'),
  (7,N'Information security roles and responsibilities definition',145,N'5.22'),
  (7,N'Information security roles and responsibilities definition',146,N'5.23'),
  (7,N'Information security roles and responsibilities definition',147,N'5.24'),
  (7,N'Information security roles and responsibilities definition',150,N'5.27'),
  (7,N'Information security roles and responsibilities definition',153,N'5.30'),
  (7,N'Information security roles and responsibilities definition',154,N'5.31'),
  (7,N'Information security roles and responsibilities definition',157,N'5.34'),
  (7,N'Information security roles and responsibilities definition',160,N'5.37'),
  (7,N'Information security roles and responsibilities definition',173,N'7.5'),
  (7,N'Information security roles and responsibilities definition',190,N'8.8'),
  (7,N'Information security roles and responsibilities definition',191,N'8.9'),
  (7,N'Information security roles and responsibilities definition',201,N'8.19'),
  (7,N'Information security roles and responsibilities definition',202,N'8.20'),
  (7,N'Information security roles and responsibilities definition',204,N'8.22'),
  (7,N'Information security roles and responsibilities definition',206,N'8.24'),
  (7,N'Information security roles and responsibilities definition',209,N'8.27'),
  (7,N'Information security roles and responsibilities definition',214,N'8.32'),
  (8,N'Information security role appointment and succession',125,N'5.2'),
  (8,N'Information security role appointment and succession',127,N'5.4'),
  (8,N'Information security role appointment and succession',128,N'5.5'),
  (8,N'Information security role appointment and succession',129,N'5.6');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (8,N'Information security role appointment and succession',132,N'5.9'),
  (8,N'Information security role appointment and succession',134,N'5.11'),
  (8,N'Information security role appointment and succession',145,N'5.22'),
  (8,N'Information security role appointment and succession',147,N'5.24'),
  (8,N'Information security role appointment and succession',153,N'5.30'),
  (8,N'Information security role appointment and succession',154,N'5.31'),
  (8,N'Information security role appointment and succession',157,N'5.34'),
  (8,N'Information security role appointment and succession',161,N'6.1'),
  (8,N'Information security role appointment and succession',165,N'6.5'),
  (8,N'Information security role appointment and succession',190,N'8.8'),
  (9,N'Delegated security task oversight',125,N'5.2'),
  (9,N'Delegated security task oversight',132,N'5.9'),
  (9,N'Delegated security task oversight',174,N'7.6'),
  (9,N'Delegated security task oversight',185,N'8.3'),
  (9,N'Delegated security task oversight',200,N'8.18'),
  (9,N'Delegated security task oversight',202,N'8.20'),
  (9,N'Delegated security task oversight',206,N'8.24'),
  (9,N'Delegated security task oversight',208,N'8.26'),
  (9,N'Delegated security task oversight',213,N'8.31'),
  (10,N'Information security role competence management',125,N'5.2'),
  (10,N'Information security role competence management',127,N'5.4'),
  (10,N'Information security role competence management',129,N'5.6'),
  (10,N'Information security role competence management',132,N'5.9'),
  (10,N'Information security role competence management',147,N'5.24'),
  (10,N'Information security role competence management',151,N'5.28'),
  (10,N'Information security role competence management',153,N'5.30'),
  (10,N'Information security role competence management',158,N'5.35'),
  (10,N'Information security role competence management',161,N'6.1'),
  (10,N'Information security role competence management',163,N'6.3'),
  (10,N'Information security role competence management',184,N'8.2'),
  (10,N'Information security role competence management',190,N'8.8'),
  (10,N'Information security role competence management',197,N'8.15'),
  (10,N'Information security role competence management',198,N'8.16'),
  (10,N'Information security role competence management',207,N'8.25'),
  (10,N'Information security role competence management',210,N'8.28'),
  (11,N'Segregation of duties rule set and role design',126,N'5.3'),
  (11,N'Segregation of duties rule set and role design',138,N'5.15'),
  (11,N'Segregation of duties rule set and role design',141,N'5.18'),
  (12,N'Segregation of duties check at access provisioning',126,N'5.3'),
  (12,N'Segregation of duties check at access provisioning',138,N'5.15'),
  (12,N'Segregation of duties check at access provisioning',141,N'5.18'),
  (13,N'Maker-checker enforcement in workflows',126,N'5.3'),
  (13,N'Maker-checker enforcement in workflows',138,N'5.15'),
  (13,N'Maker-checker enforcement in workflows',141,N'5.18'),
  (14,N'Segregation of duties conflict detection and treatment',126,N'5.3'),
  (14,N'Segregation of duties conflict detection and treatment',141,N'5.18'),
  (15,N'Management security leadership and oversight',127,N'5.4'),
  (15,N'Management security leadership and oversight',130,N'5.7'),
  (15,N'Management security leadership and oversight',158,N'5.35'),
  (15,N'Management security leadership and oversight',163,N'6.3'),
  (16,N'Information security resource planning',127,N'5.4'),
  (16,N'Information security resource planning',145,N'5.22'),
  (17,N'Role-based security expectation guidelines',127,N'5.4'),
  (17,N'Role-based security expectation guidelines',162,N'6.2'),
  (18,N'Pre-access information security briefing',127,N'5.4'),
  (18,N'Pre-access information security briefing',133,N'5.10'),
  (18,N'Pre-access information security briefing',140,N'5.17'),
  (18,N'Pre-access information security briefing',161,N'6.1'),
  (18,N'Pre-access information security briefing',162,N'6.2'),
  (18,N'Pre-access information security briefing',163,N'6.3');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (18,N'Pre-access information security briefing',165,N'6.5'),
  (19,N'Confidential security violation reporting',127,N'5.4'),
  (20,N'Authority contact management',128,N'5.5'),
  (20,N'Authority contact management',147,N'5.24'),
  (20,N'Authority contact management',149,N'5.26'),
  (20,N'Authority contact management',157,N'5.34'),
  (20,N'Authority contact management',160,N'5.37'),
  (20,N'Authority contact management',165,N'6.5'),
  (20,N'Authority contact management',169,N'7.1'),
  (20,N'Authority contact management',179,N'7.11'),
  (20,N'Authority contact management',214,N'8.32'),
  (21,N'Regulatory incident notification',128,N'5.5'),
  (21,N'Regulatory incident notification',147,N'5.24'),
  (21,N'Regulatory incident notification',149,N'5.26'),
  (21,N'Regulatory incident notification',157,N'5.34'),
  (21,N'Regulatory incident notification',183,N'8.1'),
  (22,N'Regulatory expectation monitoring',128,N'5.5'),
  (22,N'Regulatory expectation monitoring',154,N'5.31'),
  (22,N'Regulatory expectation monitoring',158,N'5.35'),
  (22,N'Regulatory expectation monitoring',162,N'6.2'),
  (23,N'Special interest group membership management',129,N'5.6'),
  (23,N'Special interest group membership management',130,N'5.7'),
  (23,N'Special interest group membership management',147,N'5.24'),
  (23,N'Special interest group membership management',149,N'5.26'),
  (23,N'Special interest group membership management',163,N'6.3'),
  (23,N'Special interest group membership management',165,N'6.5'),
  (23,N'Special interest group membership management',169,N'7.1'),
  (23,N'Special interest group membership management',189,N'8.7'),
  (23,N'Special interest group membership management',190,N'8.8'),
  (24,N'Security information sharing with external communities',129,N'5.6'),
  (24,N'Security information sharing with external communities',130,N'5.7'),
  (24,N'Security information sharing with external communities',144,N'5.21'),
  (24,N'Security information sharing with external communities',147,N'5.24'),
  (24,N'Security information sharing with external communities',149,N'5.26'),
  (24,N'Security information sharing with external communities',162,N'6.2'),
  (24,N'Security information sharing with external communities',189,N'8.7'),
  (24,N'Security information sharing with external communities',190,N'8.8'),
  (24,N'Security information sharing with external communities',194,N'8.12'),
  (24,N'Security information sharing with external communities',197,N'8.15'),
  (24,N'Security information sharing with external communities',198,N'8.16'),
  (24,N'Security information sharing with external communities',205,N'8.23'),
  (24,N'Security information sharing with external communities',209,N'8.27'),
  (24,N'Security information sharing with external communities',210,N'8.28'),
  (24,N'Security information sharing with external communities',212,N'8.30'),
  (25,N'Threat intelligence requirements and source management',130,N'5.7'),
  (25,N'Threat intelligence requirements and source management',189,N'8.7'),
  (25,N'Threat intelligence requirements and source management',190,N'8.8'),
  (26,N'Threat intelligence collection and analysis',129,N'5.6'),
  (26,N'Threat intelligence collection and analysis',130,N'5.7'),
  (26,N'Threat intelligence collection and analysis',190,N'8.8'),
  (26,N'Threat intelligence collection and analysis',194,N'8.12'),
  (26,N'Threat intelligence collection and analysis',197,N'8.15'),
  (26,N'Threat intelligence collection and analysis',198,N'8.16'),
  (26,N'Threat intelligence collection and analysis',205,N'8.23'),
  (26,N'Threat intelligence collection and analysis',209,N'8.27'),
  (26,N'Threat intelligence collection and analysis',210,N'8.28'),
  (26,N'Threat intelligence collection and analysis',212,N'8.30'),
  (27,N'Threat intelligence reporting',130,N'5.7'),
  (28,N'Threat intelligence operationalisation',130,N'5.7'),
  (28,N'Threat intelligence operationalisation',131,N'5.8');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (29,N'Project security screening and planning',127,N'5.4'),
  (29,N'Project security screening and planning',131,N'5.8'),
  (30,N'Project security requirements definition',131,N'5.8'),
  (31,N'Project security risk management',131,N'5.8'),
  (32,N'Project security stage-gate review',131,N'5.8'),
  (33,N'Asset inventory maintenance',125,N'5.2'),
  (33,N'Asset inventory maintenance',132,N'5.9'),
  (33,N'Asset inventory maintenance',133,N'5.10'),
  (33,N'Asset inventory maintenance',134,N'5.11'),
  (33,N'Asset inventory maintenance',135,N'5.12'),
  (33,N'Asset inventory maintenance',144,N'5.21'),
  (33,N'Asset inventory maintenance',155,N'5.32'),
  (33,N'Asset inventory maintenance',169,N'7.1'),
  (33,N'Asset inventory maintenance',170,N'7.2'),
  (33,N'Asset inventory maintenance',178,N'7.10'),
  (33,N'Asset inventory maintenance',179,N'7.11'),
  (33,N'Asset inventory maintenance',180,N'7.12'),
  (33,N'Asset inventory maintenance',181,N'7.13'),
  (33,N'Asset inventory maintenance',182,N'7.14'),
  (33,N'Asset inventory maintenance',183,N'8.1'),
  (33,N'Asset inventory maintenance',184,N'8.2'),
  (33,N'Asset inventory maintenance',188,N'8.6'),
  (33,N'Asset inventory maintenance',190,N'8.8'),
  (33,N'Asset inventory maintenance',191,N'8.9'),
  (33,N'Asset inventory maintenance',200,N'8.18'),
  (33,N'Asset inventory maintenance',207,N'8.25'),
  (33,N'Asset inventory maintenance',214,N'8.32'),
  (34,N'Asset ownership assignment',125,N'5.2'),
  (34,N'Asset ownership assignment',132,N'5.9'),
  (34,N'Asset ownership assignment',135,N'5.12'),
  (34,N'Asset ownership assignment',165,N'6.5'),
  (35,N'Asset owner periodic review',132,N'5.9'),
  (35,N'Asset owner periodic review',135,N'5.12'),
  (35,N'Asset owner periodic review',138,N'5.15'),
  (35,N'Asset owner periodic review',162,N'6.2'),
  (35,N'Asset owner periodic review',190,N'8.8'),
  (35,N'Asset owner periodic review',191,N'8.9'),
  (35,N'Asset owner periodic review',194,N'8.12'),
  (35,N'Asset owner periodic review',215,N'8.33'),
  (35,N'Asset owner periodic review',216,N'8.34'),
  (36,N'Acceptable use rules',132,N'5.9'),
  (36,N'Acceptable use rules',133,N'5.10'),
  (36,N'Acceptable use rules',134,N'5.11'),
  (36,N'Acceptable use rules',137,N'5.14'),
  (36,N'Acceptable use rules',140,N'5.17'),
  (36,N'Acceptable use rules',143,N'5.20'),
  (36,N'Acceptable use rules',162,N'6.2'),
  (36,N'Acceptable use rules',163,N'6.3'),
  (36,N'Acceptable use rules',166,N'6.6'),
  (36,N'Acceptable use rules',167,N'6.7'),
  (36,N'Acceptable use rules',168,N'6.8'),
  (36,N'Acceptable use rules',172,N'7.4'),
  (36,N'Acceptable use rules',174,N'7.6'),
  (36,N'Acceptable use rules',175,N'7.7'),
  (36,N'Acceptable use rules',176,N'7.8'),
  (36,N'Acceptable use rules',177,N'7.9'),
  (36,N'Acceptable use rules',178,N'7.10'),
  (36,N'Acceptable use rules',183,N'8.1'),
  (36,N'Acceptable use rules',194,N'8.12'),
  (36,N'Acceptable use rules',198,N'8.16');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (36,N'Acceptable use rules',205,N'8.23'),
  (37,N'Information handling procedures by classification',132,N'5.9'),
  (37,N'Information handling procedures by classification',133,N'5.10'),
  (37,N'Information handling procedures by classification',135,N'5.12'),
  (37,N'Information handling procedures by classification',136,N'5.13'),
  (37,N'Information handling procedures by classification',137,N'5.14'),
  (37,N'Information handling procedures by classification',138,N'5.15'),
  (37,N'Information handling procedures by classification',156,N'5.33'),
  (37,N'Information handling procedures by classification',157,N'5.34'),
  (37,N'Information handling procedures by classification',160,N'5.37'),
  (37,N'Information handling procedures by classification',166,N'6.6'),
  (37,N'Information handling procedures by classification',171,N'7.3'),
  (37,N'Information handling procedures by classification',175,N'7.7'),
  (37,N'Information handling procedures by classification',178,N'7.10'),
  (37,N'Information handling procedures by classification',186,N'8.4'),
  (37,N'Information handling procedures by classification',194,N'8.12'),
  (37,N'Information handling procedures by classification',202,N'8.20'),
  (37,N'Information handling procedures by classification',203,N'8.21'),
  (37,N'Information handling procedures by classification',206,N'8.24'),
  (37,N'Information handling procedures by classification',215,N'8.33'),
  (38,N'Asset custody and return',134,N'5.11'),
  (38,N'Asset custody and return',140,N'5.17'),
  (38,N'Asset custody and return',141,N'5.18'),
  (38,N'Asset custody and return',167,N'6.7'),
  (38,N'Asset custody and return',175,N'7.7'),
  (38,N'Asset custody and return',177,N'7.9'),
  (38,N'Asset custody and return',178,N'7.10'),
  (38,N'Asset custody and return',183,N'8.1'),
  (39,N'Departure information protection',134,N'5.11'),
  (39,N'Departure information protection',139,N'5.16'),
  (39,N'Departure information protection',141,N'5.18'),
  (39,N'Departure information protection',155,N'5.32'),
  (39,N'Departure information protection',162,N'6.2'),
  (39,N'Departure information protection',164,N'6.4'),
  (39,N'Departure information protection',165,N'6.5'),
  (39,N'Departure information protection',166,N'6.6'),
  (39,N'Departure information protection',167,N'6.7'),
  (39,N'Departure information protection',177,N'7.9'),
  (39,N'Departure information protection',183,N'8.1'),
  (40,N'Knowledge handover',134,N'5.11'),
  (40,N'Knowledge handover',160,N'5.37'),
  (40,N'Knowledge handover',165,N'6.5'),
  (40,N'Knowledge handover',188,N'8.6'),
  (41,N'Information classification scheme',131,N'5.8'),
  (41,N'Information classification scheme',132,N'5.9'),
  (41,N'Information classification scheme',133,N'5.10'),
  (41,N'Information classification scheme',135,N'5.12'),
  (41,N'Information classification scheme',136,N'5.13'),
  (41,N'Information classification scheme',137,N'5.14'),
  (41,N'Information classification scheme',138,N'5.15'),
  (41,N'Information classification scheme',143,N'5.20'),
  (41,N'Information classification scheme',154,N'5.31'),
  (41,N'Information classification scheme',156,N'5.33'),
  (41,N'Information classification scheme',161,N'6.1'),
  (41,N'Information classification scheme',166,N'6.6'),
  (41,N'Information classification scheme',167,N'6.7'),
  (41,N'Information classification scheme',169,N'7.1'),
  (41,N'Information classification scheme',171,N'7.3'),
  (41,N'Information classification scheme',172,N'7.4'),
  (41,N'Information classification scheme',174,N'7.6');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (41,N'Information classification scheme',175,N'7.7'),
  (41,N'Information classification scheme',176,N'7.8'),
  (41,N'Information classification scheme',178,N'7.10'),
  (41,N'Information classification scheme',182,N'7.14'),
  (41,N'Information classification scheme',183,N'8.1'),
  (41,N'Information classification scheme',185,N'8.3'),
  (41,N'Information classification scheme',186,N'8.4'),
  (41,N'Information classification scheme',187,N'8.5'),
  (41,N'Information classification scheme',191,N'8.9'),
  (41,N'Information classification scheme',192,N'8.10'),
  (41,N'Information classification scheme',193,N'8.11'),
  (41,N'Information classification scheme',194,N'8.12'),
  (41,N'Information classification scheme',195,N'8.13'),
  (41,N'Information classification scheme',202,N'8.20'),
  (41,N'Information classification scheme',203,N'8.21'),
  (41,N'Information classification scheme',204,N'8.22'),
  (41,N'Information classification scheme',206,N'8.24'),
  (41,N'Information classification scheme',208,N'8.26'),
  (41,N'Information classification scheme',209,N'8.27'),
  (41,N'Information classification scheme',213,N'8.31'),
  (42,N'Information classification and reclassification',132,N'5.9'),
  (42,N'Information classification and reclassification',135,N'5.12'),
  (42,N'Information classification and reclassification',162,N'6.2'),
  (42,N'Information classification and reclassification',178,N'7.10'),
  (43,N'Information labelling procedures',132,N'5.9'),
  (43,N'Information labelling procedures',133,N'5.10'),
  (43,N'Information labelling procedures',136,N'5.13'),
  (43,N'Information labelling procedures',137,N'5.14'),
  (43,N'Information labelling procedures',143,N'5.20'),
  (43,N'Information labelling procedures',156,N'5.33'),
  (43,N'Information labelling procedures',182,N'7.14'),
  (43,N'Information labelling procedures',194,N'8.12'),
  (44,N'Information label application',132,N'5.9'),
  (44,N'Information label application',136,N'5.13'),
  (44,N'Information label application',137,N'5.14'),
  (44,N'Information label application',182,N'7.14'),
  (44,N'Information label application',194,N'8.12'),
  (45,N'Information transfer rules',137,N'5.14'),
  (45,N'Information transfer rules',177,N'7.9'),
  (45,N'Information transfer rules',178,N'7.10'),
  (46,N'Information transfer agreements',135,N'5.12'),
  (46,N'Information transfer agreements',137,N'5.14'),
  (46,N'Information transfer agreements',142,N'5.19'),
  (46,N'Information transfer agreements',143,N'5.20'),
  (46,N'Information transfer agreements',154,N'5.31'),
  (46,N'Information transfer agreements',155,N'5.32'),
  (46,N'Information transfer agreements',157,N'5.34'),
  (46,N'Information transfer agreements',162,N'6.2'),
  (46,N'Information transfer agreements',185,N'8.3'),
  (46,N'Information transfer agreements',193,N'8.11'),
  (46,N'Information transfer agreements',208,N'8.26'),
  (47,N'Electronic information transfer protection',137,N'5.14'),
  (47,N'Electronic information transfer protection',157,N'5.34'),
  (47,N'Electronic information transfer protection',171,N'7.3'),
  (47,N'Electronic information transfer protection',178,N'7.10'),
  (47,N'Electronic information transfer protection',185,N'8.3'),
  (47,N'Electronic information transfer protection',189,N'8.7'),
  (47,N'Electronic information transfer protection',193,N'8.11'),
  (47,N'Electronic information transfer protection',194,N'8.12'),
  (47,N'Electronic information transfer protection',197,N'8.15');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (47,N'Electronic information transfer protection',202,N'8.20'),
  (48,N'Physical media transfer control',137,N'5.14'),
  (48,N'Physical media transfer control',143,N'5.20'),
  (49,N'Verbal information protection',137,N'5.14'),
  (50,N'Access control policy',135,N'5.12'),
  (50,N'Access control policy',138,N'5.15'),
  (50,N'Access control policy',141,N'5.18'),
  (50,N'Access control policy',184,N'8.2'),
  (50,N'Access control policy',185,N'8.3'),
  (50,N'Access control policy',187,N'8.5'),
  (50,N'Access control policy',193,N'8.11'),
  (50,N'Access control policy',194,N'8.12'),
  (50,N'Access control policy',200,N'8.18'),
  (50,N'Access control policy',203,N'8.21'),
  (50,N'Access control policy',204,N'8.22'),
  (51,N'System access control rules',133,N'5.10'),
  (51,N'System access control rules',138,N'5.15'),
  (51,N'System access control rules',141,N'5.18'),
  (51,N'System access control rules',142,N'5.19'),
  (51,N'System access control rules',156,N'5.33'),
  (51,N'System access control rules',157,N'5.34'),
  (51,N'System access control rules',170,N'7.2'),
  (51,N'System access control rules',172,N'7.4'),
  (51,N'System access control rules',177,N'7.9'),
  (51,N'System access control rules',183,N'8.1'),
  (51,N'System access control rules',184,N'8.2'),
  (51,N'System access control rules',185,N'8.3'),
  (51,N'System access control rules',186,N'8.4'),
  (51,N'System access control rules',189,N'8.7'),
  (51,N'System access control rules',191,N'8.9'),
  (51,N'System access control rules',193,N'8.11'),
  (51,N'System access control rules',196,N'8.14'),
  (51,N'System access control rules',200,N'8.18'),
  (51,N'System access control rules',201,N'8.19'),
  (51,N'System access control rules',202,N'8.20'),
  (51,N'System access control rules',203,N'8.21'),
  (51,N'System access control rules',204,N'8.22'),
  (51,N'System access control rules',209,N'8.27'),
  (51,N'System access control rules',210,N'8.28'),
  (51,N'System access control rules',213,N'8.31'),
  (51,N'System access control rules',215,N'8.33'),
  (51,N'System access control rules',216,N'8.34'),
  (52,N'Identity establishment',138,N'5.15'),
  (52,N'Identity establishment',139,N'5.16'),
  (52,N'Identity establishment',184,N'8.2'),
  (52,N'Identity establishment',185,N'8.3'),
  (52,N'Identity establishment',187,N'8.5'),
  (52,N'Identity establishment',197,N'8.15'),
  (52,N'Identity establishment',200,N'8.18'),
  (53,N'Shared and non-human identity control',138,N'5.15'),
  (53,N'Shared and non-human identity control',139,N'5.16'),
  (53,N'Shared and non-human identity control',140,N'5.17'),
  (53,N'Shared and non-human identity control',171,N'7.3'),
  (53,N'Shared and non-human identity control',176,N'7.8'),
  (53,N'Shared and non-human identity control',184,N'8.2'),
  (53,N'Shared and non-human identity control',187,N'8.5'),
  (54,N'Identity deactivation',134,N'5.11'),
  (54,N'Identity deactivation',139,N'5.16'),
  (54,N'Identity deactivation',141,N'5.18'),
  (54,N'Identity deactivation',142,N'5.19');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (54,N'Identity deactivation',143,N'5.20'),
  (54,N'Identity deactivation',164,N'6.4'),
  (54,N'Identity deactivation',165,N'6.5'),
  (54,N'Identity deactivation',184,N'8.2'),
  (54,N'Identity deactivation',185,N'8.3'),
  (54,N'Identity deactivation',187,N'8.5'),
  (54,N'Identity deactivation',191,N'8.9'),
  (54,N'Identity deactivation',197,N'8.15'),
  (54,N'Identity deactivation',200,N'8.18'),
  (55,N'Identity records and change management',139,N'5.16'),
  (55,N'Identity records and change management',140,N'5.17'),
  (55,N'Identity records and change management',141,N'5.18'),
  (55,N'Identity records and change management',197,N'8.15'),
  (56,N'Authentication information allocation',138,N'5.15'),
  (56,N'Authentication information allocation',139,N'5.16'),
  (56,N'Authentication information allocation',140,N'5.17'),
  (56,N'Authentication information allocation',170,N'7.2'),
  (56,N'Authentication information allocation',175,N'7.7'),
  (56,N'Authentication information allocation',184,N'8.2'),
  (56,N'Authentication information allocation',187,N'8.5'),
  (56,N'Authentication information allocation',191,N'8.9'),
  (56,N'Authentication information allocation',193,N'8.11'),
  (56,N'Authentication information allocation',206,N'8.24'),
  (56,N'Authentication information allocation',208,N'8.26'),
  (56,N'Authentication information allocation',210,N'8.28'),
  (57,N'Password management system configuration',140,N'5.17'),
  (57,N'Password management system configuration',167,N'6.7'),
  (57,N'Password management system configuration',170,N'7.2'),
  (57,N'Password management system configuration',175,N'7.7'),
  (57,N'Password management system configuration',179,N'7.11'),
  (57,N'Password management system configuration',183,N'8.1'),
  (57,N'Password management system configuration',184,N'8.2'),
  (57,N'Password management system configuration',187,N'8.5'),
  (57,N'Password management system configuration',191,N'8.9'),
  (57,N'Password management system configuration',193,N'8.11'),
  (57,N'Password management system configuration',206,N'8.24'),
  (57,N'Password management system configuration',210,N'8.28'),
  (58,N'Secret authentication information safekeeping',140,N'5.17'),
  (58,N'Secret authentication information safekeeping',163,N'6.3'),
  (59,N'Authentication information compromise response and rotation',138,N'5.15'),
  (59,N'Authentication information compromise response and rotation',139,N'5.16'),
  (59,N'Authentication information compromise response and rotation',140,N'5.17'),
  (59,N'Authentication information compromise response and rotation',141,N'5.18'),
  (60,N'Access rights provisioning',133,N'5.10'),
  (60,N'Access rights provisioning',134,N'5.11'),
  (60,N'Access rights provisioning',138,N'5.15'),
  (60,N'Access rights provisioning',139,N'5.16'),
  (60,N'Access rights provisioning',141,N'5.18'),
  (60,N'Access rights provisioning',142,N'5.19'),
  (60,N'Access rights provisioning',143,N'5.20'),
  (60,N'Access rights provisioning',161,N'6.1'),
  (60,N'Access rights provisioning',167,N'6.7'),
  (60,N'Access rights provisioning',170,N'7.2'),
  (60,N'Access rights provisioning',172,N'7.4'),
  (60,N'Access rights provisioning',177,N'7.9'),
  (60,N'Access rights provisioning',184,N'8.2'),
  (60,N'Access rights provisioning',185,N'8.3'),
  (60,N'Access rights provisioning',186,N'8.4'),
  (60,N'Access rights provisioning',203,N'8.21'),
  (60,N'Access rights provisioning',213,N'8.31');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (60,N'Access rights provisioning',216,N'8.34'),
  (61,N'Access rights modification and removal',134,N'5.11'),
  (61,N'Access rights modification and removal',139,N'5.16'),
  (61,N'Access rights modification and removal',141,N'5.18'),
  (61,N'Access rights modification and removal',142,N'5.19'),
  (61,N'Access rights modification and removal',143,N'5.20'),
  (61,N'Access rights modification and removal',165,N'6.5'),
  (61,N'Access rights modification and removal',167,N'6.7'),
  (61,N'Access rights modification and removal',170,N'7.2'),
  (61,N'Access rights modification and removal',184,N'8.2'),
  (61,N'Access rights modification and removal',186,N'8.4'),
  (61,N'Access rights modification and removal',206,N'8.24'),
  (62,N'Access rights review',132,N'5.9'),
  (62,N'Access rights review',134,N'5.11'),
  (62,N'Access rights review',138,N'5.15'),
  (62,N'Access rights review',139,N'5.16'),
  (62,N'Access rights review',141,N'5.18'),
  (62,N'Access rights review',206,N'8.24'),
  (63,N'Supplier security policy',142,N'5.19'),
  (64,N'Supplier security assessment and onboarding',137,N'5.14'),
  (64,N'Supplier security assessment and onboarding',139,N'5.16'),
  (64,N'Supplier security assessment and onboarding',142,N'5.19'),
  (64,N'Supplier security assessment and onboarding',143,N'5.20'),
  (64,N'Supplier security assessment and onboarding',144,N'5.21'),
  (64,N'Supplier security assessment and onboarding',145,N'5.22'),
  (64,N'Supplier security assessment and onboarding',146,N'5.23'),
  (64,N'Supplier security assessment and onboarding',151,N'5.28'),
  (64,N'Supplier security assessment and onboarding',154,N'5.31'),
  (64,N'Supplier security assessment and onboarding',157,N'5.34'),
  (64,N'Supplier security assessment and onboarding',158,N'5.35'),
  (64,N'Supplier security assessment and onboarding',160,N'5.37'),
  (64,N'Supplier security assessment and onboarding',161,N'6.1'),
  (64,N'Supplier security assessment and onboarding',165,N'6.5'),
  (64,N'Supplier security assessment and onboarding',172,N'7.4'),
  (64,N'Supplier security assessment and onboarding',178,N'7.10'),
  (65,N'Supplier exit and contingency',142,N'5.19'),
  (65,N'Supplier exit and contingency',143,N'5.20'),
  (65,N'Supplier exit and contingency',144,N'5.21'),
  (65,N'Supplier exit and contingency',145,N'5.22'),
  (65,N'Supplier exit and contingency',146,N'5.23'),
  (65,N'Supplier exit and contingency',155,N'5.32'),
  (65,N'Supplier exit and contingency',165,N'6.5'),
  (65,N'Supplier exit and contingency',166,N'6.6'),
  (65,N'Supplier exit and contingency',175,N'7.7'),
  (65,N'Supplier exit and contingency',192,N'8.10'),
  (65,N'Supplier exit and contingency',195,N'8.13'),
  (65,N'Supplier exit and contingency',212,N'8.30'),
  (66,N'Supplier security requirements baseline',131,N'5.8'),
  (66,N'Supplier security requirements baseline',133,N'5.10'),
  (66,N'Supplier security requirements baseline',141,N'5.18'),
  (66,N'Supplier security requirements baseline',142,N'5.19'),
  (66,N'Supplier security requirements baseline',143,N'5.20'),
  (66,N'Supplier security requirements baseline',144,N'5.21'),
  (66,N'Supplier security requirements baseline',145,N'5.22'),
  (66,N'Supplier security requirements baseline',146,N'5.23'),
  (66,N'Supplier security requirements baseline',147,N'5.24'),
  (66,N'Supplier security requirements baseline',149,N'5.26'),
  (66,N'Supplier security requirements baseline',151,N'5.28'),
  (66,N'Supplier security requirements baseline',154,N'5.31'),
  (66,N'Supplier security requirements baseline',157,N'5.34');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (66,N'Supplier security requirements baseline',161,N'6.1'),
  (66,N'Supplier security requirements baseline',162,N'6.2'),
  (66,N'Supplier security requirements baseline',164,N'6.4'),
  (66,N'Supplier security requirements baseline',165,N'6.5'),
  (66,N'Supplier security requirements baseline',170,N'7.2'),
  (66,N'Supplier security requirements baseline',172,N'7.4'),
  (66,N'Supplier security requirements baseline',176,N'7.8'),
  (66,N'Supplier security requirements baseline',178,N'7.10'),
  (66,N'Supplier security requirements baseline',179,N'7.11'),
  (66,N'Supplier security requirements baseline',181,N'7.13'),
  (66,N'Supplier security requirements baseline',190,N'8.8'),
  (66,N'Supplier security requirements baseline',192,N'8.10'),
  (66,N'Supplier security requirements baseline',195,N'8.13'),
  (66,N'Supplier security requirements baseline',196,N'8.14'),
  (66,N'Supplier security requirements baseline',197,N'8.15'),
  (66,N'Supplier security requirements baseline',199,N'8.17'),
  (66,N'Supplier security requirements baseline',203,N'8.21'),
  (66,N'Supplier security requirements baseline',204,N'8.22'),
  (66,N'Supplier security requirements baseline',206,N'8.24'),
  (66,N'Supplier security requirements baseline',207,N'8.25'),
  (66,N'Supplier security requirements baseline',208,N'8.26'),
  (66,N'Supplier security requirements baseline',209,N'8.27'),
  (66,N'Supplier security requirements baseline',212,N'8.30'),
  (67,N'Supplier agreement security terms',131,N'5.8'),
  (67,N'Supplier agreement security terms',133,N'5.10'),
  (67,N'Supplier agreement security terms',135,N'5.12'),
  (67,N'Supplier agreement security terms',137,N'5.14'),
  (67,N'Supplier agreement security terms',143,N'5.20'),
  (67,N'Supplier agreement security terms',144,N'5.21'),
  (67,N'Supplier agreement security terms',146,N'5.23'),
  (67,N'Supplier agreement security terms',151,N'5.28'),
  (67,N'Supplier agreement security terms',154,N'5.31'),
  (67,N'Supplier agreement security terms',157,N'5.34'),
  (67,N'Supplier agreement security terms',158,N'5.35'),
  (67,N'Supplier agreement security terms',161,N'6.1'),
  (67,N'Supplier agreement security terms',162,N'6.2'),
  (67,N'Supplier agreement security terms',165,N'6.5'),
  (67,N'Supplier agreement security terms',172,N'7.4'),
  (67,N'Supplier agreement security terms',178,N'7.10'),
  (67,N'Supplier agreement security terms',181,N'7.13'),
  (67,N'Supplier agreement security terms',190,N'8.8'),
  (67,N'Supplier agreement security terms',203,N'8.21'),
  (68,N'External agreement register and review',143,N'5.20'),
  (68,N'External agreement register and review',154,N'5.31'),
  (68,N'External agreement register and review',155,N'5.32'),
  (68,N'External agreement register and review',180,N'7.12'),
  (68,N'External agreement register and review',203,N'8.21'),
  (68,N'External agreement register and review',212,N'8.30'),
  (69,N'ICT acquisition security requirements',142,N'5.19'),
  (69,N'ICT acquisition security requirements',143,N'5.20'),
  (69,N'ICT acquisition security requirements',144,N'5.21'),
  (69,N'ICT acquisition security requirements',155,N'5.32'),
  (69,N'ICT acquisition security requirements',188,N'8.6'),
  (69,N'ICT acquisition security requirements',189,N'8.7'),
  (69,N'ICT acquisition security requirements',190,N'8.8'),
  (69,N'ICT acquisition security requirements',191,N'8.9'),
  (69,N'ICT acquisition security requirements',203,N'8.21'),
  (69,N'ICT acquisition security requirements',207,N'8.25'),
  (69,N'ICT acquisition security requirements',208,N'8.26'),
  (69,N'ICT acquisition security requirements',211,N'8.29');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (69,N'ICT acquisition security requirements',212,N'8.30'),
  (69,N'ICT acquisition security requirements',214,N'8.32'),
  (70,N'ICT product integrity and acceptance',142,N'5.19'),
  (70,N'ICT product integrity and acceptance',144,N'5.21'),
  (70,N'ICT product integrity and acceptance',190,N'8.8'),
  (70,N'ICT product integrity and acceptance',201,N'8.19'),
  (70,N'ICT product integrity and acceptance',211,N'8.29'),
  (70,N'ICT product integrity and acceptance',212,N'8.30'),
  (71,N'Critical ICT component supply chain oversight',142,N'5.19'),
  (71,N'Critical ICT component supply chain oversight',143,N'5.20'),
  (71,N'Critical ICT component supply chain oversight',144,N'5.21'),
  (71,N'Critical ICT component supply chain oversight',145,N'5.22'),
  (71,N'Critical ICT component supply chain oversight',170,N'7.2'),
  (71,N'Critical ICT component supply chain oversight',186,N'8.4'),
  (71,N'Critical ICT component supply chain oversight',190,N'8.8'),
  (71,N'Critical ICT component supply chain oversight',203,N'8.21'),
  (71,N'Critical ICT component supply chain oversight',212,N'8.30'),
  (72,N'ICT component life cycle management',142,N'5.19'),
  (72,N'ICT component life cycle management',144,N'5.21'),
  (72,N'ICT component life cycle management',170,N'7.2'),
  (72,N'ICT component life cycle management',186,N'8.4'),
  (72,N'ICT component life cycle management',189,N'8.7'),
  (72,N'ICT component life cycle management',190,N'8.8'),
  (72,N'ICT component life cycle management',197,N'8.15'),
  (72,N'ICT component life cycle management',201,N'8.19'),
  (72,N'ICT component life cycle management',203,N'8.21'),
  (72,N'ICT component life cycle management',206,N'8.24'),
  (72,N'ICT component life cycle management',207,N'8.25'),
  (72,N'ICT component life cycle management',212,N'8.30'),
  (72,N'ICT component life cycle management',214,N'8.32'),
  (73,N'Supplier service performance monitoring',142,N'5.19'),
  (73,N'Supplier service performance monitoring',143,N'5.20'),
  (73,N'Supplier service performance monitoring',145,N'5.22'),
  (73,N'Supplier service performance monitoring',146,N'5.23'),
  (74,N'Periodic supplier security evaluation',142,N'5.19'),
  (74,N'Periodic supplier security evaluation',143,N'5.20'),
  (74,N'Periodic supplier security evaluation',144,N'5.21'),
  (74,N'Periodic supplier security evaluation',145,N'5.22'),
  (74,N'Periodic supplier security evaluation',146,N'5.23'),
  (74,N'Periodic supplier security evaluation',166,N'6.6'),
  (74,N'Periodic supplier security evaluation',197,N'8.15'),
  (74,N'Periodic supplier security evaluation',201,N'8.19'),
  (74,N'Periodic supplier security evaluation',203,N'8.21'),
  (74,N'Periodic supplier security evaluation',206,N'8.24'),
  (74,N'Periodic supplier security evaluation',207,N'8.25'),
  (74,N'Periodic supplier security evaluation',212,N'8.30'),
  (75,N'Supplier change management',143,N'5.20'),
  (75,N'Supplier change management',145,N'5.22'),
  (75,N'Supplier change management',146,N'5.23'),
  (75,N'Supplier change management',203,N'8.21'),
  (75,N'Supplier change management',207,N'8.25'),
  (75,N'Supplier change management',212,N'8.30'),
  (75,N'Supplier change management',214,N'8.32'),
  (76,N'Supplier deficiency management',142,N'5.19'),
  (76,N'Supplier deficiency management',143,N'5.20'),
  (76,N'Supplier deficiency management',145,N'5.22'),
  (76,N'Supplier deficiency management',146,N'5.23'),
  (76,N'Supplier deficiency management',166,N'6.6'),
  (77,N'Cloud security policy',137,N'5.14'),
  (77,N'Cloud security policy',142,N'5.19');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (77,N'Cloud security policy',146,N'5.23'),
  (77,N'Cloud security policy',157,N'5.34'),
  (77,N'Cloud security policy',176,N'7.8'),
  (77,N'Cloud security policy',188,N'8.6'),
  (77,N'Cloud security policy',190,N'8.8'),
  (77,N'Cloud security policy',192,N'8.10'),
  (77,N'Cloud security policy',193,N'8.11'),
  (77,N'Cloud security policy',194,N'8.12'),
  (77,N'Cloud security policy',195,N'8.13'),
  (77,N'Cloud security policy',196,N'8.14'),
  (77,N'Cloud security policy',197,N'8.15'),
  (77,N'Cloud security policy',199,N'8.17'),
  (77,N'Cloud security policy',202,N'8.20'),
  (78,N'Cloud service responsibility and exit readiness',133,N'5.10'),
  (78,N'Cloud service responsibility and exit readiness',137,N'5.14'),
  (78,N'Cloud service responsibility and exit readiness',142,N'5.19'),
  (78,N'Cloud service responsibility and exit readiness',143,N'5.20'),
  (78,N'Cloud service responsibility and exit readiness',146,N'5.23'),
  (78,N'Cloud service responsibility and exit readiness',157,N'5.34'),
  (78,N'Cloud service responsibility and exit readiness',176,N'7.8'),
  (78,N'Cloud service responsibility and exit readiness',190,N'8.8'),
  (78,N'Cloud service responsibility and exit readiness',192,N'8.10'),
  (78,N'Cloud service responsibility and exit readiness',193,N'8.11'),
  (78,N'Cloud service responsibility and exit readiness',195,N'8.13'),
  (78,N'Cloud service responsibility and exit readiness',196,N'8.14'),
  (78,N'Cloud service responsibility and exit readiness',197,N'8.15'),
  (78,N'Cloud service responsibility and exit readiness',199,N'8.17'),
  (78,N'Cloud service responsibility and exit readiness',202,N'8.20'),
  (79,N'Cloud tenancy security configuration',146,N'5.23'),
  (79,N'Cloud tenancy security configuration',159,N'5.36'),
  (79,N'Cloud tenancy security configuration',190,N'8.8'),
  (79,N'Cloud tenancy security configuration',192,N'8.10'),
  (79,N'Cloud tenancy security configuration',194,N'8.12'),
  (79,N'Cloud tenancy security configuration',197,N'8.15'),
  (79,N'Cloud tenancy security configuration',199,N'8.17'),
  (80,N'Cloud data residency control',142,N'5.19'),
  (80,N'Cloud data residency control',146,N'5.23'),
  (80,N'Cloud data residency control',154,N'5.31'),
  (80,N'Cloud data residency control',157,N'5.34'),
  (80,N'Cloud data residency control',207,N'8.25'),
  (80,N'Cloud data residency control',208,N'8.26'),
  (80,N'Cloud data residency control',211,N'8.29'),
  (81,N'Incident management framework',128,N'5.5'),
  (81,N'Incident management framework',129,N'5.6'),
  (81,N'Incident management framework',142,N'5.19'),
  (81,N'Incident management framework',143,N'5.20'),
  (81,N'Incident management framework',145,N'5.22'),
  (81,N'Incident management framework',146,N'5.23'),
  (81,N'Incident management framework',147,N'5.24'),
  (81,N'Incident management framework',148,N'5.25'),
  (81,N'Incident management framework',150,N'5.27'),
  (81,N'Incident management framework',153,N'5.30'),
  (81,N'Incident management framework',169,N'7.1'),
  (81,N'Incident management framework',207,N'8.25'),
  (81,N'Incident management framework',211,N'8.29'),
  (81,N'Incident management framework',214,N'8.32'),
  (82,N'Incident roles and competence',147,N'5.24'),
  (82,N'Incident roles and competence',148,N'5.25'),
  (82,N'Incident roles and competence',149,N'5.26'),
  (82,N'Incident roles and competence',151,N'5.28');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (82,N'Incident roles and competence',211,N'8.29'),
  (82,N'Incident roles and competence',212,N'8.30'),
  (82,N'Incident roles and competence',214,N'8.32'),
  (83,N'Event reporting channel and procedures',147,N'5.24'),
  (83,N'Event reporting channel and procedures',148,N'5.25'),
  (83,N'Event reporting channel and procedures',163,N'6.3'),
  (83,N'Event reporting channel and procedures',168,N'6.8'),
  (83,N'Event reporting channel and procedures',170,N'7.2'),
  (83,N'Event reporting channel and procedures',179,N'7.11'),
  (83,N'Event reporting channel and procedures',180,N'7.12'),
  (83,N'Event reporting channel and procedures',183,N'8.1'),
  (83,N'Event reporting channel and procedures',185,N'8.3'),
  (83,N'Event reporting channel and procedures',187,N'8.5'),
  (83,N'Event reporting channel and procedures',188,N'8.6'),
  (83,N'Event reporting channel and procedures',189,N'8.7'),
  (83,N'Event reporting channel and procedures',191,N'8.9'),
  (83,N'Event reporting channel and procedures',197,N'8.15'),
  (83,N'Event reporting channel and procedures',198,N'8.16'),
  (84,N'Incident record keeping and reporting',147,N'5.24'),
  (84,N'Incident record keeping and reporting',148,N'5.25'),
  (84,N'Incident record keeping and reporting',149,N'5.26'),
  (84,N'Incident record keeping and reporting',150,N'5.27'),
  (85,N'Event categorisation and prioritisation scheme',147,N'5.24'),
  (85,N'Event categorisation and prioritisation scheme',148,N'5.25'),
  (85,N'Event categorisation and prioritisation scheme',149,N'5.26'),
  (85,N'Event categorisation and prioritisation scheme',150,N'5.27'),
  (86,N'Event assessment and decision',128,N'5.5'),
  (86,N'Event assessment and decision',147,N'5.24'),
  (86,N'Event assessment and decision',148,N'5.25'),
  (86,N'Event assessment and decision',151,N'5.28'),
  (86,N'Event assessment and decision',166,N'6.6'),
  (86,N'Event assessment and decision',168,N'6.8'),
  (86,N'Event assessment and decision',187,N'8.5'),
  (86,N'Event assessment and decision',197,N'8.15'),
  (86,N'Event assessment and decision',198,N'8.16'),
  (87,N'Incident response procedures',145,N'5.22'),
  (87,N'Incident response procedures',147,N'5.24'),
  (87,N'Incident response procedures',148,N'5.25'),
  (87,N'Incident response procedures',149,N'5.26'),
  (87,N'Incident response procedures',150,N'5.27'),
  (87,N'Incident response procedures',153,N'5.30'),
  (87,N'Incident response procedures',189,N'8.7'),
  (87,N'Incident response procedures',190,N'8.8'),
  (87,N'Incident response procedures',195,N'8.13'),
  (87,N'Incident response procedures',198,N'8.16'),
  (87,N'Incident response procedures',214,N'8.32'),
  (88,N'Incident containment and recovery',145,N'5.22'),
  (88,N'Incident containment and recovery',147,N'5.24'),
  (88,N'Incident containment and recovery',149,N'5.26'),
  (88,N'Incident containment and recovery',151,N'5.28'),
  (88,N'Incident containment and recovery',185,N'8.3'),
  (88,N'Incident containment and recovery',202,N'8.20'),
  (89,N'Incident communication and coordination',128,N'5.5'),
  (89,N'Incident communication and coordination',129,N'5.6'),
  (89,N'Incident communication and coordination',147,N'5.24'),
  (89,N'Incident communication and coordination',149,N'5.26'),
  (89,N'Incident communication and coordination',157,N'5.34'),
  (89,N'Incident communication and coordination',166,N'6.6'),
  (89,N'Incident communication and coordination',183,N'8.1'),
  (90,N'Incident closure and post-incident analysis',145,N'5.22');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (90,N'Incident closure and post-incident analysis',147,N'5.24'),
  (90,N'Incident closure and post-incident analysis',148,N'5.25'),
  (90,N'Incident closure and post-incident analysis',149,N'5.26'),
  (90,N'Incident closure and post-incident analysis',150,N'5.27'),
  (90,N'Incident closure and post-incident analysis',190,N'8.8'),
  (91,N'Incident data quantification and monitoring',147,N'5.24'),
  (91,N'Incident data quantification and monitoring',148,N'5.25'),
  (91,N'Incident data quantification and monitoring',150,N'5.27'),
  (92,N'Incident-driven control and risk improvement',147,N'5.24'),
  (92,N'Incident-driven control and risk improvement',148,N'5.25'),
  (92,N'Incident-driven control and risk improvement',149,N'5.26'),
  (92,N'Incident-driven control and risk improvement',150,N'5.27'),
  (92,N'Incident-driven control and risk improvement',158,N'5.35'),
  (93,N'Incident-driven plan and awareness improvement',147,N'5.24'),
  (93,N'Incident-driven plan and awareness improvement',148,N'5.25'),
  (93,N'Incident-driven plan and awareness improvement',149,N'5.26'),
  (93,N'Incident-driven plan and awareness improvement',150,N'5.27'),
  (93,N'Incident-driven plan and awareness improvement',163,N'6.3'),
  (93,N'Incident-driven plan and awareness improvement',214,N'8.32'),
  (94,N'Evidence management procedures',146,N'5.23'),
  (94,N'Evidence management procedures',147,N'5.24'),
  (94,N'Evidence management procedures',148,N'5.25'),
  (94,N'Evidence management procedures',149,N'5.26'),
  (94,N'Evidence management procedures',151,N'5.28'),
  (94,N'Evidence management procedures',164,N'6.4'),
  (94,N'Evidence management procedures',168,N'6.8'),
  (94,N'Evidence management procedures',192,N'8.10'),
  (94,N'Evidence management procedures',197,N'8.15'),
  (94,N'Evidence management procedures',199,N'8.17'),
  (94,N'Evidence management procedures',206,N'8.24'),
  (95,N'Evidence integrity and chain of custody',147,N'5.24'),
  (95,N'Evidence integrity and chain of custody',149,N'5.26'),
  (95,N'Evidence integrity and chain of custody',151,N'5.28'),
  (95,N'Evidence integrity and chain of custody',156,N'5.33'),
  (95,N'Evidence integrity and chain of custody',164,N'6.4'),
  (95,N'Evidence integrity and chain of custody',170,N'7.2'),
  (95,N'Evidence integrity and chain of custody',177,N'7.9'),
  (95,N'Evidence integrity and chain of custody',180,N'7.12'),
  (95,N'Evidence integrity and chain of custody',192,N'8.10'),
  (95,N'Evidence integrity and chain of custody',197,N'8.15'),
  (95,N'Evidence integrity and chain of custody',199,N'8.17'),
  (95,N'Evidence integrity and chain of custody',206,N'8.24'),
  (96,N'Forensic competence and tooling',149,N'5.26'),
  (96,N'Forensic competence and tooling',151,N'5.28'),
  (97,N'Cross-border evidence entitlement',142,N'5.19'),
  (97,N'Cross-border evidence entitlement',143,N'5.20'),
  (97,N'Cross-border evidence entitlement',145,N'5.22'),
  (97,N'Cross-border evidence entitlement',146,N'5.23'),
  (97,N'Cross-border evidence entitlement',147,N'5.24'),
  (97,N'Cross-border evidence entitlement',148,N'5.25'),
  (97,N'Cross-border evidence entitlement',149,N'5.26'),
  (97,N'Cross-border evidence entitlement',151,N'5.28'),
  (97,N'Cross-border evidence entitlement',164,N'6.4'),
  (97,N'Cross-border evidence entitlement',183,N'8.1'),
  (97,N'Cross-border evidence entitlement',206,N'8.24'),
  (98,N'Security requirements in business continuity',142,N'5.19'),
  (98,N'Security requirements in business continuity',145,N'5.22'),
  (98,N'Security requirements in business continuity',147,N'5.24'),
  (98,N'Security requirements in business continuity',149,N'5.26'),
  (98,N'Security requirements in business continuity',152,N'5.29');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (98,N'Security requirements in business continuity',153,N'5.30'),
  (98,N'Security requirements in business continuity',196,N'8.14'),
  (99,N'Security controls in continuity plans',142,N'5.19'),
  (99,N'Security controls in continuity plans',145,N'5.22'),
  (99,N'Security controls in continuity plans',147,N'5.24'),
  (99,N'Security controls in continuity plans',149,N'5.26'),
  (99,N'Security controls in continuity plans',152,N'5.29'),
  (99,N'Security controls in continuity plans',189,N'8.7'),
  (100,N'Continuity security testing and review',142,N'5.19'),
  (100,N'Continuity security testing and review',145,N'5.22'),
  (100,N'Continuity security testing and review',147,N'5.24'),
  (100,N'Continuity security testing and review',149,N'5.26'),
  (100,N'Continuity security testing and review',152,N'5.29'),
  (100,N'Continuity security testing and review',153,N'5.30'),
  (101,N'ICT continuity requirements from business impact analysis',142,N'5.19'),
  (101,N'ICT continuity requirements from business impact analysis',143,N'5.20'),
  (101,N'ICT continuity requirements from business impact analysis',145,N'5.22'),
  (101,N'ICT continuity requirements from business impact analysis',147,N'5.24'),
  (101,N'ICT continuity requirements from business impact analysis',149,N'5.26'),
  (101,N'ICT continuity requirements from business impact analysis',152,N'5.29'),
  (101,N'ICT continuity requirements from business impact analysis',153,N'5.30'),
  (101,N'ICT continuity requirements from business impact analysis',179,N'7.11'),
  (101,N'ICT continuity requirements from business impact analysis',188,N'8.6'),
  (101,N'ICT continuity requirements from business impact analysis',195,N'8.13'),
  (101,N'ICT continuity requirements from business impact analysis',196,N'8.14'),
  (101,N'ICT continuity requirements from business impact analysis',212,N'8.30'),
  (101,N'ICT continuity requirements from business impact analysis',214,N'8.32'),
  (102,N'ICT continuity strategy and plans',142,N'5.19'),
  (102,N'ICT continuity strategy and plans',143,N'5.20'),
  (102,N'ICT continuity strategy and plans',152,N'5.29'),
  (102,N'ICT continuity strategy and plans',153,N'5.30'),
  (102,N'ICT continuity strategy and plans',160,N'5.37'),
  (102,N'ICT continuity strategy and plans',167,N'6.7'),
  (102,N'ICT continuity strategy and plans',188,N'8.6'),
  (102,N'ICT continuity strategy and plans',189,N'8.7'),
  (102,N'ICT continuity strategy and plans',195,N'8.13'),
  (102,N'ICT continuity strategy and plans',196,N'8.14'),
  (102,N'ICT continuity strategy and plans',202,N'8.20'),
  (102,N'ICT continuity strategy and plans',214,N'8.32'),
  (103,N'ICT continuity organisation',128,N'5.5'),
  (103,N'ICT continuity organisation',153,N'5.30'),
  (103,N'ICT continuity organisation',188,N'8.6'),
  (103,N'ICT continuity organisation',196,N'8.14'),
  (104,N'ICT continuity exercising',142,N'5.19'),
  (104,N'ICT continuity exercising',143,N'5.20'),
  (104,N'ICT continuity exercising',145,N'5.22'),
  (104,N'ICT continuity exercising',147,N'5.24'),
  (104,N'ICT continuity exercising',149,N'5.26'),
  (104,N'ICT continuity exercising',152,N'5.29'),
  (104,N'ICT continuity exercising',153,N'5.30'),
  (104,N'ICT continuity exercising',195,N'8.13'),
  (104,N'ICT continuity exercising',196,N'8.14'),
  (105,N'Legal and regulatory requirements register',128,N'5.5'),
  (105,N'Legal and regulatory requirements register',137,N'5.14'),
  (105,N'Legal and regulatory requirements register',138,N'5.15'),
  (105,N'Legal and regulatory requirements register',143,N'5.20'),
  (105,N'Legal and regulatory requirements register',151,N'5.28'),
  (105,N'Legal and regulatory requirements register',154,N'5.31'),
  (105,N'Legal and regulatory requirements register',155,N'5.32'),
  (105,N'Legal and regulatory requirements register',156,N'5.33');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (105,N'Legal and regulatory requirements register',157,N'5.34'),
  (105,N'Legal and regulatory requirements register',159,N'5.36'),
  (105,N'Legal and regulatory requirements register',161,N'6.1'),
  (105,N'Legal and regulatory requirements register',162,N'6.2'),
  (105,N'Legal and regulatory requirements register',163,N'6.3'),
  (105,N'Legal and regulatory requirements register',164,N'6.4'),
  (105,N'Legal and regulatory requirements register',166,N'6.6'),
  (105,N'Legal and regulatory requirements register',170,N'7.2'),
  (105,N'Legal and regulatory requirements register',172,N'7.4'),
  (105,N'Legal and regulatory requirements register',183,N'8.1'),
  (105,N'Legal and regulatory requirements register',192,N'8.10'),
  (105,N'Legal and regulatory requirements register',193,N'8.11'),
  (105,N'Legal and regulatory requirements register',194,N'8.12'),
  (105,N'Legal and regulatory requirements register',198,N'8.16'),
  (105,N'Legal and regulatory requirements register',199,N'8.17'),
  (105,N'Legal and regulatory requirements register',205,N'8.23'),
  (105,N'Legal and regulatory requirements register',206,N'8.24'),
  (105,N'Legal and regulatory requirements register',208,N'8.26'),
  (105,N'Legal and regulatory requirements register',212,N'8.30'),
  (106,N'Contractual security requirements identification',137,N'5.14'),
  (106,N'Contractual security requirements identification',143,N'5.20'),
  (106,N'Contractual security requirements identification',154,N'5.31'),
  (106,N'Contractual security requirements identification',155,N'5.32'),
  (106,N'Contractual security requirements identification',156,N'5.33'),
  (106,N'Contractual security requirements identification',157,N'5.34'),
  (106,N'Contractual security requirements identification',163,N'6.3'),
  (106,N'Contractual security requirements identification',164,N'6.4'),
  (106,N'Contractual security requirements identification',181,N'7.13'),
  (106,N'Contractual security requirements identification',183,N'8.1'),
  (106,N'Contractual security requirements identification',199,N'8.17'),
  (106,N'Contractual security requirements identification',208,N'8.26'),
  (107,N'Requirements applied in security decisions',138,N'5.15'),
  (107,N'Requirements applied in security decisions',154,N'5.31'),
  (107,N'Requirements applied in security decisions',157,N'5.34'),
  (107,N'Requirements applied in security decisions',192,N'8.10'),
  (107,N'Requirements applied in security decisions',193,N'8.11'),
  (107,N'Requirements applied in security decisions',208,N'8.26'),
  (108,N'Cryptographic compliance',137,N'5.14'),
  (108,N'Cryptographic compliance',143,N'5.20'),
  (108,N'Cryptographic compliance',154,N'5.31'),
  (108,N'Cryptographic compliance',206,N'8.24'),
  (108,N'Cryptographic compliance',208,N'8.26'),
  (109,N'Intellectual property rights policy and procedures',131,N'5.8'),
  (109,N'Intellectual property rights policy and procedures',155,N'5.32'),
  (109,N'Intellectual property rights policy and procedures',162,N'6.2'),
  (109,N'Intellectual property rights policy and procedures',165,N'6.5'),
  (109,N'Intellectual property rights policy and procedures',166,N'6.6'),
  (109,N'Intellectual property rights policy and procedures',183,N'8.1'),
  (109,N'Intellectual property rights policy and procedures',186,N'8.4'),
  (109,N'Intellectual property rights policy and procedures',212,N'8.30'),
  (110,N'Software and licence asset management',155,N'5.32'),
  (110,N'Software and licence asset management',182,N'7.14'),
  (110,N'Software and licence asset management',183,N'8.1'),
  (110,N'Software and licence asset management',191,N'8.9'),
  (110,N'Software and licence asset management',207,N'8.25'),
  (110,N'Software and licence asset management',210,N'8.28'),
  (110,N'Software and licence asset management',212,N'8.30'),
  (111,N'Authorised software control',155,N'5.32'),
  (112,N'Third-party content and data rights compliance',131,N'5.8'),
  (112,N'Third-party content and data rights compliance',155,N'5.32');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (112,N'Third-party content and data rights compliance',166,N'6.6'),
  (112,N'Third-party content and data rights compliance',186,N'8.4'),
  (112,N'Third-party content and data rights compliance',210,N'8.28'),
  (113,N'Records management framework and retention schedule',137,N'5.14'),
  (113,N'Records management framework and retention schedule',143,N'5.20'),
  (113,N'Records management framework and retention schedule',156,N'5.33'),
  (113,N'Records management framework and retention schedule',157,N'5.34'),
  (113,N'Records management framework and retention schedule',158,N'5.35'),
  (113,N'Records management framework and retention schedule',159,N'5.36'),
  (113,N'Records management framework and retention schedule',170,N'7.2'),
  (113,N'Records management framework and retention schedule',172,N'7.4'),
  (113,N'Records management framework and retention schedule',173,N'7.5'),
  (113,N'Records management framework and retention schedule',175,N'7.7'),
  (113,N'Records management framework and retention schedule',188,N'8.6'),
  (113,N'Records management framework and retention schedule',192,N'8.10'),
  (113,N'Records management framework and retention schedule',195,N'8.13'),
  (113,N'Records management framework and retention schedule',197,N'8.15'),
  (113,N'Records management framework and retention schedule',201,N'8.19'),
  (113,N'Records management framework and retention schedule',216,N'8.34'),
  (114,N'Record identification, retrieval and disposal',156,N'5.33'),
  (114,N'Record identification, retrieval and disposal',157,N'5.34'),
  (114,N'Record identification, retrieval and disposal',170,N'7.2'),
  (114,N'Record identification, retrieval and disposal',172,N'7.4'),
  (114,N'Record identification, retrieval and disposal',175,N'7.7'),
  (114,N'Record identification, retrieval and disposal',188,N'8.6'),
  (114,N'Record identification, retrieval and disposal',192,N'8.10'),
  (114,N'Record identification, retrieval and disposal',195,N'8.13'),
  (115,N'Long-term readability of electronic records',156,N'5.33'),
  (115,N'Long-term readability of electronic records',178,N'7.10'),
  (115,N'Long-term readability of electronic records',201,N'8.19'),
  (116,N'Records storage media care',137,N'5.14'),
  (116,N'Records storage media care',143,N'5.20'),
  (116,N'Records storage media care',156,N'5.33'),
  (116,N'Records storage media care',173,N'7.5'),
  (116,N'Records storage media care',176,N'7.8'),
  (116,N'Records storage media care',177,N'7.9'),
  (116,N'Records storage media care',178,N'7.10'),
  (117,N'Privacy and PII protection policy and procedures',137,N'5.14'),
  (117,N'Privacy and PII protection policy and procedures',138,N'5.15'),
  (117,N'Privacy and PII protection policy and procedures',142,N'5.19'),
  (117,N'Privacy and PII protection policy and procedures',143,N'5.20'),
  (117,N'Privacy and PII protection policy and procedures',147,N'5.24'),
  (117,N'Privacy and PII protection policy and procedures',154,N'5.31'),
  (117,N'Privacy and PII protection policy and procedures',157,N'5.34'),
  (117,N'Privacy and PII protection policy and procedures',161,N'6.1'),
  (117,N'Privacy and PII protection policy and procedures',162,N'6.2'),
  (117,N'Privacy and PII protection policy and procedures',164,N'6.4'),
  (117,N'Privacy and PII protection policy and procedures',172,N'7.4'),
  (117,N'Privacy and PII protection policy and procedures',183,N'8.1'),
  (117,N'Privacy and PII protection policy and procedures',192,N'8.10'),
  (117,N'Privacy and PII protection policy and procedures',193,N'8.11'),
  (117,N'Privacy and PII protection policy and procedures',194,N'8.12'),
  (117,N'Privacy and PII protection policy and procedures',197,N'8.15'),
  (117,N'Privacy and PII protection policy and procedures',208,N'8.26'),
  (117,N'Privacy and PII protection policy and procedures',212,N'8.30'),
  (117,N'Privacy and PII protection policy and procedures',215,N'8.33'),
  (118,N'Privacy responsibility and guidance',157,N'5.34'),
  (119,N'Technical and organisational measures for PII',137,N'5.14'),
  (119,N'Technical and organisational measures for PII',138,N'5.15'),
  (119,N'Technical and organisational measures for PII',142,N'5.19');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (119,N'Technical and organisational measures for PII',143,N'5.20'),
  (119,N'Technical and organisational measures for PII',154,N'5.31'),
  (119,N'Technical and organisational measures for PII',157,N'5.34'),
  (119,N'Technical and organisational measures for PII',161,N'6.1'),
  (119,N'Technical and organisational measures for PII',172,N'7.4'),
  (119,N'Technical and organisational measures for PII',183,N'8.1'),
  (119,N'Technical and organisational measures for PII',187,N'8.5'),
  (119,N'Technical and organisational measures for PII',192,N'8.10'),
  (119,N'Technical and organisational measures for PII',193,N'8.11'),
  (119,N'Technical and organisational measures for PII',194,N'8.12'),
  (119,N'Technical and organisational measures for PII',197,N'8.15'),
  (119,N'Technical and organisational measures for PII',208,N'8.26'),
  (119,N'Technical and organisational measures for PII',212,N'8.30'),
  (119,N'Technical and organisational measures for PII',215,N'8.33'),
  (120,N'Independent review programme',154,N'5.31'),
  (120,N'Independent review programme',158,N'5.35'),
  (120,N'Independent review programme',159,N'5.36'),
  (120,N'Independent review programme',198,N'8.16'),
  (120,N'Independent review programme',216,N'8.34'),
  (121,N'Change-triggered independent review',158,N'5.35'),
  (122,N'Review reporting and corrective action',154,N'5.31'),
  (122,N'Review reporting and corrective action',158,N'5.35'),
  (123,N'Compliance review method definition',154,N'5.31'),
  (123,N'Compliance review method definition',158,N'5.35'),
  (123,N'Compliance review method definition',159,N'5.36'),
  (124,N'Regular compliance review',154,N'5.31'),
  (124,N'Regular compliance review',158,N'5.35'),
  (124,N'Regular compliance review',159,N'5.36'),
  (124,N'Regular compliance review',190,N'8.8'),
  (125,N'Non-compliance correction',158,N'5.35'),
  (125,N'Non-compliance correction',159,N'5.36'),
  (126,N'Compliance records and reporting',154,N'5.31'),
  (126,N'Compliance records and reporting',158,N'5.35'),
  (126,N'Compliance records and reporting',159,N'5.36'),
  (127,N'Operating procedure identification and authoring',160,N'5.37'),
  (127,N'Operating procedure identification and authoring',188,N'8.6'),
  (127,N'Operating procedure identification and authoring',189,N'8.7'),
  (127,N'Operating procedure identification and authoring',195,N'8.13'),
  (127,N'Operating procedure identification and authoring',202,N'8.20'),
  (127,N'Operating procedure identification and authoring',214,N'8.32'),
  (128,N'Operating procedure control and currency',160,N'5.37'),
  (128,N'Operating procedure control and currency',214,N'8.32'),
  (129,N'Consistent system management',160,N'5.37'),
  (129,N'Consistent system management',214,N'8.32'),
  (130,N'Screening framework and criteria',143,N'5.20'),
  (130,N'Screening framework and criteria',161,N'6.1'),
  (131,N'Candidate background verification',143,N'5.20'),
  (131,N'Candidate background verification',161,N'6.1'),
  (131,N'Candidate background verification',165,N'6.5'),
  (132,N'Enhanced verification for sensitive and security roles',161,N'6.1'),
  (133,N'Screening exceptions and ongoing suitability',143,N'5.20'),
  (133,N'Screening exceptions and ongoing suitability',161,N'6.1'),
  (134,N'Employment security terms',127,N'5.4'),
  (134,N'Employment security terms',140,N'5.17'),
  (134,N'Employment security terms',141,N'5.18'),
  (134,N'Employment security terms',162,N'6.2'),
  (134,N'Employment security terms',163,N'6.3'),
  (134,N'Employment security terms',164,N'6.4'),
  (134,N'Employment security terms',165,N'6.5'),
  (134,N'Employment security terms',166,N'6.6');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (134,N'Employment security terms',194,N'8.12'),
  (135,N'Pre-employment communication and agreement',127,N'5.4'),
  (135,N'Pre-employment communication and agreement',162,N'6.2'),
  (135,N'Pre-employment communication and agreement',165,N'6.5'),
  (136,N'Employment terms currency and post-employment duties',162,N'6.2'),
  (136,N'Employment terms currency and post-employment duties',165,N'6.5'),
  (137,N'Awareness, education and training programme',127,N'5.4'),
  (137,N'Awareness, education and training programme',133,N'5.10'),
  (137,N'Awareness, education and training programme',136,N'5.13'),
  (137,N'Awareness, education and training programme',142,N'5.19'),
  (137,N'Awareness, education and training programme',143,N'5.20'),
  (137,N'Awareness, education and training programme',150,N'5.27'),
  (137,N'Awareness, education and training programme',163,N'6.3'),
  (137,N'Awareness, education and training programme',164,N'6.4'),
  (137,N'Awareness, education and training programme',166,N'6.6'),
  (137,N'Awareness, education and training programme',167,N'6.7'),
  (137,N'Awareness, education and training programme',168,N'6.8'),
  (137,N'Awareness, education and training programme',183,N'8.1'),
  (137,N'Awareness, education and training programme',189,N'8.7'),
  (137,N'Awareness, education and training programme',194,N'8.12'),
  (137,N'Awareness, education and training programme',205,N'8.23'),
  (138,N'Awareness content coverage',127,N'5.4'),
  (138,N'Awareness content coverage',136,N'5.13'),
  (138,N'Awareness content coverage',142,N'5.19'),
  (138,N'Awareness content coverage',163,N'6.3'),
  (138,N'Awareness content coverage',164,N'6.4'),
  (138,N'Awareness content coverage',166,N'6.6'),
  (138,N'Awareness content coverage',167,N'6.7'),
  (138,N'Awareness content coverage',168,N'6.8'),
  (138,N'Awareness content coverage',183,N'8.1'),
  (138,N'Awareness content coverage',189,N'8.7'),
  (138,N'Awareness content coverage',190,N'8.8'),
  (138,N'Awareness content coverage',194,N'8.12'),
  (138,N'Awareness content coverage',205,N'8.23'),
  (139,N'Role-based education and training',127,N'5.4'),
  (139,N'Role-based education and training',163,N'6.3'),
  (139,N'Role-based education and training',188,N'8.6'),
  (139,N'Role-based education and training',198,N'8.16'),
  (139,N'Role-based education and training',201,N'8.19'),
  (139,N'Role-based education and training',207,N'8.25'),
  (139,N'Role-based education and training',210,N'8.28'),
  (140,N'Awareness delivery and effectiveness',127,N'5.4'),
  (140,N'Awareness delivery and effectiveness',133,N'5.10'),
  (140,N'Awareness delivery and effectiveness',143,N'5.20'),
  (140,N'Awareness delivery and effectiveness',150,N'5.27'),
  (140,N'Awareness delivery and effectiveness',163,N'6.3'),
  (140,N'Awareness delivery and effectiveness',164,N'6.4'),
  (140,N'Awareness delivery and effectiveness',165,N'6.5'),
  (140,N'Awareness delivery and effectiveness',190,N'8.8'),
  (141,N'Disciplinary process for security violations',127,N'5.4'),
  (141,N'Disciplinary process for security violations',141,N'5.18'),
  (141,N'Disciplinary process for security violations',151,N'5.28'),
  (141,N'Disciplinary process for security violations',164,N'6.4'),
  (141,N'Disciplinary process for security violations',166,N'6.6'),
  (141,N'Disciplinary process for security violations',199,N'8.17'),
  (142,N'Violation verification before disciplinary action',151,N'5.28'),
  (142,N'Violation verification before disciplinary action',164,N'6.4'),
  (142,N'Violation verification before disciplinary action',166,N'6.6'),
  (142,N'Violation verification before disciplinary action',199,N'8.17'),
  (143,N'Disciplinary case handling and confidentiality',164,N'6.4');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (143,N'Disciplinary case handling and confidentiality',166,N'6.6'),
  (144,N'Deterrence and positive recognition',127,N'5.4'),
  (144,N'Deterrence and positive recognition',141,N'5.18'),
  (144,N'Deterrence and positive recognition',151,N'5.28'),
  (144,N'Deterrence and positive recognition',164,N'6.4'),
  (145,N'Post-employment responsibilities definition',134,N'5.11'),
  (145,N'Post-employment responsibilities definition',162,N'6.2'),
  (145,N'Post-employment responsibilities definition',165,N'6.5'),
  (146,N'Termination and change process execution',165,N'6.5'),
  (146,N'Termination and change process execution',167,N'6.7'),
  (146,N'Termination and change process execution',206,N'8.24'),
  (147,N'Communication of departures and changes',134,N'5.11'),
  (147,N'Communication of departures and changes',162,N'6.2'),
  (147,N'Communication of departures and changes',165,N'6.5'),
  (148,N'Confidentiality agreement terms',134,N'5.11'),
  (148,N'Confidentiality agreement terms',141,N'5.18'),
  (148,N'Confidentiality agreement terms',142,N'5.19'),
  (148,N'Confidentiality agreement terms',155,N'5.32'),
  (148,N'Confidentiality agreement terms',162,N'6.2'),
  (148,N'Confidentiality agreement terms',165,N'6.5'),
  (148,N'Confidentiality agreement terms',166,N'6.6'),
  (148,N'Confidentiality agreement terms',213,N'8.31'),
  (149,N'Confidentiality agreement execution',162,N'6.2'),
  (149,N'Confidentiality agreement execution',166,N'6.6'),
  (149,N'Confidentiality agreement execution',170,N'7.2'),
  (149,N'Confidentiality agreement execution',181,N'7.13'),
  (149,N'Confidentiality agreement execution',213,N'8.31'),
  (150,N'Confidentiality agreement review and enforcement',134,N'5.11'),
  (150,N'Confidentiality agreement review and enforcement',141,N'5.18'),
  (150,N'Confidentiality agreement review and enforcement',142,N'5.19'),
  (150,N'Confidentiality agreement review and enforcement',155,N'5.32'),
  (150,N'Confidentiality agreement review and enforcement',162,N'6.2'),
  (150,N'Confidentiality agreement review and enforcement',166,N'6.6'),
  (151,N'Remote working policy',167,N'6.7'),
  (151,N'Remote working policy',177,N'7.9'),
  (151,N'Remote working policy',187,N'8.5'),
  (152,N'Remote working authorisation and equipment',167,N'6.7'),
  (152,N'Remote working authorisation and equipment',177,N'7.9'),
  (153,N'Remote working environment protection',167,N'6.7'),
  (153,N'Remote working environment protection',175,N'7.7'),
  (153,N'Remote working environment protection',177,N'7.9'),
  (153,N'Remote working environment protection',181,N'7.13'),
  (153,N'Remote working environment protection',183,N'8.1'),
  (153,N'Remote working environment protection',187,N'8.5'),
  (153,N'Remote working environment protection',203,N'8.21'),
  (154,N'Remote working training, monitoring and termination',167,N'6.7'),
  (154,N'Remote working training, monitoring and termination',177,N'7.9'),
  (155,N'Event reporting responsibility and awareness',147,N'5.24'),
  (155,N'Event reporting responsibility and awareness',163,N'6.3'),
  (155,N'Event reporting responsibility and awareness',168,N'6.8'),
  (155,N'Event reporting responsibility and awareness',170,N'7.2'),
  (155,N'Event reporting responsibility and awareness',189,N'8.7'),
  (155,N'Event reporting responsibility and awareness',205,N'8.23'),
  (156,N'Accessible reporting mechanism',147,N'5.24'),
  (156,N'Accessible reporting mechanism',163,N'6.3'),
  (156,N'Accessible reporting mechanism',168,N'6.8'),
  (156,N'Accessible reporting mechanism',205,N'8.23'),
  (157,N'Reporting without investigation by the reporter',168,N'6.8'),
  (158,N'Security perimeter definition',137,N'5.14'),
  (158,N'Security perimeter definition',167,N'6.7');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (158,N'Security perimeter definition',169,N'7.1'),
  (158,N'Security perimeter definition',170,N'7.2'),
  (158,N'Security perimeter definition',171,N'7.3'),
  (158,N'Security perimeter definition',172,N'7.4'),
  (158,N'Security perimeter definition',174,N'7.6'),
  (158,N'Security perimeter definition',176,N'7.8'),
  (158,N'Security perimeter definition',180,N'7.12'),
  (159,N'Perimeter physical soundness',169,N'7.1'),
  (159,N'Perimeter physical soundness',172,N'7.4'),
  (160,N'Fire door and perimeter integrity assurance',168,N'6.8'),
  (160,N'Fire door and perimeter integrity assurance',169,N'7.1'),
  (160,N'Fire door and perimeter integrity assurance',172,N'7.4'),
  (160,N'Fire door and perimeter integrity assurance',173,N'7.5'),
  (160,N'Fire door and perimeter integrity assurance',174,N'7.6'),
  (161,N'Perimeter strengthening under increased threat',137,N'5.14'),
  (161,N'Perimeter strengthening under increased threat',167,N'6.7'),
  (161,N'Perimeter strengthening under increased threat',169,N'7.1'),
  (161,N'Perimeter strengthening under increased threat',170,N'7.2'),
  (161,N'Perimeter strengthening under increased threat',173,N'7.5'),
  (162,N'Physical access rights management',137,N'5.14'),
  (162,N'Physical access rights management',138,N'5.15'),
  (162,N'Physical access rights management',167,N'6.7'),
  (162,N'Physical access rights management',168,N'6.8'),
  (162,N'Physical access rights management',169,N'7.1'),
  (162,N'Physical access rights management',170,N'7.2'),
  (162,N'Physical access rights management',171,N'7.3'),
  (162,N'Physical access rights management',176,N'7.8'),
  (162,N'Physical access rights management',180,N'7.12'),
  (162,N'Physical access rights management',181,N'7.13'),
  (162,N'Physical access rights management',182,N'7.14'),
  (163,N'Entry point control and identification',169,N'7.1'),
  (163,N'Entry point control and identification',170,N'7.2'),
  (163,N'Entry point control and identification',171,N'7.3'),
  (163,N'Entry point control and identification',173,N'7.5'),
  (164,N'Physical access logging and key management',138,N'5.15'),
  (164,N'Physical access logging and key management',170,N'7.2'),
  (164,N'Physical access logging and key management',180,N'7.12'),
  (164,N'Physical access logging and key management',182,N'7.14'),
  (164,N'Physical access logging and key management',197,N'8.15'),
  (164,N'Physical access logging and key management',199,N'8.17'),
  (165,N'Visitor management',170,N'7.2'),
  (165,N'Visitor management',181,N'7.13'),
  (165,N'Visitor management',204,N'8.22'),
  (166,N'Delivery and loading area control',137,N'5.14'),
  (166,N'Delivery and loading area control',167,N'6.7'),
  (166,N'Delivery and loading area control',168,N'6.8'),
  (166,N'Delivery and loading area control',169,N'7.1'),
  (166,N'Delivery and loading area control',170,N'7.2'),
  (166,N'Delivery and loading area control',173,N'7.5'),
  (167,N'Siting of critical facilities',137,N'5.14'),
  (167,N'Siting of critical facilities',138,N'5.15'),
  (167,N'Siting of critical facilities',167,N'6.7'),
  (167,N'Siting of critical facilities',168,N'6.8'),
  (167,N'Siting of critical facilities',169,N'7.1'),
  (167,N'Siting of critical facilities',171,N'7.3'),
  (167,N'Siting of critical facilities',173,N'7.5'),
  (168,N'Facility discretion and signage',171,N'7.3'),
  (169,N'Prevention of visual and audible exposure',169,N'7.1'),
  (169,N'Prevention of visual and audible exposure',171,N'7.3'),
  (169,N'Prevention of visual and audible exposure',175,N'7.7');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (169,N'Prevention of visual and audible exposure',176,N'7.8'),
  (170,N'Restriction of facility location information',137,N'5.14'),
  (170,N'Restriction of facility location information',138,N'5.15'),
  (170,N'Restriction of facility location information',167,N'6.7'),
  (170,N'Restriction of facility location information',168,N'6.8'),
  (170,N'Restriction of facility location information',169,N'7.1'),
  (170,N'Restriction of facility location information',171,N'7.3'),
  (170,N'Restriction of facility location information',172,N'7.4'),
  (170,N'Restriction of facility location information',174,N'7.6'),
  (171,N'Physical surveillance and intruder detection',137,N'5.14'),
  (171,N'Physical surveillance and intruder detection',138,N'5.15'),
  (171,N'Physical surveillance and intruder detection',167,N'6.7'),
  (171,N'Physical surveillance and intruder detection',168,N'6.8'),
  (171,N'Physical surveillance and intruder detection',169,N'7.1'),
  (171,N'Physical surveillance and intruder detection',172,N'7.4'),
  (171,N'Physical surveillance and intruder detection',174,N'7.6'),
  (171,N'Physical surveillance and intruder detection',177,N'7.9'),
  (171,N'Physical surveillance and intruder detection',180,N'7.12'),
  (171,N'Physical surveillance and intruder detection',181,N'7.13'),
  (171,N'Physical surveillance and intruder detection',182,N'7.14'),
  (171,N'Physical surveillance and intruder detection',197,N'8.15'),
  (172,N'Monitoring system protection and confidentiality',172,N'7.4'),
  (172,N'Monitoring system protection and confidentiality',182,N'7.14'),
  (173,N'Monitoring system testing',172,N'7.4'),
  (173,N'Monitoring system testing',181,N'7.13'),
  (174,N'Lawful monitoring and recording',137,N'5.14'),
  (174,N'Lawful monitoring and recording',138,N'5.15'),
  (174,N'Lawful monitoring and recording',160,N'5.37'),
  (174,N'Lawful monitoring and recording',167,N'6.7'),
  (174,N'Lawful monitoring and recording',168,N'6.8'),
  (174,N'Lawful monitoring and recording',169,N'7.1'),
  (174,N'Lawful monitoring and recording',172,N'7.4'),
  (175,N'Physical and environmental threat assessment',137,N'5.14'),
  (175,N'Physical and environmental threat assessment',167,N'6.7'),
  (175,N'Physical and environmental threat assessment',169,N'7.1'),
  (175,N'Physical and environmental threat assessment',173,N'7.5'),
  (175,N'Physical and environmental threat assessment',176,N'7.8'),
  (175,N'Physical and environmental threat assessment',177,N'7.9'),
  (175,N'Physical and environmental threat assessment',180,N'7.12'),
  (175,N'Physical and environmental threat assessment',195,N'8.13'),
  (176,N'Site location and construction considerations',173,N'7.5'),
  (176,N'Site location and construction considerations',195,N'8.13'),
  (176,N'Site location and construction considerations',196,N'8.14'),
  (177,N'Environmental protection systems',169,N'7.1'),
  (177,N'Environmental protection systems',173,N'7.5'),
  (177,N'Environmental protection systems',176,N'7.8'),
  (177,N'Environmental protection systems',179,N'7.11'),
  (177,N'Environmental protection systems',181,N'7.13'),
  (177,N'Environmental protection systems',195,N'8.13'),
  (178,N'Screening for explosives and weapons, and secure storage',137,N'5.14'),
  (178,N'Screening for explosives and weapons, and secure storage',167,N'6.7'),
  (178,N'Screening for explosives and weapons, and secure storage',169,N'7.1'),
  (178,N'Screening for explosives and weapons, and secure storage',173,N'7.5'),
  (179,N'Secure area working rules',137,N'5.14'),
  (179,N'Secure area working rules',167,N'6.7'),
  (179,N'Secure area working rules',169,N'7.1'),
  (179,N'Secure area working rules',171,N'7.3'),
  (179,N'Secure area working rules',174,N'7.6'),
  (179,N'Secure area working rules',176,N'7.8'),
  (179,N'Secure area working rules',206,N'8.24');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (180,N'Secure area discretion and supervision',174,N'7.6'),
  (180,N'Secure area discretion and supervision',175,N'7.7'),
  (180,N'Secure area discretion and supervision',181,N'7.13'),
  (180,N'Secure area discretion and supervision',194,N'8.12'),
  (180,N'Secure area discretion and supervision',206,N'8.24'),
  (181,N'Recording and endpoint device control in secure areas',174,N'7.6'),
  (181,N'Recording and endpoint device control in secure areas',194,N'8.12'),
  (182,N'Emergency procedures in secure areas',137,N'5.14'),
  (182,N'Emergency procedures in secure areas',167,N'6.7'),
  (182,N'Emergency procedures in secure areas',169,N'7.1'),
  (182,N'Emergency procedures in secure areas',171,N'7.3'),
  (182,N'Emergency procedures in secure areas',174,N'7.6'),
  (182,N'Emergency procedures in secure areas',179,N'7.11'),
  (183,N'Equipment siting and positioning',133,N'5.10'),
  (183,N'Equipment siting and positioning',171,N'7.3'),
  (183,N'Equipment siting and positioning',176,N'7.8'),
  (183,N'Equipment siting and positioning',180,N'7.12'),
  (183,N'Equipment siting and positioning',185,N'8.3'),
  (183,N'Equipment siting and positioning',204,N'8.22'),
  (183,N'Equipment siting and positioning',206,N'8.24'),
  (184,N'Equipment protection against physical and environmental threats',176,N'7.8'),
  (184,N'Equipment protection against physical and environmental threats',177,N'7.9'),
  (184,N'Equipment protection against physical and environmental threats',206,N'8.24'),
  (185,N'Environmental conditions monitoring and area conduct',133,N'5.10'),
  (185,N'Environmental conditions monitoring and area conduct',156,N'5.33'),
  (185,N'Environmental conditions monitoring and area conduct',176,N'7.8'),
  (185,N'Environmental conditions monitoring and area conduct',178,N'7.10'),
  (185,N'Environmental conditions monitoring and area conduct',179,N'7.11'),
  (186,N'Protection against electromagnetic emanation',133,N'5.10'),
  (186,N'Protection against electromagnetic emanation',176,N'7.8'),
  (186,N'Protection against electromagnetic emanation',180,N'7.12'),
  (187,N'Clear desk and clear screen policy',167,N'6.7'),
  (187,N'Clear desk and clear screen policy',175,N'7.7'),
  (188,N'Securing information and media when unattended',175,N'7.7'),
  (189,N'Protecting unattended devices and screens',171,N'7.3'),
  (189,N'Protecting unattended devices and screens',175,N'7.7'),
  (189,N'Protecting unattended devices and screens',176,N'7.8'),
  (189,N'Protecting unattended devices and screens',177,N'7.9'),
  (189,N'Protecting unattended devices and screens',183,N'8.1'),
  (189,N'Protecting unattended devices and screens',187,N'8.5'),
  (189,N'Protecting unattended devices and screens',191,N'8.9'),
  (190,N'Controlling output, displays and on-screen exposure',167,N'6.7'),
  (190,N'Controlling output, displays and on-screen exposure',175,N'7.7'),
  (190,N'Controlling output, displays and on-screen exposure',185,N'8.3'),
  (191,N'Final sweep when vacating facilities',175,N'7.7'),
  (191,N'Final sweep when vacating facilities',182,N'7.14'),
  (192,N'Authorisation of off-premises device use',134,N'5.11'),
  (192,N'Authorisation of off-premises device use',177,N'7.9'),
  (192,N'Authorisation of off-premises device use',183,N'8.1'),
  (193,N'Protection of devices and media taken off premises',134,N'5.11'),
  (193,N'Protection of devices and media taken off premises',177,N'7.9'),
  (193,N'Protection of devices and media taken off premises',181,N'7.13'),
  (193,N'Protection of devices and media taken off premises',183,N'8.1'),
  (193,N'Protection of devices and media taken off premises',195,N'8.13'),
  (193,N'Protection of devices and media taken off premises',206,N'8.24'),
  (194,N'Removal authorisation and custody off premises',177,N'7.9'),
  (194,N'Removal authorisation and custody off premises',178,N'7.10'),
  (194,N'Removal authorisation and custody off premises',181,N'7.13'),
  (195,N'Protection of permanently installed off-premises equipment',134,N'5.11'),
  (195,N'Protection of permanently installed off-premises equipment',177,N'7.9');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (196,N'Removable storage media policy and registration',133,N'5.10'),
  (196,N'Removable storage media policy and registration',156,N'5.33'),
  (196,N'Removable storage media policy and registration',160,N'5.37'),
  (196,N'Removable storage media policy and registration',170,N'7.2'),
  (196,N'Removable storage media policy and registration',174,N'7.6'),
  (196,N'Removable storage media policy and registration',175,N'7.7'),
  (196,N'Removable storage media policy and registration',178,N'7.10'),
  (197,N'Media storage, protection and refresh',133,N'5.10'),
  (197,N'Media storage, protection and refresh',156,N'5.33'),
  (197,N'Media storage, protection and refresh',160,N'5.37'),
  (197,N'Media storage, protection and refresh',178,N'7.10'),
  (197,N'Media storage, protection and refresh',194,N'8.12'),
  (197,N'Media storage, protection and refresh',195,N'8.13'),
  (197,N'Media storage, protection and refresh',206,N'8.24'),
  (198,N'Media port control and transfer monitoring',178,N'7.10'),
  (198,N'Media port control and transfer monitoring',183,N'8.1'),
  (198,N'Media port control and transfer monitoring',189,N'8.7'),
  (198,N'Media port control and transfer monitoring',194,N'8.12'),
  (199,N'Media removal authorisation and physical transport',178,N'7.10'),
  (200,N'Secure reuse and disposal of storage media',175,N'7.7'),
  (200,N'Secure reuse and disposal of storage media',178,N'7.10'),
  (200,N'Secure reuse and disposal of storage media',181,N'7.13'),
  (200,N'Secure reuse and disposal of storage media',182,N'7.14'),
  (200,N'Secure reuse and disposal of storage media',192,N'8.10'),
  (201,N'Assessment of damaged media',133,N'5.10'),
  (201,N'Assessment of damaged media',156,N'5.33'),
  (201,N'Assessment of damaged media',160,N'5.37'),
  (201,N'Assessment of damaged media',170,N'7.2'),
  (201,N'Assessment of damaged media',174,N'7.6'),
  (201,N'Assessment of damaged media',175,N'7.7'),
  (201,N'Assessment of damaged media',178,N'7.10'),
  (201,N'Assessment of damaged media',181,N'7.13'),
  (201,N'Assessment of damaged media',182,N'7.14'),
  (202,N'Supporting utilities identification and maintenance',169,N'7.1'),
  (202,N'Supporting utilities identification and maintenance',172,N'7.4'),
  (202,N'Supporting utilities identification and maintenance',173,N'7.5'),
  (202,N'Supporting utilities identification and maintenance',176,N'7.8'),
  (202,N'Supporting utilities identification and maintenance',179,N'7.11'),
  (202,N'Supporting utilities identification and maintenance',180,N'7.12'),
  (202,N'Supporting utilities identification and maintenance',181,N'7.13'),
  (203,N'Utility capacity appraisal, inspection and testing',172,N'7.4'),
  (203,N'Utility capacity appraisal, inspection and testing',179,N'7.11'),
  (203,N'Utility capacity appraisal, inspection and testing',181,N'7.13'),
  (203,N'Utility capacity appraisal, inspection and testing',196,N'8.14'),
  (204,N'Utility resilience and network separation',179,N'7.11'),
  (204,N'Utility resilience and network separation',180,N'7.12'),
  (204,N'Utility resilience and network separation',181,N'7.13'),
  (204,N'Utility resilience and network separation',196,N'8.14'),
  (204,N'Utility resilience and network separation',199,N'8.17'),
  (204,N'Utility resilience and network separation',202,N'8.20'),
  (205,N'Emergency provisions for utility failure',169,N'7.1'),
  (205,N'Emergency provisions for utility failure',172,N'7.4'),
  (205,N'Emergency provisions for utility failure',173,N'7.5'),
  (205,N'Emergency provisions for utility failure',176,N'7.8'),
  (205,N'Emergency provisions for utility failure',179,N'7.11'),
  (206,N'Cable routing and physical protection',173,N'7.5'),
  (206,N'Cable routing and physical protection',176,N'7.8'),
  (206,N'Cable routing and physical protection',180,N'7.12'),
  (207,N'Additional cabling controls for sensitive and critical systems',180,N'7.12'),
  (208,N'Cable inspection and technical sweeps',180,N'7.12');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (209,N'Cable labelling and specialist advice',173,N'7.5'),
  (209,N'Cable labelling and specialist advice',176,N'7.8'),
  (209,N'Cable labelling and specialist advice',180,N'7.12'),
  (210,N'Equipment maintenance programme',160,N'5.37'),
  (210,N'Equipment maintenance programme',178,N'7.10'),
  (210,N'Equipment maintenance programme',179,N'7.11'),
  (210,N'Equipment maintenance programme',181,N'7.13'),
  (210,N'Equipment maintenance programme',196,N'8.14'),
  (211,N'Maintenance authorisation and supervision',181,N'7.13'),
  (211,N'Maintenance authorisation and supervision',189,N'8.7'),
  (211,N'Maintenance authorisation and supervision',201,N'8.19'),
  (212,N'Maintenance records and fault history',181,N'7.13'),
  (213,N'Equipment removal for maintenance and return to service',160,N'5.37'),
  (213,N'Equipment removal for maintenance and return to service',178,N'7.10'),
  (213,N'Equipment removal for maintenance and return to service',179,N'7.11'),
  (213,N'Equipment removal for maintenance and return to service',181,N'7.13'),
  (213,N'Equipment removal for maintenance and return to service',189,N'8.7'),
  (213,N'Equipment removal for maintenance and return to service',192,N'8.10'),
  (214,N'Verification of equipment before disposal or re-use',132,N'5.9'),
  (214,N'Verification of equipment before disposal or re-use',133,N'5.10'),
  (214,N'Verification of equipment before disposal or re-use',134,N'5.11'),
  (214,N'Verification of equipment before disposal or re-use',156,N'5.33'),
  (214,N'Verification of equipment before disposal or re-use',160,N'5.37'),
  (214,N'Verification of equipment before disposal or re-use',166,N'6.6'),
  (214,N'Verification of equipment before disposal or re-use',175,N'7.7'),
  (214,N'Verification of equipment before disposal or re-use',178,N'7.10'),
  (214,N'Verification of equipment before disposal or re-use',181,N'7.13'),
  (214,N'Verification of equipment before disposal or re-use',182,N'7.14'),
  (214,N'Verification of equipment before disposal or re-use',192,N'8.10'),
  (215,N'Destruction or non-retrievable erasure of information',133,N'5.10'),
  (215,N'Destruction or non-retrievable erasure of information',134,N'5.11'),
  (215,N'Destruction or non-retrievable erasure of information',156,N'5.33'),
  (215,N'Destruction or non-retrievable erasure of information',166,N'6.6'),
  (215,N'Destruction or non-retrievable erasure of information',175,N'7.7'),
  (215,N'Destruction or non-retrievable erasure of information',182,N'7.14'),
  (215,N'Destruction or non-retrievable erasure of information',192,N'8.10'),
  (216,N'Removal of identifying labels and markings',182,N'7.14'),
  (217,N'Removal of security controls when leaving premises',132,N'5.9'),
  (217,N'Removal of security controls when leaving premises',133,N'5.10'),
  (217,N'Removal of security controls when leaving premises',134,N'5.11'),
  (217,N'Removal of security controls when leaving premises',156,N'5.33'),
  (217,N'Removal of security controls when leaving premises',160,N'5.37'),
  (217,N'Removal of security controls when leaving premises',166,N'6.6'),
  (217,N'Removal of security controls when leaving premises',175,N'7.7'),
  (217,N'Removal of security controls when leaving premises',178,N'7.10'),
  (217,N'Removal of security controls when leaving premises',181,N'7.13'),
  (217,N'Removal of security controls when leaving premises',182,N'7.14'),
  (218,N'User endpoint device policy',134,N'5.11'),
  (218,N'User endpoint device policy',167,N'6.7'),
  (218,N'User endpoint device policy',174,N'7.6'),
  (218,N'User endpoint device policy',175,N'7.7'),
  (218,N'User endpoint device policy',177,N'7.9'),
  (218,N'User endpoint device policy',183,N'8.1'),
  (218,N'User endpoint device policy',194,N'8.12'),
  (219,N'Enforced endpoint configuration',183,N'8.1'),
  (219,N'Enforced endpoint configuration',194,N'8.12'),
  (219,N'Enforced endpoint configuration',204,N'8.22'),
  (219,N'Enforced endpoint configuration',205,N'8.23'),
  (219,N'Enforced endpoint configuration',206,N'8.24'),
  (219,N'Enforced endpoint configuration',216,N'8.34');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (220,N'User responsibilities for endpoint devices',183,N'8.1'),
  (221,N'Theft or loss of a user endpoint device',183,N'8.1'),
  (222,N'Use of personal devices',134,N'5.11'),
  (222,N'Use of personal devices',183,N'8.1'),
  (222,N'Use of personal devices',216,N'8.34'),
  (223,N'Wireless connection configuration and bandwidth',134,N'5.11'),
  (223,N'Wireless connection configuration and bandwidth',167,N'6.7'),
  (223,N'Wireless connection configuration and bandwidth',174,N'7.6'),
  (223,N'Wireless connection configuration and bandwidth',175,N'7.7'),
  (223,N'Wireless connection configuration and bandwidth',177,N'7.9'),
  (223,N'Wireless connection configuration and bandwidth',183,N'8.1'),
  (223,N'Wireless connection configuration and bandwidth',202,N'8.20'),
  (223,N'Wireless connection configuration and bandwidth',203,N'8.21'),
  (223,N'Wireless connection configuration and bandwidth',204,N'8.22'),
  (224,N'Privileged access identification and authorisation',138,N'5.15'),
  (224,N'Privileged access identification and authorisation',141,N'5.18'),
  (224,N'Privileged access identification and authorisation',177,N'7.9'),
  (224,N'Privileged access identification and authorisation',181,N'7.13'),
  (224,N'Privileged access identification and authorisation',184,N'8.2'),
  (224,N'Privileged access identification and authorisation',191,N'8.9'),
  (224,N'Privileged access identification and authorisation',200,N'8.18'),
  (224,N'Privileged access identification and authorisation',201,N'8.19'),
  (224,N'Privileged access identification and authorisation',208,N'8.26'),
  (224,N'Privileged access identification and authorisation',216,N'8.34'),
  (225,N'Privileged identity separation and awareness',184,N'8.2'),
  (225,N'Privileged identity separation and awareness',197,N'8.15'),
  (225,N'Privileged identity separation and awareness',200,N'8.18'),
  (226,N'Privileged authentication and time-limited elevation',181,N'7.13'),
  (226,N'Privileged authentication and time-limited elevation',184,N'8.2'),
  (226,N'Privileged authentication and time-limited elevation',187,N'8.5'),
  (226,N'Privileged authentication and time-limited elevation',200,N'8.18'),
  (226,N'Privileged authentication and time-limited elevation',210,N'8.28'),
  (227,N'Privileged access logging and review',138,N'5.15'),
  (227,N'Privileged access logging and review',141,N'5.18'),
  (227,N'Privileged access logging and review',177,N'7.9'),
  (227,N'Privileged access logging and review',181,N'7.13'),
  (227,N'Privileged access logging and review',184,N'8.2'),
  (227,N'Privileged access logging and review',197,N'8.15'),
  (227,N'Privileged access logging and review',198,N'8.16'),
  (227,N'Privileged access logging and review',213,N'8.31'),
  (227,N'Privileged access logging and review',216,N'8.34'),
  (228,N'Technical enforcement of access restriction',133,N'5.10'),
  (228,N'Technical enforcement of access restriction',138,N'5.15'),
  (228,N'Technical enforcement of access restriction',185,N'8.3'),
  (228,N'Technical enforcement of access restriction',187,N'8.5'),
  (228,N'Technical enforcement of access restriction',193,N'8.11'),
  (228,N'Technical enforcement of access restriction',203,N'8.21'),
  (228,N'Technical enforcement of access restriction',208,N'8.26'),
  (228,N'Technical enforcement of access restriction',211,N'8.29'),
  (228,N'Technical enforcement of access restriction',215,N'8.33'),
  (229,N'Anonymous and unknown identity restriction',185,N'8.3'),
  (229,N'Anonymous and unknown identity restriction',208,N'8.26'),
  (230,N'Isolation of sensitive applications and data',185,N'8.3'),
  (230,N'Isolation of sensitive applications and data',186,N'8.4'),
  (230,N'Isolation of sensitive applications and data',189,N'8.7'),
  (230,N'Isolation of sensitive applications and data',200,N'8.18'),
  (230,N'Isolation of sensitive applications and data',204,N'8.22'),
  (230,N'Isolation of sensitive applications and data',209,N'8.27'),
  (230,N'Isolation of sensitive applications and data',213,N'8.31'),
  (231,N'Dynamic access management for high-value information',133,N'5.10');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (231,N'Dynamic access management for high-value information',138,N'5.15'),
  (231,N'Dynamic access management for high-value information',185,N'8.3'),
  (231,N'Dynamic access management for high-value information',209,N'8.27'),
  (232,N'Source code and development asset access control',186,N'8.4'),
  (232,N'Source code and development asset access control',190,N'8.8'),
  (232,N'Source code and development asset access control',207,N'8.25'),
  (232,N'Source code and development asset access control',210,N'8.28'),
  (233,N'Central source code management and controlled developer access',186,N'8.4'),
  (233,N'Central source code management and controlled developer access',201,N'8.19'),
  (233,N'Central source code management and controlled developer access',207,N'8.25'),
  (233,N'Central source code management and controlled developer access',210,N'8.28'),
  (234,N'Authorised change to source code',186,N'8.4'),
  (234,N'Authorised change to source code',207,N'8.25'),
  (234,N'Authorised change to source code',210,N'8.28'),
  (234,N'Authorised change to source code',213,N'8.31'),
  (234,N'Authorised change to source code',214,N'8.32'),
  (235,N'Source code audit logging and published code integrity',186,N'8.4'),
  (235,N'Source code audit logging and published code integrity',206,N'8.24'),
  (235,N'Source code audit logging and published code integrity',210,N'8.28'),
  (235,N'Source code audit logging and published code integrity',213,N'8.31'),
  (236,N'Authentication technique selection by classification',167,N'6.7'),
  (236,N'Authentication technique selection by classification',175,N'7.7'),
  (236,N'Authentication technique selection by classification',179,N'7.11'),
  (236,N'Authentication technique selection by classification',183,N'8.1'),
  (236,N'Authentication technique selection by classification',184,N'8.2'),
  (236,N'Authentication technique selection by classification',187,N'8.5'),
  (236,N'Authentication technique selection by classification',200,N'8.18'),
  (236,N'Authentication technique selection by classification',202,N'8.20'),
  (236,N'Authentication technique selection by classification',203,N'8.21'),
  (236,N'Authentication technique selection by classification',206,N'8.24'),
  (236,N'Authentication technique selection by classification',208,N'8.26'),
  (236,N'Authentication technique selection by classification',209,N'8.27'),
  (236,N'Authentication technique selection by classification',211,N'8.29'),
  (237,N'Multi-factor and adaptive authentication',184,N'8.2'),
  (237,N'Multi-factor and adaptive authentication',187,N'8.5'),
  (237,N'Multi-factor and adaptive authentication',203,N'8.21'),
  (237,N'Multi-factor and adaptive authentication',209,N'8.27'),
  (237,N'Multi-factor and adaptive authentication',210,N'8.28'),
  (238,N'Biometric authentication safeguards',187,N'8.5'),
  (239,N'Secure log-on procedure design',175,N'7.7'),
  (239,N'Secure log-on procedure design',187,N'8.5'),
  (239,N'Secure log-on procedure design',208,N'8.26'),
  (240,N'Log-on event detection and user notification',187,N'8.5'),
  (240,N'Log-on event detection and user notification',197,N'8.15'),
  (240,N'Log-on event detection and user notification',198,N'8.16'),
  (241,N'Session inactivity and duration limits',167,N'6.7'),
  (241,N'Session inactivity and duration limits',175,N'7.7'),
  (241,N'Session inactivity and duration limits',179,N'7.11'),
  (241,N'Session inactivity and duration limits',183,N'8.1'),
  (241,N'Session inactivity and duration limits',184,N'8.2'),
  (241,N'Session inactivity and duration limits',187,N'8.5'),
  (241,N'Session inactivity and duration limits',191,N'8.9'),
  (241,N'Session inactivity and duration limits',209,N'8.27'),
  (242,N'Capacity requirements identification',153,N'5.30'),
  (242,N'Capacity requirements identification',160,N'5.37'),
  (242,N'Capacity requirements identification',176,N'7.8'),
  (242,N'Capacity requirements identification',179,N'7.11'),
  (242,N'Capacity requirements identification',188,N'8.6'),
  (242,N'Capacity requirements identification',195,N'8.13'),
  (242,N'Capacity requirements identification',198,N'8.16');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (243,N'Resource monitoring, tuning and detection',160,N'5.37'),
  (243,N'Resource monitoring, tuning and detection',176,N'7.8'),
  (243,N'Resource monitoring, tuning and detection',188,N'8.6'),
  (243,N'Resource monitoring, tuning and detection',196,N'8.14'),
  (243,N'Resource monitoring, tuning and detection',197,N'8.15'),
  (243,N'Resource monitoring, tuning and detection',198,N'8.16'),
  (244,N'Capacity stress testing',188,N'8.6'),
  (245,N'Capacity projection and action',179,N'7.11'),
  (245,N'Capacity projection and action',188,N'8.6'),
  (245,N'Capacity projection and action',196,N'8.14'),
  (246,N'Capacity management planning for mission critical systems',153,N'5.30'),
  (246,N'Capacity management planning for mission critical systems',160,N'5.37'),
  (246,N'Capacity management planning for mission critical systems',176,N'7.8'),
  (246,N'Capacity management planning for mission critical systems',179,N'7.11'),
  (246,N'Capacity management planning for mission critical systems',188,N'8.6'),
  (247,N'Malware detection and repair tooling',137,N'5.14'),
  (247,N'Malware detection and repair tooling',167,N'6.7'),
  (247,N'Malware detection and repair tooling',168,N'6.8'),
  (247,N'Malware detection and repair tooling',183,N'8.1'),
  (247,N'Malware detection and repair tooling',189,N'8.7'),
  (247,N'Malware detection and repair tooling',198,N'8.16'),
  (247,N'Malware detection and repair tooling',205,N'8.23'),
  (247,N'Malware detection and repair tooling',206,N'8.24'),
  (247,N'Malware detection and repair tooling',212,N'8.30'),
  (248,N'Scanning of incoming content and stored systems',137,N'5.14'),
  (248,N'Scanning of incoming content and stored systems',189,N'8.7'),
  (248,N'Scanning of incoming content and stored systems',198,N'8.16'),
  (248,N'Scanning of incoming content and stored systems',212,N'8.30'),
  (249,N'Preventive controls around malware entry',189,N'8.7'),
  (249,N'Preventive controls around malware entry',198,N'8.16'),
  (249,N'Preventive controls around malware entry',201,N'8.19'),
  (249,N'Preventive controls around malware entry',205,N'8.23'),
  (250,N'Malware protection procedures, responsibilities and recovery',189,N'8.7'),
  (250,N'Malware protection procedures, responsibilities and recovery',197,N'8.15'),
  (251,N'Malware awareness and threat information',137,N'5.14'),
  (251,N'Malware awareness and threat information',167,N'6.7'),
  (251,N'Malware awareness and threat information',168,N'6.8'),
  (251,N'Malware awareness and threat information',183,N'8.1'),
  (251,N'Malware awareness and threat information',189,N'8.7'),
  (252,N'Vulnerability management roles and information sources',129,N'5.6'),
  (252,N'Vulnerability management roles and information sources',142,N'5.19'),
  (252,N'Vulnerability management roles and information sources',145,N'5.22'),
  (252,N'Vulnerability management roles and information sources',149,N'5.26'),
  (252,N'Vulnerability management roles and information sources',183,N'8.1'),
  (252,N'Vulnerability management roles and information sources',189,N'8.7'),
  (252,N'Vulnerability management roles and information sources',190,N'8.8'),
  (252,N'Vulnerability management roles and information sources',210,N'8.28'),
  (253,N'Vulnerability identification through scanning and testing',190,N'8.8'),
  (253,N'Vulnerability identification through scanning and testing',198,N'8.16'),
  (253,N'Vulnerability identification through scanning and testing',201,N'8.19'),
  (253,N'Vulnerability identification through scanning and testing',207,N'8.25'),
  (253,N'Vulnerability identification through scanning and testing',210,N'8.28'),
  (253,N'Vulnerability identification through scanning and testing',211,N'8.29'),
  (253,N'Vulnerability identification through scanning and testing',212,N'8.30'),
  (253,N'Vulnerability identification through scanning and testing',216,N'8.34'),
  (254,N'Vulnerability reporting and disclosure',190,N'8.8'),
  (254,N'Vulnerability reporting and disclosure',210,N'8.28'),
  (255,N'Vulnerability evaluation and prioritisation',190,N'8.8'),
  (255,N'Vulnerability evaluation and prioritisation',191,N'8.9'),
  (255,N'Vulnerability evaluation and prioritisation',201,N'8.19');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (255,N'Vulnerability evaluation and prioritisation',210,N'8.28'),
  (256,N'Software update and remediation management',189,N'8.7'),
  (256,N'Software update and remediation management',190,N'8.8'),
  (256,N'Software update and remediation management',201,N'8.19'),
  (256,N'Software update and remediation management',202,N'8.20'),
  (256,N'Software update and remediation management',210,N'8.28'),
  (256,N'Software update and remediation management',211,N'8.29'),
  (256,N'Software update and remediation management',213,N'8.31'),
  (257,N'Alternative controls where no update can be applied',190,N'8.8'),
  (257,N'Alternative controls where no update can be applied',201,N'8.19'),
  (258,N'Vulnerability process logging, evaluation and alignment',129,N'5.6'),
  (258,N'Vulnerability process logging, evaluation and alignment',142,N'5.19'),
  (258,N'Vulnerability process logging, evaluation and alignment',145,N'5.22'),
  (258,N'Vulnerability process logging, evaluation and alignment',149,N'5.26'),
  (258,N'Vulnerability process logging, evaluation and alignment',183,N'8.1'),
  (258,N'Vulnerability process logging, evaluation and alignment',189,N'8.7'),
  (258,N'Vulnerability process logging, evaluation and alignment',190,N'8.8'),
  (259,N'Configuration management process and enforcement',160,N'5.37'),
  (259,N'Configuration management process and enforcement',167,N'6.7'),
  (259,N'Configuration management process and enforcement',178,N'7.10'),
  (259,N'Configuration management process and enforcement',181,N'7.13'),
  (259,N'Configuration management process and enforcement',183,N'8.1'),
  (259,N'Configuration management process and enforcement',185,N'8.3'),
  (259,N'Configuration management process and enforcement',189,N'8.7'),
  (259,N'Configuration management process and enforcement',191,N'8.9'),
  (259,N'Configuration management process and enforcement',202,N'8.20'),
  (259,N'Configuration management process and enforcement',214,N'8.32'),
  (260,N'Secure configuration templates',160,N'5.37'),
  (260,N'Secure configuration templates',167,N'6.7'),
  (260,N'Secure configuration templates',191,N'8.9'),
  (260,N'Secure configuration templates',196,N'8.14'),
  (260,N'Secure configuration templates',199,N'8.17'),
  (260,N'Secure configuration templates',200,N'8.18'),
  (260,N'Secure configuration templates',202,N'8.20'),
  (260,N'Secure configuration templates',203,N'8.21'),
  (260,N'Secure configuration templates',209,N'8.27'),
  (260,N'Secure configuration templates',211,N'8.29'),
  (260,N'Secure configuration templates',213,N'8.31'),
  (261,N'Configuration recording and change control',191,N'8.9'),
  (261,N'Configuration recording and change control',197,N'8.15'),
  (261,N'Configuration recording and change control',198,N'8.16'),
  (261,N'Configuration recording and change control',201,N'8.19'),
  (261,N'Configuration recording and change control',202,N'8.20'),
  (261,N'Configuration recording and change control',207,N'8.25'),
  (261,N'Configuration recording and change control',213,N'8.31'),
  (261,N'Configuration recording and change control',214,N'8.32'),
  (262,N'Configuration monitoring and deviation correction',191,N'8.9'),
  (262,N'Configuration monitoring and deviation correction',203,N'8.21'),
  (262,N'Configuration monitoring and deviation correction',209,N'8.27'),
  (262,N'Configuration monitoring and deviation correction',211,N'8.29'),
  (263,N'Protection of configuration templates and records',160,N'5.37'),
  (263,N'Protection of configuration templates and records',167,N'6.7'),
  (263,N'Protection of configuration templates and records',178,N'7.10'),
  (263,N'Protection of configuration templates and records',181,N'7.13'),
  (263,N'Protection of configuration templates and records',183,N'8.1'),
  (263,N'Protection of configuration templates and records',185,N'8.3'),
  (263,N'Protection of configuration templates and records',189,N'8.7'),
  (263,N'Protection of configuration templates and records',191,N'8.9'),
  (263,N'Protection of configuration templates and records',201,N'8.19'),
  (263,N'Protection of configuration templates and records',202,N'8.20');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (264,N'Deletion when information is no longer required',132,N'5.9'),
  (264,N'Deletion when information is no longer required',133,N'5.10'),
  (264,N'Deletion when information is no longer required',134,N'5.11'),
  (264,N'Deletion when information is no longer required',156,N'5.33'),
  (264,N'Deletion when information is no longer required',166,N'6.6'),
  (264,N'Deletion when information is no longer required',177,N'7.9'),
  (264,N'Deletion when information is no longer required',178,N'7.10'),
  (264,N'Deletion when information is no longer required',182,N'7.14'),
  (264,N'Deletion when information is no longer required',188,N'8.6'),
  (264,N'Deletion when information is no longer required',192,N'8.10'),
  (264,N'Deletion when information is no longer required',195,N'8.13'),
  (264,N'Deletion when information is no longer required',215,N'8.33'),
  (264,N'Deletion when information is no longer required',216,N'8.34'),
  (265,N'Deletion method selection and execution',133,N'5.10'),
  (265,N'Deletion method selection and execution',192,N'8.10'),
  (265,N'Deletion method selection and execution',195,N'8.13'),
  (265,N'Deletion method selection and execution',206,N'8.24'),
  (265,N'Deletion method selection and execution',215,N'8.33'),
  (265,N'Deletion method selection and execution',216,N'8.34'),
  (266,N'Evidence and records of deletion',192,N'8.10'),
  (266,N'Evidence and records of deletion',197,N'8.15'),
  (267,N'Deletion by third parties and cloud services',192,N'8.10'),
  (267,N'Deletion by third parties and cloud services',215,N'8.33'),
  (268,N'Deletion from devices and equipment leaving the organisation',132,N'5.9'),
  (268,N'Deletion from devices and equipment leaving the organisation',133,N'5.10'),
  (268,N'Deletion from devices and equipment leaving the organisation',134,N'5.11'),
  (268,N'Deletion from devices and equipment leaving the organisation',156,N'5.33'),
  (268,N'Deletion from devices and equipment leaving the organisation',166,N'6.6'),
  (268,N'Deletion from devices and equipment leaving the organisation',177,N'7.9'),
  (268,N'Deletion from devices and equipment leaving the organisation',178,N'7.10'),
  (268,N'Deletion from devices and equipment leaving the organisation',182,N'7.14'),
  (268,N'Deletion from devices and equipment leaving the organisation',188,N'8.6'),
  (268,N'Deletion from devices and equipment leaving the organisation',192,N'8.10'),
  (269,N'Selection of masking, pseudonymization and anonymization',193,N'8.11'),
  (269,N'Selection of masking, pseudonymization and anonymization',197,N'8.15'),
  (269,N'Selection of masking, pseudonymization and anonymization',213,N'8.31'),
  (269,N'Selection of masking, pseudonymization and anonymization',215,N'8.33'),
  (270,N'Verification that data is adequately de-identified',193,N'8.11'),
  (270,N'Verification that data is adequately de-identified',213,N'8.31'),
  (270,N'Verification that data is adequately de-identified',215,N'8.33'),
  (271,N'Masking design in applications and queries',193,N'8.11'),
  (271,N'Masking design in applications and queries',208,N'8.26'),
  (272,N'Governing the use of masked and de-identified data',193,N'8.11'),
  (273,N'Identification of information to protect and leakage channels',134,N'5.11'),
  (273,N'Identification of information to protect and leakage channels',136,N'5.13'),
  (273,N'Identification of information to protect and leakage channels',166,N'6.6'),
  (273,N'Identification of information to protect and leakage channels',178,N'7.10'),
  (273,N'Identification of information to protect and leakage channels',194,N'8.12'),
  (273,N'Identification of information to protect and leakage channels',205,N'8.23'),
  (274,N'Data leakage prevention tooling',136,N'5.13'),
  (274,N'Data leakage prevention tooling',194,N'8.12'),
  (274,N'Data leakage prevention tooling',198,N'8.16'),
  (274,N'Data leakage prevention tooling',205,N'8.23'),
  (274,N'Data leakage prevention tooling',206,N'8.24'),
  (274,N'Data leakage prevention tooling',208,N'8.26'),
  (274,N'Data leakage prevention tooling',209,N'8.27'),
  (275,N'Restriction and approval of data export',194,N'8.12'),
  (276,N'Protection of backed-up sensitive information',194,N'8.12'),
  (276,N'Protection of backed-up sensitive information',195,N'8.13'),
  (277,N'Legal basis and limits of leakage monitoring',194,N'8.12');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (277,N'Legal basis and limits of leakage monitoring',198,N'8.16'),
  (277,N'Legal basis and limits of leakage monitoring',205,N'8.23'),
  (278,N'Deception measures against adversary intelligence',134,N'5.11'),
  (278,N'Deception measures against adversary intelligence',136,N'5.13'),
  (278,N'Deception measures against adversary intelligence',166,N'6.6'),
  (278,N'Deception measures against adversary intelligence',178,N'7.10'),
  (278,N'Deception measures against adversary intelligence',194,N'8.12'),
  (279,N'Backup policy and facilities',143,N'5.20'),
  (279,N'Backup policy and facilities',146,N'5.23'),
  (279,N'Backup policy and facilities',153,N'5.30'),
  (279,N'Backup policy and facilities',160,N'5.37'),
  (279,N'Backup policy and facilities',167,N'6.7'),
  (279,N'Backup policy and facilities',173,N'7.5'),
  (279,N'Backup policy and facilities',178,N'7.10'),
  (279,N'Backup policy and facilities',183,N'8.1'),
  (279,N'Backup policy and facilities',189,N'8.7'),
  (279,N'Backup policy and facilities',194,N'8.12'),
  (279,N'Backup policy and facilities',195,N'8.13'),
  (279,N'Backup policy and facilities',201,N'8.19'),
  (280,N'Backup plan design',194,N'8.12'),
  (280,N'Backup plan design',195,N'8.13'),
  (280,N'Backup plan design',206,N'8.24'),
  (280,N'Backup plan design',213,N'8.31'),
  (281,N'Backup execution monitoring',195,N'8.13'),
  (282,N'Backup and restoration testing',153,N'5.30'),
  (282,N'Backup and restoration testing',195,N'8.13'),
  (283,N'Backup of information in cloud services',195,N'8.13'),
  (284,N'Backup retention and expiry',143,N'5.20'),
  (284,N'Backup retention and expiry',146,N'5.23'),
  (284,N'Backup retention and expiry',153,N'5.30'),
  (284,N'Backup retention and expiry',160,N'5.37'),
  (284,N'Backup retention and expiry',167,N'6.7'),
  (284,N'Backup retention and expiry',173,N'7.5'),
  (284,N'Backup retention and expiry',178,N'7.10'),
  (284,N'Backup retention and expiry',183,N'8.1'),
  (284,N'Backup retention and expiry',189,N'8.7'),
  (284,N'Backup retention and expiry',194,N'8.12'),
  (284,N'Backup retention and expiry',195,N'8.13'),
  (285,N'Availability requirements and redundant architecture',152,N'5.29'),
  (285,N'Availability requirements and redundant architecture',153,N'5.30'),
  (285,N'Availability requirements and redundant architecture',160,N'5.37'),
  (285,N'Availability requirements and redundant architecture',179,N'7.11'),
  (285,N'Availability requirements and redundant architecture',188,N'8.6'),
  (285,N'Availability requirements and redundant architecture',196,N'8.14'),
  (285,N'Availability requirements and redundant architecture',209,N'8.27'),
  (285,N'Availability requirements and redundant architecture',216,N'8.34'),
  (286,N'Activation procedures for redundant components',196,N'8.14'),
  (287,N'Security equivalence of redundant facilities',196,N'8.14'),
  (288,N'Redundancy implementation options',179,N'7.11'),
  (288,N'Redundancy implementation options',196,N'8.14'),
  (288,N'Redundancy implementation options',199,N'8.17'),
  (288,N'Redundancy implementation options',202,N'8.20'),
  (288,N'Redundancy implementation options',213,N'8.31'),
  (289,N'Failover testing',152,N'5.29'),
  (289,N'Failover testing',153,N'5.30'),
  (289,N'Failover testing',160,N'5.37'),
  (289,N'Failover testing',179,N'7.11'),
  (289,N'Failover testing',188,N'8.6'),
  (289,N'Failover testing',196,N'8.14'),
  (290,N'Logging policy and event content',138,N'5.15');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (290,N'Logging policy and event content',170,N'7.2'),
  (290,N'Logging policy and event content',172,N'7.4'),
  (290,N'Logging policy and event content',184,N'8.2'),
  (290,N'Logging policy and event content',185,N'8.3'),
  (290,N'Logging policy and event content',186,N'8.4'),
  (290,N'Logging policy and event content',187,N'8.5'),
  (290,N'Logging policy and event content',190,N'8.8'),
  (290,N'Logging policy and event content',197,N'8.15'),
  (290,N'Logging policy and event content',199,N'8.17'),
  (291,N'Events selected for logging',187,N'8.5'),
  (291,N'Events selected for logging',197,N'8.15'),
  (291,N'Events selected for logging',198,N'8.16'),
  (291,N'Events selected for logging',199,N'8.17'),
  (291,N'Events selected for logging',200,N'8.18'),
  (291,N'Events selected for logging',201,N'8.19'),
  (291,N'Events selected for logging',202,N'8.20'),
  (291,N'Events selected for logging',206,N'8.24'),
  (291,N'Events selected for logging',208,N'8.26'),
  (291,N'Events selected for logging',210,N'8.28'),
  (291,N'Events selected for logging',215,N'8.33'),
  (291,N'Events selected for logging',216,N'8.34'),
  (292,N'Protection and retention of logs',184,N'8.2'),
  (292,N'Protection and retention of logs',197,N'8.15'),
  (292,N'Protection and retention of logs',200,N'8.18'),
  (292,N'Protection and retention of logs',201,N'8.19'),
  (292,N'Protection and retention of logs',206,N'8.24'),
  (292,N'Protection and retention of logs',213,N'8.31'),
  (292,N'Protection and retention of logs',215,N'8.33'),
  (292,N'Protection and retention of logs',216,N'8.34'),
  (293,N'Privacy and disclosure of log content',197,N'8.15'),
  (294,N'Log analysis',197,N'8.15'),
  (294,N'Log analysis',198,N'8.16'),
  (294,N'Log analysis',202,N'8.20'),
  (294,N'Log analysis',210,N'8.28'),
  (295,N'Supporting monitoring activities and correlation',197,N'8.15'),
  (295,N'Supporting monitoring activities and correlation',198,N'8.16'),
  (295,N'Supporting monitoring activities and correlation',199,N'8.17'),
  (295,N'Supporting monitoring activities and correlation',205,N'8.23'),
  (296,N'Log management tooling and cloud responsibilities',138,N'5.15'),
  (296,N'Log management tooling and cloud responsibilities',170,N'7.2'),
  (296,N'Log management tooling and cloud responsibilities',172,N'7.4'),
  (296,N'Log management tooling and cloud responsibilities',184,N'8.2'),
  (296,N'Log management tooling and cloud responsibilities',185,N'8.3'),
  (296,N'Log management tooling and cloud responsibilities',186,N'8.4'),
  (296,N'Log management tooling and cloud responsibilities',187,N'8.5'),
  (296,N'Log management tooling and cloud responsibilities',190,N'8.8'),
  (296,N'Log management tooling and cloud responsibilities',197,N'8.15'),
  (296,N'Log management tooling and cloud responsibilities',198,N'8.16'),
  (297,N'Monitoring scope and inclusions',128,N'5.5'),
  (297,N'Monitoring scope and inclusions',148,N'5.25'),
  (297,N'Monitoring scope and inclusions',160,N'5.37'),
  (297,N'Monitoring scope and inclusions',178,N'7.10'),
  (297,N'Monitoring scope and inclusions',183,N'8.1'),
  (297,N'Monitoring scope and inclusions',184,N'8.2'),
  (297,N'Monitoring scope and inclusions',185,N'8.3'),
  (297,N'Monitoring scope and inclusions',186,N'8.4'),
  (297,N'Monitoring scope and inclusions',187,N'8.5'),
  (297,N'Monitoring scope and inclusions',188,N'8.6'),
  (297,N'Monitoring scope and inclusions',190,N'8.8'),
  (297,N'Monitoring scope and inclusions',191,N'8.9');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (297,N'Monitoring scope and inclusions',194,N'8.12'),
  (297,N'Monitoring scope and inclusions',195,N'8.13'),
  (297,N'Monitoring scope and inclusions',196,N'8.14'),
  (297,N'Monitoring scope and inclusions',197,N'8.15'),
  (297,N'Monitoring scope and inclusions',198,N'8.16'),
  (297,N'Monitoring scope and inclusions',202,N'8.20'),
  (297,N'Monitoring scope and inclusions',203,N'8.21'),
  (297,N'Monitoring scope and inclusions',208,N'8.26'),
  (298,N'Baseline of normal behaviour',198,N'8.16'),
  (298,N'Baseline of normal behaviour',203,N'8.21'),
  (299,N'Anomalous behaviour detection',198,N'8.16'),
  (299,N'Anomalous behaviour detection',202,N'8.20'),
  (299,N'Anomalous behaviour detection',205,N'8.23'),
  (300,N'Continuous monitoring tooling and capability',198,N'8.16'),
  (300,N'Continuous monitoring tooling and capability',211,N'8.29'),
  (301,N'Alerting, response and false positive handling',128,N'5.5'),
  (301,N'Alerting, response and false positive handling',148,N'5.25'),
  (301,N'Alerting, response and false positive handling',160,N'5.37'),
  (301,N'Alerting, response and false positive handling',178,N'7.10'),
  (301,N'Alerting, response and false positive handling',183,N'8.1'),
  (301,N'Alerting, response and false positive handling',184,N'8.2'),
  (301,N'Alerting, response and false positive handling',185,N'8.3'),
  (301,N'Alerting, response and false positive handling',186,N'8.4'),
  (301,N'Alerting, response and false positive handling',187,N'8.5'),
  (301,N'Alerting, response and false positive handling',188,N'8.6'),
  (301,N'Alerting, response and false positive handling',190,N'8.8'),
  (301,N'Alerting, response and false positive handling',191,N'8.9'),
  (301,N'Alerting, response and false positive handling',194,N'8.12'),
  (301,N'Alerting, response and false positive handling',195,N'8.13'),
  (301,N'Alerting, response and false positive handling',196,N'8.14'),
  (301,N'Alerting, response and false positive handling',197,N'8.15'),
  (301,N'Alerting, response and false positive handling',198,N'8.16'),
  (301,N'Alerting, response and false positive handling',203,N'8.21'),
  (301,N'Alerting, response and false positive handling',205,N'8.23'),
  (301,N'Alerting, response and false positive handling',211,N'8.29'),
  (302,N'Time requirements and standard reference time',184,N'8.2'),
  (302,N'Time requirements and standard reference time',191,N'8.9'),
  (302,N'Time requirements and standard reference time',197,N'8.15'),
  (302,N'Time requirements and standard reference time',199,N'8.17'),
  (303,N'Reference clock and synchronization protocols',191,N'8.9'),
  (303,N'Reference clock and synchronization protocols',197,N'8.15'),
  (303,N'Reference clock and synchronization protocols',199,N'8.17'),
  (304,N'Clock monitoring across cloud and on-premises services',184,N'8.2'),
  (304,N'Clock monitoring across cloud and on-premises services',191,N'8.9'),
  (304,N'Clock monitoring across cloud and on-premises services',197,N'8.15'),
  (304,N'Clock monitoring across cloud and on-premises services',199,N'8.17'),
  (305,N'Identification and reduction of privileged utility programs',160,N'5.37'),
  (305,N'Identification and reduction of privileged utility programs',191,N'8.9'),
  (305,N'Identification and reduction of privileged utility programs',197,N'8.15'),
  (305,N'Identification and reduction of privileged utility programs',200,N'8.18'),
  (305,N'Identification and reduction of privileged utility programs',213,N'8.31'),
  (305,N'Identification and reduction of privileged utility programs',216,N'8.34'),
  (306,N'Authorisation and control of utility program use',160,N'5.37'),
  (306,N'Authorisation and control of utility program use',200,N'8.18'),
  (306,N'Authorisation and control of utility program use',201,N'8.19'),
  (306,N'Authorisation and control of utility program use',216,N'8.34'),
  (307,N'Segregation of utility programs',200,N'8.18'),
  (307,N'Segregation of utility programs',202,N'8.20'),
  (308,N'Logging of utility program use',160,N'5.37'),
  (308,N'Logging of utility program use',191,N'8.9');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (308,N'Logging of utility program use',197,N'8.15'),
  (308,N'Logging of utility program use',200,N'8.18'),
  (309,N'Controlled installation and update of operational software',155,N'5.32'),
  (309,N'Controlled installation and update of operational software',178,N'7.10'),
  (309,N'Controlled installation and update of operational software',183,N'8.1'),
  (309,N'Controlled installation and update of operational software',189,N'8.7'),
  (309,N'Controlled installation and update of operational software',198,N'8.16'),
  (309,N'Controlled installation and update of operational software',200,N'8.18'),
  (309,N'Controlled installation and update of operational software',201,N'8.19'),
  (309,N'Controlled installation and update of operational software',210,N'8.28'),
  (309,N'Controlled installation and update of operational software',213,N'8.31'),
  (309,N'Controlled installation and update of operational software',214,N'8.32'),
  (310,N'Archiving of superseded software versions',201,N'8.19'),
  (311,N'Version currency and supportability',201,N'8.19'),
  (311,N'Version currency and supportability',202,N'8.20'),
  (311,N'Version currency and supportability',210,N'8.28'),
  (311,N'Version currency and supportability',213,N'8.31'),
  (312,N'Control of externally supplied software components',201,N'8.19'),
  (312,N'Control of externally supplied software components',207,N'8.25'),
  (312,N'Control of externally supplied software components',210,N'8.28'),
  (313,N'Supplier involvement in software installation',201,N'8.19'),
  (314,N'Rules on software users may install',155,N'5.32'),
  (314,N'Rules on software users may install',178,N'7.10'),
  (314,N'Rules on software users may install',183,N'8.1'),
  (314,N'Rules on software users may install',189,N'8.7'),
  (314,N'Rules on software users may install',198,N'8.16'),
  (314,N'Rules on software users may install',200,N'8.18'),
  (314,N'Rules on software users may install',201,N'8.19'),
  (314,N'Rules on software users may install',207,N'8.25'),
  (315,N'Network management responsibilities and documentation',138,N'5.15'),
  (315,N'Network management responsibilities and documentation',167,N'6.7'),
  (315,N'Network management responsibilities and documentation',177,N'7.9'),
  (315,N'Network management responsibilities and documentation',179,N'7.11'),
  (315,N'Network management responsibilities and documentation',183,N'8.1'),
  (315,N'Network management responsibilities and documentation',187,N'8.5'),
  (315,N'Network management responsibilities and documentation',188,N'8.6'),
  (315,N'Network management responsibilities and documentation',189,N'8.7'),
  (315,N'Network management responsibilities and documentation',190,N'8.8'),
  (315,N'Network management responsibilities and documentation',194,N'8.12'),
  (315,N'Network management responsibilities and documentation',197,N'8.15'),
  (315,N'Network management responsibilities and documentation',198,N'8.16'),
  (315,N'Network management responsibilities and documentation',202,N'8.20'),
  (315,N'Network management responsibilities and documentation',204,N'8.22'),
  (315,N'Network management responsibilities and documentation',214,N'8.32'),
  (316,N'Protection of data in transit across networks',202,N'8.20'),
  (316,N'Protection of data in transit across networks',203,N'8.21'),
  (316,N'Protection of data in transit across networks',208,N'8.26'),
  (317,N'Control of connection to the network',202,N'8.20'),
  (317,N'Control of connection to the network',203,N'8.21'),
  (317,N'Control of connection to the network',204,N'8.22'),
  (317,N'Control of connection to the network',211,N'8.29'),
  (318,N'Network logging, monitoring and isolation under attack',202,N'8.20'),
  (319,N'Security of virtualized networks',188,N'8.6'),
  (319,N'Security of virtualized networks',197,N'8.15'),
  (319,N'Security of virtualized networks',202,N'8.20'),
  (319,N'Security of virtualized networks',204,N'8.22'),
  (319,N'Security of virtualized networks',209,N'8.27'),
  (319,N'Security of virtualized networks',211,N'8.29'),
  (319,N'Security of virtualized networks',213,N'8.31'),
  (320,N'Identification and implementation of network service security measures',183,N'8.1');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (320,N'Identification and implementation of network service security measures',199,N'8.17'),
  (320,N'Identification and implementation of network service security measures',202,N'8.20'),
  (320,N'Identification and implementation of network service security measures',203,N'8.21'),
  (321,N'Assurance over network service providers',203,N'8.21'),
  (321,N'Assurance over network service providers',212,N'8.30'),
  (322,N'Rules on the use of networks and network services',183,N'8.1'),
  (322,N'Rules on the use of networks and network services',199,N'8.17'),
  (322,N'Rules on the use of networks and network services',202,N'8.20'),
  (322,N'Rules on the use of networks and network services',203,N'8.21'),
  (323,N'Security features of network services',183,N'8.1'),
  (323,N'Security features of network services',203,N'8.21'),
  (324,N'Network domain definition and segregation',179,N'7.11'),
  (324,N'Network domain definition and segregation',185,N'8.3'),
  (324,N'Network domain definition and segregation',189,N'8.7'),
  (324,N'Network domain definition and segregation',200,N'8.18'),
  (324,N'Network domain definition and segregation',202,N'8.20'),
  (324,N'Network domain definition and segregation',204,N'8.22'),
  (324,N'Network domain definition and segregation',208,N'8.26'),
  (324,N'Network domain definition and segregation',209,N'8.27'),
  (324,N'Network domain definition and segregation',213,N'8.31'),
  (325,N'Domain perimeters and gateway control',204,N'8.22'),
  (325,N'Domain perimeters and gateway control',211,N'8.29'),
  (326,N'Segregation of wireless networks',204,N'8.22'),
  (327,N'Segregation of networks extending beyond the organisation',138,N'5.15'),
  (327,N'Segregation of networks extending beyond the organisation',167,N'6.7'),
  (327,N'Segregation of networks extending beyond the organisation',177,N'7.9'),
  (327,N'Segregation of networks extending beyond the organisation',179,N'7.11'),
  (327,N'Segregation of networks extending beyond the organisation',183,N'8.1'),
  (327,N'Segregation of networks extending beyond the organisation',185,N'8.3'),
  (327,N'Segregation of networks extending beyond the organisation',187,N'8.5'),
  (327,N'Segregation of networks extending beyond the organisation',189,N'8.7'),
  (327,N'Segregation of networks extending beyond the organisation',190,N'8.8'),
  (327,N'Segregation of networks extending beyond the organisation',200,N'8.18'),
  (327,N'Segregation of networks extending beyond the organisation',202,N'8.20'),
  (327,N'Segregation of networks extending beyond the organisation',204,N'8.22'),
  (328,N'Rules for safe and appropriate use of online resources',183,N'8.1'),
  (328,N'Rules for safe and appropriate use of online resources',189,N'8.7'),
  (328,N'Rules for safe and appropriate use of online resources',194,N'8.12'),
  (328,N'Rules for safe and appropriate use of online resources',198,N'8.16'),
  (328,N'Rules for safe and appropriate use of online resources',203,N'8.21'),
  (328,N'Rules for safe and appropriate use of online resources',205,N'8.23'),
  (329,N'Identification and blocking of website categories',183,N'8.1'),
  (329,N'Identification and blocking of website categories',189,N'8.7'),
  (329,N'Identification and blocking of website categories',205,N'8.23'),
  (330,N'Web filtering techniques',205,N'8.23'),
  (330,N'Web filtering techniques',206,N'8.24'),
  (331,N'Training on the use of online resources',205,N'8.23'),
  (332,N'Cryptography policy and approved algorithms',134,N'5.11'),
  (332,N'Cryptography policy and approved algorithms',137,N'5.14'),
  (332,N'Cryptography policy and approved algorithms',140,N'5.17'),
  (332,N'Cryptography policy and approved algorithms',142,N'5.19'),
  (332,N'Cryptography policy and approved algorithms',154,N'5.31'),
  (332,N'Cryptography policy and approved algorithms',156,N'5.33'),
  (332,N'Cryptography policy and approved algorithms',157,N'5.34'),
  (332,N'Cryptography policy and approved algorithms',178,N'7.10'),
  (332,N'Cryptography policy and approved algorithms',182,N'7.14'),
  (332,N'Cryptography policy and approved algorithms',183,N'8.1'),
  (332,N'Cryptography policy and approved algorithms',185,N'8.3'),
  (332,N'Cryptography policy and approved algorithms',186,N'8.4'),
  (332,N'Cryptography policy and approved algorithms',187,N'8.5');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (332,N'Cryptography policy and approved algorithms',189,N'8.7'),
  (332,N'Cryptography policy and approved algorithms',192,N'8.10'),
  (332,N'Cryptography policy and approved algorithms',193,N'8.11'),
  (332,N'Cryptography policy and approved algorithms',194,N'8.12'),
  (332,N'Cryptography policy and approved algorithms',195,N'8.13'),
  (332,N'Cryptography policy and approved algorithms',197,N'8.15'),
  (332,N'Cryptography policy and approved algorithms',202,N'8.20'),
  (332,N'Cryptography policy and approved algorithms',203,N'8.21'),
  (332,N'Cryptography policy and approved algorithms',205,N'8.23'),
  (332,N'Cryptography policy and approved algorithms',206,N'8.24'),
  (332,N'Cryptography policy and approved algorithms',208,N'8.26'),
  (332,N'Cryptography policy and approved algorithms',211,N'8.29'),
  (333,N'Legal and operational constraints on cryptography',206,N'8.24'),
  (333,N'Legal and operational constraints on cryptography',208,N'8.26'),
  (334,N'Key management system and processes',206,N'8.24'),
  (334,N'Key management system and processes',209,N'8.27'),
  (335,N'Protection of keys and key equipment',206,N'8.24'),
  (335,N'Protection of keys and key equipment',208,N'8.26'),
  (335,N'Protection of keys and key equipment',210,N'8.28'),
  (336,N'Cryptography applied to its security objective',134,N'5.11'),
  (336,N'Cryptography applied to its security objective',137,N'5.14'),
  (336,N'Cryptography applied to its security objective',140,N'5.17'),
  (336,N'Cryptography applied to its security objective',142,N'5.19'),
  (336,N'Cryptography applied to its security objective',154,N'5.31'),
  (336,N'Cryptography applied to its security objective',156,N'5.33'),
  (336,N'Cryptography applied to its security objective',157,N'5.34'),
  (336,N'Cryptography applied to its security objective',178,N'7.10'),
  (336,N'Cryptography applied to its security objective',182,N'7.14'),
  (336,N'Cryptography applied to its security objective',183,N'8.1'),
  (336,N'Cryptography applied to its security objective',185,N'8.3'),
  (336,N'Cryptography applied to its security objective',186,N'8.4'),
  (336,N'Cryptography applied to its security objective',187,N'8.5'),
  (336,N'Cryptography applied to its security objective',189,N'8.7'),
  (336,N'Cryptography applied to its security objective',192,N'8.10'),
  (336,N'Cryptography applied to its security objective',193,N'8.11'),
  (336,N'Cryptography applied to its security objective',194,N'8.12'),
  (336,N'Cryptography applied to its security objective',195,N'8.13'),
  (336,N'Cryptography applied to its security objective',197,N'8.15'),
  (336,N'Cryptography applied to its security objective',202,N'8.20'),
  (336,N'Cryptography applied to its security objective',203,N'8.21'),
  (336,N'Cryptography applied to its security objective',205,N'8.23'),
  (336,N'Cryptography applied to its security objective',206,N'8.24'),
  (336,N'Cryptography applied to its security objective',208,N'8.26'),
  (336,N'Cryptography applied to its security objective',209,N'8.27'),
  (337,N'Secure development rules',186,N'8.4'),
  (337,N'Secure development rules',196,N'8.14'),
  (337,N'Secure development rules',198,N'8.16'),
  (337,N'Secure development rules',207,N'8.25'),
  (337,N'Secure development rules',208,N'8.26'),
  (337,N'Secure development rules',209,N'8.27'),
  (337,N'Secure development rules',210,N'8.28'),
  (337,N'Secure development rules',211,N'8.29'),
  (337,N'Secure development rules',212,N'8.30'),
  (337,N'Secure development rules',214,N'8.32'),
  (338,N'Application of the rules across all development activity',207,N'8.25'),
  (339,N'Assurance over outsourced development',186,N'8.4'),
  (339,N'Assurance over outsourced development',196,N'8.14'),
  (339,N'Assurance over outsourced development',198,N'8.16'),
  (339,N'Assurance over outsourced development',207,N'8.25'),
  (339,N'Assurance over outsourced development',209,N'8.27');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (339,N'Assurance over outsourced development',210,N'8.28'),
  (339,N'Assurance over outsourced development',211,N'8.29'),
  (339,N'Assurance over outsourced development',212,N'8.30'),
  (340,N'Identification and specification of application security requirements',131,N'5.8'),
  (340,N'Identification and specification of application security requirements',138,N'5.15'),
  (340,N'Identification and specification of application security requirements',187,N'8.5'),
  (340,N'Identification and specification of application security requirements',208,N'8.26'),
  (340,N'Identification and specification of application security requirements',209,N'8.27'),
  (340,N'Identification and specification of application security requirements',210,N'8.28'),
  (340,N'Identification and specification of application security requirements',211,N'8.29'),
  (341,N'Security requirements for transactional services',208,N'8.26'),
  (342,N'Security requirements for electronic ordering and payment applications',208,N'8.26'),
  (343,N'Approval of application security requirements',131,N'5.8'),
  (343,N'Approval of application security requirements',138,N'5.15'),
  (343,N'Approval of application security requirements',187,N'8.5'),
  (343,N'Approval of application security requirements',208,N'8.26'),
  (344,N'Security engineering principles established and documented',207,N'8.25'),
  (344,N'Security engineering principles established and documented',209,N'8.27'),
  (344,N'Security engineering principles established and documented',210,N'8.28'),
  (345,N'Analysis and context within the engineering principles',209,N'8.27'),
  (346,N'Secure engineering in practice',209,N'8.27'),
  (346,N'Secure engineering in practice',210,N'8.28'),
  (347,N'Zero trust principles',209,N'8.27'),
  (348,N'Engineering principles in outsourced development and their review',209,N'8.27'),
  (349,N'Resilience, segregation and tamper resistance techniques',207,N'8.25'),
  (349,N'Resilience, segregation and tamper resistance techniques',209,N'8.27'),
  (349,N'Resilience, segregation and tamper resistance techniques',210,N'8.28'),
  (349,N'Resilience, segregation and tamper resistance techniques',211,N'8.29'),
  (349,N'Resilience, segregation and tamper resistance techniques',213,N'8.31'),
  (350,N'Secure coding governance and baseline',155,N'5.32'),
  (350,N'Secure coding governance and baseline',190,N'8.8'),
  (350,N'Secure coding governance and baseline',198,N'8.16'),
  (350,N'Secure coding governance and baseline',201,N'8.19'),
  (350,N'Secure coding governance and baseline',207,N'8.25'),
  (350,N'Secure coding governance and baseline',208,N'8.26'),
  (350,N'Secure coding governance and baseline',209,N'8.27'),
  (350,N'Secure coding governance and baseline',210,N'8.28'),
  (350,N'Secure coding governance and baseline',212,N'8.30'),
  (351,N'Planning and prerequisites before coding',210,N'8.28'),
  (351,N'Planning and prerequisites before coding',212,N'8.30'),
  (352,N'Practices during coding',210,N'8.28'),
  (352,N'Practices during coding',211,N'8.29'),
  (353,N'Evaluation before software is made operational',210,N'8.28'),
  (354,N'Review and maintenance after code is operational',210,N'8.28'),
  (354,N'Review and maintenance after code is operational',216,N'8.34'),
  (355,N'Use of external tools and libraries',210,N'8.28'),
  (356,N'Modification of software packages',210,N'8.28'),
  (357,N'Protection of security-relevant and interpreted code',155,N'5.32'),
  (357,N'Protection of security-relevant and interpreted code',190,N'8.8'),
  (357,N'Protection of security-relevant and interpreted code',198,N'8.16'),
  (357,N'Protection of security-relevant and interpreted code',201,N'8.19'),
  (357,N'Protection of security-relevant and interpreted code',207,N'8.25'),
  (357,N'Protection of security-relevant and interpreted code',208,N'8.26'),
  (357,N'Protection of security-relevant and interpreted code',209,N'8.27'),
  (357,N'Protection of security-relevant and interpreted code',210,N'8.28'),
  (358,N'Security testing within development',131,N'5.8'),
  (358,N'Security testing within development',144,N'5.21'),
  (358,N'Security testing within development',188,N'8.6'),
  (358,N'Security testing within development',190,N'8.8'),
  (358,N'Security testing within development',196,N'8.14');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (358,N'Security testing within development',201,N'8.19'),
  (358,N'Security testing within development',207,N'8.25'),
  (358,N'Security testing within development',208,N'8.26'),
  (358,N'Security testing within development',210,N'8.28'),
  (358,N'Security testing within development',211,N'8.29'),
  (358,N'Security testing within development',213,N'8.31'),
  (358,N'Security testing within development',214,N'8.32'),
  (359,N'Test planning and proportionality',211,N'8.29'),
  (359,N'Test planning and proportionality',213,N'8.31'),
  (359,N'Test planning and proportionality',215,N'8.33'),
  (360,N'Automated testing tools and remediation verification',211,N'8.29'),
  (360,N'Automated testing tools and remediation verification',212,N'8.30'),
  (361,N'Independent acceptance testing for in-house development',211,N'8.29'),
  (361,N'Independent acceptance testing for in-house development',212,N'8.30'),
  (361,N'Independent acceptance testing for in-house development',214,N'8.32'),
  (361,N'Independent acceptance testing for in-house development',215,N'8.33'),
  (362,N'Evaluation of outsourced development and purchased components',211,N'8.29'),
  (363,N'Test environments and meta-testing',131,N'5.8'),
  (363,N'Test environments and meta-testing',144,N'5.21'),
  (363,N'Test environments and meta-testing',188,N'8.6'),
  (363,N'Test environments and meta-testing',190,N'8.8'),
  (363,N'Test environments and meta-testing',196,N'8.14'),
  (363,N'Test environments and meta-testing',201,N'8.19'),
  (363,N'Test environments and meta-testing',207,N'8.25'),
  (363,N'Test environments and meta-testing',208,N'8.26'),
  (363,N'Test environments and meta-testing',210,N'8.28'),
  (363,N'Test environments and meta-testing',211,N'8.29'),
  (363,N'Test environments and meta-testing',213,N'8.31'),
  (363,N'Test environments and meta-testing',214,N'8.32'),
  (363,N'Test environments and meta-testing',215,N'8.33'),
  (364,N'Direction, monitoring and review of outsourced development',207,N'8.25'),
  (364,N'Direction, monitoring and review of outsourced development',209,N'8.27'),
  (364,N'Direction, monitoring and review of outsourced development',210,N'8.28'),
  (364,N'Direction, monitoring and review of outsourced development',211,N'8.29'),
  (364,N'Direction, monitoring and review of outsourced development',212,N'8.30'),
  (365,N'Contractual and ownership position for outsourced development',212,N'8.30'),
  (366,N'Threat model and development environment requirements provided to the developer',212,N'8.30'),
  (367,N'Evidence and acceptance of outsourced deliverables',207,N'8.25'),
  (367,N'Evidence and acceptance of outsourced deliverables',209,N'8.27'),
  (367,N'Evidence and acceptance of outsourced deliverables',210,N'8.28'),
  (367,N'Evidence and acceptance of outsourced deliverables',211,N'8.29'),
  (367,N'Evidence and acceptance of outsourced deliverables',212,N'8.30'),
  (368,N'Separation of environments and deployment rules',186,N'8.4'),
  (368,N'Separation of environments and deployment rules',190,N'8.8'),
  (368,N'Separation of environments and deployment rules',201,N'8.19'),
  (368,N'Separation of environments and deployment rules',207,N'8.25'),
  (368,N'Separation of environments and deployment rules',210,N'8.28'),
  (368,N'Separation of environments and deployment rules',211,N'8.29'),
  (368,N'Separation of environments and deployment rules',212,N'8.30'),
  (368,N'Separation of environments and deployment rules',213,N'8.31'),
  (368,N'Separation of environments and deployment rules',214,N'8.32'),
  (369,N'Testing outside production and removal of development tools',213,N'8.31'),
  (370,N'Protection of development and testing environments',213,N'8.31'),
  (370,N'Protection of development and testing environments',215,N'8.33'),
  (371,N'Segregation between development and production change',213,N'8.31'),
  (372,N'Sensitive information and blurred or specialised environments',186,N'8.4'),
  (372,N'Sensitive information and blurred or specialised environments',190,N'8.8'),
  (372,N'Sensitive information and blurred or specialised environments',201,N'8.19'),
  (372,N'Sensitive information and blurred or specialised environments',207,N'8.25'),
  (372,N'Sensitive information and blurred or specialised environments',210,N'8.28');
INSERT #prac_stmt
  (seq,practice_name,sheet_statement_id,control_reference) VALUES
  (372,N'Sensitive information and blurred or specialised environments',211,N'8.29'),
  (372,N'Sensitive information and blurred or specialised environments',212,N'8.30'),
  (372,N'Sensitive information and blurred or specialised environments',213,N'8.31'),
  (372,N'Sensitive information and blurred or specialised environments',214,N'8.32'),
  (372,N'Sensitive information and blurred or specialised environments',215,N'8.33'),
  (373,N'Change management rules and documented procedures',160,N'5.37'),
  (373,N'Change management rules and documented procedures',168,N'6.8'),
  (373,N'Change management rules and documented procedures',184,N'8.2'),
  (373,N'Change management rules and documented procedures',186,N'8.4'),
  (373,N'Change management rules and documented procedures',189,N'8.7'),
  (373,N'Change management rules and documented procedures',190,N'8.8'),
  (373,N'Change management rules and documented procedures',191,N'8.9'),
  (373,N'Change management rules and documented procedures',200,N'8.18'),
  (373,N'Change management rules and documented procedures',201,N'8.19'),
  (373,N'Change management rules and documented procedures',207,N'8.25'),
  (373,N'Change management rules and documented procedures',211,N'8.29'),
  (373,N'Change management rules and documented procedures',213,N'8.31'),
  (373,N'Change management rules and documented procedures',214,N'8.32'),
  (373,N'Change management rules and documented procedures',216,N'8.34'),
  (374,N'Planning, authorisation and communication of changes',214,N'8.32'),
  (374,N'Planning, authorisation and communication of changes',216,N'8.34'),
  (375,N'Testing, implementation and fall-back',214,N'8.32'),
  (376,N'Change records and consequential documentation',214,N'8.32'),
  (377,N'Scope of change control across the production environment',160,N'5.37'),
  (377,N'Scope of change control across the production environment',168,N'6.8'),
  (377,N'Scope of change control across the production environment',184,N'8.2'),
  (377,N'Scope of change control across the production environment',186,N'8.4'),
  (377,N'Scope of change control across the production environment',189,N'8.7'),
  (377,N'Scope of change control across the production environment',190,N'8.8'),
  (377,N'Scope of change control across the production environment',191,N'8.9'),
  (377,N'Scope of change control across the production environment',200,N'8.18'),
  (377,N'Scope of change control across the production environment',201,N'8.19'),
  (377,N'Scope of change control across the production environment',207,N'8.25'),
  (377,N'Scope of change control across the production environment',211,N'8.29'),
  (377,N'Scope of change control across the production environment',213,N'8.31'),
  (377,N'Scope of change control across the production environment',214,N'8.32'),
  (378,N'Selection of test information',157,N'5.34'),
  (378,N'Selection of test information',186,N'8.4'),
  (378,N'Selection of test information',211,N'8.29'),
  (378,N'Selection of test information',213,N'8.31'),
  (378,N'Selection of test information',214,N'8.32'),
  (378,N'Selection of test information',215,N'8.33'),
  (379,N'Controls over copies of operational information used for testing',215,N'8.33'),
  (379,N'Controls over copies of operational information used for testing',216,N'8.34'),
  (380,N'Secure storage and restricted use of test information',157,N'5.34'),
  (380,N'Secure storage and restricted use of test information',186,N'8.4'),
  (380,N'Secure storage and restricted use of test information',211,N'8.29'),
  (380,N'Secure storage and restricted use of test information',213,N'8.31'),
  (380,N'Secure storage and restricted use of test information',214,N'8.32'),
  (380,N'Secure storage and restricted use of test information',215,N'8.33'),
  (381,N'Planning and agreement of audit and assurance activity',216,N'8.34'),
  (382,N'Read-only access and controlled handling of extracted files',216,N'8.34'),
  (383,N'Security of the devices used for audit access and logging of that access',216,N'8.34'),
  (384,N'Audit testing on development and test systems',216,N'8.34');

-- ---------------------------------------------------------------
-- Validation
-- ---------------------------------------------------------------
-- 1. Practice Name is the natural key for the skip test and for 066.
IF EXISTS(SELECT 1 FROM #prac GROUP BY practice_name HAVING COUNT(*) > 1)
BEGIN
  SET @missing = STUFF((SELECT DISTINCT N', ' + practice_name FROM #prac
                        GROUP BY practice_name HAVING COUNT(*) > 1
                        FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'Duplicate Practice Name(s) in the sheet: ', @missing,
                      N'. Practice Name is the natural key for this load and for 066.');
  THROW 50705, @error, 1;
END

-- 2. Every link must belong to a staged Practice.
IF EXISTS(SELECT 1 FROM #prac_stmt s WHERE NOT EXISTS(SELECT 1 FROM #prac p WHERE p.seq = s.seq))
BEGIN
  SET @error = N'A Practice -> Statement link refers to a row not in #prac. Regenerate the script.';
  THROW 50706, @error, 1;
END

-- 3. Settle the TARGET RELEASE first, then match references inside it.
--
-- This order matters and the first cut of this script got it wrong. The
-- same 93 control references exist twice: 052 loaded them into 2022v1 and
-- 064 into 2022v2. Matching on statement_reference alone therefore finds
-- both releases and cannot be disambiguated after the fact -- the script
-- correctly refused to guess, but gave no way to say which was meant.
--
-- Two ways to settle it, in order:
--   @target_release_version set  -> that release, by version_no. Explicit
--                                   and independent of the sheet's ids.
--   left NULL                    -> derived from the sheet's
--                                   framework_statement_id values, which
--                                   ARE unique per database and so name
--                                   exactly one release even when the
--                                   references do not.
--
-- Either way, every reference match below is scoped to @release_id, so
-- 2022v1's copy of '5.1' is out of reach.
IF @target_release_version IS NOT NULL
BEGIN
  SELECT @release_id = r.release_id, @version_no = r.version_no
  FROM GRAC_New.release r
  WHERE r.version_no = @target_release_version;

  IF @release_id IS NULL
  BEGIN
    SET @missing = STUFF((SELECT N', ' + r.version_no FROM GRAC_New.release r
                          ORDER BY r.version_no FOR XML PATH('')), 1, 2, N'');
    SET @error = CONCAT(N'@target_release_version = ''', @target_release_version,
                        N''' does not match any release. Available: ', @missing, N'.');
    THROW 50707, @error, 1;
  END
END
ELSE
BEGIN
  -- Derive it from the ids. They are IDENTITY values, so each names one
  -- row and therefore one release -- even in id mode this is only used to
  -- pick the release, not to pick the statements.
  SELECT @release_count = COUNT(DISTINCT fs.release_id), @release_id = MIN(fs.release_id)
  FROM #prac_stmt s
  JOIN GRAC_New.framework_statement fs ON fs.framework_statement_id = s.sheet_statement_id;

  IF @release_count IS NULL OR @release_count = 0
  BEGIN
    SET @error = N'No release could be derived: none of the sheet''s framework_statement_id values exist here. Set @target_release_version explicitly, or run 064 first.';
    THROW 50708, @error, 1;
  END
  IF @release_count > 1
  BEGIN
    SET @error = CONCAT(N'The sheet''s framework_statement_id values span ', @release_count,
                        N' releases. Set @target_release_version to name the one you mean.');
    THROW 50713, @error, 1;
  END

  SELECT @version_no = r.version_no FROM GRAC_New.release r WHERE r.release_id = @release_id;
END

-- 3a. Every control reference must exist in that release.
IF EXISTS(SELECT 1 FROM #prac_stmt s
          WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement fs
                           WHERE fs.release_id = @release_id
                             AND fs.statement_reference = s.control_reference))
BEGIN
  SET @missing = STUFF((SELECT DISTINCT N', ' + s.control_reference FROM #prac_stmt s
                        WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement fs
                                         WHERE fs.release_id = @release_id
                                           AND fs.statement_reference = s.control_reference)
                        FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'Control reference(s) not found in release ', @version_no, N': ', @missing,
                      N'. Run 064 first.');
  -- THROW, not RAISERROR: it reaches the CATCH below, which rolls the
  -- transaction back. RAISERROR would leave it open.
  THROW 50709, @error, 1;
END

-- 3b. Do the sheet's two columns still agree with the database? In
--     reference mode this is a REPORT -- the reference is what is being
--     trusted, and a stale id column is expected on a database whose
--     identities differ. In id mode the ids are the key, so the same
--     disagreement is fatal.
SELECT @mismatch = COUNT(*)
FROM #prac_stmt s
JOIN GRAC_New.framework_statement fs
  ON fs.release_id = @release_id AND fs.statement_reference = s.control_reference
WHERE fs.framework_statement_id <> s.sheet_statement_id;

IF @mismatch > 0 AND @resolve_by = N'id'
BEGIN
  SET @missing = STUFF((
    SELECT DISTINCT TOP 20 N', ' + s.control_reference
                  + N' (sheet id ' + CAST(s.sheet_statement_id AS NVARCHAR(20))
                  + N', database id ' + CAST(fs.framework_statement_id AS NVARCHAR(20)) + N')'
    FROM #prac_stmt s
    JOIN GRAC_New.framework_statement fs
      ON fs.release_id = @release_id AND fs.statement_reference = s.control_reference
    WHERE fs.framework_statement_id <> s.sheet_statement_id
    FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(@mismatch, N' link(s) disagree between framework_statement_id and the control reference, e.g. ',
                      @missing, N'. The sheet was exported from a different database. Use the default @resolve_by = ''reference''.');
  THROW 50710, @error, 1;
END

-- ---------------------------------------------------------------
-- Practice Code
--
-- Continue from the highest PR-### in use. UPDLOCK + HOLDLOCK so a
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
  WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.requirement r WHERE r.requirement_name = p.practice_name)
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
-- a duplicate code would stay invisible until someone hit the unique index
-- from a screen days later.
IF EXISTS(SELECT 1 FROM GRAC_New.requirement GROUP BY requirement_code HAVING COUNT(*) > 1)
BEGIN
  SET @error = N'Duplicate requirement_code after insert. Rolled back.';
  THROW 50711, @error, 1;
END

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
-- the Practice was inserted now or already existed. That is what makes a
-- rerun repair a partially loaded catalogue.
-- ---------------------------------------------------------------
INSERT GRAC_New.framework_statement_requirement_map
  (framework_statement_id, requirement_id, status, entered_by)
SELECT DISTINCT fs.framework_statement_id, r.requirement_id, N'Active', @by
FROM #prac_stmt s
JOIN GRAC_New.requirement r ON r.requirement_name = s.practice_name
JOIN GRAC_New.framework_statement fs
  ON fs.release_id = @release_id
 AND ((@resolve_by = N'reference' AND fs.statement_reference = s.control_reference)
   OR (@resolve_by = N'id'        AND fs.framework_statement_id = s.sheet_statement_id))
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
JOIN GRAC_New.framework_statement fs ON fs.framework_statement_id = m.framework_statement_id
JOIN #prac_stmt s ON s.practice_name = r.requirement_name
                 AND s.control_reference = fs.statement_reference
WHERE m.status <> N'Active' AND fs.release_id = @release_id;

-- ---------------------------------------------------------------
-- Audit trail
--
-- One Add event per newly inserted Practice. The reviewer note rides in
-- the event remarks: GRAC_New.requirement has no remarks column, and the
-- note is too important to leave only in a console report that scrolls
-- away.
-- ---------------------------------------------------------------
INSERT GRAC_New.audit_trace_event
  (entity_type, entity_id, action_type, table_name, record_reference, remarks, status, entered_by)
SELECT N'requirements', n.requirement_id, N'Add', N'requirement',
       CONCAT(n.requirement_code, N' - ', n.requirement_name),
       CONCAT(N'Bulk load: migration 065 (ISO/IEC 27002:2022), sheet code ',
              ISNULL(p.sheet_code, N'?'),
              CASE WHEN NULLIF(LTRIM(RTRIM(p.reviewer_note)), N'') IS NULL THEN N'.'
                   ELSE CONCAT(N'. Reviewer note: ', p.reviewer_note) END),
       N'Active', @by
FROM @new n
JOIN #prac p ON p.practice_name = n.requirement_name;

COMMIT TRANSACTION;

-- ---------------------------------------------------------------
-- Report
-- ---------------------------------------------------------------
PRINT CONCAT(N'065 complete. Release ', ISNULL(@version_no, N'?'), N' (id ', @release_id,
             N'), resolved by ', @resolve_by, N'. Practices inserted: ', @inserted,
             N'; refreshed: ', @updated, N'; links created: ', @mapped,
             N'; id/reference disagreements: ', @mismatch, N'.');

IF @mismatch > 0
  PRINT N'  Note: the sheet''s framework_statement_id column is stale against this database. Harmless in reference mode -- the control reference was used.';

-- Practices the reviewer flagged for action. These loaded like any other;
-- work through them on screen. 'Remove' and 'merge with' in particular
-- mean the catalogue is not final as loaded.
SELECT Section = N'Reviewer action notes',
       Category = CASE WHEN p.reviewer_note LIKE N'%remove%'  THEN N'1 REMOVE'
                       WHEN p.reviewer_note LIKE N'%merge%'   THEN N'2 MERGE'
                       WHEN p.reviewer_note LIKE N'%rewrite%' OR p.reviewer_note LIKE N'%rerwite%'
                                                              THEN N'3 REWRITE'
                       ELSE N'4 informational' END,
       p.sheet_code, r.requirement_code, p.practice_name, p.reviewer_note
FROM #prac p
JOIN GRAC_New.requirement r ON r.requirement_name = p.practice_name
WHERE NULLIF(LTRIM(RTRIM(p.reviewer_note)), N'') IS NOT NULL
ORDER BY Category, p.sheet_code;

SELECT Section = N'Links per control', fs.statement_reference, fs.statement_title,
       practices = COUNT(DISTINCT m.requirement_id)
FROM #prac_stmt s
JOIN GRAC_New.framework_statement fs
  ON fs.release_id = @release_id AND fs.statement_reference = s.control_reference
JOIN GRAC_New.requirement r ON r.requirement_name = s.practice_name
JOIN GRAC_New.framework_statement_requirement_map m
  ON m.framework_statement_id = fs.framework_statement_id
 AND m.requirement_id = r.requirement_id AND m.status = N'Active'
GROUP BY fs.statement_reference, fs.statement_title
ORDER BY fs.statement_reference;

-- Expected empty: a practice that loaded but reaches no statement is
-- invisible from the framework tree and no screen makes that obvious.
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
  PRINT N'065 FAILED and was rolled back. Nothing was written.';
  THROW;
END CATCH
GO
