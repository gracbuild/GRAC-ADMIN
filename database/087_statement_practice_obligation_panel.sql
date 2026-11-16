/*
  GRAC Repository Management - Part 087
  Source Statement view page: the Practices and Obligations mapped to it.

  WHAT
  ----
  /Repository/Statement?mode=view&id=NN ended at Remarks.  It never answered
  the question a reviewer opens it to ask -- what is actually hanging off this
  statement.  This migration adds the read behind a new bottom panel:

      every Practice mapped to the statement, with its description
        -> the Obligations assigned to that Practice FOR THIS STATEMENT
             name, description, type
             + the type's own detail fields, each labelled

  WHICH OBLIGATION RELATIONSHIP, AND WHY
  --------------------------------------
  Two tables can each be described as "obligations mapped to this statement",
  and they give different answers:

    obligation_framework_statement_map      (056)
        Which statements an Obligation was WRITTEN AGAINST.  Declared on the
        Obligation Master's Source Statement tree.

    obligation_requirement_release_map      (019 / 021)
        The Practices - Obligation Mapping matrix cell:
        (Practice, Release, Statement) -> Obligation.  The operational
        assignment.

  This panel uses the SECOND.  An obligation can be declared against a
  statement and never assigned to a practice for it, so the first would list
  obligations that no Practice row beside them accounts for.  Only the matrix
  lines up with the Practice list it sits under.

  THE TYPED DETAIL, AND WHO OWNS THE LABELS
  -----------------------------------------
  An obligation's substance lives in its typed detail row -- a State rule is
  attribute/operator/value, an Execution spec is action/frequency/due-within,
  and so on.  Showing name and type without them tells a reviewer an
  obligation exists but not what it requires.

  All six typed tables are LEFT JOINed and emitted under a 'Detail.' prefix,
  which FOR JSON PATH turns into a nested Detail object.  The type
  discriminator means only one of the six can be populated per obligation, so
  the joins cost one seek each and only the relevant branch returns values.
  FOR JSON omits NULL members, so Detail carries exactly what is stored.

  The JSON keys are the camelCase field names from TYPE_SCHEMA in
  wwwroot/js/obligation-master-form.js.  The panel walks that same schema for
  its labels and field order, so the view and the editor cannot drift apart --
  add a field to the form and the panel shows it with the form's own label.
  THAT FILE IS THE CONTRACT: it already carries a "keep in sync with the SP"
  note, and this read is now a third party to it.

  Reference fields are emitted RESOLVED -- executionFrequency, not
  executionFrequencyId -- because a view panel showing '7' instead of 'Annual'
  would be a bug report.  Same for the Event Response event, which comes back
  as its People/Asset domain plus the event name.

  Assurance and Constraint both call a field Scope and would claim the same
  JSON member, which FOR JSON rejects.  COALESCE picks whichever typed row
  exists; it cannot conflate them because only one ever does.

  THE STATEMENT ID TRAVELS IN THE PAYLOAD
  ---------------------------------------
  As $.FrameworkStatementId, not @p_id.  On this procedure @p_id already
  means the OBLIGATION id -- both existing entity types read it that way --
  so reusing it would have made one parameter mean two things.  The API
  already serializes FrameworkStatementId into the payload for every query,
  so nothing new had to be plumbed.

  WHAT IT SHIPS
  -------------
    dbo.cm_get_obligation_statement_map, re-emitted from 074 with a third
    read entity type: 'statement-practice-obligations'.

    One row per mapped Practice, with its obligations in ObligationsJson --
    the same parent-row + JSON-child shape the Obligation Mapping grid
    already uses, so the front-end renders it with the pattern it has.

    Added to this procedure rather than to cm_get_repository for the reason
    056 gave: the 3000-line read procedure does not have to be re-emitted for
    one panel.  The other two entity types are untouched, byte for byte.

  PERMISSIONS
  -----------
  The new entity type is gated on the 'framework-statements' area, not on
  'obligations' like its two siblings.  It is read from the Statement view
  page, which already requires VIEW on framework-statements to open at all,
  so gating it on Obligations would break the panel for a reviewer who can
  read Statements.

  Be aware of what that means: a role with VIEW on framework-statements but
  not on requirements or obligations can now see Practice and Obligation
  detail through this panel.  With the RolePermissions shipped in
  appsettings.json this is moot -- CM_REVIEWER and CM_APPROVER both hold
  '*:VIEW', so every role that can open the page can already read both areas.
  It matters only if a narrower role is created later, and the fix then is to
  decide the gate deliberately rather than inherit this one.

  NOT INCLUDED
  ------------
  Evidence rows.  They are master-owned and not type-specific -- the same
  Evidence Details grid appears for every obligation type -- so they are a
  different question from "what does this type ask for", and adding the table
  would roughly double the panel's height.  Easy to add if wanted: the
  obligation already carries its evidence in cm_get_repository's
  'obligations' read.

  FRONT END
  ---------
  This script is one half.  The other half must ship with it:

    src/ControlManagement.Api/Controllers/RepositoryController.cs
    src/ControlManagement.Api/Services/RegulatoryRepositoryService.cs
    src/ControlManagement.Web/Controllers/ControlManagementGatewayController.cs
    src/ControlManagement.Web/Views/Repository/StatementForm.cshtml
    src/ControlManagement.Web/wwwroot/js/statement-form.js
    src/ControlManagement.Web/wwwroot/css/statement-form.css

  Prerequisites : 074 (this re-emits its procedure), 021 (the matrix's
                  framework_statement_id column), 026 (the typed tables),
                  086 (obligation_event_response.event_type_id / sla_days).
  Rerunnable    : yes -- CREATE OR ALTER, read-only, no data changes.
  Rollback      : 087_statement_practice_obligation_panel_rollback.sql

  FILE ENCODING: plain ASCII.
*/
SET NOCOUNT ON;
GO

