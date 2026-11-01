/* =====================================================================
   075_copy_framework_content_between_dbs.sql

   Replace one framework's content in THIS database with a copy taken
   from another database on the same SQL Server instance.

   Typical use:  run in  [grac_demo],  source = [grac_newphase_uat].

   WHAT IS REPLACED (target artifact only)
   ---------------------------------------
       release                    every release of the target artifact
       statement_classification   per release
       source_structure_node      the whole tree, every release
       framework_statement        every statement in those releases

   The artifact row itself is kept (same artifact_id), as is everything
   shared: Practices, Controls, Obligation masters, users, etc.

   WHAT HAPPENS TO MAPPINGS IN THE TARGET
   --------------------------------------
   Rows in other tables that point at the old releases / classifications /
   nodes / statements (Practice <-> Statement, Obligation <-> Statement,
   Practice <-> Obligation <-> Release, Control maps, applicability rules,
   ...) are found from the live foreign keys and RE-POINTED to the newly
   copied rows when a matching row exists, matched by natural key:

       release          version_no
       classification   release version + classification_code
       node             release version + full node_reference path
       statement        node key + statement_reference

   Mapping rows whose old row has NO match in the copied content are
   removed (NOT NULL FK) or unlinked to NULL (nullable FK, e.g. the legacy
   requirement_obligation.release_id) - masters are never deleted.
   The report lists how many rows were re-pointed / unlinked / removed.

   HOW TO RUN
   ----------
   1. TAKE A BACKUP of the target database.
   2. Connect to the TARGET database (grac_demo) and check the
      Configuration block below.
   3. Run with @apply = 0 (default): everything is executed inside a
      transaction, the full report is shown, then it is ROLLED BACK.
   4. Check the report, set @apply = 1 and run again to COMMIT.

   Any error rolls the whole transaction back - nothing is half-copied.
   Columns are copied by name (columns present in both databases);
   identity values are new in the target.
   ===================================================================== */
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID('tempdb..##gc_release') IS NOT NULL DROP TABLE ##gc_release;
IF OBJECT_ID('tempdb..##gc_class')   IS NOT NULL DROP TABLE ##gc_class;
IF OBJECT_ID('tempdb..##gc_node')    IS NOT NULL DROP TABLE ##gc_node;
IF OBJECT_ID('tempdb..##gc_stmt')    IS NOT NULL DROP TABLE ##gc_stmt;
IF OBJECT_ID('tempdb..#cols')        IS NOT NULL DROP TABLE #cols;
IF OBJECT_ID('tempdb..#srccols')     IS NOT NULL DROP TABLE #srccols;
IF OBJECT_ID('tempdb..#m_release')   IS NOT NULL DROP TABLE #m_release;
IF OBJECT_ID('tempdb..#m_class')     IS NOT NULL DROP TABLE #m_class;
IF OBJECT_ID('tempdb..#m_node')      IS NOT NULL DROP TABLE #m_node;
IF OBJECT_ID('tempdb..#m_stmt')      IS NOT NULL DROP TABLE #m_stmt;
IF OBJECT_ID('tempdb..#o_release')   IS NOT NULL DROP TABLE #o_release;
IF OBJECT_ID('tempdb..#o_class')     IS NOT NULL DROP TABLE #o_class;
IF OBJECT_ID('tempdb..#o_node')      IS NOT NULL DROP TABLE #o_node;
IF OBJECT_ID('tempdb..#o_stmt')      IS NOT NULL DROP TABLE #o_stmt;
IF OBJECT_ID('tempdb..#x_release')   IS NOT NULL DROP TABLE #x_release;
IF OBJECT_ID('tempdb..#x_class')     IS NOT NULL DROP TABLE #x_class;
IF OBJECT_ID('tempdb..#x_node')      IS NOT NULL DROP TABLE #x_node;
IF OBJECT_ID('tempdb..#x_stmt')      IS NOT NULL DROP TABLE #x_stmt;
IF OBJECT_ID('tempdb..#deps')        IS NOT NULL DROP TABLE #deps;
IF OBJECT_ID('tempdb..#plan')        IS NOT NULL DROP TABLE #plan;
IF OBJECT_ID('tempdb..#report')      IS NOT NULL DROP TABLE #report;
GO

/* ---------------------------------------------------------------
   Configuration
   --------------------------------------------------------------- */
DECLARE @source_db           SYSNAME = N'grac_newphase_uat';  -- copy FROM this database
DECLARE @source_artifact_id  BIGINT  = 3;                     -- artifact_id in the SOURCE db
DECLARE @target_artifact_id  BIGINT  = 3;                     -- artifact_id in THIS (target) db
DECLARE @require_same_code   BIT     = 1;  -- 1 = abort if the two artifact_codes differ
DECLARE @apply               BIT     = 0;  -- 0 = dry run (rollback), 1 = commit

