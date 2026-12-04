/*
  GRAC Repository Management - Part 092
  Framework Repository Dashboard: one row per framework version.

  WHAT
  ----
  The Repository landing page (/Repository with no areaKey) showed three
  static tiles.  This migration adds the read behind a framework-wise
  dashboard: for every Authority / Artifact / Release it answers

      how many Controls      (active Source Statements in the release)
      how many Practices     (distinct Practices mapped to those statements)
      how many Obligations   (distinct Obligations linked to the release)

  plus the coverage and breakdown figures a reviewer asks next.

  DEFINITIONS
  -----------
  Framework     A Release (Authority -> Artifact -> Release / version).  Two
                versions of one artifact are two frameworks, because their
                statement sets differ.

  Controls      GRAC_New.framework_statement, status 'Active', in the release.

  Practices     DISTINCT requirement_id from framework_statement_requirement_map
                (Active) whose statement is one of the release's controls and
                whose Practice is Active.  Practices are global and can serve
                several frameworks, so the cross-framework total is a DISTINCT
                count, not the sum of the rows.

  Obligations   DISTINCT active requirement_obligation linked to the release
                by EITHER relationship:
                  obligation_framework_statement_map  (056, written against a
                                                       statement of the release)
                  obligation_requirement_release_map  (019/021, the Practices -
                                                       Obligation matrix row for
                                                       the release)
                The union is used so an obligation shows up as soon as it is
                attached to the framework in either place.

  Coverage      MappedControlCount        controls with >= 1 practice
                ControlsWithObligations   controls with >= 1 obligation (via
                                          either relationship, statement-level)
                PracticesWithObligations  framework practices with >= 1 matrix
                                          obligation for this release

  RESULT SETS
  -----------
    1. One row per framework, with ObligationTypesJson and
       ClassificationsJson ( [{"Name":..,"Code":..,"Count":..}] ).
    2. One totals row across the frameworks returned in set 1.

  FILTERS
  -------
    @p_status      ''        every release except 'Retired' (default)
                   'All'     every release
                   other     that release status exactly (Draft / Active / Retired)
    @p_search      matches authority, artifact code/name or version
    $.AuthorityId / $.ArtifactId / $.ReleaseId  optional narrowing

  ROUTING / PERMISSIONS
  ---------------------
  Entity type 'framework-dashboard', routed by RegulatoryRepositoryService to
  this procedure and gated on VIEW of the 'releases' area in both the web
  gateway and the API.  Read-only: no manage counterpart.

  Prerequisites : 019, 021, 026, 056, 079.
  Rerunnable    : yes -- CREATE OR ALTER, read-only, no data changes.
  Rollback      : 092_framework_repository_dashboard_rollback.sql
  FILE ENCODING : plain ASCII.
*/
SET NOCOUNT ON;
GO

IF OBJECT_ID('GRAC_New.obligation_requirement_release_map','U') IS NULL
   OR OBJECT_ID('GRAC_New.obligation_framework_statement_map','U') IS NULL
   OR OBJECT_ID('GRAC_New.obligation_type_master','U') IS NULL
   OR OBJECT_ID('GRAC_New.framework_statement_classification_map','U') IS NULL
BEGIN
    RAISERROR('092 preflight failed: run 019, 021, 026, 056 and 079 first.', 16, 1);
    SET NOEXEC ON;
END
GO

CREATE OR ALTER PROCEDURE dbo.cm_get_framework_dashboard
 @p_entity_type NVARCHAR(100),
 @p_action NVARCHAR(30) = N'QUERY',
 @p_id BIGINT = 0,
 @p_search NVARCHAR(250) = N'',
 @p_status NVARCHAR(30) = N'',
 @p_payload NVARCHAR(MAX) = N'{}',
 @p_usr_id NVARCHAR(100) = N''
