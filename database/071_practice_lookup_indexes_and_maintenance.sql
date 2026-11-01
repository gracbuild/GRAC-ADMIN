/* =====================================================================
   071_practice_lookup_indexes_and_maintenance.sql

   Two jobs, both aimed at the Practice Management grid after a framework
   has been cleared by 070:

     1. Three covering indexes that let the Practice list SEEK instead of
        SCAN when it is filtered by Authority.
     2. Statistics and index maintenance on the tables 070 emptied.

   THE QUERY THAT MOTIVATES THIS
   -----------------------------
   cm_get_repository, @p_entity_type = 'requirements'. When the grid is
   filtered by Authority it evaluates, per Practice row:

       @authority_id IS NULL
    OR EXISTS(SELECT 1 FROM framework_statement_requirement_map fsrm
              JOIN framework_statement fs ON fs.framework_statement_id = fsrm.framework_statement_id
                                         AND fs.status = 'Active'
              JOIN release  r ON r.release_id  = fs.release_id
              JOIN artifact a ON a.artifact_id = r.artifact_id
              WHERE fsrm.requirement_id = q.requirement_id
                AND fsrm.status = 'Active'
                AND a.authority_id = @authority_id)
    OR EXISTS(SELECT 1 FROM control_requirement_map crm
              JOIN source_control_map srcmap ON srcmap.control_id = crm.control_id
                                            AND srcmap.status = 'Active'
              JOIN source_structure_node n ON n.structure_node_id = srcmap.structure_node_id
              JOIN release  r ON r.release_id  = n.release_id
              JOIN artifact a ON a.artifact_id = r.artifact_id
              WHERE crm.requirement_id = q.requirement_id
                AND crm.status = 'Active'
                AND a.authority_id = @authority_id)

   Three of those predicates had no index that could serve them:

       fsrm.requirement_id    framework_statement_requirement_map is keyed
                              UNIQUE(framework_statement_id, requirement_id)
                              -- requirement_id is the SECOND column, so a
                              lookup by it alone cannot seek.

       crm.requirement_id     control_requirement_map is keyed
                              UNIQUE(control_id, requirement_id)
                              -- same shape, same problem.

       srcmap.control_id      source_control_map is keyed
                              UNIQUE(structure_node_id, control_id)
                              -- again second.

   A composite index only helps a predicate on its LEADING column. Keyed
   the way they are, each of those three lookups degrades to a scan of the
   whole index, repeated per outer row.

   This is not new and 070 did not cause it -- but 070 makes it matter
   more, which is why the two ship together. EXISTS stops at the first
   match and has to exhaust the search space on a miss, so a Practice that
   lost its only mapping becomes MORE expensive to evaluate, not less, and
   its second EXISTS now runs too (OR short-circuits only on TRUE). The
   table also got smaller, which cuts the per-probe cost. Which effect
   wins depends on how large a share of the mappings the cleared framework
   held -- and with a seekable index the question stops mattering.

   THE PRECEDENT
   -------------
   Migration 019 already did exactly this for the obligation side:

       ix_cm_obligation_map_req_lookup
           ON obligation_requirement_release_map (requirement_id, status)
           INCLUDE (release_id, framework_statement_id, obligation_id)

   (requirement_id, status) as the key, the join columns as INCLUDE, so
   the EXISTS is answered from the index with no lookup back to the table.
   The three indexes below are the same shape applied to the three tables
   that never got it.

   WHAT IT SHIPS
   -------------
     ix_cm_fsrm_requirement_lookup
         framework_statement_requirement_map (requirement_id, status)
         INCLUDE (framework_statement_id)

     ix_cm_control_requirement_req_lookup
         control_requirement_map (requirement_id, status)
         INCLUDE (control_id)

     ix_cm_source_control_control_lookup
         source_control_map (control_id, status)
         INCLUDE (structure_node_id)

   Each is a narrow non-clustered index on a mapping table -- three
   BIGINTs and a short status. The write cost is one index maintenance per
   mapping insert or delete on tables that change when a framework is
   imported or cleared, not in day-to-day use.

   STATISTICS ARE THE OTHER HALF
   -----------------------------
   This is the part most likely to explain "it was fine before the
   delete". Auto-update fires at roughly a 20% change in row count, but
   lazily -- on the next query that needs the statistic -- and until then
   the optimizer costs plans against the OLD histogram. Worse, plans
   already in cache were compiled for the old cardinalities and stay
   there. A plan that was right for a full framework_statement can be
   badly wrong for an empty one.

   UPDATE STATISTICS WITH FULLSCAN fixes both: it refreshes the histogram
   and invalidates the plans that depend on it, so the next execution
   recompiles against reality. That is why this script does not reach for
   DBCC FREEPROCCACHE, which would discard every plan on the instance to
   solve a problem confined to a handful of tables.

   FRAGMENTATION
   -------------
   A large delete leaves pages sparsely filled, so a scan reads more pages
   than it needs to. The script measures each index and acts on what it
   finds: above 30% fragmentation REBUILD, between 10% and 30%
   REORGANIZE, below that leave alone. Indexes under 100 pages are skipped
   entirely -- fragmentation figures on a handful of pages are noise.

   Rebuilds run OFFLINE. ONLINE = ON is Enterprise and Developer only and
   this script has to run on whatever edition the environment has. At
   these row counts an offline rebuild of a mapping table is brief, but it
   does take a schema-modification lock, so prefer a maintenance window
   over the middle of the working day.

   A REDUNDANT INDEX, REPORTED NOT REMOVED
   ---------------------------------------
   obligation_requirement_release_map carries both

       ix_cm_obligation_map_requirement  (requirement_id, status)
       ix_cm_obligation_map_req_lookup   (requirement_id, status)
                                         INCLUDE (release_id, framework_statement_id, obligation_id)

   The first is a strict prefix of the second with no columns of its own,
   so every query it can serve the second can serve too. It costs writes
   and buys nothing. Set @drop_redundant_index = 1 to remove it; it is off
   by default because dropping an index is not this script's main job and
   you may want to confirm against your own usage figures first -- the
   last verification query at the bottom reports them.

   ONE BATCH, NO TRANSACTION
   -------------------------
   The working half of this script is a single batch, because a GO would
   discard the configuration variables below and they would then have to
   be repeated -- and kept in step -- in every section. One batch, one
   place to set them.

   There is deliberately no transaction. CREATE INDEX, ALTER INDEX and
   UPDATE STATISTICS are each atomic and individually safe to re-run;
   holding them open in one transaction would take long-lived locks and
   make a mid-way failure harder to reason about, not easier. Every step
   is guarded, so a partial run is resumed by running the script again.

   Prerequisites : 001 schema. Run after 070 when 070 is being used.
   Rerunnable    : yes. Existing indexes are left alone and statistics are
                   simply refreshed again.
   Rollback      : 071_practice_lookup_indexes_and_maintenance_rollback.sql

   FILE ENCODING: plain ASCII -- no literal here needs anything else, so
   it loads correctly whatever codepage sqlcmd or SSMS is using.
   ===================================================================== */

