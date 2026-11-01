/* ================================================================
   Migration 068 -- Subscription Requests (Repository Management)
   ----------------------------------------------------------------
   An organization in Practice Management can now ask to subscribe to
   a Repository release (Add Release > Subscribe from Repository).
   This screen is where Control Management reviews those requests:

     Organization -> Request -> Pending -> Subscription Requests
                                          -> Approve / Reject

   Approve subscribes the organization to the release (the same
   subscription Organization Setup creates); Reject records the reason
   and creates nothing. Requests are never deleted.

   WHERE THE LOGIC LIVES
     The request table and the approve / reject rules belong to Practice
     Management (grac_practice), which owns organization subscriptions:
       grac_practice.sp_repository_subscription_request_list
       grac_practice.sp_repository_subscription_request_decide
     (PracticeManagement migration 406). The two procedures below are
     this module's thin dispatchers -- same split as SLA Master (043/044)
     and Time Zone Master (058/059) -- so cm_get_repository /
     cm_manage_repository stay untouched and there is exactly one
     implementation of "approve a subscription request".

   WHAT THIS FILE ADDS
     1. reference_option group 'status-subscription-request'
        (Pending / Approved / Rejected) for the grid's Status filter
     2. dbo.cm_get_subscription_request     list / single record
     3. dbo.cm_manage_subscription_request  APPROVE / REJECT
     4. Menu 'Subscription Requests' under Repository Management (the
        parent of the Releases menu, whatever its code on this database)
        (control-management), after Change Management, and its
        permissions:
          CM_ADMIN    : view + approve / reject
          CM_APPROVER : view + approve / reject
          CM_REVIEWER : view
          CM_USER     : view
        No add / edit / inactive: requests are raised by organizations
        and are never edited or deleted here.

   PREFLIGHT: PracticeManagement 406 must be applied first.
   Idempotent. ASCII-only.
   Rollback: database/068_subscription_requests_rollback.sql
   ================================================================ */

SET NOEXEC OFF;
GO

IF OBJECT_ID('grac_practice.sp_repository_subscription_request_list','P') IS NULL
   OR OBJECT_ID('grac_practice.sp_repository_subscription_request_decide','P') IS NULL
BEGIN
    PRINT 'ABORT (068): apply PracticeManagement database/406_repository_subscription_requests.sql first.';
    SET NOEXEC ON;
END
GO

-- Parent menu: Repository Management -- the parent the Releases menu
-- (the releases organizations subscribe to) sits under. 005 seeds it as
-- 'control-management'; databases whose menus were re-organised from Menu
-- Management carry another code (e.g. 'repository-management'), so the
-- parent is taken from the Releases row itself, never from a fixed code.
IF NOT EXISTS (SELECT 1 FROM GRAC_New.cm_menu WHERE menu_code = N'releases' AND parent_menu_id IS NOT NULL)
BEGIN
    PRINT 'ABORT (068): the Releases menu has no parent (Repository Management) on this database. Run 005 first.';
    SET NOEXEC ON;
END
GO

/* ------------------------------------------------------------------
   1. Status vocabulary for the Status filter (same MERGE as 049).
   ------------------------------------------------------------------ */
MERGE GRAC_New.reference_option AS target
USING (VALUES
 (N'status-subscription-request', N'Pending',  N'Pending',  1),
 (N'status-subscription-request', N'Approved', N'Approved', 2),
 (N'status-subscription-request', N'Rejected', N'Rejected', 3)
) AS source(option_group, option_value, option_label, display_order)
ON target.option_group = source.option_group AND target.option_value = source.option_value
WHEN MATCHED THEN UPDATE SET target.option_label = source.option_label,
                             target.display_order = source.display_order,
                             target.status = N'Active',
                             target.updated_by = N'068',
                             target.updated_dt = SYSUTCDATETIME()
