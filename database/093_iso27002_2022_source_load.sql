/* =====================================================================
   093_iso27002_2022_source_load.sql

   Loads ISO/IEC 27002:2022 as a source artifact under the EXISTING
   Authority 'ISO'.

   GENERATED 2026-11-20 by database/tools/generate_iso27002_source_load.py from
   GRAC_ISO_IEC_27002_2022_Bulk_Upload_Review_v1.1_Mapped.xlsx.
   Edit the workbook and regenerate rather than editing this file.

   WHAT IT LOADS
   -------------
     Artifact   ISO_IEC_27002_2022   (stops if it already has a release 2022)
     Release    2022, status @release_status (default Draft)
     Source Structure   103 nodes: 6 level 1 (clauses 5-8, Annex A, Annex B),
                        97 level 2 (93 controls + Annex sections)
     Source Statements  362 (control statement, purpose, guidance
                        summary, other information)
     Practices          93 in the workbook. Each one is matched to an
                        existing Active Practice by its TEXT (requirement_statement,
                        ignoring case, line breaks and repeated spaces):
                          match    -> statements are mapped to the existing Practice
                          no match -> a new Practice, next PR-### code
                        The workbook codes (ISO27002-5.1 ...) are not used.
     Practice -> Statement mappings  283

   NOT LOADED (agreed): the workbook's provisional obligations, obligation
   evidence and Practice -> Obligation mappings. The workbook's own
   Authority row (ISO_IEC) is not used.

   Rows are written directly as Active (no maker-checker), entered_by
   'seed-093-iso27002' -- the rollback keys on that tag.

   HOW TO RUN
   ----------
     1. Backup. Run as-is (@commit = 0): everything is inserted inside a
        transaction, the counts and the Practice match list are shown, and
        it is ROLLED BACK.
     2. Read the "Practice matching" grid. Set @commit = 1 and run again.
   UTF-8 with BOM. SSMS, or
       sqlcmd -S <server> -d <database> -f 65001 -i 093_iso27002_2022_source_load.sql

   Rollback: 093_iso27002_2022_source_load_rollback.sql
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

DECLARE @commit         BIT          = 0;            -- 0 = preview (rolled back), 1 = keep
DECLARE @release_status NVARCHAR(30) = N'Draft';     -- Draft or Active

DECLARE @by        NVARCHAR(100) = N'seed-093-iso27002';
DECLARE @auth_code NVARCHAR(80)  = N'ISO';
DECLARE @art_code  NVARCHAR(100) = N'ISO_IEC_27002_2022';
DECLARE @version   NVARCHAR(80)  = N'2022';

IF @release_status NOT IN (N'Draft', N'Active')
    THROW 59201, '093: @release_status must be Draft or Active.', 1;

DECLARE @authority_id BIGINT = (SELECT TOP 1 authority_id FROM GRAC_New.authority
                                WHERE authority_code = @auth_code AND status = N'Active' ORDER BY authority_id);
IF @authority_id IS NULL
    THROW 59202, '093: Authority ISO not found (Active). Nothing was written.', 1;

IF EXISTS (SELECT 1 FROM GRAC_New.release r JOIN GRAC_New.artifact a ON a.artifact_id = r.artifact_id
           WHERE a.artifact_code = @art_code AND r.version_no = @version)
    THROW 59203, '093: release ISO_IEC_27002_2022 / 2022 already exists. Run the rollback first to reload it.', 1;

-- ---------------------------------------------------------------------
-- 1. Stage the workbook
-- ---------------------------------------------------------------------
IF OBJECT_ID('tempdb..#node') IS NOT NULL DROP TABLE #node;
IF OBJECT_ID('tempdb..#stmt') IS NOT NULL DROP TABLE #stmt;
IF OBJECT_ID('tempdb..#prac') IS NOT NULL DROP TABLE #prac;
IF OBJECT_ID('tempdb..#psm')  IS NOT NULL DROP TABLE #psm;

CREATE TABLE #node(node_ref NVARCHAR(160) PRIMARY KEY, parent_ref NVARCHAR(160), node_level INT, node_type NVARCHAR(100),
                   node_title NVARCHAR(500), description NVARCHAR(MAX), display_order INT);
CREATE TABLE #stmt(stmt_ref NVARCHAR(160) PRIMARY KEY, node_ref NVARCHAR(160), stmt_title NVARCHAR(500), stmt_text NVARCHAR(MAX),
                   stmt_type NVARCHAR(100), remarks NVARCHAR(MAX), display_order INT, framework_statement_id BIGINT NULL);
CREATE TABLE #prac(wb_code NVARCHAR(100) PRIMARY KEY, name NVARCHAR(300), statement NVARCHAR(MAX), objective NVARCHAR(MAX),
                   keywords NVARCHAR(MAX), norm_text NVARCHAR(MAX) NULL, matched_requirement_id BIGINT NULL,
                   match_count INT NULL, new_code NVARCHAR(100) NULL, requirement_id BIGINT NULL);
CREATE TABLE #psm(wb_code NVARCHAR(100), stmt_ref NVARCHAR(160), PRIMARY KEY(wb_code, stmt_ref));

INSERT #node(node_ref, parent_ref, node_level, node_type, node_title, description, display_order) VALUES
  (N'5', NULL, 1, N'Clause', N'Organizational controls', N'ISO/IEC 27002:2022 source hierarchy node.', 1),
  (N'6', NULL, 1, N'Clause', N'People controls', N'ISO/IEC 27002:2022 source hierarchy node.', 2),
  (N'7', NULL, 1, N'Clause', N'Physical controls', N'ISO/IEC 27002:2022 source hierarchy node.', 3),
  (N'8', NULL, 1, N'Clause', N'Technological controls', N'ISO/IEC 27002:2022 source hierarchy node.', 4),
  (N'5.1', N'5', 2, N'Control', N'Policies for information security', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify
Operational Capabilities: Governance
Security Domains: Governance_and_Ecosystem; Resilience
Annex A source printed page: 132–133', 1),
  (N'5.2', N'5', 2, N'Control', N'Information security roles and responsibilities', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify
Operational Capabilities: Governance
Security Domains: Governance_and_Ecosystem; Protection; Resilience
Annex A source printed page: 132–133', 2),
  (N'5.3', N'5', 2, N'Control', N'Segregation of duties', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Governance; Identity_and_access_management
Security Domains: Governance_and_Ecosystem
Annex A source printed page: 132–133', 3),
  (N'5.4', N'5', 2, N'Control', N'Management responsibilities', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify
Operational Capabilities: Governance
Security Domains: Governance_and_Ecosystem
Annex A source printed page: 132–133', 4),
  (N'5.5', N'5', 2, N'Control', N'Contact with authorities', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive; Corrective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify; Protect; Respond; Recover
Operational Capabilities: Governance
Security Domains: Defence; Resilience
Annex A source printed page: 132–133', 5),
  (N'5.6', N'5', 2, N'Control', N'Contact with special interest groups', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive; Corrective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect; Respond; Recover
Operational Capabilities: Governance
Security Domains: Defence
Annex A source printed page: 132–133', 6),
  (N'5.7', N'5', 2, N'Control', N'Threat intelligence', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive; Detective; Corrective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify; Detect; Respond
Operational Capabilities: Threat_and_vulnerability_management
Security Domains: Defence; Resilience
Annex A source printed page: 132–133', 7),
  (N'5.8', N'5', 2, N'Control', N'Information security in project management', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify; Protect
Operational Capabilities: Governance
Security Domains: Governance_and_Ecosystem; Protection
Annex A source printed page: 132–133', 8),
  (N'5.9', N'5', 2, N'Control', N'Inventory of information and other associated assets', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify
Operational Capabilities: Asset_management
Security Domains: Governance_and_Ecosystem; Protection
Annex A source printed page: 132–133', 9),
  (N'5.10', N'5', 2, N'Control', N'Acceptable use of information and other associated assets', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Asset_management; Information_protection
Security Domains: Governance_and_Ecosystem; Protection
Annex A source printed page: 132–133', 10),
  (N'5.11', N'5', 2, N'Control', N'Return of assets', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Asset_management
Security Domains: Protection
Annex A source printed page: 132–133', 11),
  (N'5.12', N'5', 2, N'Control', N'Classification of information', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify
Operational Capabilities: Information_protection
Security Domains: Protection; Defence
Annex A source printed page: 132–133', 12),
  (N'5.13', N'5', 2, N'Control', N'Labelling of information', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Information_protection
Security Domains: Defence; Protection
Annex A source printed page: 132–133', 13),
  (N'5.14', N'5', 2, N'Control', N'Information transfer', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Asset_management; Information_protection
Security Domains: Protection
Annex A source printed page: 132–133', 14),
  (N'5.15', N'5', 2, N'Control', N'Access control', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Identity_and_access_management
Security Domains: Protection
Annex A source printed page: 132–133', 15),
  (N'5.16', N'5', 2, N'Control', N'Identity management', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Identity_and_access_management
Security Domains: Protection
Annex A source printed page: 132–133', 16),
  (N'5.17', N'5', 2, N'Control', N'Authentication information', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Identity_and_access_management
Security Domains: Protection
Annex A source printed page: 132–133', 17),
  (N'5.18', N'5', 2, N'Control', N'Access rights', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Identity_and_access_management
Security Domains: Protection
Annex A source printed page: 132–133', 18),
  (N'5.19', N'5', 2, N'Control', N'Information security in supplier relationships', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify
Operational Capabilities: Supplier_relationships_security
Security Domains: Governance_and_Ecosystem; Protection
Annex A source printed page: 132–133', 19),
  (N'5.20', N'5', 2, N'Control', N'Addressing information security within supplier agreements', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify
Operational Capabilities: Supplier_relationships_security
Security Domains: Governance_and_Ecosystem; Protection
Annex A source printed page: 134', 20),
  (N'5.21', N'5', 2, N'Control', N'Managing information security in the ICT supply chain', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify; Protect
Operational Capabilities: Supplier_relationships_security
Security Domains: Governance_and_Ecosystem; Protection; Defence
Annex A source printed page: 134', 21),
  (N'5.22', N'5', 2, N'Control', N'Monitoring, review and change management of supplier services', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify
Operational Capabilities: Supplier_relationships_security
Security Domains: Governance_and_Ecosystem; Protection; Defence; Information_security_assurance
Annex A source printed page: 134', 22),
  (N'5.23', N'5', 2, N'Control', N'Information security for use of cloud services', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Supplier_relationships_security
Security Domains: Governance_and_Ecosystem; Protection
Annex A source printed page: 134', 23),
  (N'5.24', N'5', 2, N'Control', N'Information security incident management planning and preparation', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Corrective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Respond; Recover
Operational Capabilities: Governance; Information_security_event_management
Security Domains: Defence
Annex A source printed page: 134', 24),
  (N'5.25', N'5', 2, N'Control', N'Assessment and decision on information security events', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Detective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Detect; Respond
Operational Capabilities: Information_security_event_management
Security Domains: Defence
Annex A source printed page: 134', 25),
  (N'5.26', N'5', 2, N'Control', N'Response to information security incidents', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Corrective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Respond; Recover
Operational Capabilities: Information_security_event_management
Security Domains: Defence
Annex A source printed page: 134', 26),
  (N'5.27', N'5', 2, N'Control', N'Learning from information security incidents', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify; Protect
Operational Capabilities: Information_security_event_management
Security Domains: Defence
Annex A source printed page: 134', 27),
  (N'5.28', N'5', 2, N'Control', N'Collection of evidence', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Corrective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Detect; Respond
Operational Capabilities: Information_security_event_management
Security Domains: Defence
Annex A source printed page: 134', 28),
  (N'5.29', N'5', 2, N'Control', N'Information security during disruption', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive; Corrective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect; Respond
Operational Capabilities: Continuity
Security Domains: Protection; Resilience
Annex A source printed page: 134', 29),
  (N'5.30', N'5', 2, N'Control', N'ICT readiness for business continuity', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Corrective
Information Security Properties: Availability
Cybersecurity Concepts: Respond
Operational Capabilities: Continuity
Security Domains: Resilience
Annex A source printed page: 134', 30),
  (N'5.31', N'5', 2, N'Control', N'Legal, statutory, regulatory and contractual requirements', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify
Operational Capabilities: Legal_and_compliance
Security Domains: Governance_and_Ecosystem; Protection
Annex A source printed page: 135', 31),
  (N'5.32', N'5', 2, N'Control', N'Intellectual property rights', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify
Operational Capabilities: Legal_and_compliance
Security Domains: Governance_and_Ecosystem
Annex A source printed page: 135', 32),
  (N'5.33', N'5', 2, N'Control', N'Protection of records', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify; Protect
Operational Capabilities: Legal_and_compliance; Asset_management; Information_protection
Security Domains: Defence
Annex A source printed page: 135', 33),
  (N'5.34', N'5', 2, N'Control', N'Privacy and protection of PII', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify; Protect
Operational Capabilities: Information_protection; Legal_and_compliance
Security Domains: Protection
Annex A source printed page: 135', 34),
  (N'5.35', N'5', 2, N'Control', N'Independent review of information security', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive; Corrective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify; Protect
Operational Capabilities: Information_security_assurance
Security Domains: Governance_and_Ecosystem
Annex A source printed page: 135', 35),
  (N'5.36', N'5', 2, N'Control', N'Compliance with policies, rules and standards for information security', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify; Protect
Operational Capabilities: Legal_and_compliance; Information_security_assurance
Security Domains: Governance_and_Ecosystem
Annex A source printed page: 135', 36),
  (N'5.37', N'5', 2, N'Control', N'Documented operating procedures', N'Theme: Organizational
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive; Corrective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect; Recover
Operational Capabilities: Asset_management; Physical_security; System_and_network_security; Application_security; Secure_configuration; Identity_and_access_management; Threat_and_vulnerability_management; Continuity; Information_security_event_management
Security Domains: Governance_and_Ecosystem; Protection; Defence
Annex A source printed page: 135', 37),
  (N'6.1', N'6', 2, N'Control', N'Screening', N'Theme: People
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Human_resource_security
Security Domains: Governance_and_Ecosystem
Annex A source printed page: 135', 1),
  (N'6.2', N'6', 2, N'Control', N'Terms and conditions of employment', N'Theme: People
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Human_resource_security
Security Domains: Governance_and_Ecosystem
Annex A source printed page: 136', 2),
  (N'6.3', N'6', 2, N'Control', N'Information security awareness, education and training', N'Theme: People
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Human_resource_security
Security Domains: Governance_and_Ecosystem
Annex A source printed page: 136', 3),
  (N'6.4', N'6', 2, N'Control', N'Disciplinary process', N'Theme: People
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive; Corrective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect; Respond
Operational Capabilities: Human_resource_security
Security Domains: Governance_and_Ecosystem
Annex A source printed page: 136', 4),
  (N'6.5', N'6', 2, N'Control', N'Responsibilities after termination or change of employment', N'Theme: People
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Human_resource_security; Asset_management
Security Domains: Governance_and_Ecosystem
Annex A source printed page: 136', 5),
  (N'6.6', N'6', 2, N'Control', N'Confidentiality or non-disclosure agreements', N'Theme: People
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality
Cybersecurity Concepts: Protect
Operational Capabilities: Human_resource_security; Information_protection; Supplier_relationships
Security Domains: Governance_and_Ecosystem
Annex A source printed page: 136', 6),
  (N'6.7', N'6', 2, N'Control', N'Remote working', N'Theme: People
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Asset_management; Information_protection; Physical_security; System_and_network_security
Security Domains: Protection
Annex A source printed page: 136', 7),
  (N'6.8', N'6', 2, N'Control', N'Information security event reporting', N'Theme: People
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Detective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Detect
Operational Capabilities: Information_security_event_management
Security Domains: Defence
Annex A source printed page: 136', 8),
  (N'7.1', N'7', 2, N'Control', N'Physical security perimeters', N'Theme: Physical
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Physical_security
Security Domains: Protection
Annex A source printed page: 136', 1),
  (N'7.2', N'7', 2, N'Control', N'Physical entry', N'Theme: Physical
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Physical_security; Identity_and_Access_Management
Security Domains: Protection
Annex A source printed page: 136', 2),
  (N'7.3', N'7', 2, N'Control', N'Securing offices, rooms and facilities', N'Theme: Physical
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Physical_security; Asset_management
Security Domains: Protection
Annex A source printed page: 136', 3),
  (N'7.4', N'7', 2, N'Control', N'Physical security monitoring', N'Theme: Physical
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive; Detective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect; Detect
Operational Capabilities: Physical_security
Security Domains: Protection; Defence
Annex A source printed page: 136', 4),
  (N'7.5', N'7', 2, N'Control', N'Protecting against physical and environmental threats', N'Theme: Physical
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Physical_security
Security Domains: Protection
Annex A source printed page: 137', 5),
  (N'7.6', N'7', 2, N'Control', N'Working in secure areas', N'Theme: Physical
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Physical_security
Security Domains: Protection
Annex A source printed page: 137', 6),
  (N'7.7', N'7', 2, N'Control', N'Clear desk and clear screen', N'Theme: Physical
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality
Cybersecurity Concepts: Protect
Operational Capabilities: Physical_security
Security Domains: Protection
Annex A source printed page: 137', 7),
  (N'7.8', N'7', 2, N'Control', N'Equipment siting and protection', N'Theme: Physical
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Physical_security; Asset_management
Security Domains: Protection
Annex A source printed page: 137', 8),
  (N'7.9', N'7', 2, N'Control', N'Security of assets off-premises', N'Theme: Physical
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Physical_security; Asset_management
Security Domains: Protection
Annex A source printed page: 137', 9),
  (N'7.10', N'7', 2, N'Control', N'Storage media', N'Theme: Physical
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Physical_security; Asset_management
Security Domains: Protection
Annex A source printed page: 137', 10),
  (N'7.11', N'7', 2, N'Control', N'Supporting utilities', N'Theme: Physical
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive; Detective
Information Security Properties: Integrity; Availability
Cybersecurity Concepts: Protect; Detect
Operational Capabilities: Physical_security
Security Domains: Protection
Annex A source printed page: 137', 11),
  (N'7.12', N'7', 2, N'Control', N'Cabling security', N'Theme: Physical
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Physical_security
Security Domains: Protection
Annex A source printed page: 137', 12),
  (N'7.13', N'7', 2, N'Control', N'Equipment maintenance', N'Theme: Physical
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Physical_security; Asset_management
Security Domains: Protection; Resilience
Annex A source printed page: 137', 13),
  (N'7.14', N'7', 2, N'Control', N'Secure disposal or re-use of equipment', N'Theme: Physical
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality
Cybersecurity Concepts: Protect
Operational Capabilities: Physical_security; Asset_management
Security Domains: Protection
Annex A source printed page: 137', 14),
  (N'8.1', N'8', 2, N'Control', N'User endpoint devices', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Asset_management; Information_protection
Security Domains: Protection
Annex A source printed page: 137', 1),
  (N'8.2', N'8', 2, N'Control', N'Privileged access rights', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Identity_and_access_management
Security Domains: Protection
Annex A source printed page: 137', 2),
  (N'8.3', N'8', 2, N'Control', N'Information access restriction', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Identity_and_access_management
Security Domains: Protection
Annex A source printed page: 137', 3),
  (N'8.4', N'8', 2, N'Control', N'Access to source code', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Identity_and_access_management; Application_security; Secure_configuration
Security Domains: Protection
Annex A source printed page: 137', 4),
  (N'8.5', N'8', 2, N'Control', N'Secure authentication', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Identity_and_access_management
Security Domains: Protection
Annex A source printed page: 137', 5),
  (N'8.6', N'8', 2, N'Control', N'Capacity management', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive; Detective
Information Security Properties: Integrity; Availability
Cybersecurity Concepts: Identify; Protect; Detect
Operational Capabilities: Continuity
Security Domains: Governance_and_Ecosystem; Protection
Annex A source printed page: 138', 6),
  (N'8.7', N'8', 2, N'Control', N'Protection against malware', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive; Detective; Corrective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect; Detect
Operational Capabilities: System_and_network_security; Information_protection
Security Domains: Protection; Defence
Annex A source printed page: 138', 7),
  (N'8.8', N'8', 2, N'Control', N'Management of technical vulnerabilities', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify; Protect
Operational Capabilities: Threat_and_vulnerability_management
Security Domains: Governance_and_Ecosystem; Protection; Defence
Annex A source printed page: 138', 8),
  (N'8.9', N'8', 2, N'Control', N'Configuration management', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Secure_configuration
Security Domains: Protection
Annex A source printed page: 138', 9),
  (N'8.10', N'8', 2, N'Control', N'Information deletion', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality
Cybersecurity Concepts: Protect
Operational Capabilities: Information_protection; Legal_and_compliance
Security Domains: Protection
Annex A source printed page: 138', 10),
  (N'8.11', N'8', 2, N'Control', N'Data masking', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality
Cybersecurity Concepts: Protect
Operational Capabilities: Information_protection
Security Domains: Protection
Annex A source printed page: 138', 11),
  (N'8.12', N'8', 2, N'Control', N'Data leakage prevention', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive; Detective
Information Security Properties: Confidentiality
Cybersecurity Concepts: Protect; Detect
Operational Capabilities: Information_protection
Security Domains: Protection; Defence
Annex A source printed page: 138', 12),
  (N'8.13', N'8', 2, N'Control', N'Information backup', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Corrective
Information Security Properties: Integrity; Availability
Cybersecurity Concepts: Recover
Operational Capabilities: Continuity
Security Domains: Protection
Annex A source printed page: 138', 13),
  (N'8.14', N'8', 2, N'Control', N'Redundancy of information processing facilities', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Continuity; Asset_management
Security Domains: Protection; Resilience
Annex A source printed page: 138', 14),
  (N'8.15', N'8', 2, N'Control', N'Logging', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Detective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Detect
Operational Capabilities: Information_security_event_management
Security Domains: Protection; Defence
Annex A source printed page: 138', 15),
  (N'8.16', N'8', 2, N'Control', N'Monitoring activities', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Detective; Corrective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Detect; Respond
Operational Capabilities: Information_security_event_management
Security Domains: Defence
Annex A source printed page: 138', 16),
  (N'8.17', N'8', 2, N'Control', N'Clock synchronization', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Detective
Information Security Properties: Integrity
Cybersecurity Concepts: Protect; Detect
Operational Capabilities: Information_security_event_management
Security Domains: Protection; Defence
Annex A source printed page: 138', 17),
  (N'8.18', N'8', 2, N'Control', N'Use of privileged utility programs', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: System_and_network_security; Secure_configuration; Application_security
Security Domains: Protection
Annex A source printed page: 138', 18),
  (N'8.19', N'8', 2, N'Control', N'Installation of software on operational systems', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Secure_configuration; Application_security
Security Domains: Protection
Annex A source printed page: 138', 19),
  (N'8.20', N'8', 2, N'Control', N'Networks security', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive; Detective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect; Detect
Operational Capabilities: System_and_network_security
Security Domains: Protection
Annex A source printed page: 139', 20),
  (N'8.21', N'8', 2, N'Control', N'Security of network services', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: System_and_network_security
Security Domains: Protection
Annex A source printed page: 139', 21),
  (N'8.22', N'8', 2, N'Control', N'Segregation of networks', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: System_and_network_security
Security Domains: Protection
Annex A source printed page: 139', 22),
  (N'8.23', N'8', 2, N'Control', N'Web filtering', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: System_and_network_security
Security Domains: Protection
Annex A source printed page: 139', 23),
  (N'8.24', N'8', 2, N'Control', N'Use of cryptography', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Secure_configuration
Security Domains: Protection
Annex A source printed page: 139', 24),
  (N'8.25', N'8', 2, N'Control', N'Secure development life cycle', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Application_security; System_and_network_security
Security Domains: Protection
Annex A source printed page: 139', 25),
  (N'8.26', N'8', 2, N'Control', N'Application security requirements', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Application_security; System_and_network_security
Security Domains: Protection; Defence
Annex A source printed page: 139', 26),
  (N'8.27', N'8', 2, N'Control', N'Secure system architecture and engineering principles', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Application_security; System_and_network_security
Security Domains: Protection
Annex A source printed page: 139', 27),
  (N'8.28', N'8', 2, N'Control', N'Secure coding', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Application_security; System_and_network_security
Security Domains: Protection
Annex A source printed page: 139', 28),
  (N'8.29', N'8', 2, N'Control', N'Security testing in development and acceptance', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify
Operational Capabilities: Application_security; Information_security_assurance; System_and_network_security
Security Domains: Protection
Annex A source printed page: 139', 29),
  (N'8.30', N'8', 2, N'Control', N'Outsourced development', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive; Detective
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Identify; Protect; Detect
Operational Capabilities: System_and_network_security; Application_security; Supplier_relationships_security
Security Domains: Governance_and_Ecosystem; Protection
Annex A source printed page: 139', 30),
  (N'8.31', N'8', 2, N'Control', N'Separation of development, test and production environments', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Application_security; System_and_network_security
Security Domains: Protection
Annex A source printed page: 140', 31),
  (N'8.32', N'8', 2, N'Control', N'Change management', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: Application_security; System_and_network_security
Security Domains: Protection
Annex A source printed page: 140', 32),
  (N'8.33', N'8', 2, N'Control', N'Test information', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity
Cybersecurity Concepts: Protect
Operational Capabilities: Information_protection
Security Domains: Protection
Annex A source printed page: 140', 33),
  (N'8.34', N'8', 2, N'Control', N'Protection of information systems during audit testing', N'Theme: Technological
Annex A Table A.1 attributes (review metadata; not a GRAC control-domain assignment):
Control Type: Preventive
Information Security Properties: Confidentiality; Integrity; Availability
Cybersecurity Concepts: Protect
Operational Capabilities: System_and_network_security; Information_protection
Security Domains: Governance_and_Ecosystem; Protection
Annex A source printed page: 140', 34),
  (N'Annex A', NULL, 1, N'Annex', N'Using attributes', N'Informative annex. Attribute values are examples; organizations may define their own attributes and values.', 5),
  (N'A.1', N'Annex A', 2, N'Annex Section', N'General', N'General guidance on use of attributes.', 1),
  (N'A.2', N'Annex A', 2, N'Annex Section', N'Organizational views', N'Illustrative organizational views and event examples.', 2),
  (N'Annex B', NULL, 1, N'Annex', N'Correspondence with ISO/IEC 27002:2013', N'Informative correspondence tables; mappings do not imply identical scope or wording.', 6),
  (N'B.1', N'Annex B', 2, N'Annex Section', N'Correspondence from 2022 to 2013', N'Current-edition controls mapped to legacy references.', 1),
  (N'B.2', N'Annex B', 2, N'Annex Section', N'Correspondence from 2013 to 2022', N'Legacy controls mapped to current-edition references.', 2);
INSERT #stmt(stmt_ref, node_ref, stmt_title, stmt_text, stmt_type, remarks, display_order) VALUES
  (N'5.1-CS', N'5.1', N'Control statement', N'Information security policy and topic-specific policies should be defined, approved by management, published, communicated to and acknowledged by relevant personnel and relevant interested parties, and reviewed at planned intervals and if significant changes occur.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 9–10.', 1),
  (N'5.1-PUR', N'5.1', N'Purpose', N'To ensure continuing suitability, adequacy, effectiveness of management direction and support for information security in accordance with business, legal, statutory, regulatory and contractual requirements.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 9–10.', 2),
  (N'5.1-GUID-01', N'5.1', N'Guidance summary (part 1)', N'At the highest level, the organization should define an “information security policy” which is approved by top management and which sets out the organization’s approach to managing its information security.

The information security policy should take into consideration requirements derived from:

a) business strategy and requirements;

b) regulations, legislation and contracts;

c) the current and projected information security risks and threats.

The information security policy should contain statements concerning:

a) definition of information security;

b) information security objectives or the framework for setting information security objectives;

c) principles to guide all activities relating to information security;

d) commitment to satisfy applicable requirements related to information security;

e) commitment to continual improvement of the information security management system;

f) assignment of responsibilities for information security management to defined roles;

g) procedures for handling exemptions and exceptions.

Top management should approve any changes to the information security policy.

At a lower level, the information security policy should be supported by topic-specific policies as needed, to further mandate the implementation of information security controls.

Topic-specific policies are typically structured to address the needs of certain target groups within an organization or to cover certain security areas.

Topic-specific policies should be aligned with and complementary to the information security policy of the organization.

Examples of such topics include:

a) access control;

b) physical and environmental security;

c) asset management;

d) information transfer;

e) secure configuration and handling of user endpoint devices;

f) networking security;

g) information security incident management;

h) backup;

i) cryptography and key management;

j) information classification and handling;

k) management of technical vulnerabilities;

l) secure development.

The responsibility for the development, review and approval of the topic-specific policies should be allocated to relevant personnel based on their appropriate level of authority and technical competency.

The review should include assessing opportunities for improvement of the organization’s information security policy and topic-specific policies and managing information security in response to changes to:

a) the organization’s business strategy;

b) the organization’s technical environment;

c) regulations, statutes, legislation and contracts;

d) information security risks;

e) the current and projected information security threat environment;

f) lessons learned from information security events and incidents.

The review of information security policy and topic-specific policies should take the results of management reviews and audits into account.

Review and update of other related policies should be considered when one policy is changed to maintain consistency.

The information security policy and topic-specific policies should be communicated to relevant personnel and interested parties in a form that is relevant, accessible and understandable to the intended reader.

Recipients of the policies should be required to acknowledge they understand and agree to comply with the policies where applicable.

The organization can determine the formats and names of these policy documents that meet the organization’s needs.

In some organizations, the information security policy and topic-specific policies can be in a single document.

The organization can name these topic-specific policies as standards, directives, policies or others.

If the information security policy or any topic-specific policy is distributed outside the organization, care should be taken not to improperly disclose confidential information.

Table 1 illustrates the differences between information security policy and topic-specific policy.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 9–10.', 3),
  (N'5.1-GUID-02', N'5.1', N'Guidance summary (part 2)', N'Table 1 — Differences between information security policy and topic-specific policy
Information security policy:

Level of detail—General or high-level;

Documented and formally approved by—Top management.

Topic-specific policy:

Level of detail—Specific and detailed;

Documented and formally approved by—Appropriate level of management.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 9–10.', 4),
  (N'5.1-OI', N'5.1', N'Other information', N'Topic-specific policies can vary across organizations.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 9–10.', 5),
  (N'5.2-CS', N'5.2', N'Control statement', N'Information security roles and responsibilities should be defined and allocated according to the organization needs.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 11–12.', 1),
  (N'5.2-PUR', N'5.2', N'Purpose', N'To establish a defined, approved and understood structure for the implementation, operation and management of information security within the organization.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 11–12.', 2),
  (N'5.2-GUID-01', N'5.2', N'Guidance summary (part 1)', N'Allocation of information security roles and responsibilities should be done in accordance with the information security policy and topic-specific policies (see 5.1). The organization should define and manage responsibilities for:
a) protection of information and other associated assets;
b) carrying out specific information security processes;
c) information security risk management activities and in particular acceptance of residual risks (e.g. to risk owners);
d) all personnel using an organization’s information and other associated assets.
These responsibilities should be supplemented, where necessary, with more detailed guidance for specific sites and information processing facilities. Individuals with allocated information security responsibilities can assign security tasks to others. However, they remain accountable and should determine that any delegated tasks have been correctly performed.
Each security area for which individuals are responsible should be defined, documented and communicated. Authorization levels should be defined and documented. Individuals who take on a specific information security role should be competent in the knowledge and skills required by the role and should be supported to keep up to date with developments related to the role and required in order to fulfil the responsibilities of the role.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 11–12.', 3),
  (N'5.2-OI', N'5.2', N'Other information', N'Many organizations appoint an information security manager to take overall responsibility for the development and implementation of information security and to support the identification of risks and mitigating controls.
However, responsibility for resourcing and implementing the controls often remains with individual managers. One common practice is to appoint an owner for each asset who then becomes responsible for its day-to-day protection.
Depending on the size and resourcing of an organization, information security can be covered by dedicated roles or duties carried out in addition to existing roles.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 11–12.', 4),
  (N'5.3-CS', N'5.3', N'Control statement', N'Conflicting duties and conflicting areas of responsibility should be segregated.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 12–13.', 1),
  (N'5.3-PUR', N'5.3', N'Purpose', N'To reduce the risk of fraud, error and bypassing of information security controls.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 12–13.', 2),
  (N'5.3-GUID-01', N'5.3', N'Guidance summary (part 1)', N'Segregation of duties and areas of responsibility aims to separate conflicting duties between different individuals in order to prevent one individual from executing potential conflicting duties on their own.
The organization should determine which duties and areas of responsibility need to be segregated. The following are examples of activities that can require segregation:
a) initiating, approving and executing a change;
b) requesting, approving and implementing access rights;
c) designing, implementing and reviewing code;
d) developing software and administering production systems;
e) using and administering applications;
f) using applications and administering databases;
g) designing, auditing and assuring information security controls.
The possibility of collusion should be considered in designing the segregation controls. Small organizations can find segregation of duties difficult to achieve, but the principle should be applied as far as is possible and practicable. Whenever it is difficult to segregate, other controls should be considered, such as monitoring of activities, audit trails and management supervision.
Care should be taken when using role-based access control systems to ensure that persons are not granted conflicting roles. When there is a large number of roles, the organization should consider using automated tools to identify conflicts and facilitate their removal. Roles should be carefully defined and provisioned to minimize access problems if a role is removed or reassigned.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 12–13.', 3),
  (N'5.4-CS', N'5.4', N'Control statement', N'Management should require all personnel to apply information security in accordance with the established information security policy, topic-specific policies and procedures of the organization.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 13–14.', 1),
  (N'5.4-PUR', N'5.4', N'Purpose', N'To ensure management understand their role in information security and undertake actions aiming to ensure all personnel are aware of and fulfil their information security responsibilities.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 13–14.', 2),
  (N'5.4-GUID-01', N'5.4', N'Guidance summary (part 1)', N'Management should demonstrate support of the information security policy, topic-specific policies, procedures and information security controls.
Management responsibilities should include ensuring that personnel:
a) are properly briefed on their information security roles and responsibilities prior to being granted access to the organization’s information and other associated assets;
b) are provided with guidelines which state the information security expectations of their role within the organization;
c) are mandated to fulfil the information security policy and topic-specific policies of the organization;
d) achieve a level of awareness of information security relevant to their roles and responsibilities within the organization (see 6.3);
e) compliance with the terms and conditions of employment, contract or agreement, including the organization’s information security policy and appropriate methods of working;
f) continue to have the appropriate information security skills and qualifications through ongoing professional education;
g) where practicable, are provided with a confidential channel for reporting violations of information security policy, topic-specific policies or procedures for information security (“whistleblowing”). This can allow for anonymous reporting, or have provisions to ensure that knowledge of the identity of the reporter is known only to those who need to deal with such reports;
h) are provided with adequate resources and project planning time for implementing the organization’s security-related processes and controls.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 13–14.', 3),
  (N'5.5-CS', N'5.5', N'Control statement', N'The organization should establish and maintain contact with relevant authorities.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 14–15.', 1),
  (N'5.5-PUR', N'5.5', N'Purpose', N'To ensure appropriate flow of information takes place with respect to information security between the organization and relevant legal, regulatory and supervisory authorities.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 14–15.', 2),
  (N'5.5-GUID-01', N'5.5', N'Guidance summary (part 1)', N'The organization should specify when and by whom authorities (e.g. law enforcement, regulatory bodies, supervisory authorities) should be contacted and how identified information security incidents should be reported in a timely manner.
Contacts with authorities should also be used to facilitate the understanding about the current and upcoming expectations of these authorities (e.g. applicable information security regulations).', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 14–15.', 3),
  (N'5.5-OI', N'5.5', N'Other information', N'Organizations under attack can request authorities to take action against the attack source.
Maintaining such contacts can be a requirement to support information security incident management (see 5.24 to 5.28) or the contingency planning and business continuity processes (see 5.29 and 5.30). Contacts with regulatory bodies are also useful to anticipate and prepare for upcoming changes in relevant laws or regulations that affect the organization. Contacts with other authorities include utilities, emergency services, electricity suppliers and health and safety [e.g. fire departments (in connection with business continuity), telecommunication providers (in connection with line routing and availability) and water suppliers (in connection with cooling facilities for equipment)].', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 14–15.', 4),
  (N'5.6-CS', N'5.6', N'Control statement', N'The organization should establish and maintain contact with special interest groups or other specialist security forums and professional associations.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 15–16.', 1),
  (N'5.6-PUR', N'5.6', N'Purpose', N'To ensure appropriate flow of information takes place with respect to information security.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 15–16.', 2),
  (N'5.6-GUID-01', N'5.6', N'Guidance summary (part 1)', N'Membership of special interest groups or forums should be considered as a means to:
a) improve knowledge about best practices and stay up to date with relevant security information;
b) ensure the understanding of the information security environment is current;
c) receive early warnings of alerts, advisories and patches pertaining to attacks and vulnerabilities;
d) gain access to specialist information security advice;
e) share and exchange information about new technologies, products, services, threats or vulnerabilities;
f) provide suitable liaison points when dealing with information security incidents (see 5.24 to 5.28).', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 15–16.', 3),
  (N'5.7-CS', N'5.7', N'Control statement', N'Information relating to information security threats should be collected and analysed to produce threat intelligence.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 15–16.', 1),
  (N'5.7-PUR', N'5.7', N'Purpose', N'To provide awareness of the organization’s threat environment so that the appropriate mitigation actions can be taken.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 15–16.', 2),
  (N'5.7-GUID-01', N'5.7', N'Guidance summary (part 1)', N'Information about existing or emerging threats is collected and analysed in order to:
a) facilitate informed actions to prevent the threats from causing harm to the organization;
b) reduce the impact of such threats.
Threat intelligence can be divided into three layers, which should all be considered:
a) strategic threat intelligence: exchange of high-level information about the changing threat landscape (e.g. types of attackers or types of attacks);
b) tactical threat intelligence: information about attacker methodologies, tools and technologies involved;
c) operational threat intelligence: details about specific attacks, including technical indicators.
Threat intelligence should be:
a) relevant (i.e. related to the protection of the organization);
b) insightful (i.e. providing the organization with an accurate and detailed understanding of the threat landscape);
c) contextual, to provide situational awareness (i.e. adding context to the information based on the time of events, where they occur, previous experiences and prevalence in similar organizations);
d) actionable (i.e. the organization can act on information quickly and effectively).
Threat intelligence activities should include:
a) establishing objectives for threat intelligence production;
b) identifying, vetting and selecting internal and external information sources that are necessary and appropriate to provide information required for the production of threat intelligence;
c) collecting information from selected sources, which can be internal and external;
d) processing information collected to prepare it for analysis (e.g. by translating, formatting or corroborating information);
e) analysing information to understand how it relates and is meaningful to the organization;
f) communicating and sharing it to relevant individuals in a format that can be understood.
Threat intelligence should be analysed and later used:
a) by implementing processes to include information gathered from threat intelligence sources into the organization’s information security risk management processes;
b) as additional input to technical preventive and detective controls like firewalls, intrusion detection system, or anti malware solutions;
c) as input to the information security test processes and techniques.
The organization should share threat intelligence with other organizations on a mutual basis in order to improve overall threat intelligence.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 15–16.', 3),
  (N'5.7-OI', N'5.7', N'Other information', N'Organizations can use threat intelligence to prevent, detect, or respond to threats. Organizations can produce threat intelligence, but more typically receive and make use of threat intelligence produced by other sources.
Threat intelligence is often provided by independent providers or advisors, government agencies or collaborative threat intelligence groups.
The effectiveness of controls such as 5.25, 8.7, 8.16 or 8.23, depends on the quality of available threat intelligence.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 15–16.', 4),
  (N'5.8-CS', N'5.8', N'Control statement', N'Information security should be integrated into project management.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 17–18.', 1),
  (N'5.8-PUR', N'5.8', N'Purpose', N'To ensure information security risks related to projects and deliverables are effectively addressed in project management throughout the project life cycle.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 17–18.', 2),
  (N'5.8-GUID-01', N'5.8', N'Guidance summary (part 1)', N'Information security should be integrated into project management to ensure information security risks are addressed as part of the project management. This can be applied to any type of project regardless of its complexity, size, duration, discipline or application area (e.g. a project for a core business process, ICT, facility management or other supporting processes).
The project management in use should require that:
a) information security risks are assessed and treated at an early stage and periodically as part of project risks throughout the project life cycle;
b) information security requirements [e.g. application security requirements (8.26), requirements for complying with intellectual property rights (5.32), etc.] are addressed in the early stages of projects;
c) information security risks associated with the execution of projects, such as security of internal and external communication aspects are considered and treated throughout the project life cycle;
d) progress on information security risk treatment is reviewed and effectiveness of the treatment is evaluated and tested.
The appropriateness of the information security considerations and activities should be followed up at predefined stages by suitable persons or governance bodies, such as the project steering committee. Responsibilities and authorities for information security relevant to the project should be defined and allocated to specified roles.
Information security requirements for products or services to be delivered by the project should be determined using various methods, including deriving compliance requirements from information security policy, topic-specific policies and regulations. Further information security requirements can be derived from activities such as threat modelling, incident reviews, use of vulnerability thresholds or contingency planning, thus ensuring that the architecture and design of information systems are protected against known threats based on the operational environment.
Information security requirements should be determined for all types of projects, not only ICT development projects. The following should also be considered when determining these requirements:
a) what information is involved (information determination), what are the corresponding information security needs (classification; see 5.12) and the potential negative business impact which can result from lack of adequate security;
b) the required protection needs of information and other associated assets involved, particularly in terms of confidentiality, integrity and availability;
c) the level of confidence or assurance required towards the claimed identity of entities in order to derive the authentication requirements;
d) access provisioning and authorization processes, for customers and other potential business users as well as for privileged or technical users such as relevant project members, potential operation staff or external suppliers;
e) informing users of their duties and responsibilities;
f) requirements derived from business processes, such as transaction logging and monitoring, non-repudiation requirements;
g) requirements mandated by other information security controls (e.g. interfaces to logging and monitoring or data leakage detection systems);
h) compliance with the legal, statutory, regulatory and contractual environment in which the organization operates;
i) level of confidence or assurance required for third parties to meet the organization’s information security policy and topic-specific policies including relevant security clauses in any agreements or contracts.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 17–18.', 3),
  (N'5.8-OI', N'5.8', N'Other information', N'The project development approach, such as waterfall life cycle or agile life cycle, should support information security in a structured way that can be adapted to suit the assessed severity of the information security risks, based on the character of the project. Early consideration of information security requirements for the product or service (e.g. at the planning and design stages), can lead to more effective and cost-efficient solutions for quality and information security. ISO 21500 and ISO 21502 provide guidance on concepts and processes of project management that are important for the performance of projects.
ISO/IEC 27005 provides guidance on the use of risk management processes to identify controls to meet information security requirements.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 17–18.', 4),
  (N'5.9-CS', N'5.9', N'Control statement', N'An inventory of information and other associated assets, including owners, should be developed and maintained.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 18–20.', 1),
  (N'5.9-PUR', N'5.9', N'Purpose', N'To identify the organization’s information and other associated assets in order to preserve their information security and assign appropriate ownership.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 18–20.', 2),
  (N'5.9-GUID-01', N'5.9', N'Guidance summary (part 1)', N'Inventory
The organization should identify its information and other associated assets and determine their importance in terms of information security. Documentation should be maintained in dedicated or existing inventories as appropriate.
The inventory of information and other associated assets should be accurate, up to date, consistent and aligned with other inventories. Options for ensuring accuracy of an inventory of information and other associated assets include:
a) conducting regular reviews of identified information and other associated assets against the asset inventory;
b) automatically enforcing an inventory update in the process of installing, changing or removing an asset.
The location of an asset should be included in the inventory as appropriate.
The inventory does not need to be a single list of information and other associated assets. Considering that the inventory should be maintained by the relevant functions, it can be seen as a set of dynamic inventories, such as inventories for information assets, hardware, software, virtual machines (VMs), facilities, personnel, competence, capabilities and records.
Each asset should be classified in accordance with the classification of the information (see 5.12) associated to that asset.
The granularity of the inventory of information and other associated assets should be at a level appropriate for the needs of the organization. Sometimes specific instances of assets in the information life cycle are not feasible to be documented due to the nature of the asset. An example of a short-lived asset is a VM instance whose life cycle can be of short duration.
Ownership
For the identified information and other associated assets, ownership of the asset should be assigned to an individual or a group and the classification should be identified (see 5.12, 5.13). A process to ensure timely assignment of asset ownership should be implemented. Ownership should be assigned when assets are created or when assets are transferred to the organization. Asset ownership should be reassigned as necessary when current asset owners leave or change job roles.
Owner duties
The asset owner should be responsible for the proper management of an asset over the whole asset life cycle, ensuring that:
a) information and other associated assets are inventoried;
b) information and other associated assets are appropriately classified and protected;
c) the classification is reviewed periodically;
d) components supporting technology assets are listed and linked, such as database, storage, software components and sub-components;
e) requirements for the acceptable use of information and other associated assets (see 5.10) are established;
f) access restrictions correspond with the classification and that they are effective and are reviewed periodically;
g) information and other associated assets, when deleted or disposed, are handled in a secure manner and removed from the inventory;
h) they are involved in the identification and management of risks associated with their asset(s);
i) they support personnel who have the roles and responsibilities of managing their information.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 18–20.', 3),
  (N'5.9-OI', N'5.9', N'Other information', N'Inventories of information and other associated assets are often necessary to ensure the effective protection of information and can be required for other purposes, such as health and safety, insurance or financial reasons. Inventories of information and other associated assets also support risk management, audit activities, vulnerability management, incident response and recovery planning.
Tasks and responsibilities can be delegated (e.g. to a custodian looking after the assets on a daily basis), but the person or group who delegated them remains accountable.
It can be useful to designate groups of information and other associated assets which act together to provide a particular service. In this case, the owner of this service is accountable for the delivery of the service, including the operation of its assets.
See ISO/IEC 19770-1 for additional information on information technology (IT) asset management. See ISO 55001 for additional information on asset management.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 18–20.', 4),
  (N'5.10-CS', N'5.10', N'Control statement', N'Rules for the acceptable use and procedures for handling information and other associated assets should be identified, documented and implemented.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 20–21.', 1),
  (N'5.10-PUR', N'5.10', N'Purpose', N'To ensure information and other associated assets are appropriately protected, used and handled.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 20–21.', 2),
  (N'5.10-GUID-01', N'5.10', N'Guidance summary (part 1)', N'Personnel and external party users using or having access to the organization’s information and other associated assets should be made aware of the information security requirements for protecting and handling the organization’s information and other associated assets. They should be responsible for their use of any information processing facilities.
The organization should establish a topic-specific policy on the acceptable use of information and other associated assets and communicate it to anyone who uses or handles information and other associated assets. The topic-specific policy on acceptable use should provide clear direction on how individuals are expected to use information and other associated assets. The topic-specific policy should state:
a) expected and unacceptable behaviours of individuals from an information security perspective;
b) permitted and prohibited use of information and other associated assets;
c) monitoring activities being performed by the organization.
Acceptable use procedures should be drawn up for the full information life cycle in accordance with its classification (see 5.12) and determined risks. The following items should be considered:
a) access restrictions supporting the protection requirements for each level of classification;
b) maintenance of a record of the authorized users of information and other associated assets;
c) protection of temporary or permanent copies of information to a level consistent with the protection of the original information;
d) storage of assets associated with information in accordance with manufacturers’ specifications (see 7.8);
e) clear marking of all copies of storage media (electronic or physical) for the attention of the authorized recipient (see 7.10);
f) authorization of disposal of information and other associated assets and supported deletion method(s) (see 8.10).', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 20–21.', 3),
  (N'5.10-OI', N'5.10', N'Other information', N'It can be the case that the assets concerned do not directly belong to the organization, such as public cloud services. The use of such third-party assets and any assets of the organization associated with such external assets (e.g. information, software) should be identified as applicable and controlled, for example, through agreements with cloud service providers. Care should also be taken when a collaborative working environment is used.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 20–21.', 4),
  (N'5.11-CS', N'5.11', N'Control statement', N'Personnel and other interested parties as appropriate should return all the organization’s assets in their possession upon change or termination of their employment, contract or agreement.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 21–22.', 1),
  (N'5.11-PUR', N'5.11', N'Purpose', N'To protect the organization’s assets as part of the process of changing or terminating employment, contract or agreement.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 21–22.', 2),
  (N'5.11-GUID-01', N'5.11', N'Guidance summary (part 1)', N'The change or termination process should be formalized to include the return of all previously issued physical and electronic assets owned by or entrusted to the organization.
In cases where personnel and other interested parties purchase the organization’s equipment or use their own personal equipment, procedures should be followed to ensure that all relevant information is traced and transferred to the organization and securely deleted from the equipment (see 7.14).
In cases where personnel and other interested parties have knowledge that is important to ongoing operations, that information should be documented and transferred to the organization.
During the notice period and thereafter, the organization should prevent unauthorized copying of relevant information (e.g. intellectual property) by personnel under notice of termination.
The organization should clearly identify and document all information and other associated assets to be returned which can include:
a) user endpoint devices;
b) portable storage devices;
c) specialist equipment;
d) authentication hardware (e.g. mechanical keys, physical tokens and smartcards) for information systems, sites and physical archives;
e) physical copies of information.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 21–22.', 3),
  (N'5.11-OI', N'5.11', N'Other information', N'It can be difficult to return information held on assets which are not owned by the organization. In such cases, it is necessary to restrict the use of information using other information security controls such as access rights management (5.18) or use of cryptography (8.24).', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 21–22.', 4),
  (N'5.12-CS', N'5.12', N'Control statement', N'Information should be classified according to the information security needs of the organization based on confidentiality, integrity, availability and relevant interested party requirements.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 22–23.', 1),
  (N'5.12-PUR', N'5.12', N'Purpose', N'To ensure identification and understanding of protection needs of information in accordance with its importance to the organization.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 22–23.', 2),
  (N'5.12-GUID-01', N'5.12', N'Guidance summary (part 1)', N'The organization should establish a topic-specific policy on information classification and communicate it to all relevant interested parties.
The organization should take into account requirements for confidentiality, integrity and availability in the classification scheme.
Classifications and associated protective controls for information should take account of business needs for sharing or restricting information, for protecting integrity of information and for assuring availability, as well as legal requirements concerning the confidentiality, integrity or availability of the information. Assets other than information can also be classified in compliance with classification of information, which is stored in, processed by or otherwise handled or protected by the asset.
Owners of information should be accountable for their classification.
The classification scheme should include conventions for classification and criteria for review of the classification over time. Results of classification should be updated in accordance with changes of the value, sensitivity and criticality of information through their life cycle.
The scheme should be aligned to the topic-specific policy on access control (see 5.1) and should be able to address specific business needs of the organization.
The classification can be determined by the level of impact that the information''s compromise would have for the organization. Each level defined in the scheme should be given a name that makes sense in the context of the classification scheme’s application.
The scheme should be consistent across the whole organization and included in its procedures so that everyone classifies information and applicable other associated assets in the same way. In this manner, everyone has a common understanding of protection requirements and applies appropriate protection.
The classification scheme used within the organization can be different from the schemes used by other organizations, even if the names for levels are similar. In addition, information moving between organizations can vary in classification depending on its context in each organization, even if their classification schemes are identical. Therefore, agreements with other organizations that include information sharing should include procedures to identify the classification of that information and to interpret the classification levels from other organizations. Correspondence between different schemes can be determined by looking for equivalence in the associated handling and protection methods.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 22–23.', 3),
  (N'5.12-OI', N'5.12', N'Other information', N'Classification provides people who deal with information with a concise indication of how to handle and protect it. Creating groups of information with similar protection needs and specifying information security procedures that apply to all the information in each group facilitates this. This approach reduces the need for case-by-case risk assessment and custom design of controls.
Information can cease to be sensitive or critical after a certain period of time. For example, when the information has been made public, it no longer has confidentiality requirements but can still require protection for its integrity and availability properties. These aspects should be taken into account, as over-classification can lead to the implementation of unnecessary controls resulting in additional expense or, on the contrary, under-classification can lead to insufficient controls to protect the information from compromise.
As an example, an information confidentiality classification scheme can be based on four levels as follows:
a) disclosure causes no harm;
b) disclosure causes minor reputational damage or minor operational impact;
c) disclosure has a significant short-term impact on operations or business objectives;
d) disclosure has a serious impact on long term business objectives or puts the survival of the organization at risk.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 22–23.', 4),
  (N'5.13-CS', N'5.13', N'Control statement', N'An appropriate set of procedures for information labelling should be developed and implemented in accordance with the information classification scheme adopted by the organization.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 23–24.', 1),
  (N'5.13-PUR', N'5.13', N'Purpose', N'To facilitate the communication of classification of information and support automation of information processing and management.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 23–24.', 2),
  (N'5.13-GUID-01', N'5.13', N'Guidance summary (part 1)', N'Procedures for information labelling should cover information and other associated assets in all formats. The labelling should reflect the classification scheme established in 5.12. The labels should be easily recognizable. The procedures should give guidance on where and how labels are attached in consideration of how the information is accessed or the assets are handled depending on the types of storage media. The procedures can define:
a) cases where labelling is omitted (e.g. labelling of non-confidential information to reduce workloads);
b) how to label information sent by or stored on electronic or physical means, or any other format;
c) how to handle cases where labelling is not possible (e.g. due to technical restrictions).
Examples of labelling techniques include:
a) physical labels;
b) headers and footers;
c) metadata;
d) watermarking;
e) rubber-stamps.
Digital information should utilize metadata in order to identify, manage and control information, especially with regard to confidentiality. Metadata should also enable efficient and correct searching for information. Metadata should facilitate systems to interact and make decisions based on the associated classification labels.
The procedures should describe how to attach metadata to information, what labels to use and how data should be handled, in line with the organization’s information model and ICT architecture.
Relevant additional metadata should be added by systems when they process information depending on its information security properties.
Personnel and other interested parties should be made aware of labelling procedures. All personnel should be provided with the necessary training to ensure that information is correctly labelled and handled accordingly.
Output from systems containing information that is classified as being sensitive or critical should carry an appropriate classification label.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 23–24.', 3),
  (N'5.13-OI', N'5.13', N'Other information', N'Labelling of classified information is a key requirement for information sharing.
Other useful metadata that can be attached to the information is which organizational process created the information and at what time.
Labelling of information and other associated assets can sometimes have negative effects. Classified assets can be easier to identify by malicious actors for potential misuse.
Some systems do not label individual files or database records with their classification but protect all information at the highest level of classification of any of the information that it contains or is permitted to contain. It is usual in such systems to determine and then label information when it is exported.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 23–24.', 4),
  (N'5.14-CS', N'5.14', N'Control statement', N'Information transfer rules, procedures, or agreements should be in place for all types of transfer facilities within the organization and between the organization and other parties.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 24–27.', 1),
  (N'5.14-PUR', N'5.14', N'Purpose', N'To maintain the security of information transferred within an organization and with any external interested party.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 24–27.', 2),
  (N'5.14-GUID-01', N'5.14', N'Guidance summary (part 1)', N'General
The organization should establish and communicate a topic-specific policy on information transfer to all relevant interested parties.

Rules, procedures and agreements to protect information in transit should reflect the classification of the information involved.

Where information is transferred between the organization and third parties, transfer agreements (including recipient authentication) should be established and maintained to protect information in all forms in transit (see 5.10).

Information transfer can happen through electronic transfer, physical storage media transfer and verbal transfer.

For all types of information transfer, rules, procedures and agreements should include:

a) controls designed to protect transferred information from interception, unauthorized access, copying, modification, misrouting, destruction and denial of service, including levels of access control commensurate with the classification of the information involved and any special controls that are required to protect sensitive information, such as use of cryptographic techniques (see 8.24);

b) controls to ensure traceability and non-repudiation, including maintaining a chain of custody for information while in transit;

c) identification of appropriate contacts related to the transfer including information owners, risk owners, security officers and information custodians, as applicable;

d) responsibilities and liabilities in the event of information security incidents, such as loss of physical storage media or data;

e) use of an agreed labelling system for sensitive or critical information, ensuring that the meaning of the labels is immediately understood and that the information is appropriately protected (see 5.13);

f) reliability and availability of the transfer service;

g) the topic-specific policy or guidelines on acceptable use of information transfer facilities (see 5.10);

h) retention and disposal guidelines for all business records, including messages;

NOTE Local legislation and regulations can exist regarding retention and disposal of business records.

i) the consideration of any other relevant legal, statutory, regulatory and contractual requirements (see 5.31, 5.32, 5.33, 5.34) related to transfer of information (e.g.

requirements for electronic signatures).

Electronic transfer
Rules, procedures and agreements should also consider the following items when using electronic communication facilities for information transfer:

a) detection of and protection against malware that can be transmitted through the use of electronic communications (see 8.7);

b) protection of communicated sensitive electronic information that is in the form of an attachment;

c) prevention against sending documents and messages in communications to the wrong address or number;

d) obtaining approval prior to using external public services such as instant messaging, social networking, file sharing or cloud storage;

e) stronger levels of authentication when transferring information via publicly accessible networks;

f) restrictions associated with electronic communication facilities (e.g.

preventing automatic forwarding of electronic mail to external mail addresses);

g) advising personnel and other interested parties not to send short message service (SMS) or instant messages with critical information since these can be read in public places (and therefore by unauthorized persons) or stored in devices not adequately protected;

h) advising personnel and other interested parties about the problems of using fax machines or services, namely:

1) unauthorized access to built-in message stores to retrieve messages;

2) deliberate or accidental programming of machines to send messages to specific numbers.

Physical storage media transfer
When transferring physical storage media (including paper), rules, procedures and agreements should also include:

a) responsibilities for controlling and notifying transmission, dispatch and receipt;', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 24–27.', 3),
  (N'5.14-GUID-02', N'5.14', N'Guidance summary (part 2)', N'b) ensuring correct addressing and transportation of the message;

c) packaging that protects the contents from any physical damage likely to arise during transit and in accordance with any manufacturers’ specifications, for example protecting against any environmental factors that can reduce the effectiveness of restoring storage media such as exposure to heat, moisture or electromagnetic fields;

using minimum technical standards for packaging and transmission (e.g.

the use of opaque envelopes);

d) a list of authorized reliable couriers agreed by management;

e) courier identification standards;

f) depending on the classification level of the information in the storage media to be transported, use tamper evident or tamper-resistant controls (e.g.

bags, containers);

g) procedures to verify the identification of couriers;

h) approved list of third parties providing transportation or courier services depending on the classification of the information;

i) keeping logs for identifying the content of the storage media, the protection applied as well as recording the list of authorised recipients, the times of transfer to the transit custodians and receipt at the destination.

Verbal transfer
To protect verbal transfer of information, personnel and other interested parties should be reminded that they should:

a) not have confidential verbal conversations in public places or over insecure communication channels since these can be overheard by unauthorized persons;

b) not leave messages containing confidential information on answering machines or voice messages since these can be replayed by unauthorized persons, stored on communal systems or stored incorrectly as a result of misdialling;

c) be screened to the appropriate level to listen to the conversation;

d) ensure that appropriate room controls are implemented (e.g.

sound-proofing, closed door);

e) begin any sensitive conversations with a disclaimer so those present know the classification level and any handling requirements of what they are about to hear.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 24–27.', 4),
  (N'5.15-CS', N'5.15', N'Control statement', N'Rules to control physical and logical access to information and other associated assets should be established and implemented based on business and information security requirements.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 27–29.', 1),
  (N'5.15-PUR', N'5.15', N'Purpose', N'To ensure authorized access and to prevent unauthorized access to information and other associated assets.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 27–29.', 2),
  (N'5.15-GUID-01', N'5.15', N'Guidance summary (part 1)', N'Owners of information and other associated assets should determine information security and business requirements related to access control. A topic-specific policy on access control should be defined which takes account of these requirements and should be communicated to all relevant interested parties.
These requirements and the topic-specific policy should consider the following:
a) determining which entities require which type of access to the information and other associated assets;
b) security of applications (see 8.26);
c) physical access, which needs to be supported by appropriate physical entry controls (see 7.2, 7.3, 7.4);
d) information dissemination and authorization (e.g. the need-to-know principle) and information security levels and classification of information (see 5.10, 5.12, 5.13);
e) restrictions to privileged access (see 8.2);
f) segregation of duties (see 5.3);
g) relevant legislation, regulations and any contractual obligations regarding limitation of access to data or services (see 5.31, 5.32, 5.33, 5.34, 8.3);
h) segregation of access control functions (e.g. access request, access authorization, access administration);
i) formal authorization of access requests (see 5.16 and 5.18);
j) the management of access rights (see 5.18);
k) logging (see 8.15).
Access control rules should be implemented by defining and mapping appropriate access rights and restrictions to the relevant entities (see 5.16). An entity can represent a human user as well as a technical or logical item (e.g. a machine, device or a service). To simplify the access control management, specific roles can be assigned to entity groups.
The following should be taken into account when defining and implementing access control rules:
a) consistency between the access rights and information classification;
b) consistency between the access rights and the physical perimeter security needs and requirements;
c) considering all types of available connections in distributed environments so entities are only provided with access to information and other associated assets, including networks and network services, that they are authorized to use;
d) considering how elements or factors relevant to dynamic access control can be reflected.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 27–29.', 3),
  (N'5.15-OI', N'5.15', N'Other information', N'There are often overarching principles used in the context of access control. Two of the most frequently used principles are:
a) need-to-know: an entity is only granted access to the information which that entity requires in order to perform its tasks (different tasks or roles mean different need-to-know information and hence different access profiles);
b) need-to-use: an entity is only assigned access to information technology infrastructure where a clear need is present.
Care should be taken when specifying access control rules to consider:
a) establishing rules based on the premise of least privilege, “Everything is generally forbidden unless expressly permitted”, rather than the weaker rule, “Everything is generally permitted unless expressly forbidden”;
b) changes in information labels (see 5.13) that are initiated automatically by information processing facilities and those initiated at the discretion of a user;
c) changes in user permissions that are initiated automatically by the information system and those initiated by an administrator;
d) when to define and regularly review the approval.
Access control rules should be supported by documented procedures (see 5.16, 5.17, 5.18, 8.2, 8.3, 8.4, 8.5, 8.18) and defined responsibilities (see 5.2, 5.17).
There are several ways to implement access control, such as MAC (mandatory access control), DAC (discretionary access control), RBAC (role-based access control) and ABAC (attribute-based access control).
Access control rules can also contain dynamic elements (e.g. a function that evaluates past accesses or specific environment values). Access control rules can be implemented in different granularity, ranging from covering whole networks or systems to specific data fields and can also consider properties such as user location or the type of network connection that is used for access. These principles and how granular access control is defined can have a significant cost impact. Stronger rules and more granularity typically lead to higher cost. Business requirements and risk considerations should be used to define which access control rules are applied and which granularity is required.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 27–29.', 4),
  (N'5.16-CS', N'5.16', N'Control statement', N'The full life cycle of identities should be managed.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 29–30.', 1),
  (N'5.16-PUR', N'5.16', N'Purpose', N'To allow for the unique identification of individuals and systems accessing the organization’s information and other associated assets and to enable appropriate assignment of access rights.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 29–30.', 2),
  (N'5.16-GUID-01', N'5.16', N'Guidance summary (part 1)', N'The processes used in the context of identity management should ensure that:
a) for identities assigned to persons, a specific identity is only linked to a single person to be able to hold the person accountable for actions performed with this specific identity;
b) identities assigned to multiple persons (e.g. shared identities) are only permitted where they are necessary for business or operational reasons and are subject to dedicated approval and documentation;
c) identities assigned to non-human entities are subject to appropriately segregated approval and independent ongoing oversight;
d) identities are disabled or removed in a timely fashion if they are no longer required (e.g. if their associated entities are deleted or no longer used, or if the person linked to an identity has left the organization or changed the role);
e) in a specific domain, a single identity is mapped to a single entity, [i.e. mapping of multiple identities to the same entity within the same context (duplicate identities) is avoided];
f) records of all significant events concerning the use and management of user identities and of authentication information are kept.
The organization should have a supporting process in place to handle changes to information related to user identities. These processes can include re-verification of trusted documents related to a person.
When using identities provided or issued by third parties (e.g. social media credentials), the organization should ensure the third-party identities provide the required trust level and any associated risks are known and sufficiently treated. This can include controls related to the third parties (see 5.19) as well as controls related to associated authentication information (see 5.17).', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 29–30.', 3),
  (N'5.16-OI', N'5.16', N'Other information', N'Providing or revoking access to information and other associated assets is usually a multi-step procedure:
a) confirming the business requirements for an identity to be established;
b) verifying the identity of an entity before allocating them a logical identity;
c) establishing an identity;
d) configuring and activating the identity. This also includes configuration and initial setup of related authentication services;
e) providing or revoking specific access rights to the identity, based on appropriate authorization or entitlement decisions (see 5.18).', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 29–30.', 4),
  (N'5.17-CS', N'5.17', N'Control statement', N'Allocation and management of authentication information should be controlled by a management process, including advising personnel on the appropriate handling of authentication information.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 30–32.', 1),
  (N'5.17-PUR', N'5.17', N'Purpose', N'To ensure proper entity authentication and prevent failures of authentication processes.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 30–32.', 2),
  (N'5.17-GUID-01', N'5.17', N'Guidance summary (part 1)', N'Allocation of authentication information
The allocation and management process should ensure that:
a) personal passwords or personal identification numbers (PINs) generated automatically during enrolment processes as temporary secret authentication information are non-guessable and unique for each person, and that users are required to change them after the first use;
b) procedures are established to verify the identity of a user prior to providing new, replacement or temporary authentication information;
c) authentication information, including temporary authentication information, is transmitted to users in a secure manner (e.g. over an authenticated and protected channel) and the use of unprotected (clear text) electronic mail messages for this purpose is avoided;
d) users acknowledge receipt of authentication information;
e) default authentication information as predefined or provided by vendors is changed immediately following installation of systems or software;
f) records of significant events concerning allocation and management of authentication information are kept and their confidentiality is granted, and that the record-keeping method is approved (e.g. by using an approved password vault tool).
User responsibilities
Any person having access to or using authentication information should be advised to ensure that:
a) secret authentication information such as passwords are kept confidential. Personal secret authentication information is not to be shared with anyone. Secret authentication information used in the context of identities linked to multiple users or linked to non-personal entities are solely shared with authorized persons;
b) affected or compromised authentication information is changed immediately upon notification of or any other indication of a compromise;
c) when passwords are used as authentication information, strong passwords according to best practice recommendations are selected, for example:
1) passwords are not based on anything somebody else can easily guess or obtain using person-related information (e.g. names, telephone numbers and dates of birth);
2) passwords are not based on dictionary words or combinations thereof;
3) use easy to remember passphrases and try to include alphanumerical and special characters;
4) passwords have a minimum length;
d) the same passwords are not used across distinct services and systems;
e) the obligation to follow these rules is also included in terms and conditions of employment (see 6.2).
Password management system
When passwords are used as authentication information, the password management system should:
a) allow users to select and change their own passwords and include a confirmation procedure to address input errors;
b) enforce strong passwords according to good practice recommendations [see c) of "User responsibilities];
c) force users to change their passwords at first login;
d) enforce password changes as necessary, for example after a security incident, or upon termination or change of employment when a user has known passwords for identities that remain active (e.g. shared identities);
e) prevent re-use of previous passwords;
f) prevent the use of commonly-used passwords and compromised usernames, password combinations from hacked systems;
g) not display passwords on the screen when being entered;
h) store and transmit passwords in protected form.
Password encryption and hashing should be performed according to approved cryptographic techniques for passwords (see 8.24).', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 30–32.', 3),
  (N'5.17-OI', N'5.17', N'Other information', N'Passwords or passphrases are a commonly used type of authentication information and are a common means of verifying a user’s identity. Other types of authentication information are cryptographic keys, data stored on hardware tokens (e.g. smart cards) that produce authentication codes and biometric data such as iris scans or fingerprints. Additional information can be found in the ISO/IEC 24760 series.
Requiring frequent change of passwords can be problematic because users can get annoyed by the frequent changes, forget new passwords, note them down in unsafe places, or choose unsafe passwords. Provision of single sign on (SSO) or other authentication management tools (e.g. password vaults) reduces the amount of authentication information that users are required to protect and can thereby increase the effectiveness of this control. However, these tools can also increase the impact of disclosure of authentication information.
Some applications require user passwords to be assigned by an independent authority. In such cases, a), c) and d) of "Password management system" do not apply.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 30–32.', 4),
  (N'5.18-CS', N'5.18', N'Control statement', N'Access rights to information and other associated assets should be provisioned, reviewed, modified and removed in accordance with the organization’s topic-specific policy on and rules for access control.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 32–33.', 1),
  (N'5.18-PUR', N'5.18', N'Purpose', N'To ensure access to information and other associated assets is defined and authorized according to the business requirements.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 32–33.', 2),
  (N'5.18-GUID-01', N'5.18', N'Guidance summary (part 1)', N'Provision and revocation of access rights
The provisioning process for assigning or revoking physical and logical access rights granted to an entity’s authenticated identity should include:
a) obtaining authorization from the owner of the information and other associated assets for the use of the information and other associated assets (see 5.9). Separate approval for access rights by management can also be appropriate;
b) considering the business requirements and the organization’s topic-specific policy and rules on access control;
c) considering segregation of duties, including segregating the roles of approval and implementation of the access rights and separation of conflicting roles;
d) ensuring access rights are removed when someone does not need to access the information and other associated assets, in particular ensuring access rights of users who have left the organization are removed in a timely fashion;
e) considering giving temporary access rights for a limited time period and revoking them at the expiration date, in particular for temporary personnel or temporary access required by personnel;
f) verifying that the level of access granted is in accordance with the topic-specific policies on access control (see 5.15) and is consistent with other information security requirements such as segregation of duties (see 5.3);
g) ensuring that access rights are activated (e.g. by service providers) only after authorization procedures are successfully completed;
h) maintaining a central record of access rights granted to a user identifier (ID, logical or physical) to access information and other associated assets;
i) modifying access rights of users who have changed roles or jobs;
j) removing or adjusting physical and logical access rights, which can be done by removal, revocation or replacement of keys, authentication information, identification cards or subscriptions;
k) maintaining a record of changes to users’ logical and physical access rights.
Review of access rights
Regular reviews of physical and logical access rights should consider the following:
a) users’ access rights after any change within the same organization (e.g. job change, promotion, demotion) or termination of employment (see 6.1 to 6.5);
b) authorizations for privileged access rights.
Consideration before change or termination of employment
A user’s access rights to information and other associated assets should be reviewed and adjusted or removed before any change or termination of employment based on the evaluation of risk factors such as:
a) whether the termination or change is initiated by the user or by management and the reason for termination;
b) the current responsibilities of the user;
c) the value of the assets currently accessible.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 32–33.', 3),
  (N'5.18-OI', N'5.18', N'Other information', N'Consideration should be given to establishing user access roles based on business requirements that summarize a number of access rights into typical user access profiles. Access requests and reviews of access rights are easier managed at the level of such roles than at the level of particular rights.
Consideration should be given to including clauses in personnel contracts and service contracts that specify sanctions if unauthorized access is attempted by personnel (see 5.20, 6.2, 6.4, 6.6).
In cases of management-initiated termination, disgruntled personnel or external party users can deliberately corrupt information or sabotage information processing facilities. In cases of persons resigning or being dismissed, they can be tempted to collect information for future use.
Cloning is an efficient way for organizations to assign access to users. However, it should be done with care based on distinct roles identified by the organization rather than just cloning an identity with all associated access rights. Cloning has an inherent risk of resulting in excessive access rights to information and other associated assets.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 32–33.', 4),
  (N'5.19-CS', N'5.19', N'Control statement', N'Processes and procedures should be defined and implemented to manage the information security risks associated with the use of supplier’s products or services.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 33–35.', 1),
  (N'5.19-PUR', N'5.19', N'Purpose', N'To maintain an agreed level of information security in supplier relationships.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 33–35.', 2),
  (N'5.19-GUID-01', N'5.19', N'Guidance summary (part 1)', N'The organization should establish and communicate a topic-specific policy on supplier relationships to all relevant interested parties.

The organization should identify and implement processes and procedures to address security risks associated with the use of products and services provided by suppliers.

This should also apply to the organization’s use of resources of cloud service providers.

These processes and procedures should include those to be implemented by the organization, as well as those the organization requires the supplier to implement for the commencement of use of a supplier’s products or services or for the termination of use of a supplier’s products and services, such as:

a) identifying and documenting the types of suppliers (e.g.

ICT services, logistics, utilities, financial services, ICT infrastructure components) which can affect the confidentiality, integrity and availability of the organization''s information;

b) establishing how to evaluate and select suppliers according to the sensitivity of information, products and services (e.g.

with market analysis, customer references, review of documents, on-site assessments, certifications);

c) evaluating and selecting supplier’s products or services that have adequate information security controls and reviewing them;

in particular, accuracy and completeness of controls implemented by the supplier that ensure integrity of the supplier’s information and information processing and hence the organization’s information security;

d) defining the organization’s information, ICT services and the physical infrastructure that suppliers can access, monitor, control or use;

e) defining the types of ICT infrastructure components and services provided by suppliers which can affect the confidentiality, integrity and availability of the organization''s information;

f) assessing and managing the information security risks associated with:

1) the suppliers’ use of the organization’s information and other associated assets, including risks originating from potential malicious supplier personnel;

2) malfunctioning or vulnerabilities of the products (including software components and sub-components used in these products) or services provided by the suppliers;

g) monitoring compliance with established information security requirements for each type of supplier and type of access, including third-party review and product validation;

h) mitigating non-compliance of a supplier, whether this was detected through monitoring or by other means;

i) handling incidents and contingencies associated with supplier products and services including responsibilities of both the organization and suppliers;

j) resilience and, if necessary, recovery and contingency measures to ensure the availability of the supplier’s information and information processing and hence the availability of the organization’s information;

k) awareness and training for the organization’s personnel interacting with supplier personnel regarding appropriate rules of engagement, topic-specific policies, processes and procedures and behaviour based on the type of supplier and the level of supplier access to the organization’s systems and information;

l) managing the necessary transfer of information, other associated assets and anything else that needs to be changed and ensuring that information security is maintained throughout the transfer period;

m) requirements to ensure a secure termination of the supplier relationship, including:

1) de-provisioning of access rights;

2) information handling;

3) determining ownership of intellectual property developed during the engagement;

4) information portability in case of change of supplier or insourcing;

6) records management;

7) return of assets;

8) secure disposal of information and other associated assets;

9) ongoing confidentiality requirements;

n) level of personnel security and physical security expected from supplier''s personnel and facilities.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 33–35.', 3),
  (N'5.19-GUID-02', N'5.19', N'Guidance summary (part 2)', N'The procedures for continuing information processing in the event that the supplier becomes unable to supply its products or services (e.g.

because of an incident, because the supplier is no longer in business, or no longer provides some components due to technology advancements) should be considered to avoid any delay in arranging replacement products or services (e.g.

identifying an alternative supplier in advance or always using alternative suppliers).', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 33–35.', 4),
  (N'5.19-OI', N'5.19', N'Other information', N'In cases where it is not possible for an organization to place requirements on a supplier, the organization should:
a) consider the guidance given in this control in making decisions about choosing a supplier and its product or service;
b) implement compensating controls as necessary based on a risk assessment.
Information can be put at risk by suppliers with inadequate information security management. Controls should be determined and applied to manage the supplier''s access to information and other associated assets. For example, if there is a special need for confidentiality of the information, non-disclosure agreements or cryptographic techniques can be used. Another example is personal data protection risks when the supplier agreement involves transfer of, or access to, information across borders. The organization needs to be aware that the legal or contractual responsibility for protecting information remains with the organization.
Risks can also be caused by inadequate controls of ICT infrastructure components or services provided by suppliers. Malfunctioning or vulnerable components or services can cause information security breaches in the organization or to another entity (e.g. they can cause malware infection, attacks or other harm on entities other than the organization).
See ISO/IEC 27036-2 for more detail.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 33–35.', 5),
  (N'5.20-CS', N'5.20', N'Control statement', N'Relevant information security requirements should be established and agreed with each supplier based on the type of supplier relationship.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 35–37.', 1),
  (N'5.20-PUR', N'5.20', N'Purpose', N'To maintain an agreed level of information security in supplier relationships.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 35–37.', 2),
  (N'5.20-GUID-01', N'5.20', N'Guidance summary (part 1)', N'Supplier agreements should be established and documented to ensure that there is clear understanding between the organization and the supplier regarding both parties’ obligations to fulfil relevant information security requirements.

The following terms can be considered for inclusion in the agreements in order to satisfy the identified information security requirements:

a) description of the information to be provided or accessed and methods of providing or accessing the information;

b) classification of information according to the organization’s classification scheme (see 5.10, 5.12, 5.13);

c) mapping between the organization’s own classification scheme and the classification scheme of the supplier;

d) legal, statutory, regulatory and contractual requirements, including data protection, handling of personally identifiable information (PII), intellectual property rights and copyright and a description of how it will be ensured that they are met;

e) obligation of each contractual party to implement an agreed set of controls, including access control, performance review, monitoring, reporting and auditing, and the supplier’s obligations to comply with the organization’s information security requirements;

f) rules of acceptable use of information and other associated assets, including unacceptable use if necessary;

g) procedures or conditions for authorization and removal of the authorization for the use of the organization’s information and other associated assets by supplier personnel (e.g.

through an explicit list of supplier personnel authorized to use the organization’s information and other associated assets);

h) information security requirements regarding the supplier’s ICT infrastructure;

in particular, minimum information security requirements for each type of information and type of access to serve as the basis for individual supplier agreements based on the organization’s business needs and risk criteria;

i) indemnities and remediation for failure of contractor to meet requirements;

j) incident management requirements and procedures (especially notification and collaboration during incident remediation);

k) training and awareness requirements for specific procedures and information security requirements (e.g.

for incident response, authorization procedures);

l) relevant provisions for sub-contracting, including the controls that need to be implemented, such as agreement on the use of sub-suppliers (e.g.

requiring to have them under the same obligations of the supplier, requiring to have a list of sub-suppliers and notification before any change);

m) relevant contacts, including a contact person for information security issues;

n) any screening requirements, where legally permissible, for the supplier’s personnel, including responsibilities for conducting the screening and notification procedures if screening has not been completed or if the results give cause for doubt or concern;

o) the evidence and assurance mechanisms of third-party attestations for relevant information security requirements related to the supplier processes and an independent report on effectiveness of controls;

p) right to audit the supplier processes and controls related to the agreement;

q) supplier’s obligation to periodically deliver a report on the effectiveness of controls and agreement on timely correction of relevant issues raised in the report;

r) defect resolution and conflict resolution processes;

s) providing backup aligned with the organization’s needs (in terms of frequency and type and storage location);

t) ensuring the availability of an alternate facility (i.e.

disaster recovery site) not subject to the same threats as the primary facility and considerations for fall back controls (alternate controls) in the event primary controls fail;

u) having a change management process that ensures advance notification to the organization and the possibility for the organization of not accepting changes;', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 35–37.', 3),
  (N'5.20-GUID-02', N'5.20', N'Guidance summary (part 2)', N'v) physical security controls commensurate with the information classification;

w) information transfer controls to protect the information during physical transfer or logical transmission;

x) termination clauses upon conclusion of the agreement including records management, return of assets, secure disposal of information and other associated assets, and any ongoing confidentiality obligations;

y) provision of a method of securely destroying the organization’s information stored by the supplier as soon as it is no longer required;

z) ensuring, at the end of the contract, handover support to another supplier or to the organization itself.

The organization should establish and maintain a register of agreements with external parties (e.g.

contracts, memorandum of understanding, information-sharing agreements) to keep track of where their information is going.

The organization should also regularly review, validate and update their agreements with external parties to ensure they are still required and fit for purpose with relevant information security clauses.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 35–37.', 4),
  (N'5.20-OI', N'5.20', N'Other information', N'The agreements can vary considerably for different organizations and among the different types of suppliers. Therefore, care should be taken to include all relevant requirements for addressing information security risks.
For details on supplier agreements, see ISO/IEC 27036 series. For cloud service agreements, see ISO/IEC 19086 series.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 35–37.', 5),
  (N'5.21-CS', N'5.21', N'Control statement', N'The organization should define and implement processes and procedures to manage the information security risks associated with the ICT products and services supply chain.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 37–39.', 1),
  (N'5.21-PUR', N'5.21', N'Purpose', N'To maintain an agreed level of information security in the ICT supply chain.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 37–39.', 2),
  (N'5.21-GUID-01', N'5.21', N'Guidance summary (part 1)', N'The guidance topics to consider, in addition to general supplier relationship requirements, include:
a) defining information security requirements for ICT product or service acquisition;
b) requiring ICT service suppliers to propagate the organization''s security requirements through the supply chain when subcontracting parts of the ICT service;
c) requiring ICT product suppliers to propagate appropriate security practices where products include components acquired from other suppliers or entities;
d) requesting information from ICT product suppliers describing software components used in products;
e) requesting information describing implemented security functions and configurations required for secure operation;
f) implementing monitoring and acceptable validation methods to confirm delivered ICT products and services comply with stated security requirements; examples include penetration testing and validation of third-party attestations;
g) identifying and documenting components critical to maintaining functionality that require increased attention, scrutiny and follow-up, especially where built outside the organization or subcontracted;
h) obtaining assurance that critical components and their origin can be traced throughout the supply chain;
i) obtaining assurance that delivered ICT products function as expected without unexpected or unwanted features;
j) implementing processes to ensure supplier components are genuine and unaltered from specification; examples include anti-tamper labels, cryptographic hash verification and digital signatures; monitor out-of-specification performance and address tampering through multiple system development life-cycle stages;
k) obtaining assurance that ICT products achieve required security levels, e.g. through formal certification or an evaluation scheme such as Common Criteria;
l) defining rules for sharing supply-chain information and potential issues or compromises among the organization and suppliers;
m) implementing processes for ICT component life-cycle, availability and associated security risks, including obsolescence or supplier discontinuance; consider alternative suppliers and transfer of software and competence.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 37–39.', 3),
  (N'5.21-OI', N'5.21', N'Other information', N'ICT supply-chain risk management practices build on, but do not replace, general information security, quality, project management and system engineering practices.
Organizations are advised to work with suppliers to understand the ICT supply chain and matters materially affecting supplied products and services. Agreements can communicate requirements that suppliers should address with other supply-chain participants.
ICT should be acquired from reputable sources. Vendor reputation can inform judgments where direct inspection of vendor quality-control systems is not feasible.
ICT supply chain includes cloud services. Examples include cloud provisioning, IoT ecosystems and hosting services relying on external service desks. See ISO/IEC 27036-3. SWID tags can help provide software provenance information.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 37–39.', 4),
  (N'5.22-CS', N'5.22', N'Control statement', N'The organization should regularly monitor, review, evaluate and manage change in supplier information security practices and service delivery.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 39–40.', 1),
  (N'5.22-PUR', N'5.22', N'Purpose', N'To maintain an agreed level of information security and service delivery in line with supplier agreements.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 39–40.', 2),
  (N'5.22-GUID-01', N'5.22', N'Guidance summary (part 1)', N'Monitoring, review and change management should verify compliance with information security terms and conditions, proper management of incidents and problems, and that changes in supplier services or business status do not affect service delivery.
The supplier relationship process should:
a) monitor service performance against agreements;
b) monitor supplier changes, including service enhancements, new applications and systems, policy/procedure modifications, and new or changed controls;
c) monitor service changes, including networks, technologies, products/releases, development tools/environments, facility locations, sub-suppliers and subcontracting;
d) review supplier service reports and hold progress meetings as required by agreements;
e) audit suppliers and sub-suppliers, review independent auditor reports where available, and follow up issues;
f) obtain and review information about information security incidents as required by agreements and supporting procedures;
g) review supplier audit trails and records of security events, operational problems, failures, faults and disruptions;
h) respond to and manage identified information security events or incidents;
i) identify and manage information security vulnerabilities;
j) review information security aspects of the supplier''s own supplier relationships;
k) ensure suppliers maintain sufficient service capability and workable continuity plans following major service failures or disaster;
l) ensure suppliers assign responsibility for reviewing compliance and enforcing agreement requirements;
m) regularly evaluate whether suppliers maintain adequate information security levels.
Responsibility for supplier relationship management should be assigned to a designated individual or team. Sufficient technical skills and resources should be available. Appropriate action should be taken when service deficiencies are observed.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 39–40.', 3),
  (N'5.22-OI', N'5.22', N'Other information', N'See ISO/IEC 27036-3 for more detail.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 39–40.', 4),
  (N'5.23-CS', N'5.23', N'Control statement', N'Processes for acquisition, use, management and exit from cloud services should be established in accordance with the organization''s information security requirements.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 41–43.', 1),
  (N'5.23-PUR', N'5.23', N'Purpose', N'To specify and manage information security for the use of cloud services.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 41–43.', 2),
  (N'5.23-GUID-01', N'5.23', N'Guidance summary (part 1)', N'The organization should establish and communicate a topic-specific policy on cloud service use and define how information security risks associated with cloud services are managed. This may extend or form part of the approach to external service providers.
Cloud services can involve shared responsibility and collaboration between provider and customer; responsibilities of both should be appropriately defined and implemented.
The organization should define:
a) relevant information security requirements for cloud services;
b) cloud service selection criteria and scope of use;
c) roles and responsibilities for cloud service use and management;
d) which controls are managed by the provider and which by the customer;
e) how to obtain and use security capabilities provided by the cloud provider;
f) how to obtain assurance on provider-implemented controls;
g) how to manage controls, interfaces and changes when using multiple cloud services/providers;
h) procedures for security incidents relating to cloud services;
i) monitoring, review and evaluation of ongoing cloud service use and associated risks;
j) how to change or stop cloud service use, including exit strategies.
The organization should review cloud service agreements. Agreements should address confidentiality, integrity, availability and information handling requirements, with appropriate service-level and qualitative objectives. Relevant risk assessments should identify cloud-service risks; residual risks should be identified and accepted by appropriate management.
Cloud agreements should address:
a) solutions based on industry-accepted architecture and infrastructure standards;
b) access controls meeting organizational requirements;
c) malware monitoring and protection;
d) processing and storage of sensitive information in approved locations/jurisdictions;
e) dedicated incident support;
f) security requirements when cloud services are further subcontracted, or prohibition of subcontracting;
g) support for gathering digital evidence across jurisdictions;
h) appropriate service support and availability during exit;
i) required backup of data and configuration information and secure backup management;
j) provision and return of organization-owned information, configuration files, source code and data during service or at termination.
The organization should consider requiring advance notification of substantive customer-impacting changes, including infrastructure changes, new geographical/legal jurisdictions, and use/change of peer cloud providers or subcontractors.
Maintain close contact with cloud providers to exchange security information and monitor service characteristics and failures against contractual commitments.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 41–43.', 3),
  (N'5.23-OI', N'5.23', N'Other information', N'This control considers cloud security from the perspective of the cloud service customer. Additional references include ISO/IEC 17788, 17789, 22123-1, 19941, 27017, 27018, 27036-4 and ISO/IEC 19086 series.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 41–43.', 4),
  (N'5.24-CS', N'5.24', N'Control statement', N'The organization should plan and prepare for managing information security incidents by defining, establishing and communicating information security incident management processes, roles and responsibilities.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 43–44.', 1),
  (N'5.24-PUR', N'5.24', N'Purpose', N'To ensure quick, effective, consistent and orderly response to information security incidents, including communication on information security events.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 43–44.', 2),
  (N'5.24-GUID-01', N'5.24', N'Guidance summary (part 1)', N'Roles and responsibilities:
The organization should establish appropriate incident management processes and determine and communicate roles and responsibilities to relevant internal and external interested parties. Consider:
a) a common method for reporting information security events, including a point of contact;
b) an incident management process covering administration, documentation, detection, triage, prioritization, analysis, communication and coordination;
c) an incident response process for assessing, responding to and learning from incidents;
d) allowing only competent personnel to handle incident issues and providing them with procedures and periodic training;
e) a process to identify required training, certification and ongoing professional development for incident response personnel.
Incident management procedures:
Agree incident management objectives with management. Ensure responsible personnel understand organizational priorities and resolution time frames based on potential consequences and severity.
Management should ensure an incident management plan considers different scenarios and procedures for:
a) evaluating events against incident criteria;
b) monitoring, detecting, classifying, analysing and reporting events and incidents;
c) managing incidents to conclusion, including response/escalation, possible crisis management and continuity-plan activation, controlled recovery and communications;
d) coordinating with internal and external interested parties such as authorities, external interest groups/forums, suppliers and clients;
e) logging incident management activities;
f) handling evidence;
g) root-cause analysis or post-mortem procedures;
h) identifying lessons learned and required improvements to procedures or controls.
Reporting procedures should address:
a) actions when an event occurs, including recording pertinent details, promptly reporting to the point of contact and taking only coordinated actions;
b) incident forms to support reporting;
c) feedback to reporters, to the extent possible, after closure;
d) creation of incident reports.
External incident-reporting requirements and time frames, including regulatory breach notification requirements, should be considered when implementing procedures.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 43–44.', 3),
  (N'5.24-OI', N'5.24', N'Other information', N'Incidents can cross organizational and national boundaries; coordination and information sharing with external organizations can be beneficial. Detailed guidance is provided in ISO/IEC 27035 series.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 43–44.', 4),
  (N'5.25-CS', N'5.25', N'Control statement', N'The organization should assess information security events and decide if they are to be categorized as information security incidents.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 44–45.', 1),
  (N'5.25-PUR', N'5.25', N'Purpose', N'To ensure effective categorization and prioritization of information security events.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 44–45.', 2),
  (N'5.25-GUID-01', N'5.25', N'Guidance summary (part 1)', N'An incident categorization and prioritization scheme should be agreed to identify incident consequences and priority. The scheme should include criteria for categorizing events as incidents.
The point of contact should assess each information security event using the agreed scheme.
Personnel responsible for coordinating and responding to incidents should perform the assessment and decide how events are categorized.
Assessment results and decisions should be recorded in detail for future reference and verification.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 44–45.', 3),
  (N'5.25-OI', N'5.25', N'Other information', N'The ISO/IEC 27035 series provides further guidance on incident management.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 44–45.', 4),
  (N'5.26-CS', N'5.26', N'Control statement', N'Information security incidents should be responded to in accordance with the documented procedures.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 45–46.', 1),
  (N'5.26-PUR', N'5.26', N'Purpose', N'To ensure efficient and effective response to information security incidents.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 45–46.', 2),
  (N'5.26-GUID-01', N'5.26', N'Guidance summary (part 1)', N'The organization should establish and communicate incident response procedures to relevant interested parties. Incidents should be handled by a designated team with the required competence.
Response should include:
a) containing affected systems where incident consequences can spread;
b) collecting evidence as soon as possible after occurrence;
c) escalation as required, including crisis management and possible activation of business continuity plans;
d) logging all response activities for later analysis;
e) communicating the incident or relevant details to relevant internal and external interested parties according to need-to-know;
f) coordinating with authorities, external interest groups/forums, suppliers and clients to improve response and minimize consequences for other organizations;
g) formally closing and recording the incident once successfully addressed;
h) conducting forensic analysis as required;
i) performing and documenting post-incident root-cause analysis and communicating it under defined procedures;
j) identifying and managing vulnerabilities and weaknesses, including those related to controls that caused, contributed to or failed to prevent the incident.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 45–46.', 3),
  (N'5.26-OI', N'5.26', N'Other information', N'The ISO/IEC 27035 series provides further guidance on incident management.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 45–46.', 4),
  (N'5.27-CS', N'5.27', N'Control statement', N'Knowledge gained from information security incidents should be used to strengthen and improve the information security controls.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 46–47.', 1),
  (N'5.27-PUR', N'5.27', N'Purpose', N'To reduce the likelihood or consequences of future incidents.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 46–47.', 2),
  (N'5.27-GUID-01', N'5.27', N'Guidance summary (part 1)', N'The organization should establish procedures to quantify and monitor the types, volumes and costs of information security incidents.
Information gained from incident evaluation should be used to:
a) enhance the incident management plan, including incident scenarios and procedures;
b) identify recurring or serious incidents and their causes, update the information security risk assessment, and determine and implement additional controls to reduce the likelihood or consequences of similar future incidents; mechanisms include collecting, quantifying and monitoring incident types, volumes and costs;
c) enhance user awareness and training using examples of incidents, appropriate responses and prevention.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 46–47.', 3),
  (N'5.27-OI', N'5.27', N'Other information', N'The ISO/IEC 27035 series provides further guidance.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 46–47.', 4),
  (N'5.28-CS', N'5.28', N'Control statement', N'The organization should establish and implement procedures for the identification, collection, acquisition and preservation of evidence related to information security events.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 47–48.', 1),
  (N'5.28-PUR', N'5.28', N'Purpose', N'To ensure a consistent and effective management of evidence related to information security incidents for the purposes of disciplinary and legal actions.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 47–48.', 2),
  (N'5.28-GUID-01', N'5.28', N'Guidance summary (part 1)', N'Internal procedures should be developed and followed for evidence related to information security events for disciplinary and legal purposes. Requirements of different jurisdictions should be considered to maximize admissibility.
Procedures should instruct on identification, collection, acquisition and preservation of evidence according to different storage media, devices and device status (powered on or off). Evidence should be collected in a manner admissible in relevant courts or disciplinary forums.
It should be possible to demonstrate that:
a) records are complete and have not been tampered with;
b) electronic evidence copies are probably identical to originals;
c) the information system from which evidence was gathered was operating correctly when evidence was recorded.
Where available, seek certification or other qualification of personnel and tools to strengthen preserved evidence.
Where digital evidence crosses organizational or jurisdictional boundaries, ensure the organization is entitled to collect the required information.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 47–48.', 3),
  (N'5.28-OI', N'5.28', N'Other information', N'Evidence may need to be preserved before it is clear whether an event will lead to court action. Early legal or law-enforcement advice is advisable where legal action is contemplated. ISO/IEC 27037 provides digital evidence guidance; ISO/IEC 27050 series addresses electronic discovery.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 47–48.', 4),
  (N'5.29-CS', N'5.29', N'Control statement', N'The organization should plan how to maintain information security at an appropriate level during disruption.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 48–49.', 1),
  (N'5.29-PUR', N'5.29', N'Purpose', N'To protect information and other associated assets during disruption.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 48–49.', 2),
  (N'5.29-GUID-01', N'5.29', N'Guidance summary (part 1)', N'The organization should determine requirements for adapting information security controls during disruption and include information security requirements in business continuity management processes.
Plans should be developed, implemented, tested, reviewed and evaluated to maintain or restore the security of information for critical business processes following interruption or failure. Information security should be restored at the required level and within required time frames.
The organization should implement and maintain:
a) information security controls, supporting systems and tools within business continuity and ICT continuity plans;
b) processes to maintain existing information security controls during disruption;
c) compensating controls for information security controls that cannot be maintained during disruption.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 48–49.', 3),
  (N'5.29-OI', N'5.29', N'Other information', N'During business continuity and ICT continuity planning, security requirements may need adaptation depending on the disruption compared with normal operations. Business impact analysis and risk assessment should consider and prioritize consequences of loss of confidentiality and integrity in addition to availability. References include ISO 22301, ISO 22313 and ISO/TS 22317.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 48–49.', 4),
  (N'5.30-CS', N'5.30', N'Control statement', N'ICT readiness should be planned, implemented, maintained and tested based on business continuity objectives and ICT continuity requirements.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 48–50.', 1),
  (N'5.30-PUR', N'5.30', N'Purpose', N'To ensure the availability of the organization''s information and other associated assets during disruption.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 48–50.', 2),
  (N'5.30-GUID-01', N'5.30', N'Guidance summary (part 1)', N'ICT continuity requirements result from the business impact analysis (BIA). The BIA should assess impacts over time from disruption of activities delivering products and services. Magnitude and duration of impact identify prioritized activities and their recovery time objectives (RTOs). The BIA determines resources required to support prioritized activities and specifies RTOs for those resources, including ICT services.
The BIA involving ICT services can define ICT system performance and capacity requirements and recovery point objectives (RPOs) for information.
Based on BIA and ICT risk assessment, the organization should identify and select ICT continuity strategies covering before, during and after disruption. Plans should be developed, implemented and tested to meet required ICT service availability and recovery time frames following interruption or failure of critical processes.
The organization should ensure:
a) an adequate organizational structure to prepare for, mitigate and respond to disruption, supported by personnel with necessary responsibility, authority and competence;
b) ICT continuity plans, including response and recovery procedures, are regularly evaluated through exercises and tests and approved by management;
c) ICT continuity plans include:
1) performance and capacity specifications aligned to BIA requirements and objectives;
2) RTO for each prioritized ICT service and procedures for restoring components;
3) RPO for prioritized ICT resources defined as information and procedures for restoring that information.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 48–50.', 3),
  (N'5.30-OI', N'5.30', N'Other information', N'ICT continuity supports response and recovery regardless of the cause of disruption, continuity of prioritized activities, and action before disruption occurs when an incident capable of causing disruption is detected. Further guidance: ISO/IEC 27031, ISO 22301, ISO 22313 and ISO/TS 22317.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 48–50.', 4),
  (N'5.31-CS', N'5.31', N'Control statement', N'Legal, statutory, regulatory and contractual requirements relevant to information security and the organization’s approach to meet these requirements should be identified, documented and kept up to date.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 50–51.', 1),
  (N'5.31-PUR', N'5.31', N'Purpose', N'To ensure compliance with legal, statutory, regulatory and contractual requirements related to information security.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 50–51.', 2),
  (N'5.31-GUID-01', N'5.31', N'Guidance summary (part 1)', N'General
External requirements, including legal, statutory, regulatory or contractual requirements, should be taken into consideration when:
a) developing information security policies and procedures;
b) designing, implementing or changing information security controls;
c) classifying information and other associated assets as part of setting information security requirements for internal needs or supplier agreements;
d) performing information security risk assessments and determining information security risk treatment activities;
e) determining processes and related roles and responsibilities relating to information security;
f) determining suppliers’ contractual requirements relevant to the organization and the scope of supply of products and services.
Legislation and regulations
The organization should:
a) identify all legislation and regulations relevant to its information security to understand requirements for its type of business;
b) take into consideration compliance in all relevant countries where it conducts business, uses products or services from other countries whose laws may affect it, or transfers information across jurisdictional borders;
c) review identified legislation and regulation regularly to keep up to date with changes and identify new legislation;
d) define and document specific processes and individual responsibilities to meet these requirements.
Cryptography
Compliance with relevant agreements, laws and regulations relating to cryptography should be considered, including:
a) restrictions on import or export of hardware and software performing cryptographic functions;
b) restrictions on import or export of hardware and software designed to have cryptographic functions added;
c) restrictions on the usage of cryptography;
d) mandatory or discretionary methods of access by countries’ authorities to encrypted information;
e) validity of digital signatures, seals and certificates.
The standard recommends seeking legal advice when ensuring compliance, especially when encrypted information or cryptography tools move across jurisdictional borders.
Contracts
Contractual information security requirements should include those stated in:
a) contracts with clients;
b) contracts with suppliers (see 5.20);
c) insurance contracts.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 50–51.', 3),
  (N'5.32-CS', N'5.32', N'Control statement', N'The organization should implement appropriate procedures to protect intellectual property rights.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 51–52.', 1),
  (N'5.32-PUR', N'5.32', N'Purpose', N'To ensure compliance with legal, statutory, regulatory and contractual requirements related to intellectual property rights and use of proprietary products.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 51–52.', 2),
  (N'5.32-GUID-01', N'5.32', N'Guidance summary (part 1)', N'The following guidelines should be considered to protect material that can be considered intellectual property:
a) define and communicate a topic-specific policy on protection of intellectual property rights;
b) publish procedures for intellectual property rights compliance that define compliant use of software and information products;
c) acquire software only through known and reputable sources to ensure copyright is not infringed;
d) maintain appropriate asset registers and identify all assets with requirements to protect intellectual property rights;
e) maintain proof and evidence of ownership of licences, manuals, etc.;
f) ensure that the maximum number of users or resources (e.g. CPUs) permitted within a licence is not exceeded;
g) carry out reviews to ensure only authorized software and licensed products are installed;
h) provide procedures for maintaining appropriate licence conditions;
i) provide procedures for disposing of or transferring software to others;
j) comply with terms and conditions for software and information obtained from public networks and outside sources;
k) do not duplicate, convert to another format or extract from commercial recordings (video, audio) other than as permitted by copyright law or applicable licences;
l) do not copy, in full or in part, standards, books, articles, reports or other documents other than as permitted by copyright law or applicable licences.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 51–52.', 3),
  (N'5.32-OI', N'5.32', N'Other information', N'Intellectual property rights include software or document copyright, design rights, trademarks, patents and source code licences.
Proprietary software products are usually supplied under licence agreements specifying terms and conditions, for example limits on use to specified machines or copying only for backup purposes. The standard refers to the ISO/IEC 19770 series for IT asset management.
Data acquired from outside sources is generally obtained under a data-sharing agreement or similar legal instrument. Such agreements should clarify permitted processing and it is advisable to state data provenance. The source references ISO/IEC 23751 (then under preparation).
Legal, statutory, regulatory or contractual requirements can restrict copying proprietary material. Copyright infringement can lead to legal action, fines and criminal proceedings. Risks of personnel and third parties failing to uphold the organization’s own intellectual property rights should also be managed.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 51–52.', 4),
  (N'5.33-CS', N'5.33', N'Control statement', N'Records should be protected from loss, destruction, falsification, unauthorized access and unauthorized release.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 53–54.', 1),
  (N'5.33-PUR', N'5.33', N'Purpose', N'To ensure compliance with legal, statutory, regulatory and contractual requirements, as well as community or societal expectations related to the protection and availability of records.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 53–54.', 2),
  (N'5.33-GUID-01', N'5.33', N'Guidance summary (part 1)', N'The organization should take steps to protect the authenticity, reliability, integrity and usability of records as their business context and management requirements change over time:
a) issue guidelines on storage, handling, chain of custody and disposal of records, including prevention of manipulation; align these guidelines with the records-management policy and other records requirements;
b) draw up a retention schedule defining records and their retention periods.
The storage and handling system should identify records and retention periods, taking account of national or regional legislation or regulations and, where applicable, community or societal expectations. It should permit appropriate destruction after the retention period where records are no longer needed.
When deciding how to protect specific records, consider their information security classification. Categorize records into types (e.g. accounting, business transaction, personnel and legal records), with details of retention periods and allowable physical or electronic storage media.
Choose storage systems so required records can be retrieved within an acceptable time frame and in the required format.
For electronic storage, establish procedures to maintain access to records, including readability of storage media and formats, throughout retention periods despite technology changes. Retain related cryptographic keys and programs for encrypted archives or digital signatures for as long as needed to access retained records.
Implement storage and handling procedures in accordance with storage-media manufacturers’ recommendations and consider media deterioration.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 53–54.', 3),
  (N'5.33-OI', N'5.33', N'Other information', N'Records document events or transactions, or aggregate information documenting work processes, activities or functions. They are evidence of business activity and information assets. Any information, regardless of structure or form, can be managed as a record, including documents, data collections and other digital or analogue information created, captured and managed in business.
Metadata describing the context, content and structure of records and their management over time is an essential component of a record.
Some records need secure retention to meet legal, statutory, regulatory or contractual requirements or support essential business activities. National law or regulation can prescribe retention periods and information content. The source refers to ISO 15489 for records management.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 53–54.', 4),
  (N'5.34-CS', N'5.34', N'Control statement', N'The organization should identify and meet the requirements regarding the preservation of privacy and protection of PII according to applicable laws and regulations and contractual requirements.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 54–55.', 1),
  (N'5.34-PUR', N'5.34', N'Purpose', N'To ensure compliance with legal, statutory, regulatory and contractual requirements related to the information security aspects of the protection of PII.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 54–55.', 2),
  (N'5.34-GUID-01', N'5.34', N'Guidance summary (part 1)', N'The organization should establish and communicate a topic-specific policy on privacy and protection of PII to all relevant interested parties.
It should develop and implement procedures for preserving privacy and protecting PII and communicate them to all relevant interested parties involved in PII processing.
Compliance with these procedures and relevant legislation and regulations requires appropriate roles, responsibilities and controls. The source notes that this is often best achieved by appointing a responsible person, such as a privacy officer, to guide personnel, service providers and other interested parties on their responsibilities and procedures.
Responsibility for handling PII should be addressed taking relevant legislation and regulations into consideration.
Appropriate technical and organizational measures to protect PII should be implemented.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 54–55.', 3),
  (N'5.34-OI', N'5.34', N'Other information', N'A number of countries have introduced legislation controlling the collection, processing, transmission and deletion of PII. Depending on national legislation, these controls can impose duties on those collecting, processing and disseminating PII and can restrict transfers of PII to other countries.
The source references ISO/IEC 29100 for a high-level PII protection framework, ISO/IEC 27701 for privacy information management systems, ISO/IEC 27018 for public-cloud PII processors, and ISO/IEC 29134 for privacy impact assessment guidance.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 54–55.', 4),
  (N'5.35-CS', N'5.35', N'Control statement', N'The organization’s approach to managing information security and its implementation including people, processes and technologies should be reviewed independently at planned intervals, or when significant changes occur.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 55–56.', 1),
  (N'5.35-PUR', N'5.35', N'Purpose', N'To ensure the continuing suitability, adequacy and effectiveness of the organization’s approach to managing information security.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 55–56.', 2),
  (N'5.35-GUID-01', N'5.35', N'Guidance summary (part 1)', N'The organization should have processes to conduct independent reviews.
Management should plan and initiate periodic independent reviews. Reviews should assess opportunities for improvement and the need for changes to the information security approach, including the information security policy, topic-specific policies and other controls.
Reviews should be carried out by individuals independent of the area under review, such as internal audit, an independent manager or an external specialist organization. Reviewers should have appropriate competence and should not be in the line of authority of the area under review.
Results should be reported to the management that initiated the reviews and, if appropriate, to top management. Records should be maintained.
If reviews identify that the approach or its implementation is inadequate (e.g. objectives or requirements are not met, or implementation is inconsistent with the information security policy and topic-specific policies), management should initiate corrective actions.
In addition to periodic reviews, the organization should consider independent reviews when:
a) laws and regulations affecting the organization change;
b) significant incidents occur;
c) the organization starts a new business or changes a current business;
d) the organization starts using a new product or service, or changes use of a current product or service;
e) information security controls and procedures change significantly.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 55–56.', 3),
  (N'5.35-OI', N'5.35', N'Other information', N'The source references ISO/IEC 27007 and ISO/IEC TS 27008 for guidance on independent reviews.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 55–56.', 4),
  (N'5.36-CS', N'5.36', N'Control statement', N'Compliance with the organization’s information security policy, topic-specific policies, rules and standards should be regularly reviewed.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 56–57.', 1),
  (N'5.36-PUR', N'5.36', N'Purpose', N'To ensure that information security is implemented and operated in accordance with the organization’s information security policy, topic-specific policies, rules and standards.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 56–57.', 2),
  (N'5.36-GUID-01', N'5.36', N'Guidance summary (part 1)', N'Managers, service, product or information owners should identify how to review whether information security requirements in policies, rules, standards and other applicable regulations are met. Automatic measurement and reporting tools should be considered for efficient regular review.
If a review finds non-compliance, managers should:
a) identify its causes;
b) evaluate the need for corrective actions to achieve compliance;
c) implement appropriate corrective actions;
d) review the actions taken to verify effectiveness and identify deficiencies or weaknesses.
Results of reviews and corrective actions should be recorded and maintained. Managers should report results to persons carrying out independent reviews (see 5.35) when such a review covers their area of responsibility.
Corrective actions should be completed in a timely manner as appropriate to the risk. If not completed by the next scheduled review, progress should at least be addressed at that review.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 56–57.', 3),
  (N'5.36-OI', N'5.36', N'Other information', N'Operational monitoring of system use is covered in controls 8.15, 8.16 and 8.17.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 56–57.', 4),
  (N'5.37-CS', N'5.37', N'Control statement', N'Operating procedures for information processing facilities should be documented and made available to personnel who need them.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 57–58.', 1),
  (N'5.37-PUR', N'5.37', N'Purpose', N'To ensure the correct and secure operation of information processing facilities.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 57–58.', 2),
  (N'5.37-GUID-01', N'5.37', N'Guidance summary (part 1)', N'Documented procedures should be prepared for operational activities associated with information security, for example:
a) where an activity needs to be performed consistently by many people;
b) where an activity is performed rarely and is likely to have been forgotten when next performed;
c) where an activity is new and presents a risk if not performed correctly;
d) before an activity is handed over to new personnel.
Operating procedures should specify:
a) responsible individuals;
b) secure installation and configuration of systems;
c) processing and handling of information, both automated and manual;
d) backup and resilience;
e) scheduling requirements, including interdependencies with other systems;
f) instructions for handling errors or exceptional conditions, including restrictions on utility programs;
g) support and escalation contacts, including external support contacts for unexpected operational or technical difficulties;
h) storage-media handling instructions;
i) system restart and recovery procedures for system failure;
j) management of audit-trail and system-log information and video-monitoring systems;
k) monitoring procedures such as capacity, performance and security;
l) maintenance instructions.
Documented operating procedures should be reviewed and updated when needed. Changes should be authorized. Where technically feasible, information systems should be managed consistently using the same procedures, tools and utilities.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 57–58.', 3),
  (N'6.1-CS', N'6.1', N'Control statement', N'Background verification checks on all candidates to become personnel should be carried out prior to joining the organization and on an ongoing basis taking into consideration applicable laws, regulations and ethics and be proportional to the business requirements, the classification of the information to be accessed and the perceived risks.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 58–59.', 1),
  (N'6.1-PUR', N'6.1', N'Purpose', N'To ensure all personnel are eligible and suitable for the roles for which they are considered and remain eligible and suitable during their employment.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 58–59.', 2),
  (N'6.1-GUID-01', N'6.1', N'Guidance summary (part 1)', N'A screening process should be performed for all personnel including full-time, part-time and temporary staff. Where these individuals are contracted through suppliers of services, screening requirements should be included in the contractual agreements between the organization and the suppliers.
Information on candidates should be collected and handled taking into consideration applicable legislation in the relevant jurisdiction. In some jurisdictions, candidates can be required to be informed beforehand about screening activities.
Verification should take into consideration privacy, PII protection and employment legislation and should, where permitted, include:
a) satisfactory references (business and personal);
b) verification of completeness and accuracy of the applicant’s curriculum vitae;
c) confirmation of claimed academic and professional qualifications;
d) independent identity verification (e.g. passport or other acceptable official document);
e) more detailed verification, such as credit review or criminal-record review if the candidate takes on a critical role.
For a specific information security role, the organization should ensure the candidate has the necessary competence and can be trusted, especially where the role is critical.
For roles involving access to information processing facilities, particularly confidential information, further detailed verification should be considered.
Procedures should define criteria and limitations for verification reviews, including who is eligible to screen people and how, when and why reviews are carried out.
If verification cannot be completed in a timely manner, mitigating controls should be implemented until completion, for example delayed onboarding, delayed deployment of corporate assets, onboarding with reduced access or termination of employment.
Verification checks should be repeated periodically to confirm ongoing suitability, depending on role criticality.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 58–59.', 3),
  (N'6.2-CS', N'6.2', N'Control statement', N'The employment contractual agreements should state the personnel’s and the organization’s responsibilities for information security.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 59–60.', 1),
  (N'6.2-PUR', N'6.2', N'Purpose', N'To ensure personnel understand their information security responsibilities for the roles for which they are considered.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 59–60.', 2),
  (N'6.2-GUID-01', N'6.2', N'Guidance summary (part 1)', N'Contractual obligations should take into consideration the organization’s information security policy and relevant topic-specific policies. The following points can be clarified and stated:
a) confidentiality or non-disclosure agreements to be signed by personnel given access to confidential information before access is granted (see 6.6);
b) legal responsibilities and rights, e.g. copyright and data protection legislation (see 5.32 and 5.34);
c) responsibilities for classification and management of the organization’s information and associated assets, information processing facilities and information services handled by personnel (see 5.9 to 5.13);
d) responsibilities for handling information received from interested parties;
e) actions if personnel disregard security requirements (see 6.4).
Information security roles and responsibilities should be communicated to candidates during pre-employment.
The organization should ensure personnel agree to information-security terms and conditions appropriate to the nature and extent of their access to organizational assets associated with information systems and services. These terms should be reviewed when relevant laws, regulations, the information security policy or topic-specific policies change.
Where appropriate, responsibilities should continue for a defined period after employment ends (see 6.5).', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 59–60.', 3),
  (N'6.2-OI', N'6.2', N'Other information', N'A code of conduct can state personnel responsibilities regarding confidentiality, PII protection, ethics, appropriate use of organizational information and associated assets, and expected reputable practices.
An external party associated with supplier personnel can be required to enter into contractual agreements on behalf of the contracted individual.
Where the organization is not a legal entity and has no employees, equivalent contractual agreements and terms and conditions can be considered in line with this control''s guidance.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 59–60.', 4),
  (N'6.3-CS', N'6.3', N'Control statement', N'Personnel of the organization and relevant interested parties should receive appropriate information security awareness, education and training and regular updates of the organization''s information security policy, topic-specific policies and procedures, as relevant for their job function.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 60–61.', 1),
  (N'6.3-PUR', N'6.3', N'Purpose', N'To ensure personnel and relevant interested parties are aware of and fulfil their information security responsibilities.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 60–61.', 2),
  (N'6.3-GUID-01', N'6.3', N'Guidance summary (part 1)', N'General
An information security awareness, education and training programme should be established in line with the organization’s information security policy, topic-specific policies and relevant procedures, taking into consideration information to be protected and controls implemented.
Awareness, education and training should take place periodically. Initial activities can apply to new personnel and those transferring to roles with substantially different information security requirements.
Personnel understanding should be assessed at the end of an activity to test knowledge transfer and programme effectiveness.
Awareness
An awareness programme should make personnel aware of their information security responsibilities and how to discharge them. It should be planned around personnel roles, including internal and external personnel such as consultants and supplier personnel. Activities should be scheduled over time, preferably regularly, repeated and cover new personnel; the programme should also use lessons learned from incidents.
Activities can use physical or virtual channels such as campaigns, booklets, posters, newsletters, websites, information sessions, briefings, e-learning and email.
General awareness should cover:
a) management commitment to information security;
b) applicable information security rules and obligations, including policies, standards, laws, regulations, contracts and agreements;
c) personal accountability and responsibilities for protecting organizational and interested-party information;
d) basic procedures such as event reporting (6.8) and baseline controls such as password security (5.17);
e) contact points and resources for advice and further awareness materials.
Education and training
The organization should identify, prepare and implement a training plan for technical teams whose roles require specific skills and expertise. Teams should be able to configure and maintain the required security level for devices, systems, applications and services. Missing skills should be addressed.
Training can include lectures, self-study, mentoring, on-the-job training, job rotation, recruitment of skilled people and consultants. Delivery can be classroom-based, distance, web-based or self-paced. Technical personnel should keep knowledge current through professional publications, conferences and events.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 60–61.', 3),
  (N'6.3-OI', N'6.3', N'Other information', N'When composing an awareness programme, focus not only on what and how, but also why, where possible. Personnel should understand the aim of information security and the potential positive and negative effects of their behaviour.
Awareness, education and training can be part of or coordinated with information management, ICT, security, privacy or safety training.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 60–61.', 4),
  (N'6.4-CS', N'6.4', N'Control statement', N'A disciplinary process should be formalized and communicated to take actions against personnel and other relevant interested parties who have committed an information security policy violation.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 62.', 1),
  (N'6.4-PUR', N'6.4', N'Purpose', N'To ensure personnel and other relevant interested parties understand the consequences of information security policy violation, to deter and appropriately deal with personnel and other relevant interested parties who committed the violation.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 62.', 2),
  (N'6.4-GUID-01', N'6.4', N'Guidance summary (part 1)', N'The disciplinary process should not be initiated without prior verification that an information security policy violation has occurred (see 5.28).
The formal process should provide for a graduated response considering:
a) the nature (who, what, when, how) and gravity of the breach and its consequences;
b) whether the offence was intentional or unintentional;
c) whether it is a first or repeated offence;
d) whether the violator was properly trained.
The response should consider relevant legal, statutory, regulatory, contractual and business requirements and other relevant factors. The process should deter violations of information security policies and procedures. Deliberate violations can require immediate action.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 62.', 3),
  (N'6.4-OI', N'6.4', N'Other information', N'Where possible, the identity of individuals subject to disciplinary action should be protected in line with applicable requirements.
Individuals demonstrating excellent information security behaviour can be rewarded to promote security and encourage good behaviour.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 62.', 4),
  (N'6.5-CS', N'6.5', N'Control statement', N'Information security responsibilities and duties that remain valid after termination or change of employment should be defined, enforced and communicated to relevant personnel and other interested parties.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 63.', 1),
  (N'6.5-PUR', N'6.5', N'Purpose', N'To protect the organization’s interests as part of the process of changing or terminating employment or contracts.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 63.', 2),
  (N'6.5-GUID-01', N'6.5', N'Guidance summary (part 1)', N'The termination or change process should define which information security responsibilities and duties remain valid. These can include confidentiality of information, intellectual property and other knowledge obtained, and duties under confidentiality agreements (see 6.6). Continuing responsibilities should be included in terms and conditions of employment (6.2), contracts or agreements. Other agreements can continue for a defined period after employment ends.
Changes of responsibility or employment should be managed as termination of the current responsibility or employment combined with initiation of the new responsibility or employment.
Information security roles and responsibilities held by a person leaving or changing roles should be identified and transferred to another individual.
A process should communicate changes and operating procedures to personnel, interested parties and relevant contacts such as customers and suppliers.
The process should also apply to external personnel (suppliers) when their employment, contract or job with the organization terminates, or when their job within the organization changes.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 63.', 3),
  (N'6.5-OI', N'6.5', N'Other information', N'In many organizations, HR is generally responsible for the overall termination process and works with the person''s manager on information security aspects. For personnel provided through an external party, the external party undertakes the termination process in accordance with its contract with the organization.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 63.', 4),
  (N'6.6-CS', N'6.6', N'Control statement', N'Confidentiality or non-disclosure agreements reflecting the organization’s needs for the protection of information should be identified, documented, regularly reviewed and signed by personnel and other relevant interested parties.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 63–64.', 1),
  (N'6.6-PUR', N'6.6', N'Purpose', N'To maintain confidentiality of information accessible by personnel or external parties.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 63–64.', 2),
  (N'6.6-GUID-01', N'6.6', N'Guidance summary (part 1)', N'Confidentiality or non-disclosure agreements should address protection of confidential information using legally enforceable terms. They apply to relevant interested parties and personnel.
Terms should be determined from the organization''s information security requirements, considering the type and classification of information, its use and the other party''s permitted access.
Elements to consider include:
a) definition of information to be protected;
b) expected duration, including circumstances requiring indefinite confidentiality or confidentiality until information becomes public;
c) required actions when the agreement terminates;
d) signatories’ responsibilities and actions to prevent unauthorized disclosure;
e) ownership of information, trade secrets and intellectual property;
f) permitted use and signatory rights;
g) rights to audit and monitor activities involving highly sensitive confidential information;
h) notification and reporting of unauthorized disclosure or leakage;
i) return or destruction of information at termination;
j) actions in case of non-compliance.
Compliance with applicable jurisdictional requirements should be considered (see 5.31–5.34). Requirements should be reviewed periodically and when relevant changes occur.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 63–64.', 3),
  (N'6.6-OI', N'6.6', N'Other information', N'Confidentiality and non-disclosure agreements protect organizational information and inform signatories of their responsibility to protect, use and disclose information responsibly and only when authorized.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 63–64.', 4),
  (N'6.7-CS', N'6.7', N'Control statement', N'Security measures should be implemented when personnel are working remotely to protect information accessed, processed or stored outside the organization’s premises.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 65–66.', 1),
  (N'6.7-PUR', N'6.7', N'Purpose', N'To ensure the security of information when personnel are working remotely.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 65–66.', 2),
  (N'6.7-GUID-01', N'6.7', N'Guidance summary (part 1)', N'Remote working covers work outside organizational premises where personnel access information in hardcopy or electronically using ICT equipment. Examples include teleworking, telecommuting, flexible workplaces, virtual work environments and remote maintenance.
NOTE Not all recommendations in this guidance can necessarily be applied because of local legislation and regulations.
Organizations permitting remote work should issue a topic-specific remote-working policy defining conditions and restrictions. Where applicable, consider:
a) physical security of the remote site and local environment, including relevant jurisdictions;
b) rules and mechanisms for the remote environment, including lockable storage, secure transportation, remote access, clear desk, printing, disposal and event reporting (6.8);
c) expected remote-working environments;
d) communications security based on remote access needs and information/system sensitivity;
e) remote access such as virtual desktop access supporting processing and storage on privately owned equipment;
f) unauthorized access risks from family, friends and others at the remote site;
g) unauthorized access risks in public places;
h) use of home/public networks and wireless configuration restrictions;
i) firewalls and malware protection;
j) secure remote deployment and initialization of systems;
k) secure authentication and access privilege enablement, considering single-factor authentication vulnerabilities.
Guidelines and measures should also consider:
a) suitable equipment and storage furniture; privately owned equipment not controlled by the organization might not be allowed;
b) permitted work, information classification and authorized systems/services;
c) training for remote workers and support personnel;
d) communications equipment and remote-access safeguards, including screen locks, inactivity timers, location tracking and remote wipe;
e) physical security;
f) family and visitor access rules;
g) hardware and software support and maintenance;
h) insurance;
i) backup and business continuity;
j) audit and security monitoring;
k) revocation of authority/access rights and equipment return when remote work ends.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 65–66.', 3),
  (N'6.8-CS', N'6.8', N'Control statement', N'The organization should provide a mechanism for personnel to report observed or suspected information security events through appropriate channels in a timely manner.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 66–67.', 1),
  (N'6.8-PUR', N'6.8', N'Purpose', N'To support timely, consistent and effective reporting of information security events that can be identified by personnel.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 66–67.', 2),
  (N'6.8-GUID-01', N'6.8', N'Guidance summary (part 1)', N'Personnel and users should know their responsibility to report information security events as quickly as possible to prevent or minimize incident effects. They should know the reporting procedure and point of contact. The reporting mechanism should be as easy, accessible and available as possible. Events include incidents, breaches and vulnerabilities.
Situations to consider for reporting include:
a) ineffective information security controls;
b) breach of confidentiality, integrity or availability expectations;
c) human errors;
d) non-compliance with information security policies or applicable standards;
e) breaches of physical security measures;
f) system changes that bypassed change management;
g) malfunctions or anomalous software or hardware behaviour;
h) access violations;
i) vulnerabilities;
j) suspected malware infection.
Personnel and users should be advised not to attempt to prove suspected vulnerabilities. Testing can be interpreted as misuse, damage systems or services, corrupt or obscure digital evidence, and create legal liability for the tester.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 66–67.', 3),
  (N'6.8-OI', N'6.8', N'Other information', N'See the ISO/IEC 27035 series for additional information.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 66–67.', 4),
  (N'7.1-CS', N'7.1', N'Control statement', N'Security perimeters should be defined and used to protect areas that contain information and other associated assets.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 67–68.', 1),
  (N'7.1-PUR', N'7.1', N'Purpose', N'To prevent unauthorized physical access, damage and interference to the organization’s information and other associated assets.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 67–68.', 2),
  (N'7.1-GUID-01', N'7.1', N'Guidance summary (part 1)', N'The following guidelines should be considered and implemented where appropriate for physical security perimeters:
a) defining security perimeters and the siting and strength of each perimeter in accordance with the information security requirements related to the assets within it;
b) having physically sound perimeters for a building or site containing information processing facilities, with no gaps or areas where a break-in can easily occur. Exterior roofs, walls, ceilings and flooring should be of solid construction. External doors should be suitably protected against unauthorized access using mechanisms such as bars, alarms and locks. Doors and windows should be locked when unattended; external protection should be considered for windows, particularly at ground level, and ventilation points should also be considered;
c) alarming, monitoring and testing all fire doors on a security perimeter in conjunction with the walls to establish the required level of resistance in accordance with suitable standards. Fire doors should operate in a failsafe manner.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 67–68.', 3),
  (N'7.1-OI', N'7.1', N'Other information', N'Physical protection can be achieved by creating one or more physical barriers around the organization’s premises and information processing facilities.
A secure area can be a lockable office or several rooms surrounded by a continuous internal physical security barrier. Additional barriers and perimeters can be necessary between areas with different security requirements inside the security perimeter. The organization should consider physical security measures that can be strengthened during increased threat situations.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 67–68.', 4),
  (N'7.2-CS', N'7.2', N'Control statement', N'Secure areas should be protected by appropriate entry controls and access points.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 68–70.', 1),
  (N'7.2-PUR', N'7.2', N'Purpose', N'To ensure only authorized physical access to the organization’s information and other associated assets occurs.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 68–70.', 2),
  (N'7.2-GUID-01', N'7.2', N'Guidance summary (part 1)', N'General
Access points such as delivery and loading areas and other points where unauthorized persons can enter the premises should be controlled and, if possible, isolated from information processing facilities.
The following guidelines should be considered:
a) restricting access to sites and buildings to authorized personnel only; physical-area access rights management should include provision, periodic review, update and revocation of authorizations (see 5.18);
b) securely maintaining and monitoring a physical logbook or electronic audit trail of all access, protecting logs (see 5.33) and sensitive authentication information;
c) establishing processes and technical mechanisms for managing access to areas where information is processed or stored. Authentication mechanisms can include access cards, biometrics or two-factor authentication such as an access card and secret PIN. Double security doors should be considered for sensitive areas;
d) setting up a reception area monitored by personnel, or other means to control physical access to the site or building;
e) inspecting and examining personal belongings of personnel and interested parties upon entry and exit. NOTE Local legislation and regulations can exist regarding inspection of personal belongings;
f) requiring personnel and interested parties to wear visible identification and immediately notify security personnel about unescorted visitors or persons without identification. Distinguishable badges should be considered for permanent employees, suppliers and visitors;
g) granting supplier personnel restricted access to secure areas or information processing facilities only when required; access should be authorized and monitored;
h) giving special attention to physical access security in buildings holding assets for multiple organizations;
i) designing physical security measures so they can be strengthened when the likelihood of physical incidents increases;
j) securing other entry points, such as emergency exits, from unauthorized access;
k) setting up a key management process for physical keys or authentication information (e.g. lock codes and combination locks), including a logbook or annual key audit and controlled access to keys or authentication information (see 5.17).
Visitors
The following guidelines should be considered:
a) authenticating visitors’ identities by an appropriate means;
b) recording visitors’ dates and times of entry and departure;
c) granting visitor access only for specific authorized purposes and providing instructions on area security requirements and emergency procedures;
d) supervising all visitors unless an explicit exception is granted.
Delivery and loading areas and incoming material
The following guidelines should be considered:
a) restricting access to delivery and loading areas from outside the building to identified and authorized personnel;
b) designing delivery and loading areas so deliveries can be loaded and unloaded without delivery personnel gaining unauthorized access to other parts of the building;
c) securing external doors of delivery and loading areas when doors to restricted areas are opened;
d) inspecting and examining incoming deliveries for explosives, chemicals or other hazardous materials before they are moved from delivery and loading areas;
e) registering incoming deliveries in accordance with asset management procedures (see 5.9 and 7.10) on entry to the site;
f) physically segregating incoming and outgoing shipments, where possible;
g) inspecting incoming deliveries for evidence of tampering. If tampering is discovered, it should be immediately reported to security personnel.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 68–70.', 3),
  (N'7.3-CS', N'7.3', N'Control statement', N'Physical security for offices, rooms and facilities should be designed and implemented.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 70.', 1),
  (N'7.3-PUR', N'7.3', N'Purpose', N'To prevent unauthorized physical access, damage and interference to the organization’s information and other associated assets in offices, rooms and facilities.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 70.', 2),
  (N'7.3-GUID-01', N'7.3', N'Guidance summary (part 1)', N'The following guidelines should be considered to secure offices, rooms and facilities:
a) siting critical facilities to avoid access by the public;
b) where applicable, ensuring buildings are unobtrusive and give minimum indication of their purpose, with no obvious signs, outside or inside the building, identifying the presence of information processing activities;
c) configuring facilities to prevent confidential information or activities from being visible and audible from the outside. Electromagnetic shielding should also be considered as appropriate;
d) not making directories, internal telephone books and online accessible maps identifying locations of confidential information processing facilities readily available to unauthorized persons.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 70.', 3),
  (N'7.4-CS', N'7.4', N'Control statement', N'Premises should be continuously monitored for unauthorized physical access.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 70–71.', 1),
  (N'7.4-PUR', N'7.4', N'Purpose', N'To detect and deter unauthorized physical access.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 70–71.', 2),
  (N'7.4-GUID-01', N'7.4', N'Guidance summary (part 1)', N'Physical premises should be monitored by surveillance systems, which can include guards, intruder alarms, video monitoring systems such as closed-circuit television and physical security information management software managed internally or by a monitoring service provider.
Access to buildings that house critical systems should be continuously monitored to detect unauthorized access or suspicious behaviour by:
a) installing video monitoring systems such as CCTV to view and record access to sensitive areas within and outside the organization’s premises;
b) installing, in accordance with applicable standards, and periodically testing contact, sound or motion detectors to trigger intruder alarms, including:
1) contact detectors that trigger an alarm when a contact is made or broken, such as at windows and doors or underneath objects, and which can be used as panic alarms;
2) infra-red motion detectors that trigger an alarm when an object passes through their field of view;
3) glass-break sound sensors that trigger an alarm to alert security personnel;
c) using alarms to cover all external doors and accessible windows. Unoccupied areas should be alarmed at all times; other areas, such as computer or communications rooms, should also be covered.
The design of monitoring systems should be kept confidential because disclosure can facilitate undetected break-ins.
Monitoring systems should be protected from unauthorized access to prevent surveillance information, such as video feeds, being accessed by unauthorized persons or systems being disabled remotely.
The alarm system control panel should be placed in an alarmed zone and, for safety alarms, in a place allowing an easy exit route for the person setting the alarm. The control panel and detectors should have tamperproof mechanisms. The system should be regularly tested to ensure it works as intended, particularly if components are battery powered.
Monitoring and recording mechanisms should be used taking into consideration local laws and regulations, including data protection and PII protection legislation, especially for personnel monitoring and recorded-video retention periods.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 70–71.', 3),
  (N'7.5-CS', N'7.5', N'Control statement', N'Protection against physical and environmental threats, such as natural disasters and other intentional or unintentional physical threats to infrastructure should be designed and implemented.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 71–72.', 1),
  (N'7.5-PUR', N'7.5', N'Purpose', N'To prevent or reduce the consequences of events originating from physical and environmental threats.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 71–72.', 2),
  (N'7.5-GUID-01', N'7.5', N'Guidance summary (part 1)', N'Risk assessments to identify potential consequences of physical and environmental threats should be performed before beginning critical operations at a physical site and at regular intervals. Necessary safeguards should be implemented and changes to threats monitored. Specialist advice should be obtained on managing risks such as fire, flood, earthquake, explosion, civil unrest, toxic waste, environmental emissions and other natural or human-caused disasters.
Physical premises location and construction should take account of:
a) local topography, such as appropriate elevation, bodies of water and tectonic fault lines;
b) urban threats, such as locations with a high profile for political unrest, criminal activity or terrorist attacks.
Based on risk assessment results, relevant physical and environmental threats should be identified and appropriate controls considered, for example:
a) fire: installing and configuring systems able to detect fires early and send alarms or trigger fire suppression systems to prevent damage to storage media and information processing systems. Fire suppression should use the most appropriate substance for the surrounding environment (e.g. gas in confined spaces);
b) flooding: installing systems able to detect flooding early under floors of areas containing storage media or information processing systems. Water pumps or equivalent means should be readily available;
c) electrical surges: adopting systems able to protect server and client information systems against electrical surges or similar events;
d) explosives and weapons: performing random inspections for explosives or weapons on personnel, vehicles or goods entering sensitive information processing facilities.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 71–72.', 3),
  (N'7.5-OI', N'7.5', N'Other information', N'Safes or other secure storage facilities can protect information stored in them against disasters such as fire, earthquake, flood or explosion. Organizations can consider crime prevention through environmental design when designing controls to secure their environment and reduce urban threats. For example, statues or water features can serve as both a feature and a physical barrier instead of bollards.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 71–72.', 4),
  (N'7.6-CS', N'7.6', N'Control statement', N'Security measures for working in secure areas should be designed and implemented.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 72–73.', 1),
  (N'7.6-PUR', N'7.6', N'Purpose', N'To protect information and other associated assets in secure areas from damage and unauthorized interference by personnel working in these areas.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 72–73.', 2),
  (N'7.6-GUID-01', N'7.6', N'Guidance summary (part 1)', N'Security measures for working in secure areas should apply to all personnel and cover all activities taking place in the secure area.
The following guidelines should be considered:
a) making personnel aware only of the existence of, or activities within, a secure area on a need-to-know basis;
b) avoiding unsupervised work in secure areas, both for safety reasons and to reduce the chances of malicious activities;
c) physically locking and periodically inspecting vacant secure areas;
d) not allowing photographic, video, audio or other recording equipment, such as cameras in user endpoint devices, unless authorized;
e) appropriately controlling the carrying and use of user endpoint devices in secure areas;
f) posting emergency procedures in a readily visible or accessible manner.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 72–73.', 3),
  (N'7.7-CS', N'7.7', N'Control statement', N'Clear desk rules for papers and removable storage media and clear screen rules for information processing facilities should be defined and appropriately enforced.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 73–74.', 1),
  (N'7.7-PUR', N'7.7', N'Purpose', N'To reduce the risks of unauthorized access, loss of and damage to information on desks, screens and in other accessible locations during and outside normal working hours.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 73–74.', 2),
  (N'7.7-GUID-01', N'7.7', N'Guidance summary (part 1)', N'The organization should establish and communicate a topic-specific policy on clear desk and clear screen to all relevant interested parties.
The following guidelines should be considered:
a) locking away sensitive or critical business information (e.g. paper or electronic storage media), ideally in a safe, cabinet or other security furniture, when not required, especially when the office is vacated;
b) protecting user endpoint devices by key locks or other security means when not in use or unattended;
c) leaving user endpoint devices logged off or protected with a screen and keyboard locking mechanism controlled by user authentication when unattended. Computers and systems should be configured with a timeout or automatic logout feature;
d) making the originator collect outputs from printers or multi-function devices immediately. Printers with authentication functions can ensure only the originator collects printouts while standing next to the printer;
e) securely storing documents and removable storage media containing sensitive information and securely disposing of them when no longer required;
f) establishing and communicating rules for configuring screen pop-ups (e.g. turning off new email and messaging pop-ups, if possible, during presentations, screen sharing or in public areas);
g) clearing sensitive or critical information from whiteboards and other displays when no longer required.
The organization should have procedures for vacating facilities, including a final sweep before leaving to ensure organizational assets are not left behind (e.g. documents fallen behind drawers or furniture).', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 73–74.', 3),
  (N'7.8-CS', N'7.8', N'Control statement', N'Equipment should be sited securely and protected.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 74–75.', 1),
  (N'7.8-PUR', N'7.8', N'Purpose', N'To reduce the risks from physical and environmental threats, and from unauthorized access and damage.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 74–75.', 2),
  (N'7.8-GUID-01', N'7.8', N'Guidance summary (part 1)', N'The following guidelines should be considered to protect equipment:
a) siting equipment to minimize unnecessary access into work areas and to avoid unauthorized access;
b) carefully positioning information processing facilities handling sensitive data to reduce the risk of information being viewed by unauthorized persons during use;
c) adopting controls to minimize risks from potential physical and environmental threats, such as theft, fire, explosives, smoke, water or water-supply failure, dust, vibration, chemical effects, electrical-supply interference, communications interference, electromagnetic radiation and vandalism;
d) establishing guidelines for eating, drinking and smoking near information processing facilities;
e) monitoring environmental conditions, such as temperature and humidity, that can adversely affect the operation of information processing facilities;
f) applying lightning protection to all buildings and fitting lightning protection filters to incoming power and communications lines;
g) considering special protection methods, such as keyboard membranes, for equipment in industrial environments;
h) protecting equipment processing confidential information to minimize information leakage due to electromagnetic emanation;
i) physically separating information processing facilities managed by the organization from those not managed by the organization.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 74–75.', 3),
  (N'7.9-CS', N'7.9', N'Control statement', N'Off-site assets should be protected.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 75–76.', 1),
  (N'7.9-PUR', N'7.9', N'Purpose', N'To prevent loss, damage, theft or compromise of off-site devices and interruption to the organization’s operations.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 75–76.', 2),
  (N'7.9-GUID-01', N'7.9', N'Guidance summary (part 1)', N'Devices used outside the organization’s premises that store or process information require protection. This includes organization-owned devices and privately owned devices used on behalf of the organization (BYOD). Their use should be authorized by management.
Guidance for protecting such devices includes:
a) not leaving equipment and storage media taken off premises unattended in public or unsecured places;
b) following manufacturers’ instructions for protecting equipment from conditions such as strong electromagnetic fields, water, heat, humidity and dust;
c) maintaining a chain-of-custody log when off-premises equipment is transferred between individuals or interested parties, including at least the names and organizations of those responsible; securely deleting information that does not need to be transferred with the asset;
d) where necessary and practical, requiring authorization for equipment and media to be removed from the organization’s premises and keeping a record of removals for audit trail purposes (see 5.14);
e) protecting device information from viewing in public places, including shoulder surfing on public transport;
f) implementing location tracking and remote-wiping capability.
For equipment permanently installed outside the premises (e.g. antennas and ATMs), assess location-specific risks of damage, theft and eavesdropping. Consider physical security monitoring (7.4), protection against physical and environmental threats (7.5), physical access and tamper-proofing, and logical access controls.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 75–76.', 3),
  (N'7.9-OI', N'7.9', N'Other information', N'Other aspects of protecting information-storing and information-processing equipment and user endpoint devices are addressed in 8.1 and 6.7.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 75–76.', 4),
  (N'7.10-CS', N'7.10', N'Control statement', N'Storage media should be managed through their life cycle of acquisition, use, transportation and disposal in accordance with the organization’s classification scheme and handling requirements.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 76–77.', 1),
  (N'7.10-PUR', N'7.10', N'Purpose', N'To ensure only authorized disclosure, modification, removal or destruction of information on storage media.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 76–77.', 2),
  (N'7.10-GUID-01', N'7.10', N'Guidance summary (part 1)', N'Removable storage media
The organization should consider:
a) establishing and communicating a topic-specific policy for anyone who uses or handles removable storage media;
b) where necessary and practical, requiring authorization for media to be removed from the organization and recording removals to maintain an audit trail;
c) storing media securely according to information classification and protecting it from environmental threats (e.g. heat, moisture, humidity, electronic fields and ageing) in accordance with manufacturers’ specifications;
d) using cryptographic techniques where confidentiality or integrity is important;
e) transferring information to fresh media before degradation makes it unreadable;
f) keeping multiple copies of valuable information on separate media to reduce coincidental loss or damage;
g) considering registration of removable media to reduce information-loss risk;
h) enabling removable-media ports (e.g. SD card slots and USB ports) only where there is an organizational reason;
i) monitoring information transfers to removable media where their use is necessary;
j) recognizing that information can be vulnerable to unauthorized access, misuse or corruption during physical transport, including postal or courier transport.
The control’s use of “media” includes paper documents. Apply control 5.14 when transferring physical storage media.
Secure reuse or disposal
Establish procedures to minimize confidential information leakage when media are reused or disposed of. Procedures should be proportionate to information sensitivity. Consider:
a) securely deleting data or formatting media before internal reuse where confidential information is held (see 8.10);
b) securely disposing of media containing confidential information when no longer needed, e.g. by destruction, shredding or secure deletion;
c) identifying items requiring secure disposal;
d) selecting external collection/disposal suppliers with adequate controls and experience;
e) logging disposal of sensitive items to maintain an audit trail;
f) considering aggregation risk when media are accumulated for disposal, as a large quantity of individually non-sensitive information can become sensitive.
Perform a risk assessment on damaged devices containing sensitive data to determine whether physical destruction is preferable to repair or disposal (see 7.14).', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 76–77.', 3),
  (N'7.10-OI', N'7.10', N'Other information', N'When confidential information on storage media is not encrypted, additional physical protection of the media should be considered.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 76–77.', 4),
  (N'7.11-CS', N'7.11', N'Control statement', N'Information processing facilities should be protected from power failures and other disruptions caused by failures in supporting utilities.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 77–78.', 1),
  (N'7.11-PUR', N'7.11', N'Purpose', N'To prevent loss, damage or compromise of information and other associated assets, or interruption to the organization’s operations due to failure and disruption of supporting utilities.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 77–78.', 2),
  (N'7.11-GUID-01', N'7.11', N'Guidance summary (part 1)', N'The organization depends on utilities such as electricity, telecommunications, water, gas, sewage, ventilation and air conditioning. It should:
a) configure, operate and maintain utility-supporting equipment in accordance with manufacturers’ specifications;
b) appraise utilities regularly to confirm capacity for business growth and interactions with other supporting utilities;
c) inspect and test utility-supporting equipment regularly to confirm proper functioning;
d) raise alarms where necessary to detect utility malfunctions;
e) provide multiple feeds with diverse physical routing where necessary;
f) keep network-connected utility-supporting equipment on a network separate from information processing facilities;
g) connect utility-supporting equipment to the internet only when needed and in a secure manner.
Provide emergency lighting and communications. Locate emergency switches and valves for cutting off power, water, gas or other utilities near emergency exits or equipment rooms. Record emergency contact details and make them available to personnel during an outage.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 77–78.', 3),
  (N'7.11-OI', N'7.11', N'Other information', N'Additional redundancy for network connectivity can be obtained through multiple routes from more than one utility provider.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 77–78.', 4),
  (N'7.12-CS', N'7.12', N'Control statement', N'Cables carrying power, data or supporting information services should be protected from interception, interference or damage.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 78–79.', 1),
  (N'7.12-PUR', N'7.12', N'Purpose', N'To prevent loss, damage, theft or compromise of information and other associated assets and interruption to the organization’s operations related to power and communications cabling.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 78–79.', 2),
  (N'7.12-GUID-01', N'7.12', N'Guidance summary (part 1)', N'Consider the following cabling-security measures:
a) route power and telecommunications lines into information processing facilities underground where possible, or provide adequate alternative protection (e.g. floor cable protectors or utility poles); protect underground cables from accidental cuts, for example through armoured conduits or warning indicators;
b) segregate power cables from communications cables to prevent interference;
c) for sensitive or critical systems, consider:
1) armoured conduit, locked rooms or boxes, and alarms at inspection and termination points;
2) electromagnetic shielding;
3) periodic technical sweeps and physical inspections to detect unauthorized devices attached to cables;
4) controlled access to patch panels and cable rooms, e.g. by mechanical keys or PINs;
5) fibre-optic cables;
d) label each cable end with sufficient source and destination details to enable physical identification and inspection.
Seek specialist advice on managing risks arising from cabling incidents or malfunctions.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 78–79.', 3),
  (N'7.12-OI', N'7.12', N'Other information', N'Power and telecommunications cabling can sometimes be shared resources among multiple organizations occupying co-located premises.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 78–79.', 4),
  (N'7.13-CS', N'7.13', N'Control statement', N'Equipment should be maintained correctly to ensure availability, integrity and confidentiality of information.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 79–80.', 1),
  (N'7.13-PUR', N'7.13', N'Purpose', N'To prevent loss, damage, theft or compromise of information and other associated assets and interruption to the organization’s operations caused by lack of maintenance.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 79–80.', 2),
  (N'7.13-GUID-01', N'7.13', N'Guidance summary (part 1)', N'Consider the following equipment-maintenance measures:
a) maintain equipment in accordance with suppliers’ recommended service frequency and specifications;
b) implement and monitor an organizational maintenance programme;
c) permit only authorized maintenance personnel to repair and maintain equipment;
d) keep records of suspected or actual faults and of preventive and corrective maintenance;
e) apply appropriate controls when equipment is scheduled for maintenance, considering whether maintenance is performed on-site or externally; subject maintenance personnel to a suitable confidentiality agreement;
f) supervise maintenance personnel performing on-site maintenance;
g) authorize and control access for remote maintenance;
h) apply off-premises asset security measures (7.9) when equipment containing information is taken off premises for maintenance;
i) comply with maintenance requirements imposed by insurance;
j) inspect equipment after maintenance and before return to operation to check for tampering and proper functioning;
k) apply secure disposal or reuse measures (7.14) if equipment is to be disposed of.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 79–80.', 3),
  (N'7.13-OI', N'7.13', N'Other information', N'Equipment includes technical components of information processing facilities, UPS and batteries, generators, power alternators and converters, physical intrusion detection systems and alarms, smoke detectors, fire extinguishers, air conditioning and lifts.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 79–80.', 4),
  (N'7.14-CS', N'7.14', N'Control statement', N'Items of equipment containing storage media should be verified to ensure that any sensitive data and licensed software has been removed or securely overwritten prior to disposal or re-use.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 80–81.', 1),
  (N'7.14-PUR', N'7.14', N'Purpose', N'To prevent leakage of information from equipment to be disposed or re-used.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 80–81.', 2),
  (N'7.14-GUID-01', N'7.14', N'Guidance summary (part 1)', N'Verify whether equipment contains storage media before disposal or reuse.
Storage media containing confidential or copyrighted information should be physically destroyed, or the information should be destroyed, deleted or overwritten using techniques that make the original information non-retrievable; the standard delete function is not sufficient. Refer to 7.10 for secure media disposal and 8.10 for information deletion.
Remove labels and markings identifying the organization or indicating classification, owner, system or network before disposal, including resale or donation.
Consider removing security controls such as access controls or surveillance equipment at the end of a lease or when vacating premises, taking account of:
a) lease obligations to return the facility to its original condition;
b) reducing the risk of leaving systems containing sensitive information for the next tenant (e.g. user access lists, video or image files);
c) the ability to reuse controls at the next facility.
The source further notes that damaged equipment containing storage media may require a risk assessment to determine whether physical destruction is preferable to repair or discard.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 80–81.', 3),
  (N'7.14-OI', N'7.14', N'Other information', N'Full-disk encryption can reduce disclosure risk on disposal or redeployment when encryption is sufficiently strong and covers the entire disk (including slack space and swap files), keys are long enough to resist brute-force attacks, and keys are kept confidential (e.g. not stored on the same disk). Overwriting techniques vary by storage technology and information classification; tools should be checked for applicability. See 8.24 for cryptography guidance and ISO/IEC 27040 for storage-media sanitization methods.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 80–81.', 4),
  (N'8.1-CS', N'8.1', N'Control statement', N'Information stored on, processed by or accessible via user endpoint devices should be protected.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 81–83.', 1),
  (N'8.1-PUR', N'8.1', N'Purpose', N'To protect information against the risks introduced by using user endpoint devices.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 81–83.', 2),
  (N'8.1-GUID-01', N'8.1', N'Guidance summary (part 1)', N'General: Establish and communicate a topic-specific policy for secure configuration and handling of endpoint devices. Address information types/classification; device registration and physical protection; software installation and version/update requirements; network connections; access controls; storage encryption; malware protection; remote disabling, deletion or lockout; backups; web services; user behaviour analytics; removable media/ports; and partitioning that separates organizational information from personal information.
Consider whether highly sensitive information may be accessed but not stored locally. Where needed, disable offline downloads and local storage. Enforce requirements through configuration management or automated tools where possible.
User responsibility: Inform users of device security requirements. Advise users to log off and terminate unused sessions; protect devices from unauthorized use and unattended exposure; take care in public/open environments; and protect devices against theft. Establish a procedure for lost or stolen devices.
Personal devices: Where BYOD is allowed, consider separation of business and personal use; user acknowledgement of duties and organizational rights to remotely wipe business data; privacy/PII implications; intellectual-property arrangements; lawful access for verification/investigation; and software licensing liability.
Wireless connections: Establish procedures for secure wireless configuration, disabling vulnerable protocols, and using suitable wired or wireless connectivity in accordance with policy.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 81–83.', 3),
  (N'8.1-OI', N'8.1', N'Other information', N'Controls depend on whether devices remain within secured premises and networks or are exposed to greater physical/network threats outside the organization. Backups can fail where bandwidth is limited or devices are not connected at scheduled times. Some USB-C ports cannot be disabled because they also provide power or display functions.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 81–83.', 4),
  (N'8.2-CS', N'8.2', N'Control statement', N'The allocation and use of privileged access rights should be restricted and managed.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 83–84.', 1),
  (N'8.2-PUR', N'8.2', N'Purpose', N'To ensure only authorized users, software components and services are provided with privileged access rights.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 83–84.', 2),
  (N'8.2-GUID-01', N'8.2', N'Guidance summary (part 1)', N'Control privileged access through an authorization process aligned with the access-control policy. Consider:
a) identifying users requiring privileged rights for each system/process;
b) granting rights only as needed, event by event, to competent individuals and at the minimum level required by their roles;
c) defining approvers and retaining a record of allocated privileges;
d) defining expiry requirements;
e) making users aware when they hold or are using privileged rights;
f) applying stronger authentication or step-up/re-authentication where appropriate;
g) reviewing privileged users regularly and after organizational changes;
h) controlling generic administrator IDs and protecting their authentication information;
i) granting temporary privileges only for the approved time window (e.g. break-glass access);
j) logging privileged access;
k) assigning separate privileged identities to individuals rather than sharing identities;
l) using privileged identities for administrative tasks, not routine activities such as email or web browsing.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 83–84.', 3),
  (N'8.2-OI', N'8.2', N'Other information', N'Privileged rights enable an identity, role or process to perform activities unavailable to typical users or processes. System administrators commonly require such rights. Inappropriate use of administrator privileges can contribute significantly to system failures or breaches. The source references ISO/IEC 29146.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 83–84.', 4),
  (N'8.3-CS', N'8.3', N'Control statement', N'Access to information and other associated assets should be restricted in accordance with the established topic-specific policy on access control.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 84–86.', 1),
  (N'8.3-PUR', N'8.3', N'Purpose', N'To ensure only authorized access and to prevent unauthorized access to information and other associated assets.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 84–86.', 2),
  (N'8.3-GUID-01', N'8.3', N'Guidance summary (part 1)', N'Restrict access in line with established policies. Consider:
a) preventing unknown or anonymous identities from accessing sensitive information;
b) providing configuration mechanisms to control access in systems, applications and services;
c) controlling the data accessible to each user;
d) defining read, write, delete and execute permissions for identities/groups;
e) isolating sensitive applications, data and systems through physical or logical controls.
Consider dynamic access management for high-value sensitive information where granular/time-bound access, controlled external sharing, real-time management, protection against copying/changes/distribution, usage monitoring or change recording is needed.
Protect information throughout its life cycle. Establish rules based on use cases, including permissions based on identity, device, location or application and classification-based protection. Establish supporting operational, monitoring and reporting processes.
Dynamic access systems can require authentication/credentials/certificates, restrict access by time, encrypt information, define printing permissions, record access/use and raise alerts for detected misuse.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 84–86.', 3),
  (N'8.3-OI', N'8.3', N'Other information', N'Dynamic access management can extend protection beyond the originating organization where traditional access controls cannot be enforced. It complements rather than replaces classical access management such as ACLs. The source references ISO/IEC 29146.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 84–86.', 4),
  (N'8.4-CS', N'8.4', N'Control statement', N'Read and write access to source code, development tools and software libraries should be appropriately managed.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 86–87.', 1),
  (N'8.4-PUR', N'8.4', N'Purpose', N'To prevent the introduction of unauthorized functionality, avoid unintentional or malicious changes and maintain the confidentiality of valuable intellectual property.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 86–87.', 2),
  (N'8.4-GUID-01', N'8.4', N'Guidance summary (part 1)', N'Strictly control access to source code and related designs, specifications, verification/validation plans and development tools. Prefer centralized source-code management.
Read and write access may differ by role: read access can be broader, while write access should be limited to privileged personnel or designated owners. External/open-source repositories may have broad read access, but write access remains restricted.
Consider:
a) managing source-code and library access through established procedures;
b) granting read/write access according to business need and risk;
c) making updates and access changes under change-control procedures and after authorization;
d) routing developer access through controlled development tools rather than direct repository access;
e) securing program listings and assigning read/write access appropriately;
f) retaining audit logs of source-code access and changes.
If source code is published, consider integrity controls such as digital signatures.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 86–87.', 3),
  (N'8.4-OI', N'8.4', N'Other information', N'Poorly controlled source-code access can permit unauthorized modification or retrieval of sensitive development-environment data, including production-data copies and configuration details.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 86–87.', 4),
  (N'8.5-CS', N'8.5', N'Control statement', N'Secure authentication technologies and procedures should be implemented based on information access restrictions and the topic-specific policy on access control.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 87–88.', 1),
  (N'8.5-PUR', N'8.5', N'Purpose', N'To ensure a user or an entity is securely authenticated, when access to systems, applications and services is granted.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 87–88.', 2),
  (N'8.5-GUID-01', N'8.5', N'Guidance summary (part 1)', N'Choose authentication techniques appropriate to the identity being asserted and the classification of information accessed. Where strong authentication is required, consider certificates, smart cards, tokens or biometrics as alternatives to passwords. Use additional factors for access to critical information systems; adaptive factors may be triggered by unusual location, device or time.
Invalidate compromised biometric information and provide an alternative biometric-authentication method.
Design log-on procedures to minimize unauthorized access. Consider:
a) withholding sensitive system information until successful log-on;
b) displaying an authorized-use notice;
c) avoiding helpful error messages that reveal which credentials were correct;
d) validating log-on information after all input is provided;
e) protecting against brute-force attempts (e.g. CAPTCHA, reset or lockout after failed attempts);
f) logging successful and unsuccessful attempts;
g) raising security events for suspected breaches of log-on controls;
h) notifying users through a separate channel of the previous successful log-on and intervening failed attempts;
i) masking passwords during entry, subject to accessibility needs;
j) preventing clear-text password transmission;
k) terminating inactive sessions after a defined period, especially in high-risk locations;
l) limiting connection duration for high-risk applications where appropriate.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 87–88.', 3),
  (N'8.5-OI', N'8.5', N'Other information', N'The source references ISO/IEC 29115 for additional information on entity authentication assurance.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 87–88.', 4),
  (N'8.6-CS', N'8.6', N'Control statement', N'The use of resources should be monitored and adjusted in line with current and expected capacity requirements.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 89–90.', 1),
  (N'8.6-PUR', N'8.6', N'Purpose', N'To ensure the required capacity of information processing facilities, human resources, offices and other facilities.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 89–90.', 2),
  (N'8.6-GUID-01', N'8.6', N'Guidance summary (part 1)', N'Identify capacity requirements, taking account of business criticality. Apply system tuning and monitoring to maintain and improve availability and efficiency. Stress-test systems/services against peak requirements and establish detective controls to identify problems early.
Project future capacity using new business/system requirements and trends. Monitor key resource utilization and consider long procurement lead times, high costs and dependencies on key personnel.
Capacity can be increased through additional personnel/facilities, more processing, memory or storage, or elastic/scalable cloud resources. Demand can be reduced through obsolete-data deletion, disposal of records past retention, decommissioning, batch/schedule optimization, application/database optimization and restricting non-critical bandwidth use.
Consider a documented capacity management plan for mission-critical systems.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 89–90.', 3),
  (N'8.6-OI', N'8.6', N'Other information', N'The source references ISO/IEC TS 23167 for further information on cloud elasticity and scalability.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 89–90.', 4),
  (N'8.7-CS', N'8.7', N'Control statement', N'Protection against malware should be implemented and supported by appropriate user awareness.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 90–91.', 1),
  (N'8.7-PUR', N'8.7', N'Purpose', N'To ensure information and other associated assets are protected against malware.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 90–91.', 2),
  (N'8.7-GUID-01', N'8.7', N'Guidance summary (part 1)', N'Base protection on malware detection/repair, awareness, access controls and change management; malware software alone is generally insufficient.
Consider:
a) preventing/detecting unauthorized software, including application allowlisting;
b) blocking known or suspected malicious websites;
c) reducing exploitable vulnerabilities;
d) regularly validating system software/data and investigating unapproved files or changes;
e) protecting against malware introduced through external networks or media;
f) installing and updating detection/repair tools and scanning network/media data, email/IM attachments, downloads and accessed webpages;
g) placing/configuring tools using risk assessment and defence-in-depth, considering attacker evasion and encrypted delivery;
h) protecting against malware introduction during maintenance/emergency procedures;
i) controlling temporary/permanent disabling of malware safeguards through approved, justified and reviewed exceptions;
j) maintaining continuity, backup and recovery arrangements for malware attacks;
k) isolating environments where consequences could be catastrophic;
l) defining responsibilities, procedures, training, reporting and recovery;
m) educating users to identify and mitigate malware-bearing messages/files/programs;
n) collecting current malware information; and
o) validating warnings from qualified, reputable sources.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 90–91.', 3),
  (N'8.7-OI', N'8.7', N'Other information', N'Some systems (e.g. certain industrial control systems) may not support malware-protection software. Certain infections may require full operating-system reimaging and, in some cases, firmware reimaging.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 90–91.', 4),
  (N'8.8-CS', N'8.8', N'Control statement', N'Information about technical vulnerabilities of information systems in use should be obtained, the organization’s exposure to such vulnerabilities should be evaluated and appropriate measures should be taken.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 92–93.', 1),
  (N'8.8-PUR', N'8.8', N'Purpose', N'To prevent exploitation of technical vulnerabilities.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 92–93.', 2),
  (N'8.8-GUID-01', N'8.8', N'Guidance summary (part 1)', N'Identification: Maintain an accurate asset inventory including software vendor/name/version, deployment state and responsible personnel. Define vulnerability-management roles. Identify and maintain reliable vulnerability information sources. Require suppliers to support vulnerability reporting, handling and disclosure. Use suitable scanning tools and planned, documented, repeatable penetration tests or vulnerability assessments by competent, authorized persons. Track third-party libraries and source-code vulnerabilities. Establish capabilities to detect vulnerabilities in products/services and receive internal/external reports. Provide a public vulnerability-reporting contact and procedures; consider threat-intelligence forums, information sharing and bug-bounty programmes.
Evaluation: Analyse and verify reports, determine required response/remediation, identify associated risks and decide actions.
Treatment: Operate a software-update process for approved patches and updates. Test, document and retain original software/change records; use independent validation where required. Respond in a timely manner and define response timelines. Use change management or incident-response procedures according to urgency. Obtain updates from legitimate sources; assess and test updates before installation; prioritize high-risk systems; verify remediation effectiveness and authenticity. If updates are unavailable or cannot be installed, consider vendor workarounds, disabling vulnerable services, additional access controls, traffic filtering/virtual patching, increased monitoring and awareness.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 92–93.', 3),
  (N'8.8-OI', N'8.8', N'Other information', N'The source cautions that vulnerability testing can itself compromise system security. The control cross-refers to asset management, supplier requirements, secure coding, change management, incident response and network security controls.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 92–93.', 4),
  (N'8.9-CS', N'8.9', N'Control statement', N'Configurations, including security configurations, of hardware, software, services and networks should be established, documented, implemented, monitored and reviewed.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 95–96.', 1),
  (N'8.9-PUR', N'8.9', N'Purpose', N'To ensure hardware, software, services and networks function correctly with required security settings, and configuration is not altered by unauthorized or incorrect changes.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 95–96.', 2),
  (N'8.9-GUID-01', N'8.9', N'Guidance summary (part 1)', N'General: Define and implement processes and tools to enforce configurations for hardware, software, services (including cloud services) and networks, covering newly installed and operational systems throughout their life cycle. Establish roles, responsibilities and procedures for configuration changes.
Standard templates: Define secure configuration templates using publicly available guidance; determine the protection level needed; align with information security policies, standards and requirements; and assess feasibility in the organization’s context. Review templates periodically and update for new threats, vulnerabilities and technology versions. Consider minimizing privileged identities; disabling unnecessary, unused or insecure identities, functions and services; restricting powerful utilities and host parameters; synchronizing clocks; changing vendor default authentication information immediately after installation; applying inactivity time-outs; and verifying licence requirements.
Managing configurations: Record established configurations and maintain securely stored logs of configuration changes. Follow change management for configuration changes. Records can include asset owner/contact, last configuration-change date, template version and relationships to other asset configurations.
Monitoring configurations: Use system-management tools to monitor configurations and regularly review settings, password strengths and activities. Compare actual configurations with target templates and address deviations through automatic enforcement or manual analysis and corrective action.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 95–96.', 3),
  (N'8.9-OI', N'8.9', N'Other information', N'System hardening is a typical part of configuration management. Configuration management can be integrated with asset management and tooling. Automation (e.g. infrastructure as code) is usually more effective. Configuration templates and targets can be confidential and should be protected.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 95–96.', 4),
  (N'8.10-CS', N'8.10', N'Control statement', N'Information stored in information systems, devices or in any other storage media should be deleted when no longer required.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 97–98.', 1),
  (N'8.10-PUR', N'8.10', N'Purpose', N'To prevent unnecessary exposure of sensitive information and to comply with legal, statutory, regulatory and contractual requirements for information deletion.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 97–98.', 2),
  (N'8.10-GUID-01', N'8.10', N'Guidance summary (part 1)', N'General: Do not retain sensitive information longer than required. Select deletion methods (e.g. electronic overwriting or cryptographic erasure) according to business requirements and applicable laws; record deletion results as evidence; and obtain deletion evidence from service suppliers. Consider contractual deletion requirements where third parties store organizational information.
Deletion methods: In line with data-retention policy and applicable law, delete sensitive information when no longer required. Consider automated secure destruction after defined periods or subject-access requests; deletion of obsolete versions, copies and temporary files; approved secure deletion software; approved certified disposal providers; and media-appropriate disposal methods such as degaussing. For cloud services, verify and use acceptable provider deletion methods or request deletion, automating processes where available and applicable. Logs can evidence deletion. Remove auxiliary storage and memory before equipment is returned to vendors where needed. Select methods for devices such as smartphones according to information classification; apply physical destruction measures in control 7.14 where appropriate.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 97–98.', 3),
  (N'8.10-OI', N'8.10', N'Other information', N'An official record of information deletion can assist investigation of possible information leakage. The source refers to ISO/IEC 27017 for cloud user-data deletion and ISO/IEC 27555 for PII deletion.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 97–98.', 4),
  (N'8.11-CS', N'8.11', N'Control statement', N'Data masking should be used in accordance with the organization’s topic-specific policy on access control and other related topic-specific policies, and business requirements, taking applicable legislation into consideration.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 98–99.', 1),
  (N'8.11-PUR', N'8.11', N'Purpose', N'To limit the exposure of sensitive data including PII, and to comply with legal, statutory, regulatory and contractual requirements.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 98–99.', 2),
  (N'8.11-GUID-01', N'8.11', N'Guidance summary (part 1)', N'Where sensitive data such as PII requires protection, consider data masking, pseudonymization or anonymization. Verify that pseudonymization/anonymization is adequate and consider indirect identification through other data. Techniques include encryption, nulling/deleting characters, varying numbers and dates, substitution and hashing.
When implementing masking, consider minimum necessary data access; obfuscation of selected records or fields; whether data subjects should be able to require that users cannot see that data is obfuscated; and legal or regulatory masking requirements. For masking, pseudonymization and anonymization, consider strength appropriate to use, access controls, usage agreements/restrictions, prohibiting re-identification by collating with other information, and tracking provision and receipt of processed data.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 98–99.', 3),
  (N'8.11-OI', N'8.11', N'Other information', N'Anonymization irreversibly alters PII so the individual cannot be identified directly or indirectly. Pseudonymization replaces identifiers with an alias; the additional information/algorithm enabling identification should be kept separate and protected. Masking can be static, dynamic or on-the-fly. Hashing for PII anonymization should be combined with a salt to prevent enumeration attacks. Avoid or appropriately anonymize PII in resource identifiers. The source references ISO/IEC 27018 and ISO/IEC 20889.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 98–99.', 4),
  (N'8.12-CS', N'8.12', N'Control statement', N'Data leakage prevention measures should be applied to systems, networks and any other devices that process, store or transmit sensitive information.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 100–101.', 1),
  (N'8.12-PUR', N'8.12', N'Purpose', N'To detect and prevent the unauthorized disclosure and extraction of information by individuals or systems.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 100–101.', 2),
  (N'8.12-GUID-01', N'8.12', N'Guidance summary (part 1)', N'Identify and classify information requiring protection; monitor leakage channels such as email, file transfers, mobile devices and portable storage; and take preventive action. DLP tools should identify and monitor sensitive information at risk, detect disclosure (including uploads to untrusted cloud services or email transmission), and block actions or transmissions that expose sensitive information.
Determine whether users’ copying, pasting or uploading to external services/devices/media should be restricted and implement DLP or suitable configurations where required. Where export is necessary, the data owner should be able to approve it and users should be accountable. Address screenshots/photographs through terms of use, training and auditing. Protect sensitive information in backups through encryption, access control and physical protection. Consider leakage risks involving adversary intelligence activity, as described by the source.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 100–101.', 3),
  (N'8.12-OI', N'8.12', N'Other information', N'DLP tools identify data, monitor use and movement, and alert or block leakage. DLP monitoring can raise legal concerns involving privacy, data protection, employment, interception and telecommunications laws; these should be considered before deployment. DLP can be supported by access-control and secure-document-management policies (5.12 and 5.15).', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 100–101.', 4),
  (N'8.13-CS', N'8.13', N'Control statement', N'Backup copies of information, software and systems should be maintained and regularly tested in accordance with the agreed topic-specific policy on backup.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 101–102.', 1),
  (N'8.13-PUR', N'8.13', N'Purpose', N'To enable recovery from loss of data or systems.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 101–102.', 2),
  (N'8.13-GUID-01', N'8.13', N'Guidance summary (part 1)', N'Establish a backup policy addressing retention and information security requirements. Provide adequate facilities and implement plans for backing up information, software and systems. Backup plans should include accurate records and documented restoration procedures; extent and frequency based on business requirements, RPO, information security and criticality; secure remote storage sufficiently distant from the main site; physical/environmental protection; regular media and restoration testing on a test system rather than overwriting original media; risk-based encryption; and detection of inadvertent data loss before backup.
Monitor backup execution and address scheduled-backup failures. Regularly test backup and restoration against incident-response and business-continuity objectives and required restoration times. For critical systems, cover all information, applications and data needed to recover the complete system. For cloud services, take backup copies and determine how provider backup services fulfil requirements. Determine retention periods for essential business information and consider deletion of expired backup information in accordance with law.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 101–102.', 3),
  (N'8.13-OI', N'8.13', N'Other information', N'The source refers to ISO/IEC 27040 for storage security and retention considerations.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 101–102.', 4),
  (N'8.14-CS', N'8.14', N'Control statement', N'Information processing facilities should be implemented with redundancy sufficient to meet availability requirements.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 102–103.', 1),
  (N'8.14-PUR', N'8.14', N'Purpose', N'To ensure the continuous operation of information processing facilities.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 102–103.', 2),
  (N'8.14-GUID-01', N'8.14', N'Guidance summary (part 1)', N'Identify availability requirements for business services and information systems and design architecture with appropriate redundancy. Redundancy can duplicate facilities partly or entirely. Plan activation procedures and determine whether redundant components are always active or activated automatically/manually during emergencies. Redundant components should provide the same security level as primary components. Establish mechanisms to alert the organization to facility failures, execute planned procedures and maintain availability during repair/replacement.
Consider multiple suppliers for network and critical facilities; redundant networks; geographically separate data centres with mirrored systems; redundant power supplies/sources; parallel software instances with automatic load balancing; and duplicated system/network components. Where applicable, test redundant systems (preferably in production mode) to verify failover.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 102–103.', 3),
  (N'8.14-OI', N'8.14', N'Other information', N'Redundancy is closely related to ICT readiness for business continuity (5.30). Redundancy can introduce integrity and confidentiality risks that should be considered. Facility redundancy does not usually address application unavailability caused by application faults. The source also discusses multi-location cloud redundancy and refers to ISO/IEC TS 23167.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 102–103.', 4),
  (N'8.15-CS', N'8.15', N'Control statement', N'Logs that record activities, exceptions, faults and other relevant events should be produced, stored, protected and analysed.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 103–106.', 1),
  (N'8.15-PUR', N'8.15', N'Purpose', N'To record events, generate evidence, ensure the integrity of log information, prevent against unauthorized access, identify information security events that can lead to an information security incident and to support investigations.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 103–106.', 2),
  (N'8.15-GUID-01', N'8.15', N'Guidance summary (part 1)', N'General: Define and document logging purposes, data collected and log-specific protection/handling requirements in a topic-specific logging policy. Event logs should include applicable user IDs, system activities, event dates/times/details, device/system identity and location, network addresses and protocols. Consider logging successful/rejected system and resource access; configuration changes; privilege and utility use; file access and deletion of important files; access-control alarms; activation/deactivation of security systems; identity creation/modification/deletion; and user transactions in applications. Synchronize system time sources (8.17) to correlate logs.
Protection: Prevent users, including privileged users, from deleting or deactivating logs of their own activities. Protect against unauthorized log changes and logging failures, including changed message types, editing/deletion and missed/overwritten events. Consider cryptographic hashing, append-only/read-only files and public transparency files. Archive logs where retention or evidence requirements apply. De-identify logs before sending to vendors where possible; protect privacy because logs can contain sensitive data and PII.
Analysis: Analyse and interpret events for unusual activity and indicators of compromise. Consider analyst skills, procedures, event attributes, rule-based exceptions (e.g. SIEM/firewall/IDS), known versus anomalous behaviour (UEBA), trend/pattern analysis and threat intelligence. Support analysis with monitoring activities, including protected-resource access reviews, DNS-log checks, service-provider usage reports, physical access logs and log correlation. Investigate suspected and actual incidents.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 103–106.', 3),
  (N'8.15-OI', N'8.15', N'Other information', N'Event logging supports automated monitoring systems (8.16). SIEM or equivalent services can store, correlate, normalize and analyse logs and generate alerts; they require careful configuration, log-source selection, rule tuning/testing and use-case development. Cloud log-management responsibilities can be shared between provider and customer. Privacy protection applies (5.34).', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 103–106.', 4),
  (N'8.16-CS', N'8.16', N'Control statement', N'Networks, systems and applications should be monitored for anomalous behaviour and appropriate actions taken to evaluate potential information security incidents.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 106–108.', 1),
  (N'8.16-PUR', N'8.16', N'Purpose', N'To detect anomalous behaviour and potential information security incidents.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 106–108.', 2),
  (N'8.16-GUID-01', N'8.16', N'Guidance summary (part 1)', N'Determine monitoring scope and level according to business and information security requirements and applicable laws. Retain monitoring records for defined periods. Consider monitoring network/system/application traffic; access to systems and critical resources; critical/admin configuration files; security-tool logs; system/network event logs; execution of authorized, untampered code; and resource use/performance.
Establish a normal-behaviour baseline using normal and peak utilization, usual access times, locations and frequency by user/group. Configure monitoring to detect anomalies such as unplanned process termination; malware-related activity or malicious IP/domain traffic; known attack characteristics; unusual system behaviour; bottlenecks/overloads; unauthorized access or scanning; protected-resource access attempts; and unusual user/system behaviour.
Use continuous monitoring, in real time or periodic intervals according to need and capability. Tools should handle large data volumes, adapt to changing threats, support real-time notification and recognize signatures and behaviour patterns. Configure automated alerts using predefined thresholds and tune against the baseline to reduce false positives. Assign trained personnel to respond; maintain redundant alert-receipt and response arrangements. Communicate abnormal events to relevant parties and establish timely response procedures, including false-positive identification and tuning.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 106–108.', 3),
  (N'8.16-OI', N'8.16', N'Other information', N'Monitoring can be enhanced through threat intelligence, machine learning/AI, blocklists/allowlists, technical security assessments, performance-monitoring systems and log correlation. Specialist tools such as IDS can monitor against baselines. Monitoring anomalous communications can help identify botnets.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 106–108.', 4),
  (N'8.17-CS', N'8.17', N'Control statement', N'The clocks of information processing systems used by the organization should be synchronized to approved time sources.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 108.', 1),
  (N'8.17-PUR', N'8.17', N'Purpose', N'To enable the correlation and analysis of security-related events and other recorded data, and to support investigations into information security incidents.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 108.', 2),
  (N'8.17-GUID-01', N'8.17', N'Guidance summary (part 1)', N'Document and implement internal and external requirements for time representation, reliable synchronization and accuracy, including legal, statutory, regulatory, contractual, standards and internal monitoring needs. Define a standard reference time for the organization and consider all systems, including building management and entry/exit systems that can support investigations.
Use a clock linked to a national atomic-clock radio broadcast or GPS as the reference for logging systems, providing a consistent and trusted date/time source. Use NTP or PTP to synchronize networked systems. Consider two external time sources to improve reliability and manage variance. Where multiple cloud services or cloud and on-premises services are used, monitor each service clock and record differences to mitigate discrepancy risks.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 108.', 3),
  (N'8.17-OI', N'8.17', N'Other information', N'Correct computer-clock settings are important to event-log accuracy. Inaccurate audit logs can hinder investigations, weaken evidence in legal or disciplinary cases and damage its credibility.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 108.', 4),
  (N'8.18-CS', N'8.18', N'Control statement', N'The use of utility programs that can be capable of overriding system and application controls should be restricted and tightly controlled.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 109.', 1),
  (N'8.18-PUR', N'8.18', N'Purpose', N'To ensure the use of utility programs does not harm system and application controls for information security.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 109.', 2),
  (N'8.18-GUID-01', N'8.18', N'Guidance summary (part 1)', N'Consider limiting utility-program use to the minimum practical number of trusted, authorized users; applying identification, authentication and authorization, including unique identification of the user; defining and documenting authorization levels; authorizing ad hoc use; preventing availability to users with application access where segregation of duties is required; removing or disabling unnecessary utilities; logically segregating utilities from application software and, where practical, separating their network communications from application traffic; limiting availability (e.g. to the duration of an authorized change); and logging all use.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 109.', 3),
  (N'8.18-OI', N'8.18', N'Other information', N'Examples of utility programs capable of overriding system/application controls include diagnostics, patching, antivirus, disk defragmenters, debuggers, backup and network tools.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 109.', 4),
  (N'8.19-CS', N'8.19', N'Control statement', N'Procedures and measures should be implemented to securely manage software installation on operational systems.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 110–111.', 1),
  (N'8.19-PUR', N'8.19', N'Purpose', N'To ensure the integrity of operational systems and prevent exploitation of technical vulnerabilities.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 110–111.', 2),
  (N'8.19-GUID-01', N'8.19', N'Guidance summary (part 1)', N'Software updates on operational systems should be performed only by trained administrators with appropriate management authorization. Install only approved executable code; exclude development code and compilers. Install/update only after extensive and successful testing; update corresponding source libraries; use configuration control for operational software and system documentation; define rollback strategies before implementation; maintain audit logs of updates; and archive old software versions with necessary information, parameters, procedures, configuration details and supporting software for contingency and archived-data access.
Assess business needs and release security when deciding upgrades. Apply patches where they reduce vulnerabilities. Monitor and control externally supplied software/packages to prevent unauthorized changes. Keep vendor software at a supplier-supported level and consider risks of unsupported software; maintain open-source software at an appropriate current release and consider risks of unmaintained code.
Where suppliers install/update software, grant physical/logical access only when necessary and authorized, and monitor supplier activities (5.22). Define and enforce rules for software users may install, applying least privilege and role-based permissions. Identify permitted installations (e.g. updates and security patches) and prohibited installations (e.g. personal-use software or software of unknown/suspect provenance).', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 110–111.', 3),
  (N'8.19-OI', N'8.19', N'Other information', N'The source states: No other information.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 110–111.', 4),
  (N'8.20-CS', N'8.20', N'Control statement', N'Networks and network devices should be secured, managed and controlled to protect information in systems and applications.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 111–112.', 1),
  (N'8.20-PUR', N'8.20', N'Purpose', N'To protect information in networks and its supporting information processing facilities from compromise via the network.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 111–112.', 2),
  (N'8.20-GUID-01', N'8.20', N'Guidance summary (part 1)', N'Implement controls to secure network information and protect connected services from unauthorized access. Consider: information types/classification supported by the network; responsibilities and procedures for network equipment/device management; current network diagrams and device configuration files; separation of network and ICT system operational responsibilities where appropriate; confidentiality and integrity controls for data over public, third-party and wireless networks, and availability controls where needed; logging and monitoring; coordination of network management; network-system authentication; connection restriction/filtering (e.g. firewalls); detection, restriction and authentication of equipment connections; network-device hardening; segregation of network-administration channels; temporary isolation of critical subnetworks under attack; and disabling vulnerable protocols.
Apply appropriate security controls to virtualized networks, including SDN and SD-WAN. Logical separation over physical networks can support distributed systems and applications.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 111–112.', 3),
  (N'8.20-OI', N'8.20', N'Other information', N'The source refers to the ISO/IEC 27033 series for network security and ISO/IEC TS 23167 for virtualized networks.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 111–112.', 4),
  (N'8.21-CS', N'8.21', N'Control statement', N'Security mechanisms, service levels and service requirements of network services should be identified, implemented and monitored.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 112–113.', 1),
  (N'8.21-PUR', N'8.21', N'Purpose', N'To ensure security in the use of network services.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 112–113.', 2),
  (N'8.21-GUID-01', N'8.21', N'Guidance summary (part 1)', N'Identify and implement security measures for particular network services, including security features, service levels and requirements, whether provided internally or externally. Ensure providers implement the measures. Determine and regularly monitor providers'' ability to manage services securely; agree audit rights; and consider third-party attestations.
Formulate and implement rules covering permitted networks/services; authentication requirements; authorization procedures; network-management and technology controls protecting connections/services; access methods (e.g. VPN or wireless); user time, location and other access attributes; and monitoring of service use.
Consider service security features including authentication, encryption and connection controls; technical parameters for secure connections; caching parameters that balance performance, availability and confidentiality; and procedures to restrict access to services or applications where necessary.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 112–113.', 3),
  (N'8.21-OI', N'8.21', N'Other information', N'Network services range from simple unmanaged bandwidth to complex value-added services, including connectivity, private networks and managed security solutions such as firewalls and intrusion detection systems. The source refers to ISO/IEC 29146 for an access-management framework.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 112–113.', 4),
  (N'8.22-CS', N'8.22', N'Control statement', N'Groups of information services, users and information systems should be segregated in the organization’s networks.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 113–114.', 1),
  (N'8.22-PUR', N'8.22', N'Purpose', N'To split the network in security boundaries and to control traffic between them based on business needs.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 113–114.', 2),
  (N'8.22-GUID-01', N'8.22', N'Guidance summary (part 1)', N'Consider dividing large networks into separate domains and separating them from the public internet. Domains can be based on trust, criticality and sensitivity (e.g. public access, desktop, server, low-risk and high-risk domains), organizational units, or a combination. Segregation can use physically separate or logically distinct networks.
Define each domain perimeter. Control permitted inter-domain access at the perimeter through gateways such as firewalls or filtering routers. Base domain and gateway criteria on security requirements, access requirements, information value/classification, access-control policy, and the cost/performance impact of gateway technology.
Treat wireless networks specially because their perimeter is poorly defined. Consider radio-coverage adjustment. In sensitive environments, treat wireless access as external and segregate it from internal networks until it passes through a controlled gateway. Segregate guest wireless from personnel wireless where personnel use controlled compliant endpoints; guest Wi-Fi should have at least the same restrictions as personnel Wi-Fi to discourage staff use of guest access.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 113–114.', 3),
  (N'8.22-OI', N'8.22', N'Other information', N'Network extensions beyond organizational boundaries for partnerships and information/facility sharing can increase unauthorized-access risk, particularly for sensitive or critical systems.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 113–114.', 4),
  (N'8.23-CS', N'8.23', N'Control statement', N'Access to external websites should be managed to reduce exposure to malicious content.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 114–115.', 1),
  (N'8.23-PUR', N'8.23', N'Purpose', N'To protect systems from being compromised by malware and to prevent access to unauthorized web resources.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 114–115.', 2),
  (N'8.23-GUID-01', N'8.23', N'Guidance summary (part 1)', N'Reduce risks from personnel accessing illegal websites or sites known to contain viruses or phishing material. Blocking website IP addresses or domains is one technique; browsers and anti-malware technologies may provide this automatically or through configuration.
Identify website types that personnel may or may not access. Consider blocking websites with upload functions unless business-justified; known/suspected malicious or phishing sites; command-and-control servers; malicious sites identified through threat intelligence (5.7); and sites sharing illegal content.
Before deployment, establish and maintain rules for safe and appropriate online-resource use, including restrictions on undesirable/inappropriate websites and web applications. Train personnel on secure and appropriate web use, organizational rules, how to report concerns, exception processes for legitimate business access, and not overriding browser warnings that a website is insecure but permits proceeding.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 114–115.', 3),
  (N'8.23-OI', N'8.23', N'Other information', N'Web filtering techniques can include signatures, heuristics, allowlists, blocklists and bespoke configurations to help prevent malicious software and activity from attacking organizational networks and systems.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 114–115.', 4),
  (N'8.24-CS', N'8.24', N'Control statement', N'Rules for the effective use of cryptography, including cryptographic key management, should be defined and implemented.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 115–117.', 1),
  (N'8.24-PUR', N'8.24', N'Purpose', N'To ensure proper and effective use of cryptography to protect the confidentiality, authenticity or integrity of information according to business and information security requirements, and taking into consideration legal, statutory, regulatory and contractual requirements related to cryptography.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 115–117.', 2),
  (N'8.24-GUID-01', N'8.24', N'Guidance summary (part 1)', N'General: Establish an organizational topic-specific cryptography policy to maximize benefits, minimize risks and avoid inappropriate use. Identify required protection levels and information classification to determine algorithm type, strength and quality. Address cryptographic protection for mobile endpoints/storage media and data transmitted to them; key-management methods for generation, protection and recovery of encrypted information when keys are lost, compromised or damaged; roles/responsibilities for cryptography and key management; approved standards, algorithms, cipher strength, solutions and practices; and effects of encryption on content-inspection controls such as malware detection and filtering. Consider national regulations/restrictions and cross-border flows of encrypted information. Contracts/SLAs with external cryptographic service providers should address liability, service reliability and response times.
Key management: Establish secure processes for generating, storing, archiving, retrieving, distributing, retiring and destroying keys. A key-management system should use agreed standards, procedures and secure methods for key generation; issuing/obtaining public-key certificates; distribution and activation; storage and authorized access; key changes/updates; compromised-key handling; revocation/deactivation (including when users leave, with keys also archived); recovery of lost/corrupted keys; backup/archiving; destruction; logging/auditing; activation/deactivation dates; and legal requests for access.
Protect all keys against modification and loss. Protect secret/private keys against unauthorized use and disclosure, and physically protect equipment used to generate, store and archive keys. Consider public-key authenticity as well as integrity.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 115–117.', 3),
  (N'8.24-OI', N'8.24', N'Other information', N'Public-key authenticity is usually addressed through certificate authorities and public-key certificates, though manual processes can be used for small numbers of keys. Cryptography can support confidentiality (encryption), integrity/authenticity (digital signatures, message authentication codes and file-integrity algorithms), non-repudiation, and authentication. The source refers to the ISO/IEC 11770 series for key management.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 115–117.', 4),
  (N'8.25-CS', N'8.25', N'Control statement', N'Rules for the secure development of software and systems should be established and applied.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 117–118.', 1),
  (N'8.25-PUR', N'8.25', N'Purpose', N'To ensure information security is designed and implemented within the secure development life cycle of software and systems.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 117–118.', 2),
  (N'8.25-GUID-01', N'8.25', N'Guidance summary (part 1)', N'Secure development is required to build a secure service, architecture, software and system. Consider: separation of development, test and production environments (8.31); security in the development methodology and secure coding guidance for each programming language (8.28, 8.27); security requirements in specification and design and project security checkpoints (5.8); system and security testing including regression testing, code scanning and penetration testing (8.29); secure source-code and configuration repositories (8.4, 8.9); version control security (8.32); application security knowledge and training; developers’ capability to prevent, find and fix vulnerabilities; and licensing requirements and alternatives (5.32). For outsourced development, obtain assurance that the supplier complies with the organization’s secure-development rules (8.30).', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 117–118.', 3),
  (N'8.25-OI', N'8.25', N'Other information', N'Development can also occur within office applications, scripting, browsers and databases.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 117–118.', 4),
  (N'8.26-CS', N'8.26', N'Control statement', N'Information security requirements should be identified, specified and approved when developing or acquiring applications.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 118–119.', 1),
  (N'8.26-PUR', N'8.26', N'Purpose', N'To ensure all information security requirements are identified and addressed when developing or acquiring applications.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 118–119.', 2),
  (N'8.26-GUID-01', N'8.26', N'Guidance summary (part 1)', N'General requirements are usually determined through risk assessment and developed with information security specialist support. As applicable, cover: identity trust and authentication; information type and classification; segregation and levels of access to data/functions; resilience against malicious attacks and unintentional disruption (including buffer overflow and SQL injection); legal, statutory and regulatory requirements in relevant jurisdictions; privacy; protection of confidential information; protection of data in processing, transit and at rest; encrypted communications; input integrity checks and validation; automated controls such as approval limits and dual approvals; output access and authorization; restrictions on free-text fields; business-process requirements such as transaction logging, monitoring and non-repudiation; interfaces to logging, monitoring and data-leakage systems; and error-message handling. For transactional services, additionally consider mutual identity trust, integrity of exchanged information and detection mechanisms, authorization of key transactional documents, confidentiality/integrity/proof of dispatch and receipt/non-repudiation, transaction confidentiality duration, and insurance/contractual requirements. For electronic ordering and payment, consider order confidentiality and integrity, verification of customer payment information, prevention of loss or duplication, storage of transaction details outside publicly accessible environments, and end-to-end security of trusted-authority certificate/signature management. Cryptography may address several requirements, subject to legal requirements (8.24; 5.31–5.36).', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 118–119.', 3),
  (N'8.26-OI', N'8.26', N'Other information', N'Network-accessible applications face threats including fraud, contract disputes, public disclosure, incomplete transmission, misrouting, unauthorized alteration, duplication and replay. Detailed risk assessment and careful control selection are indispensable; controls often include cryptographic authentication and secure data transfer. Further information is in ISO/IEC 27034.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 118–119.', 4),
  (N'8.27-CS', N'8.27', N'Control statement', N'Principles for engineering secure systems should be established, documented, maintained and applied to any information system development activities.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 120–121.', 1),
  (N'8.27-PUR', N'8.27', N'Purpose', N'To ensure information systems are securely designed, implemented and operated within the development life cycle.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 120–121.', 2),
  (N'8.27-GUID-01', N'8.27', N'Guidance summary (part 1)', N'Establish, document and apply security engineering principles across business, data, application and technology architecture layers. Analyse new technology for security risks and review designs against known attack patterns. Principles should address authentication, secure session control, data validation and sanitisation; the full set of controls needed against identified threats; preventive, detective and response capabilities; controls required by business processes; where/how controls are applied and integrated; and how manual and automated controls operate together. Account for security architecture, technical infrastructure (e.g. PKI, IAM, DLP and dynamic access management), organizational capability to support technology, cost/time/complexity and current good practice. Apply security by design, defence in depth, secure defaults/default deny, fail securely, distrust external input, security in deployment, assume breach, least privilege, usability/manageability and least functionality. Conduct security-oriented design reviews; document and formally acknowledge controls that do not fully meet requirements; and harden systems. Consider zero-trust principles: assume breach; never trust and always verify; encrypt requests end-to-end; verify every request regardless of network origin; apply least privilege and dynamic access using contextual identity, authentication, endpoint and classification data; and always authenticate requesters and validate authorization. Apply principles to outsourced development through binding agreements and supplier alignment. Regularly review principles and procedures for effectiveness and currency.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 120–121.', 3),
  (N'8.27-OI', N'8.27', N'Other information', N'Engineering techniques can include fault tolerance/resilience, segregation through virtualization or containerization, and tamper resistance. Virtualization can limit compromise to an affected instance. Tamper-resistance techniques can record attempts and may prevent data extraction, including through destruction of device memory.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 120–121.', 4),
  (N'8.28-CS', N'8.28', N'Control statement', N'Secure coding principles should be applied to software development.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 122–124.', 1),
  (N'8.28-PUR', N'8.28', N'Purpose', N'To ensure software is written securely thereby reducing the number of potential information security vulnerabilities in the software.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 122–124.', 2),
  (N'8.28-GUID-01', N'8.28', N'Guidance summary (part 1)', N'Establish organization-wide governance and processes for secure coding, including a minimum secure baseline and third-party/open-source components. Monitor real-world threats and current vulnerability advice for continual improvement. Before coding, define approved principles for internal and outsourced development; consider historical coding defects; configure development tools to support secure code; follow tool/runtime provider guidance; maintain updated tools; qualify developers; apply secure design, architecture and threat modelling; establish coding standards; and use controlled development environments. During coding, apply language-specific practices, pair programming/refactoring/peer review/security iterations/test-driven development where appropriate, structured programming, code documentation and defect removal; prohibit insecure techniques such as hard-coded passwords, unapproved code samples and unauthenticated web services. Test during and after development (8.29), including SAST. Before operational release, evaluate attack surface and least privilege and document mitigation of common programming errors. After release, securely package/deploy updates, handle reported vulnerabilities (8.8), log errors/suspected attacks and review logs, and protect source code from unauthorized access/tampering using configuration and version-control tools. Manage external libraries through inventory/version tracking and updates; vet and authorize components; consider licence, security and history; use reputable, maintainable and traceable sources; and ensure long-term availability of development resources and artefacts. Before modifying packages, consider compromise of built-in controls, vendor consent/updates, future maintenance responsibility and compatibility.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 122–124.', 3),
  (N'8.28-OI', N'8.28', N'Other information', N'Security-relevant code should be invoked when necessary and be tamper-resistant. Interpreted code should run in a server environment inaccessible to users/processes that use it, with protected data stores; privileged access should use strong controls such as just-in-time administration and strong authentication. Prevent web-server directory browsing where relevant. Design on the assumption that code is subject to attack; critical applications can validate algorithm outputs against safe bounds. Poor design/coding can introduce database injection and cross-site scripting vulnerabilities. ISO/IEC 15408 provides further information on ICT security evaluation.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 122–124.', 4),
  (N'8.29-CS', N'8.29', N'Control statement', N'Security testing processes should be defined and implemented in the development life cycle.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 124–125.', 1),
  (N'8.29-PUR', N'8.29', N'Purpose', N'To validate if information security requirements are met when applications or code are deployed to the production environment.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 124–125.', 2),
  (N'8.29-GUID-01', N'8.29', N'Guidance summary (part 1)', N'Thoroughly test and verify new systems, upgrades and versions during development; make security testing integral to system/component testing. Test against functional and non-functional requirements, including security functions (authentication, access restriction and cryptography), secure coding (8.28) and secure configurations (including operating systems, firewalls and security components). Base test plans on criteria and proportion the extent of testing to system importance, nature and potential change impact. Plans should include schedules and test activities, inputs/expected outputs under varied conditions, evaluation criteria and decisions on further action. Automated code-analysis and vulnerability-scanning tools may be used; verify remediation of security defects. For in-house development, the development team initially tests, followed by independent acceptance testing (5.8). Consider code review including unexpected inputs/conditions, vulnerability scanning and penetration testing. For outsourced development and purchased components, follow acquisition processes, address security requirements in supplier contracts (5.20), and evaluate products/services before acquisition. Test in an environment that closely matches production (8.31).', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 124–125.', 3),
  (N'8.29-OI', N'8.29', N'Other information', N'Multiple virtual test environments can support different testing types, such as functional and performance testing. Consider testing and monitoring the environments, tools, technologies and monitoring systems themselves; use judgement based on system and data sensitivity to determine useful levels of meta-testing.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 124–125.', 4),
  (N'8.30-CS', N'8.30', N'Control statement', N'The organization should direct, monitor and review the activities related to outsourced system development.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 126.', 1),
  (N'8.30-PUR', N'8.30', N'Purpose', N'To ensure information security measures required by the organization are implemented in outsourced system development.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 126.', 2),
  (N'8.30-GUID-01', N'8.30', N'Guidance summary (part 1)', N'Communicate and agree requirements and expectations with outsourced developers, and continually monitor and review delivery against them across the external supply chain. Consider licensing, code ownership and intellectual property rights (5.32); contractual requirements for secure design, coding and testing (8.25–8.29); providing the threat model; acceptance testing for deliverable quality and accuracy (8.29); evidence of minimum acceptable security and privacy capabilities (e.g. assurance reports); evidence of testing for malicious content and known vulnerabilities; source-code escrow arrangements; contractual audit rights over development processes and controls; security requirements for development environments (8.31); and applicable legislation, including personal-data protection.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 126.', 3),
  (N'8.30-OI', N'8.30', N'Other information', N'Further information on supplier relationships is in the ISO/IEC 27036 series.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 126.', 4),
  (N'8.31-CS', N'8.31', N'Control statement', N'Development, testing and production environments should be separated and secured.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 127–128.', 1),
  (N'8.31-PUR', N'8.31', N'Purpose', N'To protect the production environment and data from compromise by development and test activities.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 127–128.', 2),
  (N'8.31-GUID-01', N'8.31', N'Guidance summary (part 1)', N'Identify and implement the separation needed to prevent production problems. Consider: separate development and production systems/domains; documented rules and authorization for deployment from development to production; testing changes in test/staging before production (8.29); prohibiting production testing except defined and approved circumstances; restricting development tools/utilities from production when not required; clear environment labels; and not copying sensitive information into development/test unless equivalent controls exist. Protect development/test environments through patching and updating tools, secure configurations, access control, monitoring changes to environments and stored code, secure monitoring, and backups. A single person should not be able to change both development and production without prior review and approval, achieved through segregation of access or monitored rules. In exceptional cases, use additional measures such as detailed logging and real-time monitoring to detect and act on unauthorized changes.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 127–128.', 3),
  (N'8.31-OI', N'8.31', N'Other information', N'Developer/tester production access can cause unauthorized changes, failures, untested code execution, disclosure and integrity/availability issues. Separation supports stable testing and limits inappropriate production access. Deliberately controlled exceptions can include testing in development, staged live-user rollouts or dual production environments with only one live at a time. Processes for using production data in development/test are necessary (8.33). The guidance can also be considered for training environments.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 127–128.', 4),
  (N'8.32-CS', N'8.32', N'Control statement', N'Changes to information processing facilities and information systems should be subject to change management procedures.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 128–129.', 1),
  (N'8.32-PUR', N'8.32', N'Purpose', N'To preserve information security when executing changes.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 128–129.', 2),
  (N'8.32-GUID-01', N'8.32', N'Guidance summary (part 1)', N'New systems and major changes should follow agreed rules and a formal process covering documentation, specification, testing, quality control and managed implementation. Establish management responsibilities and procedures to control changes. Document and enforce procedures to preserve confidentiality, integrity and availability throughout the system development life cycle, from early design through maintenance. Where practicable, integrate ICT infrastructure and software change control. Procedures should include: planning and assessing potential impact and dependencies; authorization; communication to relevant interested parties; testing and test acceptance (8.29); implementation and deployment plans; emergency/contingency and fallback arrangements; change records covering the above; updates to operating documentation and user procedures (5.37); and updates to ICT continuity plans and response/recovery procedures (5.30).', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 128–129.', 3),
  (N'8.32-OI', N'8.32', N'Other information', N'Inadequate change control is a common cause of system/security failures. Production changes, particularly software transfer from development to operations, can affect application integrity and availability. Changes to software can affect production and vice versa. Good practice includes testing ICT components in an environment segregated from development and production (8.31), including patches, service packs and updates. Production includes operating systems, databases and middleware; the control applies to application and infrastructure changes.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 128–129.', 4),
  (N'8.33-CS', N'8.33', N'Control statement', N'Test information should be appropriately selected, protected and managed.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 129–130.', 1),
  (N'8.33-PUR', N'8.33', N'Purpose', N'To ensure relevance of testing and protection of operational information used for testing.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 129–130.', 2),
  (N'8.33-GUID-01', N'8.33', N'Guidance summary (part 1)', N'Select test information to ensure reliable test results and confidentiality of relevant operational information. Sensitive information, including personally identifiable information, should not be copied into development and testing environments (see 8.31). When copies of operational information are used for testing, whether in-house or in a cloud environment: apply the same access-control procedures as operational environments; obtain separate authorization each time operational information is copied; log copying and use to provide an audit trail; remove or mask sensitive information (see 8.11); and properly delete operational information immediately after testing is complete (see 8.10). Store test information securely to prevent tampering that could invalidate results, and use it only for testing purposes.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 129–130.', 3),
  (N'8.33-OI', N'8.33', N'Other information', N'System and acceptance testing can require substantial volumes of test information that are as close as possible to operational information.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 129–130.', 4),
  (N'8.34-CS', N'8.34', N'Control statement', N'Audit tests and other assurance activities involving assessment of operational systems should be planned and agreed between the tester and appropriate management.', N'Control Statement', N'Source control statement extracted for review. ISO/IEC 27002:2022, printed page(s) 130–131.', 1),
  (N'8.34-PUR', N'8.34', N'Purpose', N'To minimize the impact of audit and other assurance activities on operational systems and business processes.', N'Purpose', N'Purpose text extracted for review. ISO/IEC 27002:2022, printed page(s) 130–131.', 2),
  (N'8.34-GUID-01', N'8.34', N'Guidance summary (part 1)', N'Observe the following: agree audit requests for access to systems and data with appropriate management; agree and control the scope of technical audit tests; limit audit tests to read-only access to software and data, and where read-only access cannot provide the necessary information, have an experienced administrator with the required access execute the test on behalf of the auditor; before granting access, establish and verify security requirements (e.g. antivirus and patching) for devices used to access systems; allow non-read-only access only to isolated copies of system files, deleting them after the audit or appropriately protecting retained copies where audit documentation obligations require it; identify and agree requests for special/additional processing, such as running audit tools; conduct tests that could affect system availability outside business hours; and monitor and log all access for audit and test purposes.', N'Guidance Summary', N'Condensed/paraphrased guidance from the extraction workbook; not represented as verbatim source text. ISO/IEC 27002:2022, printed page(s) 130–131.', 3),
  (N'8.34-OI', N'8.34', N'Other information', N'Audit and assurance activities on development and test systems can also affect code integrity or disclose sensitive information held in those environments.', N'Other Information', N'Other-information text extracted for review. ISO/IEC 27002:2022, printed page(s) 130–131.', 4);
INSERT #prac(wb_code, name, statement, objective, keywords) VALUES
  (N'ISO27002-5.1', N'5.1 — Policies for information security', N'Information security policy and topic-specific policies should be defined, approved by management, published, communicated to and acknowledged by relevant personnel and relevant interested parties, and reviewed at planned intervals and if significant changes occur.', N'To ensure continuing suitability, adequacy, effectiveness of management direction and support for information security in accordance with business, legal, statutory, regulatory and contractual requirements.', N'ISO/IEC 27002:2022, Organizational, control 5.1'),
  (N'ISO27002-5.2', N'5.2 — Information security roles and responsibilities', N'Information security roles and responsibilities should be defined and allocated according to the organization needs.', N'To establish a defined, approved and understood structure for the implementation, operation and management of information security within the organization.', N'ISO/IEC 27002:2022, Organizational, control 5.2'),
  (N'ISO27002-5.3', N'5.3 — Segregation of duties', N'Conflicting duties and conflicting areas of responsibility should be segregated.', N'To reduce the risk of fraud, error and bypassing of information security controls.', N'ISO/IEC 27002:2022, Organizational, control 5.3'),
  (N'ISO27002-5.4', N'5.4 — Management responsibilities', N'Management should require all personnel to apply information security in accordance with the established information security policy, topic-specific policies and procedures of the organization.', N'To ensure management understand their role in information security and undertake actions aiming to ensure all personnel are aware of and fulfil their information security responsibilities.', N'ISO/IEC 27002:2022, Organizational, control 5.4'),
  (N'ISO27002-5.5', N'5.5 — Contact with authorities', N'The organization should establish and maintain contact with relevant authorities.', N'To ensure appropriate flow of information takes place with respect to information security between the organization and relevant legal, regulatory and supervisory authorities.', N'ISO/IEC 27002:2022, Organizational, control 5.5'),
  (N'ISO27002-5.6', N'5.6 — Contact with special interest groups', N'The organization should establish and maintain contact with special interest groups or other specialist security forums and professional associations.', N'To ensure appropriate flow of information takes place with respect to information security.', N'ISO/IEC 27002:2022, Organizational, control 5.6'),
  (N'ISO27002-5.7', N'5.7 — Threat intelligence', N'Information relating to information security threats should be collected and analysed to produce threat intelligence.', N'To provide awareness of the organization’s threat environment so that the appropriate mitigation actions can be taken.', N'ISO/IEC 27002:2022, Organizational, control 5.7'),
  (N'ISO27002-5.8', N'5.8 — Information security in project management', N'Information security should be integrated into project management.', N'To ensure information security risks related to projects and deliverables are effectively addressed in project management throughout the project life cycle.', N'ISO/IEC 27002:2022, Organizational, control 5.8'),
  (N'ISO27002-5.9', N'5.9 — Inventory of information and other associated assets', N'An inventory of information and other associated assets, including owners, should be developed and maintained.', N'To identify the organization’s information and other associated assets in order to preserve their information security and assign appropriate ownership.', N'ISO/IEC 27002:2022, Organizational, control 5.9'),
  (N'ISO27002-5.10', N'5.10 — Acceptable use of information and other associated assets', N'Rules for the acceptable use and procedures for handling information and other associated assets should be identified, documented and implemented.', N'To ensure information and other associated assets are appropriately protected, used and handled.', N'ISO/IEC 27002:2022, Organizational, control 5.10'),
  (N'ISO27002-5.11', N'5.11 — Return of assets', N'Personnel and other interested parties as appropriate should return all the organization’s assets in their possession upon change or termination of their employment, contract or agreement.', N'To protect the organization’s assets as part of the process of changing or terminating employment, contract or agreement.', N'ISO/IEC 27002:2022, Organizational, control 5.11'),
  (N'ISO27002-5.12', N'5.12 — Classification of information', N'Information should be classified according to the information security needs of the organization based on confidentiality, integrity, availability and relevant interested party requirements.', N'To ensure identification and understanding of protection needs of information in accordance with its importance to the organization.', N'ISO/IEC 27002:2022, Organizational, control 5.12'),
  (N'ISO27002-5.13', N'5.13 — Labelling of information', N'An appropriate set of procedures for information labelling should be developed and implemented in accordance with the information classification scheme adopted by the organization.', N'To facilitate the communication of classification of information and support automation of information processing and management.', N'ISO/IEC 27002:2022, Organizational, control 5.13'),
  (N'ISO27002-5.14', N'5.14 — Information transfer', N'Information transfer rules, procedures, or agreements should be in place for all types of transfer facilities within the organization and between the organization and other parties.', N'To maintain the security of information transferred within an organization and with any external interested party.', N'ISO/IEC 27002:2022, Organizational, control 5.14'),
  (N'ISO27002-5.15', N'5.15 — Access control', N'Rules to control physical and logical access to information and other associated assets should be established and implemented based on business and information security requirements.', N'To ensure authorized access and to prevent unauthorized access to information and other associated assets.', N'ISO/IEC 27002:2022, Organizational, control 5.15'),
  (N'ISO27002-5.16', N'5.16 — Identity management', N'The full life cycle of identities should be managed.', N'To allow for the unique identification of individuals and systems accessing the organization’s information and other associated assets and to enable appropriate assignment of access rights.', N'ISO/IEC 27002:2022, Organizational, control 5.16'),
  (N'ISO27002-5.17', N'5.17 — Authentication information', N'Allocation and management of authentication information should be controlled by a management process, including advising personnel on the appropriate handling of authentication information.', N'To ensure proper entity authentication and prevent failures of authentication processes.', N'ISO/IEC 27002:2022, Organizational, control 5.17'),
  (N'ISO27002-5.18', N'5.18 — Access rights', N'Access rights to information and other associated assets should be provisioned, reviewed, modified and removed in accordance with the organization’s topic-specific policy on and rules for access control.', N'To ensure access to information and other associated assets is defined and authorized according to the business requirements.', N'ISO/IEC 27002:2022, Organizational, control 5.18'),
  (N'ISO27002-5.19', N'5.19 — Information security in supplier relationships', N'Processes and procedures should be defined and implemented to manage the information security risks associated with the use of supplier’s products or services.', N'To maintain an agreed level of information security in supplier relationships.', N'ISO/IEC 27002:2022, Organizational, control 5.19'),
  (N'ISO27002-5.20', N'5.20 — Addressing information security within supplier agreements', N'Relevant information security requirements should be established and agreed with each supplier based on the type of supplier relationship.', N'To maintain an agreed level of information security in supplier relationships.', N'ISO/IEC 27002:2022, Organizational, control 5.20'),
  (N'ISO27002-5.21', N'5.21 — Managing information security in the ICT supply chain', N'The organization should define and implement processes and procedures to manage the information security risks associated with the ICT products and services supply chain.', N'To maintain an agreed level of information security in the ICT supply chain.', N'ISO/IEC 27002:2022, Organizational, control 5.21'),
  (N'ISO27002-5.22', N'5.22 — Monitoring, review and change management of supplier services', N'The organization should regularly monitor, review, evaluate and manage change in supplier information security practices and service delivery.', N'To maintain an agreed level of information security and service delivery in line with supplier agreements.', N'ISO/IEC 27002:2022, Organizational, control 5.22'),
  (N'ISO27002-5.23', N'5.23 — Information security for use of cloud services', N'Processes for acquisition, use, management and exit from cloud services should be established in accordance with the organization''s information security requirements.', N'To specify and manage information security for the use of cloud services.', N'ISO/IEC 27002:2022, Organizational, control 5.23'),
  (N'ISO27002-5.24', N'5.24 — Information security incident management planning and preparation', N'The organization should plan and prepare for managing information security incidents by defining, establishing and communicating information security incident management processes, roles and responsibilities.', N'To ensure quick, effective, consistent and orderly response to information security incidents, including communication on information security events.', N'ISO/IEC 27002:2022, Organizational, control 5.24'),
  (N'ISO27002-5.25', N'5.25 — Assessment and decision on information security events', N'The organization should assess information security events and decide if they are to be categorized as information security incidents.', N'To ensure effective categorization and prioritization of information security events.', N'ISO/IEC 27002:2022, Organizational, control 5.25'),
  (N'ISO27002-5.26', N'5.26 — Response to information security incidents', N'Information security incidents should be responded to in accordance with the documented procedures.', N'To ensure efficient and effective response to information security incidents.', N'ISO/IEC 27002:2022, Organizational, control 5.26'),
  (N'ISO27002-5.27', N'5.27 — Learning from information security incidents', N'Knowledge gained from information security incidents should be used to strengthen and improve the information security controls.', N'To reduce the likelihood or consequences of future incidents.', N'ISO/IEC 27002:2022, Organizational, control 5.27'),
  (N'ISO27002-5.28', N'5.28 — Collection of evidence', N'The organization should establish and implement procedures for the identification, collection, acquisition and preservation of evidence related to information security events.', N'To ensure a consistent and effective management of evidence related to information security incidents for the purposes of disciplinary and legal actions.', N'ISO/IEC 27002:2022, Organizational, control 5.28'),
  (N'ISO27002-5.29', N'5.29 — Information security during disruption', N'The organization should plan how to maintain information security at an appropriate level during disruption.', N'To protect information and other associated assets during disruption.', N'ISO/IEC 27002:2022, Organizational, control 5.29'),
  (N'ISO27002-5.30', N'5.30 — ICT readiness for business continuity', N'ICT readiness should be planned, implemented, maintained and tested based on business continuity objectives and ICT continuity requirements.', N'To ensure the availability of the organization''s information and other associated assets during disruption.', N'ISO/IEC 27002:2022, Organizational, control 5.30'),
  (N'ISO27002-5.31', N'5.31 — Legal, statutory, regulatory and contractual requirements', N'Legal, statutory, regulatory and contractual requirements relevant to information security and the organization’s approach to meet these requirements should be identified, documented and kept up to date.', N'To ensure compliance with legal, statutory, regulatory and contractual requirements related to information security.', N'ISO/IEC 27002:2022, Organizational, control 5.31'),
  (N'ISO27002-5.32', N'5.32 — Intellectual property rights', N'The organization should implement appropriate procedures to protect intellectual property rights.', N'To ensure compliance with legal, statutory, regulatory and contractual requirements related to intellectual property rights and use of proprietary products.', N'ISO/IEC 27002:2022, Organizational, control 5.32'),
  (N'ISO27002-5.33', N'5.33 — Protection of records', N'Records should be protected from loss, destruction, falsification, unauthorized access and unauthorized release.', N'To ensure compliance with legal, statutory, regulatory and contractual requirements, as well as community or societal expectations related to the protection and availability of records.', N'ISO/IEC 27002:2022, Organizational, control 5.33'),
  (N'ISO27002-5.34', N'5.34 — Privacy and protection of PII', N'The organization should identify and meet the requirements regarding the preservation of privacy and protection of PII according to applicable laws and regulations and contractual requirements.', N'To ensure compliance with legal, statutory, regulatory and contractual requirements related to the information security aspects of the protection of PII.', N'ISO/IEC 27002:2022, Organizational, control 5.34'),
  (N'ISO27002-5.35', N'5.35 — Independent review of information security', N'The organization’s approach to managing information security and its implementation including people, processes and technologies should be reviewed independently at planned intervals, or when significant changes occur.', N'To ensure the continuing suitability, adequacy and effectiveness of the organization’s approach to managing information security.', N'ISO/IEC 27002:2022, Organizational, control 5.35'),
  (N'ISO27002-5.36', N'5.36 — Compliance with policies, rules and standards for information security', N'Compliance with the organization’s information security policy, topic-specific policies, rules and standards should be regularly reviewed.', N'To ensure that information security is implemented and operated in accordance with the organization’s information security policy, topic-specific policies, rules and standards.', N'ISO/IEC 27002:2022, Organizational, control 5.36'),
  (N'ISO27002-5.37', N'5.37 — Documented operating procedures', N'Operating procedures for information processing facilities should be documented and made available to personnel who need them.', N'To ensure the correct and secure operation of information processing facilities.', N'ISO/IEC 27002:2022, Organizational, control 5.37'),
  (N'ISO27002-6.1', N'6.1 — Screening', N'Background verification checks on all candidates to become personnel should be carried out prior to joining the organization and on an ongoing basis taking into consideration applicable laws, regulations and ethics and be proportional to the business requirements, the classification of the information to be accessed and the perceived risks.', N'To ensure all personnel are eligible and suitable for the roles for which they are considered and remain eligible and suitable during their employment.', N'ISO/IEC 27002:2022, People, control 6.1'),
  (N'ISO27002-6.2', N'6.2 — Terms and conditions of employment', N'The employment contractual agreements should state the personnel’s and the organization’s responsibilities for information security.', N'To ensure personnel understand their information security responsibilities for the roles for which they are considered.', N'ISO/IEC 27002:2022, People, control 6.2'),
  (N'ISO27002-6.3', N'6.3 — Information security awareness, education and training', N'Personnel of the organization and relevant interested parties should receive appropriate information security awareness, education and training and regular updates of the organization''s information security policy, topic-specific policies and procedures, as relevant for their job function.', N'To ensure personnel and relevant interested parties are aware of and fulfil their information security responsibilities.', N'ISO/IEC 27002:2022, People, control 6.3'),
  (N'ISO27002-6.4', N'6.4 — Disciplinary process', N'A disciplinary process should be formalized and communicated to take actions against personnel and other relevant interested parties who have committed an information security policy violation.', N'To ensure personnel and other relevant interested parties understand the consequences of information security policy violation, to deter and appropriately deal with personnel and other relevant interested parties who committed the violation.', N'ISO/IEC 27002:2022, People, control 6.4'),
  (N'ISO27002-6.5', N'6.5 — Responsibilities after termination or change of employment', N'Information security responsibilities and duties that remain valid after termination or change of employment should be defined, enforced and communicated to relevant personnel and other interested parties.', N'To protect the organization’s interests as part of the process of changing or terminating employment or contracts.', N'ISO/IEC 27002:2022, People, control 6.5'),
  (N'ISO27002-6.6', N'6.6 — Confidentiality or non-disclosure agreements', N'Confidentiality or non-disclosure agreements reflecting the organization’s needs for the protection of information should be identified, documented, regularly reviewed and signed by personnel and other relevant interested parties.', N'To maintain confidentiality of information accessible by personnel or external parties.', N'ISO/IEC 27002:2022, People, control 6.6'),
  (N'ISO27002-6.7', N'6.7 — Remote working', N'Security measures should be implemented when personnel are working remotely to protect information accessed, processed or stored outside the organization’s premises.', N'To ensure the security of information when personnel are working remotely.', N'ISO/IEC 27002:2022, People, control 6.7'),
  (N'ISO27002-6.8', N'6.8 — Information security event reporting', N'The organization should provide a mechanism for personnel to report observed or suspected information security events through appropriate channels in a timely manner.', N'To support timely, consistent and effective reporting of information security events that can be identified by personnel.', N'ISO/IEC 27002:2022, People, control 6.8'),
  (N'ISO27002-7.1', N'7.1 — Physical security perimeters', N'Security perimeters should be defined and used to protect areas that contain information and other associated assets.', N'To prevent unauthorized physical access, damage and interference to the organization’s information and other associated assets.', N'ISO/IEC 27002:2022, Physical, control 7.1'),
  (N'ISO27002-7.2', N'7.2 — Physical entry', N'Secure areas should be protected by appropriate entry controls and access points.', N'To ensure only authorized physical access to the organization’s information and other associated assets occurs.', N'ISO/IEC 27002:2022, Physical, control 7.2'),
  (N'ISO27002-7.3', N'7.3 — Securing offices, rooms and facilities', N'Physical security for offices, rooms and facilities should be designed and implemented.', N'To prevent unauthorized physical access, damage and interference to the organization’s information and other associated assets in offices, rooms and facilities.', N'ISO/IEC 27002:2022, Physical, control 7.3'),
  (N'ISO27002-7.4', N'7.4 — Physical security monitoring', N'Premises should be continuously monitored for unauthorized physical access.', N'To detect and deter unauthorized physical access.', N'ISO/IEC 27002:2022, Physical, control 7.4'),
  (N'ISO27002-7.5', N'7.5 — Protecting against physical and environmental threats', N'Protection against physical and environmental threats, such as natural disasters and other intentional or unintentional physical threats to infrastructure should be designed and implemented.', N'To prevent or reduce the consequences of events originating from physical and environmental threats.', N'ISO/IEC 27002:2022, Physical, control 7.5'),
  (N'ISO27002-7.6', N'7.6 — Working in secure areas', N'Security measures for working in secure areas should be designed and implemented.', N'To protect information and other associated assets in secure areas from damage and unauthorized interference by personnel working in these areas.', N'ISO/IEC 27002:2022, Physical, control 7.6'),
  (N'ISO27002-7.7', N'7.7 — Clear desk and clear screen', N'Clear desk rules for papers and removable storage media and clear screen rules for information processing facilities should be defined and appropriately enforced.', N'To reduce the risks of unauthorized access, loss of and damage to information on desks, screens and in other accessible locations during and outside normal working hours.', N'ISO/IEC 27002:2022, Physical, control 7.7'),
  (N'ISO27002-7.8', N'7.8 — Equipment siting and protection', N'Equipment should be sited securely and protected.', N'To reduce the risks from physical and environmental threats, and from unauthorized access and damage.', N'ISO/IEC 27002:2022, Physical, control 7.8'),
  (N'ISO27002-7.9', N'7.9 — Security of assets off-premises', N'Off-site assets should be protected.', N'To prevent loss, damage, theft or compromise of off-site devices and interruption to the organization’s operations.', N'ISO/IEC 27002:2022, Physical, control 7.9'),
  (N'ISO27002-7.10', N'7.10 — Storage media', N'Storage media should be managed through their life cycle of acquisition, use, transportation and disposal in accordance with the organization’s classification scheme and handling requirements.', N'To ensure only authorized disclosure, modification, removal or destruction of information on storage media.', N'ISO/IEC 27002:2022, Physical, control 7.10'),
  (N'ISO27002-7.11', N'7.11 — Supporting utilities', N'Information processing facilities should be protected from power failures and other disruptions caused by failures in supporting utilities.', N'To prevent loss, damage or compromise of information and other associated assets, or interruption to the organization’s operations due to failure and disruption of supporting utilities.', N'ISO/IEC 27002:2022, Physical, control 7.11'),
  (N'ISO27002-7.12', N'7.12 — Cabling security', N'Cables carrying power, data or supporting information services should be protected from interception, interference or damage.', N'To prevent loss, damage, theft or compromise of information and other associated assets and interruption to the organization’s operations related to power and communications cabling.', N'ISO/IEC 27002:2022, Physical, control 7.12'),
  (N'ISO27002-7.13', N'7.13 — Equipment maintenance', N'Equipment should be maintained correctly to ensure availability, integrity and confidentiality of information.', N'To prevent loss, damage, theft or compromise of information and other associated assets and interruption to the organization’s operations caused by lack of maintenance.', N'ISO/IEC 27002:2022, Physical, control 7.13'),
  (N'ISO27002-7.14', N'7.14 — Secure disposal or re-use of equipment', N'Items of equipment containing storage media should be verified to ensure that any sensitive data and licensed software has been removed or securely overwritten prior to disposal or re-use.', N'To prevent leakage of information from equipment to be disposed or re-used.', N'ISO/IEC 27002:2022, Physical, control 7.14'),
  (N'ISO27002-8.1', N'8.1 — User endpoint devices', N'Information stored on, processed by or accessible via user endpoint devices should be protected.', N'To protect information against the risks introduced by using user endpoint devices.', N'ISO/IEC 27002:2022, Technological, control 8.1'),
  (N'ISO27002-8.2', N'8.2 — Privileged access rights', N'The allocation and use of privileged access rights should be restricted and managed.', N'To ensure only authorized users, software components and services are provided with privileged access rights.', N'ISO/IEC 27002:2022, Technological, control 8.2'),
  (N'ISO27002-8.3', N'8.3 — Information access restriction', N'Access to information and other associated assets should be restricted in accordance with the established topic-specific policy on access control.', N'To ensure only authorized access and to prevent unauthorized access to information and other associated assets.', N'ISO/IEC 27002:2022, Technological, control 8.3'),
  (N'ISO27002-8.4', N'8.4 — Access to source code', N'Read and write access to source code, development tools and software libraries should be appropriately managed.', N'To prevent the introduction of unauthorized functionality, avoid unintentional or malicious changes and maintain the confidentiality of valuable intellectual property.', N'ISO/IEC 27002:2022, Technological, control 8.4'),
  (N'ISO27002-8.5', N'8.5 — Secure authentication', N'Secure authentication technologies and procedures should be implemented based on information access restrictions and the topic-specific policy on access control.', N'To ensure a user or an entity is securely authenticated, when access to systems, applications and services is granted.', N'ISO/IEC 27002:2022, Technological, control 8.5'),
  (N'ISO27002-8.6', N'8.6 — Capacity management', N'The use of resources should be monitored and adjusted in line with current and expected capacity requirements.', N'To ensure the required capacity of information processing facilities, human resources, offices and other facilities.', N'ISO/IEC 27002:2022, Technological, control 8.6'),
  (N'ISO27002-8.7', N'8.7 — Protection against malware', N'Protection against malware should be implemented and supported by appropriate user awareness.', N'To ensure information and other associated assets are protected against malware.', N'ISO/IEC 27002:2022, Technological, control 8.7'),
  (N'ISO27002-8.8', N'8.8 — Management of technical vulnerabilities', N'Information about technical vulnerabilities of information systems in use should be obtained, the organization’s exposure to such vulnerabilities should be evaluated and appropriate measures should be taken.', N'To prevent exploitation of technical vulnerabilities.', N'ISO/IEC 27002:2022, Technological, control 8.8'),
  (N'ISO27002-8.9', N'8.9 — Configuration management', N'Configurations, including security configurations, of hardware, software, services and networks should be established, documented, implemented, monitored and reviewed.', N'To ensure hardware, software, services and networks function correctly with required security settings, and configuration is not altered by unauthorized or incorrect changes.', N'ISO/IEC 27002:2022, Technological, control 8.9'),
  (N'ISO27002-8.10', N'8.10 — Information deletion', N'Information stored in information systems, devices or in any other storage media should be deleted when no longer required.', N'To prevent unnecessary exposure of sensitive information and to comply with legal, statutory, regulatory and contractual requirements for information deletion.', N'ISO/IEC 27002:2022, Technological, control 8.10'),
  (N'ISO27002-8.11', N'8.11 — Data masking', N'Data masking should be used in accordance with the organization’s topic-specific policy on access control and other related topic-specific policies, and business requirements, taking applicable legislation into consideration.', N'To limit the exposure of sensitive data including PII, and to comply with legal, statutory, regulatory and contractual requirements.', N'ISO/IEC 27002:2022, Technological, control 8.11'),
  (N'ISO27002-8.12', N'8.12 — Data leakage prevention', N'Data leakage prevention measures should be applied to systems, networks and any other devices that process, store or transmit sensitive information.', N'To detect and prevent the unauthorized disclosure and extraction of information by individuals or systems.', N'ISO/IEC 27002:2022, Technological, control 8.12'),
  (N'ISO27002-8.13', N'8.13 — Information backup', N'Backup copies of information, software and systems should be maintained and regularly tested in accordance with the agreed topic-specific policy on backup.', N'To enable recovery from loss of data or systems.', N'ISO/IEC 27002:2022, Technological, control 8.13'),
  (N'ISO27002-8.14', N'8.14 — Redundancy of information processing facilities', N'Information processing facilities should be implemented with redundancy sufficient to meet availability requirements.', N'To ensure the continuous operation of information processing facilities.', N'ISO/IEC 27002:2022, Technological, control 8.14'),
  (N'ISO27002-8.15', N'8.15 — Logging', N'Logs that record activities, exceptions, faults and other relevant events should be produced, stored, protected and analysed.', N'To record events, generate evidence, ensure the integrity of log information, prevent against unauthorized access, identify information security events that can lead to an information security incident and to support investigations.', N'ISO/IEC 27002:2022, Technological, control 8.15'),
  (N'ISO27002-8.16', N'8.16 — Monitoring activities', N'Networks, systems and applications should be monitored for anomalous behaviour and appropriate actions taken to evaluate potential information security incidents.', N'To detect anomalous behaviour and potential information security incidents.', N'ISO/IEC 27002:2022, Technological, control 8.16'),
  (N'ISO27002-8.17', N'8.17 — Clock synchronization', N'The clocks of information processing systems used by the organization should be synchronized to approved time sources.', N'To enable the correlation and analysis of security-related events and other recorded data, and to support investigations into information security incidents.', N'ISO/IEC 27002:2022, Technological, control 8.17'),
  (N'ISO27002-8.18', N'8.18 — Use of privileged utility programs', N'The use of utility programs that can be capable of overriding system and application controls should be restricted and tightly controlled.', N'To ensure the use of utility programs does not harm system and application controls for information security.', N'ISO/IEC 27002:2022, Technological, control 8.18'),
  (N'ISO27002-8.19', N'8.19 — Installation of software on operational systems', N'Procedures and measures should be implemented to securely manage software installation on operational systems.', N'To ensure the integrity of operational systems and prevent exploitation of technical vulnerabilities.', N'ISO/IEC 27002:2022, Technological, control 8.19'),
  (N'ISO27002-8.20', N'8.20 — Networks security', N'Networks and network devices should be secured, managed and controlled to protect information in systems and applications.', N'To protect information in networks and its supporting information processing facilities from compromise via the network.', N'ISO/IEC 27002:2022, Technological, control 8.20'),
  (N'ISO27002-8.21', N'8.21 — Security of network services', N'Security mechanisms, service levels and service requirements of network services should be identified, implemented and monitored.', N'To ensure security in the use of network services.', N'ISO/IEC 27002:2022, Technological, control 8.21'),
  (N'ISO27002-8.22', N'8.22 — Segregation of networks', N'Groups of information services, users and information systems should be segregated in the organization’s networks.', N'To split the network in security boundaries and to control traffic between them based on business needs.', N'ISO/IEC 27002:2022, Technological, control 8.22'),
  (N'ISO27002-8.23', N'8.23 — Web filtering', N'Access to external websites should be managed to reduce exposure to malicious content.', N'To protect systems from being compromised by malware and to prevent access to unauthorized web resources.', N'ISO/IEC 27002:2022, Technological, control 8.23'),
  (N'ISO27002-8.24', N'8.24 — Use of cryptography', N'Rules for the effective use of cryptography, including cryptographic key management, should be defined and implemented.', N'To ensure proper and effective use of cryptography to protect the confidentiality, authenticity or integrity of information according to business and information security requirements, and taking into consideration legal, statutory, regulatory and contractual requirements related to cryptography.', N'ISO/IEC 27002:2022, Technological, control 8.24'),
  (N'ISO27002-8.25', N'8.25 — Secure development life cycle', N'Rules for the secure development of software and systems should be established and applied.', N'To ensure information security is designed and implemented within the secure development life cycle of software and systems.', N'ISO/IEC 27002:2022, Technological, control 8.25'),
  (N'ISO27002-8.26', N'8.26 — Application security requirements', N'Information security requirements should be identified, specified and approved when developing or acquiring applications.', N'To ensure all information security requirements are identified and addressed when developing or acquiring applications.', N'ISO/IEC 27002:2022, Technological, control 8.26'),
  (N'ISO27002-8.27', N'8.27 — Secure system architecture and engineering principles', N'Principles for engineering secure systems should be established, documented, maintained and applied to any information system development activities.', N'To ensure information systems are securely designed, implemented and operated within the development life cycle.', N'ISO/IEC 27002:2022, Technological, control 8.27'),
  (N'ISO27002-8.28', N'8.28 — Secure coding', N'Secure coding principles should be applied to software development.', N'To ensure software is written securely thereby reducing the number of potential information security vulnerabilities in the software.', N'ISO/IEC 27002:2022, Technological, control 8.28'),
  (N'ISO27002-8.29', N'8.29 — Security testing in development and acceptance', N'Security testing processes should be defined and implemented in the development life cycle.', N'To validate if information security requirements are met when applications or code are deployed to the production environment.', N'ISO/IEC 27002:2022, Technological, control 8.29'),
  (N'ISO27002-8.30', N'8.30 — Outsourced development', N'The organization should direct, monitor and review the activities related to outsourced system development.', N'To ensure information security measures required by the organization are implemented in outsourced system development.', N'ISO/IEC 27002:2022, Technological, control 8.30'),
  (N'ISO27002-8.31', N'8.31 — Separation of development, test and production environments', N'Development, testing and production environments should be separated and secured.', N'To protect the production environment and data from compromise by development and test activities.', N'ISO/IEC 27002:2022, Technological, control 8.31'),
  (N'ISO27002-8.32', N'8.32 — Change management', N'Changes to information processing facilities and information systems should be subject to change management procedures.', N'To preserve information security when executing changes.', N'ISO/IEC 27002:2022, Technological, control 8.32'),
  (N'ISO27002-8.33', N'8.33 — Test information', N'Test information should be appropriately selected, protected and managed.', N'To ensure relevance of testing and protection of operational information used for testing.', N'ISO/IEC 27002:2022, Technological, control 8.33'),
  (N'ISO27002-8.34', N'8.34 — Protection of information systems during audit testing', N'Audit tests and other assurance activities involving assessment of operational systems should be planned and agreed between the tester and appropriate management.', N'To minimize the impact of audit and other assurance activities on operational systems and business processes.', N'ISO/IEC 27002:2022, Technological, control 8.34');
INSERT #psm(wb_code, stmt_ref) VALUES
  (N'ISO27002-5.1', N'5.1-CS'),
  (N'ISO27002-5.1', N'5.1-GUID-01'),
  (N'ISO27002-5.1', N'5.1-GUID-02'),
  (N'ISO27002-5.1', N'5.1-PUR'),
  (N'ISO27002-5.10', N'5.10-CS'),
  (N'ISO27002-5.10', N'5.10-GUID-01'),
  (N'ISO27002-5.10', N'5.10-PUR'),
  (N'ISO27002-5.11', N'5.11-CS'),
  (N'ISO27002-5.11', N'5.11-GUID-01'),
  (N'ISO27002-5.11', N'5.11-PUR'),
  (N'ISO27002-5.12', N'5.12-CS'),
  (N'ISO27002-5.12', N'5.12-GUID-01'),
  (N'ISO27002-5.12', N'5.12-PUR'),
  (N'ISO27002-5.13', N'5.13-CS'),
  (N'ISO27002-5.13', N'5.13-GUID-01'),
  (N'ISO27002-5.13', N'5.13-PUR'),
  (N'ISO27002-5.14', N'5.14-CS'),
  (N'ISO27002-5.14', N'5.14-GUID-01'),
  (N'ISO27002-5.14', N'5.14-GUID-02'),
  (N'ISO27002-5.14', N'5.14-PUR'),
  (N'ISO27002-5.15', N'5.15-CS'),
  (N'ISO27002-5.15', N'5.15-GUID-01'),
  (N'ISO27002-5.15', N'5.15-PUR'),
  (N'ISO27002-5.16', N'5.16-CS'),
  (N'ISO27002-5.16', N'5.16-GUID-01'),
  (N'ISO27002-5.16', N'5.16-PUR'),
  (N'ISO27002-5.17', N'5.17-CS'),
  (N'ISO27002-5.17', N'5.17-GUID-01'),
  (N'ISO27002-5.17', N'5.17-PUR'),
  (N'ISO27002-5.18', N'5.18-CS'),
  (N'ISO27002-5.18', N'5.18-GUID-01'),
  (N'ISO27002-5.18', N'5.18-PUR'),
  (N'ISO27002-5.19', N'5.19-CS'),
  (N'ISO27002-5.19', N'5.19-GUID-01'),
  (N'ISO27002-5.19', N'5.19-GUID-02'),
  (N'ISO27002-5.19', N'5.19-PUR'),
  (N'ISO27002-5.2', N'5.2-CS'),
  (N'ISO27002-5.2', N'5.2-GUID-01'),
  (N'ISO27002-5.2', N'5.2-PUR'),
  (N'ISO27002-5.20', N'5.20-CS'),
  (N'ISO27002-5.20', N'5.20-GUID-01'),
  (N'ISO27002-5.20', N'5.20-GUID-02'),
  (N'ISO27002-5.20', N'5.20-PUR'),
  (N'ISO27002-5.21', N'5.21-CS'),
  (N'ISO27002-5.21', N'5.21-GUID-01'),
  (N'ISO27002-5.21', N'5.21-PUR'),
  (N'ISO27002-5.22', N'5.22-CS'),
  (N'ISO27002-5.22', N'5.22-GUID-01'),
  (N'ISO27002-5.22', N'5.22-PUR'),
  (N'ISO27002-5.23', N'5.23-CS'),
  (N'ISO27002-5.23', N'5.23-GUID-01'),
  (N'ISO27002-5.23', N'5.23-PUR'),
  (N'ISO27002-5.24', N'5.24-CS'),
  (N'ISO27002-5.24', N'5.24-GUID-01'),
  (N'ISO27002-5.24', N'5.24-PUR'),
  (N'ISO27002-5.25', N'5.25-CS'),
  (N'ISO27002-5.25', N'5.25-GUID-01'),
  (N'ISO27002-5.25', N'5.25-PUR'),
  (N'ISO27002-5.26', N'5.26-CS'),
  (N'ISO27002-5.26', N'5.26-GUID-01'),
  (N'ISO27002-5.26', N'5.26-PUR'),
  (N'ISO27002-5.27', N'5.27-CS'),
  (N'ISO27002-5.27', N'5.27-GUID-01'),
  (N'ISO27002-5.27', N'5.27-PUR'),
  (N'ISO27002-5.28', N'5.28-CS'),
  (N'ISO27002-5.28', N'5.28-GUID-01'),
  (N'ISO27002-5.28', N'5.28-PUR'),
  (N'ISO27002-5.29', N'5.29-CS'),
  (N'ISO27002-5.29', N'5.29-GUID-01'),
  (N'ISO27002-5.29', N'5.29-PUR'),
  (N'ISO27002-5.3', N'5.3-CS'),
  (N'ISO27002-5.3', N'5.3-GUID-01'),
  (N'ISO27002-5.3', N'5.3-PUR'),
  (N'ISO27002-5.30', N'5.30-CS'),
  (N'ISO27002-5.30', N'5.30-GUID-01'),
  (N'ISO27002-5.30', N'5.30-PUR'),
  (N'ISO27002-5.31', N'5.31-CS'),
  (N'ISO27002-5.31', N'5.31-GUID-01'),
  (N'ISO27002-5.31', N'5.31-PUR'),
  (N'ISO27002-5.32', N'5.32-CS'),
  (N'ISO27002-5.32', N'5.32-GUID-01'),
  (N'ISO27002-5.32', N'5.32-PUR'),
  (N'ISO27002-5.33', N'5.33-CS'),
  (N'ISO27002-5.33', N'5.33-GUID-01'),
  (N'ISO27002-5.33', N'5.33-PUR'),
  (N'ISO27002-5.34', N'5.34-CS'),
  (N'ISO27002-5.34', N'5.34-GUID-01'),
  (N'ISO27002-5.34', N'5.34-PUR'),
  (N'ISO27002-5.35', N'5.35-CS'),
  (N'ISO27002-5.35', N'5.35-GUID-01'),
  (N'ISO27002-5.35', N'5.35-PUR'),
  (N'ISO27002-5.36', N'5.36-CS'),
  (N'ISO27002-5.36', N'5.36-GUID-01'),
  (N'ISO27002-5.36', N'5.36-PUR'),
  (N'ISO27002-5.37', N'5.37-CS'),
  (N'ISO27002-5.37', N'5.37-GUID-01'),
  (N'ISO27002-5.37', N'5.37-PUR'),
  (N'ISO27002-5.4', N'5.4-CS'),
  (N'ISO27002-5.4', N'5.4-GUID-01'),
  (N'ISO27002-5.4', N'5.4-PUR'),
  (N'ISO27002-5.5', N'5.5-CS'),
  (N'ISO27002-5.5', N'5.5-GUID-01'),
  (N'ISO27002-5.5', N'5.5-PUR'),
  (N'ISO27002-5.6', N'5.6-CS'),
  (N'ISO27002-5.6', N'5.6-GUID-01'),
  (N'ISO27002-5.6', N'5.6-PUR'),
  (N'ISO27002-5.7', N'5.7-CS'),
  (N'ISO27002-5.7', N'5.7-GUID-01'),
  (N'ISO27002-5.7', N'5.7-PUR'),
  (N'ISO27002-5.8', N'5.8-CS'),
  (N'ISO27002-5.8', N'5.8-GUID-01'),
  (N'ISO27002-5.8', N'5.8-PUR'),
  (N'ISO27002-5.9', N'5.9-CS'),
  (N'ISO27002-5.9', N'5.9-GUID-01'),
  (N'ISO27002-5.9', N'5.9-PUR'),
  (N'ISO27002-6.1', N'6.1-CS'),
  (N'ISO27002-6.1', N'6.1-GUID-01'),
  (N'ISO27002-6.1', N'6.1-PUR'),
  (N'ISO27002-6.2', N'6.2-CS'),
  (N'ISO27002-6.2', N'6.2-GUID-01'),
  (N'ISO27002-6.2', N'6.2-PUR'),
  (N'ISO27002-6.3', N'6.3-CS'),
  (N'ISO27002-6.3', N'6.3-GUID-01'),
  (N'ISO27002-6.3', N'6.3-PUR'),
  (N'ISO27002-6.4', N'6.4-CS'),
  (N'ISO27002-6.4', N'6.4-GUID-01'),
  (N'ISO27002-6.4', N'6.4-PUR'),
  (N'ISO27002-6.5', N'6.5-CS'),
  (N'ISO27002-6.5', N'6.5-GUID-01'),
  (N'ISO27002-6.5', N'6.5-PUR'),
  (N'ISO27002-6.6', N'6.6-CS'),
  (N'ISO27002-6.6', N'6.6-GUID-01'),
  (N'ISO27002-6.6', N'6.6-PUR'),
  (N'ISO27002-6.7', N'6.7-CS'),
  (N'ISO27002-6.7', N'6.7-GUID-01'),
  (N'ISO27002-6.7', N'6.7-PUR'),
  (N'ISO27002-6.8', N'6.8-CS'),
  (N'ISO27002-6.8', N'6.8-GUID-01'),
  (N'ISO27002-6.8', N'6.8-PUR'),
  (N'ISO27002-7.1', N'7.1-CS'),
  (N'ISO27002-7.1', N'7.1-GUID-01'),
  (N'ISO27002-7.1', N'7.1-PUR'),
  (N'ISO27002-7.10', N'7.10-CS'),
  (N'ISO27002-7.10', N'7.10-GUID-01'),
  (N'ISO27002-7.10', N'7.10-PUR'),
  (N'ISO27002-7.11', N'7.11-CS'),
  (N'ISO27002-7.11', N'7.11-GUID-01'),
  (N'ISO27002-7.11', N'7.11-PUR'),
  (N'ISO27002-7.12', N'7.12-CS'),
  (N'ISO27002-7.12', N'7.12-GUID-01'),
  (N'ISO27002-7.12', N'7.12-PUR'),
  (N'ISO27002-7.13', N'7.13-CS'),
  (N'ISO27002-7.13', N'7.13-GUID-01'),
  (N'ISO27002-7.13', N'7.13-PUR'),
  (N'ISO27002-7.14', N'7.14-CS'),
  (N'ISO27002-7.14', N'7.14-GUID-01'),
  (N'ISO27002-7.14', N'7.14-PUR'),
  (N'ISO27002-7.2', N'7.2-CS'),
  (N'ISO27002-7.2', N'7.2-GUID-01'),
  (N'ISO27002-7.2', N'7.2-PUR'),
  (N'ISO27002-7.3', N'7.3-CS'),
  (N'ISO27002-7.3', N'7.3-GUID-01'),
  (N'ISO27002-7.3', N'7.3-PUR'),
  (N'ISO27002-7.4', N'7.4-CS'),
  (N'ISO27002-7.4', N'7.4-GUID-01'),
  (N'ISO27002-7.4', N'7.4-PUR'),
  (N'ISO27002-7.5', N'7.5-CS'),
  (N'ISO27002-7.5', N'7.5-GUID-01'),
  (N'ISO27002-7.5', N'7.5-PUR'),
  (N'ISO27002-7.6', N'7.6-CS'),
  (N'ISO27002-7.6', N'7.6-GUID-01'),
  (N'ISO27002-7.6', N'7.6-PUR'),
  (N'ISO27002-7.7', N'7.7-CS'),
  (N'ISO27002-7.7', N'7.7-GUID-01'),
  (N'ISO27002-7.7', N'7.7-PUR'),
  (N'ISO27002-7.8', N'7.8-CS'),
  (N'ISO27002-7.8', N'7.8-GUID-01'),
  (N'ISO27002-7.8', N'7.8-PUR'),
  (N'ISO27002-7.9', N'7.9-CS'),
  (N'ISO27002-7.9', N'7.9-GUID-01'),
  (N'ISO27002-7.9', N'7.9-PUR'),
  (N'ISO27002-8.1', N'8.1-CS'),
  (N'ISO27002-8.1', N'8.1-GUID-01'),
  (N'ISO27002-8.1', N'8.1-PUR'),
  (N'ISO27002-8.10', N'8.10-CS'),
  (N'ISO27002-8.10', N'8.10-GUID-01'),
  (N'ISO27002-8.10', N'8.10-PUR'),
  (N'ISO27002-8.11', N'8.11-CS'),
  (N'ISO27002-8.11', N'8.11-GUID-01'),
  (N'ISO27002-8.11', N'8.11-PUR'),
  (N'ISO27002-8.12', N'8.12-CS'),
  (N'ISO27002-8.12', N'8.12-GUID-01'),
  (N'ISO27002-8.12', N'8.12-PUR'),
  (N'ISO27002-8.13', N'8.13-CS'),
  (N'ISO27002-8.13', N'8.13-GUID-01'),
  (N'ISO27002-8.13', N'8.13-PUR'),
  (N'ISO27002-8.14', N'8.14-CS'),
  (N'ISO27002-8.14', N'8.14-GUID-01'),
  (N'ISO27002-8.14', N'8.14-PUR'),
  (N'ISO27002-8.15', N'8.15-CS'),
  (N'ISO27002-8.15', N'8.15-GUID-01'),
  (N'ISO27002-8.15', N'8.15-PUR'),
  (N'ISO27002-8.16', N'8.16-CS'),
  (N'ISO27002-8.16', N'8.16-GUID-01'),
  (N'ISO27002-8.16', N'8.16-PUR'),
  (N'ISO27002-8.17', N'8.17-CS'),
  (N'ISO27002-8.17', N'8.17-GUID-01'),
  (N'ISO27002-8.17', N'8.17-PUR'),
  (N'ISO27002-8.18', N'8.18-CS'),
  (N'ISO27002-8.18', N'8.18-GUID-01'),
  (N'ISO27002-8.18', N'8.18-PUR'),
  (N'ISO27002-8.19', N'8.19-CS'),
  (N'ISO27002-8.19', N'8.19-GUID-01'),
  (N'ISO27002-8.19', N'8.19-PUR'),
  (N'ISO27002-8.2', N'8.2-CS'),
  (N'ISO27002-8.2', N'8.2-GUID-01'),
  (N'ISO27002-8.2', N'8.2-PUR'),
  (N'ISO27002-8.20', N'8.20-CS'),
  (N'ISO27002-8.20', N'8.20-GUID-01'),
  (N'ISO27002-8.20', N'8.20-PUR'),
  (N'ISO27002-8.21', N'8.21-CS'),
  (N'ISO27002-8.21', N'8.21-GUID-01'),
  (N'ISO27002-8.21', N'8.21-PUR'),
  (N'ISO27002-8.22', N'8.22-CS'),
  (N'ISO27002-8.22', N'8.22-GUID-01'),
  (N'ISO27002-8.22', N'8.22-PUR'),
  (N'ISO27002-8.23', N'8.23-CS'),
  (N'ISO27002-8.23', N'8.23-GUID-01'),
  (N'ISO27002-8.23', N'8.23-PUR'),
  (N'ISO27002-8.24', N'8.24-CS'),
  (N'ISO27002-8.24', N'8.24-GUID-01'),
  (N'ISO27002-8.24', N'8.24-PUR'),
  (N'ISO27002-8.25', N'8.25-CS'),
  (N'ISO27002-8.25', N'8.25-GUID-01'),
  (N'ISO27002-8.25', N'8.25-PUR'),
  (N'ISO27002-8.26', N'8.26-CS'),
  (N'ISO27002-8.26', N'8.26-GUID-01'),
  (N'ISO27002-8.26', N'8.26-PUR'),
  (N'ISO27002-8.27', N'8.27-CS'),
  (N'ISO27002-8.27', N'8.27-GUID-01'),
  (N'ISO27002-8.27', N'8.27-PUR'),
  (N'ISO27002-8.28', N'8.28-CS'),
  (N'ISO27002-8.28', N'8.28-GUID-01'),
  (N'ISO27002-8.28', N'8.28-PUR'),
  (N'ISO27002-8.29', N'8.29-CS'),
  (N'ISO27002-8.29', N'8.29-GUID-01'),
  (N'ISO27002-8.29', N'8.29-PUR'),
  (N'ISO27002-8.3', N'8.3-CS'),
  (N'ISO27002-8.3', N'8.3-GUID-01'),
  (N'ISO27002-8.3', N'8.3-PUR'),
  (N'ISO27002-8.30', N'8.30-CS'),
  (N'ISO27002-8.30', N'8.30-GUID-01'),
  (N'ISO27002-8.30', N'8.30-PUR'),
  (N'ISO27002-8.31', N'8.31-CS'),
  (N'ISO27002-8.31', N'8.31-GUID-01'),
  (N'ISO27002-8.31', N'8.31-PUR'),
  (N'ISO27002-8.32', N'8.32-CS'),
  (N'ISO27002-8.32', N'8.32-GUID-01'),
  (N'ISO27002-8.32', N'8.32-PUR'),
  (N'ISO27002-8.33', N'8.33-CS'),
  (N'ISO27002-8.33', N'8.33-GUID-01'),
  (N'ISO27002-8.33', N'8.33-PUR'),
  (N'ISO27002-8.34', N'8.34-CS'),
  (N'ISO27002-8.34', N'8.34-GUID-01'),
  (N'ISO27002-8.34', N'8.34-PUR'),
  (N'ISO27002-8.4', N'8.4-CS'),
  (N'ISO27002-8.4', N'8.4-GUID-01'),
  (N'ISO27002-8.4', N'8.4-PUR'),
  (N'ISO27002-8.5', N'8.5-CS'),
  (N'ISO27002-8.5', N'8.5-GUID-01'),
  (N'ISO27002-8.5', N'8.5-PUR'),
  (N'ISO27002-8.6', N'8.6-CS'),
  (N'ISO27002-8.6', N'8.6-GUID-01'),
  (N'ISO27002-8.6', N'8.6-PUR'),
  (N'ISO27002-8.7', N'8.7-CS'),
  (N'ISO27002-8.7', N'8.7-GUID-01'),
  (N'ISO27002-8.7', N'8.7-PUR'),
  (N'ISO27002-8.8', N'8.8-CS'),
  (N'ISO27002-8.8', N'8.8-GUID-01'),
  (N'ISO27002-8.8', N'8.8-PUR'),
  (N'ISO27002-8.9', N'8.9-CS'),
  (N'ISO27002-8.9', N'8.9-GUID-01'),
  (N'ISO27002-8.9', N'8.9-PUR');

-- ---------------------------------------------------------------------
-- 2. Practice matching by text (read only)
-- ---------------------------------------------------------------------
UPDATE #prac SET norm_text = LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(statement, NCHAR(13), N' '), NCHAR(10), N' '), NCHAR(9), N' '), N'    ', N' '), N'  ', N' '), N'  ', N' ')));

UPDATE p SET matched_requirement_id = m.requirement_id, match_count = m.cnt
FROM #prac p
CROSS APPLY (SELECT MIN(r.requirement_id) AS requirement_id, COUNT(*) AS cnt
             FROM GRAC_New.requirement r
             WHERE r.status = N'Active'
               AND LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(REPLACE(r.requirement_statement, NCHAR(13), N' '), NCHAR(10), N' '), NCHAR(9), N' '), N'    ', N' '), N'  ', N' '), N'  ', N' '))) = p.norm_text) m
WHERE m.cnt > 0;

BEGIN TRY
BEGIN TRAN;

-- ---------------------------------------------------------------------
-- 3. Artifact (reused if the code exists) and Release
-- ---------------------------------------------------------------------
DECLARE @artifact_id BIGINT = (SELECT TOP 1 artifact_id FROM GRAC_New.artifact WHERE artifact_code = @art_code
                               ORDER BY CASE WHEN status = N'Active' THEN 0 ELSE 1 END, artifact_id);
IF @artifact_id IS NULL
BEGIN
    INSERT GRAC_New.artifact(authority_id, artifact_name, artifact_code, description, artifact_category, industry, jurisdiction, status, entered_by, entered_dt)
    VALUES(@authority_id, N'ISO/IEC 27002:2022 — Information security, cybersecurity and privacy protection — Information security controls', @art_code, N'International standard providing information security controls and implementation guidance.',
           N'International Standard', NULL, N'International', N'Active', @by, SYSUTCDATETIME());
    SET @artifact_id = SCOPE_IDENTITY();
END

INSERT GRAC_New.release(artifact_id, version_no, effective_dt, end_dt, release_notes, status, entered_by, entered_dt)
VALUES(@artifact_id, @version, NULL, NULL, N'2022 edition. Source extraction covers controls 5.1–8.34 and supporting Annex A and Annex B structures. Effective date not populated because not established in the extraction workbook.',
       @release_status, @by, SYSUTCDATETIME());
DECLARE @release_id BIGINT = SCOPE_IDENTITY();

-- ---------------------------------------------------------------------
-- 4. Source Structure: level 1, then level 2 under it
-- ---------------------------------------------------------------------
INSERT GRAC_New.source_structure_node(release_id, parent_node_id, node_level, node_type, node_reference, node_title, description, display_order, status, entered_by, entered_dt)
SELECT @release_id, NULL, 1, n.node_type, n.node_ref, n.node_title, n.description, n.display_order, N'Active', @by, SYSUTCDATETIME()
FROM #node n WHERE n.node_level = 1;

INSERT GRAC_New.source_structure_node(release_id, parent_node_id, node_level, node_type, node_reference, node_title, description, display_order, status, entered_by, entered_dt)
SELECT @release_id, p.structure_node_id, 2, n.node_type, n.node_ref, n.node_title, n.description, n.display_order, N'Active', @by, SYSUTCDATETIME()
FROM #node n
JOIN GRAC_New.source_structure_node p ON p.release_id = @release_id AND p.node_level = 1 AND p.node_reference = n.parent_ref
WHERE n.node_level = 2;

IF (SELECT COUNT(*) FROM GRAC_New.source_structure_node WHERE release_id = @release_id) <> 103
    THROW 59204, '093: not every structure node was created.', 1;

-- ---------------------------------------------------------------------
-- 5. Source Statements
-- ---------------------------------------------------------------------
INSERT GRAC_New.framework_statement(release_id, structure_node_id, statement_reference, statement_title, statement_text, statement_type, remarks, display_order, status, entered_by, entered_dt)
SELECT @release_id, n.structure_node_id, s.stmt_ref, s.stmt_title, s.stmt_text, s.stmt_type, s.remarks, s.display_order, N'Active', @by, SYSUTCDATETIME()
FROM #stmt s
JOIN GRAC_New.source_structure_node n ON n.release_id = @release_id AND n.node_reference = s.node_ref;

UPDATE s SET framework_statement_id = fs.framework_statement_id
FROM #stmt s
JOIN GRAC_New.source_structure_node n ON n.release_id = @release_id AND n.node_reference = s.node_ref
JOIN GRAC_New.framework_statement fs ON fs.structure_node_id = n.structure_node_id AND fs.statement_reference = s.stmt_ref
                                    AND fs.release_id = @release_id AND fs.entered_by = @by;
IF EXISTS (SELECT 1 FROM #stmt WHERE framework_statement_id IS NULL)
    THROW 59205, '093: some statements did not resolve to a new row.', 1;

-- ---------------------------------------------------------------------
-- 6. Practices: reuse the text match, otherwise insert with the next PR-###
--    (same generator as 050, under UPDLOCK + HOLDLOCK)
-- ---------------------------------------------------------------------
UPDATE #prac SET requirement_id = matched_requirement_id WHERE matched_requirement_id IS NOT NULL;

DECLARE @next INT = (SELECT ISNULL(MAX(CASE WHEN requirement_code LIKE 'PR-[0-9]%'
                                           THEN TRY_CONVERT(INT, SUBSTRING(requirement_code, 4, 50)) END), 0)
                     FROM GRAC_New.requirement WITH (UPDLOCK, HOLDLOCK));
;WITH n AS (SELECT wb_code, ROW_NUMBER() OVER (ORDER BY wb_code) AS rn FROM #prac WHERE requirement_id IS NULL)
UPDATE p SET new_code = N'PR-' + FORMAT(@next + n.rn, '000')
FROM #prac p JOIN n ON n.wb_code = p.wb_code;

IF EXISTS (SELECT 1 FROM #prac p JOIN GRAC_New.requirement r ON r.requirement_code = p.new_code)
    THROW 59206, '093: a generated Practice code is already in use. Nothing was written.', 1;

INSERT GRAC_New.requirement(requirement_code, requirement_name, requirement_statement, objective, keywords, status, entered_by, entered_dt)
SELECT p.new_code, p.name, p.statement, p.objective, p.keywords, N'Active', @by, SYSUTCDATETIME()
FROM #prac p WHERE p.requirement_id IS NULL;

UPDATE p SET requirement_id = r.requirement_id
FROM #prac p JOIN GRAC_New.requirement r ON r.requirement_code = p.new_code
WHERE p.requirement_id IS NULL;
IF EXISTS (SELECT 1 FROM #prac WHERE requirement_id IS NULL)
    THROW 59207, '093: some Practices did not resolve.', 1;

-- ---------------------------------------------------------------------
-- 7. Practice -> Statement (Practices - Statement Mapping)
-- ---------------------------------------------------------------------
INSERT GRAC_New.framework_statement_requirement_map(framework_statement_id, requirement_id, status, entered_by, entered_dt)
SELECT DISTINCT s.framework_statement_id, p.requirement_id, N'Active', @by, SYSUTCDATETIME()
FROM #psm m JOIN #prac p ON p.wb_code = m.wb_code JOIN #stmt s ON s.stmt_ref = m.stmt_ref;

-- ---------------------------------------------------------------------
-- 8. Report
-- ---------------------------------------------------------------------
SELECT t.Item, t.Loaded, t.Expected, CASE WHEN t.Loaded = t.Expected THEN 'PASS' ELSE 'CHECK' END AS Result
FROM (
          SELECT 'Structure nodes' AS Item, (SELECT COUNT(*) FROM GRAC_New.source_structure_node WHERE release_id = @release_id) AS Loaded, 103 AS Expected
UNION ALL SELECT 'Statements', (SELECT COUNT(*) FROM GRAC_New.framework_statement WHERE release_id = @release_id), 362
UNION ALL SELECT 'Practices (matched + new)', (SELECT COUNT(*) FROM #prac WHERE requirement_id IS NOT NULL), 93
UNION ALL SELECT 'Practice -> Statement', (SELECT COUNT(*) FROM GRAC_New.framework_statement_requirement_map m JOIN #stmt s ON s.framework_statement_id = m.framework_statement_id), 283
) t;

SELECT CASE WHEN matched_requirement_id IS NOT NULL THEN 'Matched existing (by text)' ELSE 'Inserted new' END AS Practices, COUNT(*) AS [Count]
FROM #prac GROUP BY CASE WHEN matched_requirement_id IS NOT NULL THEN 'Matched existing (by text)' ELSE 'Inserted new' END;

SELECT p.wb_code AS WorkbookCode, p.name AS WorkbookName,
       CASE WHEN p.matched_requirement_id IS NOT NULL THEN 'Matched' ELSE 'New' END AS Result,
       r.requirement_code AS PracticeCode, r.requirement_name AS PracticeName,
       CASE WHEN p.match_count > 1 THEN CONCAT(p.match_count, ' Practices have this text; the lowest id was used') END AS Note
FROM #prac p JOIN GRAC_New.requirement r ON r.requirement_id = p.requirement_id
ORDER BY CASE WHEN p.matched_requirement_id IS NOT NULL THEN 0 ELSE 1 END, p.wb_code;

IF @commit = 1 BEGIN COMMIT; PRINT '093: ISO/IEC 27002:2022 loaded and COMMITTED.'; END
ELSE BEGIN ROLLBACK; PRINT '093: PREVIEW only -- rolled back. Set @commit = 1 to keep it.'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
END CATCH
GO