IF OBJECT_ID('GRAC_New.obligation_requirement_release_map','U') IS NULL
BEGIN
    RAISERROR('087 preflight failed: GRAC_New.obligation_requirement_release_map is missing. Run 019 and 021 first.', 16, 1);
    SET NOEXEC ON;
END
GO

IF COL_LENGTH('GRAC_New.obligation_requirement_release_map','framework_statement_id') IS NULL
BEGIN
    RAISERROR('087 preflight failed: obligation_requirement_release_map.framework_statement_id is missing. Run 021 first.', 16, 1);
    SET NOEXEC ON;
END
GO

-- 086 replaced sla_value / sla_unit with sla_days and added event_type_id.
-- The Event Response branch below reads both of the new columns, so a
-- pre-086 database would fail at compile with an invalid column name.
IF COL_LENGTH('GRAC_New.obligation_event_response','sla_days') IS NULL
   OR COL_LENGTH('GRAC_New.obligation_event_response','event_type_id') IS NULL
BEGIN
    RAISERROR('087 preflight failed: obligation_event_response is missing sla_days or event_type_id. Run 086 first.', 16, 1);
    SET NOEXEC ON;
END
GO

CREATE OR ALTER PROCEDURE dbo.cm_get_obligation_statement_map
 @p_entity_type NVARCHAR(100),
 @p_action NVARCHAR(30) = N'QUERY',
 @p_id BIGINT = 0,
 @p_search NVARCHAR(250) = N'',
 @p_status NVARCHAR(30) = N'',
 @p_payload NVARCHAR(MAX) = N'{}',
 @p_usr_id NVARCHAR(100) = N'',
 @p_page INT = 1,
 @p_page_size INT = 0
