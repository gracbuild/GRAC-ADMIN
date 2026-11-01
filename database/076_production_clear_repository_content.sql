/* =====================================================================
   076_production_clear_repository_content.sql

   Prepare a database for PRODUCTION by removing all repository CONTENT
   while keeping the set-up / master data.

   DELETED (every row, every framework)
   ------------------------------------
       source_structure_node           Source Structure
       statement_classification        Source Classification
       framework_statement             Source Statements
       requirement                     Practices
       requirement_obligation          Obligation Master
       obligation (legacy, pre-019)    old obligation table, if present
     + every row in any table that depends on them (found from the live
       foreign keys), e.g.
       framework_statement_requirement_map, source_control_map,
       framework_statement_control_map, control_requirement_map,
       obligation_requirement_release_map, obligation_framework_statement_map,
       requirement_obligation_evidence, obligation taxonomy specs and
       evidence links, assurance checklist items, ...
     + (optional) maker-checker change requests for those modules.

   KEPT
   ----
       authority, artifact, release (and their tags / applicability rules)
       control, control domains / sub domains
       evidence_type_master, reference_option (frequencies, statuses ...)
       obligation_type_master and other taxonomy masters
       users, roles, menus, permissions, approval workflow config
       audit trail (append-only; protected by triggers)

   A table that is KEPT but has a NULLABLE column pointing at deleted
   content gets that column set to NULL instead of losing the row.

   HOW TO RUN
   ----------
   1. TAKE A FULL BACKUP of the database.
   2. Connect to the database to be cleared.
   3. Set @confirm_database to that database's exact name (safety lock).
   4. Run with @apply = 0 (default): everything is executed inside a
      transaction, the report grid shows what would be removed, then it
      is ROLLED BACK.
   5. Check the report, set @apply = 1, run again to COMMIT.
      With @reseed_identity = 1 the emptied tables restart their ids at 1
      (done only after a successful commit).

   Any error rolls everything back.  There is no rollback script -
   restore the backup to undo.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID('tempdb..#roots')  IS NOT NULL DROP TABLE #roots;
IF OBJECT_ID('tempdb..#plan')   IS NOT NULL DROP TABLE #plan;
IF OBJECT_ID('tempdb..#keep')   IS NOT NULL DROP TABLE #keep;
GO

/* ---------------------------------------------------------------
   Configuration
   --------------------------------------------------------------- */
DECLARE @confirm_database      SYSNAME = N'';  -- type the target DB name here, e.g. N'grac_prod'
DECLARE @apply                 BIT = 0;        -- 0 = dry run (rollback), 1 = commit
DECLARE @clear_change_requests BIT = 1;        -- delete change requests of the cleared modules
DECLARE @reseed_identity       BIT = 1;        -- after commit: restart ids of emptied tables at 1

DECLARE @sql NVARCHAR(MAX), @n BIGINT, @id INT, @tbl NVARCHAR(300), @action NVARCHAR(10), @error NVARCHAR(4000);

