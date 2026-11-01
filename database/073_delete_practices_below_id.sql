/*
  GRAC Repository Management - Part 073
  Delete Practices (GRAC_New.requirement) with requirement_id < @max_requirement_id,
  together with every dependent row that references them.

  WHAT IT DOES
  ------------
  1. Walks the live foreign keys recursively starting at GRAC_New.requirement,
     so every dependent table in the database is covered, e.g.
       - obligation_requirement_release_map   (Practices - Obligation Mapping)
       - framework_statement_requirement_map  (Statement <-> Practice)
       - control_requirement_map              (Control <-> Practice)
       - source_control_map / other mapping tables that reference requirement
       - anything that in turn references those tables
  2. NULLABLE foreign keys (@nullable_fk_action = 'NULL', the default):
     the child row is KEPT and only its link column is set to NULL.
     Important case: GRAC_New.requirement_obligation.requirement_id is a
     legacy nullable column - with the default the OBLIGATION IS KEPT and
     just unlinked from the Practice.  Obligation <-> Practice links live in
     obligation_requirement_release_map, and those rows ARE deleted.
     Set @nullable_fk_action = 'DELETE' if you want those child rows deleted
     too (that would delete obligations whose legacy requirement_id points
     at these Practices, and their dependents).
  3. Shows Practices in scope and row counts per dependent table.
  4. Unlinks (SET NULL) first, then deletes leaf tables first and
     GRAC_New.requirement last - all inside ONE transaction.
  5. Pending / Sent Back maker-checker change requests for these Practices
     are marked 'Rejected'.  Approved history and audit trail untouched.

  HOW TO RUN
  ----------
  * TAKE A DATABASE BACKUP FIRST.
  * Run as-is (@commit = 0) -> PREVIEW: runs everything, then ROLLS BACK.
  * Check the result grids, set @commit = 1, run again -> COMMITTED.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @max_requirement_id BIGINT       = 1219;    -- deletes requirement_id <  this value
DECLARE @commit             BIT          = 0;       -- 0 = preview + rollback, 1 = delete + commit
DECLARE @nullable_fk_action NVARCHAR(10) = N'NULL'; -- 'NULL' = unlink child rows, 'DELETE' = delete them
DECLARE @reject_pending_change_requests BIT = 1;

IF @nullable_fk_action NOT IN (N'NULL', N'DELETE')
    THROW 57301, '@nullable_fk_action must be NULL or DELETE.', 1;

DECLARE @root_obj INT = OBJECT_ID(N'GRAC_New.requirement', N'U');
IF @root_obj IS NULL
    THROW 57302, 'Table GRAC_New.requirement not found.', 1;

/* ---------------------------------------------------------------------
   1. Practices in scope
   --------------------------------------------------------------------- */
IF OBJECT_ID('tempdb..#req') IS NOT NULL DROP TABLE #req;
SELECT requirement_id
INTO #req
FROM GRAC_New.requirement
WHERE requirement_id < @max_requirement_id;

SELECT COUNT_BIG(*) AS [Practices to delete],
       MIN(requirement_id) AS [Min requirement_id],
       MAX(requirement_id) AS [Max requirement_id]
FROM #req;

IF NOT EXISTS (SELECT 1 FROM #req)
BEGIN
    PRINT 'No Practices below the given id. Nothing to do.';
    RETURN;
END;

/* ---------------------------------------------------------------------
   2. Build the plan from the live foreign keys
   --------------------------------------------------------------------- */
IF OBJECT_ID('tempdb..#plan') IS NOT NULL DROP TABLE #plan;
CREATE TABLE #plan(
    plan_id      INT IDENTITY(1,1) PRIMARY KEY,
    depth        INT            NOT NULL,
    action       NVARCHAR(10)   NOT NULL,   -- DELETE / SET NULL
    table_name   NVARCHAR(300)  NOT NULL,
    fk_name      SYSNAME        NULL,
    fk_path      NVARCHAR(MAX)  NOT NULL,
    count_sql    NVARCHAR(MAX)  NOT NULL,
    exec_sql     NVARCHAR(MAX)  NOT NULL,
    rows_matched BIGINT         NULL,
    rows_affected BIGINT        NULL);