AS
BEGIN
 SET NOCOUNT ON;

 DECLARE @release_id BIGINT = TRY_CONVERT(BIGINT, NULLIF(JSON_VALUE(@p_payload,'$.ReleaseId'), N''));
 DECLARE @authority_id BIGINT = TRY_CONVERT(BIGINT, NULLIF(JSON_VALUE(@p_payload,'$.AuthorityId'), N''));
 -- 087: the Source Statement view panel passes the statement here.  @p_id is
 -- already spoken for on this procedure -- the other two entity types use it
 -- for the OBLIGATION id -- so the statement travels in the payload instead.
 DECLARE @framework_statement_id BIGINT = TRY_CONVERT(BIGINT, NULLIF(JSON_VALUE(@p_payload,'$.FrameworkStatementId'), N''));

 IF @p_entity_type = 'obligation-statement-mappings'
 BEGIN
   -- Every active Framework Statement, flagged with whether THIS obligation
   -- is mapped to it.  Column names and ordering match
   -- 'framework-statement-requirement-mappings' in cm_get_repository so the
   -- Obligation Master form renders the identical Release -> Source
   -- Structure -> Statement tree the Practice form does.
   --
   -- @p_id = 0 (a brand new obligation) is not an error: every row simply
   -- comes back with IsMapped = 0 and the maker starts from a clean tree.
   SELECT fs.framework_statement_id Id,
     fs.framework_statement_id FrameworkStatementId,
     fs.release_id ReleaseId,
     fs.structure_node_id StructureNodeId,
     n.parent_node_id ParentNodeId,
     au.authority_id AuthorityId,
     au.authority_name Authority,
     a.artifact_id ArtifactId,
     a.artifact_code ArtifactCode,
     a.artifact_name Artifact,
     r.version_no Release,
     n.node_reference SourceReference,
     n.node_title SourceNode,
     fs.statement_reference StatementReference,
     fs.statement_title StatementTitle,
     fs.statement_text StatementText,
     fs.display_order DisplayOrder,
     m.obligation_statement_map_id MappingId,
     @p_id ObligationId,
     CASE WHEN m.obligation_statement_map_id IS NOT NULL AND m.status='Active' THEN CAST(1 AS BIT) ELSE CAST(0 AS BIT) END IsMapped,
     COALESCE(m.status,'Retired') Status
   FROM GRAC_New.framework_statement fs
   JOIN GRAC_New.source_structure_node n ON n.structure_node_id=fs.structure_node_id
   JOIN GRAC_New.release r ON r.release_id=fs.release_id
   JOIN GRAC_New.artifact a ON a.artifact_id=r.artifact_id
   JOIN GRAC_New.authority au ON au.authority_id=a.authority_id
   LEFT JOIN GRAC_New.obligation_framework_statement_map m
     ON m.framework_statement_id=fs.framework_statement_id AND m.obligation_id=@p_id
   WHERE fs.status IN ('Active','Published','Draft')
     AND n.status IN ('Active','Published','Draft')
     AND (@release_id IS NULL OR fs.release_id=@release_id)
     AND (@authority_id IS NULL OR a.authority_id=@authority_id)
     AND (@p_search='' OR fs.statement_reference LIKE '%'+@p_search+'%' OR fs.statement_title LIKE '%'+@p_search+'%' OR fs.statement_text LIKE '%'+@p_search+'%' OR n.node_reference LIKE '%'+@p_search+'%' OR n.node_title LIKE '%'+@p_search+'%')
   ORDER BY a.artifact_code,r.version_no,n.node_level,n.display_order,n.node_reference,fs.display_order,fs.statement_reference;
 END
 ELSE IF @p_entity_type = 'obligation-statement-releases'
 BEGIN
   -- The eligibility index for Practices - Obligation Mapping: which
   -- obligations are declared against which releases.  DISTINCT because an
   -- obligation is normally mapped to several statements of the same
   -- release and the caller only cares about the release.
   --
   -- Only the mapping rows are returned, never the obligations that have
   -- none.  The caller treats "absent from this list entirely" as
   -- unrestricted, which is what keeps pre-056 obligations working.
   SELECT DISTINCT
     m.obligation_id          ObligationId,
     fs.release_id            ReleaseId,
     m.framework_statement_id FrameworkStatementId   -- 074: statement-level filter
   FROM GRAC_New.obligation_framework_statement_map m
   JOIN GRAC_New.framework_statement fs ON fs.framework_statement_id=m.framework_statement_id
   JOIN GRAC_New.requirement_obligation ro ON ro.obligation_id=m.obligation_id
   WHERE m.status='Active'
     AND fs.status IN ('Active','Published','Draft')
     AND (@p_id=0 OR m.obligation_id=@p_id)
     AND (@release_id IS NULL OR fs.release_id=@release_id)
     AND (@p_status='' OR ro.status=@p_status);
 END
 ELSE IF @p_entity_type = 'statement-practice-obligations'
 BEGIN
   -- The Source Statement view page, bottom panel: every Practice mapped to
   -- THIS statement, each carrying the Obligations assigned to it FOR THIS
   -- STATEMENT, and each of those carrying its typed detail.
   --
   -- WHICH OBLIGATION RELATIONSHIP THIS IS
   -- -------------------------------------
   -- obligation_requirement_release_map, filtered to this statement -- the
   -- Practices - Obligation Mapping matrix cell.  That is the operational
   -- assignment: this Obligation, under this Practice, for this Statement.
   --
   -- NOT obligation_framework_statement_map.  That table (056) records which
   -- statements an Obligation was WRITTEN AGAINST, declared on the Obligation
   -- Master.  An obligation can be declared against a statement and never
   -- assigned to any practice for it, so the two answers differ and only this
   -- one lines up with the Practice rows beside it.
   --
   -- THE TYPED DETAIL
   -- ----------------
   -- All six typed tables are LEFT JOINed and their columns emitted under a
   -- 'Detail.' prefix, which FOR JSON PATH turns into a nested Detail object.
   -- Exactly one of them can be populated for any obligation -- the type
   -- discriminator decides which -- so the six joins cost one index seek each
   -- and only the relevant branch comes back with values.  FOR JSON omits
   -- NULL members, so Detail carries only what the obligation actually has.
   --
   -- The JSON keys are the camelCase field names from TYPE_SCHEMA in
   -- wwwroot/js/obligation-master-form.js, so the panel can walk that schema
   -- and look each one up directly.  Labels and field order stay owned by the
   -- form, which is what keeps the view and the editor saying the same thing.
   -- Reference fields are emitted RESOLVED -- executionFrequency, not
   -- executionFrequencyId -- because a view panel showing '7' instead of
   -- 'Annual' would be a bug report.
   --
   -- A Practice with no obligations for this statement still comes back, with
   -- ObligationsJson = '[]'.  The mapping is the fact worth showing; a blank
   -- obligation list under a mapped Practice is itself information.
   --
   -- @framework_statement_id is required.  Returning every practice in the
   -- database when the caller forgot it would look like data, not a bug.
   IF @framework_statement_id IS NULL
     RETURN;

   SELECT
     q.requirement_id        Id,
     q.requirement_id        PracticeId,
     q.requirement_code      PracticeCode,
     q.requirement_name      PracticeName,
     q.requirement_statement PracticeDescription,
     q.objective             PracticeObjective,
     q.status                PracticeStatus,
     (SELECT COUNT(1)
      FROM GRAC_New.obligation_requirement_release_map om
      WHERE om.requirement_id = q.requirement_id
        AND om.framework_statement_id = @framework_statement_id
        AND om.status = 'Active') ObligationCount,
     COALESCE((
       SELECT
         ro.obligation_id   ObligationId,
         COALESCE(ro.obligation_name, LEFT(ro.obligation_text, 500)) ObligationName,
         ro.obligation_text ObligationDescription,
         tm.type_code       ObligationTypeCode,
         tm.type_name       ObligationType,
         ro.status          Status,
         r.version_no       Release,

         -- State
         sr.attribute            AS 'Detail.attribute',
         sr.operator             AS 'Detail.operator',
         sr.value                AS 'Detail.value',
         sr.unit                 AS 'Detail.unit',
         sr.tolerance            AS 'Detail.tolerance',

         -- Execution
         es.action               AS 'Detail.action',
         fx.option_label         AS 'Detail.executionFrequency',
         es.due_within           AS 'Detail.dueWithin',
         es.trigger_condition    AS 'Detail.triggerCondition',
         es.responsible_party    AS 'Detail.responsibleParty',

         -- Assurance
         asp.verification_method AS 'Detail.verificationMethod',
         fa.option_label         AS 'Detail.assuranceFrequency',
         -- Assurance and Constraint both call this field Scope, so both would
         -- claim the same JSON member and FOR JSON rejects a duplicate path.
         -- COALESCE is safe rather than lossy: the type discriminator means
         -- only one typed row exists per obligation, so at most one side is
         -- ever non-NULL.
         COALESCE(asp.scope, cr.scope) AS 'Detail.scope',
         asp.assurance_party     AS 'Detail.assuranceParty',

         -- Event Response (086: event_type_id + sla_days)
         evroot.event_name       AS 'Detail.eventDomain',
         evleaf.event_name       AS 'Detail.eventType',
         er.response_action      AS 'Detail.responseAction',
         er.sla_days             AS 'Detail.slaDays',
         er.trigger_event        AS 'Detail.triggerEvent',
         er.escalation_path      AS 'Detail.escalationPath',

         -- Constraint
         cr.prohibited_condition AS 'Detail.prohibitedCondition',
         cr.exception_policy     AS 'Detail.exceptionPolicy',

         -- Retention
         rs.retained_object      AS 'Detail.retainedObject',
         rs.min_retention_value  AS 'Detail.minRetentionValue',
         rs.min_retention_unit   AS 'Detail.minRetentionUnit',
         rs.max_retention_value  AS 'Detail.maxRetentionValue',
         rs.max_retention_unit   AS 'Detail.maxRetentionUnit',
         rs.disposal_policy      AS 'Detail.disposalPolicy'
       FROM GRAC_New.obligation_requirement_release_map om
       JOIN GRAC_New.requirement_obligation ro ON ro.obligation_id = om.obligation_id
       LEFT JOIN GRAC_New.obligation_type_master tm ON tm.obligation_type_id = ro.obligation_type_id
       LEFT JOIN GRAC_New.release r              ON r.release_id = om.release_id
       LEFT JOIN GRAC_New.obligation_state_rule      sr  ON sr.obligation_id  = ro.obligation_id AND sr.status  = 'Active'
       LEFT JOIN GRAC_New.obligation_execution_spec  es  ON es.obligation_id  = ro.obligation_id AND es.status  = 'Active'
       LEFT JOIN GRAC_New.obligation_assurance_spec  asp ON asp.obligation_id = ro.obligation_id AND asp.status = 'Active'
       LEFT JOIN GRAC_New.obligation_event_response  er  ON er.obligation_id  = ro.obligation_id AND er.status  = 'Active'
       LEFT JOIN GRAC_New.obligation_constraint_rule cr  ON cr.obligation_id  = ro.obligation_id AND cr.status  = 'Active'
       LEFT JOIN GRAC_New.obligation_retention_spec  rs  ON rs.obligation_id  = ro.obligation_id AND rs.status  = 'Active'
       LEFT JOIN GRAC_New.reference_option fx ON fx.reference_option_id = es.execution_frequency_id
       LEFT JOIN GRAC_New.reference_option fa ON fa.reference_option_id = asp.assurance_frequency_id
       LEFT JOIN GRAC_New.event_type_master evleaf ON evleaf.event_type_id = er.event_type_id
       LEFT JOIN GRAC_New.event_type_master evroot ON evroot.event_type_id = evleaf.parent_event_type_id
       WHERE om.requirement_id = q.requirement_id
         AND om.framework_statement_id = @framework_statement_id
         AND om.status = 'Active'
       ORDER BY tm.display_order, COALESCE(ro.obligation_name, ro.obligation_text)
       FOR JSON PATH
     ), N'[]') ObligationsJson
   FROM GRAC_New.framework_statement_requirement_map srm
   JOIN GRAC_New.requirement q ON q.requirement_id = srm.requirement_id
   WHERE srm.framework_statement_id = @framework_statement_id
     AND srm.status = 'Active'
     AND (@p_status = N'' OR q.status = @p_status)
     AND (@p_search = N'' OR q.requirement_code LIKE N'%'+@p_search+N'%'
                          OR q.requirement_name LIKE N'%'+@p_search+N'%')
   ORDER BY q.requirement_code;
 END
 ELSE
 BEGIN
   -- An unmapped entity type must not return an empty success: the service
   -- layer would surface it as "no records" and the bug would look like
   -- missing data instead of a routing mistake.
   -- 50131 is deliberately OUTSIDE the 50008-50110 band that
   -- RegulatoryRepositoryService maps to user-facing validation text: a maker
   -- cannot cause this and cannot fix it, so it should read as an internal
   -- fault, not as bad input.  Same reasoning as 50115 in 046.
   THROW 50131, 'The requested obligation statement mapping entity type is not recognized.', 1;
 END
