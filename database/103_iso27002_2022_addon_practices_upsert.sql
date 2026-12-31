/* =====================================================================
   103_iso27002_2022_addon_practices_upsert.sql

   Loads Add_on_practices_only.xlsx (2026-12-23) into the ISO/IEC
   27002:2022 repository, on top of the v1.6 load (101):

     Practices         15  (PR-142 .. PR-156, the topic policies: HR
                           Security, Compliance and Legal, Internal Audit,
                           IT Asset, Password, Physical and Environmental,
                           Network, Configuration, Vulnerability, Patch,
                           Malware, Change, Incident, Threat Intelligence,
                           Business Continuity and ICT Readiness)
     Control Mappings  53  -> framework_statement_requirement_map
                           (15 Primary + 38 Additional, over 51 controls)
     Obligations       15  all State -> requirement_obligation + state rule
     Evidence          15  -> requirement_obligation_evidence
     Each obligation -> its Control / Clause No statement and the
     practice / release / statement cell (as 101).

   CONTROLS ARE NOT CHANGED
   ------------------------
   The Controls sheet is used only to find the statements (Section node
   + Control No).  The 51 controls must already be loaded and Active --
   their text equals v1.6 -- otherwise the script stops and lists them.
   No statement is inserted or updated.

   MATCHING (same as 101)
   ----------------------
   Practice by Practice Code OR Practice Name (a code and a name on two
   different records stops the load); Obligation by name; Evidence by
   obligation + evidence type.  Found -> updated, not found -> inserted
   (new practices keep the sheet code PR-142 .. PR-156 when free).
   Nothing outside this file's 15 practices / obligations is touched or
   deactivated; mappings / evidence of THESE records that the sheet does
   not list are only reported ('UNLISTED_IN_DB').

   Not loaded (no column): Ownership, Source Reference, Controls Answered,
   review / v1.2 Mapping / v1.0 / Sub No / Old Title / Merged Mapping.

   UNDO
   ----
   TAKE A DATABASE BACKUP FIRST.  @commit = 0 (default) writes everything
   inside a transaction, shows the report, and rolls back.
   entered_by / updated_by = 'seed-103-iso27002-addon'.
   UTF-8 with BOM.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO
IF OBJECT_ID('tempdb..#stmt')      IS NOT NULL DROP TABLE #stmt;
IF OBJECT_ID('tempdb..#prac')      IS NOT NULL DROP TABLE #prac;
IF OBJECT_ID('tempdb..#prac_ctrl') IS NOT NULL DROP TABLE #prac_ctrl;
IF OBJECT_ID('tempdb..#obl')       IS NOT NULL DROP TABLE #obl;
IF OBJECT_ID('tempdb..#evid')      IS NOT NULL DROP TABLE #evid;
GO

DECLARE @commit              BIT           = 0;      -- 0 = preview (rolled back), 1 = keep
DECLARE @release_id          BIGINT        = NULL;   -- NULL = the release whose node titles match the Section Names
DECLARE @seed_evidence       BIT           = 1;      -- 1 = create missing evidence types
DECLARE @seed_others_event   BIT           = 1;      -- 1 = create event domain / event 'Others' and use it
DECLARE @statement_type      NVARCHAR(100) = N'Control Statement';
DECLARE @by                  NVARCHAR(100) = N'seed-103-iso27002-addon';

DECLARE @type_state BIGINT, @type_exec BIGINT, @type_assur BIGINT, @type_event BIGINT, @type_constr BIGINT;
DECLARE @active_status_id BIGINT, @next_pr INT, @n INT;
DECLARE @log TABLE(ord INT IDENTITY, entity NVARCHAR(60), action NVARCHAR(30), item_key NVARCHAR(600), detail NVARCHAR(1000));

CREATE TABLE #stmt(seq INT PRIMARY KEY, section_name NVARCHAR(500) NOT NULL, control_no NVARCHAR(160) NOT NULL UNIQUE,
                   control_name NVARCHAR(500) NOT NULL, control_desc NVARCHAR(MAX) NOT NULL,
                   structure_node_id BIGINT NULL, framework_statement_id BIGINT NULL);
CREATE TABLE #prac(seq INT PRIMARY KEY, sheet_code NVARCHAR(100) NOT NULL UNIQUE, practice_name NVARCHAR(300) NOT NULL UNIQUE,
                   practice_statement NVARCHAR(MAX) NOT NULL, objective NVARCHAR(MAX), keywords NVARCHAR(MAX),
                   by_code BIGINT NULL, by_name BIGINT NULL, name_hits INT NULL, requirement_id BIGINT NULL, new_code NVARCHAR(100) NULL);
CREATE TABLE #prac_ctrl(practice_name NVARCHAR(300) NOT NULL, control_reference NVARCHAR(40) NOT NULL, mapping_role NVARCHAR(40),
                        PRIMARY KEY(practice_name, control_reference));
CREATE TABLE #obl(seq INT PRIMARY KEY, sheet_obligation_no NVARCHAR(40) NOT NULL UNIQUE, type_code NVARCHAR(40) NOT NULL,
                  practice_name NVARCHAR(300) NOT NULL, obligation_name NVARCHAR(500) NOT NULL UNIQUE, obligation_desc NVARCHAR(MAX),
                  keywords NVARCHAR(MAX), attribute NVARCHAR(250), operator NVARCHAR(30), state_value NVARCHAR(500), unit NVARCHAR(50),
                  tolerance NVARCHAR(500), action NVARCHAR(1000), exec_freq NVARCHAR(100), verification_method NVARCHAR(500),
                  assur_freq NVARCHAR(100), applies_to NVARCHAR(100), event_name NVARCHAR(200), response_action NVARCHAR(1000),
                  prohibited_condition NVARCHAR(1000), source_document NVARCHAR(200), control_reference NVARCHAR(40) NOT NULL,
                  supporting_section NVARCHAR(MAX), obligation_id BIGINT NULL, name_hits INT NULL, db_type_id BIGINT NULL,
                  type_id BIGINT NULL, requirement_id BIGINT NULL, event_type_id BIGINT NULL, exec_freq_id BIGINT NULL,
                  assur_freq_id BIGINT NULL, remarks NVARCHAR(MAX) NULL, detail_remarks NVARCHAR(MAX) NULL);
CREATE TABLE #evid(seq INT PRIMARY KEY, sheet_obligation_no NVARCHAR(40) NOT NULL, evidence_type_name NVARCHAR(160) NOT NULL,
                   evidence_cadence NVARCHAR(30) NOT NULL, cadence_freq NVARCHAR(100), evidence_details NVARCHAR(MAX),
                   sheet_evidence_nos NVARCHAR(200), sheet_rows INT NOT NULL, obligation_id BIGINT NULL, evidence_type_id INT NULL,
                   frequency_id BIGINT NULL, UNIQUE(sheet_obligation_no, evidence_type_name));

INSERT #stmt(seq, section_name, control_no, control_name, control_desc) VALUES
  (1,N'Organizational controls',N'5.7',N'Threat intelligence',N'Collect and analyse information about information security threats to produce threat intelligence, so the organisation understands the threats it faces and can take the right action.'),
  (2,N'Organizational controls',N'5.9',N'Inventory of information and other associated assets',N'Create and keep up to date an inventory of information and other assets, including who owns each one.'),
  (3,N'Organizational controls',N'5.11',N'Return of assets',N'Staff and other relevant parties must return all of the organisation''s assets they hold when their employment, contract or agreement changes or ends.'),
  (4,N'Organizational controls',N'5.17',N'Authentication information',N'Control how sign-in information such as passwords is given out and managed, and tell people how to handle it safely.'),
  (5,N'Organizational controls',N'5.24',N'Information security incident management planning and preparation',N'Plan and prepare for managing information security incidents by defining, setting up and communicating incident management processes, roles and responsibilities.'),
  (6,N'Organizational controls',N'5.25',N'Assessment and decision on information security events',N'Assess information security events and decide whether they should be treated as information security incidents.'),
  (7,N'Organizational controls',N'5.26',N'Response to information security incidents',N'Respond to information security incidents in line with the documented procedures.'),
  (8,N'Organizational controls',N'5.27',N'Learning from information security incidents',N'Use what is learned from information security incidents to strengthen and improve the information security controls.'),
  (9,N'Organizational controls',N'5.28',N'Collection of evidence',N'Set up and follow procedures for identifying, collecting, acquiring and preserving evidence related to information security events.'),
  (10,N'Organizational controls',N'5.29',N'Information security during disruption',N'Plan how to keep information security at a suitable level during disruption.'),
  (11,N'Organizational controls',N'5.30',N'ICT readiness for business continuity',N'Plan, put in place, maintain and test ICT readiness based on business continuity objectives and ICT continuity requirements.'),
  (12,N'Organizational controls',N'5.31',N'Legal, statutory, regulatory and contractual requirements',N'Identify, document and keep up to date the legal, statutory, regulatory and contractual requirements for information security and how the organisation meets them.'),
  (13,N'Organizational controls',N'5.32',N'Intellectual property rights',N'Put in place suitable procedures to protect intellectual property rights.'),
  (14,N'Organizational controls',N'5.35',N'Independent review of information security',N'Independently review the organisation''s approach to managing information security, and how it is put into practice, at planned intervals or when significant changes occur.'),
  (15,N'Organizational controls',N'5.36',N'Compliance with policies, rules and standards for information security',N'Review compliance with the organisation''s information security policy, topic-specific policies, rules and standards.'),
  (16,N'People controls',N'6.1',N'Screening',N'Carry out background checks on all candidates before they join and on an ongoing basis, in line with laws, regulations and ethics, and in proportion to business needs, the classification of information accessed and the risks.'),
  (17,N'People controls',N'6.2',N'Terms and conditions of employment',N'State the information security responsibilities of personnel and of the organisation in employment contracts.'),
  (18,N'People controls',N'6.3',N'Information security awareness, education and training',N'Give personnel and relevant interested parties suitable information security awareness, education and training, and keep them updated on security policies and procedures relevant to their job.'),
  (19,N'People controls',N'6.4',N'Disciplinary process',N'Set up and communicate a formal disciplinary process to act against personnel and other relevant interested parties who break the information security policy.'),
  (20,N'People controls',N'6.5',N'Responsibilities after termination or change of employment',N'Define, enforce and communicate the information security responsibilities and duties that stay valid after a person''s employment ends or changes.'),
  (21,N'People controls',N'6.6',N'Confidentiality or non-disclosure agreements',N'Identify, document, review and get signed confidentiality or non-disclosure agreements that reflect the organisation''s needs for protecting information, by personnel and other relevant interested parties.'),
  (22,N'People controls',N'6.8',N'Information security event reporting',N'Provide a way for personnel to report observed or suspected information security events quickly through the right channels.'),
  (23,N'Physical controls',N'7.1',N'Physical security perimeters',N'Define and use security perimeters to protect areas that contain information and other associated assets.'),
  (24,N'Physical controls',N'7.2',N'Physical entry',N'Protect secure areas with suitable entry controls and access points so that only authorised people get physical access.'),
  (25,N'Physical controls',N'7.3',N'Securing offices, rooms and facilities',N'Design and put in place physical security for offices, rooms and facilities.'),
  (26,N'Physical controls',N'7.4',N'Physical security monitoring',N'Monitor premises continuously to detect and deter unauthorised physical access.'),
  (27,N'Physical controls',N'7.5',N'Protecting against physical and environmental threats',N'Design and put in place protection against physical and environmental threats, such as natural disasters and other deliberate or accidental physical threats to infrastructure.'),
  (28,N'Physical controls',N'7.6',N'Working in secure areas',N'Design and put in place security measures for working in secure areas.'),
  (29,N'Physical controls',N'7.7',N'Clear desk and clear screen',N'Define and enforce clear desk rules for papers and removable storage media and clear screen rules for information processing facilities.'),
  (30,N'Physical controls',N'7.8',N'Equipment siting and protection',N'Site equipment securely and protect it.'),
  (31,N'Physical controls',N'7.9',N'Security of assets off-premises',N'Protect assets used or kept outside the organisation''s premises.'),
  (32,N'Physical controls',N'7.10',N'Storage media',N'Manage storage media through acquisition, use, transport and disposal in line with the classification scheme and handling requirements.'),
  (33,N'Physical controls',N'7.11',N'Supporting utilities',N'Protect information processing facilities from power failures and other disruptions caused by failures in supporting utilities.'),
  (34,N'Physical controls',N'7.12',N'Cabling security',N'Protect cables carrying power, data or supporting information services from interception, interference or damage.'),
  (35,N'Physical controls',N'7.13',N'Equipment maintenance',N'Maintain equipment correctly to keep information available, accurate and confidential.'),
  (36,N'Physical controls',N'7.14',N'Secure disposal or re-use of equipment',N'Check equipment containing storage media so that sensitive data and licensed software are removed or securely overwritten before disposal or re-use.'),
  (37,N'Technological controls',N'8.5',N'Secure authentication',N'Use secure authentication technologies and procedures based on information access restrictions and the access control policy.'),
  (38,N'Technological controls',N'8.6',N'Capacity management',N'Monitor the use of resources and adjust it in line with current and expected capacity requirements.'),
  (39,N'Technological controls',N'8.7',N'Protection against malware',N'Put protection against malware in place, supported by suitable user awareness.'),
  (40,N'Technological controls',N'8.8',N'Management of technical vulnerabilities',N'Obtain information about technical vulnerabilities of information systems in use, evaluate the organisation''s exposure to them, and take suitable action.'),
  (41,N'Technological controls',N'8.9',N'Configuration management',N'Establish, document, implement, monitor and review configurations, including security configurations, of hardware, software, services and networks.'),
  (42,N'Technological controls',N'8.14',N'Redundancy of information processing facilities',N'Build enough redundancy into information processing facilities to meet availability requirements.'),
  (43,N'Technological controls',N'8.15',N'Logging',N'Produce, store, protect and analyse logs that record activities, exceptions, faults and other relevant events.'),
  (44,N'Technological controls',N'8.16',N'Monitoring activities',N'Monitor networks, systems and applications for unusual behaviour and take suitable action to evaluate possible information security incidents.'),
  (45,N'Technological controls',N'8.17',N'Clock synchronization',N'Synchronise the clocks of information processing systems used by the organisation to approved time sources.'),
  (46,N'Technological controls',N'8.20',N'Networks security',N'Secure, manage and control networks and network devices to protect information in systems and applications.'),
  (47,N'Technological controls',N'8.21',N'Security of network services',N'Identify, put in place and monitor the security mechanisms, service levels and service requirements of network services.'),
  (48,N'Technological controls',N'8.22',N'Segregation of networks',N'Segregate groups of information services, users and information systems in the organisation''s networks.'),
  (49,N'Technological controls',N'8.23',N'Web filtering',N'Manage access to external websites to reduce exposure to malicious content.'),
  (50,N'Technological controls',N'8.32',N'Change management',N'Make changes to information processing facilities and information systems subject to change management procedures.'),
  (51,N'Technological controls',N'8.34',N'Protection of information systems during audit testing',N'Plan and agree audit tests and other assurance activities on operational systems between the tester and appropriate management.');
INSERT #prac(seq, sheet_code, practice_name, practice_statement, objective, keywords) VALUES
  (1,N'PR-142',N'Human Resources Security Policy',N'Set, approve and keep up to date the organisation''s human resources security policy. The policy states how people are screened before they join, how security roles and duties are written into job descriptions and terms of employment, the awareness and training people must receive, the disciplinary process for security breaches, the duties that continue after a person leaves or changes role, how their access and assets are taken back, and when confidentiality or non-disclosure agreements are needed.',N'Give the organisation clear, approved rules for managing information security before, during and after a person''s employment.',N'HR security policy, screening, terms of employment, security training, disciplinary process, leavers, NDA'),
  (2,N'PR-143',N'Compliance and Legal Requirements Policy',N'Set, approve and keep up to date the organisation''s compliance and legal requirements policy. The policy states how laws, regulations and contract terms that affect information security are found, recorded and given owners, how intellectual property rights are respected, how independent reviews of information security are arranged, and how compliance with security policies, rules and standards is checked and reported.',N'Give the organisation clear, approved rules for meeting its legal, regulatory and contractual security duties and for checking that it does.',N'compliance policy, legal requirements, regulatory requirements, contractual requirements, independent review, policy compliance'),
  (3,N'PR-144',N'Internal Audit Policy',N'Set, approve and keep up to date the organisation''s internal audit policy. The policy states the purpose, independence and authority of internal audit, how audits of information security are planned, carried out and reported, the skills and impartiality auditors need, how findings are followed up, and how live systems are protected when audits test them.',N'Give the organisation clear, approved rules for independent checks that information security controls work, without harming live systems.',N'internal audit policy, audit independence, audit planning, audit reporting, audit testing protection'),
  (4,N'PR-145',N'IT Asset Management Policy',N'Set, approve and keep up to date the organisation''s IT asset management policy. The policy states how hardware, software and information assets are recorded and given owners, the duties of asset owners, how assets are tracked through their life from purchase to disposal, how assets are returned when people leave or change role, and how equipment is approved for disposal or re-use with data removed securely.',N'Give the organisation clear, approved rules for knowing what assets it has, who owns them and how they are handled through their whole life.',N'asset management policy, asset inventory, asset owner, asset life cycle, asset return, equipment disposal'),
  (5,N'PR-146',N'Password Policy',N'Set, approve and keep up to date the organisation''s password policy. The policy states how passwords and other sign-in information are created, issued, stored, changed and protected, the strength rules for passwords, when multi-factor authentication (signing in with a second proof such as a code or app) is required, and how accounts are locked after failed sign-in attempts.',N'Give the organisation clear, approved rules for strong passwords and secure sign-in.',N'password policy, authentication, MFA, multi-factor authentication, account lockout, sign-in information'),
  (6,N'PR-147',N'Physical and Environmental Security Policy',N'Set, approve and keep up to date the organisation''s physical and environmental security policy. The policy states how sites, buildings and secure areas are protected, how entry is controlled and monitored, how equipment rooms and equipment are protected against fire, water, power failure and other threats, the clear desk and clear screen rules, how equipment and storage media are protected on and off site, and how supporting utilities, cabling and equipment maintenance are managed.',N'Give the organisation clear, approved rules for protecting its sites, secure areas and equipment against physical and environmental threats.',N'physical security policy, environmental security, secure areas, entry control, server room, clear desk'),
  (7,N'PR-148',N'Network Security Policy',N'Set, approve and keep up to date the organisation''s network security policy. The policy states how networks and network devices are secured and managed, the firewall and access rules, how networks are split into separate zones, the rules for wireless networks and network services, web filtering to block harmful websites, how network traffic and capacity are monitored, and the network rules for logging, log protection, clock synchronisation and security monitoring.',N'Give the organisation clear, approved rules for keeping its networks and the information passing through them secure.',N'network security policy, firewall rules, network segregation, Wi-Fi, web filtering, network monitoring'),
  (8,N'PR-149',N'Configuration and Baseline Security Policy',N'Set, approve and keep up to date the organisation''s configuration and baseline security policy. The policy states that servers, workstations, network devices, databases and cloud services are built from approved, hardened settings (secure baselines) based on recognised guides such as CIS benchmarks or supplier recommendations, how those baselines are approved and changed, and how systems are checked against them.',N'Give the organisation clear, approved rules for setting up and keeping systems in a secure, standard way.',N'configuration policy, secure baseline, hardening, CIS benchmark, standard build'),
  (9,N'PR-150',N'Vulnerability Management Policy',N'Set, approve and keep up to date the organisation''s vulnerability management policy. The policy states how systems, networks and applications are scanned to find security weaknesses, how weaknesses are ranked by risk, who is responsible for fixing them, how they are tracked until they are fixed or the risk is accepted, and how weaknesses reported from outside are handled.',N'Give the organisation clear, approved rules for finding, ranking and fixing technical security weaknesses.',N'vulnerability management policy, vulnerability scanning, risk ranking, remediation, risk acceptance'),
  (10,N'PR-151',N'Patch Management Policy',N'Set, approve and keep up to date the organisation''s patch management policy. The policy states how software and security updates are found, tested, approved and installed on devices, servers and applications, the target time to install updates based on their risk, how emergency updates are handled, and what is done when an update cannot be installed.',N'Give the organisation clear, approved rules for keeping software up to date and protected against known weaknesses.',N'patch management policy, security updates, patch testing, emergency patching, update exceptions'),
  (11,N'PR-152',N'Malware Protection Policy',N'Set, approve and keep up to date the organisation''s malware protection policy. The policy states that malware protection, such as antivirus or endpoint detection and response, is required on devices, servers and network gateways, that it is kept up to date and cannot be turned off by users, how only approved software is allowed, and the steps to take when malware is detected or blocked.',N'Give the organisation clear, approved rules for preventing, detecting and dealing with malicious software.',N'malware protection policy, antivirus, EDR, endpoint detection and response, malware response'),
  (12,N'PR-153',N'Change Management Policy',N'Set, approve and keep up to date the organisation''s change management policy. The policy states that changes to systems and information processing facilities are reviewed for risk and impact, tested, approved and planned with a way to undo them before they are made, how emergency changes are handled, and that changes are recorded.',N'Give the organisation clear, approved rules so that changes to systems are made safely and do not weaken security.',N'change management policy, change approval, change testing, rollback, emergency change'),
  (13,N'PR-154',N'Incident Management Policy',N'Set, approve and keep up to date the organisation''s incident management policy. The policy states how information security events are reported, assessed and classified, how incidents are contained, investigated and recovered from, the roles and responsibilities involved, how evidence is collected and kept, and how lessons learned are captured to prevent incidents from happening again.',N'Give the organisation clear, approved rules for spotting, reporting and dealing with security incidents and learning from them.',N'incident management policy, incident reporting, incident response, digital evidence, lessons learned'),
  (14,N'PR-155',N'Threat Intelligence Policy',N'Set, approve and keep up to date the organisation''s threat intelligence policy. The policy states the goals of threat intelligence, the sources used, how information about new threats and attack methods is collected, checked, analysed and shared, and how it is used to protect the organisation''s systems before attacks happen.',N'Give the organisation clear, approved rules for learning about threats and using that knowledge to protect itself.',N'threat intelligence policy, threat sources, threat analysis, information sharing'),
  (15,N'PR-156',N'Business Continuity and ICT Readiness Policy',N'Set, approve and keep up to date the organisation''s business continuity and ICT readiness policy. The policy states how critical business operations and IT systems are identified, the recovery targets they must meet, how information security is kept during a disruption, how continuity plans, backup systems and redundant equipment are prepared, and how plans are tested and improved.',N'Give the organisation clear, approved rules for keeping critical operations and IT systems running, or recovering them, after a major outage or disaster.',N'business continuity policy, ICT readiness, recovery objectives, RTO, RPO, redundancy, disaster recovery');
INSERT #prac_ctrl(practice_name, control_reference, mapping_role) VALUES
  (N'Human Resources Security Policy',N'6.1',N'Primary'),
  (N'Human Resources Security Policy',N'6.2',N'Additional'),
  (N'Human Resources Security Policy',N'6.3',N'Additional'),
  (N'Human Resources Security Policy',N'6.4',N'Additional'),
  (N'Human Resources Security Policy',N'6.5',N'Additional'),
  (N'Human Resources Security Policy',N'6.6',N'Additional'),
  (N'Compliance and Legal Requirements Policy',N'5.31',N'Primary'),
  (N'Compliance and Legal Requirements Policy',N'5.32',N'Additional'),
  (N'Compliance and Legal Requirements Policy',N'5.35',N'Additional'),
  (N'Compliance and Legal Requirements Policy',N'5.36',N'Additional'),
  (N'Internal Audit Policy',N'5.35',N'Primary'),
  (N'Internal Audit Policy',N'8.34',N'Additional'),
  (N'IT Asset Management Policy',N'5.9',N'Primary'),
  (N'IT Asset Management Policy',N'5.11',N'Additional'),
  (N'IT Asset Management Policy',N'7.14',N'Additional'),
  (N'Password Policy',N'5.17',N'Primary'),
  (N'Password Policy',N'8.5',N'Additional'),
  (N'Physical and Environmental Security Policy',N'7.1',N'Primary'),
  (N'Physical and Environmental Security Policy',N'7.2',N'Additional'),
  (N'Physical and Environmental Security Policy',N'7.3',N'Additional'),
  (N'Physical and Environmental Security Policy',N'7.4',N'Additional'),
  (N'Physical and Environmental Security Policy',N'7.5',N'Additional'),
  (N'Physical and Environmental Security Policy',N'7.6',N'Additional'),
  (N'Physical and Environmental Security Policy',N'7.7',N'Additional'),
  (N'Physical and Environmental Security Policy',N'7.8',N'Additional'),
  (N'Physical and Environmental Security Policy',N'7.9',N'Additional'),
  (N'Physical and Environmental Security Policy',N'7.10',N'Additional'),
  (N'Physical and Environmental Security Policy',N'7.11',N'Additional'),
  (N'Physical and Environmental Security Policy',N'7.12',N'Additional'),
  (N'Physical and Environmental Security Policy',N'7.13',N'Additional'),
  (N'Network Security Policy',N'8.6',N'Additional'),
  (N'Network Security Policy',N'8.15',N'Additional'),
  (N'Network Security Policy',N'8.16',N'Additional'),
  (N'Network Security Policy',N'8.17',N'Additional'),
  (N'Network Security Policy',N'8.20',N'Primary'),
  (N'Network Security Policy',N'8.21',N'Additional'),
  (N'Network Security Policy',N'8.22',N'Additional'),
  (N'Network Security Policy',N'8.23',N'Additional'),
  (N'Configuration and Baseline Security Policy',N'8.9',N'Primary'),
  (N'Vulnerability Management Policy',N'8.8',N'Primary'),
  (N'Patch Management Policy',N'8.8',N'Primary'),
  (N'Malware Protection Policy',N'8.7',N'Primary'),
  (N'Change Management Policy',N'8.32',N'Primary'),
  (N'Incident Management Policy',N'5.24',N'Primary'),
  (N'Incident Management Policy',N'5.25',N'Additional'),
  (N'Incident Management Policy',N'5.26',N'Additional'),
  (N'Incident Management Policy',N'5.27',N'Additional'),
  (N'Incident Management Policy',N'5.28',N'Additional'),
  (N'Incident Management Policy',N'6.8',N'Additional'),
  (N'Threat Intelligence Policy',N'5.7',N'Primary'),
  (N'Business Continuity and ICT Readiness Policy',N'5.29',N'Primary'),
  (N'Business Continuity and ICT Readiness Policy',N'5.30',N'Additional'),
  (N'Business Continuity and ICT Readiness Policy',N'8.14',N'Additional');
INSERT #obl(seq, sheet_obligation_no, type_code, practice_name, obligation_name, obligation_desc, keywords, attribute, operator, state_value, unit, tolerance, action, exec_freq, verification_method, assur_freq, applies_to, event_name, response_action, prohibited_condition, source_document, control_reference, supporting_section) VALUES
  (1,N'OBG-737',N'State',N'Human Resources Security Policy',N'Approved Human Resources Security Policy',N'The organisation has an approved human resources security policy that agrees with the information security policy. It covers: screening people before they join, in line with laws and the risk of the role; stating security roles and duties in job descriptions and terms of employment; the security awareness and training each role must receive; the disciplinary process for security breaches; the security duties that continue after a person leaves or changes role, and taking back their access and assets; and when confidentiality or non-disclosure agreements must be signed. The approved policy shows this is met.',N'HR security policy, screening, job description security duties, training, disciplinary process, termination duties, NDA',N'Human resources security policy',N'=',N'Approved and covers screening, terms of employment, training, discipline, leavers and confidentiality agreements',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'ISO/IEC 27002:2022(E)',N'6.1',N'5.1 Guidance – topic-specific policies; 6.1 Screening; 6.2 Terms and conditions of employment; 6.3 Awareness, education and training; 6.4 Disciplinary process; 6.5 Responsibilities after termination or change; 6.6 Confidentiality or non-disclosure agreements'),
  (2,N'OBG-738',N'State',N'Compliance and Legal Requirements Policy',N'Approved Compliance and Legal Requirements Policy',N'The organisation has an approved compliance and legal requirements policy that agrees with the information security policy. It covers: how laws, regulations and contract terms that affect information security are identified, recorded and given owners; how intellectual property rights and software licences are respected; how independent reviews of information security are planned and reported; and how compliance with the information security policy, topic-specific policies, rules and standards is checked, reported and corrected. The approved policy shows this is met.',N'compliance policy, legal and regulatory register, intellectual property, independent review, compliance checks',N'Compliance and legal requirements policy',N'=',N'Approved and covers legal and contract requirements, intellectual property, independent review and compliance checks',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'ISO/IEC 27002:2022(E)',N'5.31',N'5.1 Guidance – topic-specific policies; 5.31 Legal, statutory, regulatory and contractual requirements; 5.32 Intellectual property rights; 5.35 Independent review; 5.36 Compliance with policies, rules and standards'),
  (3,N'OBG-739',N'State',N'Internal Audit Policy',N'Approved Internal Audit Policy',N'The organisation has an approved internal audit policy that agrees with the information security policy. It covers: the purpose, independence and authority of internal audit; how audits of information security are planned, carried out and reported to management; the skills and impartiality auditors need; how audit findings are followed up until they are closed; and how operational systems are protected when audits and other assurance activities test them. The approved policy shows this is met.',N'internal audit policy, auditor independence, audit plan, audit reporting, audit follow-up, audit testing',N'Internal audit policy',N'=',N'Approved and covers independence, planning, reporting, auditor competence, follow-up and audit testing protection',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'ISO/IEC 27002:2022(E)',N'5.35',N'5.1 Guidance – topic-specific policies; 5.35 Independent review of information security; 8.34 Protection of information systems during audit testing. ISO/IEC 27001:2022 clause 9.2 named in the policy list is outside the ISO/IEC 27002 source.'),
  (4,N'OBG-740',N'State',N'IT Asset Management Policy',N'Approved IT Asset Management Policy',N'The organisation has an approved IT asset management policy that agrees with the information security policy. It covers: recording hardware, software and information assets in an inventory with an owner for each; the duties of asset owners; tracking assets through their whole life, from purchase to disposal; the return of assets when people leave or change role; and approving the disposal or re-use of equipment, with data and licensed software removed securely first. The approved policy shows this is met.',N'asset management policy, inventory, ownership, life cycle, asset return, disposal, re-use',N'IT asset management policy',N'=',N'Approved and covers inventory, ownership, life cycle, asset return and secure disposal or re-use',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'ISO/IEC 27002:2022(E)',N'5.9',N'5.1 Guidance – topic-specific policy on asset management; 5.9 Inventory of information and other associated assets; 5.11 Return of assets; 7.14 Secure disposal or re-use of equipment'),
  (5,N'OBG-741',N'State',N'Password Policy',N'Approved Password Policy',N'The organisation has an approved password policy that agrees with the information security policy and the access control policy. It covers: how passwords and other sign-in information are created, issued, stored, changed and protected; the strength rules for passwords, such as minimum length and not reusing passwords; the user''s duty to keep sign-in information secret; when multi-factor authentication (signing in with a second proof such as a code or app) is required, based on the risk of the system; and how accounts are locked or slowed after repeated failed sign-in attempts. The approved policy shows this is met.',N'password policy, password strength, sign-in information, multi-factor authentication, account lockout',N'Password policy',N'=',N'Approved and covers password creation and protection, strength rules, user duties, multi-factor authentication and account lockout',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'ISO/IEC 27002:2022(E)',N'5.17',N'5.1 Guidance – topic-specific policies; 5.17 Authentication information; 8.5 Secure authentication'),
  (6,N'OBG-742',N'State',N'Physical and Environmental Security Policy',N'Approved Physical and Environmental Security Policy',N'The organisation has an approved physical and environmental security policy that agrees with the information security policy. It covers: security perimeters and secure areas; entry control, such as badges and visitor handling; securing offices, rooms and facilities; monitoring of premises; protection against fire, water, power failure and other physical and environmental threats; rules for working in secure areas; clear desk and clear screen rules; siting and protecting equipment, on and off site; storage media; supporting utilities such as power and air conditioning; cabling security; and equipment maintenance. The approved policy shows this is met.',N'physical security policy, perimeter, entry control, environmental protection, secure areas, equipment protection, utilities',N'Physical and environmental security policy',N'=',N'Approved and covers perimeters, entry, monitoring, environmental threats, secure areas, clear desk, equipment, media, utilities, cabling and maintenance',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'ISO/IEC 27002:2022(E)',N'7.1',N'5.1 Guidance – topic-specific policy on physical and environmental security; 7.1 to 7.13 Physical controls'),
  (7,N'OBG-743',N'State',N'Network Security Policy',N'Approved Network Security Policy',N'The organisation has an approved network security policy that agrees with the information security policy. It covers: securing and managing networks and network devices; firewall and network access rules; separating networks into zones by security need; rules for wireless networks and for using network services; web filtering to block harmful websites; monitoring network traffic and capacity; and, in line with the logging policy, logging of network events, protection of logs, clock synchronisation and security monitoring. The approved policy shows this is met.',N'network security policy, firewall, network zones, wireless, network services, web filtering, monitoring',N'Network security policy',N'=',N'Approved and covers network management, firewall rules, segregation, wireless, network services, web filtering, capacity, logging, clock sync and monitoring',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'ISO/IEC 27002:2022(E)',N'8.20',N'5.1 Guidance – topic-specific policy on networking security; 8.6 Capacity management; 8.15 Logging; 8.16 Monitoring activities; 8.17 Clock synchronization; 8.20 Networks security; 8.21 Security of network services; 8.22 Segregation of networks; 8.23 Web filtering'),
  (8,N'OBG-744',N'State',N'Configuration and Baseline Security Policy',N'Approved Configuration and Baseline Security Policy',N'The organisation has an approved configuration and baseline security policy that agrees with the information security policy. It covers: building servers, workstations, network devices, databases, applications and cloud services from approved hardened settings (secure baselines); basing baselines on recognised guides such as CIS benchmarks or supplier recommendations; who approves baselines and changes to them; recording each system''s configuration; and checking systems against their baseline and correcting differences. The approved policy shows this is met.',N'configuration policy, secure baseline, hardening standard, CIS benchmark, configuration records',N'Configuration and baseline security policy',N'=',N'Approved and covers secure baselines, recognised hardening guides, approval of changes, configuration records and compliance checks',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'ISO/IEC 27002:2022(E)',N'8.9',N'5.1 Guidance – topic-specific policy on secure configuration; 8.9 Configuration management'),
  (9,N'OBG-745',N'State',N'Vulnerability Management Policy',N'Approved Vulnerability Management Policy',N'The organisation has an approved vulnerability management policy that agrees with the information security policy. It covers: the systems, networks and applications in scope; how and how often they are scanned or tested for security weaknesses; how weaknesses are ranked by risk; the roles responsible for fixing them; the target time to fix each risk level; how weaknesses are tracked until they are fixed, or the risk is formally accepted; and how weaknesses reported from outside the organisation are handled. The approved policy shows this is met.',N'vulnerability management policy, scanning scope, risk ranking, fix targets, tracking, risk acceptance',N'Vulnerability management policy',N'=',N'Approved and covers scope, scanning, risk ranking, responsibilities, fix targets, tracking and risk acceptance',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'ISO/IEC 27002:2022(E)',N'8.8',N'5.1 Guidance – topic-specific policy on management of technical vulnerabilities; 8.8 Management of technical vulnerabilities'),
  (10,N'OBG-746',N'State',N'Patch Management Policy',N'Approved Patch Management Policy',N'The organisation has an approved patch management policy that agrees with the information security policy. It covers: the devices, servers and applications in scope; how software and security updates are found, tested, approved and installed; the target time to install updates based on their risk; how emergency updates are handled; and what is done when an update cannot be installed, such as other protective measures and formal risk acceptance. The approved policy shows this is met.',N'patch management policy, update testing, update approval, install targets, emergency patching, exceptions',N'Patch management policy',N'=',N'Approved and covers scope, testing, approval, install targets by risk, emergency updates and exceptions',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'ISO/IEC 27002:2022(E)',N'8.8',N'5.1 Guidance – topic-specific policy on management of technical vulnerabilities; 8.8 Management of technical vulnerabilities – updates and patches'),
  (11,N'OBG-747',N'State',N'Malware Protection Policy',N'Approved Malware Protection Policy',N'The organisation has an approved malware protection policy that agrees with the information security policy. It covers: the devices, servers and network gateways that must have malware protection, such as antivirus or endpoint detection and response; keeping that protection up to date and preventing users from turning it off; allowing only approved software; scanning files, email and downloads; user awareness of malware; and the steps to take when malware is detected or blocked. The approved policy shows this is met.',N'malware protection policy, antivirus, endpoint detection and response, approved software, malware response',N'Malware protection policy',N'=',N'Approved and covers protection scope, updates, approved software, scanning, awareness and response steps',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'ISO/IEC 27002:2022(E)',N'8.7',N'5.1 Guidance – topic-specific policies; 8.7 Protection against malware'),
  (12,N'OBG-748',N'State',N'Change Management Policy',N'Approved Change Management Policy',N'The organisation has an approved change management policy that agrees with the information security policy. It covers: the systems and information processing facilities in scope; assessing the risk and impact of each change; testing changes before they are made; who can approve each type of change; planning a way to undo a change if it fails (rollback); handling emergency changes; telling affected people; and recording every change. The approved policy shows this is met.',N'change management policy, change risk assessment, change testing, change approval, rollback, emergency change',N'Change management policy',N'=',N'Approved and covers scope, risk and impact assessment, testing, approval levels, rollback, emergency changes and records',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'ISO/IEC 27002:2022(E)',N'8.32',N'5.1 Guidance – topic-specific policies; 8.32 Change management'),
  (13,N'OBG-749',N'State',N'Incident Management Policy',N'Approved Incident Management Policy',N'The organisation has an approved incident management policy that agrees with the information security policy. It covers: how personnel report information security events; how events are assessed and classified as incidents; the roles and responsibilities for handling incidents; how incidents are contained, investigated and recovered from; communication with management, authorities and other parties; how digital evidence is collected and kept; and how lessons learned are captured and used to prevent incidents from happening again. The approved policy shows this is met.',N'incident management policy, event reporting, incident classification, incident response, evidence, lessons learned',N'Incident management policy',N'=',N'Approved and covers reporting, assessment, roles, response and recovery, communication, evidence and lessons learned',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'ISO/IEC 27002:2022(E)',N'5.24',N'5.1 Guidance – topic-specific policy on information security incident management; 5.24 to 5.28 Incident management controls; 6.8 Information security event reporting'),
  (14,N'OBG-750',N'State',N'Threat Intelligence Policy',N'Approved Threat Intelligence Policy',N'The organisation has an approved threat intelligence policy that agrees with the information security policy. It covers: the goals of threat intelligence; the internal and external sources used; how threat information is collected, checked for reliability and analysed; who receives it and how it is shared, inside and outside the organisation; and how it is used to update security controls and risk assessments. The approved policy shows this is met.',N'threat intelligence policy, threat sources, threat analysis, sharing rules, use of threat intelligence',N'Threat intelligence policy',N'=',N'Approved and covers goals, sources, collection and analysis, sharing and use',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'ISO/IEC 27002:2022(E)',N'5.7',N'5.1 Guidance – topic-specific policies; 5.7 Threat intelligence'),
  (15,N'OBG-751',N'State',N'Business Continuity and ICT Readiness Policy',N'Approved Business Continuity and ICT Readiness Policy',N'The organisation has an approved business continuity and ICT readiness policy that agrees with the information security policy. It covers: how critical business operations and IT services are identified; the recovery time objective (RTO, how fast a service must be restored) and recovery point objective (RPO, how much data loss is acceptable) for each; keeping information security at the required level during a disruption; preparing continuity plans, backup systems and redundant equipment; the roles responsible; and testing and improving the plans. The approved policy shows this is met.',N'business continuity policy, ICT readiness, RTO, RPO, security during disruption, redundancy, continuity testing',N'Business continuity and ICT readiness policy',N'=',N'Approved and covers critical services, recovery objectives, security during disruption, plans, redundancy, roles and testing',NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL,N'ISO/IEC 27002:2022(E)',N'5.29',N'5.1 Guidance – topic-specific policies; 5.29 Information security during disruption; 5.30 ICT readiness for business continuity; 8.14 Redundancy of information processing facilities');
INSERT #evid(seq, sheet_obligation_no, evidence_type_name, evidence_cadence, cadence_freq, evidence_details, sheet_evidence_nos, sheet_rows) VALUES
  (1,N'OBG-737',N'Document',N'OneTime',NULL,N'Approved human resources security policy covering screening, security duties in job descriptions and terms of employment, training, the disciplinary process, duties after leaving or changing role, and confidentiality agreements, with its approval record.',N'EV-826',1),
  (2,N'OBG-738',N'Document',N'OneTime',NULL,N'Approved compliance and legal requirements policy covering the identification and ownership of legal, regulatory and contract requirements, intellectual property, independent review and compliance checks, with its approval record.',N'EV-827',1),
  (3,N'OBG-739',N'Document',N'OneTime',NULL,N'Approved internal audit policy covering audit independence and authority, planning, reporting, auditor competence, follow-up of findings and protection of systems during audit testing, with its approval record.',N'EV-828',1),
  (4,N'OBG-740',N'Document',N'OneTime',NULL,N'Approved IT asset management policy covering the asset inventory, ownership and owner duties, life cycle tracking, asset return and secure disposal or re-use, with its approval record.',N'EV-829',1),
  (5,N'OBG-741',N'Document',N'OneTime',NULL,N'Approved password policy covering password creation, issue, storage and protection, strength rules, user duties, multi-factor authentication and account lockout, with its approval record.',N'EV-830',1),
  (6,N'OBG-742',N'Document',N'OneTime',NULL,N'Approved physical and environmental security policy covering perimeters, entry control, monitoring, environmental threats, secure areas, clear desk and clear screen, equipment, storage media, utilities, cabling and maintenance, with its approval record.',N'EV-831',1),
  (7,N'OBG-743',N'Document',N'OneTime',NULL,N'Approved network security policy covering network management, firewall rules, segregation, wireless, network services, web filtering, capacity, logging, clock synchronisation and monitoring, with its approval record.',N'EV-832',1),
  (8,N'OBG-744',N'Document',N'OneTime',NULL,N'Approved configuration and baseline security policy covering secure baselines for each system type, the hardening guides used, approval of baseline changes, configuration records and compliance checks, with its approval record.',N'EV-833',1),
  (9,N'OBG-745',N'Document',N'OneTime',NULL,N'Approved vulnerability management policy covering scope, scanning, risk ranking, responsibilities, fix targets by risk level, tracking and risk acceptance, with its approval record.',N'EV-834',1),
  (10,N'OBG-746',N'Document',N'OneTime',NULL,N'Approved patch management policy covering scope, testing and approval of updates, install targets by risk, emergency updates and exceptions, with its approval record.',N'EV-835',1),
  (11,N'OBG-747',N'Document',N'OneTime',NULL,N'Approved malware protection policy covering protection scope, updates, approved software, scanning, user awareness and response steps, with its approval record.',N'EV-836',1),
  (12,N'OBG-748',N'Document',N'OneTime',NULL,N'Approved change management policy covering scope, risk and impact assessment, testing, approval levels, rollback plans, emergency changes and change records, with its approval record.',N'EV-837',1),
  (13,N'OBG-749',N'Document',N'OneTime',NULL,N'Approved incident management policy covering event reporting, assessment and classification, roles, response and recovery, communication, evidence handling and lessons learned, with its approval record.',N'EV-838',1),
  (14,N'OBG-750',N'Document',N'OneTime',NULL,N'Approved threat intelligence policy covering goals, sources, collection and analysis, sharing rules and use in security controls and risk assessments, with its approval record.',N'EV-839',1),
  (15,N'OBG-751',N'Document',N'OneTime',NULL,N'Approved business continuity and ICT readiness policy covering critical services, RTO and RPO, security during disruption, continuity plans, redundancy, roles and testing, with its approval record.',N'EV-840',1);

/* =====================================================================
   Preflight -- nothing is written here
   ===================================================================== */
