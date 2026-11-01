/* =====================================================================
   070_clear_framework_structure_and_statements.sql

   Empties the Source Structure and the Source Statements of one
   framework, so the framework can be re-imported from scratch without
   being re-created and without touching anything shared.

   Give it an artifact_id (or an artifact_code).

   WHAT IT CLEARS
   --------------
       source_structure_node        the whole tree, every release
       framework_statement          every statement in those releases

   and the mapping rows that hang off them -- deleting the join row and
   nothing on the far side of it:

       framework_statement_requirement_map   Statement <-> Practice
       framework_statement_control_map       Statement <-> Control
       source_control_map                    Source node <-> Control
       obligation_framework_statement_map    Obligation <-> Statement   (056)
       obligation_requirement_release_map    only rows naming a deleted
                                             statement -- see below
       obligation                            LEGACY rows naming a deleted
                                             statement or node
       obligation_evidence_type              their evidence children

   WHAT IT KEEPS
   -------------
   The container survives, which is the point -- you re-import into the
   same framework rather than rebuilding it:

       artifact                     the framework row
       artifact_industry_map        its industry tags
       artifact_jurisdiction_map    its jurisdiction tags
       release                      every release of it
       statement_classification     per release
       applicability_rule           scoped to the framework or a release

   And every shared master, untouched:

       requirement                  Practices
       control / control_keyword    Controls
       control_requirement_map      Control <-> Practice: both ends global
       requirement_obligation       Obligation masters
       requirement_obligation_evidence
       obligation_state_rule / _execution_spec / _assurance_spec /
         _event_response / _constraint_rule / _retention_spec and every
         obligation_*_evidence_link

   WHY THE MASTERS STAY
   --------------------
   Practices, Controls and Obligation masters are global. None carries an
   artifact_id or a release_id as part of its identity -- one Practice is
   routinely mapped to statements in several frameworks at once, which is
   what the mapping tables are for. Deleting a Practice because one of its
   frameworks is being re-imported would silently break every other
   framework still mapping it.

   Section 8 asserts this rather than trusting it: the row count of each
   master table is captured before the first DELETE and compared after
   the last. A single row's difference aborts the whole script.

   WHY THE CONTAINER STAYS
   -----------------------
   statement_classification is release-scoped, so keeping classifications
   means keeping releases, and keeping releases means keeping the
   artifact. The three are one decision, not three.

   It also makes the re-import work: GRAC_New.release is reached through
   uq_cm_release(artifact_id, version_no) and the classifications through
   (release_id, classification_code), so a statement loader finds its
   release and its classification exactly where it left them. Only the
   structure nodes have to be re-created before the statements go back
   in, because the statements hang off them -- and since 061 a
   statement's reference is unique per NODE, so the nodes have to exist
   before the statements can be keyed at all.

   TWO DIFFERENT THINGS ARE BOTH CALLED "OBLIGATION"
   -------------------------------------------------
   GRAC_New.obligation is the PRE-019 table. Rows naming a statement or a
   node being deleted are deleted with them -- their foreign keys leave no
   choice. Rows that name only a release are left alone, because the
   release is staying.

   GRAC_New.requirement_obligation is the Obligation Master that replaced
   it, and it is never deleted here. Its legacy release_id column is left
   alone too: the release survives, so nothing about it is dangling.

   obligation_requirement_release_map carries (obligation, practice,
   release, statement) with the statement nullable. Rows naming a deleted
   statement must go. Rows with a NULL statement describe an obligation
   mapped to a practice for a release that still exists, so they stay --
   clearing statements is not a reason to discard them.

   HARD DELETE
   -----------
   Rows are deleted, not retired. Retiring satisfies the screens but not
   the database. Since migrations 060 and 061 the node and statement keys
   are uq_cm_source_node_sibling(release_id, parent_node_id,
   node_reference) and uq_cm_framework_statement_node(structure_node_id,
   statement_reference) -- narrower than the release-wide keys they
   replaced, but still UNIQUE with no status filter. A Retired tree
   therefore still blocks re-importing the same references. Removal has
   to be real.

   DRY RUN BY DEFAULT
   ------------------
   @apply = 0 resolves the scope, prints the full impact report, performs
   every delete inside the transaction so the counts and the constraint
   behaviour are real, then rolls back. Nothing is written until you set
   @apply = 1. Read the report first.

   THERE IS NO ROLLBACK SCRIPT
   ---------------------------
   A committed DELETE is recoverable only from a backup. Take one. To put
   the content back, re-run the loaders: the Source Structure import,
   then 052_iso_27001_source_statements.sql for the statements, then
   053_iso_27001_practices.sql for the Practice mapping, then
   054_iso_27001_obligations.sql.

   AUDIT ROWS ARE NOT REMOVED
   --------------------------
   audit_trace, audit_trace_event and audit_trace_detail carry INSTEAD OF
   UPDATE, DELETE triggers that reject any change, so the record that
   these statements once existed survives, with entity_id values that no
   longer resolve. That is what an append-only trail is for. 045 is the
   only script here that disables those triggers.

   CHANGE REQUESTS
   ---------------
   change_management is not foreign-key bound, so it never blocked a
   delete, but a row left Pending Approval against a deleted statement is
   one a checker can approve and that will then fail to apply. Cleared by
   default (@clear_change_requests = 1), scoped to the exact record ids
   this script removes -- never to an entity type as a whole.

   change_event / impact_analysis / notification are business history
   about regulatory change rather than wiring, so they are left alone
   unless asked (@clear_change_events = 1).

   Prerequisites : 001 schema. 056 is optional -- the
                   obligation_framework_statement_map step is skipped if
                   that table is absent. Safe alongside 060 and 061,
                   which only changed which columns the node and
                   statement unique keys span.
   Rerunnable    : yes. Once the tree and the statements are gone it
                   reports nothing to do and exits.

   FILE ENCODING: plain ASCII -- no literal here needs anything else, so
   it loads correctly whatever codepage sqlcmd or SSMS is using.
   ===================================================================== */

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