WHEN NOT MATCHED BY TARGET THEN
  INSERT (option_group, option_value, option_label, display_order, status, entered_by)
  VALUES (source.option_group, source.option_value, source.option_label, source.display_order, N'Active', N'068');
GO

/* ------------------------------------------------------------------
   2. cm_get_subscription_request
   ------------------------------------------------------------------
   Same contract as cm_get_time_zone_master: @p_id = 0 lists, @p_id > 0
   returns the one request for the View dialog. @p_status filters on
   Pending / Approved / Rejected. The list comes from Practice
   Management's own procedure; only the decider's display name is
   added here (Control Management users live in cm_user).
   ------------------------------------------------------------------ */
CREATE OR ALTER PROCEDURE dbo.cm_get_subscription_request
    @p_entity_type NVARCHAR(100),
    @p_action      NVARCHAR(30)  = N'',
    @p_id          BIGINT        = 0,
    @p_search      NVARCHAR(250) = N'',
    @p_status      NVARCHAR(30)  = N'',
    @p_payload     NVARCHAR(MAX) = N'{}',
    @p_usr_id      NVARCHAR(100) = N''
AS
BEGIN
    SET NOCOUNT ON;

    IF @p_entity_type <> N'subscription-requests'
    BEGIN
        ;THROW 50001, N'Unsupported repository area', 1;
    END

    CREATE TABLE #requests(
        Id               BIGINT        NOT NULL,
        OrganizationId   BIGINT        NULL,
        OrganizationCode NVARCHAR(MAX)  NULL,
        OrganizationName NVARCHAR(MAX) NULL,
        AuthorityId      BIGINT        NULL,
        AuthorityCode    NVARCHAR(MAX) NULL,
        AuthorityName    NVARCHAR(MAX) NULL,
        ArtifactId       BIGINT        NULL,
        ArtifactCode     NVARCHAR(MAX) NULL,
        ArtifactName     NVARCHAR(MAX) NULL,
        ReleaseId        BIGINT        NULL,
        ReleaseVersion   NVARCHAR(MAX)  NULL,
        ReleaseStatus    NVARCHAR(MAX)  NULL,
        Status           NVARCHAR(MAX)  NULL,
        RequestedByLogin NVARCHAR(MAX) NULL,
        RequestedBy      NVARCHAR(MAX) NULL,
        RequestedDate    DATETIME2     NULL,
        DecidedByLogin   NVARCHAR(MAX) NULL,
        DecisionDate     DATETIME2     NULL,
        DecisionRemark   NVARCHAR(MAX) NULL,
        SubscriptionId   BIGINT        NULL
    );

    -- A plain read: the list procedure opens no transaction, so
    -- INSERT ... EXEC is safe here.
    INSERT #requests
    EXEC grac_practice.sp_repository_subscription_request_list
         @request_id = @p_id, @status = @p_status, @search = @p_search;

    SELECT q.Id,
           q.OrganizationId,
           q.OrganizationName                                  AS Organization,
           q.OrganizationCode,
           q.ArtifactName                                      AS Release,
           CONCAT(q.ArtifactCode, N' / ', q.ReleaseVersion)    AS ReleaseCode,
           q.ArtifactCode,
           q.ArtifactName,
           q.ReleaseId,
           q.ReleaseVersion,
           q.ReleaseStatus,
           CONCAT(q.AuthorityCode, N' - ', q.AuthorityName)    AS Publisher,
           q.RequestedBy,
           q.RequestedByLogin,
           q.RequestedDate                                     AS RequestDate,
           q.Status,
           COALESCE(u.user_name, q.DecidedByLogin)             AS DecidedBy,
           q.DecisionDate,
           q.DecisionRemark,
           q.SubscriptionId
    FROM #requests q
    OUTER APPLY (SELECT TOP (1) cu.user_name
                 FROM GRAC_New.cm_user cu
                 WHERE cu.login_id = q.DecidedByLogin OR cu.email = q.DecidedByLogin
                 ORDER BY cu.user_id) u
    ORDER BY CASE WHEN q.Status = N'Pending' THEN 0 ELSE 1 END, q.RequestedDate DESC, q.Id DESC;
