/* =====================================================================
   096_iso27002_2022_controls_load.sql

   Loads the "Controls" sheet of
   ISO_27002_2022_Control_Workbook_by_Claude_v1.2-review.xlsx
   as Source Statements (GRAC_New.framework_statement).

     Section Name         -> existing Source Structure node, matched on
                             node_title (case / outer spaces ignored)
     Control No           -> statement_reference
     Control Name         -> statement_title
     Control Description  -> statement_text
     sheet order          -> display_order
   Not loaded: the count columns, Remarks and Status (review notes).

   RELEASE
   -------
   @release_id = NULL : the script finds the release that has a node for
   every Section Name in the sheet.  If none or more than one release
   qualifies it stops and lists the candidates -- then set @release_id.

   STOPS (nothing written) when
     * a Section Name matches no node, or more than one node, in the release
     * a statement with the same Control No already exists under that node
       (any status -- the reference is unique per node, see 061)

   HOW TO RUN
     1. Backup. Run as-is (@commit = 0): inserted, shown, ROLLED BACK.
     2. Check the grid, set @commit = 1, run again.
   Rows are written Active, entered_by 'seed-096-iso27002-controls'.
   Rollback: 096_iso27002_2022_controls_load_rollback.sql
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @commit           BIT           = 0;                     -- 0 = preview (rolled back), 1 = keep
DECLARE @release_id       BIGINT        = NULL;                  -- NULL = auto-detect from Section Names
DECLARE @statement_type   NVARCHAR(100) = N'Control Statement';
DECLARE @statement_status NVARCHAR(30)  = N'Active';
DECLARE @by               NVARCHAR(100) = N'seed-096-iso27002-controls';

IF OBJECT_ID('tempdb..#src') IS NOT NULL DROP TABLE #src;
CREATE TABLE #src(
    row_no                 INT            NOT NULL PRIMARY KEY,
    section_name           NVARCHAR(500)  NOT NULL,
    control_no             NVARCHAR(160)  NOT NULL,
    control_name           NVARCHAR(500)  NOT NULL,
    control_desc           NVARCHAR(MAX)  NOT NULL,
    structure_node_id      BIGINT         NULL,
    framework_statement_id BIGINT         NULL);

INSERT #src(row_no, section_name, control_no, control_name, control_desc) VALUES
  (1, N'Organizational controls', N'5.1', N'Policies for information security', N'Define an information security policy and topic-specific policies, and have management approve them. Publish them, share them with the staff and outside parties who need them, and get their confirmation that they have read them. Review them at planned intervals and when something important changes.'),
  (2, N'Organizational controls', N'5.2', N'Information security roles and responsibilities', N'Define information security roles and responsibilities, and give them to people according to what the organisation needs.'),
  (3, N'Organizational controls', N'5.3', N'Segregation of duties', N'Keep conflicting duties and conflicting areas of responsibility apart, so that they are given to different people.'),
  (4, N'Organizational controls', N'5.4', N'Management responsibilities', N'Management must require all staff to apply information security in line with the organisation''s information security policy, topic-specific policies and procedures.'),
  (5, N'Organizational controls', N'5.5', N'Contact with authorities', N'Set up and keep up contact with the authorities that are relevant to the organisation.'),
  (6, N'Organizational controls', N'5.6', N'Contact with special interest groups', N'Set up and keep up contact with special interest groups, other specialist security forums and professional associations.'),
  (7, N'Organizational controls', N'5.7', N'Threat intelligence', N'Collect and analyse information about information security threats to produce threat intelligence, so the organisation understands the threats it faces and can take the right action.'),
  (8, N'Organizational controls', N'5.8', N'Information security in project management', N'Build information security into project management, so that security risks linked to projects and what they deliver are dealt with from the start to the end of each project.'),
  (9, N'Organizational controls', N'5.9', N'Inventory of information and other associated assets', N'Create and keep up to date an inventory of information and other assets, including who owns each one.'),
  (10, N'Organizational controls', N'5.10', N'Acceptable use of information and other associated assets', N'Identify, write down and put in place rules for acceptable use of information and other assets, and procedures for handling them.'),
  (11, N'Organizational controls', N'5.11', N'Return of assets', N'Staff and other relevant parties must return all of the organisation''s assets they hold when their employment, contract or agreement changes or ends.'),
  (12, N'Organizational controls', N'5.12', N'Classification of information', N'Classify information according to the organisation''s security needs, based on confidentiality, integrity, availability and the requirements of relevant interested parties.'),
  (13, N'Organizational controls', N'5.13', N'Labelling of information', N'Create and put in place procedures for labelling information, in line with the organisation''s information classification scheme.'),
  (14, N'Organizational controls', N'5.14', N'Information transfer', N'Have rules, procedures or agreements in place for every way information is transferred, both inside the organisation and between the organisation and other parties.'),
  (15, N'Organizational controls', N'5.15', N'Access control', N'Set up and put in place rules to control physical and logical access to information and other assets, based on business and information security requirements.'),
  (16, N'Organizational controls', N'5.16', N'Identity management', N'Manage the full life of identities so that each person and system accessing the organisation''s information can be uniquely identified and given the right access.'),
  (17, N'Organizational controls', N'5.17', N'Authentication information', N'Control how sign-in information such as passwords is given out and managed, and tell people how to handle it safely.'),
  (18, N'Organizational controls', N'5.18', N'Access rights', N'Give, review, change and remove access rights to information and other assets in line with the access control policy and rules.'),
  (19, N'Organizational controls', N'5.19', N'Information security in supplier relationships', N'Set up and follow processes to manage the information security risks that come from using suppliers'' products and services.'),
  (20, N'Organizational controls', N'5.20', N'Addressing information security within supplier agreements', N'Set and agree the right information security requirements with each supplier, based on the type of supplier relationship.')
;

IF EXISTS (SELECT control_no FROM #src GROUP BY control_no HAVING COUNT(*) > 1)
    THROW 59601, '096: duplicate Control No in the sheet.', 1;

/* ---- 1. Release ---------------------------------------------------- */
IF @release_id IS NULL
BEGIN
    DECLARE @cand TABLE(release_id BIGINT PRIMARY KEY);
    INSERT @cand
    SELECT n.release_id
    FROM GRAC_New.source_structure_node n
    JOIN (SELECT DISTINCT section_name FROM #src) s
      ON LOWER(LTRIM(RTRIM(n.node_title))) = LOWER(s.section_name)
    WHERE n.status = N'Active'
    GROUP BY n.release_id
    HAVING COUNT(DISTINCT s.section_name) = (SELECT COUNT(DISTINCT section_name) FROM #src);

    IF (SELECT COUNT(*) FROM @cand) <> 1
    BEGIN
        SELECT N'RELEASE_CANDIDATE' AS Problem, r.release_id, a.artifact_code, r.version_no, r.status
        FROM GRAC_New.release r JOIN GRAC_New.artifact a ON a.artifact_id = r.artifact_id
        WHERE r.release_id IN (SELECT release_id FROM @cand)
           OR EXISTS (SELECT 1 FROM GRAC_New.source_structure_node n
                      WHERE n.release_id = r.release_id
                        AND LOWER(LTRIM(RTRIM(n.node_title))) IN (SELECT LOWER(section_name) FROM #src));
        THROW 59602, '096: could not pick exactly one release from the Section Names. Set @release_id (see grid) and rerun.', 1;
    END
    SELECT @release_id = release_id FROM @cand;
END

IF NOT EXISTS (SELECT 1 FROM GRAC_New.release WHERE release_id = @release_id)
    THROW 59603, '096: @release_id does not exist.', 1;

SELECT N'TARGET_RELEASE' AS Info, r.release_id, a.artifact_code, r.version_no, r.status
FROM GRAC_New.release r JOIN GRAC_New.artifact a ON a.artifact_id = r.artifact_id
WHERE r.release_id = @release_id;

/* ---- 2. Section Name -> node --------------------------------------- */
UPDATE s SET structure_node_id = n.structure_node_id
FROM #src s
CROSS APPLY (SELECT structure_node_id = MIN(n.structure_node_id), cnt = COUNT(*)
             FROM GRAC_New.source_structure_node n
             WHERE n.release_id = @release_id AND n.status = N'Active'
               AND LOWER(LTRIM(RTRIM(n.node_title))) = LOWER(s.section_name)) n
WHERE n.cnt = 1;

IF EXISTS (SELECT 1 FROM #src WHERE structure_node_id IS NULL)
BEGIN
    SELECT N'SECTION_NOT_MATCHED_OR_AMBIGUOUS' AS Problem, s.section_name,
           nodes_with_this_title = (SELECT COUNT(*) FROM GRAC_New.source_structure_node n
                                    WHERE n.release_id = @release_id AND n.status = N'Active'
                                      AND LOWER(LTRIM(RTRIM(n.node_title))) = LOWER(s.section_name))
    FROM (SELECT DISTINCT section_name FROM #src WHERE structure_node_id IS NULL) s;
    THROW 59604, '096: a Section Name matches no node or several nodes in the release. Nothing was written.', 1;
END

/* ---- 3. Already loaded? -------------------------------------------- */
IF EXISTS (SELECT 1 FROM #src s JOIN GRAC_New.framework_statement f
             ON f.structure_node_id = s.structure_node_id AND f.statement_reference = s.control_no)
BEGIN
    SELECT N'STATEMENT_ALREADY_EXISTS' AS Problem, s.control_no, f.framework_statement_id, f.status, f.entered_by
    FROM #src s JOIN GRAC_New.framework_statement f
      ON f.structure_node_id = s.structure_node_id AND f.statement_reference = s.control_no;
    THROW 59605, '096: some controls already exist under their node. Run the rollback (if they came from 096) or remove them first.', 1;
END

/* ---- 4. Insert ----------------------------------------------------- */
BEGIN TRY
BEGIN TRANSACTION;

    DECLARE @map TABLE(framework_statement_id BIGINT, structure_node_id BIGINT, statement_reference NVARCHAR(160));

    INSERT GRAC_New.framework_statement(release_id, structure_node_id, statement_reference, statement_title, statement_text,
                                        statement_type, remarks, display_order, status, entered_by, entered_dt)
    OUTPUT inserted.framework_statement_id, inserted.structure_node_id, inserted.statement_reference INTO @map
    SELECT @release_id, s.structure_node_id, s.control_no, s.control_name, s.control_desc,
           @statement_type, NULL, s.row_no, @statement_status, @by, SYSUTCDATETIME()
    FROM #src s
    ORDER BY s.row_no;

    UPDATE s SET framework_statement_id = m.framework_statement_id
    FROM #src s JOIN @map m ON m.structure_node_id = s.structure_node_id AND m.statement_reference = s.control_no;

    SELECT CASE WHEN @commit = 1 THEN N'LOADED' ELSE N'PREVIEW' END AS Mode,
           s.row_no, s.section_name, n.node_reference, s.structure_node_id,
           s.control_no, s.control_name, s.framework_statement_id
    FROM #src s JOIN GRAC_New.source_structure_node n ON n.structure_node_id = s.structure_node_id
    ORDER BY s.row_no;

    SELECT Mode = CASE WHEN @commit = 1 THEN N'LOADED' ELSE N'PREVIEW' END,
           statements_inserted = (SELECT COUNT(*) FROM @map);

    IF @commit = 1 BEGIN COMMIT TRANSACTION; PRINT N'096: controls loaded and COMMITTED.'; END
    ELSE           BEGIN ROLLBACK TRANSACTION; PRINT N'096: PREVIEW only - rolled back. Set @commit = 1 to keep it.'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT N'096: FAILED - rolled back, nothing written.';
    THROW;
END CATCH;
GO