SET NOCOUNT ON;
GO

-- ---------------------------------------------------------------
-- Clear stale temp tables -- SEPARATE BATCH, ON PURPOSE
--
-- #frag lives for the whole session, not the script. If an earlier run of
-- a different revision left it behind with different columns, SQL Server
-- binds the statements below against THAT table when it compiles the
-- batch -- before the SELECT INTO has run -- and the script dies with
-- "Invalid column name" on a column it plainly declares. The GO is what
-- fixes it.
-- ---------------------------------------------------------------
IF OBJECT_ID('tempdb..#frag') IS NOT NULL DROP TABLE #frag;
GO

-- ---------------------------------------------------------------
-- Configuration -- set these once, here
-- ---------------------------------------------------------------
DECLARE @create_indexes       BIT = 1;   -- the three covering indexes
DECLARE @update_statistics    BIT = 1;   -- FULLSCAN on the affected tables
DECLARE @defragment           BIT = 1;   -- rebuild / reorganize by measurement
DECLARE @drop_redundant_index BIT = 0;   -- see the header note

DECLARE @sql NVARCHAR(MAX);

IF SCHEMA_ID('GRAC_New') IS NULL
BEGIN
    RAISERROR('071 preflight failed: schema GRAC_New is missing.', 16, 1);
    RETURN;