END
GO
SET NOEXEC OFF;
GO

PRINT '087 complete. Entity type ''statement-practice-obligations'' is available.';
PRINT 'Deploy the matching API, gateway, view, JS and CSS changes with this script.';
GO

-- ---------------------------------------------------------------------
-- Verification
-- ---------------------------------------------------------------------
-- All three entity types must be present in the procedure.
SELECT entity_type = v.et,
       present     = CASE WHEN m.definition LIKE N'%''' + v.et + N'''%' THEN N'ok' ELSE N'MISSING' END
FROM (VALUES (N'obligation-statement-mappings'),
             (N'obligation-statement-releases'),
             (N'statement-practice-obligations')) AS v(et)
CROSS JOIN sys.sql_modules m
WHERE m.object_id = OBJECT_ID('dbo.cm_get_obligation_statement_map');
GO

-- Smoke test. Replace 28 with a statement id that has mappings; expect one
-- row per mapped Practice, ObligationsJson carrying each obligation with a
-- nested Detail object.
-- EXEC dbo.cm_get_obligation_statement_map
--      @p_entity_type = N'statement-practice-obligations',
--      @p_payload = N'{"FrameworkStatementId": 28}';
GO

-- The statements with the most mapped Practices -- useful ids to test with.
-- Pick one whose obligations span several types to see every Detail shape.
SELECT TOP 10
       fs.framework_statement_id, fs.statement_reference, fs.statement_title,
       practices        = COUNT(DISTINCT srm.requirement_id),
       obligations      = COUNT(DISTINCT om.obligation_id),
       obligation_types = COUNT(DISTINCT ro.obligation_type_id)
FROM GRAC_New.framework_statement fs
JOIN GRAC_New.framework_statement_requirement_map srm
  ON srm.framework_statement_id = fs.framework_statement_id AND srm.status = 'Active'
LEFT JOIN GRAC_New.obligation_requirement_release_map om
  ON om.framework_statement_id = fs.framework_statement_id AND om.status = 'Active'
LEFT JOIN GRAC_New.requirement_obligation ro ON ro.obligation_id = om.obligation_id
GROUP BY fs.framework_statement_id, fs.statement_reference, fs.statement_title
ORDER BY obligation_types DESC, practices DESC;
GO
