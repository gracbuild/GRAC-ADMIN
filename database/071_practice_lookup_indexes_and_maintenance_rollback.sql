/* =====================================================================
   071_practice_lookup_indexes_and_maintenance_rollback.sql

   Reverses the SCHEMA half of
   071_practice_lookup_indexes_and_maintenance.sql by dropping the three
   indexes it created:

       ix_cm_fsrm_requirement_lookup
           ON GRAC_New.framework_statement_requirement_map
       ix_cm_control_requirement_req_lookup
           ON GRAC_New.control_requirement_map
       ix_cm_source_control_control_lookup
           ON GRAC_New.source_control_map

   NOTHING ELSE IN 071 IS REVERSIBLE, AND NOTHING ELSE NEEDS TO BE
   ------------------------------------------------------------------
   The other two things 071 did have no meaningful undo and no reason to
   have one:

     UPDATE STATISTICS replaced a stale histogram with an accurate one.
     There is no "put the wrong numbers back", and you would not want it.
     Statistics are derived data; the engine refreshes them on its own
     schedule regardless.

     REBUILD / REORGANIZE rewrote index pages more densely. The logical
     contents are identical -- only the physical layout changed. There is
     nothing to reverse.

   So this script is only for the case where one of the three indexes
   turns out to be the wrong trade: measurable write cost on a mapping
   table and no read benefit. The usage query at the bottom of 071 is how
   you tell. An index with user_seeks climbing is earning its keep.

   IF 071 DROPPED THE REDUNDANT OBLIGATION INDEX
   ---------------------------------------------
   @drop_redundant_index = 1 removes ix_cm_obligation_map_requirement on
   obligation_requirement_release_map. Recreating it is NOT part of this
   rollback by default, because it was redundant by construction -- a
   strict prefix of ix_cm_obligation_map_req_lookup, which 021 created and
   which this script does not touch. Set @restore_obligation_index = 1 if
   you want it back exactly as migration 019 declared it.

   Rerunnable : yes. A missing index is simply skipped.

   FILE ENCODING: plain ASCII.
   ===================================================================== */

SET NOCOUNT ON;
GO

DECLARE @drop_new_indexes        BIT = 1;   -- the three 071 added
DECLARE @restore_obligation_index BIT = 0;  -- see the header note

DECLARE @sql NVARCHAR(MAX);

IF SCHEMA_ID('GRAC_New') IS NULL
BEGIN
    RAISERROR('071 rollback preflight failed: schema GRAC_New is missing.', 16, 1);
    RETURN;
END

IF @drop_new_indexes = 1
BEGIN
    IF EXISTS(SELECT 1 FROM sys.indexes
              WHERE name = 'ix_cm_fsrm_requirement_lookup'
                AND object_id = OBJECT_ID('GRAC_New.framework_statement_requirement_map'))
    BEGIN
        SET @sql = N'DROP INDEX ix_cm_fsrm_requirement_lookup
            ON GRAC_New.framework_statement_requirement_map;';
        EXEC sp_executesql @sql;
        PRINT '071 rollback: dropped ix_cm_fsrm_requirement_lookup.';
    END
    ELSE
        PRINT '071 rollback: ix_cm_fsrm_requirement_lookup not present -- skipped.';

    IF EXISTS(SELECT 1 FROM sys.indexes
              WHERE name = 'ix_cm_control_requirement_req_lookup'
                AND object_id = OBJECT_ID('GRAC_New.control_requirement_map'))
    BEGIN
        SET @sql = N'DROP INDEX ix_cm_control_requirement_req_lookup
            ON GRAC_New.control_requirement_map;';
        EXEC sp_executesql @sql;
        PRINT '071 rollback: dropped ix_cm_control_requirement_req_lookup.';
    END
    ELSE
        PRINT '071 rollback: ix_cm_control_requirement_req_lookup not present -- skipped.';

    IF EXISTS(SELECT 1 FROM sys.indexes
              WHERE name = 'ix_cm_source_control_control_lookup'
                AND object_id = OBJECT_ID('GRAC_New.source_control_map'))
    BEGIN
        SET @sql = N'DROP INDEX ix_cm_source_control_control_lookup
            ON GRAC_New.source_control_map;';
        EXEC sp_executesql @sql;
        PRINT '071 rollback: dropped ix_cm_source_control_control_lookup.';
    END
    ELSE
        PRINT '071 rollback: ix_cm_source_control_control_lookup not present -- skipped.';
END

-- Restored exactly as 019_obligation_decouple_and_mapping.sql declared it.
IF @restore_obligation_index = 1
   AND OBJECT_ID('GRAC_New.obligation_requirement_release_map','U') IS NOT NULL
   AND NOT EXISTS(SELECT 1 FROM sys.indexes
                  WHERE name = 'ix_cm_obligation_map_requirement'
                    AND object_id = OBJECT_ID('GRAC_New.obligation_requirement_release_map'))
BEGIN
    SET @sql = N'CREATE INDEX ix_cm_obligation_map_requirement
        ON GRAC_New.obligation_requirement_release_map(requirement_id, status);';
    EXEC sp_executesql @sql;
    PRINT '071 rollback: restored ix_cm_obligation_map_requirement.';
END

PRINT '071 rollback complete.';
PRINT 'Statistics and index density were not reverted -- see the header for why.';
GO

-- ---------------------------------------------------------------------
-- Verification -- the three 071 indexes should be gone.
-- ---------------------------------------------------------------------
SELECT index_name = v.idx,
       state      = CASE WHEN i.name IS NULL THEN N'absent (expected)' ELSE N'STILL PRESENT' END
FROM (VALUES
    (N'ix_cm_fsrm_requirement_lookup',        N'GRAC_New.framework_statement_requirement_map'),
    (N'ix_cm_control_requirement_req_lookup', N'GRAC_New.control_requirement_map'),
    (N'ix_cm_source_control_control_lookup',  N'GRAC_New.source_control_map')
) AS v(idx, tbl)
LEFT JOIN sys.indexes i ON i.name = v.idx AND i.object_id = OBJECT_ID(v.tbl);
GO
