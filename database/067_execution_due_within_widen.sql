-- =====================================================================
-- 067 -- Widen obligation_execution_spec.due_within to NVARCHAR(500)
--
-- Why
-- ---
-- 026 sized the column NVARCHAR(120) and its hint on the Obligation
-- Master form still reads "e.g. 30 days, quarter-end" -- an interval.
-- The ISO 27002 catalogue loaded by 066 writes conditions instead:
--
--     'Before the component enters an operational build; a compromised
--      component addressed within the vulnerability remediation deadline
--      for its rating.'                                      (144 chars)
--
-- 7 of that catalogue's 319 Execution obligations exceed 120 characters,
-- by at most 24. The median is 69 and the 95th percentile 115, so the
-- original size was a reasonable read of the field -- it is the content
-- that turned out broader, not the column that was wrong.
--
-- 500 rather than something larger: it matches trigger_condition and
-- scope on the sibling spec tables, so the taxonomy keeps one width for
-- "a sentence" and one for "a paragraph" (action, prohibited_condition
-- and response_action are 1000).
--
-- Why this is safe
-- ----------------
-- Widening an NVARCHAR in place is a metadata-only change: SQL Server
-- updates the column definition and does not touch or rewrite a single
-- page. It is effectively instant whatever the table holds, takes a
-- schema-modify lock only for that moment, and no existing value can
-- fail to fit a larger type. Nothing else needs redeploying -- the
-- procedures pass the value straight through and none of them declares
-- its own 120-char variable for it (checked).
--
-- Narrowing it back is NOT symmetric, which is why the rollback checks
-- first. See 067_execution_due_within_widen_rollback.sql.
--
-- Preflight: 026 (the table).
-- Run before: 066_iso_27002_obligations.sql.
--
-- Safe to re-run. ASCII-only.
-- =====================================================================
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID('GRAC_New.obligation_execution_spec','U') IS NULL
BEGIN
    RAISERROR('067 preflight failed: GRAC_New.obligation_execution_spec is missing. Run 026 first.', 16, 1);
    SET NOEXEC ON;
END
GO

-- Guarded on the current width, so a re-run after the change is a no-op
-- rather than a pointless ALTER. max_length is in BYTES for NVARCHAR, so
-- 120 characters reads as 240.
IF EXISTS(SELECT 1 FROM sys.columns
          WHERE object_id = OBJECT_ID('GRAC_New.obligation_execution_spec')
            AND name = 'due_within'
            AND max_length < 1000        -- i.e. fewer than 500 characters
            AND max_length <> -1)        -- -1 would mean NVARCHAR(MAX)
BEGIN
    ALTER TABLE GRAC_New.obligation_execution_spec
        ALTER COLUMN due_within NVARCHAR(500) NULL;
    PRINT '067: obligation_execution_spec.due_within widened to NVARCHAR(500).';
END
ELSE
    PRINT '067: obligation_execution_spec.due_within is already 500 characters or wider. Nothing to do.';
GO

SET NOEXEC OFF;
GO

-- ---------------------------------------------------------------------
-- Verification -- expect max_length 1000 (500 characters x 2 bytes)
-- ---------------------------------------------------------------------
SELECT TableName   = 'obligation_execution_spec',
       ColumnName  = c.name,
       TypeName    = t.name,
       Characters  = CASE WHEN c.max_length = -1 THEN -1 ELSE c.max_length / 2 END,
       IsNullable  = c.is_nullable
FROM sys.columns c
JOIN sys.types t ON t.user_type_id = c.user_type_id
WHERE c.object_id = OBJECT_ID('GRAC_New.obligation_execution_spec')
  AND c.name IN ('due_within', 'trigger_condition', 'responsible_party', 'action');
GO