;WITH fkj AS (
    SELECT fk.name                 AS fk_name,
           fk.parent_object_id     AS child_obj,
           fk.referenced_object_id AS parent_obj,
           STUFF((SELECT N' AND {C}.' + QUOTENAME(cc.name) + N' = {P}.' + QUOTENAME(pc.name)
                  FROM sys.foreign_key_columns k
                  JOIN sys.columns cc ON cc.object_id = k.parent_object_id     AND cc.column_id = k.parent_column_id
                  JOIN sys.columns pc ON pc.object_id = k.referenced_object_id AND pc.column_id = k.referenced_column_id
                  WHERE k.constraint_object_id = fk.object_id
                  ORDER BY k.constraint_column_id
                  FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 5, N'') AS join_tpl,
           STUFF((SELECT N', {C}.' + QUOTENAME(cc.name) + N' = NULL'
                  FROM sys.foreign_key_columns k
                  JOIN sys.columns cc ON cc.object_id = k.parent_object_id AND cc.column_id = k.parent_column_id
                  WHERE k.constraint_object_id = fk.object_id
                  ORDER BY k.constraint_column_id
                  FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 2, N'') AS setnull_tpl,
           CASE WHEN NOT EXISTS (SELECT 1
                                 FROM sys.foreign_key_columns k
                                 JOIN sys.columns cc ON cc.object_id = k.parent_object_id AND cc.column_id = k.parent_column_id
                                 WHERE k.constraint_object_id = fk.object_id AND cc.is_nullable = 0)
                THEN 1 ELSE 0 END AS all_nullable
    FROM sys.foreign_keys fk
    WHERE fk.parent_object_id <> fk.referenced_object_id      -- self references ignored
),
tree AS (
    SELECT 0 AS depth,
           @root_obj AS obj,
           CAST(N'DELETE' AS NVARCHAR(10)) AS action,
           CAST(NULL AS SYSNAME) AS fk_name,
           CAST(NULL AS NVARCHAR(MAX)) AS setnull_tpl,
           CAST(N'a0.[requirement_id] < ' + CONVERT(NVARCHAR(30), @max_requirement_id) AS NVARCHAR(MAX)) AS cond,
           CAST(N'/' + CONVERT(NVARCHAR(20), @root_obj) + N'/' AS NVARCHAR(MAX)) AS obj_path,
           CAST(N'GRAC_New.requirement' AS NVARCHAR(MAX)) AS fk_path
    UNION ALL
    SELECT t.depth + 1,
           f.child_obj,
           CAST(CASE WHEN f.all_nullable = 1 AND @nullable_fk_action = N'NULL' THEN N'SET NULL' ELSE N'DELETE' END AS NVARCHAR(10)),
           f.fk_name,
           CAST(REPLACE(f.setnull_tpl, N'{C}', N'a' + CONVERT(NVARCHAR(10), t.depth + 1)) AS NVARCHAR(MAX)),
           CAST(N'EXISTS (SELECT 1 FROM ' + QUOTENAME(OBJECT_SCHEMA_NAME(t.obj)) + N'.' + QUOTENAME(OBJECT_NAME(t.obj))
                + N' a' + CONVERT(NVARCHAR(10), t.depth) + N' WHERE '
                + REPLACE(REPLACE(f.join_tpl, N'{C}', N'a' + CONVERT(NVARCHAR(10), t.depth + 1)),
                                             N'{P}', N'a' + CONVERT(NVARCHAR(10), t.depth))
                + N' AND ' + t.cond + N')' AS NVARCHAR(MAX)),
           CAST(t.obj_path + CONVERT(NVARCHAR(20), f.child_obj) + N'/' AS NVARCHAR(MAX)),
           CAST(t.fk_path + N'  <-  ' + OBJECT_SCHEMA_NAME(f.child_obj) + N'.' + OBJECT_NAME(f.child_obj) AS NVARCHAR(MAX))
    FROM tree t
    JOIN fkj f ON f.parent_obj = t.obj
    WHERE t.action = N'DELETE'                       -- only follow rows that will be deleted
      AND CHARINDEX(N'/' + CONVERT(NVARCHAR(20), f.child_obj) + N'/', t.obj_path) = 0   -- no cycles
      AND t.depth < 15
)
INSERT #plan(depth, action, table_name, fk_name, fk_path, count_sql, exec_sql)
SELECT depth,
       action,
       QUOTENAME(OBJECT_SCHEMA_NAME(obj)) + N'.' + QUOTENAME(OBJECT_NAME(obj)),
       fk_name,
       fk_path,
       N'SELECT @n = COUNT_BIG(*) FROM ' + QUOTENAME(OBJECT_SCHEMA_NAME(obj)) + N'.' + QUOTENAME(OBJECT_NAME(obj))
         + N' a' + CONVERT(NVARCHAR(10), depth) + N' WHERE ' + cond + N';',
       CASE WHEN action = N'DELETE'
            THEN N'DELETE a' + CONVERT(NVARCHAR(10), depth)
            ELSE N'UPDATE a' + CONVERT(NVARCHAR(10), depth) + N' SET ' + setnull_tpl
       END
         + N' FROM ' + QUOTENAME(OBJECT_SCHEMA_NAME(obj)) + N'.' + QUOTENAME(OBJECT_NAME(obj))
         + N' a' + CONVERT(NVARCHAR(10), depth) + N' WHERE ' + cond + N'; SET @n = @@ROWCOUNT;'
FROM tree
OPTION (MAXRECURSION 100);

/* ---------------------------------------------------------------------
   3. Row counts (before)
   --------------------------------------------------------------------- */
DECLARE @id INT, @sql NVARCHAR(MAX), @n BIGINT;

DECLARE c_cnt CURSOR LOCAL FAST_FORWARD FOR SELECT plan_id, count_sql FROM #plan;
OPEN c_cnt;
FETCH NEXT FROM c_cnt INTO @id, @sql;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @n = NULL;
    EXEC sp_executesql @sql, N'@n BIGINT OUTPUT', @n = @n OUTPUT;
    UPDATE #plan SET rows_matched = @n WHERE plan_id = @id;
    FETCH NEXT FROM c_cnt INTO @id, @sql;
END;
CLOSE c_cnt; DEALLOCATE c_cnt;

SELECT depth AS [Level], action AS [Action], table_name AS [Table], fk_name AS [Via FK],
       rows_matched AS [Rows matched], fk_path AS [Dependency path]
FROM #plan
ORDER BY depth, action, table_name;

/* ---------------------------------------------------------------------
   4. Execute: SET NULL first, then DELETE leaf -> parent, one transaction
   --------------------------------------------------------------------- */
BEGIN TRY
    BEGIN TRANSACTION;

    IF @reject_pending_change_requests = 1
       AND OBJECT_ID(N'GRAC_New.change_management', N'U') IS NOT NULL
    BEGIN
        UPDATE cm
        SET status           = 'Rejected',
            checker_user     = ISNULL(cm.checker_user, 'system'),
            checked_dt       = SYSUTCDATETIME(),
            checker_comments = N'Auto-rejected by script 073: Practice deleted.',
            updated_by       = 'system',
            updated_dt       = SYSUTCDATETIME()
        FROM GRAC_New.change_management cm
        WHERE cm.entity_type = N'requirements'
          AND cm.status IN ('Pending Approval', 'Sent Back')
          AND (cm.record_id IN (SELECT requirement_id FROM #req)
               OR cm.applied_record_id IN (SELECT requirement_id FROM #req));

        SELECT @@ROWCOUNT AS [Pending change requests auto-rejected];
    END;

    DECLARE c_exec CURSOR LOCAL FAST_FORWARD FOR
        SELECT plan_id, exec_sql
        FROM #plan
        ORDER BY CASE WHEN action = N'SET NULL' THEN 0 ELSE 1 END,
                 depth DESC, plan_id DESC;
    OPEN c_exec;
    FETCH NEXT FROM c_exec INTO @id, @sql;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @n = 0;
        EXEC sp_executesql @sql, N'@n BIGINT OUTPUT', @n = @n OUTPUT;
        UPDATE #plan SET rows_affected = @n WHERE plan_id = @id;
        FETCH NEXT FROM c_exec INTO @id, @sql;
    END;
    CLOSE c_exec; DEALLOCATE c_exec;

    IF EXISTS (SELECT 1 FROM GRAC_New.requirement WHERE requirement_id < @max_requirement_id)
        THROW 57303, 'Practices still present after delete. Rolled back.', 1;

    SELECT depth AS [Level], action AS [Action], table_name AS [Table], SUM(rows_affected) AS [Rows affected]
    FROM #plan
    GROUP BY depth, action, table_name
    ORDER BY depth DESC, action, table_name;

    IF @commit = 1
    BEGIN
        COMMIT TRANSACTION;
        PRINT 'COMMITTED. Practices and dependent rows deleted.';
    END
    ELSE
    BEGIN
        ROLLBACK TRANSACTION;
        PRINT 'PREVIEW ONLY - rolled back. Set @commit = 1 to delete for real.';
    END;
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
