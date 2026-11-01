/*
  GRAC Repository Management - Part 072
  Delete Obligations with obligation_id < @max_obligation_id, together with
  every dependent row in every table that references them (directly or
  through a chain of foreign keys).

  WHAT IT DOES
  ------------
  1. Walks sys.foreign_keys recursively starting at
     GRAC_New.requirement_obligation, so it picks up EVERY dependent table in
     the live database (evidence, Practice/Release map, statement map,
     taxonomy specs, evidence links, assurance checklist items, ... and
     anything that references those).
  2. Shows the obligations in scope and the dependent row count per table.
  3. Deletes leaf tables first, parent last, inside ONE transaction.
  4. Pending / Sent Back change requests (maker-checker) that point at the
     deleted obligations are marked 'Rejected' so nobody can approve a
     change for a record that no longer exists.  Approved history and the
     audit trail are left untouched.

  HOW TO RUN
  ----------
  * TAKE A DATABASE BACKUP FIRST.
  * Run as-is (@commit = 0)  -> PREVIEW.  Everything runs inside a
    transaction and is ROLLED BACK.  Check the result grids.
  * Set @commit = 1 and run again -> real delete, COMMITTED.

  If any step fails, the whole transaction is rolled back - nothing is
  half-deleted.
*/
SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @max_obligation_id BIGINT = 12072;  -- deletes obligation_id <  this value
DECLARE @commit            BIT    = 0;      -- 0 = preview + rollback, 1 = delete + commit
DECLARE @reject_pending_change_requests BIT = 1;

DECLARE @root_obj INT = OBJECT_ID(N'GRAC_New.requirement_obligation', N'U');
IF @root_obj IS NULL
    THROW 57201, 'Table GRAC_New.requirement_obligation not found.', 1;

/* ---------------------------------------------------------------------
   1. Obligations in scope
   --------------------------------------------------------------------- */
IF OBJECT_ID('tempdb..#obl') IS NOT NULL DROP TABLE #obl;
SELECT obligation_id
INTO #obl
FROM GRAC_New.requirement_obligation
WHERE obligation_id < @max_obligation_id;

SELECT COUNT_BIG(*) AS [Obligations to delete],
       MIN(obligation_id) AS [Min obligation_id],
       MAX(obligation_id) AS [Max obligation_id]
FROM #obl;

IF NOT EXISTS (SELECT 1 FROM #obl)
BEGIN
    PRINT 'No obligations below the given id. Nothing to do.';
    RETURN;
END;

/* ---------------------------------------------------------------------
   2. Build the delete plan from the live foreign keys
   --------------------------------------------------------------------- */
IF OBJECT_ID('tempdb..#plan') IS NOT NULL DROP TABLE #plan;
CREATE TABLE #plan(
    plan_id      INT IDENTITY(1,1) PRIMARY KEY,
    depth        INT            NOT NULL,
    table_name   NVARCHAR(300)  NOT NULL,
    fk_name      SYSNAME        NULL,
    fk_path      NVARCHAR(MAX)  NOT NULL,
    count_sql    NVARCHAR(MAX)  NOT NULL,
    delete_sql   NVARCHAR(MAX)  NOT NULL,
    rows_matched BIGINT         NULL,
    rows_deleted BIGINT         NULL);