END
GO

/* ------------------------------------------------------------------
   3. cm_manage_subscription_request
   ------------------------------------------------------------------
   Actions: APPROVE / REJECT only (the API has already checked
   subscription-requests:APPROVE / REJECT for the caller; the validator
   has already required comments on REJECT). Nothing is added, edited
   or retired from this screen.
   ------------------------------------------------------------------ */
CREATE OR ALTER PROCEDURE dbo.cm_manage_subscription_request
    @p_entity_type NVARCHAR(100),
    @p_action      NVARCHAR(30),
    @p_id          BIGINT        = 0,
    @p_search      NVARCHAR(250) = N'',
    @p_status      NVARCHAR(30)  = N'',
    @p_payload     NVARCHAR(MAX) = N'{}',
    @p_usr_id      NVARCHAR(100) = N''
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @p_entity_type <> N'subscription-requests'
    BEGIN
        ;THROW 50001, N'Unsupported repository area', 1;
    END

    DECLARE @action NVARCHAR(30) = UPPER(ISNULL(@p_action, N''));
    IF @action NOT IN (N'APPROVE', N'REJECT')
    BEGIN
        ;THROW 51410, N'Subscription requests can only be approved or rejected.', 1;
    END

    IF NULLIF(@p_usr_id, N'') IS NULL SET @p_usr_id = N'system';
    DECLARE @comments NVARCHAR(1000) = LEFT(NULLIF(LTRIM(RTRIM(JSON_VALUE(@p_payload, N'$.comments'))), N''), 1000);

    EXEC grac_practice.sp_repository_subscription_request_decide
         @request_id = @p_id,
         @decision   = @action,
         @remark     = @comments,
         @actor      = @p_usr_id;
END
GO

/* ------------------------------------------------------------------
   4. Menu + permissions (043 / 059 pattern).
      display_order 305: after Change Management (300), before Audit
      Traceability (320), inside Repository Management.
   ------------------------------------------------------------------ */
MERGE GRAC_New.cm_menu AS target
USING (
    SELECT p.menu_id AS parent_menu_id,
           N'Subscription Requests' AS menu_name,
           N'subscription-requests' AS menu_code,
           N'Repository/Index?areaKey=subscription-requests' AS route_url,
           305 AS display_order,
           N'bell' AS icon
    FROM GRAC_New.cm_menu p
    WHERE p.menu_id = (SELECT TOP (1) r.parent_menu_id FROM GRAC_New.cm_menu r
                       WHERE r.menu_code = N'releases' AND r.parent_menu_id IS NOT NULL)
) AS source
ON target.menu_code = source.menu_code
WHEN MATCHED THEN UPDATE SET
    parent_menu_id = source.parent_menu_id,
    menu_name      = source.menu_name,
    route_url      = source.route_url,
    display_order  = source.display_order,
    icon           = source.icon,
    status         = N'Active'
WHEN NOT MATCHED THEN INSERT(parent_menu_id,menu_name,menu_code,route_url,display_order,icon,status,entered_by)
    VALUES(source.parent_menu_id,source.menu_name,source.menu_code,source.route_url,source.display_order,source.icon,N'Active',N'system');
GO

/* Role -> menu permission grid (cm_role_permission). can_approve grants
   both APPROVE and REJECT (AuthService.LoadPermissionsAsync). */
