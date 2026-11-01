/* =====================================================================
   066_iso27001_v10_source_statements.sql

   Bulk load of the ISO/IEC 27001:2022 Annex A source statements into
   GRAC_New.framework_statement, for the release the Source Structure
   nodes below belong to.

   Source        : ISO 27001 Controls V1.0 (1).xlsx, sheet 'Sheet1'
   Statements    : 93
   Prerequisites : 001 (schema), and the four Source Structure nodes
                   referenced by the sheet must already exist.
   Rerunnable    : yes.  An existing (release_id, statement_reference) row
                   is skipped, or refreshed when @overwrite_existing = 1.
   Rollback      : 066_iso27001_v10_source_statements_rollback.sql

   FILE ENCODING
   -------------
   Saved as UTF-8 with BOM.  Several statements contain U+2019 (right
   single quotation mark, as in "organization's").  Open in SSMS
   normally, or run with: sqlcmd -f 65001 -i 066_iso27001_v10_source_statements.sql
   All literals are N'' prefixed and embedded apostrophes are doubled.

   THIS IS A SECOND RELEASE, NOT A REPLACEMENT FOR 052
   ---------------------------------------------------
   052 loaded the same 93 Annex A controls against an earlier Source
   Structure, and 060-065 mapped 1,218 Practices and 12,071 Obligations
   onto the framework_statement_id values it produced.  Nothing here
   touches those rows.

   framework_statement carries UNIQUE(release_id, statement_reference), so
   the two loads coexist only because they sit in different releases.  The
   release is not hard-coded -- it is read from the Source Structure nodes
   the sheet names (see below), and validation step 3 stops the load if
   that release already holds any of these 93 references.  So running this
   against 052's release is refused rather than half-applied.

   NO TRAILING-ZERO CORRECTION IS NEEDED
   -------------------------------------
   052's header documents seven references Excel had mangled into
   duplicates -- 5.10 stored as 5.1, 5.20 as 5.2, and so on -- which that
   script had to rebuild from each control's ordinal position.

   This workbook does not have that problem.  The seven references ending
   in a zero are stored as TEXT cells; only the 86 that end in a non-zero
   digit are numbers, and those lose nothing on conversion.  The generator
   asserted the full set against ISO/IEC 27001:2022 Annex A before writing
   this file -- 5.1-5.37, 6.1-6.8, 7.1-7.14, 8.1-8.34, 93 references, no
   duplicates -- and validation steps 1 and 2 re-prove the counts here.

   HOW THE SOURCE STRUCTURE NODE IS RESOLVED
   -----------------------------------------
   The sheet's first column carries the real
   GRAC_New.source_structure_node key, already filled in.  It is the
   authoritative link and this script uses it directly:
   @resolve_by_node_id = 1 (the default).

       5.x   ->  node 152   37 statements
       6.x   ->  node 153    8 statements
       7.x   ->  node 154   14 statements
       8.x   ->  node 155   34 statements

   Every row is still cross-checked.  The clause parsed from
   statement_reference -- the part before the first dot, so '8.30' -> '8'
   -- must equal the node_reference of the row that ID resolves to.  Any
   disagreement aborts the whole load and lists every offending pair.

   That check is the point.  structure_node_id is an IDENTITY column, so
   its values belong to ONE database.  Run this script against a different
   environment -- a rebuilt UAT, a fresh developer instance, a structure
   reloaded in another order -- and the same IDs will name different
   clauses.  Without the cross-check the load would succeed and silently
   file 34 Technological controls under People, which no constraint would
   catch and no screen would make obvious.

   For such an environment set @resolve_by_node_id = 0.  The script then
   matches each row's clause against source_structure_node.node_reference
   within the resolved release and ignores the sheet's ids entirely.  In
   that mode @release_id must be set by hand, because the ids are what
   would otherwise identify the release.

   NOT LOADED FROM THE SHEET
   -------------------------
   'Customer Demo Selection'  : 32 of the 93 rows carry 'Yes'.
                                framework_statement has no column for it
                                and the column is deliberately NOT loaded.
                                The demo subset stays in the spreadsheet.
   statement_type             : left NULL.  The field was removed from the
                                Statement form; the column remains for
                                historic values only.
   purpose / objective        : this workbook has no purpose column, so
                                remarks carries only the load provenance.
                                (052's sheet did have one.)
   classification             : the sheet carries none, so the script
                                ensures one default classification exists
                                for the release and assigns it.  Change
                                @classification_* below, or set
                                @assign_classification = 0 to leave it NULL.

   MAKER-CHECKER
   -------------
   'framework-statements' is registered with is_maker_checker = 1, so
   interactive saves route through change_management.  This script is a
   controlled bulk load and writes directly, exactly as 052 does.  An
   audit_trace row is written per inserted statement so the load is
   visible in the trail.
   ===================================================================== */

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