-- ---------------------------------------------------------------
-- Clear stale temp tables -- SEPARATE BATCH, ON PURPOSE
--
-- # temp tables live for the whole session, not the script. If an
-- earlier run of a different revision left any of these behind with
-- different columns, SQL Server binds the statements further down
-- against THAT table when it compiles the batch -- before the SELECT
-- INTO below has had a chance to run -- and the script dies with
-- "Invalid column name" on a column it plainly declares.
--
-- The GO after this block is what fixes it: the drops complete in their
-- own batch, so the batch that follows compiles against nothing.
-- ---------------------------------------------------------------
IF OBJECT_ID('tempdb..#rel')       IS NOT NULL DROP TABLE #rel;
IF OBJECT_ID('tempdb..#node')      IS NOT NULL DROP TABLE #node;
IF OBJECT_ID('tempdb..#stmt')      IS NOT NULL DROP TABLE #stmt;
IF OBJECT_ID('tempdb..#legacyobl') IS NOT NULL DROP TABLE #legacyobl;
IF OBJECT_ID('tempdb..#srqmap')    IS NOT NULL DROP TABLE #srqmap;
IF OBJECT_ID('tempdb..#oblmap')    IS NOT NULL DROP TABLE #oblmap;
IF OBJECT_ID('tempdb..#scmap')     IS NOT NULL DROP TABLE #scmap;
IF OBJECT_ID('tempdb..#before')    IS NOT NULL DROP TABLE #before;
IF OBJECT_ID('tempdb..#after')     IS NOT NULL DROP TABLE #after;
IF OBJECT_ID('tempdb..#impact')    IS NOT NULL DROP TABLE #impact;
IF OBJECT_ID('tempdb..#cr')        IS NOT NULL DROP TABLE #cr;
IF OBJECT_ID('tempdb..#ce')        IS NOT NULL DROP TABLE #ce;
GO

BEGIN TRY
BEGIN TRANSACTION;

-- ---------------------------------------------------------------
-- Configuration
-- ---------------------------------------------------------------
-- The framework whose structure and statements are to be cleared. Set
-- the id, or leave it NULL and set the code -- whichever you have.
--
-- Setting both is allowed only when they agree. They are cross-checked,
-- and a mismatch aborts rather than quietly preferring one, because
-- "id 3 / code RBI" where id 3 is not RBI would otherwise clear the
-- wrong framework.
DECLARE @artifact_id   BIGINT        = NULL;
DECLARE @artifact_code NVARCHAR(100) = NULL;        -- e.g. N'ISO27001'

DECLARE @apply                 BIT = 0;   -- 0 = report and roll back. 1 = commit.
DECLARE @clear_change_requests BIT = 1;   -- CRs against deleted nodes / statements
DECLARE @clear_change_events   BIT = 0;   -- change_event / impact_analysis / notification

DECLARE @artifact_name NVARCHAR(300), @error NVARCHAR(4000);
DECLARE @loop INT = 0, @gone INT = 0;
DECLARE @cr_count BIGINT = 0, @ce_count BIGINT = 0;
DECLARE @nodes_left BIGINT = 0, @stmts_left BIGINT = 0;

