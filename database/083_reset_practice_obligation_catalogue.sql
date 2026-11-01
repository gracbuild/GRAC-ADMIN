/* =====================================================================
   083_reset_practice_obligation_catalogue.sql

   Empties the Practice and Obligation catalogue -- every Practice, every
   Obligation, all their detail and evidence specs and EVERY mapping --
   so 080 / 081 load the ISO/IEC 27002 ver1.8 catalogue into an empty
   catalogue (PR-001 .. PR-382 then match the workbook's Practice Codes).
   Identity columns are reset only on request -- see below.

   grac_practice IS NEVER TOUCHED
   ------------------------------
   grac_practice is the Practice Management application: organizations,
   employees, risk register, documents, tasks, gaps -- and the
   organizations' copies of the repository (organization_requirement,
   organization_obligation, statement maps ...) that their practice
   instances, risks and tasks hang off. This script does not delete,
   truncate or disable anything there.

   IDENTITY RESET -- @reset_identity (default 0)
   ---------------------------------------------
   Those organization copies carry the OLD GRAC_New ids. Reseeding would
   hand the same ids to the new Practices / Obligations and silently link
   organization data to the wrong records. So by default the ids are NOT
   reset: new rows continue above the old ids, and the old copies simply
   remain copies of the old catalogue. (Practice codes still restart at
   PR-001 -- 080 numbers from the codes present, and the table is empty.)

   @reset_identity = 1 reseeds the emptied tables to 0, and is refused
   while any grac_practice repository-copy table holds rows.

   ORDER
   -----
     1. 083 (this file)   @commit_cleanup = 0 first (dry run), then 1
     2. 080_iso_27002_v18_practices.sql
     3. 081_iso_27002_v18_obligations.sql
     4. 082_iso_27002_v18_remove_source_mapping.sql  -- only if you want
        each Practice / Obligation on its home statement alone

   WHAT IT CLEARS (GRAC_New)
   -------------------------
     requirement, requirement_obligation, legacy obligation
     framework_statement_requirement_map    Practice <-> Statement
     control_requirement_map                Control  <-> Practice
     obligation_framework_statement_map     Obligation <-> Statement
     obligation_requirement_release_map     Practice/Obligation matrix
     typed detail (state / execution / assurance / event response /
       constraint / retention), requirement_obligation_evidence,
       obligation_*_evidence_link, obligation_evidence_type
     assurance runtime: assurance_event_occurrence, _checklist_item,
       _checklist_evidence
     change_management (+ _field) rows for Practice / Obligation entities
       -- a pending change request would otherwise apply to whichever new
       record inherits the old id
     cm_cascade_deactivation, approval_action, change_event /
       impact_analysis / notification rows for those entities (when the
       tables exist and are not trigger-protected)

   WHAT IT KEEPS
   -------------
     authority, artifact, release, source_structure_node,
     framework_statement and classifications, control and its masters,
     reference_option, evidence_type_master, obligation_type_master,
     event_type_master, sla_master, organization, users / roles / menus,
     and the whole grac_practice schema.
     audit_trace* -- append-only by trigger. A 'Reset: migration 083'
     marker event is written; 080 / 081 / 082 and their rollbacks only
     consider their own audit events written AFTER the latest marker, so
     the old events cannot be confused with records that reuse an id.

   UTF-8 with BOM. sqlcmd -S <server> -d <database> -f 65001 -i 083_reset_practice_obligation_catalogue.sql
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID('tempdb..#cleared') IS NOT NULL DROP TABLE #cleared;
GO

DECLARE @commit_cleanup BIT = 0;            -- 0 = dry run (ROLLBACK). 1 = commit.
DECLARE @reset_identity BIT = 0;            -- 1 = reseed emptied tables to 0 (refused while organization copies exist)
DECLARE @by NVARCHAR(100) = N'build@grac.in';

DECLARE @sql NVARCHAR(MAX), @tbl NVARCHAR(400), @obj INT, @has_trigger BIT, @has_inbound_fk BIT,
        @trg NVARCHAR(400), @errmsg NVARCHAR(2048), @rounds INT, @deleted BIGINT, @n BIGINT, @committed BIT = 0;
DECLARE @scope NVARCHAR(MAX) =
    N'(entity_type IN (N''requirements'', N''requirement'', N''practice'', N''practices'', N''obligations'', N''obligation'', N''source-control-mappings'', N''control-requirement-mappings'', N''framework-statement-requirement-mappings'') '
  + N'OR entity_type LIKE N''obligation%'' OR entity_type LIKE N''requirement%'' OR entity_type LIKE N''practice%'')';

IF SCHEMA_ID(N'GRAC_New') IS NULL
    THROW 50900, 'Schema GRAC_New is missing (or not visible to this login). Run as the schema owner.', 1;

IF @commit_cleanup = 0
    PRINT N'083 DRY RUN -- everything is rolled back at the end. Set @commit_cleanup = 1 to apply.';
ELSE
    PRINT N'083 COMMIT MODE -- the Practice and Obligation catalogue will be permanently deleted.';

-- Identity reset is only safe when no organization copy carries old ids.
IF @reset_identity = 1 AND SCHEMA_ID(N'grac_practice') IS NOT NULL
   AND EXISTS(SELECT 1 FROM sys.tables t JOIN sys.partitions p ON p.object_id = t.object_id AND p.index_id IN (0,1)
              WHERE t.schema_id = SCHEMA_ID(N'grac_practice') AND t.name IN (N'organization_requirement', N'organization_obligation', N'organization_obligation_evidence', N'organization_obligation_requirement_map', N'organization_repository_requirement', N'organization_repository_control', N'organization_statement_requirement_map', N'organization_statement_practice_mapping', N'organization_control', N'organization_control_requirement', N'organization_control_requirement_map', N'organization_source_control_map', N'practice', N'practice_obligation', N'practice_instance', N'practice_instance_obligation') AND p.rows > 0)
BEGIN
  SELECT Section = N'grac_practice repository copies holding old ids', t.name, rows = SUM(p.rows)
  FROM sys.tables t JOIN sys.partitions p ON p.object_id = t.object_id AND p.index_id IN (0,1)
  WHERE t.schema_id = SCHEMA_ID(N'grac_practice') AND t.name IN (N'organization_requirement', N'organization_obligation', N'organization_obligation_evidence', N'organization_obligation_requirement_map', N'organization_repository_requirement', N'organization_repository_control', N'organization_statement_requirement_map', N'organization_statement_practice_mapping', N'organization_control', N'organization_control_requirement', N'organization_control_requirement_map', N'organization_source_control_map', N'practice', N'practice_obligation', N'practice_instance', N'practice_instance_obligation')
  GROUP BY t.name HAVING SUM(p.rows) > 0 ORDER BY t.name;
  THROW 50902, '@reset_identity = 1 refused: organization copies in grac_practice still carry the old Practice / Obligation ids, and reseeding would link them to the new records. Run with @reset_identity = 0.', 1;
END

SELECT Phase = N'BEFORE', table_name = x.t, rows = x.n FROM (
SELECT N'GRAC_New.assurance_checklist_evidence', CASE WHEN OBJECT_ID(N'GRAC_New.assurance_checklist_evidence','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.assurance_checklist_evidence') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.assurance_checklist_item', CASE WHEN OBJECT_ID(N'GRAC_New.assurance_checklist_item','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.assurance_checklist_item') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.assurance_event_occurrence', CASE WHEN OBJECT_ID(N'GRAC_New.assurance_event_occurrence','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.assurance_event_occurrence') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.obligation_state_evidence_link', CASE WHEN OBJECT_ID(N'GRAC_New.obligation_state_evidence_link','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.obligation_state_evidence_link') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.obligation_execution_evidence_link', CASE WHEN OBJECT_ID(N'GRAC_New.obligation_execution_evidence_link','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.obligation_execution_evidence_link') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.obligation_assurance_evidence_link', CASE WHEN OBJECT_ID(N'GRAC_New.obligation_assurance_evidence_link','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.obligation_assurance_evidence_link') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.obligation_event_response_evidence_link', CASE WHEN OBJECT_ID(N'GRAC_New.obligation_event_response_evidence_link','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.obligation_event_response_evidence_link') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.obligation_constraint_evidence_link', CASE WHEN OBJECT_ID(N'GRAC_New.obligation_constraint_evidence_link','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.obligation_constraint_evidence_link') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.obligation_retention_evidence_link', CASE WHEN OBJECT_ID(N'GRAC_New.obligation_retention_evidence_link','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.obligation_retention_evidence_link') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.obligation_evidence_type', CASE WHEN OBJECT_ID(N'GRAC_New.obligation_evidence_type','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.obligation_evidence_type') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.requirement_obligation_evidence', CASE WHEN OBJECT_ID(N'GRAC_New.requirement_obligation_evidence','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.requirement_obligation_evidence') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.obligation_state_rule', CASE WHEN OBJECT_ID(N'GRAC_New.obligation_state_rule','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.obligation_state_rule') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.obligation_execution_spec', CASE WHEN OBJECT_ID(N'GRAC_New.obligation_execution_spec','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.obligation_execution_spec') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.obligation_assurance_spec', CASE WHEN OBJECT_ID(N'GRAC_New.obligation_assurance_spec','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.obligation_assurance_spec') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.obligation_event_response', CASE WHEN OBJECT_ID(N'GRAC_New.obligation_event_response','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.obligation_event_response') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.obligation_constraint_rule', CASE WHEN OBJECT_ID(N'GRAC_New.obligation_constraint_rule','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.obligation_constraint_rule') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.obligation_retention_spec', CASE WHEN OBJECT_ID(N'GRAC_New.obligation_retention_spec','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.obligation_retention_spec') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.obligation_framework_statement_map', CASE WHEN OBJECT_ID(N'GRAC_New.obligation_framework_statement_map','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.obligation_framework_statement_map') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.obligation_requirement_release_map', CASE WHEN OBJECT_ID(N'GRAC_New.obligation_requirement_release_map','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.obligation_requirement_release_map') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.requirement_obligation', CASE WHEN OBJECT_ID(N'GRAC_New.requirement_obligation','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.requirement_obligation') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.obligation', CASE WHEN OBJECT_ID(N'GRAC_New.obligation','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.obligation') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.framework_statement_requirement_map', CASE WHEN OBJECT_ID(N'GRAC_New.framework_statement_requirement_map','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.framework_statement_requirement_map') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.control_requirement_map', CASE WHEN OBJECT_ID(N'GRAC_New.control_requirement_map','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.control_requirement_map') AND p.index_id IN (0,1)) END
UNION ALL SELECT N'GRAC_New.requirement', CASE WHEN OBJECT_ID(N'GRAC_New.requirement','U') IS NULL THEN NULL ELSE (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = OBJECT_ID(N'GRAC_New.requirement') AND p.index_id IN (0,1)) END
) x(t, n);

CREATE TABLE #cleared(table_name NVARCHAR(300) NOT NULL, rows_deleted BIGINT NULL);

BEGIN TRY
BEGIN TRANSACTION;


-- =====================================================================
-- 2. Loosely linked workflow rows (no foreign key; matched on entity type)
--    Dynamic SQL so a table with another shape is skipped, not fatal.
-- =====================================================================
IF OBJECT_ID(N'GRAC_New.change_management','U') IS NOT NULL AND COL_LENGTH(N'GRAC_New.change_management', N'entity_type') IS NOT NULL
BEGIN
    IF OBJECT_ID('tempdb..#cr') IS NOT NULL DROP TABLE #cr;
    CREATE TABLE #cr(change_request_id BIGINT PRIMARY KEY);
    SET @sql = N'INSERT #cr SELECT change_request_id FROM GRAC_New.change_management WHERE ' + @scope + N';';
    EXEC sp_executesql @sql;
    -- whole bundles, and child requests of anything in scope
    IF COL_LENGTH(N'GRAC_New.change_management', N'bundle_id') IS NOT NULL
        EXEC sp_executesql N'INSERT #cr SELECT c.change_request_id FROM GRAC_New.change_management c
                             WHERE c.bundle_id IN (SELECT x.bundle_id FROM GRAC_New.change_management x JOIN #cr r ON r.change_request_id = x.change_request_id WHERE x.bundle_id IS NOT NULL)
                               AND NOT EXISTS(SELECT 1 FROM #cr r WHERE r.change_request_id = c.change_request_id);';
    IF COL_LENGTH(N'GRAC_New.change_management', N'parent_change_request_id') IS NOT NULL
    BEGIN
        SET @n = 1;
        WHILE @n > 0
        BEGIN
            EXEC sp_executesql N'INSERT #cr SELECT c.change_request_id FROM GRAC_New.change_management c
                                 JOIN #cr p ON p.change_request_id = c.parent_change_request_id
                                 WHERE NOT EXISTS(SELECT 1 FROM #cr r WHERE r.change_request_id = c.change_request_id);';
            SET @n = @@ROWCOUNT;
        END
    END
    IF OBJECT_ID(N'GRAC_New.change_management_field','U') IS NOT NULL
       AND COL_LENGTH(N'GRAC_New.change_management_field', N'change_request_id') IS NOT NULL
    BEGIN
        EXEC sp_executesql N'DELETE f FROM GRAC_New.change_management_field f JOIN #cr r ON r.change_request_id = f.change_request_id;';
        INSERT #cleared VALUES(N'GRAC_New.change_management_field (practice / obligation requests)', @@ROWCOUNT);
    END
    IF OBJECT_ID(N'GRAC_New.approval_action','U') IS NOT NULL AND COL_LENGTH(N'GRAC_New.approval_action', N'change_request_id') IS NOT NULL
       AND NOT EXISTS(SELECT 1 FROM sys.triggers t WHERE t.parent_id = OBJECT_ID(N'GRAC_New.approval_action') AND t.is_disabled = 0)
    BEGIN
        EXEC sp_executesql N'DELETE a FROM GRAC_New.approval_action a JOIN #cr r ON r.change_request_id = a.change_request_id;';
        INSERT #cleared VALUES(N'GRAC_New.approval_action (by change request)', @@ROWCOUNT);
    END
    EXEC sp_executesql N'DELETE c FROM GRAC_New.change_management c JOIN #cr r ON r.change_request_id = c.change_request_id;';
    INSERT #cleared VALUES(N'GRAC_New.change_management (practice / obligation requests)', @@ROWCOUNT);
END

IF OBJECT_ID(N'GRAC_New.approval_action','U') IS NOT NULL AND COL_LENGTH(N'GRAC_New.approval_action', N'entity_type') IS NOT NULL
   AND NOT EXISTS(SELECT 1 FROM sys.triggers t WHERE t.parent_id = OBJECT_ID(N'GRAC_New.approval_action') AND t.is_disabled = 0)
BEGIN
    SET @sql = N'DELETE FROM GRAC_New.approval_action WHERE ' + @scope + N';';
    EXEC sp_executesql @sql;
    INSERT #cleared VALUES(N'GRAC_New.approval_action (by entity)', @@ROWCOUNT);
END

IF OBJECT_ID(N'GRAC_New.cm_cascade_deactivation','U') IS NOT NULL
   AND COL_LENGTH(N'GRAC_New.cm_cascade_deactivation', N'root_entity_type') IS NOT NULL
   AND COL_LENGTH(N'GRAC_New.cm_cascade_deactivation', N'child_entity_type') IS NOT NULL
BEGIN
    SET @sql = N'DELETE FROM GRAC_New.cm_cascade_deactivation WHERE '
             + REPLACE(@scope, N'entity_type', N'root_entity_type') + N' OR ' + REPLACE(@scope, N'entity_type', N'child_entity_type') + N';';
    EXEC sp_executesql @sql;
    INSERT #cleared VALUES(N'GRAC_New.cm_cascade_deactivation', @@ROWCOUNT);
END

-- change_event -> impact_analysis -> notification, for these entities
IF OBJECT_ID(N'GRAC_New.change_event','U') IS NOT NULL AND OBJECT_ID(N'GRAC_New.impact_analysis','U') IS NOT NULL
   AND COL_LENGTH(N'GRAC_New.change_event', N'entity_type') IS NOT NULL
   AND COL_LENGTH(N'GRAC_New.impact_analysis', N'impacted_entity_type') IS NOT NULL
   AND NOT EXISTS(SELECT 1 FROM sys.triggers t WHERE t.parent_id IN (OBJECT_ID(N'GRAC_New.change_event'), OBJECT_ID(N'GRAC_New.impact_analysis'), OBJECT_ID(N'GRAC_New.notification')) AND t.is_disabled = 0)
BEGIN
    IF OBJECT_ID('tempdb..#ia') IS NOT NULL DROP TABLE #ia;
    CREATE TABLE #ia(impact_analysis_id BIGINT PRIMARY KEY);
    SET @sql = N'INSERT #ia SELECT ia.impact_analysis_id FROM GRAC_New.impact_analysis ia
                 WHERE ' + REPLACE(@scope, N'entity_type', N'ia.impacted_entity_type') + N'
                    OR ia.change_event_id IN (SELECT ce.change_event_id FROM GRAC_New.change_event ce WHERE ' + REPLACE(@scope, N'entity_type', N'ce.entity_type') + N');';
    EXEC sp_executesql @sql;
    IF OBJECT_ID(N'GRAC_New.notification','U') IS NOT NULL AND COL_LENGTH(N'GRAC_New.notification', N'impact_analysis_id') IS NOT NULL
    BEGIN
        EXEC sp_executesql N'DELETE n FROM GRAC_New.notification n JOIN #ia i ON i.impact_analysis_id = n.impact_analysis_id;';
        INSERT #cleared VALUES(N'GRAC_New.notification (practice / obligation impacts)', @@ROWCOUNT);
    END
    EXEC sp_executesql N'DELETE ia FROM GRAC_New.impact_analysis ia JOIN #ia i ON i.impact_analysis_id = ia.impact_analysis_id;';
    INSERT #cleared VALUES(N'GRAC_New.impact_analysis (practice / obligation)', @@ROWCOUNT);
    SET @sql = N'DELETE ce FROM GRAC_New.change_event ce WHERE ' + REPLACE(@scope, N'entity_type', N'ce.entity_type') + N'
                 AND NOT EXISTS(SELECT 1 FROM GRAC_New.impact_analysis ia WHERE ia.change_event_id = ce.change_event_id);';
    EXEC sp_executesql @sql;
    INSERT #cleared VALUES(N'GRAC_New.change_event (practice / obligation)', @@ROWCOUNT);
END

-- =====================================================================
-- 3. The catalogue itself, children first
-- =====================================================================
IF OBJECT_ID(N'GRAC_New.assurance_checklist_evidence','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.assurance_checklist_evidence; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.assurance_checklist_evidence', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.assurance_checklist_item','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.assurance_checklist_item; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.assurance_checklist_item', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.assurance_event_occurrence','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.assurance_event_occurrence; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.assurance_event_occurrence', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.obligation_state_evidence_link','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.obligation_state_evidence_link; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.obligation_state_evidence_link', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.obligation_execution_evidence_link','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.obligation_execution_evidence_link; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.obligation_execution_evidence_link', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.obligation_assurance_evidence_link','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.obligation_assurance_evidence_link; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.obligation_assurance_evidence_link', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.obligation_event_response_evidence_link','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.obligation_event_response_evidence_link; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.obligation_event_response_evidence_link', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.obligation_constraint_evidence_link','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.obligation_constraint_evidence_link; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.obligation_constraint_evidence_link', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.obligation_retention_evidence_link','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.obligation_retention_evidence_link; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.obligation_retention_evidence_link', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.obligation_evidence_type','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.obligation_evidence_type; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.obligation_evidence_type', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.requirement_obligation_evidence','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.requirement_obligation_evidence; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.requirement_obligation_evidence', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.obligation_state_rule','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.obligation_state_rule; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.obligation_state_rule', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.obligation_execution_spec','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.obligation_execution_spec; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.obligation_execution_spec', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.obligation_assurance_spec','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.obligation_assurance_spec; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.obligation_assurance_spec', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.obligation_event_response','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.obligation_event_response; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.obligation_event_response', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.obligation_constraint_rule','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.obligation_constraint_rule; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.obligation_constraint_rule', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.obligation_retention_spec','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.obligation_retention_spec; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.obligation_retention_spec', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.obligation_framework_statement_map','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.obligation_framework_statement_map; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.obligation_framework_statement_map', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.obligation_requirement_release_map','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.obligation_requirement_release_map; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.obligation_requirement_release_map', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.requirement_obligation','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.requirement_obligation; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.requirement_obligation', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.obligation','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.obligation; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.obligation', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.framework_statement_requirement_map','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.framework_statement_requirement_map; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.framework_statement_requirement_map', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.control_requirement_map','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.control_requirement_map; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.control_requirement_map', @@ROWCOUNT); END
IF OBJECT_ID(N'GRAC_New.requirement','U') IS NOT NULL BEGIN DELETE FROM GRAC_New.requirement; INSERT #cleared(table_name, rows_deleted) VALUES(N'GRAC_New.requirement', @@ROWCOUNT); END

-- Anything still pointing at the catalogue tables would have failed the
-- DELETEs above (foreign keys), so reaching this line means it is clear.

-- Marker that fences off every earlier 080 / 081 / 082 audit event.
INSERT GRAC_New.audit_trace_event
  (entity_type, entity_id, action_type, table_name, record_reference, remarks, status, entered_by)
VALUES (N'requirements', 0, N'Delete', N'requirement', N'Practice & Obligation catalogue',
        N'Reset: migration 083 -- Practice and Obligation catalogue emptied. Earlier 080/081/082 load events no longer apply.',
        N'Active', @by);

SELECT Phase = N'Rows deleted (in transaction)', table_name, rows_deleted FROM #cleared ORDER BY table_name;

IF @commit_cleanup = 1
BEGIN
    COMMIT TRANSACTION;
    SET @committed = 1;
END
ELSE
BEGIN
    ROLLBACK TRANSACTION;
    PRINT N'083 DRY RUN COMPLETE -- rolled back, nothing was deleted. Review the counts, then set @commit_cleanup = 1.';
END

-- =====================================================================
-- 4. Identity reset -- after the commit, empty tables only
--    DBCC CHECKIDENT cannot be rolled back, so it never runs inside the
--    transaction. A table that never held a row is skipped (RESEED 0 on
--    it would make the first id 0).
-- =====================================================================
IF @committed = 1 AND @reset_identity = 1
BEGIN
    DECLARE seed_cur CURSOR LOCAL FAST_FORWARD FOR
        SELECT QUOTENAME(s.name) + N'.' + QUOTENAME(t.name)
        FROM sys.tables t
        JOIN sys.schemas s ON s.schema_id = t.schema_id
        JOIN sys.identity_columns ic ON ic.object_id = t.object_id
        WHERE ic.last_value IS NOT NULL
          AND s.name = N'GRAC_New' AND t.name IN (N'assurance_checklist_evidence', N'assurance_checklist_item', N'assurance_event_occurrence', N'obligation_state_evidence_link', N'obligation_execution_evidence_link', N'obligation_assurance_evidence_link', N'obligation_event_response_evidence_link', N'obligation_constraint_evidence_link', N'obligation_retention_evidence_link', N'obligation_evidence_type', N'requirement_obligation_evidence', N'obligation_state_rule', N'obligation_execution_spec', N'obligation_assurance_spec', N'obligation_event_response', N'obligation_constraint_rule', N'obligation_retention_spec', N'obligation_framework_statement_map', N'obligation_requirement_release_map', N'requirement_obligation', N'obligation', N'framework_statement_requirement_map', N'control_requirement_map', N'requirement');
    OPEN seed_cur;
    FETCH NEXT FROM seed_cur INTO @tbl;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @sql = N'IF NOT EXISTS(SELECT 1 FROM ' + @tbl + N') DBCC CHECKIDENT (''' + REPLACE(@tbl, N'''', N'''''')
                 + N''', RESEED, 0) WITH NO_INFOMSGS; ELSE PRINT N''  ' + REPLACE(@tbl, N'''', N'''''') + N' not empty -- identity left as it is.'';';
        EXEC sp_executesql @sql;
        FETCH NEXT FROM seed_cur INTO @tbl;
    END
    CLOSE seed_cur;
    DEALLOCATE seed_cur;
    PRINT N'083 COMMITTED. Catalogue cleared and identities reset. Next: 080, then 081.';
END
ELSE IF @committed = 1
    PRINT N'083 COMMITTED. Catalogue cleared; identities NOT reset (@reset_identity = 0). Next: 080, then 081.';
END TRY
BEGIN CATCH
    IF CURSOR_STATUS('local','seed_cur') >= 0 BEGIN CLOSE seed_cur; DEALLOCATE seed_cur; END
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    IF @committed = 1
        PRINT N'083: the delete COMMITTED but the identity reset failed. Re-run with @commit_cleanup = 1 to finish the reseed (nothing is left to delete).';
    ELSE
        PRINT N'083 FAILED and was rolled back. Nothing was deleted.';
    THROW;
END CATCH
GO

-- ---------------------------------------------------------------
-- Verification (read only). After a commit every count is 0 and
-- last_value is NULL or 0.
-- ---------------------------------------------------------------
SELECT OBJECT_SCHEMA_NAME(ic.object_id) + N'.' + OBJECT_NAME(ic.object_id) AS table_name,
       remaining  = (SELECT SUM(p.rows) FROM sys.partitions p WHERE p.object_id = ic.object_id AND p.index_id IN (0,1)),
       last_value = CONVERT(BIGINT, ic.last_value)
FROM sys.identity_columns ic
WHERE OBJECT_SCHEMA_NAME(ic.object_id) = N'GRAC_New' AND OBJECT_NAME(ic.object_id) IN (N'assurance_checklist_evidence', N'assurance_checklist_item', N'assurance_event_occurrence', N'obligation_state_evidence_link', N'obligation_execution_evidence_link', N'obligation_assurance_evidence_link', N'obligation_event_response_evidence_link', N'obligation_constraint_evidence_link', N'obligation_retention_evidence_link', N'obligation_evidence_type', N'requirement_obligation_evidence', N'obligation_state_rule', N'obligation_execution_spec', N'obligation_assurance_spec', N'obligation_event_response', N'obligation_constraint_rule', N'obligation_retention_spec', N'obligation_framework_statement_map', N'obligation_requirement_release_map', N'requirement_obligation', N'obligation', N'framework_statement_requirement_map', N'control_requirement_map', N'requirement')
ORDER BY table_name;
GO
