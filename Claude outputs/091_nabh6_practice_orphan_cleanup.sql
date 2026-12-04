/* =====================================================================
   091_nabh6_practice_orphan_cleanup.sql

   WHY
   ---
   The NABH 6th Edition content (089) was removed from Control Management
   by the first version of 089's rollback AFTER an organisation had
   subscribed to it. Practice Management keeps its own copy of a
   subscribed release, and that copy has no foreign key to GRAC_New, so
   it was left behind pointing at records that no longer exist:
       1 subscription to a release that is gone
       639 organisation statements whose source is gone
       + the structure, obligations, practices and mappings copied with them

   This script removes that orphaned copy so NABH can be reloaded (089 +
   090) and the organisation can subscribe again cleanly.

   WHAT IT TOUCHES -- grac_practice only, one organisation, one release
   --------------------------------------------------------------------
   The orphaned subscription (a repository_subscription whose release_id
   no longer exists in GRAC_New.release) gives the organisation and the
   release. Starting rows ("roots"):
     R1  every grac_practice table with organization_id + release_id:
         rows of that organisation for that release
     R2  every repository-copy table (repository_copy_config.target_table):
         rows of that organisation, copied on/after the subscription,
         whose GRAC_New source id (structure node, statement, obligation,
         practice, evidence, control) no longer exists
     R3  organization_requirement: the organisation's Repository practices
         imported on/after the subscription whose repository practice no
         longer exists
   then every row that depends on those through a foreign key (found
   from the live foreign keys, like 072), deleted leaf first.

   The "copied on/after the subscription" rule matters: 083 deliberately
   left older ISO copies pointing at old GRAC_New ids. They are NOT
   touched -- only rows created for this NABH subscription are.

   Rows that refer to these copies without a foreign key (audit trace
   history) are left as history.

   HOW TO RUN
   ----------
     1. Backup first.
     2. Run as-is (@commit = 0): shows the organisation, the release and
        every table / row count it would delete, deletes inside a
        transaction, then ROLLS BACK. Read the grids.
     3. Set @commit = 1 and run again.
     4. Then run 089_nabh_6th_edition_load.sql (preview, then commit) and
        090_nabh6_statement_titles.sql, and raise the subscription request
        again from Practice Management.

   If more than one orphaned subscription exists, the script lists them
   and stops; set @organization_id / @release_id to pick one.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @commit          BIT    = 0;      -- 0 = preview + rollback, 1 = delete + commit
DECLARE @organization_id BIGINT = NULL;   -- leave NULL to detect
DECLARE @release_id      BIGINT = NULL;   -- leave NULL to detect

IF OBJECT_ID(N'grac_practice.repository_subscription', N'U') IS NULL
    THROW 59101, '091: grac_practice.repository_subscription not found -- run this on the GRAC database.', 1;

/* ---------------------------------------------------------------------
   1. The orphaned subscription
   --------------------------------------------------------------------- */
IF OBJECT_ID('tempdb..#orphan') IS NOT NULL DROP TABLE #orphan;
SELECT s.subscription_id, s.organization_id, s.release_id, s.artifact_id, s.entered_dt, s.status
INTO #orphan
FROM grac_practice.repository_subscription s
WHERE s.release_id IS NOT NULL
  AND NOT EXISTS (SELECT 1 FROM GRAC_New.release r WHERE r.release_id = s.release_id)
  AND (@organization_id IS NULL OR s.organization_id = @organization_id)
  AND (@release_id IS NULL OR s.release_id = @release_id);

SELECT o.subscription_id, o.organization_id, org.organization_code, org.organization_name,
       o.release_id AS missing_release_id, o.entered_dt AS subscribed_dt, o.status
FROM #orphan o
LEFT JOIN grac_practice.organization org ON org.organization_id = o.organization_id;