-- ---------------------------------------------------------------
-- Preflight
-- ---------------------------------------------------------------
IF SCHEMA_ID('GRAC_New') IS NULL
    THROW 50600, 'Schema GRAC_New is missing. Run 001_control_management_schema.sql first.', 1;
IF OBJECT_ID('GRAC_New.artifact','U') IS NULL
    THROW 50601, 'GRAC_New.artifact is missing. Run 001_control_management_schema.sql first.', 1;
IF OBJECT_ID('GRAC_New.source_structure_node','U') IS NULL
    THROW 50602, 'GRAC_New.source_structure_node is missing. Run 001_control_management_schema.sql first.', 1;
IF OBJECT_ID('GRAC_New.framework_statement','U') IS NULL
    THROW 50603, 'GRAC_New.framework_statement is missing. Run 001_control_management_schema.sql first.', 1;

IF @artifact_id IS NULL AND NULLIF(LTRIM(RTRIM(@artifact_code)), N'') IS NULL
    THROW 50604, 'Set @artifact_id or @artifact_code in the Configuration block.', 1;

-- Both supplied: they must name the SAME framework.
--
-- Taking the id and ignoring the code would be the dangerous reading. Set
-- @artifact_id = 3 and @artifact_code = N'RBI' when id 3 is not RBI, and a
-- script that silently preferred the id would clear the wrong framework
-- and report success. So disagreement is an error, and the message names
-- what each value actually resolves to.
IF @artifact_id IS NOT NULL AND NULLIF(LTRIM(RTRIM(@artifact_code)), N'') IS NOT NULL
   AND NOT EXISTS(SELECT 1 FROM GRAC_New.artifact
                  WHERE artifact_id   = @artifact_id
                    AND artifact_code = LTRIM(RTRIM(@artifact_code)))