END

-- =====================================================================
-- 1. The three covering indexes
--
-- Guarded by name, so re-running is a no-op and an index an operator
-- created by hand under one of these names is never silently replaced.
-- =====================================================================
IF @create_indexes = 1
BEGIN
    -- Serves: WHERE fsrm.requirement_id = ? AND fsrm.status = 'Active',
    -- then the join out on framework_statement_id. INCLUDE makes it
    -- covering, so the EXISTS never touches the base table.
    IF OBJECT_ID('GRAC_New.framework_statement_requirement_map','U') IS NOT NULL
       AND NOT EXISTS(SELECT 1 FROM sys.indexes
                      WHERE name = 'ix_cm_fsrm_requirement_lookup'
                        AND object_id = OBJECT_ID('GRAC_New.framework_statement_requirement_map'))
    BEGIN
        -- Dynamic SQL, not a bare CREATE INDEX: DDL inside a conditional
        -- block is still compiled with the batch, and a plain statement
        -- here would be validated even on the path where the guard says
        -- not to run it.
        SET @sql = N'CREATE INDEX ix_cm_fsrm_requirement_lookup
            ON GRAC_New.framework_statement_requirement_map (requirement_id, status)
            INCLUDE (framework_statement_id);';
        EXEC sp_executesql @sql;
        PRINT '071: created ix_cm_fsrm_requirement_lookup.';
    END
    ELSE
        PRINT '071: ix_cm_fsrm_requirement_lookup already present, or its table is missing -- skipped.';

    -- Serves: WHERE crm.requirement_id = ? AND crm.status = 'Active',
    -- then the join out on control_id.
    IF OBJECT_ID('GRAC_New.control_requirement_map','U') IS NOT NULL
       AND NOT EXISTS(SELECT 1 FROM sys.indexes
                      WHERE name = 'ix_cm_control_requirement_req_lookup'
                        AND object_id = OBJECT_ID('GRAC_New.control_requirement_map'))
    BEGIN
        SET @sql = N'CREATE INDEX ix_cm_control_requirement_req_lookup
            ON GRAC_New.control_requirement_map (requirement_id, status)
            INCLUDE (control_id);';
        EXEC sp_executesql @sql;
        PRINT '071: created ix_cm_control_requirement_req_lookup.';
    END
    ELSE
        PRINT '071: ix_cm_control_requirement_req_lookup already present, or its table is missing -- skipped.';

    -- Serves: srcmap.control_id = crm.control_id AND srcmap.status = 'Active',
    -- then the join out on structure_node_id.
    IF OBJECT_ID('GRAC_New.source_control_map','U') IS NOT NULL
       AND NOT EXISTS(SELECT 1 FROM sys.indexes
                      WHERE name = 'ix_cm_source_control_control_lookup'
                        AND object_id = OBJECT_ID('GRAC_New.source_control_map'))
    BEGIN
        SET @sql = N'CREATE INDEX ix_cm_source_control_control_lookup
            ON GRAC_New.source_control_map (control_id, status)
            INCLUDE (structure_node_id);';
        EXEC sp_executesql @sql;
        PRINT '071: created ix_cm_source_control_control_lookup.';
    END
    ELSE
        PRINT '071: ix_cm_source_control_control_lookup already present, or its table is missing -- skipped.';
END

-- =====================================================================
-- 2. Optional removal of the redundant obligation index
--
-- Only when the superset really is present. Dropping the narrow index
-- while the covering one is absent would make things worse, not better.
-- =====================================================================
IF @drop_redundant_index = 1
   AND EXISTS(SELECT 1 FROM sys.indexes
              WHERE name = 'ix_cm_obligation_map_requirement'
                AND object_id = OBJECT_ID('GRAC_New.obligation_requirement_release_map'))
   AND EXISTS(SELECT 1 FROM sys.indexes
              WHERE name = 'ix_cm_obligation_map_req_lookup'
                AND object_id = OBJECT_ID('GRAC_New.obligation_requirement_release_map'))
BEGIN
    SET @sql = N'DROP INDEX ix_cm_obligation_map_requirement
        ON GRAC_New.obligation_requirement_release_map;';
    EXEC sp_executesql @sql;
    PRINT '071: dropped redundant ix_cm_obligation_map_requirement.';