;WITH fkj AS (
    SELECT fk.name               AS fk_name,
           fk.parent_object_id   AS child_obj,
           fk.referenced_object_id AS parent_obj,
           STUFF((SELECT N' AND {C}.' + QUOTENAME(cc.name) + N' = {P}.' + QUOTENAME(pc.name)
                  FROM sys.foreign_key_columns k
                  JOIN sys.columns cc ON cc.object_id = k.parent_object_id     AND cc.column_id = k.parent_column_id
                  JOIN sys.columns pc ON pc.object_id = k.referenced_object_id AND pc.column_id = k.referenced_column_id
                  WHERE k.constraint_object_id = fk.object_id
                  ORDER BY k.constraint_column_id
                  FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 5, N'') AS join_tpl
    FROM sys.foreign_keys fk
    WHERE fk.parent_object_id <> fk.referenced_object_id      -- self references ignored
),
tree AS (
    SELECT 0 AS depth,
           @root_obj AS obj,
           CAST(NULL AS SYSNAME) AS fk_name,
           CAST(N'a0.[obligation_id] < ' + CONVERT(NVARCHAR(30), @max_obligation_id) AS NVARCHAR(MAX)) AS cond,
           CAST(N'/' + CONVERT(NVARCHAR(20), @root_obj) + N'/' AS NVARCHAR(MAX)) AS obj_path,
           CAST(N'GRAC_New.requirement_obligation' AS NVARCHAR(MAX)) AS fk_path
    UNION ALL
    SELECT t.depth + 1,
           f.child_obj,
           f.fk_name,
           CAST(N'EXISTS (SELECT 1 FROM ' + QUOTENAME(OBJECT_SCHEMA_NAME(t.obj)) + N'.' + QUOTENAME(OBJECT_NAME(t.obj))
                + N' a' + CONVERT(NVARCHAR(10), t.depth) + N' WHERE '
                + REPLACE(REPLACE(f.join_tpl, N'{C}', N'a' + CONVERT(NVARCHAR(10), t.depth + 1)),
                                             N'{P}', N'a' + CONVERT(NVARCHAR(10), t.depth))
                + N' AND ' + t.cond + N')' AS NVARCHAR(MAX)),
           CAST(t.obj_path + CONVERT(NVARCHAR(20), f.child_obj) + N'/' AS NVARCHAR(MAX)),
           CAST(t.fk_path + N'  <-  ' + OBJECT_SCHEMA_NAME(f.child_obj) + N'.' + OBJECT_NAME(f.child_obj) AS NVARCHAR(MAX))
    FROM tree t
    JOIN fkj f ON f.parent_obj = t.obj
    WHERE CHARINDEX(N'/' + CONVERT(NVARCHAR(20), f.child_obj) + N'/', t.obj_path) = 0   -- no cycles
      AND t.depth < 15
)
INSERT #plan(depth, table_name, fk_name, fk_path, count_sql, delete_sql)
SELECT depth,
       QUOTENAME(OBJECT_SCHEMA_NAME(obj)) + N'.' + QUOTENAME(OBJECT_NAME(obj)),
       fk_name,
       fk_path,
       N'SELECT @n = COUNT_BIG(*) FROM ' + QUOTENAME(OBJECT_SCHEMA_NAME(obj)) + N'.' + QUOTENAME(OBJECT_NAME(obj))
         + N' a' + CONVERT(NVARCHAR(10), depth) + N' WHERE ' + cond + N';',
       N'DELETE a' + CONVERT(NVARCHAR(10), depth) + N' FROM ' + QUOTENAME(OBJECT_SCHEMA_NAME(obj)) + N'.' + QUOTENAME(OBJECT_NAME(obj))
         + N' a' + CONVERT(NVARCHAR(10), depth) + N' WHERE ' + cond + N'; SET @n = @@ROWCOUNT;'
FROM tree
OPTION (MAXRECURSION 100);

/* ---------------------------------------------------------------------
   3. Dependent row counts (before delete)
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

SELECT depth AS [Level], table_name AS [Table], fk_name AS [Via FK],
       rows_matched AS [Rows matched], fk_path AS [Dependency path]
FROM #plan
ORDER BY depth, table_name;

/* ---------------------------------------------------------------------
   4. Delete (leaf first, parent last) inside one transaction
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
            checker_comments = N'Auto-rejected by script 072: obligation deleted.',
            updated_by       = 'system',
            updated_dt       = SYSUTCDATETIME()
        FROM GRAC_New.change_management cm
        WHERE cm.entity_type = N'obligations'
          AND cm.status IN ('Pending Approval', 'Sent Back')
          AND (cm.record_id IN (SELECT obligation_id FROM #obl)
               OR cm.applied_record_id IN (SELECT obligation_id FROM #obl));

        SELECT @@ROWCOUNT AS [Pending change requests auto-rejected];
    END;

    DECLARE c_del CURSOR LOCAL FAST_FORWARD FOR
        SELECT plan_id, delete_sql FROM #plan ORDER BY depth DESC, plan_id DESC;
    OPEN c_del;
    FETCH NEXT FROM c_del INTO @id, @sql;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @n = 0;
        EXEC sp_executesql @sql, N'@n BIGINT OUTPUT', @n = @n OUTPUT;
        UPDATE #plan SET rows_deleted = @n WHERE plan_id = @id;
        FETCH NEXT FROM c_del INTO @id, @sql;
    END;
    CLOSE c_del; DEALLOCATE c_del;

    IF EXISTS (SELECT 1 FROM GRAC_New.requirement_obligation WHERE obligation_id < @max_obligation_id)
        THROW 57202, 'Obligations still present after delete. Rolled back.', 1;

    SELECT depth AS [Level], table_name AS [Table], SUM(rows_deleted) AS [Rows deleted]
    FROM #plan
    GROUP BY depth, table_name
    ORDER BY depth DESC, table_name;

    IF @commit = 1
    BEGIN
        COMMIT TRANSACTION;
        PRINT 'COMMITTED. Obligations and dependent rows deleted.';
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
