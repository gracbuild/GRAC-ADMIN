/* =====================================================================
   065 rollback -- remove the ISO/IEC 27002:2022 Practices

   Removes the 384 Practices 065 created and their Statement links.

   RUN 066's ROLLBACK FIRST. Obligations point at these Practices, and
   retiring a Practice that still carries active Obligations leaves those
   Obligations under a parent no screen will show. This script refuses
   while any of its Practices still has one, and names them.

   WHAT "REMOVE" MEANS
   -------------------
   Retire, not delete: status = 'Retired' on the Practice and its
   Statement links, as cm_manage_repository does for an interactive
   Retire. requirement_id is referenced from obligation mappings, control
   maps and audit history; deleting would break trails meant to survive.
   Set @hard_delete = 1 only on a scratch database.

   HOW THE ROWS ARE IDENTIFIED
   ---------------------------
   By Practice Name, from the list 065 loaded -- generated from the same
   workbook so it cannot drift. Not by code (assigned at load time, and
   different per database) and not by date (which would sweep up anything
   else saved that day).

   Safe to re-run. ASCII-only, UTF-8 with BOM.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID('tempdb..#undo_prac') IS NOT NULL DROP TABLE #undo_prac;
GO

BEGIN TRY
BEGIN TRANSACTION;

DECLARE @by          NVARCHAR(100) = N'build@grac.in';
DECLARE @hard_delete BIT           = 0;
DECLARE @retired_map INT = 0, @retired_prac INT = 0;
DECLARE @blocking NVARCHAR(4000), @error NVARCHAR(4000);

CREATE TABLE #undo_prac(practice_name NVARCHAR(300) NOT NULL PRIMARY KEY);

INSERT #undo_prac(practice_name) VALUES
 (N'Information security policy definition and approval'),
 (N'Topic-specific policy development and approval'),
 (N'Security policy publication and communication'),
 (N'Policy acknowledgement collection'),
 (N'Security policy review and update'),
 (N'Policy exception and exemption management'),
 (N'Information security roles and responsibilities definition'),
 (N'Information security role appointment and succession'),
 (N'Delegated security task oversight'),
 (N'Information security role competence management'),
 (N'Segregation of duties rule set and role design'),
 (N'Segregation of duties check at access provisioning'),
 (N'Maker-checker enforcement in workflows'),
 (N'Segregation of duties conflict detection and treatment'),
 (N'Management security leadership and oversight'),
 (N'Information security resource planning'),
 (N'Role-based security expectation guidelines'),
 (N'Pre-access information security briefing'),
 (N'Confidential security violation reporting'),
 (N'Authority contact management'),
 (N'Regulatory incident notification'),
 (N'Regulatory expectation monitoring'),
 (N'Special interest group membership management'),
 (N'Security information sharing with external communities'),
 (N'Threat intelligence requirements and source management'),
 (N'Threat intelligence collection and analysis'),
 (N'Threat intelligence reporting'),
 (N'Threat intelligence operationalisation'),
 (N'Project security screening and planning'),
 (N'Project security requirements definition'),
 (N'Project security risk management'),
 (N'Project security stage-gate review'),
 (N'Asset inventory maintenance'),
 (N'Asset ownership assignment'),
 (N'Asset owner periodic review'),
 (N'Acceptable use rules'),
 (N'Information handling procedures by classification'),
 (N'Asset custody and return'),
 (N'Departure information protection'),
 (N'Knowledge handover'),
 (N'Information classification scheme'),
 (N'Information classification and reclassification'),
 (N'Information labelling procedures'),
 (N'Information label application'),
 (N'Information transfer rules'),
 (N'Information transfer agreements'),
 (N'Electronic information transfer protection'),
 (N'Physical media transfer control'),
 (N'Verbal information protection'),
 (N'Access control policy'),
 (N'System access control rules'),
 (N'Identity establishment'),
 (N'Shared and non-human identity control'),
 (N'Identity deactivation'),
 (N'Identity records and change management'),
 (N'Authentication information allocation'),
 (N'Password management system configuration'),
 (N'Secret authentication information safekeeping'),
 (N'Authentication information compromise response and rotation'),
 (N'Access rights provisioning'),
 (N'Access rights modification and removal'),
 (N'Access rights review'),
 (N'Supplier security policy'),
 (N'Supplier security assessment and onboarding'),
 (N'Supplier exit and contingency'),
 (N'Supplier security requirements baseline'),
 (N'Supplier agreement security terms'),
 (N'External agreement register and review'),
 (N'ICT acquisition security requirements'),
 (N'ICT product integrity and acceptance'),
 (N'Critical ICT component supply chain oversight'),
 (N'ICT component life cycle management'),
 (N'Supplier service performance monitoring'),
 (N'Periodic supplier security evaluation'),
 (N'Supplier change management'),
 (N'Supplier deficiency management'),
 (N'Cloud security policy'),
 (N'Cloud service responsibility and exit readiness'),
 (N'Cloud tenancy security configuration'),
 (N'Cloud data residency control'),
 (N'Incident management framework'),
 (N'Incident roles and competence'),
 (N'Event reporting channel and procedures'),
 (N'Incident record keeping and reporting'),
 (N'Event categorisation and prioritisation scheme'),
 (N'Event assessment and decision'),
 (N'Incident response procedures'),
 (N'Incident containment and recovery'),
 (N'Incident communication and coordination'),
 (N'Incident closure and post-incident analysis'),
 (N'Incident data quantification and monitoring'),
 (N'Incident-driven control and risk improvement'),
 (N'Incident-driven plan and awareness improvement'),
 (N'Evidence management procedures'),
 (N'Evidence integrity and chain of custody'),
 (N'Forensic competence and tooling'),
 (N'Cross-border evidence entitlement'),
 (N'Security requirements in business continuity'),
 (N'Security controls in continuity plans'),
 (N'Continuity security testing and review'),
 (N'ICT continuity requirements from business impact analysis'),
 (N'ICT continuity strategy and plans'),
 (N'ICT continuity organisation'),
 (N'ICT continuity exercising'),
 (N'Legal and regulatory requirements register'),
 (N'Contractual security requirements identification'),
 (N'Requirements applied in security decisions'),
 (N'Cryptographic compliance'),
 (N'Intellectual property rights policy and procedures'),
 (N'Software and licence asset management'),
 (N'Authorised software control'),
 (N'Third-party content and data rights compliance'),
 (N'Records management framework and retention schedule'),
 (N'Record identification, retrieval and disposal'),
 (N'Long-term readability of electronic records'),
 (N'Records storage media care'),
 (N'Privacy and PII protection policy and procedures'),
 (N'Privacy responsibility and guidance'),
 (N'Technical and organisational measures for PII'),
 (N'Independent review programme'),
 (N'Change-triggered independent review'),
 (N'Review reporting and corrective action'),
 (N'Compliance review method definition'),
 (N'Regular compliance review'),
 (N'Non-compliance correction'),
 (N'Compliance records and reporting'),
 (N'Operating procedure identification and authoring'),
 (N'Operating procedure control and currency'),
 (N'Consistent system management'),
 (N'Screening framework and criteria'),
 (N'Candidate background verification'),
 (N'Enhanced verification for sensitive and security roles'),
 (N'Screening exceptions and ongoing suitability'),
 (N'Employment security terms'),
 (N'Pre-employment communication and agreement'),
 (N'Employment terms currency and post-employment duties'),
 (N'Awareness, education and training programme'),
 (N'Awareness content coverage'),
 (N'Role-based education and training'),
 (N'Awareness delivery and effectiveness'),
 (N'Disciplinary process for security violations'),
 (N'Violation verification before disciplinary action'),
 (N'Disciplinary case handling and confidentiality'),
 (N'Deterrence and positive recognition'),
 (N'Post-employment responsibilities definition'),
 (N'Termination and change process execution'),
 (N'Communication of departures and changes'),
 (N'Confidentiality agreement terms'),
 (N'Confidentiality agreement execution'),
 (N'Confidentiality agreement review and enforcement'),
 (N'Remote working policy'),
 (N'Remote working authorisation and equipment'),
 (N'Remote working environment protection'),
 (N'Remote working training, monitoring and termination'),
 (N'Event reporting responsibility and awareness'),
 (N'Accessible reporting mechanism'),
 (N'Reporting without investigation by the reporter'),
 (N'Security perimeter definition'),
 (N'Perimeter physical soundness'),
 (N'Fire door and perimeter integrity assurance'),
 (N'Perimeter strengthening under increased threat'),
 (N'Physical access rights management'),
 (N'Entry point control and identification'),
 (N'Physical access logging and key management'),
 (N'Visitor management'),
 (N'Delivery and loading area control'),
 (N'Siting of critical facilities'),
 (N'Facility discretion and signage'),
 (N'Prevention of visual and audible exposure'),
 (N'Restriction of facility location information'),
 (N'Physical surveillance and intruder detection'),
 (N'Monitoring system protection and confidentiality'),
 (N'Monitoring system testing'),
 (N'Lawful monitoring and recording'),
 (N'Physical and environmental threat assessment'),
 (N'Site location and construction considerations'),
 (N'Environmental protection systems'),
 (N'Screening for explosives and weapons, and secure storage'),
 (N'Secure area working rules'),
 (N'Secure area discretion and supervision'),
 (N'Recording and endpoint device control in secure areas'),
 (N'Emergency procedures in secure areas'),
 (N'Equipment siting and positioning'),
 (N'Equipment protection against physical and environmental threats'),
 (N'Environmental conditions monitoring and area conduct'),
 (N'Protection against electromagnetic emanation'),
 (N'Clear desk and clear screen policy'),
 (N'Securing information and media when unattended'),
 (N'Protecting unattended devices and screens'),
 (N'Controlling output, displays and on-screen exposure'),
 (N'Final sweep when vacating facilities'),
 (N'Authorisation of off-premises device use'),
 (N'Protection of devices and media taken off premises'),
 (N'Removal authorisation and custody off premises'),
 (N'Protection of permanently installed off-premises equipment'),
 (N'Removable storage media policy and registration'),
 (N'Media storage, protection and refresh'),
 (N'Media port control and transfer monitoring'),
 (N'Media removal authorisation and physical transport'),
 (N'Secure reuse and disposal of storage media'),
 (N'Assessment of damaged media'),
 (N'Supporting utilities identification and maintenance'),
 (N'Utility capacity appraisal, inspection and testing'),
 (N'Utility resilience and network separation'),
 (N'Emergency provisions for utility failure'),
 (N'Cable routing and physical protection'),
 (N'Additional cabling controls for sensitive and critical systems'),
 (N'Cable inspection and technical sweeps'),
 (N'Cable labelling and specialist advice'),
 (N'Equipment maintenance programme'),
 (N'Maintenance authorisation and supervision'),
 (N'Maintenance records and fault history'),
 (N'Equipment removal for maintenance and return to service'),
 (N'Verification of equipment before disposal or re-use'),
 (N'Destruction or non-retrievable erasure of information'),
 (N'Removal of identifying labels and markings'),
 (N'Removal of security controls when leaving premises'),
 (N'User endpoint device policy'),
 (N'Enforced endpoint configuration'),
 (N'User responsibilities for endpoint devices'),
 (N'Theft or loss of a user endpoint device'),
 (N'Use of personal devices'),
 (N'Wireless connection configuration and bandwidth'),
 (N'Privileged access identification and authorisation'),
 (N'Privileged identity separation and awareness'),
 (N'Privileged authentication and time-limited elevation'),
 (N'Privileged access logging and review'),
 (N'Technical enforcement of access restriction'),
 (N'Anonymous and unknown identity restriction'),
 (N'Isolation of sensitive applications and data'),
 (N'Dynamic access management for high-value information'),
 (N'Source code and development asset access control'),
 (N'Central source code management and controlled developer access'),
 (N'Authorised change to source code'),
 (N'Source code audit logging and published code integrity'),
 (N'Authentication technique selection by classification'),
 (N'Multi-factor and adaptive authentication'),
 (N'Biometric authentication safeguards'),
 (N'Secure log-on procedure design'),
 (N'Log-on event detection and user notification'),
 (N'Session inactivity and duration limits'),
 (N'Capacity requirements identification'),
 (N'Resource monitoring, tuning and detection'),
 (N'Capacity stress testing'),
 (N'Capacity projection and action'),
 (N'Capacity management planning for mission critical systems'),
 (N'Malware detection and repair tooling'),
 (N'Scanning of incoming content and stored systems'),
 (N'Preventive controls around malware entry'),
 (N'Malware protection procedures, responsibilities and recovery'),
 (N'Malware awareness and threat information'),
 (N'Vulnerability management roles and information sources'),
 (N'Vulnerability identification through scanning and testing'),
 (N'Vulnerability reporting and disclosure'),
 (N'Vulnerability evaluation and prioritisation'),
 (N'Software update and remediation management'),
 (N'Alternative controls where no update can be applied'),
 (N'Vulnerability process logging, evaluation and alignment'),
 (N'Configuration management process and enforcement'),
 (N'Secure configuration templates'),
 (N'Configuration recording and change control'),
 (N'Configuration monitoring and deviation correction'),
 (N'Protection of configuration templates and records'),
 (N'Deletion when information is no longer required'),
 (N'Deletion method selection and execution'),
 (N'Evidence and records of deletion'),
 (N'Deletion by third parties and cloud services'),
 (N'Deletion from devices and equipment leaving the organisation'),
 (N'Selection of masking, pseudonymization and anonymization'),
 (N'Verification that data is adequately de-identified'),
 (N'Masking design in applications and queries'),
 (N'Governing the use of masked and de-identified data'),
 (N'Identification of information to protect and leakage channels'),
 (N'Data leakage prevention tooling'),
 (N'Restriction and approval of data export'),
 (N'Protection of backed-up sensitive information'),
 (N'Legal basis and limits of leakage monitoring'),
 (N'Deception measures against adversary intelligence'),
 (N'Backup policy and facilities'),
 (N'Backup plan design'),
 (N'Backup execution monitoring'),
 (N'Backup and restoration testing'),
 (N'Backup of information in cloud services'),
 (N'Backup retention and expiry'),
 (N'Availability requirements and redundant architecture'),
 (N'Activation procedures for redundant components'),
 (N'Security equivalence of redundant facilities'),
 (N'Redundancy implementation options'),
 (N'Failover testing'),
 (N'Logging policy and event content'),
 (N'Events selected for logging'),
 (N'Protection and retention of logs'),
 (N'Privacy and disclosure of log content'),
 (N'Log analysis'),
 (N'Supporting monitoring activities and correlation'),
 (N'Log management tooling and cloud responsibilities'),
 (N'Monitoring scope and inclusions'),
 (N'Baseline of normal behaviour'),
 (N'Anomalous behaviour detection'),
 (N'Continuous monitoring tooling and capability'),
 (N'Alerting, response and false positive handling'),
 (N'Time requirements and standard reference time'),
 (N'Reference clock and synchronization protocols'),
 (N'Clock monitoring across cloud and on-premises services'),
 (N'Identification and reduction of privileged utility programs'),
 (N'Authorisation and control of utility program use'),
 (N'Segregation of utility programs'),
 (N'Logging of utility program use'),
 (N'Controlled installation and update of operational software'),
 (N'Archiving of superseded software versions'),
 (N'Version currency and supportability'),
 (N'Control of externally supplied software components'),
 (N'Supplier involvement in software installation'),
 (N'Rules on software users may install'),
 (N'Network management responsibilities and documentation'),
 (N'Protection of data in transit across networks'),
 (N'Control of connection to the network'),
 (N'Network logging, monitoring and isolation under attack'),
 (N'Security of virtualized networks'),
 (N'Identification and implementation of network service security measures'),
 (N'Assurance over network service providers'),
 (N'Rules on the use of networks and network services'),
 (N'Security features of network services'),
 (N'Network domain definition and segregation'),
 (N'Domain perimeters and gateway control'),
 (N'Segregation of wireless networks'),
 (N'Segregation of networks extending beyond the organisation'),
 (N'Rules for safe and appropriate use of online resources'),
 (N'Identification and blocking of website categories'),
 (N'Web filtering techniques'),
 (N'Training on the use of online resources'),
 (N'Cryptography policy and approved algorithms'),
 (N'Legal and operational constraints on cryptography'),
 (N'Key management system and processes'),
 (N'Protection of keys and key equipment'),
 (N'Cryptography applied to its security objective'),
 (N'Secure development rules'),
 (N'Application of the rules across all development activity'),
 (N'Assurance over outsourced development'),
 (N'Identification and specification of application security requirements'),
 (N'Security requirements for transactional services'),
 (N'Security requirements for electronic ordering and payment applications'),
 (N'Approval of application security requirements'),
 (N'Security engineering principles established and documented'),
 (N'Analysis and context within the engineering principles'),
 (N'Secure engineering in practice'),
 (N'Zero trust principles'),
 (N'Engineering principles in outsourced development and their review'),
 (N'Resilience, segregation and tamper resistance techniques'),
 (N'Secure coding governance and baseline'),
 (N'Planning and prerequisites before coding'),
 (N'Practices during coding'),
 (N'Evaluation before software is made operational'),
 (N'Review and maintenance after code is operational'),
 (N'Use of external tools and libraries'),
 (N'Modification of software packages'),
 (N'Protection of security-relevant and interpreted code'),
 (N'Security testing within development'),
 (N'Test planning and proportionality'),
 (N'Automated testing tools and remediation verification'),
 (N'Independent acceptance testing for in-house development'),
 (N'Evaluation of outsourced development and purchased components'),
 (N'Test environments and meta-testing'),
 (N'Direction, monitoring and review of outsourced development'),
 (N'Contractual and ownership position for outsourced development'),
 (N'Threat model and development environment requirements provided to the developer'),
 (N'Evidence and acceptance of outsourced deliverables'),
 (N'Separation of environments and deployment rules'),
 (N'Testing outside production and removal of development tools'),
 (N'Protection of development and testing environments'),
 (N'Segregation between development and production change'),
 (N'Sensitive information and blurred or specialised environments'),
 (N'Change management rules and documented procedures'),
 (N'Planning, authorisation and communication of changes'),
 (N'Testing, implementation and fall-back'),
 (N'Change records and consequential documentation'),
 (N'Scope of change control across the production environment'),
 (N'Selection of test information'),
 (N'Controls over copies of operational information used for testing'),
 (N'Secure storage and restricted use of test information'),
 (N'Planning and agreement of audit and assurance activity'),
 (N'Read-only access and controlled handling of extracted files'),
 (N'Security of the devices used for audit access and logging of that access'),
 (N'Audit testing on development and test systems');

-- ---------------------------------------------------------------
-- Blocking check: Obligations still attached
-- ---------------------------------------------------------------
IF EXISTS(SELECT 1 FROM #undo_prac u
          JOIN GRAC_New.requirement r ON r.requirement_name = u.practice_name
          JOIN GRAC_New.obligation_requirement_release_map m
            ON m.requirement_id = r.requirement_id AND m.status = N'Active')
BEGIN
  SET @blocking = CAST((SELECT COUNT(DISTINCT r.requirement_id)
                        FROM #undo_prac u
                        JOIN GRAC_New.requirement r ON r.requirement_name = u.practice_name
                        JOIN GRAC_New.obligation_requirement_release_map m
                          ON m.requirement_id = r.requirement_id AND m.status = N'Active')
                       AS NVARCHAR(20));
  SET @error = CONCAT(N'065 rollback stopped: ', @blocking,
                      N' of these Practices still carry active Obligations. Run 066_iso_27002_obligations_rollback.sql first.');
  THROW 50712, @error, 1;
END

IF @hard_delete = 1
BEGIN
  DELETE m FROM GRAC_New.framework_statement_requirement_map m
    JOIN GRAC_New.requirement r ON r.requirement_id = m.requirement_id
    JOIN #undo_prac u ON u.practice_name = r.requirement_name;
  SET @retired_map = @@ROWCOUNT;
  DELETE r FROM GRAC_New.requirement r
    JOIN #undo_prac u ON u.practice_name = r.requirement_name;
  SET @retired_prac = @@ROWCOUNT;
END
ELSE
BEGIN
  UPDATE m SET status = N'Retired', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.framework_statement_requirement_map m
  JOIN GRAC_New.requirement r ON r.requirement_id = m.requirement_id
  JOIN #undo_prac u ON u.practice_name = r.requirement_name
  WHERE m.status = N'Active';
  SET @retired_map = @@ROWCOUNT;

  UPDATE r SET status = N'Retired', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.requirement r
  JOIN #undo_prac u ON u.practice_name = r.requirement_name
  WHERE r.status <> N'Retired';
  SET @retired_prac = @@ROWCOUNT;
END

COMMIT TRANSACTION;

PRINT CONCAT(N'065 rollback complete. Practices ',
             CASE WHEN @hard_delete = 1 THEN N'deleted: ' ELSE N'retired: ' END, @retired_prac,
             N'; Statement links ',
             CASE WHEN @hard_delete = 1 THEN N'deleted: ' ELSE N'retired: ' END, @retired_map, N'.');

-- Names not found at all. Expected empty on a database 065 ran against;
-- a full list means this was pointed at the wrong database.
SELECT Section = N'Not found', u.practice_name
FROM #undo_prac u
WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.requirement r WHERE r.requirement_name = u.practice_name)
ORDER BY u.practice_name;

DROP TABLE #undo_prac;
END TRY
BEGIN CATCH
  IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
  IF OBJECT_ID('tempdb..#undo_prac') IS NOT NULL DROP TABLE #undo_prac;
  PRINT N'065 rollback FAILED and was itself rolled back. Nothing changed.';
  THROW;
END CATCH
GO