-- ---------------------------------------------------------------
-- Clear stale temp tables -- SEPARATE BATCH, ON PURPOSE
--
-- # temp tables live for the whole session, not the script.  If an
-- earlier run of a different revision of this file left #src behind with
-- different columns, SQL Server binds the INSERT below against THAT
-- table when it compiles the batch -- before the CREATE TABLE has had a
-- chance to run -- and the load dies with "Invalid column name" on a
-- column this file plainly declares.
-- ---------------------------------------------------------------
IF OBJECT_ID('tempdb..#src')  IS NOT NULL DROP TABLE #src;
IF OBJECT_ID('tempdb..#node') IS NOT NULL DROP TABLE #node;
GO

CREATE TABLE #src(
    seq                 INT            NOT NULL PRIMARY KEY,
    sheet_node_id       BIGINT         NOT NULL,
    statement_reference NVARCHAR(160)  NOT NULL,
    statement_title     NVARCHAR(500)  NULL,
    statement_text      NVARCHAR(MAX)  NOT NULL,
    clause              AS (LEFT(statement_reference,
                                 CHARINDEX(N'.', statement_reference + N'.') - 1)) PERSISTED);

-- #node is CREATEd here, not built with SELECT ... INTO further down.
--
-- The node is resolved in one of two mutually exclusive branches, and
-- SQL Server compiles the WHOLE batch before it runs any of it: two
-- SELECT ... INTO #node statements, even in opposite arms of the same
-- IF/ELSE, are two creates of one name and the batch fails on
--     Msg 2714 ... There is already an object named '#node'
-- before a single row is read.  Creating it once and INSERTing into it
-- from each branch is what makes the IF/ELSE legal.
CREATE TABLE #node(
    seq               INT    NOT NULL PRIMARY KEY,
    structure_node_id BIGINT NOT NULL);
GO

