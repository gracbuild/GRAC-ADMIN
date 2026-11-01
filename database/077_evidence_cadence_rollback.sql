-- =====================================================================
-- 077 rollback -- remove evidence_cadence
--
-- Drops the column, its default, and the reference_option group.
--
-- DOES NOT restore cm_manage_repository or cm_get_repository. Both are
-- CREATE OR ALTER re-emissions and this script cannot know which
-- definition preceded them, so that is a deliberate second step:
--
--     re-run database/061_statement_node_scoped_reference.sql   (manage)
--     re-run database/049_status_vocabulary.sql                 (get)
--
-- ORDER MATTERS, and it is the opposite of the usual.
--
-- Run BOTH of those FIRST, then this script. The 077 procedures read and
-- write evidence_cadence; dropping the column while they are installed
-- breaks every obligation save with an invalid-column error, and the
-- Obligation Master screen stops working entirely. Reverting the
-- procedures first leaves only a harmless unused column.
--
-- Also revert ObligationMasterForm.cshtml and obligation-master-form.js
-- alongside the procedures -- the form posts evidenceCadence, which the
-- reverted procedure ignores, and reads EvidenceCadence back, which it
-- no longer returns. Neither breaks the save; the Cadence column would
-- just render empty and silently discard whatever was chosen, which is
-- worse than not being there.
--
-- DATA LOSS
-- ---------
-- Dropping the column destroys every Recurring/OneTime decision made
-- since 077. If any row has been set to OneTime, somebody made that
-- call deliberately. Section 1 counts them and refuses to proceed while
-- @force = 0, so the decision to discard is explicit rather than
-- accidental.
--
-- To keep a copy first:
--     SELECT obligation_evidence_id, evidence_cadence
--     INTO   GRAC_New.zz_068_backup_evidence_cadence
--     FROM   GRAC_New.requirement_obligation_evidence;
--
-- Safe to re-run. ASCII-only.
-- =====================================================================
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF COL_LENGTH('GRAC_New.requirement_obligation_evidence','evidence_cadence') IS NULL
BEGIN
    PRINT '077 rollback: evidence_cadence does not exist. Nothing to do.';
    SET NOEXEC ON;
END
GO

DECLARE @force BIT = 0;   -- 1 = discard the decisions listed below

-- ---------------------------------------------------------------------
-- 1. What would be lost
-- ---------------------------------------------------------------------
PRINT '--- 077 rollback: cadence decisions that would be discarded ---';

SELECT Section = 'Current cadence spread',
       e.evidence_cadence, rows = COUNT(*)
FROM GRAC_New.requirement_obligation_evidence e
GROUP BY e.evidence_cadence
ORDER BY e.evidence_cadence;

IF @force = 0 AND EXISTS(SELECT 1 FROM GRAC_New.requirement_obligation_evidence
                         WHERE evidence_cadence <> N'Recurring')
BEGIN
    DECLARE @n INT = (SELECT COUNT(*) FROM GRAC_New.requirement_obligation_evidence
                      WHERE evidence_cadence <> N'Recurring');
    RAISERROR('077 rollback stopped: %d evidence spec(s) have been set to something other than the Recurring default, so dropping the column would discard a deliberate decision. Back them up, then set @force = 1 in this script.', 16, 1, @n);
    SET NOEXEC ON;
END
GO

-- ---------------------------------------------------------------------
-- 2. Guard: are the 077 procedures still installed?
--
-- A warning rather than a stop: the column may legitimately be dropped
-- on a database where the procedures were already reverted, and a
-- developer may be doing these out of order knowingly.
-- ---------------------------------------------------------------------
IF EXISTS(SELECT 1 FROM sys.objects o
          WHERE o.name IN ('cm_manage_repository','cm_get_repository') AND o.type = 'P'
            AND OBJECT_DEFINITION(o.object_id) LIKE '%evidence_cadence%')
    PRINT 'WARNING: cm_manage_repository and/or cm_get_repository still reference evidence_cadence. Re-run 061 and 049 BEFORE this script, or every obligation save will fail on an invalid column.';
GO

-- ---------------------------------------------------------------------
-- 3. Drop the default, then the column, then the lookup group
-- ---------------------------------------------------------------------
DECLARE @df SYSNAME = (SELECT d.name FROM sys.default_constraints d
                       JOIN sys.columns c ON c.object_id = d.parent_object_id
                                         AND c.column_id = d.parent_column_id
                       WHERE d.parent_object_id = OBJECT_ID('GRAC_New.requirement_obligation_evidence')
                         AND c.name = 'evidence_cadence');
IF @df IS NOT NULL
BEGIN
    -- By discovered name, not the name 077 gave it: on a database where
    -- the column was added by some other route SQL Server auto-named the
    -- default, and a drop by literal name would silently do nothing and
    -- then block the column drop.
    DECLARE @sql NVARCHAR(400) =
        N'ALTER TABLE GRAC_New.requirement_obligation_evidence DROP CONSTRAINT ' + QUOTENAME(@df) + N';';
    PRINT '077 rollback: dropping default ' + QUOTENAME(@df);
    EXEC sp_executesql @sql;
END
GO

IF COL_LENGTH('GRAC_New.requirement_obligation_evidence','evidence_cadence') IS NOT NULL
BEGIN
    ALTER TABLE GRAC_New.requirement_obligation_evidence DROP COLUMN evidence_cadence;
    PRINT '077 rollback: evidence_cadence dropped.';
END
GO

DELETE FROM GRAC_New.reference_option WHERE option_group = N'evidence-cadence';
PRINT CONCAT('077 rollback: removed ', @@ROWCOUNT, ' evidence-cadence option(s).');
GO

SET NOEXEC OFF;
GO

PRINT '077 rollback complete.';
PRINT '  Re-run 061_statement_node_scoped_reference.sql and 049_status_vocabulary.sql';
PRINT '  if that has not been done already, and revert the two Obligation Master files.';
GO
