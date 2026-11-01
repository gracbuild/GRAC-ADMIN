/* =====================================================================
   066 rollback -- remove the ISO/IEC 27002:2022 Obligations

   Removes the 558 Obligations 066 created, with their typed detail,
   evidence specs and Practice/Release/Statement mappings.

   Run this BEFORE 065's rollback: 065 refuses to retire a Practice that
   still carries active Obligations.

   WHAT "REMOVE" MEANS
   -------------------
   Retire, not delete -- status flipped on the obligation, its detail,
   its evidence and its mappings, as cm_manage_repository does for an
   interactive Retire. obligation_id is referenced from audit history and
   the change management trail. Set @hard_delete = 1 only on a scratch
   database; children go first, in FK order.

   WHAT IS NOT UNDONE
   ------------------
   The four evidence types 066 seeded are LEFT IN PLACE -- Screenshot,
   System Log Extract, Acknowledgement Record, Risk Assessment Record.
   By the time anyone rolls back, obligations authored through the screen
   may use them, and deleting a master row from under those would break
   records this script never created. They are reported at the end with a
   usage count so they can be deactivated by hand if genuinely unused.

   dbo.fn_cm_iso27002_frequency is also left in place: it is referenced
   only by 066 itself and is harmless, but dropping it would break a
   rerun of that script.

   HOW THE ROWS ARE IDENTIFIED
   ---------------------------
   By obligation_name -- the natural key 066 loads on. The list is
   generated from the workbook so it cannot drift from what 066 wrote.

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
DECLARE @hard_delete BIT           = 0;
DECLARE @n_map INT = 0, @n_evid INT = 0, @n_detail INT = 0, @n_obl INT = 0;

CREATE TABLE #undo_obl(obligation_name NVARCHAR(500) NOT NULL PRIMARY KEY);

INSERT #undo_obl(obligation_name) VALUES
 (N'Every required security topic is covered by a topic-specific policy in force'),
 (N'Information security role holders complete minimum annual role-relevant development'),
 (N'Every inventoried asset has a valid current owner'),
 (N'No enabled identity left unused beyond the inactivity limit'),
 (N'Minimum password length'),
 (N'Software deployment does not exceed licence entitlement'),
 (N'Personnel complete the periodic awareness programme'),
 (N'Reported events reach the point of contact within the expected time'),
 (N'Environmental conditions kept within the equipment''s operating limits'),
 (N'User endpoint devices lock automatically after inactivity'),
 (N'Managed endpoint devices comply with the enforced secure configuration'),
 (N'Privileged access rights carry a defined expiry'),
 (N'Critical information systems require multi-factor authentication'),
 (N'Malware protection installed, current and active on covered systems'),
 (N'Vulnerabilities remediated within the deadline for their risk rating'),
 (N'Systems conform to their defined target configuration'),
 (N'Scheduled backups complete successfully'),
 (N'System clocks within the permitted deviation from the reference time'),
 (N'Cryptographic implementations use approved algorithms and strengths'),
 (N'Establish the information security policy and obtain top management approval'),
 (N'Maintain the topic-specific policy framework and policy register'),
 (N'Run the annual policy re-acknowledgement campaign'),
 (N'Review information security policies at planned intervals'),
 (N'Define the information security role framework and authorisation matrix'),
 (N'Formally appoint and brief information security role holders'),
 (N'Define competence requirements for each information security role'),
 (N'Define and maintain the segregation of duties rule set'),
 (N'Perform an SoD check on every access request before provisioning'),
 (N'Top management reviews information security at the steering committee each quarter'),
 (N'Top management communicates the requirement for all personnel to apply security policies'),
 (N'Brief people managers on their information security management responsibilities'),
 (N'Plan and approve information security resources annually'),
 (N'Issue role-specific security expectation guidelines for each job role'),
 (N'Maintain and publicise a confidential channel for reporting security violations'),
 (N'Establish and maintain the authority contact and notification register'),
 (N'Monitor authorities for current and upcoming information security expectations'),
 (N'Maintain special interest group memberships and the membership register'),
 (N'Define threat intelligence objectives and maintain the source register'),
 (N'Collect and process threat information from selected sources daily'),
 (N'Produce and brief the quarterly threat landscape report'),
 (N'Supply current threat scenarios to each security test'),
 (N'Screen each project for information security and plan its security effort at initiation'),
 (N'Define and approve security requirements for project deliverables'),
 (N'Assess, treat and review project security risks throughout the life cycle'),
 (N'Define the asset inventory standard'),
 (N'Asset owners review their assets and attest annually'),
 (N'Establish the acceptable use policy with its required content'),
 (N'Define information handling procedures for each classification level'),
 (N'Record every asset issued to a person in the custody register'),
 (N'Hand over operational knowledge before a person leaves or changes role'),
 (N'Establish and maintain the information classification scheme'),
 (N'Determine classification correspondence before sharing information with another organisation'),
 (N'Define information labelling procedures'),
 (N'Configure labelling in the tools where information is created and processed'),
 (N'Establish the information transfer policy with its required content'),
 (N'Configure electronic transfer safeguards'),
 (N'Maintain the approved courier and transport provider list'),
 (N'Remind personnel of verbal information protection rules'),
 (N'Establish the access control policy with its required content'),
 (N'Define and approve the access control matrix for each in-scope system'),
 (N'Record and retain significant identity and authentication-information events'),
 (N'Re-verify before changing identifying or recovery information'),
 (N'Generate, deliver and activate temporary authentication information securely'),
 (N'Configure password management systems to enforce good practice'),
 (N'Maintain the central record of access rights and their changes'),
 (N'Establish the supplier security policy with its required content'),
 (N'Maintain the supplier security register'),
 (N'Assess supplier security and risks before engagement, in proportion to tier'),
 (N'Maintain an exit and contingency plan for each critical supplier'),
 (N'Maintain the supplier security requirements baseline'),
 (N'Maintain the external agreement register'),
 (N'Review external agreements for continuing need and security fitness'),
 (N'Define ICT acquisition security requirements and apply them in every ICT purchase'),
 (N'Maintain the critical ICT component register'),
 (N'Hold periodic supplier service and security reviews'),
 (N'Establish the cloud security policy with its required content'),
 (N'Record the shared responsibility and exit approach for each cloud service'),
 (N'Apply the cloud security configuration baseline to each cloud tenancy'),
 (N'Establish and maintain the incident management plan and procedures'),
 (N'Assign and communicate incident management roles'),
 (N'Operate and publicise the event reporting channel and procedures'),
 (N'Log incident management activities and produce incident reports'),
 (N'Agree the event categorisation and prioritisation scheme'),
 (N'Record assessment and decision results in detail'),
 (N'Establish and communicate incident response procedures'),
 (N'Log all incident response activities as they occur'),
 (N'Coordinate response with external parties'),
 (N'Quantify and report incident types, volumes and costs'),
 (N'Track incident-driven improvements to closure and verify their effect'),
 (N'Update the incident management plan, scenarios and procedures from incident experience'),
 (N'Enhance awareness and training with examples from real incidents'),
 (N'Establish evidence management procedures'),
 (N'Acquire and preserve evidence with integrity and chain of custody'),
 (N'Evidence the correct operation of systems from which evidence is gathered'),
 (N'Determine and record security requirements during disruption'),
 (N'Include security controls and supporting systems in continuity plans'),
 (N'Derive ICT continuity requirements from the business impact analysis'),
 (N'Select ICT continuity strategies and maintain approved ICT continuity plans'),
 (N'Establish the ICT continuity organisation with authority and competence'),
 (N'Maintain the register of legal and regulatory information security requirements'),
 (N'Identify and record contractual information security requirements'),
 (N'Take external requirements into account in security decisions'),
 (N'Identify and comply with cryptographic legal requirements'),
 (N'Establish the intellectual property rights policy and compliance procedures'),
 (N'Maintain the licence register and proof of ownership'),
 (N'Maintain the records management guidelines and retention schedule'),
 (N'Identify records and their retention periods in the storage systems'),
 (N'Maintain access to electronic records throughout the retention period'),
 (N'Store records media per manufacturer specification and manage deterioration'),
 (N'Establish the privacy and PII protection policy and procedures'),
 (N'Appoint the person responsible for privacy and define PII handling responsibilities'),
 (N'Maintain the record of PII processing activities'),
 (N'Plan and initiate the independent review programme'),
 (N'Report independent review results and retain the records'),
 (N'Define the compliance review method for each area of responsibility'),
 (N'Perform the compliance review on the defined frequency'),
 (N'Record compliance review results and report them, including to independent reviewers'),
 (N'Prepare and publish documented operating procedures with the required content'),
 (N'Manage systems consistently with common procedures, tools and utilities'),
 (N'Define the screening framework, criteria and limitations'),
 (N'Carry out background verification before a candidate joins'),
 (N'Repeat verification checks to confirm ongoing suitability'),
 (N'Maintain the information security terms for employment agreements'),
 (N'Communicate security roles and responsibilities to candidates before employment'),
 (N'State the post-employment security duties and their duration'),
 (N'Establish and maintain the awareness, education and training programme'),
 (N'Cover the required general aspects in awareness content'),
 (N'Maintain and deliver the technical team training plan'),
 (N'Formalise and communicate the disciplinary process for security violations'),
 (N'Communicate consequences and recognise good security behaviour'),
 (N'Define the responsibilities that remain valid after termination or change'),
 (N'Operate one termination and change of employment process'),
 (N'Maintain the confidentiality and non-disclosure agreement terms'),
 (N'Record confidentiality agreements and who is bound'),
 (N'Review the confidentiality agreement requirements periodically and on change'),
 (N'Establish the remote working policy with its required content'),
 (N'Authorise each remote working arrangement and define its scope'),
 (N'Provide and configure equipment for remote working'),
 (N'Apply the physical and environmental rules at the remote location'),
 (N'Train remote workers and those who support them'),
 (N'Make personnel aware of what to report, to whom and how quickly'),
 (N'Provide and publicise an easy, accessible and available reporting mechanism'),
 (N'Define the security perimeters and their required strength'),
 (N'Provide and maintain physically sound perimeters'),
 (N'Alarm, monitor and test fire doors on security perimeters'),
 (N'Prepare physical measures that can be strengthened under increased threat'),
 (N'Manage physical access rights through provision, review, update and revocation'),
 (N'Implement entry control mechanisms appropriate to the area'),
 (N'Control and secure all entry points'),
 (N'Maintain, protect and monitor the physical access log'),
 (N'Operate the physical key and lock code management process'),
 (N'Control the delivery and loading area and its incoming material'),
 (N'Site critical facilities away from public access'),
 (N'Keep buildings unobtrusive and limit signage indicating information processing'),
 (N'Configure facilities to prevent confidential information being visible or audible from outside'),
 (N'Deploy surveillance and intruder detection covering the premises'),
 (N'Site and tamperproof the alarm control panel and detectors'),
 (N'Establish the lawful basis, notice and retention for monitoring and recording'),
 (N'Assess physical and environmental threats before critical operations and at intervals'),
 (N'Take topography and urban threats into account in site location and construction'),
 (N'Install and maintain fire, flood and electrical protection systems'),
 (N'Perform random inspections for explosives and weapons at sensitive facilities'),
 (N'Provide secure storage that protects information against disaster'),
 (N'Define and communicate the working rules for each secure area'),
 (N'Avoid unsupervised work and lock and inspect vacant secure areas'),
 (N'Post and maintain emergency procedures in secure areas'),
 (N'Site and position equipment to limit access and overlooking'),
 (N'Adopt controls against physical and environmental threats to equipment'),
 (N'Apply lightning protection to buildings and incoming lines'),
 (N'Establish guidelines for eating, drinking and smoking near information processing facilities'),
 (N'Protect equipment processing confidential information against electromagnetic emanation'),
 (N'Establish and communicate the clear desk and clear screen policy'),
 (N'Control printed output, pop-ups and displays'),
 (N'Apply the protections required for devices and media off premises'),
 (N'Authorise and record the removal of equipment and media from the premises'),
 (N'Assess and protect permanently installed off-premises equipment'),
 (N'Establish the removable storage media policy and media register'),
 (N'Store and protect storage media according to classification and manufacturer specification'),
 (N'Transfer information to fresh media before the media degrade'),
 (N'Monitor the transfer of information to removable storage media'),
 (N'Authorise, record and protect storage media leaving the organisation'),
 (N'Securely reuse or dispose of storage media'),
 (N'Identify supporting utilities and maintain their equipment to specification'),
 (N'Appraise utility capacity against business growth and interactions'),
 (N'Alarm and respond to utility malfunctions'),
 (N'Provide multiple feeds with diverse routing where necessary'),
 (N'Provide emergency lighting, communications, cut-offs and contacts'),
 (N'Route and protect power and telecommunications cabling'),
 (N'Apply additional cabling controls for sensitive and critical systems'),
 (N'Label cables at both ends and maintain the cabling records'),
 (N'Obtain specialist advice and agree shared cabling arrangements'),
 (N'Operate and monitor the equipment maintenance programme'),
 (N'Record all faults and all preventive and corrective maintenance'),
 (N'Destroy or securely overwrite information so that it is non-retrievable'),
 (N'Remove identifying labels and markings before disposal'),
 (N'Establish the user endpoint device policy'),
 (N'Determine information that may be accessed but not stored on endpoint devices'),
 (N'Make users aware of their endpoint device responsibilities'),
 (N'Settle intellectual property, inspection and licensing positions for personal devices'),
 (N'Establish wireless connection configuration and bandwidth procedures'),
 (N'Identify privileged access needs and operate the authorisation process'),
 (N'Make privileged access rights and privileged mode visible to the user'),
 (N'Require stronger authentication and grant privilege for the time window needed'),
 (N'Log all privileged access for audit purposes'),
 (N'Configure systems to enforce the access rules technically'),
 (N'Isolate sensitive applications, application data and systems'),
 (N'Determine where dynamic access management is required and establish its rules'),
 (N'Implement the protections required of a dynamic access management system'),
 (N'Manage read and write access to source code, associated items and development tools'),
 (N'Hold source code centrally and route developer activity through controlled tooling'),
 (N'Maintain an audit log of all source code access and change'),
 (N'Select the authentication technique by classification and criticality'),
 (N'Apply adaptive rules requiring additional factors in defined circumstances'),
 (N'Provide an alternative technique alongside biometrics and invalidate compromised biometric information'),
 (N'Implement the secure log-on procedure requirements'),
 (N'Log log-on attempts and notify the user of account activity'),
 (N'Terminate inactive sessions and restrict connection duration'),
 (N'Identify capacity requirements across facilities, people and systems'),
 (N'Monitor resource utilisation with detective thresholds and tune systems'),
 (N'Project capacity requirements and act to add capacity or reduce demand'),
 (N'Maintain a documented capacity management plan for mission critical systems'),
 (N'Deploy and configure malware detection and repair tooling by risk'),
 (N'Implement the preventive controls that limit malware entry and spread'),
 (N'Scan incoming content and validate the software and data content of systems'),
 (N'Define malware procedures, responsibilities and recovery arrangements'),
 (N'Collect and verify malware threat information and keep awareness current'),
 (N'Establish vulnerability management roles and information sources'),
 (N'Identify vulnerabilities by scanning, testing and dependency tracking'),
 (N'Provide a vulnerability disclosure route and handle reports received'),
 (N'Operate the software update management process within defined timelines'),
 (N'Apply alternative controls where an update is unavailable or cannot be installed'),
 (N'Log, evaluate and align the vulnerability management process'),
 (N'Establish the configuration management process and enforcement tooling'),
 (N'Define and maintain secure configuration templates'),
 (N'Record established configurations and log every configuration change'),
 (N'Delete information when it is no longer required'),
 (N'Select and apply an appropriate, automated deletion method'),
 (N'Record the results of deletion and obtain evidence from deletion suppliers'),
 (N'Require and verify deletion by third parties and cloud services'),
 (N'Determine where data masking is required and select the technique'),
 (N'Design queries, masks and record-level obfuscation in applications'),
 (N'Set the strength of de-identification by usage and track provision and receipt'),
 (N'Identify the information to protect from leakage and the channels to monitor'),
 (N'Deploy data leakage prevention tooling to identify, detect and block'),
 (N'Restrict extraction of data and require owner approval for export'),
 (N'Establish the legal basis and disclosed limits for leakage monitoring'),
 (N'Consider and authorise deception measures against adversary intelligence'),
 (N'Establish the backup policy and provide adequate backup facilities'),
 (N'Design and implement the backup plan for each system'),
 (N'Monitor backup execution and address failures'),
 (N'Back up information, applications and systems held in cloud services'),
 (N'Determine backup retention and delete information from backup media on expiry'),
 (N'Identify availability requirements and design redundancy to meet them'),
 (N'Implement the redundancy measures selected for each critical facility'),
 (N'Establish activation procedures and failure alerting for redundant facilities'),
 (N'Establish the logging policy and the required event content'),
 (N'Log the required security-relevant events across systems'),
 (N'Protect log integrity and prevent loss of log records'),
 (N'Analyse logs to identify unusual activity and indicators of compromise'),
 (N'Perform the supporting monitoring activities and correlate log sources'),
 (N'Configure and maintain the log management platform and settle cloud responsibilities'),
 (N'Determine the monitoring scope, level and record retention'),
 (N'Establish and maintain a baseline of normal behaviour'),
 (N'Configure detection of anomalous behaviour against the baseline'),
 (N'Operate continuous monitoring tooling with the required capability'),
 (N'Configure alerting, staff it and tune it against the baseline'),
 (N'Identify and address false positives and tune the monitoring'),
 (N'Document the time requirements and define the standard reference time'),
 (N'Operate approved reference clocks and synchronize networked systems'),
 (N'Monitor and record clock differences across cloud and on-premises services'),
 (N'Identify privileged utility programs and remove or disable those not needed'),
 (N'Define authorisation levels and authorise utility program use'),
 (N'Log all use of utility programs'),
 (N'Install and update operational software under authorisation, testing and rollback'),
 (N'Archive superseded software versions and what they need to run'),
 (N'Decide upgrades on security grounds and keep software at a supported level'),
 (N'Monitor and control externally supplied software components'),
 (N'Establish network management responsibilities, scope and documentation'),
 (N'Protect the confidentiality and integrity of data crossing networks'),
 (N'Harden network devices and disable vulnerable protocols'),
 (N'Log and monitor the network for security-relevant actions'),
 (N'Apply security controls to virtualized networks'),
 (N'Identify and implement the security measures required of each network service'),
 (N'Determine and monitor the network service provider''s security capability'),
 (N'Formulate and implement rules on the use of networks and network services'),
 (N'Set the security features and technical parameters of network services, including caching'),
 (N'Monitor the use of network services against the rules'),
 (N'Divide the network into domains and separate them from the public network'),
 (N'Define domain perimeters and assess the access permitted through gateways'),
 (N'Segregate and control interconnections that extend the network beyond the organisation'),
 (N'Establish and maintain the rules for use of online resources before filtering is deployed'),
 (N'Identify website types and block the categories the rules prohibit'),
 (N'Apply a combination of web filtering techniques'),
 (N'Train personnel on the use of online resources and on not overruling browser advisories'),
 (N'Establish the cryptography policy and the approved algorithms and strengths'),
 (N'Address legal restrictions, content inspection impact and cryptographic service agreements'),
 (N'Operate the key management system across the full key life cycle'),
 (N'Log and audit key management activities and handle legal requests for keys'),
 (N'Establish the authenticity of public keys'),
 (N'Select the cryptographic technique for the security objective required'),
 (N'Establish the rules for secure development of software and systems'),
 (N'Apply the secure development rules wherever development takes place'),
 (N'Obtain assurance that outsourced development complies with the secure development rules'),
 (N'Identify and specify the security requirements for an application'),
 (N'Specify the additional requirements for transactional services with a partner'),
 (N'Specify the additional requirements for electronic ordering and payment applications'),
 (N'Approve the application security requirements before development or acquisition'),
 (N'Establish, document and maintain the security engineering principles'),
 (N'Include the required analysis and context in the engineering principles'),
 (N'Apply the security architecture principles in engineering'),
 (N'Consider and apply zero trust principles'),
 (N'Bind suppliers to the engineering principles and review the principles regularly'),
 (N'Apply engineering principles to resilience, segregation and tamper resistance'),
 (N'Establish secure coding governance, the minimum baseline and its currency'),
 (N'Meet the secure coding prerequisites before coding begins'),
 (N'Apply the secure coding practices during development'),
 (N'Evaluate attack surface, least privilege and common errors before software becomes operational'),
 (N'Maintain operational code, its logs and its source'),
 (N'Manage external tools, libraries and components'),
 (N'Protect security-relevant and interpreted code and design for fault tolerance'),
 (N'Define and implement security testing within the development life cycle'),
 (N'Produce a proportionate test plan against defined criteria'),
 (N'Use automated testing tools and verify remediation of security defects'),
 (N'Provide test environments that match production and verify the testing machinery'),
 (N'Direct outsourced development and monitor delivery against the agreed expectations'),
 (N'Settle the contractual, ownership, escrow, audit and legal position'),
 (N'Provide the threat model and set the development environment security requirements'),
 (N'Determine and implement the required separation between environments'),
 (N'Protect the development and testing environments'),
 (N'Treat blurred, pilot and training environments deliberately'),
 (N'Establish and enforce documented change control procedures'),
 (N'Plan, assess, authorise and communicate each change'),
 (N'Test, deploy and provide fall-back for each change'),
 (N'Maintain change records and update the documentation the change affects'),
 (N'Test ICT components in an environment segregated from production and development'),
 (N'Select test information for reliability and confidentiality'),
 (N'Verify the security of devices used for audit access and log all audit access'),
 (N'Apply the same controls to audit testing of development and test systems'),
 (N'Annual verification of topic-specific policy alignment with the information security policy'),
 (N'Verify policy acknowledgement by every new joiner'),
 (N'Quarterly verification that compensating controls for open exceptions are operating'),
 (N'Verify security responsibilities are assigned for a newly commissioned site or information processing facility'),
 (N'Verify information security roles held by a leaver are reassigned'),
 (N'Accountable role holder verifies delegated security tasks were performed correctly'),
 (N'Verify SoD conflicts are defined for a newly commissioned application'),
 (N'Quarterly SoD conflict scan of access held'),
 (N'Monthly independent review of activity by users with accepted SoD conflicts'),
 (N'Semi-annual validation that authority contact details and channels work'),
 (N'Quarterly check for projects running outside project governance'),
 (N'Verify a newly commissioned or acquired asset is inventoried with owner and classification'),
 (N'Verify a decommissioned asset is removed from the inventory with its disposal recorded'),
 (N'Quarterly reconciliation of inventories against discovery sources and each other'),
 (N'Verify all assets in a leaver''s custody are returned'),
 (N'Annual consistency review of classification decisions'),
 (N'Semi-annual sampling of labelling across formats'),
 (N'Quarterly independent review of non-human identities'),
 (N'Verify all identities of a leaver are disabled'),
 (N'Verify identities of a decommissioned system, device or service are removed'),
 (N'Verify a leaver''s physical access rights, subscriptions and residual entitlements are removed'),
 (N'Periodic review of user access rights by owners'),
 (N'Quarterly review of privileged access authorisations'),
 (N'Quarterly check for suppliers used outside the onboarding process'),
 (N'Verify supply chain deliverables and acceptance of a newly commissioned ICT product'),
 (N'Periodic security re-evaluation of suppliers by tier'),
 (N'Annual portability test for cloud services holding sensitive information'),
 (N'Verify information security during continuity exercises'),
 (N'Exercise ICT continuity plans and measure recovery against objectives'),
 (N'Quarterly review that only authorised, licensed software is installed'),
 (N'Verify operating procedures exist before a new system enters operation'),
 (N'Assess understanding and programme effectiveness'),
 (N'Inspect the condition of security perimeters'),
 (N'Test the monitoring and detection systems regularly'),
 (N'Test the fire, flood and electrical protection systems'),
 (N'Inspect for clear desk and clear screen compliance'),
 (N'Inspect and test supporting utility equipment'),
 (N'Sweep and inspect cabling for unauthorised devices'),
 (N'Stress test systems and services against peak requirements'),
 (N'Monitor and review configurations and address deviations'),
 (N'Verify that data has been adequately pseudonymized or anonymized'),
 (N'Test backup media and restoration against the continuity objectives'),
 (N'Test failover of redundant information systems'),
 (N'Perform a security-oriented design review'),
 (N'Undertake independent acceptance testing before release'),
 (N'Communicate new or revised security policies after approval'),
 (N'Obtain re-acknowledgement after a material policy revision'),
 (N'Follow up and escalate overdue policy acknowledgements'),
 (N'Initiate policy review on significant change'),
 (N'Update related policies for consistency after a policy change'),
 (N'Assess and decide policy exception requests'),
 (N'Close or renew policy exceptions before expiry'),
 (N'Assess competence of individuals nominated to an information security role'),
 (N'Remove or regularise a detected SoD conflict'),
 (N'Triage and investigate reports of security violations'),
 (N'Update authorities when a designated contact person changes'),
 (N'Notify authorities of a reportable information security incident within the prescribed timeframe'),
 (N'Renew or deliberately end a membership before it lapses'),
 (N'Triage high and critical threat alerts and advisories'),
 (N'Deploy actionable indicators and detection content to security controls'),
 (N'Reassess affected risks when significant new threat intelligence emerges'),
 (N'Share threat intelligence with trusted communities after an observed attack'),
 (N'Resolve inventory discrepancies'),
 (N'Return assets no longer needed when a person changes role'),
 (N'Neutralise and recover assets not returned'),
 (N'Apply notice-period protections when a person is leaving'),
 (N'Reclassify information when its value, sensitivity or criticality changes'),
 (N'Trace a physical media shipment not confirmed as received'),
 (N'Disable role-specific identities when a person changes role'),
 (N'Change authentication information on any indication of compromise'),
 (N'Rotate shared and non-personal secrets known to a leaver or mover'),
 (N'Adjust access rights when a person changes role'),
 (N'Remove access rights not reconfirmed in a review'),
 (N'Terminate a supplier relationship securely'),
 (N'Respond to a reported ICT supply chain compromise'),
 (N'Plan replacement when an ICT component reaches end of support or becomes unavailable'),
 (N'Assess the security impact of a supplier change'),
 (N'Reassess a supplier after a significant change in its business status'),
 (N'Agree and track remediation of supplier deficiencies'),
 (N'Give feedback to the person who reported an event'),
 (N'Assess each information security event and decide whether it is an incident'),
 (N'Contain an incident whose consequences can spread'),
 (N'Notify interested parties of an incident on a need-to-know basis'),
 (N'Perform post-incident analysis and manage the weaknesses found'),
 (N'Update the risk assessment and determine additional controls for recurring or serious incidents'),
 (N'Act when a recovery objective is not met in an exercise or a real disruption'),
 (N'Assess privacy risk and determine measures before new or changed processing'),
 (N'Decide whether a change warrants an independent review'),
 (N'Initiate corrective action where a review finds the approach inadequate'),
 (N'Correct a non-compliance and verify the correction'),
 (N'Review and update an operating procedure after a change or a failure it did not handle'),
 (N'Apply enhanced verification for confidential-information and security roles'),
 (N'Review and reissue employment security terms when the rules change'),
 (N'Deliver initial awareness and training to joiners and to those moving to substantially different roles'),
 (N'Determine and apply a graduated, proportionate response'),
 (N'Confirm the continuing responsibilities to the person on departure or change'),
 (N'Communicate a departure or change to those who need to know'),
 (N'Act on unauthorised disclosure or breach of a confidentiality agreement'),
 (N'Revoke remote access and recover equipment when a remote working arrangement ends'),
 (N'Authenticate, brief, record and supervise each visitor'),
 (N'Report a delivery found tampered with'),
 (N'Conduct a final sweep when vacating a facility'),
 (N'Record chain of custody and clear surplus information when off-premises equipment changes hands'),
 (N'Respond to tampering or interference with off-premises equipment'),
 (N'Assess a damaged device containing sensitive data before repair or discard'),
 (N'Apply the controls for a scheduled maintenance visit and supervise on-site work'),
 (N'Protect information when equipment goes off premises for maintenance and inspect it on return'),
 (N'Decide on removal or clearance of security controls when vacating premises'),
 (N'Respond to the theft or loss of a user endpoint device'),
 (N'Review privileged access holders regularly and after organisational change'),
 (N'Assure the integrity of source code that is to be published'),
 (N'Raise a security event on attempted or successful breach of log-on controls'),
 (N'Verify and evaluate an identified vulnerability and decide the action'),
 (N'Respond to positive indicators and communicate abnormal events'),
 (N'Authorise, limit and monitor supplier involvement in software installation'),
 (N'Temporarily isolate critical subnetworks when the network is under attack'),
 (N'Handle requests to access a restricted web resource for a business reason'),
 (N'Respond to a compromised, lost or corrupted key'),
 (N'Assess a proposed modification to a software package before it is made'),
 (N'Delete operational information from the test environment when testing completes'),
 (N'Plan and agree the audit or assurance activity with management before it begins'),
 (N'No topic-specific policy in force without approval at the designated authority level'),
 (N'No external distribution of policies that exposes confidential information'),
 (N'No policy deviation operates without a registered exception'),
 (N'No information security decision taken outside documented authorisation levels'),
 (N'No delegated information security task performed without a recorded delegation'),
 (N'No individual performs conflicting steps of the same transaction'),
 (N'No access to information or associated assets before the security briefing is completed'),
 (N'Reporter identity not disclosed beyond those who need to deal with the report'),
 (N'Only designated persons communicate with authorities on information security matters'),
 (N'No organisational information shared with a special interest group without sanitisation and approval'),
 (N'Threat information received from external sources handled within its sharing restriction'),
 (N'No project passes a stage gate without information security sign-off'),
 (N'No monitoring of users beyond what the acceptable use policy discloses'),
 (N'No copy of information protected below the level of the original'),
 (N'No equipment leaves the organisation''s management while organisational information remains on it'),
 (N'No sensitive or critical information output from a system without a classification label'),
 (N'No regular external transfer of classified information without a transfer agreement'),
 (N'No organisational information transferred through unapproved external public services'),
 (N'No classified physical media dispatched without approved courier, protective packaging and a transfer log'),
 (N'No access granted by default or to everyone on systems and repositories holding classified information'),
 (N'Every personal identity is uniquely linked to one verified person'),
 (N'No shared identity without dedicated approval and documentation'),
 (N'No non-human identity without a named owner and segregated approval'),
 (N'No third-party-issued identity accepted without a trust assessment'),
 (N'No authentication information issued or reset without verifying the user''s identity'),
 (N'No vendor default authentication information left in use'),
 (N'No shared or non-personal secret held outside the approved vault'),
 (N'No access right activated without owner authorisation or beyond the access control matrix'),
 (N'No temporary access without an expiry date or beyond it'),
 (N'No supplier engaged without a signed agreement containing the required security terms'),
 (N'No ICT product or update deployed without integrity and provenance verification'),
 (N'No critical ICT component operated beyond vendor end of support without an approved exception'),
 (N'No critical cloud misconfiguration left open beyond seven days'),
 (N'No sensitive information processed or stored in the cloud outside approved locations'),
 (N'Only competent, trained personnel handle information security incidents'),
 (N'No incident closed before it has been successfully addressed'),
 (N'Only qualified personnel and validated tools handle evidence'),
 (N'No evidence collected without confirmed entitlement to collect it'),
 (N'No security control suspended during disruption without an approved compensating control'),
 (N'No cross-border movement of cryptographic tools or encrypted information without legal clearance'),
 (N'No use of third-party material or data beyond its licence or agreed terms'),
 (N'No record destroyed before its retention period ends or while a hold applies'),
 (N'No PII processed outside the recorded purpose, basis, recipients or locations'),
 (N'No independent review carried out by someone within the line of authority over the area reviewed'),
 (N'No corrective action left unaddressed at the next scheduled review'),
 (N'No change to a documented operating procedure without authorisation'),
 (N'No unscreened person given access without recorded mitigating controls'),
 (N'No person engaged without agreed information security terms'),
 (N'No disciplinary process initiated without prior verification of the violation'),
 (N'Identity of individuals subject to disciplinary action protected'),
 (N'No access to confidential information before a confidentiality agreement is signed'),
 (N'No remote access to organisational information without the required protections'),
 (N'No attempt by personnel to prove a suspected vulnerability'),
 (N'No person inside the premises without visible identification, and no unescorted unidentified person unchallenged'),
 (N'No unrestricted disclosure of the location of confidential information processing facilities'),
 (N'Monitoring system design and surveillance information protected from unauthorised access'),
 (N'Secure area existence and activities disclosed only on a need-to-know basis'),
 (N'No recording equipment or uncontrolled endpoint devices in secure areas'),
 (N'Information processing facilities managed by the organisation physically separated from those it does not manage'),
 (N'No sensitive information or media left accessible when not required'),
 (N'No unattended device left unlocked or physically unsecured'),
 (N'No device used off premises to store or process information without management authorisation'),
 (N'Removable media ports enabled only where there is an organisational reason'),
 (N'Utility support equipment kept off the information processing network and off the internet unless needed'),
 (N'Only authorised maintenance personnel work on equipment, under a confidentiality agreement'),
 (N'No remote maintenance access without authorisation and control'),
 (N'No equipment disposed of or re-used without verified removal of data and licensed software'),
 (N'No business information on a personal device without separation and an acknowledged undertaking'),
 (N'No shared, generic or day-to-day use of privileged identities'),
 (N'No anonymous or unknown-identity access to sensitive information'),
 (N'No change to source code or grant of source code access without authorisation under change control'),
 (N'No malware protection disabled without an approved, justified and dated exception'),
 (N'No system placed in service retaining vendor default authentication information'),
 (N'Configuration templates, records and system documentation protected from unauthorised access'),
 (N'No equipment leaves for return to a vendor without its storage removed or securely erased'),
 (N'No re-identification of masked, pseudonymized or anonymized data'),
 (N'No backup of sensitive information held without encryption, access control and physical protection'),
 (N'Redundant facilities held to the same security level as the primary'),
 (N'No user, including a privileged user, can delete or de-activate logs of their own activity'),
 (N'No logs released to a vendor without de-identification where possible'),
 (N'Utility programs not available to application users where segregation of duties is required'),
 (N'No development code or compilers on operational systems'),
 (N'Users install only the software types the rules permit for their role'),
 (N'No device connects to the network without detection, authentication and permitted filtering'),
 (N'Wireless access reaches internal systems only through a gateway, with guest networks segregated'),
 (N'Keys protected against modification, loss, unauthorised use and disclosure'),
 (N'No development proceeds past a security checkpoint without it being passed'),
 (N'No transaction details stored in a publicly accessible environment'),
 (N'No security control falls short of its requirement without formal acknowledgement'),
 (N'No insecure design techniques in code'),
 (N'No outsourced development or purchased component acquired without evaluation against the security requirements'),
 (N'No outsourced deliverable accepted without acceptance testing and the required evidence'),
 (N'No testing in production and no development tools accessible from production'),
 (N'No single person able to change both development and production without prior review and approval'),
 (N'No sensitive information copied into development or testing environments without equivalent controls'),
 (N'No change to production applications or infrastructure outside the change control procedures'),
 (N'No operational information copied to a test environment without separate authorisation and equivalent controls'),
 (N'Test information stored securely and used only for testing'),
 (N'Audit access limited to read-only, with non-read-only access only on isolated copies');

CREATE TABLE #undo_id(obligation_id BIGINT NOT NULL PRIMARY KEY);

INSERT #undo_id(obligation_id)
SELECT ro.obligation_id
FROM GRAC_New.requirement_obligation ro
JOIN #undo_obl u ON u.obligation_name = ro.obligation_name;

IF @hard_delete = 1
BEGIN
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
  JOIN #undo_id u ON u.obligation_id = m.obligation_id WHERE m.status = N'Active';
  SET @n_map = @@ROWCOUNT;

  UPDATE e SET status = N'Inactive', updated_by = @by, updated_dt = SYSUTCDATETIME()
  FROM GRAC_New.requirement_obligation_evidence e
  JOIN #undo_id u ON u.obligation_id = e.obligation_id WHERE e.status = N'Active';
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
  JOIN #undo_id u ON u.obligation_id = ro.obligation_id WHERE ro.status <> N'Retired';
  SET @n_obl = @@ROWCOUNT;
END

COMMIT TRANSACTION;

PRINT CONCAT(N'066 rollback complete. Obligations ',
             CASE WHEN @hard_delete = 1 THEN N'deleted: ' ELSE N'retired: ' END, @n_obl,
             N'; typed detail: ', @n_detail, N'; evidence: ', @n_evid,
             N'; mapping rows: ', @n_map, N'.');
PRINT N'The four seeded evidence types and dbo.fn_cm_iso27002_frequency are left in place -- see the header.';

SELECT Section = N'Not found', u.obligation_name
FROM #undo_obl u
WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.requirement_obligation ro
                 WHERE ro.obligation_name = u.obligation_name)
ORDER BY u.obligation_name;

SELECT Section = N'Evidence types seeded by 066 (left in place)',
       t.evidence_type_code, t.evidence_type_name, t.is_active,
       active_uses = (SELECT COUNT(*) FROM GRAC_New.requirement_obligation_evidence e
                      WHERE e.evidence_type_id = t.evidence_type_id AND e.status = N'Active')
FROM GRAC_New.evidence_type_master t
WHERE t.evidence_type_code IN (N'SCREENSHOT', N'SYSTEM-LOG-EXTRACT', N'ACK-RECORD', N'RISK-ASSESS-RECORD')
ORDER BY t.evidence_type_name;

DROP TABLE #undo_obl;
DROP TABLE #undo_id;
END TRY
BEGIN CATCH
  IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
  IF OBJECT_ID('tempdb..#undo_obl') IS NOT NULL DROP TABLE #undo_obl;
  IF OBJECT_ID('tempdb..#undo_id')  IS NOT NULL DROP TABLE #undo_id;
  PRINT N'066 rollback FAILED and was itself rolled back. Nothing changed.';
  THROW;
END CATCH
GO