-- ---------------------------------------------------------------
-- Staged sheet rows
-- ---------------------------------------------------------------
INSERT #src(seq,sheet_node_id,statement_reference,statement_title,statement_text) VALUES
(1,152,N'5.1',N'Policies for information security',N'Information security policy and topic-specific policies should be defined, approved by management, published, communicated to and acknowledged by relevant personnel and relevant interested parties, and reviewed at planned intervals and if significant changes occur.'),
(2,152,N'5.2',N'Information security roles and responsibilities',N'Information security roles and responsibilities should be defined and allocated according to the organization needs.'),
(3,152,N'5.3',N'Segregation of duties',N'Conflicting duties and conflicting areas of responsibility should be segregated.'),
(4,152,N'5.4',N'Management responsibilities',N'Management should require all personnel to apply information security in accordance with the established information security policy, topic-specific policies and procedures of the organization.'),
(5,152,N'5.5',N'Contact with authorities',N'The organization should establish and maintain contact with relevant authorities.'),
(6,152,N'5.6',N'Contact with special interest groups',N'The organization should establish and maintain contact with special interest groups or other specialist security forums and professional associations.'),
(7,152,N'5.7',N'Threat intelligence',N'Information relating to information security threats should be collected and analysed to produce threat intelligence.'),
(8,152,N'5.8',N'Information security in project management',N'Information security should be integrated into project management.'),
(9,152,N'5.9',N'Inventory of information and other associated assets',N'An inventory of information and other associated assets, including owners, should be developed and maintained.'),
(10,152,N'5.10',N'Acceptable use of information and other associated assets',N'Rules for the acceptable use and procedures for handling information and other associated assets should be identified, documented and implemented.'),
(11,152,N'5.11',N'Return of assets',N'Personnel and other interested parties as appropriate should return all the organization’s assets in their possession upon change or termination of their employment, contract or agreement.'),
(12,152,N'5.12',N'Classification of information',N'Information should be classified according to the information security needs of the organization based on confidentiality, integrity, availability and relevant interested party requirements.'),
(13,152,N'5.13',N'Labelling of information',N'An appropriate set of procedures for information labelling should be developed and implemented in accordance with the information classification scheme adopted by the organization.'),
(14,152,N'5.14',N'Information transfer',N'Information transfer rules, procedures, or agreements should be in place for all types of transfer facilities within the organization and between the organization and other parties.'),
(15,152,N'5.15',N'Access control',N'Rules to control physical and logical access to information and other associated assets should be established and implemented based on business and information security requirements.'),
(16,152,N'5.16',N'Identity management',N'The full life cycle of identities should be managed.'),
(17,152,N'5.17',N'Authentication information',N'Allocation and management of authentication information should be controlled by a management process, including advising personnel on the appropriate handling of authentication information.'),
(18,152,N'5.18',N'Access rights',N'Access rights to information and other associated assets should be provisioned, reviewed, modified and removed in accordance with the organization’s topic-specific policy on and rules for access control.'),
(19,152,N'5.19',N'Information security in supplier relationships',N'Processes and procedures should be defined and implemented to manage the information security risks associated with the use of supplier’s products or services.'),
(20,152,N'5.20',N'Addressing information security within supplier agreements',N'Relevant information security requirements should be established and agreed with each supplier based on the type of supplier relationship.'),
(21,152,N'5.21',N'Managing information security in the ICT supply chain',N'Processes and procedures should be defined and implemented to manage the information security risks associated with the ICT products and services supply chain.'),
(22,152,N'5.22',N'Monitoring, review and change management of supplier services',N'The organization should regularly monitor, review, evaluate and manage change in supplier information security practices and service delivery.'),
(23,152,N'5.23',N'Information security for use of cloud services',N'Processes for acquisition, use, management and exit from cloud services should be established in accordance with the organization’s information security requirements.'),
(24,152,N'5.24',N'Information security incident management planning and preparation',N'The organization should plan and prepare for managing information security incidents by defining, establishing and communicating information security incident management processes, roles and responsibilities.'),
(25,152,N'5.25',N'Assessment and decision on information security events',N'The organization should assess information security events and decide if they are to be categorized as information security incidents.'),
(26,152,N'5.26',N'Response to information security incidents',N'Information security incidents should be responded to in accordance with the documented procedures.'),
(27,152,N'5.27',N'Learning from information security incidents',N'Knowledge gained from information security incidents should be used to strengthen and improve the information security controls.'),
(28,152,N'5.28',N'Collection of evidence',N'The organization should establish and implement procedures for the identification, collection, acquisition and preservation of evidence related to information security events.'),
(29,152,N'5.29',N'Information security during disruption',N'The organization should plan how to maintain information security at an appropriate level during disruption.'),
(30,152,N'5.30',N'ICT readiness for business continuity',N'ICT readiness should be planned, implemented, maintained and tested based on business continuity objectives and ICT continuity requirements.'),
(31,152,N'5.31',N'Legal, statutory, regulatory and contractual requirements',N'Legal, statutory, regulatory and contractual requirements relevant to information security and the organization’s approach to meet these requirements should be identified, documented and kept up to date.'),
(32,152,N'5.32',N'Intellectual property rights',N'The organization should implement appropriate procedures to protect intellectual property rights.'),
(33,152,N'5.33',N'Protection of records',N'Records should be protected from loss, destruction, falsification, unauthorized access and unauthorized release.'),
(34,152,N'5.34',N'Privacy and protection of PII',N'The organization should identify and meet the requirements regarding the preservation of privacy and protection of PII according to applicable laws and regulations and contractual requirements.'),
(35,152,N'5.35',N'Independent review of information security',N'The organization’s approach to managing information security and its implementation including people, processes and technologies should be reviewed independently at planned intervals, or when significant changes occur.'),
(36,152,N'5.36',N'Compliance with policies, rules and standards for information security',N'Compliance with the organization’s information security policy, topic-specific policies, rules and standards should be regularly reviewed.'),
(37,152,N'5.37',N'Documented operating procedures',N'Operating procedures for information processing facilities should be documented and made available to personnel who need them.'),
(38,153,N'6.1',N'Screening',N'Background verification checks on all candidates to become personnel should be carried out prior to joining the organization and on an ongoing basis taking into consideration applicable laws, regulations and ethics and be proportional to the business requirements, the classification of the information to be accessed and the perceived risks.'),
(39,153,N'6.2',N'Terms and conditions of employment',N'The employment contractual agreements should state the personnel’s and the organization’s responsibilities for information security.'),
(40,153,N'6.3',N'Information security awareness, education and training',N'Personnel of the organization and relevant interested parties should receive appropriate information security awareness, education and training and regular updates of the organization''s information security policy, topic-specific policies and procedures, as relevant for their job function.'),
(41,153,N'6.4',N'Disciplinary process',N'A disciplinary process should be formalized and communicated to take actions against personnel and other relevant interested parties who have committed an information security policy violation.'),
(42,153,N'6.5',N'Responsibilities after termination or change of employment',N'Information security responsibilities and duties that remain valid after termination or change of employment should be defined, enforced and communicated to relevant personnel and other interested parties.'),
(43,153,N'6.6',N'Confidentiality or non-disclosure agreements',N'Confidentiality or non-disclosure agreements reflecting the organization’s needs for the protection of information should be identified, documented, regularly reviewed and signed by personnel and other relevant interested parties.'),
(44,153,N'6.7',N'Remote working',N'Security measures should be implemented when personnel are working remotely to protect information accessed, processed or stored outside the organization’s premises.'),
(45,153,N'6.8',N'Information security event reporting',N'The organization should provide a mechanism for personnel to report observed or suspected information security events through appropriate channels in a timely manner.'),
(46,154,N'7.1',N'Physical security perimeters',N'Security perimeters should be defined and used to protect areas that contain information and other associated assets.'),
(47,154,N'7.2',N'Physical entry',N'Secure areas should be protected by appropriate entry controls and access points.'),
(48,154,N'7.3',N'Securing offices, rooms and facilities',N'Physical security for offices, rooms and facilities should be designed and implemented.'),
(49,154,N'7.4',N'Physical security monitoring',N'Premises should be continuously monitored for unauthorized physical access.'),
(50,154,N'7.5',N'Protecting against physical and environmental threats',N'Protection against physical and environmental threats, such as natural disasters and other intentional or unintentional physical threats to infrastructure should be designed and implemented.'),
(51,154,N'7.6',N'Working in secure areas',N'Security measures for working in secure areas should be designed and implemented.'),
(52,154,N'7.7',N'Clear desk and clear screen',N'Clear desk rules for papers and removable storage media and clear screen rules for information processing facilities should be defined and appropriately enforced.'),
(53,154,N'7.8',N'Equipment siting and protection',N'Equipment should be sited securely and protected.'),
(54,154,N'7.9',N'Security of assets off-premises',N'Off-site assets should be protected.'),
(55,154,N'7.10',N'Storage media',N'Storage media should be managed through their life cycle of acquisition, use, transportation and disposal in accordance with the organization’s classification scheme and handling requirements.'),
(56,154,N'7.11',N'Supporting utilities',N'Information processing facilities should be protected from power failures and other disruptions caused by failures in supporting utilities.'),
(57,154,N'7.12',N'Cabling security',N'Cables carrying power, data or supporting information services should be protected from interception, interference or damage.'),
(58,154,N'7.13',N'Equipment maintenance',N'Equipment should be maintained correctly to ensure availability, integrity and confidentiality of information.'),
(59,154,N'7.14',N'Secure disposal or re-use of equipment',N'Items of equipment containing storage media should be verified to ensure that any sensitive data and licensed software has been removed or securely overwritten prior to disposal or re-use.'),
(60,155,N'8.1',N'User endpoint devices',N'Information stored on, processed by or accessible via user endpoint devices should be protected.'),
(61,155,N'8.2',N'Privileged access rights',N'The allocation and use of privileged access rights should be restricted and managed.'),
(62,155,N'8.3',N'Information access restriction',N'Access to information and other associated assets should be restricted in accordance with the established topic-specific policy on access control.'),
(63,155,N'8.4',N'Access to source code',N'Read and write access to source code, development tools and software libraries should be appropriately managed.'),
(64,155,N'8.5',N'Secure authentication',N'Secure authentication technologies and procedures should be implemented based on information access restrictions and the topic-specific policy on access control.'),
(65,155,N'8.6',N'Capacity management',N'The use of resources should be monitored and adjusted in line with current and expected capacity requirements.'),
(66,155,N'8.7',N'Protection against malware',N'Protection against malware should be implemented and supported by appropriate user awareness.'),
(67,155,N'8.8',N'Management of technical vulnerabilities',N'Information about technical vulnerabilities of information systems in use should be obtained, the organization’s exposure to such vulnerabilities should be evaluated and appropriate measures should be taken.'),
(68,155,N'8.9',N'Configuration management',N'Configurations, including security configurations, of hardware, software, services and networks should be established, documented, implemented, monitored and reviewed.'),
(69,155,N'8.10',N'Information deletion',N'Information stored in information systems, devices or in any other storage media should be deleted when no longer required.'),
(70,155,N'8.11',N'Data masking',N'Data masking should be used in accordance with the organization’s topic-specific policy on access control and other related topic-specific policies, and business requirements, taking applicable legislation into consideration.'),
(71,155,N'8.12',N'Data leakage prevention',N'Data leakage prevention measures should be applied to systems, networks and any other devices that process, store or transmit sensitive information.'),
(72,155,N'8.13',N'Information backup',N'Backup copies of information, software and systems should be maintained and regularly tested in accordance with the agreed topic-specific policy on backup.'),
(73,155,N'8.14',N'Redundancy of information processing facilities',N'Information processing facilities should be implemented with redundancy sufficient to meet availability requirements.'),
(74,155,N'8.15',N'Logging',N'Logs that record activities, exceptions, faults and other relevant events should be produced, stored, protected and analysed.'),
(75,155,N'8.16',N'Monitoring activities',N'Networks, systems and applications should be monitored for anomalous behaviour and appropriate actions taken to evaluate potential information security incidents.'),
(76,155,N'8.17',N'Clock synchronization',N'The clocks of information processing systems used by the organization should be synchronized to approved time sources.'),
(77,155,N'8.18',N'Use of privileged utility programs',N'The use of utility programs that can be capable of overriding system and application controls should be restricted and tightly controlled.'),
(78,155,N'8.19',N'Installation of software on operational systems',N'Procedures and measures should be implemented to securely manage software installation on operational systems.'),
(79,155,N'8.20',N'Networks security',N'Networks and network devices should be secured, managed and controlled to protect information in systems and applications.'),
(80,155,N'8.21',N'Security of network services',N'Security mechanisms, service levels and service requirements of network services should be identified, implemented and monitored.'),
(81,155,N'8.22',N'Segregation of networks',N'Groups of information services, users and information systems should be segregated in the organization’s networks.'),
(82,155,N'8.23',N'Web filtering',N'Access to external websites should be managed to reduce exposure to malicious content.'),
(83,155,N'8.24',N'Use of cryptography',N'Rules for the effective use of cryptography, including cryptographic key management, should be defined and implemented.'),
(84,155,N'8.25',N'Secure development life cycle',N'Rules for the secure development of software and systems should be established and applied.'),
(85,155,N'8.26',N'Application security requirements',N'Information security requirements should be identified, specified and approved when developing or acquiring applications.'),
(86,155,N'8.27',N'Secure system architecture and engineering principles',N'Principles for engineering secure systems should be established, documented, maintained and applied to any information system development activities.'),
(87,155,N'8.28',N'Secure coding',N'Secure coding principles should be applied to software development.'),
(88,155,N'8.29',N'Security testing in development and acceptance',N'Security testing processes should be defined and implemented in the development life cycle.'),
(89,155,N'8.30',N'Outsourced development',N'The organization should direct, monitor and review the activities related to outsourced system development.'),
(90,155,N'8.31',N'Separation of development, test and production environments',N'Development, testing and production environments should be separated and secured.'),
(91,155,N'8.32',N'Change management',N'Changes to information processing facilities and information systems should be subject to change management procedures.'),
(92,155,N'8.33',N'Test information',N'Test information should be appropriately selected, protected and managed.'),
(93,155,N'8.34',N'Protection of information systems during audit testing',N'Audit tests and other assurance activities involving assessment of operational systems should be planned and agreed between the tester and appropriate management.');
GO