END

-- =====================================================================
-- 3. Statistics
--
-- Every table 070 writes to, plus the three the new indexes sit on.
-- FULLSCAN rather than a sample: these are small tables and a wrong
-- histogram is the thing being fixed.
--
-- Built as one dynamic batch with STRING_AGG rather than a cursor --
-- the same shape 045 uses for its table sweep.
-- =====================================================================
IF @update_statistics = 1
BEGIN
    SELECT @sql = STRING_AGG(CAST(N'UPDATE STATISTICS ' + t.name + N' WITH FULLSCAN;' AS NVARCHAR(MAX)),
                             CHAR(13) + CHAR(10))
    FROM (VALUES
        (N'GRAC_New.source_structure_node'),
        (N'GRAC_New.framework_statement'),
        (N'GRAC_New.framework_statement_requirement_map'),
        (N'GRAC_New.framework_statement_control_map'),
        (N'GRAC_New.source_control_map'),
        (N'GRAC_New.control_requirement_map'),
        (N'GRAC_New.obligation_requirement_release_map'),
        (N'GRAC_New.obligation_framework_statement_map'),
        (N'GRAC_New.obligation'),
        (N'GRAC_New.obligation_evidence_type'),
        (N'GRAC_New.requirement'),
        (N'GRAC_New.requirement_obligation'),
        (N'GRAC_New.statement_classification'),
        (N'GRAC_New.release'),
        (N'GRAC_New.change_management'),
        (N'GRAC_New.change_management_field')
    ) AS t(name)
    WHERE OBJECT_ID(t.name, 'U') IS NOT NULL;

    IF @sql IS NOT NULL
    BEGIN
        EXEC sp_executesql @sql;
        PRINT '071: statistics refreshed with FULLSCAN on every table in scope.';
    END
END