AS
BEGIN
 SET NOCOUNT ON;

 IF @p_entity_type <> N'framework-dashboard'
   RETURN;

 DECLARE @authority_id BIGINT = TRY_CONVERT(BIGINT, NULLIF(JSON_VALUE(@p_payload,'$.AuthorityId'), N''));
 DECLARE @artifact_id  BIGINT = TRY_CONVERT(BIGINT, NULLIF(JSON_VALUE(@p_payload,'$.ArtifactId'),  N''));
 DECLARE @release_id   BIGINT = TRY_CONVERT(BIGINT, NULLIF(JSON_VALUE(@p_payload,'$.ReleaseId'),   N''));
 DECLARE @status NVARCHAR(30) = LTRIM(RTRIM(ISNULL(@p_status, N'')));
 DECLARE @search NVARCHAR(250) = NULLIF(LTRIM(RTRIM(ISNULL(@p_search, N''))), N'');
 IF @authority_id = 0 SET @authority_id = NULL;
 IF @artifact_id  = 0 SET @artifact_id  = NULL;
 IF @release_id   = 0 SET @release_id   = NULL;

 /* 1. The frameworks in scope */
 CREATE TABLE #rel(release_id BIGINT NOT NULL PRIMARY KEY);
 INSERT #rel(release_id)
 SELECT r.release_id
 FROM GRAC_New.release r
 JOIN GRAC_New.artifact a   ON a.artifact_id = r.artifact_id
 JOIN GRAC_New.authority au ON au.authority_id = a.authority_id
 WHERE (@authority_id IS NULL OR au.authority_id = @authority_id)
   AND (@artifact_id  IS NULL OR a.artifact_id   = @artifact_id)
   AND (@release_id   IS NULL OR r.release_id    = @release_id)
   AND (   (@status = N''    AND r.status <> N'Retired')
        OR  @status = N'All'
        OR  r.status = @status)
   AND (@search IS NULL
        OR au.authority_name LIKE N'%' + @search + N'%'
        OR au.authority_code LIKE N'%' + @search + N'%'
        OR a.artifact_name   LIKE N'%' + @search + N'%'
        OR a.artifact_code   LIKE N'%' + @search + N'%'
        OR r.version_no      LIKE N'%' + @search + N'%');

 /* 2. Controls = active source statements of those releases */
 CREATE TABLE #st(framework_statement_id BIGINT NOT NULL PRIMARY KEY, release_id BIGINT NOT NULL);
 INSERT #st(framework_statement_id, release_id)
 SELECT fs.framework_statement_id, fs.release_id
 FROM GRAC_New.framework_statement fs
 JOIN #rel r ON r.release_id = fs.release_id
 WHERE fs.status = N'Active';
 CREATE INDEX ix_st_release ON #st(release_id);

 /* 3. Statement -> Practice */
 CREATE TABLE #sp(release_id BIGINT NOT NULL, framework_statement_id BIGINT NOT NULL, requirement_id BIGINT NOT NULL);
 INSERT #sp(release_id, framework_statement_id, requirement_id)
 SELECT DISTINCT st.release_id, m.framework_statement_id, m.requirement_id
 FROM GRAC_New.framework_statement_requirement_map m
 JOIN #st st ON st.framework_statement_id = m.framework_statement_id
 JOIN GRAC_New.requirement q ON q.requirement_id = m.requirement_id AND q.status = N'Active'
 WHERE m.status = N'Active';
 CREATE INDEX ix_sp_release ON #sp(release_id, requirement_id);

 /* 4. Release -> Obligation, by either relationship.
       framework_statement_id is NULL for a matrix row without a statement. */
 CREATE TABLE #ob(release_id BIGINT NOT NULL, obligation_id BIGINT NOT NULL,
                  framework_statement_id BIGINT NULL, requirement_id BIGINT NULL);
 INSERT #ob(release_id, obligation_id, framework_statement_id, requirement_id)
 SELECT st.release_id, m.obligation_id, m.framework_statement_id, NULL
 FROM GRAC_New.obligation_framework_statement_map m
 JOIN #st st ON st.framework_statement_id = m.framework_statement_id
 JOIN GRAC_New.requirement_obligation ro ON ro.obligation_id = m.obligation_id AND ro.status = N'Active'
 WHERE m.status = N'Active';

 INSERT #ob(release_id, obligation_id, framework_statement_id, requirement_id)
 SELECT om.release_id, om.obligation_id, st.framework_statement_id, om.requirement_id
 FROM GRAC_New.obligation_requirement_release_map om
 JOIN #rel r ON r.release_id = om.release_id
 JOIN GRAC_New.requirement_obligation ro ON ro.obligation_id = om.obligation_id AND ro.status = N'Active'
 LEFT JOIN #st st ON st.framework_statement_id = om.framework_statement_id
 WHERE om.status = N'Active';
 CREATE INDEX ix_ob_release ON #ob(release_id, obligation_id);

 /* 5. Result set 1 - one row per framework */
 SELECT
   r.release_id            Id,
   r.release_id            ReleaseId,
   au.authority_id         AuthorityId,
   au.authority_code       AuthorityCode,
   au.authority_name       Authority,
   a.artifact_id           ArtifactId,
   a.artifact_code         ArtifactCode,
   a.artifact_name         Artifact,
   a.artifact_category     ArtifactCategory,
   r.version_no            Version,
   r.status                ReleaseStatus,
   r.effective_dt          EffectiveDate,
   (SELECT COUNT(1) FROM GRAC_New.source_structure_node n
     WHERE n.release_id = r.release_id AND n.status = N'Active')                     SectionCount,
   (SELECT COUNT(1) FROM #st st WHERE st.release_id = r.release_id)                  ControlCount,
   (SELECT COUNT(DISTINCT sp.framework_statement_id) FROM #sp sp
     WHERE sp.release_id = r.release_id)                                             MappedControlCount,
   (SELECT COUNT(DISTINCT sp.requirement_id) FROM #sp sp
     WHERE sp.release_id = r.release_id)                                             PracticeCount,
   (SELECT COUNT(DISTINCT ob.obligation_id) FROM #ob ob
     WHERE ob.release_id = r.release_id)                                             ObligationCount,
   (SELECT COUNT(DISTINCT ob.framework_statement_id) FROM #ob ob
     WHERE ob.release_id = r.release_id AND ob.framework_statement_id IS NOT NULL)   ControlsWithObligations,
   (SELECT COUNT(DISTINCT ob.requirement_id) FROM #ob ob
     WHERE ob.release_id = r.release_id AND ob.requirement_id IS NOT NULL
       AND EXISTS (SELECT 1 FROM #sp sp WHERE sp.release_id = ob.release_id
                                          AND sp.requirement_id = ob.requirement_id)) PracticesWithObligations,
   COALESCE((
     SELECT COALESCE(tm.type_name, N'Untyped') Name,
            COALESCE(tm.type_code, N'') Code,
            COUNT(DISTINCT ob.obligation_id) [Count]
     FROM (SELECT DISTINCT obligation_id FROM #ob WHERE release_id = r.release_id) ob
     JOIN GRAC_New.requirement_obligation ro ON ro.obligation_id = ob.obligation_id
     LEFT JOIN GRAC_New.obligation_type_master tm ON tm.obligation_type_id = ro.obligation_type_id
     GROUP BY tm.type_name, tm.type_code, tm.display_order
     ORDER BY COALESCE(tm.display_order, 9999), COALESCE(tm.type_name, N'Untyped')
     FOR JSON PATH), N'[]')                                                          ObligationTypesJson,
   COALESCE((
     SELECT sc.classification_name Name,
            sc.classification_code Code,
            COUNT(DISTINCT cx.framework_statement_id) [Count]
     FROM (
       SELECT cm.framework_statement_id, cm.statement_classification_id
       FROM GRAC_New.framework_statement_classification_map cm
       JOIN #st st ON st.framework_statement_id = cm.framework_statement_id
       WHERE st.release_id = r.release_id AND cm.status = N'Active'
       UNION
       SELECT fs.framework_statement_id, fs.classification_id
       FROM GRAC_New.framework_statement fs
       JOIN #st st ON st.framework_statement_id = fs.framework_statement_id
       WHERE st.release_id = r.release_id AND fs.classification_id IS NOT NULL
     ) cx
     JOIN GRAC_New.statement_classification sc ON sc.statement_classification_id = cx.statement_classification_id
     GROUP BY sc.classification_name, sc.classification_code, sc.display_order
     ORDER BY sc.display_order, sc.classification_name
     FOR JSON PATH), N'[]')                                                          ClassificationsJson
 FROM #rel x
 JOIN GRAC_New.release r    ON r.release_id = x.release_id
 JOIN GRAC_New.artifact a   ON a.artifact_id = r.artifact_id
 JOIN GRAC_New.authority au ON au.authority_id = a.authority_id
 ORDER BY au.authority_name, a.artifact_name, r.effective_dt DESC, r.version_no DESC;

 /* 6. Result set 2 - totals across the frameworks above.
       Practices and obligations can be shared, so these are DISTINCT. */
 SELECT
   (SELECT COUNT(1) FROM #rel)                                                       FrameworkCount,
   (SELECT COUNT(DISTINCT a.authority_id) FROM #rel x
      JOIN GRAC_New.release r ON r.release_id = x.release_id
      JOIN GRAC_New.artifact a ON a.artifact_id = r.artifact_id)                     AuthorityCount,
   (SELECT COUNT(1) FROM #st)                                                        ControlCount,
   (SELECT COUNT(DISTINCT framework_statement_id) FROM #sp)                          MappedControlCount,
   (SELECT COUNT(DISTINCT requirement_id) FROM #sp)                                  PracticeCount,
   (SELECT COUNT(DISTINCT obligation_id) FROM #ob)                                   ObligationCount;
END
GO

PRINT '092 complete. Entity type ''framework-dashboard'' is available.';
GO

/* Smoke test (read-only):
EXEC dbo.cm_get_framework_dashboard @p_entity_type = N'framework-dashboard';
EXEC dbo.cm_get_framework_dashboard @p_entity_type = N'framework-dashboard', @p_status = N'All';
*/
