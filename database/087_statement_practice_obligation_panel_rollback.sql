/*
  GRAC Repository Management - Part 087 ROLLBACK
  Restores dbo.cm_get_obligation_statement_map to the 074 revision, dropping
  the 'statement-practice-obligations' read entity type.

  Read-only procedure, no data to undo.  After this script the Source
  Statement view panel's fetch returns the procedure's own
  "entity type is not recognized" fault (THROW 50131), so revert the front
  end in the same deployment:

    src/ControlManagement.Api/Controllers/RepositoryController.cs
    src/ControlManagement.Api/Services/RegulatoryRepositoryService.cs
    src/ControlManagement.Web/Controllers/ControlManagementGatewayController.cs
    src/ControlManagement.Web/Views/Repository/StatementForm.cshtml
    src/ControlManagement.Web/wwwroot/js/statement-form.js

  The other two entity types are unaffected either way -- 087 did not touch
  them, and this restores them to the same text.

  Rerunnable : yes -- CREATE OR ALTER.

  FILE ENCODING: plain ASCII.
*/
SET NOCOUNT ON;
GO

IF OBJECT_ID('dbo.cm_get_obligation_statement_map','P') IS NULL
BEGIN
    RAISERROR('087 rollback preflight failed: dbo.cm_get_obligation_statement_map is missing. Run 074.', 16, 1);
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

PRINT '087 rollback complete. cm_get_obligation_statement_map restored to the 074 revision.';
PRINT 'Revert the API, gateway, view and JS changes to match.';
GO