-- =====================================================================
-- 4. Fragmentation
--
-- Measured, not assumed. LIMITED mode gives the
-- avg_fragmentation_in_percent figure without reading every page.
--
-- page_count > 100 is the usual floor: below it the figure swings on
-- allocation detail and a rebuild buys nothing.
-- =====================================================================
IF @defragment = 1
BEGIN
    SELECT object_name = QUOTENAME(s.name) + N'.' + QUOTENAME(o.name),
           index_name  = i.name,
           frag        = ps.avg_fragmentation_in_percent,
           ps.page_count,
           planned     = CAST(CASE WHEN ps.avg_fragmentation_in_percent > 30
                                   THEN N'REBUILD' ELSE N'REORGANIZE' END AS NVARCHAR(20))
    INTO #frag
    FROM sys.dm_db_index_physical_stats(DB_ID(), NULL, NULL, NULL, 'LIMITED') ps
    JOIN sys.indexes i ON i.object_id = ps.object_id AND i.index_id = ps.index_id
    JOIN sys.objects o ON o.object_id = i.object_id
    JOIN sys.schemas s ON s.schema_id = o.schema_id
    WHERE s.name = 'GRAC_New'
      AND i.name IS NOT NULL          -- skip heaps
      AND i.is_disabled = 0
      AND ps.page_count > 100
      AND ps.avg_fragmentation_in_percent > 10
      AND o.name IN ('source_structure_node','framework_statement',
                     'framework_statement_requirement_map','framework_statement_control_map',
                     'source_control_map','control_requirement_map',
                     'obligation_requirement_release_map','obligation_framework_statement_map',
                     'obligation','obligation_evidence_type',
                     'change_management','change_management_field');

    SELECT object_name, index_name, frag, page_count, planned
    FROM #frag ORDER BY frag DESC;

    -- REBUILD is offline here on purpose: ONLINE = ON is an Enterprise /
    -- Developer feature and this has to run anywhere.
    SELECT @sql = STRING_AGG(CAST(N'ALTER INDEX ' + QUOTENAME(f.index_name) + N' ON '
                                  + f.object_name + N' ' + f.planned + N';' AS NVARCHAR(MAX)),
                             CHAR(13) + CHAR(10))
    FROM #frag f;

    IF @sql IS NOT NULL
    BEGIN
        EXEC sp_executesql @sql;
        PRINT '071: fragmented indexes rebuilt or reorganized.';

        -- A REBUILD refreshes statistics with a full scan as a side
        -- effect; a REORGANIZE does not. Section 3 ran before these moved
        -- pages around, so refresh the reorganized ones again.
        SELECT @sql = STRING_AGG(CAST(N'UPDATE STATISTICS ' + d.object_name + N' WITH FULLSCAN;' AS NVARCHAR(MAX)),
                                 CHAR(13) + CHAR(10))
        FROM (SELECT DISTINCT object_name FROM #frag WHERE planned = N'REORGANIZE') d;

        IF @sql IS NOT NULL EXEC sp_executesql @sql;
    END
    ELSE
        PRINT '071: no index above the fragmentation threshold -- nothing to do.';
END

PRINT '071 complete.';
PRINT 'The Authority-filtered Practice list should now seek. Re-check it in the UI.';
GO

-- ---------------------------------------------------------------------
-- Verification
-- ---------------------------------------------------------------------
-- The three indexes should be present.
SELECT expected = v.idx,
       present  = CASE WHEN i.name IS NULL THEN N'MISSING' ELSE N'ok' END,
       i.type_desc
FROM (VALUES
    (N'ix_cm_fsrm_requirement_lookup',        N'GRAC_New.framework_statement_requirement_map'),
    (N'ix_cm_control_requirement_req_lookup', N'GRAC_New.control_requirement_map'),
    (N'ix_cm_source_control_control_lookup',  N'GRAC_New.source_control_map')
) AS v(idx, tbl)
LEFT JOIN sys.indexes i ON i.name = v.idx AND i.object_id = OBJECT_ID(v.tbl);
GO

-- Statistics freshness. last_updated should be today, and after a
-- FULLSCAN rows_sampled should equal rows.
SELECT object_name = OBJECT_NAME(sp.object_id),
       stat_name   = st.name,
       sp.last_updated, sp.rows, sp.rows_sampled, sp.modification_counter
FROM sys.stats st
CROSS APPLY sys.dm_db_stats_properties(st.object_id, st.stats_id) sp
WHERE OBJECT_SCHEMA_NAME(st.object_id) = 'GRAC_New'
  AND OBJECT_NAME(st.object_id) IN ('framework_statement_requirement_map','control_requirement_map',
                                    'source_control_map','framework_statement','source_structure_node',
                                    'requirement')
ORDER BY object_name, stat_name;
GO

-- Remaining fragmentation above the action threshold. Expect no rows.
SELECT object_name = OBJECT_NAME(i.object_id), i.name,
       ps.avg_fragmentation_in_percent, ps.page_count
FROM sys.dm_db_index_physical_stats(DB_ID(), NULL, NULL, NULL, 'LIMITED') ps
JOIN sys.indexes i ON i.object_id = ps.object_id AND i.index_id = ps.index_id
WHERE OBJECT_SCHEMA_NAME(i.object_id) = 'GRAC_New'
  AND i.name IS NOT NULL
  AND ps.page_count > 100
  AND ps.avg_fragmentation_in_percent > 10
ORDER BY ps.avg_fragmentation_in_percent DESC;
GO

-- Index usage, to review a week from now. Climbing user_seeks on the
-- three new indexes is the evidence this migration did its job. A new
-- index with zero seeks and non-zero updates is pure cost and should go.
-- The two obligation rows are here so the redundancy described in the
-- header can be judged on real figures before @drop_redundant_index is
-- turned on. Counters reset when the instance restarts.
SELECT object_name = OBJECT_NAME(i.object_id), i.name,
       us.user_seeks, us.user_scans, us.user_lookups, us.user_updates, us.last_user_seek
FROM sys.indexes i
LEFT JOIN sys.dm_db_index_usage_stats us
       ON us.object_id = i.object_id AND us.index_id = i.index_id AND us.database_id = DB_ID()
WHERE i.name IN ('ix_cm_fsrm_requirement_lookup','ix_cm_control_requirement_req_lookup',
                 'ix_cm_source_control_control_lookup','ix_cm_obligation_map_requirement',
                 'ix_cm_obligation_map_req_lookup')
ORDER BY object_name, i.name;
GO