IF (SELECT COUNT(DISTINCT CONCAT(organization_id, '/', release_id)) FROM #orphan) = 0
BEGIN
    PRINT '091: no subscription points at a missing release. Nothing to do.';
    RETURN;
END
IF (SELECT COUNT(DISTINCT CONCAT(organization_id, '/', release_id)) FROM #orphan) > 1
    THROW 59102, '091: more than one orphaned subscription (see grid). Set @organization_id and @release_id to choose one.', 1;

SELECT TOP 1 @organization_id = organization_id, @release_id = release_id FROM #orphan;
DECLARE @since DATETIME2 = DATEADD(MINUTE, -10, (SELECT MIN(entered_dt) FROM #orphan));
DECLARE @o NVARCHAR(30) = CONVERT(NVARCHAR(30), @organization_id);
DECLARE @r NVARCHAR(30) = CONVERT(NVARCHAR(30), @release_id);
DECLARE @s NVARCHAR(40) = N'''' + CONVERT(NVARCHAR(30), @since, 126) + N'''';

/* ---------------------------------------------------------------------
   2. Roots
   --------------------------------------------------------------------- */
IF OBJECT_ID('tempdb..#roots') IS NOT NULL DROP TABLE #roots;
CREATE TABLE #roots(obj INT NOT NULL, rule_code NVARCHAR(10) NOT NULL, cond NVARCHAR(MAX) NOT NULL);

-- GRAC_New id columns a copy row may carry, and where each comes from.
DECLARE @idmap TABLE(col SYSNAME PRIMARY KEY, src NVARCHAR(200));
INSERT @idmap VALUES
 (N'structure_node_id',      N'GRAC_New.source_structure_node'),
 (N'framework_statement_id', N'GRAC_New.framework_statement'),
 (N'obligation_id',          N'GRAC_New.requirement_obligation'),
 (N'requirement_id',         N'GRAC_New.requirement'),
 (N'obligation_evidence_id', N'GRAC_New.requirement_obligation_evidence'),
 (N'control_id',             N'GRAC_New.control');

-- R1: organisation + release
INSERT #roots(obj, rule_code, cond)
SELECT t.object_id, N'R1', N'a0.[organization_id] = ' + @o + N' AND a0.[release_id] = ' + @r
FROM sys.tables t
WHERE t.schema_id = SCHEMA_ID(N'grac_practice')
  AND COL_LENGTH(N'grac_practice.' + t.name, N'organization_id') IS NOT NULL
  AND COL_LENGTH(N'grac_practice.' + t.name, N'release_id') IS NOT NULL;

-- R2: repository-copy tables, copied for this subscription, source gone
IF OBJECT_ID(N'grac_practice.repository_copy_config', N'U') IS NOT NULL
INSERT #roots(obj, rule_code, cond)
SELECT t.object_id, N'R2',
       N'a0.[organization_id] = ' + @o + N' AND a0.[copied_dt] >= ' + @s + N' AND ('
       + STUFF((SELECT N' OR (a0.' + QUOTENAME(m.col) + N' IS NOT NULL AND NOT EXISTS (SELECT 1 FROM ' + m.src
                       + N' g WHERE g.' + QUOTENAME(m.col) + N' = a0.' + QUOTENAME(m.col) + N'))'
                FROM @idmap m
                WHERE COL_LENGTH(N'grac_practice.' + t.name, m.col) IS NOT NULL
                FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 4, N'') + N')'
FROM sys.tables t
WHERE t.schema_id = SCHEMA_ID(N'grac_practice')
  AND t.name IN (SELECT target_table FROM grac_practice.repository_copy_config)
  AND COL_LENGTH(N'grac_practice.' + t.name, N'organization_id') IS NOT NULL
  AND COL_LENGTH(N'grac_practice.' + t.name, N'copied_dt') IS NOT NULL
  AND EXISTS (SELECT 1 FROM @idmap m WHERE COL_LENGTH(N'grac_practice.' + t.name, m.col) IS NOT NULL);

-- R3: imported Repository practices whose repository practice is gone
IF OBJECT_ID(N'grac_practice.organization_requirement', N'U') IS NOT NULL
INSERT #roots(obj, rule_code, cond)
VALUES (OBJECT_ID(N'grac_practice.organization_requirement'), N'R3',
        N'a0.[organization_id] = ' + @o + N' AND a0.[origin_type] = N''Repository'' AND a0.[entered_dt] >= ' + @s
        + N' AND a0.[repository_requirement_id] IS NOT NULL'
        + N' AND NOT EXISTS (SELECT 1 FROM GRAC_New.requirement g WHERE g.requirement_id = a0.[repository_requirement_id])');

/* ---------------------------------------------------------------------
   3. Delete plan from the live foreign keys (as 072)
   --------------------------------------------------------------------- */
IF OBJECT_ID('tempdb..#plan') IS NOT NULL DROP TABLE #plan;
CREATE TABLE #plan(
    plan_id      INT IDENTITY(1,1) PRIMARY KEY,
    depth        INT            NOT NULL,
    obj          INT            NOT NULL,
    table_name   NVARCHAR(300)  NOT NULL,
    rule_code    NVARCHAR(10)   NOT NULL,
    fk_name      SYSNAME        NULL,
    fk_path      NVARCHAR(MAX)  NOT NULL,
    count_sql    NVARCHAR(MAX)  NOT NULL,
    delete_sql   NVARCHAR(MAX)  NOT NULL,
    order_depth  INT            NULL,
    rows_matched BIGINT         NULL,
    rows_deleted BIGINT         NULL);

;WITH fkj AS (
    SELECT fk.name AS fk_name, fk.parent_object_id AS child_obj, fk.referenced_object_id AS parent_obj,
           STUFF((SELECT N' AND {C}.' + QUOTENAME(cc.name) + N' = {P}.' + QUOTENAME(pc.name)
                  FROM sys.foreign_key_columns k
                  JOIN sys.columns cc ON cc.object_id = k.parent_object_id     AND cc.column_id = k.parent_column_id
                  JOIN sys.columns pc ON pc.object_id = k.referenced_object_id AND pc.column_id = k.referenced_column_id
                  WHERE k.constraint_object_id = fk.object_id
                  ORDER BY k.constraint_column_id
                  FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), 1, 5, N'') AS join_tpl
    FROM sys.foreign_keys fk
    WHERE fk.parent_object_id <> fk.referenced_object_id
),
tree AS (
    SELECT 0 AS depth, r.obj, r.rule_code, CAST(NULL AS SYSNAME) AS fk_name,
           CAST(r.cond AS NVARCHAR(MAX)) AS cond,
           CAST(N'/' + CONVERT(NVARCHAR(20), r.obj) + N'/' AS NVARCHAR(MAX)) AS obj_path,
           CAST(OBJECT_SCHEMA_NAME(r.obj) + N'.' + OBJECT_NAME(r.obj) + N' [' + r.rule_code + N']' AS NVARCHAR(MAX)) AS fk_path
    FROM #roots r
    UNION ALL
    SELECT t.depth + 1, f.child_obj, t.rule_code, f.fk_name,
           CAST(N'EXISTS (SELECT 1 FROM ' + QUOTENAME(OBJECT_SCHEMA_NAME(t.obj)) + N'.' + QUOTENAME(OBJECT_NAME(t.obj))
                + N' a' + CONVERT(NVARCHAR(10), t.depth) + N' WHERE '
                + REPLACE(REPLACE(f.join_tpl, N'{C}', N'a' + CONVERT(NVARCHAR(10), t.depth + 1)),
                                             N'{P}', N'a' + CONVERT(NVARCHAR(10), t.depth))
                + N' AND ' + t.cond + N')' AS NVARCHAR(MAX)),
           CAST(t.obj_path + CONVERT(NVARCHAR(20), f.child_obj) + N'/' AS NVARCHAR(MAX)),
           CAST(t.fk_path + N'  <-  ' + OBJECT_SCHEMA_NAME(f.child_obj) + N'.' + OBJECT_NAME(f.child_obj) AS NVARCHAR(MAX))
    FROM tree t
    JOIN fkj f ON f.parent_obj = t.obj
    WHERE CHARINDEX(N'/' + CONVERT(NVARCHAR(20), f.child_obj) + N'/', t.obj_path) = 0
      AND t.depth < 12
)
INSERT #plan(depth, obj, table_name, rule_code, fk_name, fk_path, count_sql, delete_sql)
SELECT depth, obj,
       QUOTENAME(OBJECT_SCHEMA_NAME(obj)) + N'.' + QUOTENAME(OBJECT_NAME(obj)),
       rule_code, fk_name, fk_path,
       N'SELECT @n = COUNT_BIG(*) FROM ' + QUOTENAME(OBJECT_SCHEMA_NAME(obj)) + N'.' + QUOTENAME(OBJECT_NAME(obj))
         + N' a' + CONVERT(NVARCHAR(10), depth) + N' WHERE ' + cond + N';',
       N'DELETE a' + CONVERT(NVARCHAR(10), depth) + N' FROM ' + QUOTENAME(OBJECT_SCHEMA_NAME(obj)) + N'.' + QUOTENAME(OBJECT_NAME(obj))
         + N' a' + CONVERT(NVARCHAR(10), depth) + N' WHERE ' + cond + N'; SET @n = @@ROWCOUNT;'
FROM tree
OPTION (MAXRECURSION 100);

-- A table reached at several depths (it can be a root AND a child of
-- another root) is deleted at its deepest position, so children always
-- go before parents.
UPDATE p SET order_depth = d.max_depth
FROM #plan p JOIN (SELECT obj, MAX(depth) AS max_depth FROM #plan GROUP BY obj) d ON d.obj = p.obj;

-- Never touch the organisation itself or its people.
IF EXISTS (SELECT 1 FROM #plan WHERE obj IN (OBJECT_ID(N'grac_practice.organization'), OBJECT_ID(N'grac_practice.organization_employee')))
    THROW 59103, '091: the plan reached grac_practice.organization or organization_employee. Stopped; nothing deleted.', 1;

/* ---------------------------------------------------------------------
   4. What would be deleted
   --------------------------------------------------------------------- */
DECLARE @id INT, @sql NVARCHAR(MAX), @n BIGINT;
DECLARE c_cnt CURSOR LOCAL FAST_FORWARD FOR SELECT plan_id, count_sql FROM #plan;
OPEN c_cnt; FETCH NEXT FROM c_cnt INTO @id, @sql;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @n = NULL;
    EXEC sp_executesql @sql, N'@n BIGINT OUTPUT', @n = @n OUTPUT;
    UPDATE #plan SET rows_matched = @n WHERE plan_id = @id;
    FETCH NEXT FROM c_cnt INTO @id, @sql;
END
CLOSE c_cnt; DEALLOCATE c_cnt;

SELECT table_name AS [Table], MAX(rows_matched) AS [Rows (largest path)],
       MIN(rule_code) + CASE WHEN MIN(rule_code) <> MAX(rule_code) THEN N',' + MAX(rule_code) ELSE N'' END AS [Reached by]
FROM #plan WHERE rows_matched > 0
GROUP BY table_name
ORDER BY MAX(order_depth) DESC, table_name;

SELECT depth AS [Level], table_name AS [Table], rows_matched AS [Rows], fk_path AS [Dependency path]
FROM #plan WHERE rows_matched > 0
ORDER BY depth, table_name;

/* ---------------------------------------------------------------------
   5. Delete, leaf first, in one transaction
   --------------------------------------------------------------------- */
BEGIN TRY
    BEGIN TRANSACTION;

    DECLARE c_del CURSOR LOCAL FAST_FORWARD FOR
        SELECT plan_id, delete_sql FROM #plan WHERE rows_matched > 0 ORDER BY order_depth DESC, depth DESC, plan_id DESC;
    OPEN c_del; FETCH NEXT FROM c_del INTO @id, @sql;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @n = 0;
        EXEC sp_executesql @sql, N'@n BIGINT OUTPUT', @n = @n OUTPUT;
        UPDATE #plan SET rows_deleted = @n WHERE plan_id = @id;
        FETCH NEXT FROM c_del INTO @id, @sql;
    END
    CLOSE c_del; DEALLOCATE c_del;

    IF EXISTS (SELECT 1 FROM grac_practice.repository_subscription s
               WHERE s.organization_id = @organization_id AND s.release_id = @release_id)
        THROW 59104, '091: the orphaned subscription is still present after the delete. Rolled back.', 1;

    SELECT table_name AS [Table], SUM(rows_deleted) AS [Rows deleted]
    FROM #plan WHERE rows_deleted > 0
    GROUP BY table_name ORDER BY table_name;

    -- After: nothing of this organisation should still point at the missing release.
    SELECT 'Org statements whose source is missing (this organisation)' AS [Check], COUNT(*) AS [Rows]
    FROM grac_practice.organization_framework_statements o
    WHERE o.organization_id = @organization_id
      AND o.release_id = @release_id;

    IF @commit = 1
    BEGIN
        COMMIT TRANSACTION;
        PRINT '091: COMMITTED. Orphaned NABH copy removed. Next: run 089, then 090, then raise the subscription request again.';
    END
    ELSE
    BEGIN
        ROLLBACK TRANSACTION;
        PRINT '091: PREVIEW only -- rolled back. Review the grids, then set @commit = 1.';
    END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
