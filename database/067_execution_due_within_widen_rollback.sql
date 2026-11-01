-- =====================================================================
-- 067 rollback -- narrow obligation_execution_spec.due_within to 120
--
-- NOT the mirror image of 067.
--
-- Widening an NVARCHAR is metadata-only and can never fail. Narrowing
-- one reads every row and fails outright if a single value is too long
-- -- with error 2628 naming the table and nothing else useful. Worse, it
-- fails partway through a rewrite rather than refusing up front.
--
-- So this script CHECKS FIRST and stops with the offending rows listed.
-- Shorten or clear them, then run it again. On a database where 066 ran,
-- 7 rows will be listed and this rollback will not proceed until they
-- are dealt with -- which is correct: narrowing the column would destroy
-- the text 066 loaded.
--
-- Safe to re-run. ASCII-only.
-- =====================================================================
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID('GRAC_New.obligation_execution_spec','U') IS NULL
BEGIN
    PRINT '067 rollback: GRAC_New.obligation_execution_spec does not exist. Nothing to do.';
    SET NOEXEC ON;
END
GO

-- ---------------------------------------------------------------------
-- 1. What would not survive the narrowing
-- ---------------------------------------------------------------------
PRINT '--- 067 rollback: values longer than 120 characters ---';
GO

SELECT s.execution_spec_id,
       s.obligation_id,
       ro.obligation_name,
       Length = LEN(s.due_within),
       s.due_within
FROM GRAC_New.obligation_execution_spec s
JOIN GRAC_New.requirement_obligation ro ON ro.obligation_id = s.obligation_id
WHERE LEN(s.due_within) > 120
ORDER BY LEN(s.due_within) DESC;
GO

IF EXISTS(SELECT 1 FROM GRAC_New.obligation_execution_spec WHERE LEN(due_within) > 120)
BEGIN
    RAISERROR('067 rollback stopped: the rows listed above hold a due_within longer than 120 characters and narrowing the column would truncate them. Shorten or clear those values first, then run this script again.', 16, 1);
    SET NOEXEC ON;
END
GO

-- ---------------------------------------------------------------------
-- 2. Narrow it back
-- ---------------------------------------------------------------------
IF EXISTS(SELECT 1 FROM sys.columns
          WHERE object_id = OBJECT_ID('GRAC_New.obligation_execution_spec')
            AND name = 'due_within'
            AND (max_length > 240 OR max_length = -1))
BEGIN
    ALTER TABLE GRAC_New.obligation_execution_spec
        ALTER COLUMN due_within NVARCHAR(120) NULL;
    PRINT '067 rollback complete. due_within narrowed to NVARCHAR(120).';
END
ELSE
    PRINT '067 rollback: due_within is already 120 characters or narrower. Nothing to do.';
GO

SET NOEXEC OFF;
GO

SELECT ColumnName = c.name,
       Characters = CASE WHEN c.max_length = -1 THEN -1 ELSE c.max_length / 2 END
FROM sys.columns c
WHERE c.object_id = OBJECT_ID('GRAC_New.obligation_execution_spec')
  AND c.name = 'due_within';
GO