SELECT @type_state  = MAX(CASE WHEN type_code = N'State'         THEN obligation_type_id END),
       @type_exec   = MAX(CASE WHEN type_code = N'Execution'     THEN obligation_type_id END),
       @type_assur  = MAX(CASE WHEN type_code = N'Assurance'     THEN obligation_type_id END),
       @type_event  = MAX(CASE WHEN type_code = N'EventResponse' THEN obligation_type_id END),
       @type_constr = MAX(CASE WHEN type_code = N'Constraint'    THEN obligation_type_id END)
FROM GRAC_New.obligation_type_master WHERE status = N'Active';
IF @type_state IS NULL OR @type_exec IS NULL OR @type_assur IS NULL OR @type_event IS NULL OR @type_constr IS NULL
    THROW 60301, '103: obligation types missing / inactive in obligation_type_master.', 1;

SELECT TOP 1 @active_status_id = reference_option_id FROM GRAC_New.reference_option
WHERE option_group = N'status-active' AND option_value = N'Active';

-- release: the one with an Active node for every Section Name
IF @release_id IS NULL
BEGIN
    DECLARE @cand TABLE(release_id BIGINT PRIMARY KEY);
    INSERT @cand
    SELECT n.release_id
    FROM GRAC_New.source_structure_node n
    JOIN (SELECT DISTINCT section_name FROM #stmt) s ON LOWER(LTRIM(RTRIM(n.node_title))) = LOWER(s.section_name)
    WHERE n.status = N'Active'
    GROUP BY n.release_id
    HAVING COUNT(DISTINCT s.section_name) = (SELECT COUNT(DISTINCT section_name) FROM #stmt);
    IF (SELECT COUNT(*) FROM @cand) <> 1
    BEGIN
        SELECT N'RELEASE_CANDIDATE' AS Problem, r.release_id, a.artifact_code, r.version_no, r.status
        FROM GRAC_New.release r JOIN GRAC_New.artifact a ON a.artifact_id = r.artifact_id
        WHERE r.release_id IN (SELECT release_id FROM @cand)
           OR EXISTS (SELECT 1 FROM GRAC_New.source_structure_node n WHERE n.release_id = r.release_id
                      AND LOWER(LTRIM(RTRIM(n.node_title))) IN (SELECT LOWER(section_name) FROM #stmt));
        THROW 60302, '103: could not pick exactly one release from the Section Names. Set @release_id (see grid).', 1;
    END
    SELECT @release_id = release_id FROM @cand;
END
IF NOT EXISTS (SELECT 1 FROM GRAC_New.release WHERE release_id = @release_id)
    THROW 60303, '103: @release_id does not exist.', 1;

-- Section Name -> node
UPDATE s SET structure_node_id = x.id
FROM #stmt s
CROSS APPLY (SELECT id = MIN(n.structure_node_id), cnt = COUNT(*) FROM GRAC_New.source_structure_node n
             WHERE n.release_id = @release_id AND n.status = N'Active'
               AND LOWER(LTRIM(RTRIM(n.node_title))) = LOWER(s.section_name)) x
WHERE x.cnt = 1;
IF EXISTS (SELECT 1 FROM #stmt WHERE structure_node_id IS NULL)
BEGIN
    SELECT DISTINCT N'SECTION_NOT_MATCHED_OR_AMBIGUOUS' AS Problem, section_name FROM #stmt WHERE structure_node_id IS NULL;
    THROW 60304, '103: a Section Name matches no node or several nodes in the release.', 1;
END

-- existing statements (reference is unique per node, any status)
UPDATE s SET framework_statement_id = f.framework_statement_id
FROM #stmt s JOIN GRAC_New.framework_statement f
  ON f.structure_node_id = s.structure_node_id AND f.statement_reference = s.control_no;

-- the add-on file only maps to controls that are already loaded (101)
IF EXISTS (SELECT 1 FROM #stmt s LEFT JOIN GRAC_New.framework_statement f ON f.framework_statement_id = s.framework_statement_id
           WHERE f.framework_statement_id IS NULL OR f.status <> N'Active')
BEGIN
    SELECT N'CONTROL_NOT_LOADED_OR_NOT_ACTIVE' AS Problem, s.section_name, s.control_no, f.status
    FROM #stmt s LEFT JOIN GRAC_New.framework_statement f ON f.framework_statement_id = s.framework_statement_id
    WHERE f.framework_statement_id IS NULL OR f.status <> N'Active';
    THROW 60301, '103: a control in the sheet is not loaded (or not Active) in the release. Load the controls (101) first. Nothing was written.', 1;
END

-- a control reference used elsewhere in the release would make the mappings ambiguous
IF EXISTS (SELECT 1 FROM #stmt s JOIN GRAC_New.framework_statement f
             ON f.release_id = @release_id AND f.status = N'Active' AND f.statement_reference = s.control_no
            AND f.structure_node_id <> s.structure_node_id)
BEGIN
    SELECT N'REFERENCE_ALSO_UNDER_ANOTHER_NODE' AS Problem, s.control_no, f.framework_statement_id, f.structure_node_id
    FROM #stmt s JOIN GRAC_New.framework_statement f
      ON f.release_id = @release_id AND f.status = N'Active' AND f.statement_reference = s.control_no
     AND f.structure_node_id <> s.structure_node_id;
    THROW 60305, '103: a Control No exists under another node in this release too. Nothing was written.', 1;
END

-- practices: by code and by name
UPDATE p SET by_code   = (SELECT MIN(r.requirement_id) FROM GRAC_New.requirement r WHERE r.requirement_code = p.sheet_code),
             by_name   = (SELECT MIN(r.requirement_id) FROM GRAC_New.requirement r WHERE r.requirement_name = p.practice_name),
             name_hits = (SELECT COUNT(*)              FROM GRAC_New.requirement r WHERE r.requirement_name = p.practice_name)
FROM #prac p;
UPDATE #prac SET requirement_id = COALESCE(by_code, by_name);

IF EXISTS (SELECT 1 FROM #prac WHERE name_hits > 1 OR (by_code IS NOT NULL AND by_name IS NOT NULL AND by_code <> by_name))
   OR EXISTS (SELECT requirement_id FROM #prac WHERE requirement_id IS NOT NULL GROUP BY requirement_id HAVING COUNT(*) > 1)
BEGIN
    SELECT N'PRACTICE_CONFLICT' AS Problem, p.sheet_code, p.practice_name,
           code_is_on = (SELECT r.requirement_code + N' ' + r.requirement_name FROM GRAC_New.requirement r WHERE r.requirement_id = p.by_code),
           name_is_on = (SELECT r.requirement_code + N' ' + r.requirement_name FROM GRAC_New.requirement r WHERE r.requirement_id = p.by_name),
           p.name_hits
    FROM #prac p
    WHERE p.name_hits > 1 OR (p.by_code IS NOT NULL AND p.by_name IS NOT NULL AND p.by_code <> p.by_name)
       OR p.requirement_id IN (SELECT requirement_id FROM #prac WHERE requirement_id IS NOT NULL GROUP BY requirement_id HAVING COUNT(*) > 1);
    THROW 60306, '103: a Practice Code and Practice Name point at different records (or a name is held by several). Nothing was written.', 1;
END

-- obligations: by name; type must not change
UPDATE o SET obligation_id = (SELECT MIN(r.obligation_id) FROM GRAC_New.requirement_obligation r WHERE r.obligation_name = o.obligation_name),
             name_hits     = (SELECT COUNT(*)             FROM GRAC_New.requirement_obligation r WHERE r.obligation_name = o.obligation_name),
             type_id = CASE o.type_code WHEN N'State' THEN @type_state WHEN N'Execution' THEN @type_exec WHEN N'Assurance' THEN @type_assur
                                        WHEN N'EventResponse' THEN @type_event ELSE @type_constr END
FROM #obl o;
UPDATE o SET db_type_id = r.obligation_type_id FROM #obl o JOIN GRAC_New.requirement_obligation r ON r.obligation_id = o.obligation_id;

IF EXISTS (SELECT 1 FROM #obl WHERE name_hits > 1 OR (obligation_id IS NOT NULL AND db_type_id <> type_id))
BEGIN
    SELECT N'OBLIGATION_CONFLICT' AS Problem, o.sheet_obligation_no, o.obligation_name, o.name_hits,
           sheet_type = o.type_code, db_type = t.type_code
    FROM #obl o LEFT JOIN GRAC_New.obligation_type_master t ON t.obligation_type_id = o.db_type_id
    WHERE o.name_hits > 1 OR (o.obligation_id IS NOT NULL AND o.db_type_id <> o.type_id);
    THROW 60307, '103: an Obligation name is held by several records, or its type differs from the sheet. Nothing was written.', 1;
END

-- frequencies
UPDATE o SET exec_freq_id  = (SELECT ro.reference_option_id FROM GRAC_New.reference_option ro
                              WHERE ro.option_group = N'frequency-types' AND ro.status = N'Active' AND ro.option_value = o.exec_freq),
             assur_freq_id = (SELECT ro.reference_option_id FROM GRAC_New.reference_option ro
                              WHERE ro.option_group = N'frequency-types' AND ro.status = N'Active' AND ro.option_value = o.assur_freq)
FROM #obl o;
UPDATE e SET frequency_id = (SELECT ro.reference_option_id FROM GRAC_New.reference_option ro
                             WHERE ro.option_group = N'frequency-types' AND ro.status = N'Active' AND ro.option_value = e.cadence_freq)
FROM #evid e WHERE e.evidence_cadence = N'Recurring';

IF EXISTS (SELECT 1 FROM #obl WHERE (exec_freq IS NOT NULL AND exec_freq_id IS NULL) OR (assur_freq IS NOT NULL AND assur_freq_id IS NULL))
   OR EXISTS (SELECT 1 FROM #evid WHERE evidence_cadence = N'Recurring' AND cadence_freq IS NOT NULL AND frequency_id IS NULL)
BEGIN
    SELECT DISTINCT N'FREQUENCY_NOT_IN_frequency-types' AS Problem, v
    FROM (SELECT exec_freq AS v FROM #obl WHERE exec_freq IS NOT NULL AND exec_freq_id IS NULL
          UNION SELECT assur_freq FROM #obl WHERE assur_freq IS NOT NULL AND assur_freq_id IS NULL
          UNION SELECT cadence_freq FROM #evid WHERE evidence_cadence = N'Recurring' AND cadence_freq IS NOT NULL AND frequency_id IS NULL) x;
    THROW 60308, '103: frequency value(s) missing from reference_option frequency-types.', 1;
END

-- event types; 'Others' stays NULL
UPDATE o SET event_type_id = ev.event_type_id
FROM #obl o
JOIN (SELECT leaf.event_type_id, leaf.event_name, root.event_name AS domain_name
      FROM GRAC_New.event_type_master leaf
      JOIN GRAC_New.event_type_master root ON root.event_type_id = leaf.parent_event_type_id
      WHERE leaf.status = N'Active' AND root.status = N'Active') ev
  ON ev.event_name = o.event_name AND ev.domain_name = o.applies_to
WHERE o.type_code = N'EventResponse';

UPDATE #obl SET
    remarks = CONCAT(N'Workbook ', sheet_obligation_no, N' (ISO 27002:2022 Add-on practices workbook). Source: ',
                     ISNULL(source_document, N'-'), N', clause ', control_reference,
                     CASE WHEN supporting_section IS NULL THEN N'' ELSE N'. Supporting section: ' + supporting_section END, N'.'),
    detail_remarks = CONCAT(N'Add-on workbook ', sheet_obligation_no, N'.',
                     CASE WHEN type_code = N'EventResponse'
                          THEN CONCAT(N' Sheet Applies To: ', ISNULL(applies_to, N'-'), N', Event: ', ISNULL(event_name, N'-'),
                                      CASE WHEN event_type_id IS NULL THEN N' (no matching event type - select one on the Obligation Master)' ELSE N'' END, N'.')
                          ELSE N'' END);

/* =====================================================================
   Load
   ===================================================================== */
BEGIN TRY
BEGIN TRANSACTION;

    /* ---- 0. Evidence types -------------------------------------------- */
    IF @seed_evidence = 1
        INSERT GRAC_New.evidence_type_master(evidence_type_code, evidence_type_name, display_order, is_active, entered_by)
        OUTPUT N'Evidence type', N'inserted', inserted.evidence_type_name, NULL INTO @log(entity, action, item_key, detail)
        SELECT LEFT(UPPER(REPLACE(REPLACE(REPLACE(s.name, N' / ', N'_'), N' ', N'_'), N'/', N'_')), 52) + N'-103', s.name,
               ISNULL((SELECT MAX(display_order) FROM GRAC_New.evidence_type_master), 0) + ROW_NUMBER() OVER (ORDER BY s.name),
               1, @by
        FROM (SELECT DISTINCT evidence_type_name AS name FROM #evid) s
        WHERE NOT EXISTS (SELECT 1 FROM GRAC_New.evidence_type_master t WHERE LOWER(LTRIM(RTRIM(t.evidence_type_name))) = LOWER(s.name));

    UPDATE e SET evidence_type_id = (SELECT MIN(t.evidence_type_id) FROM GRAC_New.evidence_type_master t
                                     WHERE LOWER(LTRIM(RTRIM(t.evidence_type_name))) = LOWER(e.evidence_type_name) AND t.is_active = 1)
    FROM #evid e;
    IF EXISTS (SELECT 1 FROM #evid WHERE evidence_type_id IS NULL)
        OR EXISTS (SELECT 1 FROM (SELECT DISTINCT evidence_type_name AS name FROM #evid) s
                   WHERE (SELECT COUNT(*) FROM GRAC_New.evidence_type_master t
                          WHERE LOWER(LTRIM(RTRIM(t.evidence_type_name))) = LOWER(s.name) AND t.is_active = 1) > 1)
    BEGIN
        SELECT DISTINCT N'EVIDENCE_TYPE_MISSING_OR_DUPLICATE' AS Problem, evidence_type_name FROM #evid;
        THROW 60309, '103: an evidence type is missing / inactive or matches more than one active type.', 1;
    END


    /* ---- 0b. Event 'Others' ---------------------------------------------- */
    IF @seed_others_event = 1 AND EXISTS (SELECT 1 FROM #obl WHERE type_code = N'EventResponse'
                                          AND applies_to = N'Others' AND event_name = N'Others')
    BEGIN
        DECLARE @others_root BIGINT = (SELECT event_type_id FROM GRAC_New.event_type_master WHERE event_code = N'OTHERS');
        IF @others_root IS NULL
        BEGIN
            INSERT GRAC_New.event_type_master(parent_event_type_id, event_code, event_name, description, subject_entity, display_order, status, entered_by)
            VALUES(NULL, N'OTHERS', N'Others', N'Events that are not about a person or an asset.', NULL, 30, N'Active', @by);
            SET @others_root = SCOPE_IDENTITY();
            INSERT @log(entity, action, item_key, detail) VALUES(N'Event type', N'inserted', N'OTHERS (domain)', NULL);
        END
        ELSE IF EXISTS (SELECT 1 FROM GRAC_New.event_type_master WHERE event_type_id = @others_root AND status <> N'Active')
        BEGIN
            UPDATE GRAC_New.event_type_master SET status = N'Active', updated_by = @by, updated_dt = SYSUTCDATETIME() WHERE event_type_id = @others_root;
            INSERT @log(entity, action, item_key, detail) VALUES(N'Event type', N'reactivated', N'OTHERS (domain)', NULL);
        END

        IF NOT EXISTS (SELECT 1 FROM GRAC_New.event_type_master WHERE event_code = N'OTHERS_OTHERS')
        BEGIN
            INSERT GRAC_New.event_type_master(parent_event_type_id, event_code, event_name, description, subject_entity, display_order, status, entered_by)
            VALUES(@others_root, N'OTHERS_OTHERS', N'Others', N'Any other event; raised by hand.', NULL, 10, N'Active', @by);
            INSERT @log(entity, action, item_key, detail) VALUES(N'Event type', N'inserted', N'OTHERS_OTHERS (event)', NULL);
        END
        ELSE
            UPDATE GRAC_New.event_type_master SET status = N'Active', parent_event_type_id = @others_root, updated_by = @by, updated_dt = SYSUTCDATETIME()
            WHERE event_code = N'OTHERS_OTHERS' AND (status <> N'Active' OR parent_event_type_id IS NULL OR parent_event_type_id <> @others_root);

        -- resolve again now that the event exists
        UPDATE o SET event_type_id = ev.event_type_id
        FROM #obl o
        JOIN (SELECT leaf.event_type_id, leaf.event_name, root.event_name AS domain_name
              FROM GRAC_New.event_type_master leaf
              JOIN GRAC_New.event_type_master root ON root.event_type_id = leaf.parent_event_type_id
              WHERE leaf.status = N'Active' AND root.status = N'Active') ev
          ON ev.event_name = o.event_name AND ev.domain_name = o.applies_to
        WHERE o.type_code = N'EventResponse' AND o.event_type_id IS NULL;

        UPDATE #obl SET detail_remarks = CONCAT(N'Add-on workbook ', sheet_obligation_no, N'. Sheet Applies To: ', ISNULL(applies_to, N'-'),
                                                N', Event: ', ISNULL(event_name, N'-'),
                                                CASE WHEN event_type_id IS NULL THEN N' (no matching event type - select one on the Obligation Master)' ELSE N'' END, N'.')
        WHERE type_code = N'EventResponse';
    END

    /* ---- 1. Controls: lookup only (the add-on file does not change statements) */
    /* ---- 2. Practices --------------------------------------------------- */
    UPDATE r SET requirement_name = p.practice_name, requirement_statement = p.practice_statement,
                 objective = p.objective, keywords = p.keywords, status = N'Active',
                 updated_by = @by, updated_dt = SYSUTCDATETIME()
    OUTPUT N'Practice', CASE WHEN deleted.status <> N'Active' THEN N'reactivated+updated'
                             WHEN deleted.requirement_name <> inserted.requirement_name THEN N'renamed+updated' ELSE N'updated' END,
           inserted.requirement_code + N' ' + inserted.requirement_name,
           CASE WHEN deleted.requirement_name <> inserted.requirement_name THEN N'was: ' + deleted.requirement_name END
           INTO @log(entity, action, item_key, detail)
    FROM GRAC_New.requirement r JOIN #prac p ON p.requirement_id = r.requirement_id
    WHERE r.requirement_name <> p.practice_name OR r.requirement_statement <> p.practice_statement
       OR ISNULL(r.objective, N'') <> ISNULL(p.objective, N'') OR ISNULL(r.keywords, N'') <> ISNULL(p.keywords, N'')
       OR r.status <> N'Active';

    SELECT @next_pr = ISNULL(MAX(TRY_CONVERT(INT, SUBSTRING(requirement_code, 4, 50))), 0)
    FROM GRAC_New.requirement WITH (UPDLOCK, HOLDLOCK)
    WHERE requirement_code LIKE N'PR-[0-9]%' AND TRY_CONVERT(INT, SUBSTRING(requirement_code, 4, 50)) IS NOT NULL;

    UPDATE p SET new_code = CASE WHEN NOT EXISTS (SELECT 1 FROM GRAC_New.requirement r WHERE r.requirement_code = p.sheet_code)
                                 THEN p.sheet_code END
    FROM #prac p WHERE p.requirement_id IS NULL;
    ;WITH x AS (SELECT p.seq, rn = ROW_NUMBER() OVER (ORDER BY p.seq) FROM #prac p WHERE p.requirement_id IS NULL AND p.new_code IS NULL)
    UPDATE p SET new_code = CONCAT(N'PR-', FORMAT(@next_pr + x.rn, N'000')) FROM #prac p JOIN x ON x.seq = p.seq;
    -- a generated code must not collide with a sheet code used in this run
    IF EXISTS (SELECT new_code FROM #prac WHERE new_code IS NOT NULL GROUP BY new_code HAVING COUNT(*) > 1)
        THROW 60310, '103: generated Practice Code collides with a sheet code. Nothing was written.', 1;

    DECLARE @newprac TABLE(id BIGINT, name NVARCHAR(300), code NVARCHAR(100));
    INSERT GRAC_New.requirement(requirement_code, requirement_name, requirement_statement, objective, keywords, status, entered_by)
    OUTPUT inserted.requirement_id, inserted.requirement_name, inserted.requirement_code INTO @newprac
    SELECT p.new_code, p.practice_name, p.practice_statement, p.objective, p.keywords, N'Active', @by
    FROM #prac p WHERE p.requirement_id IS NULL ORDER BY p.seq;
    UPDATE p SET requirement_id = n.id FROM #prac p JOIN @newprac n ON n.name = p.practice_name;
    INSERT @log(entity, action, item_key, detail)
    SELECT N'Practice', N'inserted', n.code + N' ' + n.name,
           CASE WHEN n.code <> p.sheet_code THEN N'sheet code ' + p.sheet_code + N' was taken' END
    FROM @newprac n JOIN #prac p ON p.practice_name = n.name;

    IF EXISTS (SELECT 1 FROM GRAC_New.requirement GROUP BY requirement_code HAVING COUNT(*) > 1)
        THROW 60311, '103: duplicate requirement_code after the load. Rolled back.', 1;

    /* ---- 3. Practice -> Statement ---------------------------------------- */
    UPDATE m SET status = N'Active', updated_by = @by, updated_dt = SYSUTCDATETIME()
    OUTPUT N'Practice -> Statement', N'reactivated', CAST(inserted.requirement_id AS NVARCHAR(20)) + N' / ' + CAST(inserted.framework_statement_id AS NVARCHAR(20)), NULL
           INTO @log(entity, action, item_key, detail)
    FROM GRAC_New.framework_statement_requirement_map m
    JOIN #prac p ON p.requirement_id = m.requirement_id
    JOIN #prac_ctrl pc ON pc.practice_name = p.practice_name
    JOIN #stmt s ON s.control_no = pc.control_reference AND s.framework_statement_id = m.framework_statement_id
    WHERE m.status <> N'Active'
      AND NOT EXISTS (SELECT 1 FROM GRAC_New.framework_statement_requirement_map a
                      WHERE a.requirement_id = m.requirement_id AND a.framework_statement_id = m.framework_statement_id AND a.status = N'Active');

    INSERT GRAC_New.framework_statement_requirement_map(framework_statement_id, requirement_id, status, entered_by)
    OUTPUT N'Practice -> Statement', N'inserted', CAST(inserted.requirement_id AS NVARCHAR(20)) + N' / ' + CAST(inserted.framework_statement_id AS NVARCHAR(20)), NULL
           INTO @log(entity, action, item_key, detail)
    SELECT DISTINCT s.framework_statement_id, p.requirement_id, N'Active', @by
    FROM #prac_ctrl pc JOIN #prac p ON p.practice_name = pc.practice_name JOIN #stmt s ON s.control_no = pc.control_reference
    WHERE NOT EXISTS (SELECT 1 FROM GRAC_New.framework_statement_requirement_map m
                      WHERE m.framework_statement_id = s.framework_statement_id AND m.requirement_id = p.requirement_id);

    /* ---- 4. Obligations --------------------------------------------------- */
    UPDATE o SET requirement_id = p.requirement_id FROM #obl o JOIN #prac p ON p.practice_name = o.practice_name;

    UPDATE r SET requirement_id = o.requirement_id, release_id = @release_id, obligation_text = o.obligation_desc,
                 keywords = o.keywords, execution_frequency_id = o.exec_freq_id, remarks = o.remarks,
                 status = N'Active', status_id = ISNULL(@active_status_id, r.status_id),
                 updated_by = @by, updated_dt = SYSUTCDATETIME()
    OUTPUT N'Obligation', CASE WHEN deleted.status <> N'Active' THEN N'reactivated+updated'
                               WHEN deleted.requirement_id <> inserted.requirement_id THEN N'moved practice+updated' ELSE N'updated' END,
           inserted.obligation_name, NULL INTO @log(entity, action, item_key, detail)
    FROM GRAC_New.requirement_obligation r JOIN #obl o ON o.obligation_id = r.obligation_id
    WHERE (r.requirement_id <> o.requirement_id OR (r.requirement_id IS NULL AND o.requirement_id IS NOT NULL) OR (r.requirement_id IS NOT NULL AND o.requirement_id IS NULL)) OR (r.release_id <> @release_id OR (r.release_id IS NULL AND @release_id IS NOT NULL) OR (r.release_id IS NOT NULL AND @release_id IS NULL))
       OR ISNULL(r.obligation_text, N'') <> ISNULL(o.obligation_desc, N'') OR ISNULL(r.keywords, N'') <> ISNULL(o.keywords, N'')
       OR (r.execution_frequency_id <> o.exec_freq_id OR (r.execution_frequency_id IS NULL AND o.exec_freq_id IS NOT NULL) OR (r.execution_frequency_id IS NOT NULL AND o.exec_freq_id IS NULL)) OR ISNULL(r.remarks, N'') <> o.remarks OR r.status <> N'Active';

    DECLARE @newobl TABLE(id BIGINT, name NVARCHAR(500));
    INSERT GRAC_New.requirement_obligation
      (requirement_id, release_id, obligation_type_id, obligation_name, obligation_text,
       execution_frequency_id, retention_requirement, keywords, remarks, status_id, status, entered_by)
    OUTPUT inserted.obligation_id, inserted.obligation_name INTO @newobl
    SELECT o.requirement_id, @release_id, o.type_id, o.obligation_name, o.obligation_desc, o.exec_freq_id, NULL,
           o.keywords, o.remarks, @active_status_id, N'Active', @by
    FROM #obl o WHERE o.obligation_id IS NULL ORDER BY o.seq;
    UPDATE o SET obligation_id = n.id FROM #obl o JOIN @newobl n ON n.name = o.obligation_name;
    INSERT @log(entity, action, item_key, detail) SELECT N'Obligation', N'inserted', name, NULL FROM @newobl;

    /* ---- 5. Typed detail: update the active row, else insert -------------- */
    -- State (only when attribute, operator and value are all present)
    UPDATE x SET attribute = o.attribute, operator = o.operator, value = o.state_value, unit = o.unit, tolerance = o.tolerance,
                 remarks = o.detail_remarks, updated_by = @by, updated_dt = SYSUTCDATETIME()
    OUTPUT N'State rule', N'updated', o.obligation_name, NULL INTO @log(entity, action, item_key, detail)
    FROM GRAC_New.obligation_state_rule x JOIN #obl o ON o.obligation_id = x.obligation_id
    WHERE x.status = N'Active' AND o.type_code = N'State' AND o.attribute IS NOT NULL AND o.operator IS NOT NULL AND o.state_value IS NOT NULL
      AND (x.attribute <> o.attribute OR x.operator <> o.operator OR x.value <> o.state_value
           OR ISNULL(x.unit, N'') <> ISNULL(o.unit, N'') OR ISNULL(x.tolerance, N'') <> ISNULL(o.tolerance, N''));
    INSERT GRAC_New.obligation_state_rule(obligation_id, attribute, operator, value, unit, tolerance, remarks, status, entered_by)
    OUTPUT N'State rule', N'inserted', CAST(inserted.obligation_id AS NVARCHAR(20)), NULL INTO @log(entity, action, item_key, detail)
    SELECT o.obligation_id, o.attribute, o.operator, o.state_value, o.unit, o.tolerance, o.detail_remarks, N'Active', @by
    FROM #obl o
    WHERE o.type_code = N'State' AND o.attribute IS NOT NULL AND o.operator IS NOT NULL AND o.state_value IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM GRAC_New.obligation_state_rule x WHERE x.obligation_id = o.obligation_id AND x.status = N'Active');

    -- Execution
    UPDATE x SET action = o.action, execution_frequency_id = o.exec_freq_id, remarks = o.detail_remarks,
                 updated_by = @by, updated_dt = SYSUTCDATETIME()
    OUTPUT N'Execution spec', N'updated', o.obligation_name, NULL INTO @log(entity, action, item_key, detail)
    FROM GRAC_New.obligation_execution_spec x JOIN #obl o ON o.obligation_id = x.obligation_id
    WHERE x.status = N'Active' AND o.type_code = N'Execution'
      AND (x.action <> o.action OR (x.execution_frequency_id <> o.exec_freq_id OR (x.execution_frequency_id IS NULL AND o.exec_freq_id IS NOT NULL) OR (x.execution_frequency_id IS NOT NULL AND o.exec_freq_id IS NULL)));
    INSERT GRAC_New.obligation_execution_spec(obligation_id, action, execution_frequency_id, remarks, status, entered_by)
    OUTPUT N'Execution spec', N'inserted', CAST(inserted.obligation_id AS NVARCHAR(20)), NULL INTO @log(entity, action, item_key, detail)
    SELECT o.obligation_id, o.action, o.exec_freq_id, o.detail_remarks, N'Active', @by
    FROM #obl o WHERE o.type_code = N'Execution'
      AND NOT EXISTS (SELECT 1 FROM GRAC_New.obligation_execution_spec x WHERE x.obligation_id = o.obligation_id AND x.status = N'Active');

    -- Assurance (Scheduled)
    UPDATE x SET verification_method = o.verification_method, assurance_frequency_id = o.assur_freq_id, trigger_mode = N'Scheduled',
                 event_type_id = NULL, sla_days = NULL, remarks = o.detail_remarks, updated_by = @by, updated_dt = SYSUTCDATETIME()
    OUTPUT N'Assurance spec', N'updated', o.obligation_name, NULL INTO @log(entity, action, item_key, detail)
    FROM GRAC_New.obligation_assurance_spec x JOIN #obl o ON o.obligation_id = x.obligation_id
    WHERE x.status = N'Active' AND o.type_code = N'Assurance'
      AND (x.verification_method <> o.verification_method OR (x.assurance_frequency_id <> o.assur_freq_id OR (x.assurance_frequency_id IS NULL AND o.assur_freq_id IS NOT NULL) OR (x.assurance_frequency_id IS NOT NULL AND o.assur_freq_id IS NULL))
           OR ISNULL(x.trigger_mode, N'') <> N'Scheduled');
    INSERT GRAC_New.obligation_assurance_spec(obligation_id, verification_method, assurance_frequency_id, trigger_mode, remarks, status, entered_by)
    OUTPUT N'Assurance spec', N'inserted', CAST(inserted.obligation_id AS NVARCHAR(20)), NULL INTO @log(entity, action, item_key, detail)
    SELECT o.obligation_id, o.verification_method, o.assur_freq_id, N'Scheduled', o.detail_remarks, N'Active', @by
    FROM #obl o WHERE o.type_code = N'Assurance'
      AND NOT EXISTS (SELECT 1 FROM GRAC_New.obligation_assurance_spec x WHERE x.obligation_id = o.obligation_id AND x.status = N'Active');

    -- Event Response (an event already chosen on screen is kept when the sheet has none)
    UPDATE x SET response_action = o.response_action, event_type_id = ISNULL(o.event_type_id, x.event_type_id),
                 remarks = o.detail_remarks, updated_by = @by, updated_dt = SYSUTCDATETIME()
    OUTPUT N'Event response', N'updated', o.obligation_name, NULL INTO @log(entity, action, item_key, detail)
    FROM GRAC_New.obligation_event_response x JOIN #obl o ON o.obligation_id = x.obligation_id
    WHERE x.status = N'Active' AND o.type_code = N'EventResponse'
      AND (x.response_action <> o.response_action OR (o.event_type_id IS NOT NULL AND (x.event_type_id <> o.event_type_id OR (x.event_type_id IS NULL AND o.event_type_id IS NOT NULL) OR (x.event_type_id IS NOT NULL AND o.event_type_id IS NULL))));
    INSERT GRAC_New.obligation_event_response(obligation_id, trigger_event, response_action, event_type_id, sla_days, remarks, status, entered_by)
    OUTPUT N'Event response', N'inserted', CAST(inserted.obligation_id AS NVARCHAR(20)), NULL INTO @log(entity, action, item_key, detail)
    SELECT o.obligation_id, NULL, o.response_action, o.event_type_id, NULL, o.detail_remarks, N'Active', @by
    FROM #obl o WHERE o.type_code = N'EventResponse'
      AND NOT EXISTS (SELECT 1 FROM GRAC_New.obligation_event_response x WHERE x.obligation_id = o.obligation_id AND x.status = N'Active');

    -- Constraint
    UPDATE x SET prohibited_condition = o.prohibited_condition, remarks = o.detail_remarks, updated_by = @by, updated_dt = SYSUTCDATETIME()
    OUTPUT N'Constraint rule', N'updated', o.obligation_name, NULL INTO @log(entity, action, item_key, detail)
    FROM GRAC_New.obligation_constraint_rule x JOIN #obl o ON o.obligation_id = x.obligation_id
    WHERE x.status = N'Active' AND o.type_code = N'Constraint' AND x.prohibited_condition <> o.prohibited_condition;
    INSERT GRAC_New.obligation_constraint_rule(obligation_id, prohibited_condition, remarks, status, entered_by)
    OUTPUT N'Constraint rule', N'inserted', CAST(inserted.obligation_id AS NVARCHAR(20)), NULL INTO @log(entity, action, item_key, detail)
    SELECT o.obligation_id, o.prohibited_condition, o.detail_remarks, N'Active', @by
    FROM #obl o WHERE o.type_code = N'Constraint'
      AND NOT EXISTS (SELECT 1 FROM GRAC_New.obligation_constraint_rule x WHERE x.obligation_id = o.obligation_id AND x.status = N'Active');

    /* ---- 6. Evidence ------------------------------------------------------ */
    UPDATE e SET obligation_id = o.obligation_id FROM #evid e JOIN #obl o ON o.sheet_obligation_no = e.sheet_obligation_no;

    UPDATE x SET evidence_cadence = e.evidence_cadence, frequency_id = e.frequency_id, remarks = e.evidence_details,
                 updated_by = @by, updated_dt = SYSUTCDATETIME()
    OUTPUT N'Evidence', N'updated', CAST(inserted.obligation_id AS NVARCHAR(20)) + N' / ' + e.evidence_type_name, NULL
           INTO @log(entity, action, item_key, detail)
    FROM GRAC_New.requirement_obligation_evidence x
    JOIN #evid e ON e.obligation_id = x.obligation_id AND e.evidence_type_id = x.evidence_type_id
    WHERE x.status = N'Active'
      AND (ISNULL(x.evidence_cadence, N'') <> e.evidence_cadence OR (x.frequency_id <> e.frequency_id OR (x.frequency_id IS NULL AND e.frequency_id IS NOT NULL) OR (x.frequency_id IS NOT NULL AND e.frequency_id IS NULL))
           OR ISNULL(x.remarks, N'') <> ISNULL(e.evidence_details, N''));

    INSERT GRAC_New.requirement_obligation_evidence
      (obligation_id, evidence_type_id, frequency_id, retention_requirement, remarks, evidence_cadence, status_id, status, entered_by)
    OUTPUT N'Evidence', N'inserted', CAST(inserted.obligation_id AS NVARCHAR(20)) + N' / ' + CAST(inserted.evidence_type_id AS NVARCHAR(20)), NULL
           INTO @log(entity, action, item_key, detail)
    SELECT e.obligation_id, e.evidence_type_id, e.frequency_id, NULL, e.evidence_details, e.evidence_cadence, @active_status_id, N'Active', @by
    FROM #evid e
    WHERE NOT EXISTS (SELECT 1 FROM GRAC_New.requirement_obligation_evidence x
                      WHERE x.obligation_id = e.obligation_id AND x.evidence_type_id = e.evidence_type_id AND x.status = N'Active')
    ORDER BY e.seq;

    /* ---- 7. Obligation -> Statement, and the matrix cell ------------------ */
    UPDATE m SET status = N'Active', updated_by = @by, updated_dt = SYSUTCDATETIME()
    OUTPUT N'Obligation -> Statement', N'reactivated', CAST(inserted.obligation_id AS NVARCHAR(20)), NULL INTO @log(entity, action, item_key, detail)
    FROM GRAC_New.obligation_framework_statement_map m
    JOIN #obl o ON o.obligation_id = m.obligation_id
    JOIN #stmt s ON s.control_no = o.control_reference AND s.framework_statement_id = m.framework_statement_id
    WHERE m.status <> N'Active';
    INSERT GRAC_New.obligation_framework_statement_map(obligation_id, framework_statement_id, status, entered_by)
    OUTPUT N'Obligation -> Statement', N'inserted', CAST(inserted.obligation_id AS NVARCHAR(20)), NULL INTO @log(entity, action, item_key, detail)
    SELECT o.obligation_id, s.framework_statement_id, N'Active', @by
    FROM #obl o JOIN #stmt s ON s.control_no = o.control_reference
    WHERE NOT EXISTS (SELECT 1 FROM GRAC_New.obligation_framework_statement_map m
                      WHERE m.obligation_id = o.obligation_id AND m.framework_statement_id = s.framework_statement_id);

    INSERT GRAC_New.obligation_requirement_release_map(obligation_id, requirement_id, release_id, framework_statement_id, status, entered_by)
    OUTPUT N'Obligation -> Practice/Release', N'inserted', CAST(inserted.obligation_id AS NVARCHAR(20)), NULL INTO @log(entity, action, item_key, detail)
    SELECT o.obligation_id, o.requirement_id, @release_id, s.framework_statement_id, N'Active', @by
    FROM #obl o JOIN #stmt s ON s.control_no = o.control_reference
    WHERE NOT EXISTS (SELECT 1 FROM GRAC_New.obligation_requirement_release_map m
                      WHERE m.obligation_id = o.obligation_id AND m.requirement_id = o.requirement_id
                        AND m.release_id = @release_id AND m.framework_statement_id = s.framework_statement_id AND m.status = N'Active');

    /* ---- 8. Rows of THESE practices / obligations the sheet does not list (report only) */
    DECLARE @unl TABLE(entity NVARCHAR(60), item_key NVARCHAR(600));

    INSERT @unl SELECT N'Practice -> Statement', r.requirement_code + N' -> ' + f.statement_reference
    FROM GRAC_New.framework_statement_requirement_map m
    JOIN #prac p ON p.requirement_id = m.requirement_id
    JOIN GRAC_New.requirement r ON r.requirement_id = m.requirement_id
    JOIN GRAC_New.framework_statement f ON f.framework_statement_id = m.framework_statement_id
    WHERE m.status = N'Active'
      AND NOT EXISTS (SELECT 1 FROM #prac_ctrl pc JOIN #stmt s ON s.control_no = pc.control_reference
                      WHERE pc.practice_name = p.practice_name AND s.framework_statement_id = m.framework_statement_id);

    INSERT @unl SELECT N'Evidence', o.obligation_name + N' / ' + t.evidence_type_name
    FROM GRAC_New.requirement_obligation_evidence x
    JOIN #obl o ON o.obligation_id = x.obligation_id
    JOIN GRAC_New.evidence_type_master t ON t.evidence_type_id = x.evidence_type_id
    WHERE x.status = N'Active'
      AND NOT EXISTS (SELECT 1 FROM #evid e WHERE e.obligation_id = x.obligation_id AND e.evidence_type_id = x.evidence_type_id);

    INSERT @unl SELECT N'Obligation -> Statement', o.obligation_name + N' -> ' + f.statement_reference
    FROM GRAC_New.obligation_framework_statement_map m
    JOIN #obl o ON o.obligation_id = m.obligation_id
    JOIN GRAC_New.framework_statement f ON f.framework_statement_id = m.framework_statement_id
    WHERE m.status = N'Active'
      AND NOT EXISTS (SELECT 1 FROM #stmt s WHERE s.control_no = o.control_reference AND s.framework_statement_id = m.framework_statement_id);

    INSERT @unl SELECT N'Obligation -> Practice/Release', o.obligation_name + N' -> ' + r.requirement_code + N' / ' + f.statement_reference
    FROM GRAC_New.obligation_requirement_release_map m
    JOIN #obl o ON o.obligation_id = m.obligation_id
    JOIN GRAC_New.requirement r ON r.requirement_id = m.requirement_id
    JOIN GRAC_New.framework_statement f ON f.framework_statement_id = m.framework_statement_id
    WHERE m.status = N'Active'
      AND NOT (m.requirement_id = o.requirement_id AND m.release_id = @release_id
               AND m.framework_statement_id = (SELECT s.framework_statement_id FROM #stmt s WHERE s.control_no = o.control_reference));
    /* ---- Report ----------------------------------------------------------- */
    SELECT Mode = CASE WHEN @commit = 1 THEN N'DONE' ELSE N'PREVIEW' END, entity, action, rows_ = COUNT(*)
    FROM @log GROUP BY entity, action ORDER BY MIN(ord);

    SELECT Report = N'PRACTICE_CHANGES', entity, action, item_key, detail
    FROM @log WHERE entity IN (N'Practice', N'Statement', N'Obligation') AND action <> N'updated' ORDER BY ord;

    SELECT Report = N'UNLISTED_IN_DB', u.entity, u.item_key, action = N'left as is (report only)'
    FROM @unl u ORDER BY u.entity, u.item_key;

    SELECT Report = N'NEEDS_ATTENTION', o.sheet_obligation_no, o.obligation_name, o.type_code,
           issue = CASE WHEN o.type_code = N'State' THEN N'No attribute / operator / value in the sheet - no state rule written'
                        ELSE CONCAT(N'Event "', o.applies_to, N' / ', o.event_name, N'" has no event type') END
    FROM #obl o
    WHERE (o.type_code = N'State' AND (o.attribute IS NULL OR o.operator IS NULL OR o.state_value IS NULL))
       OR (o.type_code = N'EventResponse' AND o.event_type_id IS NULL)
    ORDER BY o.seq;

    SELECT Report = N'EVIDENCE_MERGED', sheet_obligation_no, evidence_type_name, sheet_evidence_nos FROM #evid WHERE sheet_rows > 1;

    IF @commit = 1 BEGIN COMMIT TRANSACTION; PRINT N'103: add-on practices loaded (insert / update) and COMMITTED.'; END
    ELSE           BEGIN ROLLBACK TRANSACTION; PRINT N'103: PREVIEW only - rolled back. Set @commit = 1 to keep it.'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT N'103: FAILED - rolled back, nothing written.';
    THROW;
END CATCH;
GO