BEGIN
    SET @error = CONCAT(
        N'@artifact_id and @artifact_code do not name the same framework. ',
        N'@artifact_id = ', @artifact_id, N' is ',
        COALESCE((SELECT CONCAT(N'''', artifact_code, N''' -- ', artifact_name)
                  FROM GRAC_New.artifact WHERE artifact_id = @artifact_id),
                 N'not a framework in this database'),
        N'. @artifact_code = ''', LTRIM(RTRIM(@artifact_code)), N''' is ',
        COALESCE((SELECT CONCAT(N'artifact_id ', artifact_id, N' -- ', artifact_name)
                  FROM GRAC_New.artifact WHERE artifact_code = LTRIM(RTRIM(@artifact_code))),
                 N'not a framework in this database'),
        N'. Set one and leave the other NULL. Nothing was changed.');
    -- THROW, not RAISERROR: it reaches the CATCH block below, which rolls
    -- the transaction back. RAISERROR would leave it open.
    THROW 50610, @error, 1;
END

-- Only the code was given: resolve it to an id.
IF @artifact_id IS NULL
BEGIN
    SELECT @artifact_id = artifact_id FROM GRAC_New.artifact
    WHERE artifact_code = LTRIM(RTRIM(@artifact_code));

    IF @artifact_id IS NULL
    BEGIN
        SET @error = CONCAT(N'No framework found with artifact_code = ''', LTRIM(RTRIM(@artifact_code)),
                            N'''. Nothing was changed. Pick one from: SELECT artifact_id, artifact_code, artifact_name FROM GRAC_New.artifact ORDER BY artifact_code;');
        THROW 50605, @error, 1;
    END
END

SELECT @artifact_name = artifact_name FROM GRAC_New.artifact WHERE artifact_id = @artifact_id;

IF @artifact_name IS NULL
BEGIN
    SET @error = CONCAT(N'No artifact found with artifact_id = ', @artifact_id,
                        N'. Nothing was changed. Pick one from: SELECT artifact_id, artifact_code, artifact_name FROM GRAC_New.artifact ORDER BY artifact_code;');
    THROW 50606, @error, 1;
END

PRINT CONCAT(N'070: framework ', @artifact_id, N' -- ', @artifact_name,
             N' | mode ', CASE WHEN @apply = 1 THEN N'APPLY' ELSE N'DRY RUN' END, N'.');
PRINT N'      Clearing Source Structure + Source Statements. Artifact, releases and classifications are kept.';

-- ---------------------------------------------------------------
-- 1. Resolve the scope
--
-- Everything below reads these sets and never re-derives membership, so
-- a row cannot be in scope for one step and out of it for the next.
--
-- #stmt is a UNION of the two routes to a statement -- by release and by
-- structure node. They should agree; a statement whose structure_node_id
-- sits in this framework while its release_id points elsewhere is
-- corrupt, and catching it here beats leaving a node undeletable at
-- step 6.
-- ---------------------------------------------------------------
SELECT release_id INTO #rel
FROM GRAC_New.release WHERE artifact_id = @artifact_id;
CREATE UNIQUE CLUSTERED INDEX ux_rel ON #rel(release_id);

SELECT n.structure_node_id
INTO #node
FROM GRAC_New.source_structure_node n
JOIN #rel r ON r.release_id = n.release_id;
CREATE UNIQUE CLUSTERED INDEX ux_node ON #node(structure_node_id);

SELECT framework_statement_id
INTO #stmt
FROM (
    SELECT fs.framework_statement_id
    FROM GRAC_New.framework_statement fs
    JOIN #rel r ON r.release_id = fs.release_id
    UNION
    SELECT fs.framework_statement_id
    FROM GRAC_New.framework_statement fs
    JOIN #node n ON n.structure_node_id = fs.structure_node_id
) d;
CREATE UNIQUE CLUSTERED INDEX ux_stmt ON #stmt(framework_statement_id);

-- Legacy pre-019 obligations, but ONLY those naming a statement or a
-- node that is going. A legacy row naming just a release keeps its
-- release and stays.
SELECT o.obligation_id
INTO #legacyobl
FROM GRAC_New.obligation o
WHERE o.framework_statement_id IN (SELECT framework_statement_id FROM #stmt)
   OR o.structure_node_id      IN (SELECT structure_node_id FROM #node);
CREATE UNIQUE CLUSTERED INDEX ux_legacyobl ON #legacyobl(obligation_id);

-- Mapping-row ids captured BEFORE the deletes, so section 7 can still
-- find them for the change_management cleanup.
SELECT m.statement_requirement_map_id
INTO #srqmap
FROM GRAC_New.framework_statement_requirement_map m
JOIN #stmt s ON s.framework_statement_id = m.framework_statement_id;

-- Statement-bearing rows only. A NULL framework_statement_id means the
-- row maps an obligation to a practice for a release that is staying.
SELECT m.obligation_map_id
INTO #oblmap
FROM GRAC_New.obligation_requirement_release_map m
WHERE m.framework_statement_id IN (SELECT framework_statement_id FROM #stmt);

-- structure_node_id is NOT NULL on this table, so every row for a node
-- in scope has to go. release_id and artifact_id are denormalised copies
-- and are not used to widen the scope.
SELECT m.source_control_map_id
INTO #scmap
FROM GRAC_New.source_control_map m
WHERE m.structure_node_id IN (SELECT structure_node_id FROM #node);

-- ---------------------------------------------------------------
-- 2. Master row counts, captured before anything is deleted
--
-- Section 8 compares these. The whole point of the script is that these
-- numbers do not move.
-- ---------------------------------------------------------------
CREATE TABLE #before(table_name NVARCHAR(128) NOT NULL PRIMARY KEY, row_count BIGINT NOT NULL);

INSERT #before(table_name, row_count)
SELECT N'requirement',                      COUNT_BIG(1) FROM GRAC_New.requirement
UNION ALL SELECT N'control',                COUNT_BIG(1) FROM GRAC_New.control
UNION ALL SELECT N'control_keyword',        COUNT_BIG(1) FROM GRAC_New.control_keyword
UNION ALL SELECT N'control_requirement_map',COUNT_BIG(1) FROM GRAC_New.control_requirement_map
UNION ALL SELECT N'requirement_obligation', COUNT_BIG(1) FROM GRAC_New.requirement_obligation
UNION ALL SELECT N'requirement_obligation_evidence', COUNT_BIG(1) FROM GRAC_New.requirement_obligation_evidence
UNION ALL SELECT N'artifact',               COUNT_BIG(1) FROM GRAC_New.artifact
UNION ALL SELECT N'release',                COUNT_BIG(1) FROM GRAC_New.release
UNION ALL SELECT N'statement_classification',COUNT_BIG(1) FROM GRAC_New.statement_classification;

-- ---------------------------------------------------------------
-- 3. Impact report, built before the first DELETE
-- ---------------------------------------------------------------
CREATE TABLE #impact(
  seq INT NOT NULL PRIMARY KEY,
  action NVARCHAR(20) NOT NULL,
  table_name NVARCHAR(128) NOT NULL,
  rows_affected BIGINT NOT NULL,
  note NVARCHAR(220) NULL);

INSERT #impact(seq, action, table_name, rows_affected, note) VALUES
 (1, N'unmap',  N'obligation_framework_statement_map',
     CASE WHEN OBJECT_ID('GRAC_New.obligation_framework_statement_map','U') IS NULL THEN 0 ELSE
       (SELECT COUNT_BIG(1) FROM GRAC_New.obligation_framework_statement_map m
        WHERE m.framework_statement_id IN (SELECT framework_statement_id FROM #stmt)) END,
     N'Obligation masters kept'),
 (2, N'unmap',  N'framework_statement_requirement_map', (SELECT COUNT_BIG(1) FROM #srqmap), N'Practices kept'),
 (3, N'unmap',  N'framework_statement_control_map',
     (SELECT COUNT_BIG(1) FROM GRAC_New.framework_statement_control_map m
      WHERE m.framework_statement_id IN (SELECT framework_statement_id FROM #stmt)), N'Controls kept'),
 (4, N'unmap',  N'obligation_requirement_release_map', (SELECT COUNT_BIG(1) FROM #oblmap),
     N'Statement-bearing rows only; NULL-statement rows kept'),
 (5, N'unmap',  N'source_control_map',                 (SELECT COUNT_BIG(1) FROM #scmap), N'Controls kept'),
 (6, N'delete', N'obligation_evidence_type',
     (SELECT COUNT_BIG(1) FROM GRAC_New.obligation_evidence_type e
      WHERE e.obligation_id IN (SELECT obligation_id FROM #legacyobl)), N'Children of the legacy rows below'),
 (7, N'delete', N'obligation (legacy, pre-019)',       (SELECT COUNT_BIG(1) FROM #legacyobl),
     N'Only rows naming a deleted statement or node'),
 (8, N'delete', N'framework_statement',                (SELECT COUNT_BIG(1) FROM #stmt), NULL),
 (9, N'delete', N'source_structure_node',              (SELECT COUNT_BIG(1) FROM #node), NULL),
 (10,N'keep',   N'statement_classification',
     (SELECT COUNT_BIG(1) FROM GRAC_New.statement_classification c
      WHERE c.release_id IN (SELECT release_id FROM #rel)), N'Kept on purpose'),
 (11,N'keep',   N'release',                            (SELECT COUNT_BIG(1) FROM #rel), N'Kept on purpose'),
 (12,N'keep',   N'artifact',                           1, N'Kept on purpose');

SELECT seq, action, table_name, rows_affected, note FROM #impact ORDER BY seq;

-- ---------------------------------------------------------------
-- 4. Unmap. Every statement here deletes a row that JOINS two things
--    and keeps both of them.
-- ---------------------------------------------------------------
IF OBJECT_ID('GRAC_New.obligation_framework_statement_map','U') IS NOT NULL
    DELETE m FROM GRAC_New.obligation_framework_statement_map m
    WHERE m.framework_statement_id IN (SELECT framework_statement_id FROM #stmt);

DELETE m FROM GRAC_New.framework_statement_requirement_map m
WHERE m.framework_statement_id IN (SELECT framework_statement_id FROM #stmt);

DELETE m FROM GRAC_New.framework_statement_control_map m
WHERE m.framework_statement_id IN (SELECT framework_statement_id FROM #stmt);

DELETE m FROM GRAC_New.obligation_requirement_release_map m
WHERE m.obligation_map_id IN (SELECT obligation_map_id FROM #oblmap);

DELETE m FROM GRAC_New.source_control_map m
WHERE m.source_control_map_id IN (SELECT source_control_map_id FROM #scmap);

-- ---------------------------------------------------------------
-- 5. Legacy obligations, children first
-- ---------------------------------------------------------------
DELETE e FROM GRAC_New.obligation_evidence_type e
WHERE e.obligation_id IN (SELECT obligation_id FROM #legacyobl);

DELETE o FROM GRAC_New.obligation o
WHERE o.obligation_id IN (SELECT obligation_id FROM #legacyobl);

-- ---------------------------------------------------------------
-- 6. Statements, then the structure tree
--
-- Statements first: framework_statement.structure_node_id points into
-- the tree, so no node can go while a statement still names it.
--
-- classification_id also points out of framework_statement, at
-- statement_classification -- which is why deleting statements does not
-- disturb the classifications. The arrow runs the other way.
-- ---------------------------------------------------------------
DELETE fs FROM GRAC_New.framework_statement fs
WHERE fs.framework_statement_id IN (SELECT framework_statement_id FROM #stmt);

-- parent_node_id is self-referencing, so the tree comes apart from the
-- leaves inward. Each pass deletes the in-scope nodes nothing still
-- points at; repeat until a pass removes nothing.
--
-- The loop is bounded. If it stalls with nodes left, something outside
-- this framework is parented onto a node inside it -- which should be
-- impossible, since a child shares its parent's release -- and the
-- script aborts rather than leaving the tree half-dismantled.
WHILE 1 = 1
BEGIN
    SET @loop = @loop + 1;

    DELETE n FROM GRAC_New.source_structure_node n
    WHERE n.structure_node_id IN (SELECT structure_node_id FROM #node)
      AND NOT EXISTS(SELECT 1 FROM GRAC_New.source_structure_node c
                     WHERE c.parent_node_id = n.structure_node_id);

    SET @gone = @@ROWCOUNT;
    IF @gone = 0 BREAK;

    IF @loop > 100
    BEGIN
        SET @error = N'Source structure tree is deeper than 100 levels, or contains a parent cycle. Nothing was committed.';
        THROW 50607, @error, 1;
    END
END

IF EXISTS(SELECT 1 FROM GRAC_New.source_structure_node n
          WHERE n.structure_node_id IN (SELECT structure_node_id FROM #node))
BEGIN
    SET @error = CONCAT(N'Could not remove ',
                        (SELECT COUNT_BIG(1) FROM GRAC_New.source_structure_node n
                         WHERE n.structure_node_id IN (SELECT structure_node_id FROM #node)),
                        N' source structure node(s): something outside this framework is parented onto a node inside it. Nothing was committed.');
    THROW 50608, @error, 1;
END

-- ---------------------------------------------------------------
-- 7. Governance leftovers
--
-- Not foreign-key bound, so none of this blocked the deletes above. A
-- change_management row still Pending Approval against a record that no
-- longer exists is the one that matters: a checker can approve it, and
-- the apply then fails.
--
-- Scoped to the exact record ids removed above. Artifacts, releases and
-- classifications are absent from this list because their records are
-- still there -- their change requests remain valid.
--
-- Note on 'source-control-mappings': cm_entity_master points that entity
-- code at source_control_map, but cm_get_repository and the save path
-- both read and write framework_statement_requirement_map for it, so its
-- record_id is a statement_requirement_map_id. Both id sets are covered,
-- because rows went from both tables.
-- ---------------------------------------------------------------
IF @clear_change_requests = 1
BEGIN
    CREATE TABLE #cr(change_request_id BIGINT NOT NULL PRIMARY KEY);

    INSERT #cr(change_request_id)
    SELECT DISTINCT cm.change_request_id
    FROM GRAC_New.change_management cm
    WHERE (cm.entity_type = N'source-structure'        AND cm.record_id IN (SELECT structure_node_id FROM #node))
       OR (cm.entity_type = N'framework-statements'    AND cm.record_id IN (SELECT framework_statement_id FROM #stmt))
       OR (cm.entity_type = N'source-control-mappings' AND (cm.record_id IN (SELECT statement_requirement_map_id FROM #srqmap)
                                                         OR cm.record_id IN (SELECT source_control_map_id FROM #scmap)))
       OR (cm.entity_type = N'obligation-mappings'     AND cm.record_id IN (SELECT obligation_map_id FROM #oblmap));

    DELETE f FROM GRAC_New.change_management_field f
    JOIN #cr c ON c.change_request_id = f.change_request_id;

    DELETE cm FROM GRAC_New.change_management cm
    JOIN #cr c ON c.change_request_id = cm.change_request_id;

    -- PRINT takes a scalar expression and nothing else -- a subquery here is
    -- Msg 1046, "Subqueries are not allowed in this context", at COMPILE time,
    -- so the whole batch dies before a single row is touched. Count into a
    -- variable first.
    SELECT @cr_count = COUNT_BIG(1) FROM #cr;
    PRINT CONCAT(N'  change_management rows cleared: ', @cr_count, N'.');
END
ELSE
    PRINT N'  change_management left as-is (@clear_change_requests = 0). Pending requests against deleted statements will fail on approval.';

IF @clear_change_events = 1
BEGIN
    CREATE TABLE #ce(change_event_id BIGINT NOT NULL PRIMARY KEY);

    INSERT #ce(change_event_id)
    SELECT DISTINCT e.change_event_id
    FROM GRAC_New.change_event e
    WHERE (e.entity_type = N'source-structure'     AND e.entity_id IN (SELECT structure_node_id FROM #node))
       OR (e.entity_type = N'framework-statements' AND e.entity_id IN (SELECT framework_statement_id FROM #stmt));

    DELETE n FROM GRAC_New.notification n
    WHERE n.impact_analysis_id IN (SELECT ia.impact_analysis_id FROM GRAC_New.impact_analysis ia
                                   JOIN #ce c ON c.change_event_id = ia.change_event_id);

    DELETE ia FROM GRAC_New.impact_analysis ia
    JOIN #ce c ON c.change_event_id = ia.change_event_id;

    DELETE e FROM GRAC_New.change_event e
    JOIN #ce c ON c.change_event_id = e.change_event_id;

    SELECT @ce_count = COUNT_BIG(1) FROM #ce;
    PRINT CONCAT(N'  change_event rows cleared: ', @ce_count, N'.');
END

-- ---------------------------------------------------------------
-- 8. Two assertions, two grids
--
-- First grid -- what must NOT move. The six master tables and the three
-- container tables. Every row reads 'preserved' on a healthy run; one
-- row's difference means something deleted more than it should have and
-- the whole transaction is thrown away.
--
-- Second grid -- what MUST move. The two target tables, counted within
-- this framework. Both have to reach zero, or the clear was incomplete
-- and is likewise thrown away.
--
-- Read them together: the first says nothing extra went, the second says
-- what was meant to go actually went.
-- ---------------------------------------------------------------
CREATE TABLE #after(table_name NVARCHAR(128) NOT NULL PRIMARY KEY, row_count BIGINT NOT NULL);

INSERT #after(table_name, row_count)
SELECT N'requirement',                      COUNT_BIG(1) FROM GRAC_New.requirement
UNION ALL SELECT N'control',                COUNT_BIG(1) FROM GRAC_New.control
UNION ALL SELECT N'control_keyword',        COUNT_BIG(1) FROM GRAC_New.control_keyword
UNION ALL SELECT N'control_requirement_map',COUNT_BIG(1) FROM GRAC_New.control_requirement_map
UNION ALL SELECT N'requirement_obligation', COUNT_BIG(1) FROM GRAC_New.requirement_obligation
UNION ALL SELECT N'requirement_obligation_evidence', COUNT_BIG(1) FROM GRAC_New.requirement_obligation_evidence
UNION ALL SELECT N'artifact',               COUNT_BIG(1) FROM GRAC_New.artifact
UNION ALL SELECT N'release',                COUNT_BIG(1) FROM GRAC_New.release
UNION ALL SELECT N'statement_classification',COUNT_BIG(1) FROM GRAC_New.statement_classification;

SELECT @nodes_left = COUNT_BIG(1) FROM GRAC_New.source_structure_node n
WHERE n.structure_node_id IN (SELECT structure_node_id FROM #node);

SELECT @stmts_left = COUNT_BIG(1) FROM GRAC_New.framework_statement fs
WHERE fs.framework_statement_id IN (SELECT framework_statement_id FROM #stmt);

SELECT b.table_name,
       before_rows = b.row_count,
       after_rows  = a.row_count,
       verdict     = CASE WHEN a.row_count = b.row_count THEN N'preserved' ELSE N'CHANGED' END
FROM #before b
JOIN #after  a ON a.table_name = b.table_name
ORDER BY b.table_name;

-- The other half of the picture. The grid above lists only the tables
-- that must NOT move, so every row in it reads 'preserved' on a healthy
-- run -- which tells you nothing about whether the clear actually
-- happened. These two are the tables that must move, counted inside this
-- framework's scope, and both have to reach zero.
SELECT scope = CONCAT(N'framework ', @artifact_id, N' -- ', @artifact_name),
       structure_nodes_before = (SELECT rows_affected FROM #impact WHERE table_name = N'source_structure_node'),
       structure_nodes_left   = @nodes_left,
       statements_before      = (SELECT rows_affected FROM #impact WHERE table_name = N'framework_statement'),
       statements_left        = @stmts_left,
       verdict                = CASE WHEN @nodes_left = 0 AND @stmts_left = 0
                                     THEN N'cleared' ELSE N'INCOMPLETE' END;

IF @nodes_left <> 0 OR @stmts_left <> 0
BEGIN
    SET @error = CONCAT(N'The clear is incomplete: ', @nodes_left, N' source structure node(s) and ',
                        @stmts_left, N' statement(s) are still present for this framework. Nothing was committed.');
    THROW 50611, @error, 1;
END

IF EXISTS(SELECT 1 FROM #before b JOIN #after a ON a.table_name = b.table_name
          WHERE a.row_count <> b.row_count)
BEGIN
    SET @error = STUFF((
        SELECT N', ' + b.table_name + N' ' + CAST(b.row_count AS NVARCHAR(20))
                     + N' -> ' + CAST(a.row_count AS NVARCHAR(20))
        FROM #before b JOIN #after a ON a.table_name = b.table_name
        WHERE a.row_count <> b.row_count
        FOR XML PATH('')), 1, 2, N'');
    SET @error = CONCAT(N'A table this script must not touch changed row count: ', @error,
                        N'. Only source_structure_node, framework_statement and their mapping rows may move. Nothing was committed.');
    THROW 50609, @error, 1;
END

-- ---------------------------------------------------------------
-- 9. Commit, or throw the dry run away
-- ---------------------------------------------------------------
IF @apply = 1
BEGIN
    COMMIT TRANSACTION;
    PRINT CONCAT(N'070 committed. Framework ', @artifact_id, N' -- ', @artifact_name,
                 N' -- Source Structure and Source Statements cleared.');
    PRINT N'Artifact, releases and classifications kept. Practices, Controls and Obligation masters kept; only their mapping rows went.';
    PRINT N'Re-import order: Source Structure, then the statements, then the Practice mapping, then the Obligations.';
END
ELSE
BEGIN
    ROLLBACK TRANSACTION;
    PRINT N'070 DRY RUN -- every delete above was rolled back. Set @apply = 1 to commit.';
    PRINT N'There is no rollback script for the committed form. Take a backup first.';
END
END TRY
BEGIN CATCH
  IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
  THROW;
END CATCH
GO

-- ---------------------------------------------------------------
-- Verification -- run after @apply = 1
-- ---------------------------------------------------------------
-- Per framework: the container should still be there, with its releases
-- and classifications, and zero nodes and statements for the one cleared.
SELECT a.artifact_id, a.artifact_code, a.artifact_name, a.status,
       releases        = (SELECT COUNT_BIG(1) FROM GRAC_New.release r WHERE r.artifact_id = a.artifact_id),
       classifications = (SELECT COUNT_BIG(1) FROM GRAC_New.statement_classification c
                          JOIN GRAC_New.release r ON r.release_id = c.release_id
                          WHERE r.artifact_id = a.artifact_id),
       structure_nodes = (SELECT COUNT_BIG(1) FROM GRAC_New.source_structure_node n
                          JOIN GRAC_New.release r ON r.release_id = n.release_id
                          WHERE r.artifact_id = a.artifact_id),
       statements      = (SELECT COUNT_BIG(1) FROM GRAC_New.framework_statement fs
                          JOIN GRAC_New.release r ON r.release_id = fs.release_id
                          WHERE r.artifact_id = a.artifact_id)
FROM GRAC_New.artifact a
ORDER BY a.artifact_code;
GO

-- Orphan sweep. Every count must be 0 -- a non-zero row means something
-- was missed and now points at an id that no longer resolves.
SELECT orphan = N'framework_statement -> source_structure_node',       rows_found = COUNT_BIG(1)
FROM GRAC_New.framework_statement fs
WHERE fs.structure_node_id IS NOT NULL
  AND NOT EXISTS(SELECT 1 FROM GRAC_New.source_structure_node n WHERE n.structure_node_id = fs.structure_node_id)
UNION ALL
SELECT N'framework_statement_requirement_map -> statement', COUNT_BIG(1)
FROM GRAC_New.framework_statement_requirement_map m
WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement fs WHERE fs.framework_statement_id = m.framework_statement_id)
UNION ALL
SELECT N'framework_statement_control_map -> statement', COUNT_BIG(1)
FROM GRAC_New.framework_statement_control_map m
WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement fs WHERE fs.framework_statement_id = m.framework_statement_id)
UNION ALL
SELECT N'source_control_map -> source_structure_node', COUNT_BIG(1)
FROM GRAC_New.source_control_map m
WHERE NOT EXISTS(SELECT 1 FROM GRAC_New.source_structure_node n WHERE n.structure_node_id = m.structure_node_id)
UNION ALL
SELECT N'obligation_requirement_release_map -> statement', COUNT_BIG(1)
FROM GRAC_New.obligation_requirement_release_map m
WHERE m.framework_statement_id IS NOT NULL
  AND NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement fs WHERE fs.framework_statement_id = m.framework_statement_id);
GO

-- Practices and Obligations that are now mapped to no statement. Not an
-- error -- they are masters, and the re-import will map them again -- but
-- this is the list to expect to shrink back once the loaders have run.
SELECT unmapped = N'Practice', total = COUNT_BIG(1)
FROM GRAC_New.requirement q
WHERE q.status = N'Active'
  AND NOT EXISTS(SELECT 1 FROM GRAC_New.framework_statement_requirement_map m
                 WHERE m.requirement_id = q.requirement_id AND m.status = N'Active')
UNION ALL
SELECT N'Obligation', COUNT_BIG(1)
FROM GRAC_New.requirement_obligation o
WHERE o.status = N'Active'
  AND NOT EXISTS(SELECT 1 FROM GRAC_New.obligation_requirement_release_map m
                 WHERE m.obligation_id = o.obligation_id AND m.status = N'Active');
GO
