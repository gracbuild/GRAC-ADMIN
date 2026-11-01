/* ================================================================
   Rollback for 068_subscription_requests.sql
   Removes the Subscription Requests menu, its permissions, the two
   dispatcher procedures and the status lookup group. The requests
   themselves live in Practice Management (grac_practice, migration
   406) and are not touched here; roll back 406 afterwards if needed.
   ================================================================ */

DELETE srp
FROM GRAC_New.security_role_permission srp
JOIN GRAC_New.security_permission sp ON sp.security_permission_id = srp.security_permission_id
WHERE sp.area_key = 'subscription-requests';
GO

DELETE FROM GRAC_New.security_permission WHERE area_key = 'subscription-requests';
GO

DELETE crp
FROM GRAC_New.cm_role_permission crp
JOIN GRAC_New.cm_menu m ON m.menu_id = crp.menu_id
WHERE m.menu_code = N'subscription-requests';
GO

DELETE FROM GRAC_New.cm_menu WHERE menu_code = N'subscription-requests';
GO

DROP PROCEDURE IF EXISTS dbo.cm_manage_subscription_request;
DROP PROCEDURE IF EXISTS dbo.cm_get_subscription_request;
GO

DELETE FROM GRAC_New.reference_option WHERE option_group = N'status-subscription-request';
GO

PRINT 'Migration 068_subscription_requests rolled back.';
GO