BEGIN TRY
BEGIN TRANSACTION;

-- ---------------------------------------------------------------
-- Configuration
-- ---------------------------------------------------------------
DECLARE @by                    NVARCHAR(100) = N'anoop.ps@soffit.in';
DECLARE @overwrite_existing    BIT           = 0;   -- 1 = refresh title/text on rerun
DECLARE @assign_classification BIT           = 1;   -- 0 = leave classification_id NULL
DECLARE @classification_code   NVARCHAR(80)  = N'ANNEX-A';
DECLARE @classification_name   NVARCHAR(200) = N'Annex A Control';
DECLARE @classification_scheme NVARCHAR(200) = N'ISO/IEC 27001:2022 Annex A';

-- 1 = trust the sheet's structure_node_id and verify it against the
--     clause.  0 = ignore the ids, match the clause against
--     node_reference, and use @manual_release_id.  See the header.
DECLARE @resolve_by_node_id BIT    = 1;
DECLARE @manual_release_id  BIGINT = NULL;

DECLARE @release_id BIGINT, @classification_id BIGINT;
DECLARE @inserted INT = 0, @updated INT = 0;
DECLARE @sheet_rows INT = (SELECT COUNT(*) FROM #src);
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
IF OBJECT_ID('GRAC_New.statement_classification','U') IS NULL
    THROW 50603, 'GRAC_New.statement_classification is missing. Run 001 first.', 1;

IF @sheet_rows <> 93
BEGIN
    SET @error = CONCAT(N'Staging holds ', @sheet_rows, N' rows, expected 93. The INSERT #src block above is incomplete -- do not load a partial Annex A.');
    THROW 50604, @error, 1;
END

-- ---------------------------------------------------------------
-- Validation
-- ---------------------------------------------------------------

-- 1. The 93 references must be distinct.
IF EXISTS(SELECT 1 FROM #src GROUP BY statement_reference HAVING COUNT(*) > 1)
BEGIN
    SET @missing = STUFF((SELECT N', ' + x.statement_reference FROM
        (SELECT statement_reference FROM #src
         GROUP BY statement_reference HAVING COUNT(*) > 1) x
        FOR XML PATH('')), 1, 2, N'');
    SET @error = CONCAT(N'Duplicate statement_reference in the sheet: ', @missing,
                        N'. uq_cm_framework_statement would reject the load.');
    THROW 50605, @error, 1;
END

-- 2. Clause counts must match ISO/IEC 27001:2022 Annex A.
--    This is what catches a reference mangled on the way out of Excel:
--    a lost trailing zero both duplicates an existing reference and
--    leaves its clause one short.
IF EXISTS(SELECT 1 FROM (VALUES (N'5',37),(N'6',8),(N'7',14),(N'8',34)) v(clause, expected)
          WHERE (SELECT COUNT(*) FROM #src s WHERE s.clause = v.clause) <> v.expected)
BEGIN
    SET @missing = STUFF((
        SELECT N', ' + v.clause + N'.x: ' + CAST((SELECT COUNT(*) FROM #src s WHERE s.clause = v.clause) AS NVARCHAR(10))
             + N' staged, ' + CAST(v.expected AS NVARCHAR(10)) + N' expected'
        FROM (VALUES (N'5',37),(N'6',8),(N'7',14),(N'8',34)) v(clause, expected)
        WHERE (SELECT COUNT(*) FROM #src s WHERE s.clause = v.clause) <> v.expected
        FOR XML PATH('')), 1, 2, N'');
    SET @error = CONCAT(N'Annex A clause counts do not match: ', @missing, N'.');
    THROW 50606, @error, 1;
END

-- 3a / 3b.  Node resolution -- see the header.
IF @resolve_by_node_id = 1
BEGIN
    IF EXISTS(SELECT 1 FROM #src s
              WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.source_structure_node n
                               WHERE n.structure_node_id = s.sheet_node_id))
    BEGIN
        SET @missing = STUFF((
            SELECT DISTINCT N', ' + CAST(s.sheet_node_id AS NVARCHAR(20)) + N' (clause ' + s.clause + N')'
            FROM #src s
            WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.source_structure_node n
                             WHERE n.structure_node_id = s.sheet_node_id)
            FOR XML PATH('')), 1, 2, N'');
        SET @error = CONCAT(N'Source Structure Node(s) not found: ', @missing,
                            N'. Load the Source Structure first, or set @resolve_by_node_id = 0 to match on the clause instead.');
        THROW 50607, @error, 1;
    END

    IF (SELECT COUNT(DISTINCT n.release_id)
        FROM #src s JOIN GRAC_New.source_structure_node n ON n.structure_node_id = s.sheet_node_id) > 1
    BEGIN
        SET @error = N'The referenced Source Structure Nodes belong to more than one Release. Load one release at a time.';
        THROW 50608, @error, 1;
    END

    SELECT TOP 1 @release_id = n.release_id
    FROM #src s JOIN GRAC_New.source_structure_node n ON n.structure_node_id = s.sheet_node_id;

    -- The id and the clause must name the SAME node.  This is what stops
    -- the load from silently filing controls under the wrong clause in an
    -- environment whose IDENTITY values differ.
    IF EXISTS(SELECT 1 FROM #src s
              JOIN GRAC_New.source_structure_node n ON n.structure_node_id = s.sheet_node_id
              WHERE n.node_reference <> s.clause)
    BEGIN
        SET @missing = STUFF((
            SELECT DISTINCT N', ' + CAST(s.sheet_node_id AS NVARCHAR(20))
                          + N': sheet clause ' + s.clause
                          + N', database node_reference ' + n.node_reference
            FROM #src s
            JOIN GRAC_New.source_structure_node n ON n.structure_node_id = s.sheet_node_id
            WHERE n.node_reference <> s.clause
            FOR XML PATH('')), 1, 2, N'');
        SET @error = CONCAT(N'structure_node_id does not match the control clause for: ', @missing,
                            N'. The sheet was exported from a different database. Set @resolve_by_node_id = 0, or re-export the sheet from this environment.');
        THROW 50609, @error, 1;
    END

    INSERT #node(seq, structure_node_id)
    SELECT s.seq, n.structure_node_id
    FROM #src s
    JOIN GRAC_New.source_structure_node n ON n.structure_node_id = s.sheet_node_id;
END
ELSE
BEGIN
    IF @manual_release_id IS NULL
        THROW 50610, '@resolve_by_node_id = 0 requires @manual_release_id to be set -- without the sheet ids there is nothing else to identify the release.', 1;
    SET @release_id = @manual_release_id;

    IF EXISTS(SELECT 1 FROM #src s
              WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.source_structure_node n
                               WHERE n.release_id = @release_id AND n.node_reference = s.clause))
    BEGIN
        SET @missing = STUFF((
            SELECT DISTINCT N', ' + s.clause FROM #src s
            WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.source_structure_node n
                             WHERE n.release_id = @release_id AND n.node_reference = s.clause)
            FOR XML PATH('')), 1, 2, N'');
        SET @error = CONCAT(N'No Source Structure Node with node_reference ', @missing,
                            N' in release ', @release_id, N'.');
        THROW 50611, @error, 1;
    END

    INSERT #node(seq, structure_node_id)
    SELECT s.seq, n.structure_node_id
    FROM #src s
    JOIN GRAC_New.source_structure_node n
         ON n.release_id = @release_id AND n.node_reference = s.clause;
END


-- 4. Exactly one node per sheet row.  In clause mode a duplicated
--    node_reference inside the release would otherwise fan the row out.
IF (SELECT COUNT(*) FROM #node) <> @sheet_rows
BEGIN
    SET @error = CONCAT(N'Node resolution produced ', (SELECT COUNT(*) FROM #node),
                        N' rows for ', @sheet_rows, N' sheet rows. A clause resolves to more than one Source Structure Node.');
    THROW 50612, @error, 1;
END

-- 5. This release must not already hold any of the 93 references.
--
-- Loading the same Annex A twice into one release is what
-- uq_cm_framework_statement forbids, and the per-row guard further down
-- would quietly skip all 93 and report success. Refuse up front instead,
-- so running this against 052's release is an error and not a no-op.
IF @overwrite_existing = 0
   AND EXISTS(SELECT 1 FROM #src s
              JOIN GRAC_New.framework_statement fs
                   ON fs.release_id = @release_id
                  AND fs.statement_reference = s.statement_reference)
BEGIN
    SET @missing = STUFF((SELECT TOP 20 N', ' + s.statement_reference
        FROM #src s
        JOIN GRAC_New.framework_statement fs
             ON fs.release_id = @release_id AND fs.statement_reference = s.statement_reference
        ORDER BY s.seq
        FOR XML PATH('')), 1, 2, N'');
    SET @error = CONCAT(N'Release ', @release_id, N' already holds ',
                        (SELECT COUNT(*) FROM #src s
                         JOIN GRAC_New.framework_statement fs
                              ON fs.release_id = @release_id AND fs.statement_reference = s.statement_reference),
                        N' of these 93 references (first 20: ', @missing,
                        N'). This load is meant for a release that does not have Annex A yet -- 052 loaded it into its own release. Point the Source Structure nodes at the right release, or set @overwrite_existing = 1 to refresh in place.');
    THROW 50613, @error, 1;
END

PRINT CONCAT(N'Node resolution: ',
             CASE WHEN @resolve_by_node_id = 1
                  THEN N'by sheet structure_node_id, verified against the control clause'
                  ELSE N'by control clause (sheet ids ignored)' END,
             N' | Release ', @release_id, N'.');

-- ---------------------------------------------------------------
-- Default classification (rerunnable)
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
-- Insert the statements
--
-- display_order follows cm_manage_repository: statements are sequenced
-- within their Source Structure Node, continuing from whatever that node
-- already holds.
-- ---------------------------------------------------------------
DECLARE @new TABLE(framework_statement_id BIGINT, statement_reference NVARCHAR(160), statement_title NVARCHAR(500));

;WITH ordered AS (
    SELECT s.seq, nd.structure_node_id, s.statement_reference, s.statement_title, s.statement_text,
           ISNULL((SELECT MAX(fs.display_order) FROM GRAC_New.framework_statement fs
                   WHERE fs.structure_node_id = nd.structure_node_id), 0)
           + ROW_NUMBER() OVER (PARTITION BY nd.structure_node_id ORDER BY s.seq) AS display_order
    FROM #src s
    JOIN #node nd ON nd.seq = s.seq
    WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement fs
                     WHERE fs.release_id          = @release_id
                       AND fs.statement_reference = s.statement_reference))
INSERT GRAC_New.framework_statement
    (release_id,structure_node_id,classification_id,statement_reference,statement_title,
     statement_text,statement_type,remarks,display_order,status,entered_by)
OUTPUT inserted.framework_statement_id, inserted.statement_reference, inserted.statement_title INTO @new
SELECT @release_id, o.structure_node_id, @classification_id, o.statement_reference, o.statement_title,
       o.statement_text, NULL,
       CONCAT(N'Bulk load 066. ISO 27001 Controls V1.0 (1).xlsx, sheet Sheet1, row ', o.seq + 1, N'.'),
       o.display_order, N'Active', @by
FROM ordered o;

SET @inserted = @@ROWCOUNT;

-- ---------------------------------------------------------------
-- Optional refresh of rows that already exist
-- ---------------------------------------------------------------
IF @overwrite_existing = 1
BEGIN
    UPDATE fs
       SET fs.structure_node_id = nd.structure_node_id,
           fs.statement_title   = s.statement_title,
           fs.statement_text    = s.statement_text,
           fs.updated_by        = @by,
           fs.updated_dt        = SYSUTCDATETIME()
    FROM GRAC_New.framework_statement fs
    JOIN #src s  ON s.statement_reference = fs.statement_reference
    JOIN #node nd ON nd.seq = s.seq
    WHERE fs.release_id = @release_id
      AND (ISNULL(fs.statement_title, N'') <> ISNULL(s.statement_title, N'')
        OR fs.statement_text     <> s.statement_text
        OR fs.structure_node_id  <> nd.structure_node_id);
    SET @updated = @@ROWCOUNT;
END

-- ---------------------------------------------------------------
-- Final assertion: the release must now hold all 93, each under the
-- node its clause names.
-- ---------------------------------------------------------------
IF EXISTS(SELECT 1 FROM #src s
          WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement fs
                           WHERE fs.release_id = @release_id
                             AND fs.statement_reference = s.statement_reference))
BEGIN
    SET @error = N'One or more of the 93 references is absent from the release after load.';
    THROW 50614, @error, 1;
END

IF EXISTS(SELECT 1 FROM #src s
          JOIN GRAC_New.framework_statement fs
               ON fs.release_id = @release_id AND fs.statement_reference = s.statement_reference
          JOIN GRAC_New.source_structure_node n ON n.structure_node_id = fs.structure_node_id
          WHERE n.node_reference <> s.clause)
BEGIN
    SET @error = N'A loaded statement sits under a Source Structure Node whose node_reference is not its clause.';
    THROW 50615, @error, 1;
END

-- ---------------------------------------------------------------
-- Audit trail
--
-- Mirrors the three-table shape cm_manage_repository writes, so these
-- rows render on the Audit Trace screen like any other Add:
--   audit_trace_event  -> one event per statement
--   audit_trace_detail -> field-level values for that event
--   audit_trace        -> the flat row, linked by audit_event_id
-- action_type is 'Add' to stay inside the existing vocabulary.
-- ---------------------------------------------------------------
DECLARE @events TABLE(audit_event_id BIGINT, entity_id BIGINT);

INSERT GRAC_New.audit_trace_event
    (entity_type,entity_id,action_type,table_name,record_reference,remarks,before_json,after_json,status,entered_by)
OUTPUT inserted.audit_event_id, inserted.entity_id INTO @events
SELECT N'framework-statements', n.framework_statement_id, N'Add',
       N'GRAC_New.framework_statement',
       CONCAT(n.statement_reference, N' - ', ISNULL(n.statement_title, N'')),
       N'Bulk load: migration 066, ISO 27001 Controls V1.0 (1).xlsx, sheet Sheet1.',
       NULL,
       (SELECT fs.release_id releaseId, fs.structure_node_id structureNodeId,
               fs.classification_id classificationId, fs.statement_reference statementReference,
               fs.statement_title statementTitle, fs.statement_text statementText,
               fs.remarks, fs.display_order displayOrder, fs.status
        FROM GRAC_New.framework_statement fs
        WHERE fs.framework_statement_id = n.framework_statement_id
        FOR JSON PATH, WITHOUT_ARRAY_WRAPPER),
       N'Active', @by
FROM @new n;

INSERT GRAC_New.audit_trace_detail(audit_event_id,field_name,old_value,new_value,entered_by)
SELECT e.audit_event_id, d.field_name, NULL, d.new_value, @by
FROM @events e
JOIN GRAC_New.framework_statement fs ON fs.framework_statement_id = e.entity_id
CROSS APPLY (VALUES
    (N'Source Structure',         CAST(fs.structure_node_id AS NVARCHAR(MAX))),
    (N'Statement Reference',      fs.statement_reference),
    (N'Statement Title',          fs.statement_title),
    (N'Statement Text',           CAST(fs.statement_text AS NVARCHAR(MAX))),
    (N'Statement Classification', CAST(fs.classification_id AS NVARCHAR(MAX))),
    (N'Remarks',                  CAST(fs.remarks AS NVARCHAR(MAX)))
) AS d(field_name, new_value)
WHERE d.new_value IS NOT NULL;

INSERT GRAC_New.audit_trace
    (audit_event_id,entity_type,entity_id,action_type,table_name,record_reference,remarks,after_json,status,entered_by)
SELECT ev.audit_event_id, ev.entity_type, ev.entity_id, ev.action_type, ev.table_name,
       ev.record_reference, ev.remarks, ev.after_json, N'Active', @by
FROM GRAC_New.audit_trace_event ev
JOIN @events e ON e.audit_event_id = ev.audit_event_id;

COMMIT TRANSACTION;

PRINT CONCAT(N'066 complete. Release ', @release_id,
             N' | inserted ', @inserted,
             N' | refreshed ', @updated,
             N' | skipped ', 93 - @inserted - @updated, N' already present.');

END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH
GO

-- ---------------------------------------------------------------
-- Verification
-- ---------------------------------------------------------------
-- Statements per clause node. Expect 5 -> 37, 6 -> 8, 7 -> 14, 8 -> 34.
SELECT n.release_id, n.structure_node_id, n.node_reference, n.node_title,
       COUNT(*) AS statement_count
FROM GRAC_New.framework_statement fs
JOIN GRAC_New.source_structure_node n ON n.structure_node_id = fs.structure_node_id
WHERE fs.status = N'Active'
  AND fs.structure_node_id IN (152,153,154,155)
GROUP BY n.release_id, n.structure_node_id, n.node_reference, n.node_title
ORDER BY n.node_reference;
GO

-- Every Annex A reference this load wrote, in order. Expect 93 rows.
SELECT fs.framework_statement_id, fs.release_id, fs.statement_reference,
       fs.statement_title, fs.display_order
FROM GRAC_New.framework_statement fs
WHERE fs.remarks LIKE N'Bulk load 066. %'
ORDER BY fs.structure_node_id, fs.display_order;
GO

-- Confirm 052's load is untouched: the two releases should both hold 93.
SELECT fs.release_id, COUNT(*) AS annex_a_statements
FROM GRAC_New.framework_statement fs
WHERE fs.status = N'Active'
GROUP BY fs.release_id
ORDER BY fs.release_id;
GO
