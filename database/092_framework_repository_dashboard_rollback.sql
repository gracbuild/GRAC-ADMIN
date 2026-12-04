/*
  Rollback for 092_framework_repository_dashboard.sql
  Drops dbo.cm_get_framework_dashboard.  Read-only procedure: no data to restore.
  After rollback the Repository landing page shows the dashboard's error banner
  until the web/API build that calls 'framework-dashboard' is also reverted.
*/
SET NOCOUNT ON;
GO
IF OBJECT_ID('dbo.cm_get_framework_dashboard','P') IS NOT NULL
    DROP PROCEDURE dbo.cm_get_framework_dashboard;
GO
PRINT '092 rollback complete.';
GO
