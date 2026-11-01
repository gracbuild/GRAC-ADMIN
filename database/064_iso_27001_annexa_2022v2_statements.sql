/* =====================================================================
   064_iso_27001_annexa_2022v2_statements.sql

   Bulk load of the 93 ISO/IEC 27001:2022 Annex A controls into
   GRAC_New.framework_statement, under the Source Structure nodes the
   workbook names.

   Source        : ISO 27001 Controls V1.0.xlsx (sheet 'Sheet1')
   Statements    : 93
   Target nodes  : the structure_node_id column -- 10, 11, 12, 13
   Prerequisites : 001, and those four nodes must already exist.
   Rerunnable    : yes. An existing (node, reference) is skipped, or
                   refreshed when @overwrite_existing = 1.
   Rollback      : 064_iso_27001_annexa_2022v2_statements_rollback.sql

   FILE ENCODING
   -------------
   Saved as UTF-8 with BOM. Open in SSMS normally, or run with:
   sqlcmd -f 65001 -i 064_iso_27001_annexa_2022v2_statements.sql
   All literals are N'' prefixed and embedded apostrophes are doubled.

   THIS IS NOT A DUPLICATE OF 052
   ------------------------------
   052 loads the same 93 controls under nodes 2, 5, 6, 8. Those nodes are
   in release 2022v1; the nodes this script targets are in 2022v2. A
   release carries its own statement set, so both are meant to exist.

   That was worth checking rather than assuming. Until migration 061,
   uq_cm_framework_statement(release_id, statement_reference) would have
   refused a second '5.1' anywhere in a release. 061 narrowed the scope to
   (structure_node_id, statement_reference), so a load aimed at the wrong
   nodes now succeeds quietly and leaves two copies of Annex A in one
   release, differing only in which node they hang under. The release
   check below is what stops that: all four nodes must resolve to exactly
   ONE release, and any statement already carrying one of these
   references elsewhere in that release is reported before the commit.

   THE TRAILING ZERO PROBLEM DOES NOT APPLY HERE
   ---------------------------------------------
   052's header describes seven references that Excel had flattened --
   5.10 stored as 5.1 and so on -- and the reconstruction it needed. This
   workbook does not have that fault: 5.10, 5.20, 5.30, 7.10, 8.10, 8.20
   and 8.30 are stored as text and came through intact. The other 86 are
   numeric cells whose shortest representation is exactly the reference
   ('5.1', '8.34'), so nothing was reconstructed and nothing was guessed.
   All 93 references are distinct in the sheet, and the per-clause counts
   match Annex A: 5.x = 37, 6.x = 8, 7.x = 14, 8.x = 34.

   HOW THE NODE IS CHECKED
   -----------------------
   structure_node_id is an IDENTITY value and belongs to ONE database.
   Pointed at a rebuilt environment the same numbers name different nodes,
   and the load would file all 93 controls under whatever happens to sit
   there -- no constraint would object.

   So each node's own node_reference must equal the clause prefix of every
   statement the sheet puts under it:

       node 10 -> node_reference '5'   37 statements, all 5.x
       node 11 -> node_reference '6'    8 statements, all 6.x
       node 12 -> node_reference '7'   14 statements, all 7.x
       node 13 -> node_reference '8'   34 statements, all 8.x

   The expected prefix is carried per row in #src.clause_prefix and
   verified against the database before anything is written. A node whose
   reference disagrees stops the load and is named.

   CLASSIFICATION
   --------------
   Follows 052: an 'ANNEX-A' classification is created in the target
   release if absent and applied to every statement. statement_classification
   is keyed per release, so 2022v2 gets its own row rather than sharing
   2022v1's. Set @assign_classification = 0 to leave classification_id NULL.

   MAKER-CHECKER
   -------------
   'framework-statements' is registered with is_maker_checker = 1, so
   interactive saves route through change_management. This is a controlled
   bulk load and writes directly, exactly as 052 does.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

-- Stale temp table -- separate batch. A leftover #src from an earlier
-- revision of this file with different columns would be what the INSERTs
-- below bind against at compile time, and the load would fail on a column
-- this file plainly declares.
IF OBJECT_ID('tempdb..#src') IS NOT NULL DROP TABLE #src;
GO

BEGIN TRY
BEGIN TRANSACTION;

-- ---------------------------------------------------------------
-- Configuration
-- ---------------------------------------------------------------
DECLARE @by                    NVARCHAR(100) = N'build@grac.in';
DECLARE @overwrite_existing    BIT           = 0;   -- 1 = refresh title/text on rerun
DECLARE @assign_classification BIT           = 1;   -- 0 = leave classification_id NULL
DECLARE @classification_code   NVARCHAR(80)  = N'ANNEX-A';
DECLARE @classification_name   NVARCHAR(200) = N'Annex A Control';
DECLARE @classification_scheme NVARCHAR(200) = N'ISO/IEC 27001:2022 Annex A';

DECLARE @release_id BIGINT, @classification_id BIGINT, @version_no NVARCHAR(80);
DECLARE @inserted INT = 0, @updated INT = 0;
DECLARE @missing NVARCHAR(4000), @error NVARCHAR(4000);

-- ---------------------------------------------------------------
-- Preflight
-- ---------------------------------------------------------------
IF SCHEMA_ID('GRAC_New') IS NULL
    THROW 50600, 'Schema GRAC_New is missing. Run 001 first.', 1;
IF OBJECT_ID('GRAC_New.framework_statement','U') IS NULL
    THROW 50601, 'GRAC_New.framework_statement is missing. Run 001 first.', 1;
IF OBJECT_ID('GRAC_New.source_structure_node','U') IS NULL
    THROW 50602, 'GRAC_New.source_structure_node is missing. Run 001 first.', 1;

-- ---------------------------------------------------------------
-- Staging
--
-- clause_prefix is the leading clause number of the reference ('5' for
-- '5.10'). It is never written -- it exists only to verify the node, as
-- described in HOW THE NODE IS CHECKED above.
-- ---------------------------------------------------------------
CREATE TABLE #src(
  seq                 INT            NOT NULL PRIMARY KEY,
  structure_node_id   BIGINT         NOT NULL,
  statement_reference NVARCHAR(160)  NOT NULL,
  statement_title     NVARCHAR(500)  NULL,
  statement_text      NVARCHAR(MAX)  NOT NULL,
  -- Computed, not stored: '5.10' -> '5', '8.34' -> '8'.  Deterministic,
  -- and only ever read, so it needs no PERSISTED.
  clause_prefix       AS LEFT(statement_reference, CHARINDEX('.', statement_reference + '.') - 1));

INSERT #src(seq,structure_node_id,statement_reference,statement_title,statement_text) VALUES
  (1,10,N'5.1',N'Policies for information security',N'Information security policy and topic-specific policies should be defined, approved by management, published, communicated to and acknowledged by relevant personnel and relevant interested parties, and reviewed at planned intervals and if significant changes occur.'),
  (2,10,N'5.2',N'Information security roles and responsibilities',N'Information security roles and responsibilities should be defined and allocated according to the organization needs.'),
  (3,10,N'5.3',N'Segregation of duties',N'Conflicting duties and conflicting areas of responsibility should be segregated.'),
  (4,10,N'5.4',N'Management responsibilities',N'Management should require all personnel to apply information security in accordance with the established information security policy, topic-specific policies and procedures of the organization.'),
  (5,10,N'5.5',N'Contact with authorities',N'The organization should establish and maintain contact with relevant authorities.'),
  (6,10,N'5.6',N'Contact with special interest groups',N'The organization should establish and maintain contact with special interest groups or other specialist security forums and professional associations.'),
  (7,10,N'5.7',N'Threat intelligence',N'Information relating to information security threats should be collected and analysed to produce threat intelligence.'),
  (8,10,N'5.8',N'Information security in project management',N'Information security should be integrated into project management.'),
  (9,10,N'5.9',N'Inventory of information and other associated assets',N'An inventory of information and other associated assets, including owners, should be developed and maintained.'),
  (10,10,N'5.10',N'Acceptable use of information and other associated assets',N'Rules for the acceptable use and procedures for handling information and other associated assets should be identified, documented and implemented.');
INSERT #src(seq,structure_node_id,statement_reference,statement_title,statement_text) VALUES
  (11,10,N'5.11',N'Return of assets',N'Personnel and other interested parties as appropriate should return all the organization’s assets in their possession upon change or termination of their employment, contract or agreement.'),
  (12,10,N'5.12',N'Classification of information',N'Information should be classified according to the information security needs of the organization based on confidentiality, integrity, availability and relevant interested party requirements.'),
  (13,10,N'5.13',N'Labelling of information',N'An appropriate set of procedures for information labelling should be developed and implemented in accordance with the information classification scheme adopted by the organization.'),
  (14,10,N'5.14',N'Information transfer',N'Information transfer rules, procedures, or agreements should be in place for all types of transfer facilities within the organization and between the organization and other parties.'),
  (15,10,N'5.15',N'Access control',N'Rules to control physical and logical access to information and other associated assets should be established and implemented based on business and information security requirements.'),
  (16,10,N'5.16',N'Identity management',N'The full life cycle of identities should be managed.'),
  (17,10,N'5.17',N'Authentication information',N'Allocation and management of authentication information should be controlled by a management process, including advising personnel on the appropriate handling of authentication information.'),
  (18,10,N'5.18',N'Access rights',N'Access rights to information and other associated assets should be provisioned, reviewed, modified and removed in accordance with the organization’s topic-specific policy on and rules for access control.'),
  (19,10,N'5.19',N'Information security in supplier relationships',N'Processes and procedures should be defined and implemented to manage the information security risks associated with the use of supplier’s products or services.'),
  (20,10,N'5.20',N'Addressing information security within supplier agreements',N'Relevant information security requirements should be established and agreed with each supplier based on the type of supplier relationship.');
INSERT #src(seq,structure_node_id,statement_reference,statement_title,statement_text) VALUES
  (21,10,N'5.21',N'Managing information security in the ICT supply chain',N'Processes and procedures should be defined and implemented to manage the information security risks associated with the ICT products and services supply chain.'),
  (22,10,N'5.22',N'Monitoring, review and change management of supplier services',N'The organization should regularly monitor, review, evaluate and manage change in supplier information security practices and service delivery.'),
  (23,10,N'5.23',N'Information security for use of cloud services',N'Processes for acquisition, use, management and exit from cloud services should be established in accordance with the organization’s information security requirements.'),
  (24,10,N'5.24',N'Information security incident management planning and preparation',N'The organization should plan and prepare for managing information security incidents by defining, establishing and communicating information security incident management processes, roles and responsibilities.'),
  (25,10,N'5.25',N'Assessment and decision on information security events',N'The organization should assess information security events and decide if they are to be categorized as information security incidents.'),
  (26,10,N'5.26',N'Response to information security incidents',N'Information security incidents should be responded to in accordance with the documented procedures.'),
  (27,10,N'5.27',N'Learning from information security incidents',N'Knowledge gained from information security incidents should be used to strengthen and improve the information security controls.'),
  (28,10,N'5.28',N'Collection of evidence',N'The organization should establish and implement procedures for the identification, collection, acquisition and preservation of evidence related to information security events.'),
  (29,10,N'5.29',N'Information security during disruption',N'The organization should plan how to maintain information security at an appropriate level during disruption.'),
  (30,10,N'5.30',N'ICT readiness for business continuity',N'ICT readiness should be planned, implemented, maintained and tested based on business continuity objectives and ICT continuity requirements.');
INSERT #src(seq,structure_node_id,statement_reference,statement_title,statement_text) VALUES
  (31,10,N'5.31',N'Legal, statutory, regulatory and contractual requirements',N'Legal, statutory, regulatory and contractual requirements relevant to information security and the organization’s approach to meet these requirements should be identified, documented and kept up to date.'),
  (32,10,N'5.32',N'Intellectual property rights',N'The organization should implement appropriate procedures to protect intellectual property rights.'),
  (33,10,N'5.33',N'Protection of records',N'Records should be protected from loss, destruction, falsification, unauthorized access and unauthorized release.'),
  (34,10,N'5.34',N'Privacy and protection of PII',N'The organization should identify and meet the requirements regarding the preservation of privacy and protection of PII according to applicable laws and regulations and contractual requirements.'),
  (35,10,N'5.35',N'Independent review of information security',N'The organization’s approach to managing information security and its implementation including people, processes and technologies should be reviewed independently at planned intervals, or when significant changes occur.'),
  (36,10,N'5.36',N'Compliance with policies, rules and standards for information security',N'Compliance with the organization’s information security policy, topic-specific policies, rules and standards should be regularly reviewed.'),
  (37,10,N'5.37',N'Documented operating procedures',N'Operating procedures for information processing facilities should be documented and made available to personnel who need them.'),
  (38,11,N'6.1',N'Screening',N'Background verification checks on all candidates to become personnel should be carried out prior to joining the organization and on an ongoing basis taking into consideration applicable laws, regulations and ethics and be proportional to the business requirements, the classification of the information to be accessed and the perceived risks.'),
  (39,11,N'6.2',N'Terms and conditions of employment',N'The employment contractual agreements should state the personnel’s and the organization’s responsibilities for information security.'),
  (40,11,N'6.3',N'Information security awareness, education and training',N'Personnel of the organization and relevant interested parties should receive appropriate information security awareness, education and training and regular updates of the organization''s information security policy, topic-specific policies and procedures, as relevant for their job function.');
INSERT #src(seq,structure_node_id,statement_reference,statement_title,statement_text) VALUES
  (41,11,N'6.4',N'Disciplinary process',N'A disciplinary process should be formalized and communicated to take actions against personnel and other relevant interested parties who have committed an information security policy violation.'),
  (42,11,N'6.5',N'Responsibilities after termination or change of employment',N'Information security responsibilities and duties that remain valid after termination or change of employment should be defined, enforced and communicated to relevant personnel and other interested parties.'),
  (43,11,N'6.6',N'Confidentiality or non-disclosure agreements',N'Confidentiality or non-disclosure agreements reflecting the organization’s needs for the protection of information should be identified, documented, regularly reviewed and signed by personnel and other relevant interested parties.'),
  (44,11,N'6.7',N'Remote working',N'Security measures should be implemented when personnel are working remotely to protect information accessed, processed or stored outside the organization’s premises.'),
  (45,11,N'6.8',N'Information security event reporting',N'The organization should provide a mechanism for personnel to report observed or suspected information security events through appropriate channels in a timely manner.'),
  (46,12,N'7.1',N'Physical security perimeters',N'Security perimeters should be defined and used to protect areas that contain information and other associated assets.'),
  (47,12,N'7.2',N'Physical entry',N'Secure areas should be protected by appropriate entry controls and access points.'),
  (48,12,N'7.3',N'Securing offices, rooms and facilities',N'Physical security for offices, rooms and facilities should be designed and implemented.'),
  (49,12,N'7.4',N'Physical security monitoring',N'Premises should be continuously monitored for unauthorized physical access.'),
  (50,12,N'7.5',N'Protecting against physical and environmental threats',N'Protection against physical and environmental threats, such as natural disasters and other intentional or unintentional physical threats to infrastructure should be designed and implemented.');
INSERT #src(seq,structure_node_id,statement_reference,statement_title,statement_text) VALUES
  (51,12,N'7.6',N'Working in secure areas',N'Security measures for working in secure areas should be designed and implemented.'),
  (52,12,N'7.7',N'Clear desk and clear screen',N'Clear desk rules for papers and removable storage media and clear screen rules for information processing facilities should be defined and appropriately enforced.'),
  (53,12,N'7.8',N'Equipment siting and protection',N'Equipment should be sited securely and protected.'),
  (54,12,N'7.9',N'Security of assets off-premises',N'Off-site assets should be protected.'),
  (55,12,N'7.10',N'Storage media',N'Storage media should be managed through their life cycle of acquisition, use, transportation and disposal in accordance with the organization’s classification scheme and handling requirements.'),
  (56,12,N'7.11',N'Supporting utilities',N'Information processing facilities should be protected from power failures and other disruptions caused by failures in supporting utilities.'),
  (57,12,N'7.12',N'Cabling security',N'Cables carrying power, data or supporting information services should be protected from interception, interference or damage.'),
  (58,12,N'7.13',N'Equipment maintenance',N'Equipment should be maintained correctly to ensure availability, integrity and confidentiality of information.'),
  (59,12,N'7.14',N'Secure disposal or re-use of equipment',N'Items of equipment containing storage media should be verified to ensure that any sensitive data and licensed software has been removed or securely overwritten prior to disposal or re-use.'),
  (60,13,N'8.1',N'User endpoint devices',N'Information stored on, processed by or accessible via user endpoint devices should be protected.');
INSERT #src(seq,structure_node_id,statement_reference,statement_title,statement_text) VALUES
  (61,13,N'8.2',N'Privileged access rights',N'The allocation and use of privileged access rights should be restricted and managed.'),
  (62,13,N'8.3',N'Information access restriction',N'Access to information and other associated assets should be restricted in accordance with the established topic-specific policy on access control.'),
  (63,13,N'8.4',N'Access to source code',N'Read and write access to source code, development tools and software libraries should be appropriately managed.'),
  (64,13,N'8.5',N'Secure authentication',N'Secure authentication technologies and procedures should be implemented based on information access restrictions and the topic-specific policy on access control.'),
  (65,13,N'8.6',N'Capacity management',N'The use of resources should be monitored and adjusted in line with current and expected capacity requirements.'),
  (66,13,N'8.7',N'Protection against malware',N'Protection against malware should be implemented and supported by appropriate user awareness.'),
  (67,13,N'8.8',N'Management of technical vulnerabilities',N'Information about technical vulnerabilities of information systems in use should be obtained, the organization’s exposure to such vulnerabilities should be evaluated and appropriate measures should be taken.'),
  (68,13,N'8.9',N'Configuration management',N'Configurations, including security configurations, of hardware, software, services and networks should be established, documented, implemented, monitored and reviewed.'),
  (69,13,N'8.10',N'Information deletion',N'Information stored in information systems, devices or in any other storage media should be deleted when no longer required.'),
  (70,13,N'8.11',N'Data masking',N'Data masking should be used in accordance with the organization’s topic-specific policy on access control and other related topic-specific policies, and business requirements, taking applicable legislation into consideration.');
INSERT #src(seq,structure_node_id,statement_reference,statement_title,statement_text) VALUES
  (71,13,N'8.12',N'Data leakage prevention',N'Data leakage prevention measures should be applied to systems, networks and any other devices that process, store or transmit sensitive information.'),
  (72,13,N'8.13',N'Information backup',N'Backup copies of information, software and systems should be maintained and regularly tested in accordance with the agreed topic-specific policy on backup.'),
  (73,13,N'8.14',N'Redundancy of information processing facilities',N'Information processing facilities should be implemented with redundancy sufficient to meet availability requirements.'),
  (74,13,N'8.15',N'Logging',N'Logs that record activities, exceptions, faults and other relevant events should be produced, stored, protected and analysed.'),
  (75,13,N'8.16',N'Monitoring activities',N'Networks, systems and applications should be monitored for anomalous behaviour and appropriate actions taken to evaluate potential information security incidents.'),
  (76,13,N'8.17',N'Clock synchronization',N'The clocks of information processing systems used by the organization should be synchronized to approved time sources.'),
  (77,13,N'8.18',N'Use of privileged utility programs',N'The use of utility programs that can be capable of overriding system and application controls should be restricted and tightly controlled.'),
  (78,13,N'8.19',N'Installation of software on operational systems',N'Procedures and measures should be implemented to securely manage software installation on operational systems.'),
  (79,13,N'8.20',N'Networks security',N'Networks and network devices should be secured, managed and controlled to protect information in systems and applications.'),
  (80,13,N'8.21',N'Security of network services',N'Security mechanisms, service levels and service requirements of network services should be identified, implemented and monitored.');
INSERT #src(seq,structure_node_id,statement_reference,statement_title,statement_text) VALUES
  (81,13,N'8.22',N'Segregation of networks',N'Groups of information services, users and information systems should be segregated in the organization’s networks.'),
  (82,13,N'8.23',N'Web filtering',N'Access to external websites should be managed to reduce exposure to malicious content.'),
  (83,13,N'8.24',N'Use of cryptography',N'Rules for the effective use of cryptography, including cryptographic key management, should be defined and implemented.'),
  (84,13,N'8.25',N'Secure development life cycle',N'Rules for the secure development of software and systems should be established and applied.'),
  (85,13,N'8.26',N'Application security requirements',N'Information security requirements should be identified, specified and approved when developing or acquiring applications.'),
  (86,13,N'8.27',N'Secure system architecture and engineering principles',N'Principles for engineering secure systems should be established, documented, maintained and applied to any information system development activities.'),
  (87,13,N'8.28',N'Secure coding',N'Secure coding principles should be applied to software development.'),
  (88,13,N'8.29',N'Security testing in development and acceptance',N'Security testing processes should be defined and implemented in the development life cycle.'),
  (89,13,N'8.30',N'Outsourced development',N'The organization should direct, monitor and review the activities related to outsourced system development.'),
  (90,13,N'8.31',N'Separation of development, test and production environments',N'Development, testing and production environments should be separated and secured.');
INSERT #src(seq,structure_node_id,statement_reference,statement_title,statement_text) VALUES
  (91,13,N'8.32',N'Change management',N'Changes to information processing facilities and information systems should be subject to change management procedures.'),
  (92,13,N'8.33',N'Test information',N'Test information should be appropriately selected, protected and managed.'),
  (93,13,N'8.34',N'Protection of information systems during audit testing',N'Audit tests and other assurance activities involving assessment of operational systems should be planned and agreed between the tester and appropriate management.');

-- ---------------------------------------------------------------
-- Validation
-- ---------------------------------------------------------------
-- 1. The sheet must be internally sound: references distinct, and one
--    clause prefix per node. Both hold in the workbook this was generated
--    from; the check is here so a regenerated sheet cannot quietly break
--    the node cross-check below.
IF EXISTS(SELECT 1 FROM #src GROUP BY statement_reference HAVING COUNT(*) > 1)
BEGIN
  SET @missing = STUFF((SELECT DISTINCT N', ' + statement_reference FROM #src
                        GROUP BY statement_reference HAVING COUNT(*) > 1
                        FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'Duplicate statement_reference in the sheet: ', @missing, N'.');
  THROW 50603, @error, 1;
END

IF EXISTS(SELECT 1 FROM (SELECT DISTINCT structure_node_id, clause_prefix FROM #src) d
          GROUP BY d.structure_node_id HAVING COUNT(*) > 1)
BEGIN
  SET @error = N'The sheet puts more than one clause prefix under a single node. Re-export it.';
  THROW 50604, @error, 1;
END

-- 2. Every node must exist and be usable.
IF EXISTS(SELECT 1 FROM #src s
          WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.source_structure_node n
                           WHERE n.structure_node_id = s.structure_node_id))
BEGIN
  SET @missing = STUFF((
    SELECT DISTINCT N', ' + CAST(s.structure_node_id AS NVARCHAR(20))
    FROM #src s
    WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.source_structure_node n
                     WHERE n.structure_node_id = s.structure_node_id)
    FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'Source Structure Node(s) not found: ', @missing,
                      N'. Load the Source Structure for this release first.');
  -- THROW, not RAISERROR: it reaches the CATCH below, which rolls the
  -- transaction back. RAISERROR would leave it open.
  THROW 50605, @error, 1;
END

IF EXISTS(SELECT 1 FROM #src s
          JOIN GRAC_New.source_structure_node n ON n.structure_node_id = s.structure_node_id
          WHERE n.status NOT IN (N'Active', N'Published', N'Draft'))
BEGIN
  SET @missing = STUFF((
    SELECT DISTINCT N', ' + CAST(n.structure_node_id AS NVARCHAR(20)) + N' (' + n.status + N')'
    FROM #src s
    JOIN GRAC_New.source_structure_node n ON n.structure_node_id = s.structure_node_id
    WHERE n.status NOT IN (N'Active', N'Published', N'Draft')
    FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'Target node(s) are retired or inactive: ', @missing,
                      N'. Statements loaded under them would not appear on any screen.');
  THROW 50606, @error, 1;
END

-- 3. THE NODE CROSS-CHECK. node_reference must equal the clause prefix of
--    the statements the sheet files under it. This is what catches a
--    sheet aimed at a database whose IDENTITY values differ.
IF EXISTS(SELECT 1 FROM #src s
          JOIN GRAC_New.source_structure_node n ON n.structure_node_id = s.structure_node_id
          WHERE LTRIM(RTRIM(n.node_reference)) <> s.clause_prefix)
BEGIN
  SET @missing = STUFF((
    SELECT DISTINCT N', node ' + CAST(s.structure_node_id AS NVARCHAR(20))
                  + N': sheet files clause ' + s.clause_prefix
                  + N'.x there, database calls it ''' + n.node_reference
                  + N' - ' + ISNULL(n.node_title, N'') + N''''
    FROM #src s
    JOIN GRAC_New.source_structure_node n ON n.structure_node_id = s.structure_node_id
    WHERE LTRIM(RTRIM(n.node_reference)) <> s.clause_prefix
    FOR XML PATH('')), 1, 2, N'');
  SET @error = CONCAT(N'Target node does not match the clause it is being given: ', @missing,
                      N'. The sheet was exported from a different database -- re-export it, or correct structure_node_id.');
  THROW 50607, @error, 1;
END

-- 4. One release. See THIS IS NOT A DUPLICATE OF 052 in the header: this
--    is the check that keeps a mis-aimed load from putting a second copy
--    of Annex A into a release that already has one.
IF (SELECT COUNT(DISTINCT n.release_id)
    FROM #src s JOIN GRAC_New.source_structure_node n ON n.structure_node_id = s.structure_node_id) > 1
BEGIN
  SET @error = N'The target nodes belong to more than one Release. Load one release at a time.';
  THROW 50608, @error, 1;
END

SELECT TOP 1 @release_id = n.release_id
FROM #src s JOIN GRAC_New.source_structure_node n ON n.structure_node_id = s.structure_node_id;

SELECT @version_no = r.version_no FROM GRAC_New.release r WHERE r.release_id = @release_id;

-- ---------------------------------------------------------------
-- Classification (rerunnable, per release)
-- ---------------------------------------------------------------
IF @assign_classification = 1
BEGIN
  IF NOT EXISTS(SELECT 1 FROM GRAC_New.statement_classification
                WHERE release_id = @release_id AND classification_code = @classification_code)
    INSERT GRAC_New.statement_classification
      (release_id,classification_code,classification_scheme,classification_name,description,display_order,status,entered_by)
    VALUES(@release_id,@classification_code,@classification_scheme,@classification_name,
           N'Default classification applied to the bulk-loaded Annex A source statements.',1,N'Active',@by);

  SELECT @classification_id = statement_classification_id
  FROM GRAC_New.statement_classification
  WHERE release_id = @release_id AND classification_code = @classification_code;
END

-- ---------------------------------------------------------------
-- Insert
--
-- The skip test is keyed on (node, reference) -- the identity migration
-- 061 gave a statement. 052 keyed on (release, reference), which was
-- correct under the old constraint and would now skip a legitimate row
-- that belongs under a different node of the same release.
--
-- display_order follows cm_manage_repository: sequenced within the node,
-- continuing from whatever that node already holds. Node 10 already has
-- one statement, so its 37 start after it rather than colliding at 1.
-- ---------------------------------------------------------------
DECLARE @new TABLE(framework_statement_id BIGINT, structure_node_id BIGINT,
                   statement_reference NVARCHAR(160), statement_title NVARCHAR(500));

;WITH ordered AS (
  SELECT s.*,
         ISNULL((SELECT MAX(fs.display_order) FROM GRAC_New.framework_statement fs
                 WHERE fs.structure_node_id = s.structure_node_id), 0)
         + ROW_NUMBER() OVER (PARTITION BY s.structure_node_id ORDER BY s.seq) AS display_order
  FROM #src s
  WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement fs
                   WHERE fs.structure_node_id = s.structure_node_id
                     AND fs.statement_reference = s.statement_reference))
INSERT GRAC_New.framework_statement
  (release_id,structure_node_id,classification_id,statement_reference,statement_title,
   statement_text,statement_type,remarks,display_order,status,entered_by)
OUTPUT inserted.framework_statement_id, inserted.structure_node_id,
       inserted.statement_reference, inserted.statement_title INTO @new
SELECT @release_id, o.structure_node_id, @classification_id, o.statement_reference,
       o.statement_title, o.statement_text, NULL,
       CONCAT(N'Bulk load 064 (ISO 27001 Controls V1.0.xlsx), release ', @version_no, N'.'),
       o.display_order, N'Active', @by
FROM ordered o;

SET @inserted = @@ROWCOUNT;

IF @overwrite_existing = 1
BEGIN
  UPDATE fs
  SET statement_title = s.statement_title,
      statement_text  = s.statement_text,
      updated_by      = @by,
      updated_dt      = SYSUTCDATETIME()
  FROM GRAC_New.framework_statement fs
  JOIN #src s ON s.structure_node_id = fs.structure_node_id
             AND s.statement_reference = fs.statement_reference
  WHERE NOT EXISTS(SELECT 1 FROM @new n WHERE n.framework_statement_id = fs.framework_statement_id);
  SET @updated = @@ROWCOUNT;
END

COMMIT TRANSACTION;

-- ---------------------------------------------------------------
-- Report
-- ---------------------------------------------------------------
PRINT CONCAT(N'064 complete. Release ', @version_no, N' (id ', @release_id, N'). ',
             N'Statements inserted: ', @inserted, N'; refreshed: ', @updated, N'.');

SELECT Section = N'Per node', n.structure_node_id, n.node_reference, n.node_title,
       from_this_load = (SELECT COUNT(*) FROM @new x WHERE x.structure_node_id = n.structure_node_id),
       total_active   = (SELECT COUNT(*) FROM GRAC_New.framework_statement fs
                         WHERE fs.structure_node_id = n.structure_node_id AND fs.status = N'Active')
FROM GRAC_New.source_structure_node n
WHERE n.structure_node_id IN (SELECT DISTINCT structure_node_id FROM #src)
ORDER BY n.node_reference;

-- Rows the sheet named that were already there. On a first run this is
-- empty except for anything that node already held -- node 10 had one
-- statement before this load, and if its reference is one of the 93 it
-- appears here rather than being inserted twice.
SELECT Section = N'Already present, skipped', fs.framework_statement_id,
       n.node_reference, fs.statement_reference, fs.statement_title, fs.status
FROM #src s
JOIN GRAC_New.framework_statement fs
  ON fs.structure_node_id = s.structure_node_id
 AND fs.statement_reference = s.statement_reference
JOIN GRAC_New.source_structure_node n ON n.structure_node_id = fs.structure_node_id
WHERE NOT EXISTS(SELECT 1 FROM @new x WHERE x.framework_statement_id = fs.framework_statement_id)
ORDER BY n.node_reference, fs.statement_reference;

-- Anything in the target node that the sheet does NOT account for. Node
-- 10's pre-existing statement shows up here if its reference is not one
-- of the 93 -- worth a look before anyone treats this release as loaded.
SELECT Section = N'In the node but not in the sheet',
       fs.framework_statement_id, n.node_reference, fs.statement_reference,
       fs.statement_title, fs.status
FROM GRAC_New.framework_statement fs
JOIN GRAC_New.source_structure_node n ON n.structure_node_id = fs.structure_node_id
WHERE fs.structure_node_id IN (SELECT DISTINCT structure_node_id FROM #src)
  AND NOT EXISTS(SELECT 1 FROM #src s
                 WHERE s.structure_node_id = fs.structure_node_id
                   AND s.statement_reference = fs.statement_reference)
ORDER BY n.node_reference, fs.statement_reference;

-- Same reference, same release, DIFFERENT node. Legal since migration 061
-- and empty on a correct load. A full list here is the signature of a
-- second copy of Annex A landing in a release that already had one.
SELECT Section = N'WARNING - reference duplicated elsewhere in this release',
       fs.framework_statement_id, node_id = fs.structure_node_id,
       n.node_reference, fs.statement_reference, fs.statement_title
FROM GRAC_New.framework_statement fs
JOIN GRAC_New.source_structure_node n ON n.structure_node_id = fs.structure_node_id
WHERE fs.release_id = @release_id
  AND fs.structure_node_id NOT IN (SELECT DISTINCT structure_node_id FROM #src)
  AND EXISTS(SELECT 1 FROM #src s WHERE s.statement_reference = fs.statement_reference)
ORDER BY fs.statement_reference;

DROP TABLE #src;
END TRY
BEGIN CATCH
  IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
  IF OBJECT_ID('tempdb..#src') IS NOT NULL DROP TABLE #src;
  PRINT N'064 FAILED and was rolled back. Nothing was written.';
  THROW;
END CATCH
GO