IF @confirm_database <> DB_NAME()
BEGIN
    SET @error = CONCAT(N'Safety lock: set @confirm_database = N''', DB_NAME(),
                        N''' to clear THIS database. Nothing was changed.');
    THROW 57601, @error, 1;
END

PRINT CONCAT(N'076: clearing repository content in [', DB_NAME(), N'] | ',
             CASE WHEN @apply = 1 THEN N'APPLY' ELSE N'DRY RUN' END);

/* ---------------------------------------------------------------
   Root tables: every row is removed.  root_order = delete order of the
   roots themselves (children of roots are always removed first).
   --------------------------------------------------------------- */
CREATE TABLE #roots(obj INT NOT NULL, root_order INT NOT NULL, cond NVARCHAR(MAX) NOT NULL);

INSERT #roots(obj, root_order, cond)
SELECT OBJECT_ID(t.name, N'U'), t.ord, t.cond
FROM (VALUES
    (N'GRAC_New.obligation',                1, N'1 = 1'),
    (N'GRAC_New.requirement_obligation',    2, N'1 = 1'),
    (N'GRAC_New.framework_statement',       3, N'1 = 1'),
    (N'GRAC_New.source_structure_node',     4, N'1 = 1'),
    (N'GRAC_New.statement_classification',  5, N'1 = 1'),
    (N'GRAC_New.requirement',               6, N'1 = 1')
) t(name, ord, cond)
WHERE OBJECT_ID(t.name, N'U') IS NOT NULL;

IF @clear_change_requests = 1 AND OBJECT_ID(N'GRAC_New.change_management', N'U') IS NOT NULL
    INSERT #roots(obj, root_order, cond) VALUES (OBJECT_ID(N'GRAC_New.change_management'), 0,
        N'(a0.entity_type IN (N''requirements'', N''obligations'', N''framework-statements'', N''source-structure'',
                              N''statement-classifications'', N''source-control-mappings'', N''control-requirement-mappings'')
           OR a0.entity_type LIKE N''obligation%'')');

-- Masters that must survive; used only for the before/after check.
CREATE TABLE #keep(table_name SYSNAME PRIMARY KEY, before_count BIGINT NULL, after_count BIGINT NULL);
INSERT #keep(table_name)
SELECT name FROM (VALUES (N'authority'), (N'artifact'), (N'release'), (N'control'),
                         (N'evidence_type_master'), (N'reference_option'), (N'cm_user'), (N'cm_role'), (N'cm_menu')) v(name)
WHERE OBJECT_ID(N'GRAC_New.' + name, N'U') IS NOT NULL;

DECLARE @k SYSNAME;
DECLARE c_keep CURSOR LOCAL FAST_FORWARD FOR SELECT table_name FROM #keep;
OPEN c_keep; FETCH NEXT FROM c_keep INTO @k;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @sql = N'SELECT @c = COUNT_BIG(*) FROM GRAC_New.' + QUOTENAME(@k) + N';';
    EXEC sp_executesql @sql, N'@c BIGINT OUTPUT', @c = @n OUTPUT;
    UPDATE #keep SET before_count = @n WHERE table_name = @k;
    FETCH NEXT FROM c_keep INTO @k;
END
CLOSE c_keep; DEALLOCATE c_keep;

/* ---------------------------------------------------------------
   Plan: roots + every dependent table (recursive over live FKs).
   Nullable FK in a dependent -> SET NULL (row kept); NOT NULL -> DELETE.
   --------------------------------------------------------------- */
CREATE TABLE #plan(plan_id INT IDENTITY PRIMARY KEY, depth INT, root_order INT, action NVARCHAR(10),
                   table_name NVARCHAR(300), obj INT, count_sql NVARCHAR(MAX), exec_sql NVARCHAR(MAX),
                   rows_matched BIGINT NULL, rows_affected BIGINT NULL);

;WITH fkj AS (
    SELECT fk.parent_object_id child_obj, fk.referenced_object_id parent_obj,
           STUFF((SELECT N' AND {C}.' + QUOTENAME(cc.name) + N' = {P}.' + QUOTENAME(pc.name)
                  FROM sys.foreign_key_columns k
                  JOIN sys.columns cc ON cc.object_id = k.parent_object_id     AND cc.column_id = k.parent_column_id
                  JOIN sys.columns pc ON pc.object_id = k.referenced_object_id AND pc.column_id = k.referenced_column_id
                  WHERE k.constraint_object_id = fk.object_id ORDER BY k.constraint_column_id
                  FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 5, N'') join_tpl,
           STUFF((SELECT N', {C}.' + QUOTENAME(cc.name) + N' = NULL'
                  FROM sys.foreign_key_columns k
                  JOIN sys.columns cc ON cc.object_id = k.parent_object_id AND cc.column_id = k.parent_column_id
                  WHERE k.constraint_object_id = fk.object_id ORDER BY k.constraint_column_id
                  FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 2, N'') setnull_tpl,
           CASE WHEN NOT EXISTS (SELECT 1 FROM sys.foreign_key_columns k
                                 JOIN sys.columns cc ON cc.object_id = k.parent_object_id AND cc.column_id = k.parent_column_id
                                 WHERE k.constraint_object_id = fk.object_id AND cc.is_nullable = 0) THEN 1 ELSE 0 END all_nullable
    FROM sys.foreign_keys fk
    WHERE fk.parent_object_id <> fk.referenced_object_id),
tree AS (
    SELECT 0 depth, r.root_order, r.obj, CAST(N'DELETE' AS NVARCHAR(10)) action,
           CAST(NULL AS NVARCHAR(MAX)) setnull_tpl, CAST(r.cond AS NVARCHAR(MAX)) cond,
           CAST(N'/' + CONVERT(NVARCHAR(20), r.obj) + N'/' AS NVARCHAR(MAX)) obj_path
    FROM #roots r
    UNION ALL
    SELECT t.depth + 1, t.root_order, f.child_obj,
           CAST(CASE WHEN f.all_nullable = 1 THEN N'SET NULL' ELSE N'DELETE' END AS NVARCHAR(10)),
           CAST(REPLACE(f.setnull_tpl, N'{C}', N'a' + CONVERT(NVARCHAR(10), t.depth + 1)) AS NVARCHAR(MAX)),
           CAST(N'EXISTS (SELECT 1 FROM ' + QUOTENAME(OBJECT_SCHEMA_NAME(t.obj)) + N'.' + QUOTENAME(OBJECT_NAME(t.obj))
                + N' a' + CONVERT(NVARCHAR(10), t.depth) + N' WHERE '
                + REPLACE(REPLACE(f.join_tpl, N'{C}', N'a' + CONVERT(NVARCHAR(10), t.depth + 1)), N'{P}', N'a' + CONVERT(NVARCHAR(10), t.depth))
                + N' AND ' + t.cond + N')' AS NVARCHAR(MAX)),
           CAST(t.obj_path + CONVERT(NVARCHAR(20), f.child_obj) + N'/' AS NVARCHAR(MAX))
    FROM tree t JOIN fkj f ON f.parent_obj = t.obj
    WHERE t.action = N'DELETE'
      AND CHARINDEX(N'/' + CONVERT(NVARCHAR(20), f.child_obj) + N'/', t.obj_path) = 0
      AND t.depth < 15)
INSERT #plan(depth, root_order, action, table_name, obj, count_sql, exec_sql)
SELECT depth, root_order, action,
       QUOTENAME(OBJECT_SCHEMA_NAME(obj)) + N'.' + QUOTENAME(OBJECT_NAME(obj)), obj,
       N'SELECT @cnt = COUNT_BIG(*) FROM ' + QUOTENAME(OBJECT_SCHEMA_NAME(obj)) + N'.' + QUOTENAME(OBJECT_NAME(obj))
         + N' a' + CONVERT(NVARCHAR(10), depth) + N' WHERE ' + cond + N';',
       CASE WHEN action = N'DELETE' THEN N'DELETE a' + CONVERT(NVARCHAR(10), depth)
            ELSE N'UPDATE a' + CONVERT(NVARCHAR(10), depth) + N' SET ' + setnull_tpl END
       + N' FROM ' + QUOTENAME(OBJECT_SCHEMA_NAME(obj)) + N'.' + QUOTENAME(OBJECT_NAME(obj))
       + N' a' + CONVERT(NVARCHAR(10), depth) + N' WHERE ' + cond + N'; SET @cnt = @@ROWCOUNT;'
FROM tree
OPTION (MAXRECURSION 100);

-- A table protected by an INSTEAD OF DELETE trigger (e.g. audit trail)
-- cannot be in the plan; stop with a clear message instead of failing midway.
IF EXISTS (SELECT 1 FROM #plan p JOIN sys.triggers tr ON tr.parent_id = p.obj
           JOIN sys.trigger_events te ON te.object_id = tr.object_id
           WHERE p.action = N'DELETE' AND tr.is_instead_of_trigger = 1 AND te.type_desc = N'DELETE')
BEGIN
    SELECT DISTINCT p.table_name [Protected table in delete plan], tr.name [Trigger]
    FROM #plan p JOIN sys.triggers tr ON tr.parent_id = p.obj
    JOIN sys.trigger_events te ON te.object_id = tr.object_id
    WHERE p.action = N'DELETE' AND tr.is_instead_of_trigger = 1 AND te.type_desc = N'DELETE';
    THROW 57602, 'A table in the delete plan is protected by an INSTEAD OF DELETE trigger. See the grid. Nothing was changed.', 1;
END

/* ---------------- Counts before ---------------- */
DECLARE c_cnt CURSOR LOCAL FAST_FORWARD FOR SELECT plan_id, count_sql FROM #plan;
OPEN c_cnt; FETCH NEXT FROM c_cnt INTO @id, @sql;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @n = NULL;
    EXEC sp_executesql @sql, N'@cnt BIGINT OUTPUT', @cnt = @n OUTPUT;
    UPDATE #plan SET rows_matched = @n WHERE plan_id = @id;
    FETCH NEXT FROM c_cnt INTO @id, @sql;
END
CLOSE c_cnt; DEALLOCATE c_cnt;

/* ---------------- Execute ---------------- */
BEGIN TRY
    BEGIN TRANSACTION;

    -- 1) SET NULL on kept rows, 2) dependents deepest first, 3) roots in root_order.
    DECLARE c_exec CURSOR LOCAL FAST_FORWARD FOR
        SELECT plan_id, exec_sql FROM #plan
        ORDER BY CASE WHEN action = N'SET NULL' THEN 0 WHEN depth > 0 THEN 1 ELSE 2 END,
                 depth DESC, root_order, plan_id DESC;
    OPEN c_exec; FETCH NEXT FROM c_exec INTO @id, @sql;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @n = 0;
        EXEC sp_executesql @sql, N'@cnt BIGINT OUTPUT', @cnt = @n OUTPUT;
        UPDATE #plan SET rows_affected = @n WHERE plan_id = @id;
        FETCH NEXT FROM c_exec INTO @id, @sql;
    END
    CLOSE c_exec; DEALLOCATE c_exec;

    -- Every root table must now be empty (change_management only for the cleared modules).
    IF EXISTS (SELECT 1 FROM #roots WHERE obj <> ISNULL(OBJECT_ID(N'GRAC_New.change_management'), -1)
               AND EXISTS (SELECT 1 FROM sys.partitions p WHERE p.object_id = #roots.obj AND p.index_id IN (0,1) AND p.rows > 0))
    BEGIN
        DECLARE @left NVARCHAR(MAX) = N'';
        DECLARE @robj INT;
        DECLARE c_chk CURSOR LOCAL FAST_FORWARD FOR SELECT obj FROM #roots WHERE obj <> ISNULL(OBJECT_ID(N'GRAC_New.change_management'), -1);
        OPEN c_chk; FETCH NEXT FROM c_chk INTO @robj;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            SET @sql = N'SELECT @cnt = COUNT_BIG(*) FROM ' + QUOTENAME(OBJECT_SCHEMA_NAME(@robj)) + N'.' + QUOTENAME(OBJECT_NAME(@robj)) + N';';
            EXEC sp_executesql @sql, N'@cnt BIGINT OUTPUT', @cnt = @n OUTPUT;
            IF @n > 0 SET @left += CONCAT(OBJECT_NAME(@robj), N'=', @n, N' ');
            FETCH NEXT FROM c_chk INTO @robj;
        END
        CLOSE c_chk; DEALLOCATE c_chk;
        IF @left <> N''
        BEGIN
            SET @error = N'Rows still left after delete: ' + @left + N'. Rolled back.';
            THROW 57603, @error, 1;
        END
    END

    -- Masters must not have changed.
    DECLARE c_keep2 CURSOR LOCAL FAST_FORWARD FOR SELECT table_name FROM #keep;
    OPEN c_keep2; FETCH NEXT FROM c_keep2 INTO @k;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @sql = N'SELECT @c = COUNT_BIG(*) FROM GRAC_New.' + QUOTENAME(@k) + N';';
        EXEC sp_executesql @sql, N'@c BIGINT OUTPUT', @c = @n OUTPUT;
        UPDATE #keep SET after_count = @n WHERE table_name = @k;
        FETCH NEXT FROM c_keep2 INTO @k;
    END
    CLOSE c_keep2; DEALLOCATE c_keep2;
    IF EXISTS (SELECT 1 FROM #keep WHERE before_count <> after_count)
    BEGIN
        SELECT table_name [Master table], before_count [Before], after_count [After] FROM #keep WHERE before_count <> after_count;
        THROW 57604, 'A master table lost rows - something depends on it in an unexpected way. Rolled back.', 1;
    END

    /* ---------------- Report ---------------- */
    SELECT action [Action], table_name [Table],
           SUM(rows_matched) [Rows matched], SUM(rows_affected) [Rows affected]
    FROM #plan
    GROUP BY action, table_name
    HAVING SUM(ISNULL(rows_affected, 0)) > 0 OR SUM(ISNULL(rows_matched, 0)) > 0
    ORDER BY CASE action WHEN N'DELETE' THEN 0 ELSE 1 END, table_name;

    SELECT table_name [Kept master], before_count [Rows before], after_count [Rows after] FROM #keep ORDER BY table_name;

    IF @apply = 1
    BEGIN
        COMMIT TRANSACTION;
        PRINT N'076: COMMITTED.';
    END
    ELSE
    BEGIN
        ROLLBACK TRANSACTION;
        PRINT N'076: DRY RUN - rolled back. Set @apply = 1 to commit.';
    END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

/* ---------------- Reseed emptied tables (after commit only) ---------------- */
IF @apply = 1 AND @reseed_identity = 1
BEGIN
    DECLARE @robj2 INT, @full NVARCHAR(300);
    DECLARE c_seed CURSOR LOCAL FAST_FORWARD FOR
        SELECT DISTINCT p.obj FROM #plan p
        WHERE p.action = N'DELETE'
          AND EXISTS (SELECT 1 FROM sys.identity_columns ic WHERE ic.object_id = p.obj);
    OPEN c_seed; FETCH NEXT FROM c_seed INTO @robj2;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @full = QUOTENAME(OBJECT_SCHEMA_NAME(@robj2)) + N'.' + QUOTENAME(OBJECT_NAME(@robj2));
        SET @sql = N'IF NOT EXISTS (SELECT 1 FROM ' + @full + N') DBCC CHECKIDENT (''' + REPLACE(@full, N'''', N'''''') + N''', RESEED, 0) WITH NO_INFOMSGS;';
        EXEC sp_executesql @sql;
        FETCH NEXT FROM c_seed INTO @robj2;
    END
    CLOSE c_seed; DEALLOCATE c_seed;
    PRINT N'076: identity reseeded for emptied tables.';
END
GO
