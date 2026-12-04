/* =====================================================================
   093_iso27002_2022_source_load_rollback.sql

   Removes what 093 wrote (entered_by = 'seed-093-iso27002'):
     Practice -> Statement mappings (including those it added to EXISTING
     Practices -- the existing Practices themselves stay), the Practices it
     created, the statements, the structure, the release, and the artifact
     if 093 created it. Authority ISO is never touched.

   Practice Management keeps its own copy of a subscribed release with no
   foreign key back to GRAC_New, so deleting here would orphan that copy.
   Step 0 checks grac_practice first and STOPS (nothing deleted) if any
   organisation is subscribed to / has copied this release or its new
   Practices.

   Run as-is (@commit = 0) to preview; set @commit = 1 to delete.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

DECLARE @commit BIT = 0;
DECLARE @by NVARCHAR(100) = N'seed-093-iso27002';

DECLARE @release_id BIGINT = (SELECT TOP 1 release_id FROM GRAC_New.release WHERE entered_by = @by);
IF @release_id IS NULL
BEGIN
    PRINT '093 rollback: no release tagged ' + @by + ' -- nothing to roll back.';
    RETURN;
END

-- 0. Practice Management guard (read only)
DECLARE @pm TABLE(item NVARCHAR(200), row_count INT);
DECLARE @checks TABLE(tbl SYSNAME, col SYSNAME, ref NVARCHAR(20));
INSERT @checks VALUES
 (N'repository_subscription',                 N'release_id',                N'release'),
 (N'repository_subscription_request',         N'release_id',                N'release'),
 (N'organization_framework_statements',       N'release_id',                N'release'),
 (N'organization_statement_practice_mapping', N'release_id',                N'release'),
 (N'organization_statement_structure_node',   N'release_id',                N'release'),
 (N'organization_requirement',                N'repository_requirement_id', N'practice');
DECLARE @tbl SYSNAME, @col SYSNAME, @ref NVARCHAR(20), @sql NVARCHAR(MAX), @n INT;
DECLARE c CURSOR LOCAL FAST_FORWARD FOR SELECT tbl, col, ref FROM @checks;
OPEN c; FETCH NEXT FROM c INTO @tbl, @col, @ref;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF OBJECT_ID(N'grac_practice.' + QUOTENAME(@tbl), N'U') IS NOT NULL
       AND COL_LENGTH(N'grac_practice.' + @tbl, @col) IS NOT NULL
    BEGIN
        SET @sql = N'SELECT @n = COUNT(*) FROM grac_practice.' + QUOTENAME(@tbl) + N' WHERE ' + QUOTENAME(@col)
                 + CASE @ref WHEN N'release' THEN N' = @rel'
                             ELSE N' IN (SELECT requirement_id FROM GRAC_New.requirement WHERE entered_by = @by)' END;
        EXEC sp_executesql @sql, N'@n INT OUTPUT, @rel BIGINT, @by NVARCHAR(100)', @n = @n OUTPUT, @rel = @release_id, @by = @by;
        IF @n > 0 INSERT @pm VALUES(N'grac_practice.' + @tbl, @n);
    END
    FETCH NEXT FROM c INTO @tbl, @col, @ref;
END
CLOSE c; DEALLOCATE c;
IF EXISTS (SELECT 1 FROM @pm)
BEGIN
    SELECT item AS PracticeManagementTable, row_count AS RowsReferringToISO27002 FROM @pm ORDER BY item;
    THROW 59211, '093 rollback: Practice Management still uses this release (see grid). Nothing was deleted.', 1;
END

BEGIN TRY
BEGIN TRAN;
DECLARE @r TABLE(step INT, item NVARCHAR(100), deleted INT);
DELETE FROM GRAC_New.framework_statement_requirement_map WHERE entered_by = @by;      INSERT @r VALUES(1, 'Practice -> Statement', @@ROWCOUNT);
DELETE FROM GRAC_New.requirement WHERE entered_by = @by;                              INSERT @r VALUES(2, 'Practices created by 093', @@ROWCOUNT);
DELETE FROM GRAC_New.framework_statement WHERE entered_by = @by;                      INSERT @r VALUES(3, 'Statements', @@ROWCOUNT);
DELETE FROM GRAC_New.source_structure_node WHERE entered_by = @by AND node_level = 2; INSERT @r VALUES(4, 'Level 2 nodes', @@ROWCOUNT);
DELETE FROM GRAC_New.source_structure_node WHERE entered_by = @by;                    INSERT @r VALUES(5, 'Level 1 nodes', @@ROWCOUNT);
DELETE FROM GRAC_New.release WHERE entered_by = @by;                                  INSERT @r VALUES(6, 'Release', @@ROWCOUNT);
DELETE FROM GRAC_New.artifact WHERE entered_by = @by;                                 INSERT @r VALUES(7, 'Artifact (only if 093 created it)', @@ROWCOUNT);
SELECT step, item, deleted FROM @r ORDER BY step;
IF @commit = 1 BEGIN COMMIT; PRINT '093 rollback: COMMITTED.'; END
ELSE BEGIN ROLLBACK; PRINT '093 rollback: PREVIEW only -- nothing deleted.'; END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    THROW;
END CATCH
GO