DECLARE @sql NVARCHAR(MAX), @src NVARCHAR(300), @error NVARCHAR(4000), @n BIGINT, @loop INT;
DECLARE @src_code NVARCHAR(100), @tgt_code NVARCHAR(100), @src_name NVARCHAR(300), @tgt_name NVARCHAR(300);
DECLARE @ins NVARCHAR(MAX), @val NVARCHAR(MAX);
DECLARE @c_release NVARCHAR(MAX), @c_class NVARCHAR(MAX), @c_node NVARCHAR(MAX), @c_stmt NVARCHAR(MAX);
DECLARE @child NVARCHAR(400), @col SYSNAME, @kind NVARCHAR(10), @nullable BIT;
DECLARE @pid INT, @ptable NVARCHAR(300), @paction NVARCHAR(10);

BEGIN TRY
    /* ---------------- Preflight ---------------- */
    IF DB_ID(@source_db) IS NULL
        THROW 57501, 'Source database not found on this instance. Check @source_db.', 1;
    IF DB_NAME() = @source_db
        THROW 57502, 'This script must run in the TARGET database (e.g. grac_demo), not in the source.', 1;

    SET @src = QUOTENAME(@source_db) + N'.GRAC_New.';

    SET @sql = N'SELECT @c = artifact_code, @nm = artifact_name FROM ' + @src + N'artifact WHERE artifact_id = @id;';
    EXEC sp_executesql @sql, N'@id BIGINT, @c NVARCHAR(100) OUTPUT, @nm NVARCHAR(300) OUTPUT',
         @id = @source_artifact_id, @c = @src_code OUTPUT, @nm = @src_name OUTPUT;
    SELECT @tgt_code = artifact_code, @tgt_name = artifact_name FROM GRAC_New.artifact WHERE artifact_id = @target_artifact_id;

    IF @src_code IS NULL THROW 57503, 'Source artifact not found. Check @source_artifact_id.', 1;
    IF @tgt_code IS NULL THROW 57504, 'Target artifact not found in this database. Check @target_artifact_id.', 1;
    IF @require_same_code = 1 AND @src_code <> @tgt_code
    BEGIN
        SET @error = CONCAT(N'Artifact codes differ: source ', @source_artifact_id, N' = ''', @src_code, N''' (', @src_name,
                            N'), target ', @target_artifact_id, N' = ''', @tgt_code, N''' (', @tgt_name,
                            N'). Fix the ids, or set @require_same_code = 0 if this is intended. Nothing was changed.');
        THROW 57505, @error, 1;
    END

    PRINT CONCAT(N'075: copy ', @source_db, N' artifact ', @source_artifact_id, N' (', @src_code, N')  ->  ',
                 DB_NAME(), N' artifact ', @target_artifact_id, N' (', @tgt_code, N')  | ',
                 CASE WHEN @apply = 1 THEN N'APPLY' ELSE N'DRY RUN' END);

    /* Only these FK columns on the four content tables are understood.
       Anything else (added by a later migration) would be copied as a raw
       id from another database, so stop instead. */
    IF EXISTS (
        SELECT 1
        FROM sys.foreign_key_columns k
        JOIN sys.columns c ON c.object_id = k.parent_object_id AND c.column_id = k.parent_column_id
        WHERE k.parent_object_id IN (OBJECT_ID('GRAC_New.release'), OBJECT_ID('GRAC_New.statement_classification'),
                                     OBJECT_ID('GRAC_New.source_structure_node'), OBJECT_ID('GRAC_New.framework_statement'))
          AND NOT (
               (k.parent_object_id = OBJECT_ID('GRAC_New.release')                  AND c.name IN ('artifact_id'))
            OR (k.parent_object_id = OBJECT_ID('GRAC_New.statement_classification') AND c.name IN ('release_id'))
            OR (k.parent_object_id = OBJECT_ID('GRAC_New.source_structure_node')    AND c.name IN ('release_id','parent_node_id'))
            OR (k.parent_object_id = OBJECT_ID('GRAC_New.framework_statement')      AND c.name IN ('release_id','structure_node_id','classification_id'))))
    BEGIN
        SELECT OBJECT_NAME(k.parent_object_id) [Table], c.name [FK column], OBJECT_NAME(k.referenced_object_id) [References]
        FROM sys.foreign_key_columns k
        JOIN sys.columns c ON c.object_id = k.parent_object_id AND c.column_id = k.parent_column_id
        WHERE k.parent_object_id IN (OBJECT_ID('GRAC_New.release'), OBJECT_ID('GRAC_New.statement_classification'),
                                     OBJECT_ID('GRAC_New.source_structure_node'), OBJECT_ID('GRAC_New.framework_statement'));
        THROW 57506, 'Content tables have foreign key columns this script does not know how to remap. See the grid. Nothing was changed.', 1;
    END

    /* ---------------- Common columns (by name) ---------------- */
    CREATE TABLE #srccols(tbl SYSNAME, col SYSNAME);
    SET @sql = N'SELECT t.name, c.name
      FROM ' + QUOTENAME(@source_db) + N'.sys.columns c
      JOIN ' + QUOTENAME(@source_db) + N'.sys.tables  t ON t.object_id = c.object_id
      JOIN ' + QUOTENAME(@source_db) + N'.sys.schemas s ON s.schema_id = t.schema_id
      WHERE s.name = N''GRAC_New'' AND c.is_computed = 0
        AND t.name IN (N''release'', N''statement_classification'', N''source_structure_node'', N''framework_statement'');';
    INSERT #srccols EXEC sp_executesql @sql;

    SELECT t.name tbl, c.name col, c.column_id ord, c.is_identity is_id
    INTO #cols
    FROM sys.columns c
    JOIN sys.tables t ON t.object_id = c.object_id
    WHERE t.schema_id = SCHEMA_ID('GRAC_New') AND c.is_computed = 0
      AND t.name IN (N'release', N'statement_classification', N'source_structure_node', N'framework_statement')
      AND EXISTS (SELECT 1 FROM #srccols s WHERE s.tbl = t.name AND s.col = c.name);

    IF (SELECT COUNT(DISTINCT tbl) FROM #cols WHERE is_id = 1) <> 4
        THROW 57507, 'Identity key column missing in one of the content tables in source or target. Nothing was changed.', 1;

    /* Columns that exist only in the target get their default value. */
    SELECT t.name [Table], c.name [Column only in TARGET - gets its default]
    FROM sys.columns c JOIN sys.tables t ON t.object_id = c.object_id
    WHERE t.schema_id = SCHEMA_ID('GRAC_New') AND c.is_computed = 0
      AND t.name IN (N'release', N'statement_classification', N'source_structure_node', N'framework_statement')
      AND NOT EXISTS (SELECT 1 FROM #srccols s WHERE s.tbl = t.name AND s.col = c.name);

    SELECT @c_release = STRING_AGG(CONVERT(NVARCHAR(MAX), QUOTENAME(col)), N',') WITHIN GROUP (ORDER BY ord) FROM #cols WHERE tbl = N'release';
    SELECT @c_class   = STRING_AGG(CONVERT(NVARCHAR(MAX), QUOTENAME(col)), N',') WITHIN GROUP (ORDER BY ord) FROM #cols WHERE tbl = N'statement_classification';
    SELECT @c_node    = STRING_AGG(CONVERT(NVARCHAR(MAX), QUOTENAME(col)), N',') WITHIN GROUP (ORDER BY ord) FROM #cols WHERE tbl = N'source_structure_node';
    SELECT @c_stmt    = STRING_AGG(CONVERT(NVARCHAR(MAX), QUOTENAME(col)), N',') WITHIN GROUP (ORDER BY ord) FROM #cols WHERE tbl = N'framework_statement';

    /* ---------------- Stage the source rows ---------------- */
    SET @sql = N'SELECT ' + @c_release + N' INTO ##gc_release FROM ' + @src + N'release WHERE artifact_id = @a;
      SELECT ' + @c_class + N' INTO ##gc_class FROM ' + @src + N'statement_classification
        WHERE release_id IN (SELECT release_id FROM ##gc_release);
      SELECT ' + @c_node + N' INTO ##gc_node FROM ' + @src + N'source_structure_node
        WHERE release_id IN (SELECT release_id FROM ##gc_release);
      SELECT ' + @c_stmt + N' INTO ##gc_stmt FROM ' + @src + N'framework_statement
        WHERE release_id IN (SELECT release_id FROM ##gc_release)
           OR structure_node_id IN (SELECT structure_node_id FROM ##gc_node);';
    EXEC sp_executesql @sql, N'@a BIGINT', @a = @source_artifact_id;

    IF NOT EXISTS (SELECT 1 FROM ##gc_release)
        THROW 57508, 'The source artifact has no releases. Nothing to copy.', 1;

    CREATE TABLE #report(seq INT IDENTITY PRIMARY KEY, step NVARCHAR(60), table_name NVARCHAR(200), detail NVARCHAR(400), rows_count BIGINT);
    INSERT #report(step, table_name, detail, rows_count)
    SELECT N'1 source', N'release', @source_db, COUNT_BIG(*) FROM ##gc_release UNION ALL
    SELECT N'1 source', N'statement_classification', @source_db, COUNT_BIG(*) FROM ##gc_class UNION ALL
    SELECT N'1 source', N'source_structure_node', @source_db, COUNT_BIG(*) FROM ##gc_node UNION ALL
    SELECT N'1 source', N'framework_statement', @source_db, COUNT_BIG(*) FROM ##gc_stmt;

    BEGIN TRANSACTION;

    /* ---------------- 1. Old target rows + natural keys ---------------- */
    SELECT release_id old_id, version_no INTO #o_release FROM GRAC_New.release WHERE artifact_id = @target_artifact_id;

    SELECT c.statement_classification_id old_id, r.version_no, c.classification_code
      INTO #o_class
      FROM GRAC_New.statement_classification c JOIN #o_release r ON r.old_id = c.release_id;

    ;WITH p AS (
        SELECT n.structure_node_id id, r.version_no, CAST(n.node_reference AS NVARCHAR(MAX)) path
        FROM GRAC_New.source_structure_node n JOIN #o_release r ON r.old_id = n.release_id
        WHERE n.parent_node_id IS NULL
        UNION ALL
        SELECT n.structure_node_id, p.version_no, CAST(p.path + N' > ' + n.node_reference AS NVARCHAR(MAX))
        FROM GRAC_New.source_structure_node n JOIN p ON n.parent_node_id = p.id)
    SELECT id old_id, version_no, path INTO #o_node FROM p OPTION (MAXRECURSION 200);

    -- Nodes not reachable from a root (broken parent chain) are still deleted.
    INSERT #o_node(old_id, version_no, path)
    SELECT n.structure_node_id, r.version_no, CONCAT(N'#orphan#', n.structure_node_id)
    FROM GRAC_New.source_structure_node n JOIN #o_release r ON r.old_id = n.release_id
    WHERE NOT EXISTS (SELECT 1 FROM #o_node o WHERE o.old_id = n.structure_node_id);

    SELECT fs.framework_statement_id old_id, fs.structure_node_id old_node_id, fs.statement_reference
      INTO #o_stmt
      FROM GRAC_New.framework_statement fs
      WHERE fs.release_id IN (SELECT old_id FROM #o_release)
         OR fs.structure_node_id IN (SELECT old_id FROM #o_node);

    INSERT #report(step, table_name, detail, rows_count)
    SELECT N'2 target before', N'release', DB_NAME(), COUNT_BIG(*) FROM #o_release UNION ALL
    SELECT N'2 target before', N'statement_classification', DB_NAME(), COUNT_BIG(*) FROM #o_class UNION ALL
    SELECT N'2 target before', N'source_structure_node', DB_NAME(), COUNT_BIG(*) FROM #o_node UNION ALL
    SELECT N'2 target before', N'framework_statement', DB_NAME(), COUNT_BIG(*) FROM #o_stmt;

    -- Free the version numbers held by uq_cm_release(artifact_id, version_no);
    -- the old releases are deleted at step 6.
    UPDATE r SET version_no = LEFT(CONCAT(N'~old', r.release_id, N'~', r.version_no), 80)
    FROM GRAC_New.release r JOIN #o_release o ON o.old_id = r.release_id;

    /* ---------------- 2. Insert the copied rows ---------------- */
    CREATE TABLE #m_release(src_id BIGINT PRIMARY KEY, new_id BIGINT NOT NULL);
    CREATE TABLE #m_class  (src_id BIGINT PRIMARY KEY, new_id BIGINT NOT NULL);
    CREATE TABLE #m_node   (src_id BIGINT PRIMARY KEY, new_id BIGINT NOT NULL);
    CREATE TABLE #m_stmt   (src_id BIGINT PRIMARY KEY, new_id BIGINT NOT NULL);

    -- release
    SELECT @ins = STRING_AGG(CONVERT(NVARCHAR(MAX), QUOTENAME(col)), N',') WITHIN GROUP (ORDER BY ord),
           @val = STRING_AGG(CONVERT(NVARCHAR(MAX), CASE col WHEN N'artifact_id' THEN N'@ta' ELSE N's.' + QUOTENAME(col) END), N',') WITHIN GROUP (ORDER BY ord)
    FROM #cols WHERE tbl = N'release' AND is_id = 0;
    SET @sql = N'MERGE GRAC_New.release AS t USING ##gc_release AS s ON 1 = 0
      WHEN NOT MATCHED THEN INSERT (' + @ins + N') VALUES (' + @val + N')
      OUTPUT s.release_id, inserted.release_id INTO #m_release(src_id, new_id);';
    EXEC sp_executesql @sql, N'@ta BIGINT', @ta = @target_artifact_id;

    -- statement_classification
    SELECT @ins = STRING_AGG(CONVERT(NVARCHAR(MAX), QUOTENAME(col)), N',') WITHIN GROUP (ORDER BY ord),
           @val = STRING_AGG(CONVERT(NVARCHAR(MAX), CASE col WHEN N'release_id' THEN N's.__new_release' ELSE N's.' + QUOTENAME(col) END), N',') WITHIN GROUP (ORDER BY ord)
    FROM #cols WHERE tbl = N'statement_classification' AND is_id = 0;
    SET @sql = N'MERGE GRAC_New.statement_classification AS t
      USING (SELECT g.*, mr.new_id __new_release FROM ##gc_class g JOIN #m_release mr ON mr.src_id = g.release_id) AS s ON 1 = 0
      WHEN NOT MATCHED THEN INSERT (' + @ins + N') VALUES (' + @val + N')
      OUTPUT s.statement_classification_id, inserted.statement_classification_id INTO #m_class(src_id, new_id);';
    EXEC sp_executesql @sql;

    -- source_structure_node, one level at a time (parents first)
    SELECT @ins = STRING_AGG(CONVERT(NVARCHAR(MAX), QUOTENAME(col)), N',') WITHIN GROUP (ORDER BY ord),
           @val = STRING_AGG(CONVERT(NVARCHAR(MAX), CASE col WHEN N'release_id'     THEN N's.__new_release'
                                                             WHEN N'parent_node_id' THEN N's.__new_parent'
                                                             ELSE N's.' + QUOTENAME(col) END), N',') WITHIN GROUP (ORDER BY ord)
    FROM #cols WHERE tbl = N'source_structure_node' AND is_id = 0;
    SET @sql = N'MERGE GRAC_New.source_structure_node AS t
      USING (SELECT g.*, mr.new_id __new_release, mp.new_id __new_parent
             FROM ##gc_node g
             JOIN #m_release mr ON mr.src_id = g.release_id
             LEFT JOIN #m_node mp ON mp.src_id = g.parent_node_id
             WHERE NOT EXISTS (SELECT 1 FROM #m_node x WHERE x.src_id = g.structure_node_id)
               AND (g.parent_node_id IS NULL OR mp.new_id IS NOT NULL)) AS s ON 1 = 0
      WHEN NOT MATCHED THEN INSERT (' + @ins + N') VALUES (' + @val + N')
      OUTPUT s.structure_node_id, inserted.structure_node_id INTO #m_node(src_id, new_id);
      SET @cnt = @@ROWCOUNT;';
    SET @loop = 0;
    WHILE 1 = 1
    BEGIN
        SET @n = 0;
        EXEC sp_executesql @sql, N'@cnt BIGINT OUTPUT', @cnt = @n OUTPUT;
        SET @loop += 1;
        IF @n = 0 OR @loop > 100 BREAK;
    END
    IF (SELECT COUNT(*) FROM #m_node) <> (SELECT COUNT(*) FROM ##gc_node)
        THROW 57509, 'Some source structure nodes could not be copied (parent outside the artifact, or a cycle). Rolled back.', 1;

    -- framework_statement
    SELECT @ins = STRING_AGG(CONVERT(NVARCHAR(MAX), QUOTENAME(col)), N',') WITHIN GROUP (ORDER BY ord),
           @val = STRING_AGG(CONVERT(NVARCHAR(MAX), CASE col WHEN N'release_id'        THEN N's.__new_release'
                                                             WHEN N'structure_node_id' THEN N's.__new_node'
                                                             WHEN N'classification_id' THEN N's.__new_class'
                                                             ELSE N's.' + QUOTENAME(col) END), N',') WITHIN GROUP (ORDER BY ord)
    FROM #cols WHERE tbl = N'framework_statement' AND is_id = 0;
    SET @sql = N'MERGE GRAC_New.framework_statement AS t
      USING (SELECT g.*, mr.new_id __new_release, mn.new_id __new_node, mc.new_id __new_class
             FROM ##gc_stmt g
             JOIN #m_release mr ON mr.src_id = g.release_id
             JOIN #m_node    mn ON mn.src_id = g.structure_node_id
             LEFT JOIN #m_class mc ON mc.src_id = g.classification_id) AS s ON 1 = 0
      WHEN NOT MATCHED THEN INSERT (' + @ins + N') VALUES (' + @val + N')
      OUTPUT s.framework_statement_id, inserted.framework_statement_id INTO #m_stmt(src_id, new_id);';
    EXEC sp_executesql @sql;
    IF (SELECT COUNT(*) FROM #m_stmt) <> (SELECT COUNT(*) FROM ##gc_stmt)
        THROW 57510, 'Some source statements could not be copied (release or node outside the artifact). Rolled back.', 1;

    INSERT #report(step, table_name, detail, rows_count)
    SELECT N'3 copied in', N'release', NULL, COUNT_BIG(*) FROM #m_release UNION ALL
    SELECT N'3 copied in', N'statement_classification', NULL, COUNT_BIG(*) FROM #m_class UNION ALL
    SELECT N'3 copied in', N'source_structure_node', NULL, COUNT_BIG(*) FROM #m_node UNION ALL
    SELECT N'3 copied in', N'framework_statement', NULL, COUNT_BIG(*) FROM #m_stmt;

    /* ---------------- 3. Old -> new id maps by natural key ---------------- */
    SELECT o.old_id, r.release_id new_id
      INTO #x_release
      FROM #o_release o
      JOIN GRAC_New.release r ON r.artifact_id = @target_artifact_id AND r.version_no = o.version_no
      JOIN #m_release m ON m.new_id = r.release_id;

    SELECT o.old_id, c.statement_classification_id new_id
      INTO #x_class
      FROM #o_class o
      JOIN GRAC_New.release r ON r.artifact_id = @target_artifact_id AND r.version_no = o.version_no
      JOIN #m_release m ON m.new_id = r.release_id
      JOIN GRAC_New.statement_classification c ON c.release_id = r.release_id AND c.classification_code = o.classification_code;

    ;WITH p AS (
        SELECT n.structure_node_id id, r.version_no, CAST(n.node_reference AS NVARCHAR(MAX)) path
        FROM GRAC_New.source_structure_node n
        JOIN GRAC_New.release r ON r.release_id = n.release_id
        JOIN #m_release m ON m.new_id = r.release_id
        WHERE n.parent_node_id IS NULL
        UNION ALL
        SELECT n.structure_node_id, p.version_no, CAST(p.path + N' > ' + n.node_reference AS NVARCHAR(MAX))
        FROM GRAC_New.source_structure_node n JOIN p ON n.parent_node_id = p.id)
    SELECT o.old_id, p.id new_id
      INTO #x_node
      FROM #o_node o JOIN p ON p.version_no = o.version_no AND p.path = o.path
      OPTION (MAXRECURSION 200);

    SELECT o.old_id, fs.framework_statement_id new_id
      INTO #x_stmt
      FROM #o_stmt o
      JOIN #x_node xn ON xn.old_id = o.old_node_id
      JOIN GRAC_New.framework_statement fs ON fs.structure_node_id = xn.new_id AND fs.statement_reference = o.statement_reference
      JOIN #m_stmt m ON m.new_id = fs.framework_statement_id;

    INSERT #report(step, table_name, detail, rows_count)
    SELECT N'4 matched old->new', N'release', N'by version_no', COUNT_BIG(*) FROM #x_release UNION ALL
    SELECT N'4 matched old->new', N'statement_classification', N'by version + code', COUNT_BIG(*) FROM #x_class UNION ALL
    SELECT N'4 matched old->new', N'source_structure_node', N'by version + reference path', COUNT_BIG(*) FROM #x_node UNION ALL
    SELECT N'4 matched old->new', N'framework_statement', N'by node + statement_reference', COUNT_BIG(*) FROM #x_stmt;

    /* ---------------- 4. Re-point dependent rows ----------------
       Every single-column FK from a table OUTSIDE the four content tables
       into one of them. */
    SELECT fk.name fk_name,
           QUOTENAME(OBJECT_SCHEMA_NAME(fk.parent_object_id)) + N'.' + QUOTENAME(OBJECT_NAME(fk.parent_object_id)) child_table,
           c.name child_col, c.is_nullable,
           CASE fk.referenced_object_id
                WHEN OBJECT_ID('GRAC_New.release')                  THEN N'release'
                WHEN OBJECT_ID('GRAC_New.statement_classification') THEN N'class'
                WHEN OBJECT_ID('GRAC_New.source_structure_node')    THEN N'node'
                ELSE N'stmt' END ref_kind,
           fk.parent_object_id child_obj
    INTO #deps
    FROM sys.foreign_keys fk
    JOIN sys.foreign_key_columns k ON k.constraint_object_id = fk.object_id
    JOIN sys.columns c ON c.object_id = k.parent_object_id AND c.column_id = k.parent_column_id
    WHERE fk.referenced_object_id IN (OBJECT_ID('GRAC_New.release'), OBJECT_ID('GRAC_New.statement_classification'),
                                      OBJECT_ID('GRAC_New.source_structure_node'), OBJECT_ID('GRAC_New.framework_statement'))
      AND fk.parent_object_id NOT IN (OBJECT_ID('GRAC_New.release'), OBJECT_ID('GRAC_New.statement_classification'),
                                      OBJECT_ID('GRAC_New.source_structure_node'), OBJECT_ID('GRAC_New.framework_statement'))
      AND (SELECT COUNT(*) FROM sys.foreign_key_columns k2 WHERE k2.constraint_object_id = fk.object_id) = 1;

    DECLARE c_dep CURSOR LOCAL FAST_FORWARD FOR SELECT child_table, child_col, ref_kind, is_nullable FROM #deps;
    OPEN c_dep; FETCH NEXT FROM c_dep INTO @child, @col, @kind, @nullable;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        -- re-point where a match exists
        SET @sql = N'UPDATE d SET ' + QUOTENAME(@col) + N' = x.new_id FROM ' + @child + N' d JOIN #x_' + @kind +
                   N' x ON x.old_id = d.' + QUOTENAME(@col) + N'; SET @cnt = @@ROWCOUNT;';
        SET @n = 0; EXEC sp_executesql @sql, N'@cnt BIGINT OUTPUT', @cnt = @n OUTPUT;
        IF @n > 0 INSERT #report(step, table_name, detail, rows_count) VALUES (N'5 re-pointed to new', @child, @col, @n);

        -- nullable and still on an old row with no match: unlink (row kept)
        IF @nullable = 1
        BEGIN
            SET @sql = N'UPDATE d SET ' + QUOTENAME(@col) + N' = NULL FROM ' + @child + N' d WHERE d.' + QUOTENAME(@col) +
                       N' IN (SELECT old_id FROM #o_' + @kind + N'); SET @cnt = @@ROWCOUNT;';
            SET @n = 0; EXEC sp_executesql @sql, N'@cnt BIGINT OUTPUT', @cnt = @n OUTPUT;
            IF @n > 0 INSERT #report(step, table_name, detail, rows_count) VALUES (N'6 unlinked (no match)', @child, @col, @n);
        END
        FETCH NEXT FROM c_dep INTO @child, @col, @kind, @nullable;
    END
    CLOSE c_dep; DEALLOCATE c_dep;

    /* ---------------- 5. Remove rows still bound to old content ----------------
       What is left on a NOT NULL reference has no match in the copied
       content. Delete it and everything hanging off it (same recursive walk
       as 072/073; a nullable FK further down is set NULL instead). */
    CREATE TABLE #plan(plan_id INT IDENTITY PRIMARY KEY, depth INT, action NVARCHAR(10), table_name NVARCHAR(300), exec_sql NVARCHAR(MAX));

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
        WHERE fk.parent_object_id <> fk.referenced_object_id
          AND fk.parent_object_id NOT IN (OBJECT_ID('GRAC_New.release'), OBJECT_ID('GRAC_New.statement_classification'),
                                          OBJECT_ID('GRAC_New.source_structure_node'), OBJECT_ID('GRAC_New.framework_statement'))),
    tree AS (
        SELECT 1 depth, d.child_obj obj, CAST(N'DELETE' AS NVARCHAR(10)) action, CAST(NULL AS NVARCHAR(MAX)) setnull_tpl,
               CAST(N'a1.' + QUOTENAME(d.child_col) + N' IN (SELECT old_id FROM #o_' + d.ref_kind + N')' AS NVARCHAR(MAX)) cond,
               CAST(N'/' + CONVERT(NVARCHAR(20), d.child_obj) + N'/' AS NVARCHAR(MAX)) obj_path
        FROM #deps d WHERE d.is_nullable = 0
        UNION ALL
        SELECT t.depth + 1, f.child_obj,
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
    INSERT #plan(depth, action, table_name, exec_sql)
    SELECT depth, action,
           QUOTENAME(OBJECT_SCHEMA_NAME(obj)) + N'.' + QUOTENAME(OBJECT_NAME(obj)),
           CASE WHEN action = N'DELETE' THEN N'DELETE a' + CONVERT(NVARCHAR(10), depth)
                ELSE N'UPDATE a' + CONVERT(NVARCHAR(10), depth) + N' SET ' + setnull_tpl END
           + N' FROM ' + QUOTENAME(OBJECT_SCHEMA_NAME(obj)) + N'.' + QUOTENAME(OBJECT_NAME(obj))
           + N' a' + CONVERT(NVARCHAR(10), depth) + N' WHERE ' + cond + N'; SET @cnt = @@ROWCOUNT;'
    FROM tree
    OPTION (MAXRECURSION 100);

    DECLARE c_plan CURSOR LOCAL FAST_FORWARD FOR
        SELECT plan_id, table_name, action, exec_sql FROM #plan
        ORDER BY CASE WHEN action = N'SET NULL' THEN 0 ELSE 1 END, depth DESC, plan_id DESC;
    OPEN c_plan; FETCH NEXT FROM c_plan INTO @pid, @ptable, @paction, @sql;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @n = 0; EXEC sp_executesql @sql, N'@cnt BIGINT OUTPUT', @cnt = @n OUTPUT;
        IF @n > 0 INSERT #report(step, table_name, detail, rows_count)
                  VALUES (CASE WHEN @paction = N'DELETE' THEN N'7 removed (no match)' ELSE N'6 unlinked (no match)' END, @ptable, NULL, @n);
        FETCH NEXT FROM c_plan INTO @pid, @ptable, @paction, @sql;
    END
    CLOSE c_plan; DEALLOCATE c_plan;

    /* ---------------- 6. Delete the old content ---------------- */
    DELETE FROM GRAC_New.framework_statement WHERE framework_statement_id IN (SELECT old_id FROM #o_stmt);
    SET @n = @@ROWCOUNT;
    INSERT #report(step, table_name, rows_count) VALUES (N'8 deleted old', N'framework_statement', @n);

    -- Leaves first, so parent_node_id never has to be cleared (clearing it
    -- could collide on uq_cm_source_node_sibling).
    SET @n = 0; SET @loop = 0;
    WHILE 1 = 1
    BEGIN
        DELETE n FROM GRAC_New.source_structure_node n
        WHERE n.structure_node_id IN (SELECT old_id FROM #o_node)
          AND NOT EXISTS (SELECT 1 FROM GRAC_New.source_structure_node ch WHERE ch.parent_node_id = n.structure_node_id);
        IF @@ROWCOUNT = 0 BREAK;
        SET @loop += 1;
        IF @loop > 200 THROW 57513, 'Could not clear the old source structure (cycle in parent_node_id). Rolled back.', 1;
    END
    IF EXISTS (SELECT 1 FROM GRAC_New.source_structure_node WHERE structure_node_id IN (SELECT old_id FROM #o_node))
        THROW 57514, 'Old source structure nodes are still present (cycle in parent_node_id). Rolled back.', 1;
    INSERT #report(step, table_name, rows_count) VALUES (N'8 deleted old', N'source_structure_node', (SELECT COUNT_BIG(*) FROM #o_node));

    DELETE FROM GRAC_New.statement_classification WHERE statement_classification_id IN (SELECT old_id FROM #o_class);
    SET @n = @@ROWCOUNT;
    INSERT #report(step, table_name, rows_count) VALUES (N'8 deleted old', N'statement_classification', @n);

    DELETE FROM GRAC_New.release WHERE release_id IN (SELECT old_id FROM #o_release);
    SET @n = @@ROWCOUNT;
    INSERT #report(step, table_name, rows_count) VALUES (N'8 deleted old', N'release', @n);

    /* ---------------- 7. Verify ---------------- */
    IF (SELECT COUNT(*) FROM GRAC_New.release WHERE artifact_id = @target_artifact_id) <> (SELECT COUNT(*) FROM ##gc_release)
        THROW 57511, 'Verification failed: release count in target does not match source. Rolled back.', 1;
    IF (SELECT COUNT(*) FROM GRAC_New.framework_statement fs JOIN GRAC_New.release r ON r.release_id = fs.release_id
        WHERE r.artifact_id = @target_artifact_id) <> (SELECT COUNT(*) FROM ##gc_stmt)
        THROW 57512, 'Verification failed: statement count in target does not match source. Rolled back.', 1;

    INSERT #report(step, table_name, detail, rows_count)
    SELECT N'9 target after', N'release', DB_NAME(), COUNT_BIG(*) FROM GRAC_New.release WHERE artifact_id = @target_artifact_id UNION ALL
    SELECT N'9 target after', N'statement_classification', DB_NAME(), COUNT_BIG(*) FROM GRAC_New.statement_classification c
        JOIN GRAC_New.release r ON r.release_id = c.release_id WHERE r.artifact_id = @target_artifact_id UNION ALL
    SELECT N'9 target after', N'source_structure_node', DB_NAME(), COUNT_BIG(*) FROM GRAC_New.source_structure_node n
        JOIN GRAC_New.release r ON r.release_id = n.release_id WHERE r.artifact_id = @target_artifact_id UNION ALL
    SELECT N'9 target after', N'framework_statement', DB_NAME(), COUNT_BIG(*) FROM GRAC_New.framework_statement fs
        JOIN GRAC_New.release r ON r.release_id = fs.release_id WHERE r.artifact_id = @target_artifact_id;

    SELECT step [Step], table_name [Table], detail [Detail], rows_count [Rows] FROM #report ORDER BY step, seq;

    IF @apply = 1
    BEGIN
        COMMIT TRANSACTION;
        PRINT N'075: COMMITTED.';
    END
    ELSE
    BEGIN
        ROLLBACK TRANSACTION;
        PRINT N'075: DRY RUN - rolled back. Set @apply = 1 to commit.';
    END
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    IF OBJECT_ID('tempdb..##gc_release') IS NOT NULL DROP TABLE ##gc_release;
    IF OBJECT_ID('tempdb..##gc_class')   IS NOT NULL DROP TABLE ##gc_class;
    IF OBJECT_ID('tempdb..##gc_node')    IS NOT NULL DROP TABLE ##gc_node;
    IF OBJECT_ID('tempdb..##gc_stmt')    IS NOT NULL DROP TABLE ##gc_stmt;
    THROW;
END CATCH;

IF OBJECT_ID('tempdb..##gc_release') IS NOT NULL DROP TABLE ##gc_release;
IF OBJECT_ID('tempdb..##gc_class')   IS NOT NULL DROP TABLE ##gc_class;
IF OBJECT_ID('tempdb..##gc_node')    IS NOT NULL DROP TABLE ##gc_node;
IF OBJECT_ID('tempdb..##gc_stmt')    IS NOT NULL DROP TABLE ##gc_stmt;
GO