MERGE GRAC_New.cm_role_permission AS target
USING (
    SELECT r.role_id,
           m.menu_id,
           CAST(1 AS BIT) AS can_view,
           CAST(0 AS BIT) AS can_add,
           CAST(0 AS BIT) AS can_edit,
           CAST(0 AS BIT) AS can_inactive,
           CAST(CASE WHEN r.role_name IN ('CM_ADMIN','CM_APPROVER') THEN 1 ELSE 0 END AS BIT) AS can_approve
    FROM GRAC_New.cm_role r
    CROSS JOIN GRAC_New.cm_menu m
    WHERE r.role_name IN ('CM_ADMIN','CM_REVIEWER','CM_APPROVER','CM_USER')
      AND m.menu_code = N'subscription-requests'
) AS source
ON target.role_id = source.role_id AND target.menu_id = source.menu_id
WHEN MATCHED THEN UPDATE SET
    can_view     = source.can_view,
    can_add      = source.can_add,
    can_edit     = source.can_edit,
    can_inactive = source.can_inactive,
    can_approve  = source.can_approve,
    status       = 'Active'
WHEN NOT MATCHED THEN INSERT(role_id,menu_id,can_view,can_add,can_edit,can_inactive,can_approve,status,entered_by)
    VALUES(source.role_id,source.menu_id,source.can_view,source.can_add,source.can_edit,source.can_inactive,source.can_approve,'Active','system');
GO

/* Legacy area-key permissions (security_permission), as 043 / 059. */
MERGE GRAC_New.security_permission AS target
USING (
    SELECT N'subscription-requests' AS area_key, action_code, N'subscription-requests '+action_code AS permission_name
    FROM (VALUES ('VIEW'),('APPROVE'),('REJECT')) a(action_code)
) AS source
ON target.area_key = source.area_key AND target.action_code = source.action_code
WHEN NOT MATCHED THEN INSERT(area_key,action_code,permission_name,entered_by)
    VALUES(source.area_key,source.action_code,source.permission_name,'system');
GO

/* CM_ADMIN and CM_APPROVER -> VIEW / APPROVE / REJECT. */
INSERT GRAC_New.security_role_permission(security_role_id,security_permission_id,entered_by)
SELECT r.security_role_id, p.security_permission_id, 'system'
FROM GRAC_New.security_role r
CROSS JOIN GRAC_New.security_permission p
WHERE r.role_code IN ('CM_ADMIN','CM_APPROVER')
  AND p.area_key = 'subscription-requests'
  AND NOT EXISTS (
      SELECT 1 FROM GRAC_New.security_role_permission x
      WHERE x.security_role_id = r.security_role_id
        AND x.security_permission_id = p.security_permission_id);
GO

/* CM_REVIEWER / CM_USER -> VIEW only. */
INSERT GRAC_New.security_role_permission(security_role_id,security_permission_id,entered_by)
SELECT r.security_role_id, p.security_permission_id, 'system'
FROM GRAC_New.security_role r
CROSS JOIN GRAC_New.security_permission p
WHERE r.role_code IN ('CM_REVIEWER','CM_USER')
  AND p.area_key = 'subscription-requests'
  AND p.action_code = 'VIEW'
  AND NOT EXISTS (
      SELECT 1 FROM GRAC_New.security_role_permission x
      WHERE x.security_role_id = r.security_role_id
        AND x.security_permission_id = p.security_permission_id);
GO

/* ------------------------------------------------------------------
   5. Verification
   ------------------------------------------------------------------ */
SELECT m.menu_code, m.menu_name, p.menu_code AS parent_code, m.display_order, m.status
FROM GRAC_New.cm_menu m
LEFT JOIN GRAC_New.cm_menu p ON p.menu_id = m.parent_menu_id
WHERE m.menu_code = N'subscription-requests';

SELECT r.role_name, rp.can_view, rp.can_add, rp.can_edit, rp.can_inactive, rp.can_approve
FROM GRAC_New.cm_role_permission rp
JOIN GRAC_New.cm_role r ON r.role_id = rp.role_id
JOIN GRAC_New.cm_menu m ON m.menu_id = rp.menu_id
WHERE m.menu_code = N'subscription-requests'
ORDER BY r.role_name;

EXEC dbo.cm_get_subscription_request @p_entity_type = N'subscription-requests';
GO

SET NOEXEC OFF;
GO

PRINT 'Migration 068_subscription_requests applied.';
GO
