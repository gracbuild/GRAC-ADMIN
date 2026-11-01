-- =====================================================================
-- Diagnostic -- what keys actually exist on the Source Structure tables
--
-- Read-only.  Changes nothing.  Run it against the database that is
-- throwing "a record with the same unique value already exists" so the
-- real constraint is identified rather than assumed from the scripts.
--
-- The migration scripts and a deployed database can disagree: a script
-- may not have been run, or may have been run in a different order.
-- Section 1 is the answer to "which key is rejecting my insert".
-- =====================================================================
SET NOCOUNT ON;
GO

-- ---------------------------------------------------------------------
-- 1. Every key and unique index on the Source Structure family
--
-- What to look for on source_structure_node:
--   uq_cm_source_node          (release_id, node_reference)
--       -> the ORIGINAL rule.  Present means migration 060 has NOT run,
--          and this is what rejects a duplicate reference anywhere in
--          the release.
--   uq_cm_source_node_sibling  (release_id, parent_node_id, node_reference)
--       -> the rule after 060.  Present AND uq_cm_source_node absent is
--          the expected end state.
--   BOTH present -> 060 half-ran.  The old constraint still governs, so
--          behaviour is unchanged.  Re-run 060; it is written to finish.
-- ---------------------------------------------------------------------
SELECT
    TableName  = t.name,
    KeyName    = i.name,
    KeyKind    = CASE WHEN i.is_primary_key = 1 THEN 'PRIMARY KEY'
                      WHEN i.is_unique_constraint = 1 THEN 'UNIQUE CONSTRAINT'
                      WHEN i.is_unique = 1 THEN 'UNIQUE INDEX'
                      ELSE 'index' END,
    Columns    = STRING_AGG(c.name, ', ') WITHIN GROUP (ORDER BY ic.key_ordinal),
    Filter     = i.filter_definition
FROM sys.indexes i
JOIN sys.tables  t  ON t.object_id = i.object_id
JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 0
JOIN sys.columns c  ON c.object_id = i.object_id AND c.column_id = ic.column_id
WHERE t.schema_id = SCHEMA_ID('GRAC_New')
  AND t.name IN ('source_structure_node', 'framework_statement',
                 'statement_classification', 'release')
GROUP BY t.name, i.name, i.is_primary_key, i.is_unique_constraint, i.is_unique, i.filter_definition
ORDER BY t.name, KeyKind DESC, i.name;
GO

-- ---------------------------------------------------------------------
-- 2. Has the 060 version of cm_manage_repository been deployed?
--
-- The pre-check that produces the specific 50132 / 50133 messages lives
-- in the procedure, not in the index.  If this returns 0, the procedure
-- predates 060 and any duplicate still surfaces as the generic text even
-- when the index has been swapped.
-- ---------------------------------------------------------------------
SELECT
    ProcedureName        = o.name,
    LastModified         = o.modify_date,
    Has060SiblingCheck   = CASE WHEN OBJECT_DEFINITION(o.object_id) LIKE '%50133%' THEN 1 ELSE 0 END
FROM sys.objects o
WHERE o.name = 'cm_manage_repository' AND o.type = 'P';
GO

-- ---------------------------------------------------------------------
-- 3. The actual clash
--
-- Put the release and the reference being entered here to see exactly
-- which existing rows collide, and where they sit in the tree.  A row
-- with a DIFFERENT ParentNodeId than the one being added under is the
-- signature of the release-wide rule getting in the way.
-- ---------------------------------------------------------------------
DECLARE @release_id BIGINT = NULL;      -- <-- set this
DECLARE @reference  NVARCHAR(160) = NULL;  -- <-- and this, e.g. N'1.1'

IF @release_id IS NOT NULL AND @reference IS NOT NULL
    SELECT
        NodeId       = n.structure_node_id,
        ParentNodeId = n.parent_node_id,
        ParentRef    = p.node_reference,
        ParentTitle  = p.node_title,
        NodeLevel    = n.node_level,
        Reference    = n.node_reference,
        Title        = n.node_title,
        Status       = n.status
    FROM GRAC_New.source_structure_node n
    LEFT JOIN GRAC_New.source_structure_node p ON p.structure_node_id = n.parent_node_id
    WHERE n.release_id = @release_id
      AND LTRIM(RTRIM(n.node_reference)) = LTRIM(RTRIM(@reference))
    ORDER BY n.parent_node_id, n.structure_node_id;
ELSE
    PRINT 'Section 3 skipped: set @release_id and @reference above to inspect a specific clash.';
GO
