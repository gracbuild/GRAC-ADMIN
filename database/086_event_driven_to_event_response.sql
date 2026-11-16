-- =====================================================================
-- 086 -- Event-driven obligations move from Assurance to Event Response
--
-- REQUEST (2026-11-04)
--   "obligation type assurance akumbo ipo scheduled ano event driven ano
--    enna oru chodyam undallo. apo event driven anennu select cheythal
--    sambhavikunna karyangal event response leku mattan patto? event
--    response lu event driven ano ennu chodikenda avasyam illa. pakshe
--    event ethanu people ano asset ano ennathu avide chodikanam.
--    assurance lu event driven ano scheduled ano ennu chodkanda.
--    assurance scheduled mathre undaku."
--
--   Decisions confirmed with sir before coding:
--     1. Every existing event-driven Assurance obligation is converted to
--        Event Response automatically.
--     2. Event Response asks People / Asset, then the event (Onboarding,
--        Offboarding, Commissioning, Decommissioning).  The free-text
--        "Trigger Event" is no longer asked for.
--     3. The deadline is in DAYS only.
--
-- WHAT CHANGES
--   Schema (obligation_event_response)
--     + event_type_id  BIGINT NULL  FK event_type_master   (the event)
--     + sla_days       INT NULL     CHECK 0..3650           (due within)
--     ~ trigger_event  NOT NULL -> NULL                      (no longer asked)
--     sla_value / sla_unit are RETIRED: every stored value is converted
--     to sla_days (Hours rounded up to a day, Weeks x7, Months x30,
--     Years x365) and the originals are kept in
--     migration_086_event_response_sla for the rollback.
--
--   Data
--     Every ACTIVE assurance spec with trigger_mode = 'EventDriven' on an
--     obligation typed Assurance becomes an Event Response row:
--         response_action <- verification_method
--         event_type_id   <- event_type_id
--         sla_days        <- sla_days
--         remarks         <- remarks
--     The obligation is re-typed EventResponse, its Assurance evidence
--     links move to Event Response links, and the assurance spec is set
--     Inactive -- NOT deleted: assurance_checklist_item rows raised in the
--     past point at it.  Every conversion is logged in
--     migration_086_assurance_conversion (the rollback reads it).
--     Active assurance specs with no trigger mode at all are stamped
--     'Scheduled' (logged in migration_086_assurance_mode).
--
--   Rules
--     'EventDriven' assurance trigger mode -> Inactive (the dropdown
--     option disappears; the row stays for history).
--     ck_cm_assurance_spec_scheduled_only: an ACTIVE assurance spec is
--     Scheduled (or unclassified).  Added WITH CHECK when nothing violates
--     it; if a spec could not be converted (listed by the report at the
--     end) it is added WITH NOCHECK, so new and edited rows are still held
--     to it.
--
--   Procedures / functions
--     sp_cm_obligation_assurance_save     (038) Scheduled only; an event
--                                               is refused with 52837
--     sp_cm_obligation_event_response_get (028) + event and SlaDays
--     sp_cm_obligation_event_response_save(028) + @p_event_type_id,
--                                               @p_sla_days; event
--                                               required (52845/52846);
--                                               days 0..3650 (52847)
--     cm_manage_obligation_taxonomy       (038) forwards eventTypeId /
--                                               slaDays to the above
--     fn_cm_assurance_specs_for_event     (038) reads Event Response, so
--                                               Raise Event and the people
--                                               auto-raise keep working
--
-- APPROVALS IN FLIGHT
--   A change bundle submitted before 086 that still sets an assurance
--   spec to Event Driven will fail on approval with 52837's message.  The
--   report at the end lists them; send them back so the maker re-submits
--   as Event Response.
--
-- RE-RUNNING OLDER LOADERS
--   054 / 063 / 066 / 081 / 084 load catalogue obligations with
--   event-driven assurance specs.  Re-running one after 086 stops on
--   ck_cm_assurance_spec_scheduled_only rather than quietly re-creating
--   the old shape.  Re-run 086 afterwards if such a loader is ever run
--   with the constraint dropped.
--
-- PRACTICE MANAGEMENT
--   Run PracticeManagement 513 after this file.  It reads the new columns
--   and migration_086_assurance_conversion.
--
-- Preflight: 033, 038, 040 (and 042 for the asset events).
-- Rollback:  database/086_event_driven_to_event_response_rollback.sql
-- Safe to re-run.  ASCII-only.
-- =====================================================================
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

-- ---------------------------------------------------------------------
-- 0. Preflight
-- ---------------------------------------------------------------------
IF OBJECT_ID('GRAC_New.event_type_master','U') IS NULL
   OR OBJECT_ID('GRAC_New.obligation_event_response','U') IS NULL
   OR COL_LENGTH('GRAC_New.obligation_assurance_spec','trigger_mode') IS NULL
   OR COL_LENGTH('GRAC_New.obligation_assurance_spec','sla_days') IS NULL
   OR OBJECT_ID('GRAC_New.fn_cm_assurance_specs_for_event','IF') IS NULL
   OR OBJECT_ID('dbo.sp_cm_assurance_occurrence_raise','P') IS NULL
BEGIN
    RAISERROR('086 preflight failed: run 033, 038 and 040 first.', 16, 1);
    SET NOEXEC ON;
END
GO
IF NOT EXISTS (SELECT 1 FROM GRAC_New.obligation_type_master WHERE type_code = N'Assurance')
   OR NOT EXISTS (SELECT 1 FROM GRAC_New.obligation_type_master WHERE type_code = N'EventResponse' AND status = N'Active')
BEGIN
    RAISERROR('086 preflight failed: obligation types Assurance / EventResponse (active) are missing. Run 027 first.', 16, 1);
    SET NOEXEC ON;
END
GO

-- ---------------------------------------------------------------------
-- 1. obligation_event_response: the event and the deadline
-- ---------------------------------------------------------------------
IF COL_LENGTH('GRAC_New.obligation_event_response','event_type_id') IS NULL
BEGIN
    ALTER TABLE GRAC_New.obligation_event_response
        ADD event_type_id BIGINT NULL
            CONSTRAINT fk_cm_event_response_event_type
                REFERENCES GRAC_New.event_type_master(event_type_id);
END
GO
IF COL_LENGTH('GRAC_New.obligation_event_response','sla_days') IS NULL
BEGIN
    ALTER TABLE GRAC_New.obligation_event_response ADD sla_days INT NULL;
END
GO
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_cm_event_response_sla_days')
BEGIN
    ALTER TABLE GRAC_New.obligation_event_response WITH CHECK
        ADD CONSTRAINT ck_cm_event_response_sla_days
            CHECK (sla_days IS NULL OR (sla_days >= 0 AND sla_days <= 3650));
END
GO
-- The free text is no longer asked for, so a new row may not have one.
IF EXISTS (SELECT 1 FROM sys.columns
           WHERE object_id = OBJECT_ID('GRAC_New.obligation_event_response')
             AND name = 'trigger_event' AND is_nullable = 0)
BEGIN
    ALTER TABLE GRAC_New.obligation_event_response ALTER COLUMN trigger_event NVARCHAR(500) NULL;
END
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes
               WHERE name = 'ix_cm_event_response_event_type'
                 AND object_id = OBJECT_ID('GRAC_New.obligation_event_response'))
BEGIN
    CREATE INDEX ix_cm_event_response_event_type
        ON GRAC_New.obligation_event_response(event_type_id, status)
        INCLUDE (obligation_id);
END
GO

-- ---------------------------------------------------------------------
-- 2. Logs.  Each one is what the rollback restores from.
-- ---------------------------------------------------------------------
IF OBJECT_ID('GRAC_New.migration_086_assurance_conversion','U') IS NULL
BEGIN
    CREATE TABLE GRAC_New.migration_086_assurance_conversion(
        obligation_id      BIGINT NOT NULL
            CONSTRAINT pk_cm_mig086_conversion PRIMARY KEY,
        assurance_spec_id  BIGINT NOT NULL,
        event_response_id  BIGINT NOT NULL,
        previous_type_id   BIGINT NULL,
        converted_dt       DATETIME2(3) NOT NULL
            CONSTRAINT df_cm_mig086_conversion_dt DEFAULT SYSUTCDATETIME()
    );
END
GO
IF OBJECT_ID('GRAC_New.migration_086_evidence_link','U') IS NULL
BEGIN
    CREATE TABLE GRAC_New.migration_086_evidence_link(
        assurance_evidence_link_id BIGINT NOT NULL
            CONSTRAINT pk_cm_mig086_evidence_link PRIMARY KEY,
        obligation_id              BIGINT NOT NULL,
        obligation_evidence_id     BIGINT NOT NULL
    );
END
GO
IF OBJECT_ID('GRAC_New.migration_086_event_response_sla','U') IS NULL
BEGIN
    CREATE TABLE GRAC_New.migration_086_event_response_sla(
        event_response_id BIGINT NOT NULL
            CONSTRAINT pk_cm_mig086_er_sla PRIMARY KEY,
        sla_value         INT NULL,
        sla_unit          NVARCHAR(30) NULL
    );
END
GO
IF OBJECT_ID('GRAC_New.migration_086_assurance_mode','U') IS NULL
BEGIN
    CREATE TABLE GRAC_New.migration_086_assurance_mode(
        assurance_spec_id BIGINT NOT NULL
            CONSTRAINT pk_cm_mig086_mode PRIMARY KEY
    );
END
GO

-- ---------------------------------------------------------------------
-- 3. Convert.  One transaction: either every event-driven assurance
--    becomes an Event Response, or nothing moves.
-- ---------------------------------------------------------------------
BEGIN TRANSACTION;

DECLARE @assurance_type_id      BIGINT =
    (SELECT obligation_type_id FROM GRAC_New.obligation_type_master WHERE type_code = N'Assurance');
DECLARE @event_response_type_id BIGINT =
    (SELECT obligation_type_id FROM GRAC_New.obligation_type_master WHERE type_code = N'EventResponse');

-- Candidates: one active spec per obligation (ux_cm_obligation_assurance_
-- spec_active guarantees it), on an obligation typed Assurance, not
-- already converted, and with no active Event Response row of its own
-- (that would be two event rules on one obligation -- reported below,
-- never merged by guesswork).
DECLARE @cand TABLE(
    assurance_spec_id BIGINT NOT NULL PRIMARY KEY,
    obligation_id     BIGINT NOT NULL UNIQUE,
    previous_type_id  BIGINT NULL
);
INSERT @cand(assurance_spec_id, obligation_id, previous_type_id)
SELECT s.assurance_spec_id, s.obligation_id, ro.obligation_type_id
FROM GRAC_New.obligation_assurance_spec s
JOIN GRAC_New.requirement_obligation ro ON ro.obligation_id = s.obligation_id
WHERE s.status       = N'Active'
  AND s.trigger_mode = N'EventDriven'
  AND ro.obligation_type_id = @assurance_type_id
  AND NOT EXISTS (SELECT 1 FROM GRAC_New.migration_086_assurance_conversion c
                  WHERE c.obligation_id = s.obligation_id)
  AND NOT EXISTS (SELECT 1 FROM GRAC_New.obligation_event_response er
                  WHERE er.obligation_id = s.obligation_id AND er.status = N'Active');

DECLARE @new TABLE(event_response_id BIGINT NOT NULL, obligation_id BIGINT NOT NULL);

INSERT GRAC_New.obligation_event_response(
    obligation_id, trigger_event, response_action, sla_value, sla_unit,
    escalation_path, remarks, status, entered_by, event_type_id, sla_days)
OUTPUT inserted.event_response_id, inserted.obligation_id INTO @new(event_response_id, obligation_id)
SELECT s.obligation_id, NULL, s.verification_method, NULL, NULL,
       NULL, s.remarks, N'Active', N'migration-086', s.event_type_id, s.sla_days
FROM @cand c
JOIN GRAC_New.obligation_assurance_spec s ON s.assurance_spec_id = c.assurance_spec_id;

INSERT GRAC_New.migration_086_assurance_conversion(obligation_id, assurance_spec_id, event_response_id, previous_type_id)
SELECT c.obligation_id, c.assurance_spec_id, n.event_response_id, c.previous_type_id
FROM @cand c
JOIN @new n ON n.obligation_id = c.obligation_id;

UPDATE s
SET    s.status     = N'Inactive',
       s.updated_by = N'migration-086',
       s.updated_dt = SYSUTCDATETIME()
FROM   GRAC_New.obligation_assurance_spec s
JOIN   @cand c ON c.assurance_spec_id = s.assurance_spec_id;

UPDATE ro
SET    ro.obligation_type_id = @event_response_type_id,
       ro.updated_by         = N'migration-086',
       ro.updated_dt         = SYSUTCDATETIME()
FROM   GRAC_New.requirement_obligation ro
JOIN   @cand c ON c.obligation_id = ro.obligation_id;

-- Evidence attached through the Assurance link table follows the
-- obligation to the Event Response link table.
INSERT GRAC_New.migration_086_evidence_link(assurance_evidence_link_id, obligation_id, obligation_evidence_id)
SELECT l.assurance_evidence_link_id, l.obligation_id, l.obligation_evidence_id
FROM   GRAC_New.obligation_assurance_evidence_link l
JOIN   @cand c ON c.obligation_id = l.obligation_id
WHERE  l.status = N'Active';

INSERT GRAC_New.obligation_event_response_evidence_link(obligation_id, obligation_evidence_id, remarks, status, entered_by)
SELECT l.obligation_id, l.obligation_evidence_id, l.remarks, N'Active', N'migration-086'
FROM   GRAC_New.obligation_assurance_evidence_link l
JOIN   @cand c ON c.obligation_id = l.obligation_id
WHERE  l.status = N'Active'
  AND  NOT EXISTS (SELECT 1 FROM GRAC_New.obligation_event_response_evidence_link x
                   WHERE x.obligation_id = l.obligation_id
                     AND x.obligation_evidence_id = l.obligation_evidence_id
                     AND x.status = N'Active');

UPDATE l
SET    l.status     = N'Inactive',
       l.updated_by = N'migration-086',
       l.updated_dt = SYSUTCDATETIME()
FROM   GRAC_New.obligation_assurance_evidence_link l
JOIN   @cand c ON c.obligation_id = l.obligation_id
WHERE  l.status = N'Active';

-- Every Event Response deadline in days (decision 3).  Originals kept.
INSERT GRAC_New.migration_086_event_response_sla(event_response_id, sla_value, sla_unit)
SELECT er.event_response_id, er.sla_value, er.sla_unit
FROM   GRAC_New.obligation_event_response er
WHERE  (er.sla_value IS NOT NULL OR er.sla_unit IS NOT NULL)
  AND  NOT EXISTS (SELECT 1 FROM GRAC_New.migration_086_event_response_sla x
                   WHERE x.event_response_id = er.event_response_id);

UPDATE er
SET    er.sla_days   = COALESCE(er.sla_days,
                         CASE WHEN d.days IS NULL THEN NULL
                              WHEN d.days > 3650 THEN 3650
                              WHEN d.days < 0    THEN 0
                              ELSE d.days END),
       er.sla_value  = NULL,
       er.sla_unit   = NULL,
       er.updated_by = N'migration-086',
       er.updated_dt = SYSUTCDATETIME()
FROM   GRAC_New.obligation_event_response er
CROSS APPLY (SELECT CAST(CASE ISNULL(er.sla_unit, N'Days')
                             WHEN N'Hours'  THEN CEILING(er.sla_value / 24.0)
                             WHEN N'Weeks'  THEN er.sla_value * 7
                             WHEN N'Months' THEN er.sla_value * 30
                             WHEN N'Years'  THEN er.sla_value * 365
                             ELSE er.sla_value
                         END AS INT) AS days) d
WHERE  er.sla_value IS NOT NULL OR er.sla_unit IS NOT NULL;

-- Unclassified active assurance specs are Scheduled now: it is the only
-- mode there is.
INSERT GRAC_New.migration_086_assurance_mode(assurance_spec_id)
SELECT s.assurance_spec_id
FROM   GRAC_New.obligation_assurance_spec s
WHERE  s.status = N'Active' AND s.trigger_mode IS NULL
  AND  NOT EXISTS (SELECT 1 FROM GRAC_New.migration_086_assurance_mode m
                   WHERE m.assurance_spec_id = s.assurance_spec_id);

UPDATE s
SET    s.trigger_mode = N'Scheduled',
       s.updated_by   = N'migration-086',
       s.updated_dt   = SYSUTCDATETIME()
FROM   GRAC_New.obligation_assurance_spec s
JOIN   GRAC_New.migration_086_assurance_mode m ON m.assurance_spec_id = s.assurance_spec_id
WHERE  s.status = N'Active' AND s.trigger_mode IS NULL;

-- The dropdown option goes; the row stays.
UPDATE GRAC_New.reference_option
SET    status     = N'Inactive',
       updated_by = N'migration-086',
       updated_dt = SYSUTCDATETIME()
WHERE  option_group = N'assurance-trigger-modes'
  AND  option_value = N'EventDriven'
  AND  status <> N'Inactive';

COMMIT;

-- PRINT takes no subquery, so the count goes through a variable.
DECLARE @converted INT = (SELECT COUNT(*) FROM GRAC_New.migration_086_assurance_conversion);
PRINT CONCAT('086: ', @converted,
             ' event-driven assurance obligation(s) converted to Event Response (all runs).');
GO

-- ---------------------------------------------------------------------
-- 4. An active assurance spec is Scheduled
-- ---------------------------------------------------------------------
IF NOT EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_cm_assurance_spec_scheduled_only')
BEGIN
    IF EXISTS (SELECT 1 FROM GRAC_New.obligation_assurance_spec
               WHERE status = N'Active' AND trigger_mode = N'EventDriven')
    BEGIN
        PRINT '086 WARNING: some active event-driven assurance specs could not be converted (see the report below).';
        PRINT '             ck_cm_assurance_spec_scheduled_only is added WITH NOCHECK: new and edited rows are held to it.';
        ALTER TABLE GRAC_New.obligation_assurance_spec WITH NOCHECK
            ADD CONSTRAINT ck_cm_assurance_spec_scheduled_only
                CHECK (status <> N'Active' OR trigger_mode IS NULL OR trigger_mode = N'Scheduled');
    END
    ELSE
        ALTER TABLE GRAC_New.obligation_assurance_spec WITH CHECK
            ADD CONSTRAINT ck_cm_assurance_spec_scheduled_only
                CHECK (status <> N'Active' OR trigger_mode IS NULL OR trigger_mode = N'Scheduled');
END
GO

-- ---------------------------------------------------------------------
-- 5. Procedures and the runtime function
-- ---------------------------------------------------------------------
-- sp_cm_obligation_assurance_save (from 038): Scheduled only.
CREATE OR ALTER PROCEDURE dbo.sp_cm_obligation_assurance_save
    @p_id                     BIGINT       = 0,
    @p_obligation_id          BIGINT,
    @p_verification_method    NVARCHAR(500),
    @p_scope                  NVARCHAR(500) = NULL,
    @p_assurance_frequency_id BIGINT        = NULL,
    @p_assurance_party        NVARCHAR(250) = NULL,
    @p_trigger_mode           NVARCHAR(20)  = NULL,
    @p_event_type_id          BIGINT        = NULL,
    @p_sla_days               INT           = NULL,
    @p_remarks                NVARCHAR(MAX) = NULL,
    @p_status                 NVARCHAR(30)  = N'Active',
    @p_usr_id                 NVARCHAR(100) = 'system'
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;

    IF @p_obligation_id IS NULL OR @p_obligation_id <= 0
        THROW 52830, 'sp_cm_obligation_assurance_save: @p_obligation_id required.', 1;
    IF NULLIF(LTRIM(RTRIM(@p_verification_method)), N'') IS NULL
        THROW 52831, 'sp_cm_obligation_assurance_save: @p_verification_method required.', 1;

    IF NOT EXISTS(
        SELECT 1 FROM GRAC_New.requirement_obligation ro
        JOIN GRAC_New.obligation_type_master t ON t.obligation_type_id = ro.obligation_type_id
        WHERE ro.obligation_id = @p_obligation_id AND t.type_code = N'Assurance')
        THROW 52832, 'sp_cm_obligation_assurance_save: obligation is not typed as Assurance.', 1;

    SET @p_trigger_mode = NULLIF(LTRIM(RTRIM(@p_trigger_mode)), N'');

    -- 086: an Assurance obligation is SCHEDULED only.  "Raised every time
    -- an event occurs" is what the Event Response type is for, so an
    -- event on an assurance spec is refused with a sentence that says
    -- where it belongs -- including from an approval bundle that was
    -- submitted before 086 and still carries the old shape.
    -- The three parameters stay in the signature so the dispatcher and
    -- every pending bundle payload still bind.
    IF @p_trigger_mode = N'EventDriven' OR @p_event_type_id IS NOT NULL
        THROW 52837, 'sp_cm_obligation_assurance_save: an Assurance obligation is scheduled only. Use the Event Response type for an obligation raised by an event.', 1;

    IF @p_trigger_mode IS NOT NULL AND @p_trigger_mode <> N'Scheduled'
        THROW 52833, 'sp_cm_obligation_assurance_save: invalid assurance trigger mode.', 1;

    SET @p_trigger_mode  = N'Scheduled';
    SET @p_event_type_id = NULL;
    -- An SLA is measured from an event; a scheduled spec has none.
    SET @p_sla_days      = NULL;

    IF @p_sla_days IS NOT NULL AND (@p_sla_days < 0 OR @p_sla_days > 3650)
        THROW 52836, 'sp_cm_obligation_assurance_save: due within must be between 0 and 3650 days.', 1;

    DECLARE @new_id BIGINT = @p_id;
    IF ISNULL(@p_id, 0) = 0
    BEGIN
        INSERT INTO GRAC_New.obligation_assurance_spec(
            obligation_id, verification_method, scope, assurance_frequency_id,
            assurance_party, trigger_mode, event_type_id, sla_days, remarks, status, entered_by
        )
        VALUES(@p_obligation_id, @p_verification_method, @p_scope, @p_assurance_frequency_id,
               @p_assurance_party, @p_trigger_mode, @p_event_type_id, @p_sla_days, @p_remarks, @p_status, @p_usr_id);
        SET @new_id = SCOPE_IDENTITY();
    END
    ELSE
    BEGIN
        UPDATE GRAC_New.obligation_assurance_spec
        SET verification_method     = @p_verification_method,
            scope                   = @p_scope,
            assurance_frequency_id  = @p_assurance_frequency_id,
            assurance_party         = @p_assurance_party,
            trigger_mode            = @p_trigger_mode,
            event_type_id           = @p_event_type_id,
            sla_days                = @p_sla_days,
            remarks                 = @p_remarks,
            status                  = @p_status,
            updated_by              = @p_usr_id,
            updated_dt              = SYSUTCDATETIME()
        WHERE assurance_spec_id = @p_id AND obligation_id = @p_obligation_id;
    END

    SELECT @new_id AS Id;
END
GO

-- sp_cm_obligation_event_response_get (from 028): + event, SlaDays.
CREATE OR ALTER PROCEDURE dbo.sp_cm_obligation_event_response_get
    @p_obligation_id BIGINT,
    @p_include_inactive BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SELECT
        e.event_response_id  AS Id,
        e.obligation_id      AS ObligationId,
        e.trigger_event      AS TriggerEvent,
        e.response_action    AS ResponseAction,
        e.sla_value          AS SlaValue,
        e.sla_unit           AS SlaUnit,
        e.escalation_path    AS EscalationPath,
        -- 086: the event this response is raised by, and the deadline.
        -- EventDomainId lets the form pre-select the People / Asset step
        -- of the cascade on edit (the domain is not stored -- the leaf
        -- event knows its parent).
        e.event_type_id      AS EventTypeId,
        evt.event_code       AS EventCode,
        evt.event_name       AS EventName,
        evt.parent_event_type_id AS EventDomainId,
        dom.event_code       AS EventDomainCode,
        dom.event_name       AS EventDomainName,
        evt.subject_entity   AS EventSubjectEntity,
        e.sla_days           AS SlaDays,
        e.remarks            AS Remarks,
        e.status             AS Status,
        e.entered_by         AS EnteredBy,
        e.entered_dt         AS EnteredDt,
        e.updated_by         AS UpdatedBy,
        e.updated_dt         AS UpdatedDt
    FROM GRAC_New.obligation_event_response e
    LEFT JOIN GRAC_New.event_type_master evt
        ON evt.event_type_id = e.event_type_id
    LEFT JOIN GRAC_New.event_type_master dom
        ON dom.event_type_id = evt.parent_event_type_id
    WHERE e.obligation_id = @p_obligation_id
      AND (@p_include_inactive = 1 OR e.status = N'Active')
    ORDER BY e.entered_dt DESC, e.event_response_id DESC;
END
GO

-- sp_cm_obligation_event_response_save (from 028): event + days.
CREATE OR ALTER PROCEDURE dbo.sp_cm_obligation_event_response_save
    @p_id              BIGINT       = 0,
    @p_obligation_id   BIGINT,
    -- 086: optional.  The event is now chosen from event_type_master
    -- (@p_event_type_id); this free text is no longer asked for.  A value
    -- already stored is written back by the form, so nothing is lost.
    @p_trigger_event   NVARCHAR(500)  = NULL,
    @p_response_action NVARCHAR(1000),
    -- 086: retired in favour of @p_sla_days.  Still accepted so a bundle
    -- submitted before 086 applies: a value here is converted to days.
    @p_sla_value       INT           = NULL,
    @p_sla_unit        NVARCHAR(30)  = NULL,
    @p_escalation_path NVARCHAR(500) = NULL,
    @p_remarks         NVARCHAR(MAX) = NULL,
    @p_status          NVARCHAR(30)  = N'Active',
    @p_usr_id          NVARCHAR(100) = 'system',
    -- 086: which event raises this response (a leaf of event_type_master:
    -- People > Onboarding, Asset > Commissioning, ...).
    @p_event_type_id   BIGINT        = NULL,
    -- 086: complete within N days of the event.  NULL = no deadline.
    @p_sla_days        INT           = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;

    IF @p_obligation_id IS NULL OR @p_obligation_id <= 0
        THROW 52840, 'sp_cm_obligation_event_response_save: @p_obligation_id required.', 1;
    IF NULLIF(LTRIM(RTRIM(@p_response_action)), N'') IS NULL
        THROW 52842, 'sp_cm_obligation_event_response_save: @p_response_action required.', 1;
    IF @p_sla_unit IS NOT NULL
       AND @p_sla_unit NOT IN (N'Hours', N'Days', N'Weeks', N'Months', N'Years')
        THROW 52843, 'sp_cm_obligation_event_response_save: invalid @p_sla_unit.', 1;

    IF NOT EXISTS(
        SELECT 1 FROM GRAC_New.requirement_obligation ro
        JOIN GRAC_New.obligation_type_master t ON t.obligation_type_id = ro.obligation_type_id
        WHERE ro.obligation_id = @p_obligation_id AND t.type_code = N'EventResponse')
        THROW 52844, 'sp_cm_obligation_event_response_save: obligation is not typed as EventResponse.', 1;

    -- The event is what makes an Event Response fire, so an ACTIVE row
    -- must name one.  An Inactive save (a detail row being retired) is
    -- not held to that.
    IF ISNULL(@p_status, N'Active') = N'Active'
    BEGIN
        IF @p_event_type_id IS NULL
            THROW 52845, 'sp_cm_obligation_event_response_save: choose the event (People or Asset, then the event) that raises this response.', 1;

        IF NOT EXISTS(
            SELECT 1
            FROM GRAC_New.event_type_master e
            JOIN GRAC_New.event_type_master p ON p.event_type_id = e.parent_event_type_id
            WHERE e.event_type_id = @p_event_type_id
              AND e.status = N'Active'
              AND p.status = N'Active')
            THROW 52846, 'sp_cm_obligation_event_response_save: the event must be an active event under an active People / Asset domain.', 1;
    END

    -- Days only (086).  An older caller that still sends value + unit is
    -- converted with the same factors 086 used on the stored rows.
    IF @p_sla_days IS NULL AND @p_sla_value IS NOT NULL
        SET @p_sla_days = CASE ISNULL(@p_sla_unit, N'Days')
                              WHEN N'Hours'  THEN CEILING(@p_sla_value / 24.0)
                              WHEN N'Weeks'  THEN @p_sla_value * 7
                              WHEN N'Months' THEN @p_sla_value * 30
                              WHEN N'Years'  THEN @p_sla_value * 365
                              ELSE @p_sla_value
                          END;

    IF @p_sla_days IS NOT NULL AND (@p_sla_days < 0 OR @p_sla_days > 3650)
        THROW 52847, 'sp_cm_obligation_event_response_save: due within must be between 0 and 3650 days.', 1;

    SET @p_trigger_event = NULLIF(LTRIM(RTRIM(@p_trigger_event)), N'');

    DECLARE @new_id BIGINT = @p_id;

    IF ISNULL(@p_id, 0) = 0
    BEGIN
        INSERT INTO GRAC_New.obligation_event_response(
            obligation_id, trigger_event, response_action, sla_value, sla_unit,
            escalation_path, remarks, status, entered_by, event_type_id, sla_days
        )
        VALUES(@p_obligation_id, @p_trigger_event, @p_response_action, NULL, NULL,
               @p_escalation_path, @p_remarks, @p_status, @p_usr_id, @p_event_type_id, @p_sla_days);
        SET @new_id = SCOPE_IDENTITY();
    END
    ELSE
    BEGIN
        UPDATE GRAC_New.obligation_event_response
        SET trigger_event    = @p_trigger_event,
            response_action  = @p_response_action,
            sla_value        = NULL,
            sla_unit         = NULL,
            escalation_path  = @p_escalation_path,
            event_type_id    = @p_event_type_id,
            sla_days         = @p_sla_days,
            remarks          = @p_remarks,
            status           = @p_status,
            updated_by       = @p_usr_id,
            updated_dt       = SYSUTCDATETIME()
        WHERE event_response_id = @p_id AND obligation_id = @p_obligation_id;
    END

    SELECT @new_id AS Id;
END
GO

-- cm_manage_obligation_taxonomy (from 038): forwards eventTypeId / slaDays.
CREATE OR ALTER PROCEDURE dbo.cm_manage_obligation_taxonomy
    @p_entity_type NVARCHAR(100),
    @p_action      NVARCHAR(30),
    @p_id          BIGINT        = 0,
    @p_search      NVARCHAR(250) = N'',
    @p_status      NVARCHAR(30)  = N'',
    @p_payload     NVARCHAR(MAX) = N'{}',
    @p_usr_id      NVARCHAR(100) = N''
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;

    IF NULLIF(@p_usr_id, N'') IS NULL SET @p_usr_id = N'system';

    DECLARE @effective_action NVARCHAR(30) =
        COALESCE(NULLIF(JSON_VALUE(@p_payload, '$._action'), N''), @p_action);

    DECLARE @obligation_id BIGINT =
        TRY_CAST(JSON_VALUE(@p_payload, '$.obligationId') AS BIGINT);

    IF @p_entity_type = N'obligation-type-assignment'
       OR (@p_entity_type = N'obligation-types' AND @effective_action = N'ASSIGN_TYPE')
    BEGIN
        DECLARE @type_code NVARCHAR(40) = JSON_VALUE(@p_payload, '$.typeCode');
        IF @obligation_id IS NULL OR @obligation_id <= 0
        BEGIN
            RAISERROR('cm_manage_obligation_taxonomy: obligationId required for ASSIGN_TYPE.', 16, 1);
            RETURN;
        END
        EXEC dbo.sp_cm_obligation_type_assign
             @p_obligation_id = @obligation_id,
             @p_type_code     = @type_code,
             @p_usr_id        = @p_usr_id;
        RETURN;
    END

    IF @p_entity_type = N'obligation-evidence-links'
    BEGIN
        DECLARE @obligation_evidence_id BIGINT =
            TRY_CAST(JSON_VALUE(@p_payload, '$.obligationEvidenceId') AS BIGINT);
        DECLARE @link_remarks NVARCHAR(500) = JSON_VALUE(@p_payload, '$.remarks');
        IF @obligation_id IS NULL OR @obligation_id <= 0
        BEGIN
            RAISERROR('cm_manage_obligation_taxonomy: obligationId required for evidence link ops.', 16, 1);
            RETURN;
        END
        IF @obligation_evidence_id IS NULL OR @obligation_evidence_id <= 0
        BEGIN
            RAISERROR('cm_manage_obligation_taxonomy: obligationEvidenceId required for evidence link ops.', 16, 1);
            RETURN;
        END

        IF @effective_action IN (N'ATTACH', N'SAVE')
            EXEC dbo.sp_cm_obligation_evidence_link_attach
                 @p_obligation_id          = @obligation_id,
                 @p_obligation_evidence_id = @obligation_evidence_id,
                 @p_remarks                = @link_remarks,
                 @p_usr_id                 = @p_usr_id;
        ELSE IF @effective_action IN (N'DETACH', N'RETIRE', N'DELETE')
            EXEC dbo.sp_cm_obligation_evidence_link_detach
                 @p_obligation_id          = @obligation_id,
                 @p_obligation_evidence_id = @obligation_evidence_id,
                 @p_usr_id                 = @p_usr_id;
        ELSE
            RAISERROR('cm_manage_obligation_taxonomy: unsupported action %s for obligation-evidence-links.', 16, 1, @effective_action);
        RETURN;
    END

    IF @obligation_id IS NULL OR @obligation_id <= 0
    BEGIN
        RAISERROR('cm_manage_obligation_taxonomy: obligationId required for typed detail SAVE.', 16, 1);
        RETURN;
    END

    DECLARE @row_remarks NVARCHAR(MAX)  = JSON_VALUE(@p_payload, '$.remarks');
    DECLARE @row_status  NVARCHAR(30)   = COALESCE(NULLIF(JSON_VALUE(@p_payload, '$.status'), N''), N'Active');

    IF @p_entity_type = N'obligation-state'
    BEGIN
        DECLARE @st_attribute NVARCHAR(250) = JSON_VALUE(@p_payload, '$.attribute');
        DECLARE @st_operator  NVARCHAR(40)  = JSON_VALUE(@p_payload, '$.operator');
        DECLARE @st_value     NVARCHAR(250) = JSON_VALUE(@p_payload, '$.value');
        DECLARE @st_unit      NVARCHAR(60)  = JSON_VALUE(@p_payload, '$.unit');
        DECLARE @st_tolerance NVARCHAR(120) = JSON_VALUE(@p_payload, '$.tolerance');
        EXEC dbo.sp_cm_obligation_state_save
             @p_id            = @p_id,
             @p_obligation_id = @obligation_id,
             @p_attribute     = @st_attribute,
             @p_operator      = @st_operator,
             @p_value         = @st_value,
             @p_unit          = @st_unit,
             @p_tolerance     = @st_tolerance,
             @p_remarks       = @row_remarks,
             @p_status        = @row_status,
             @p_usr_id        = @p_usr_id;
        RETURN;
    END
    ELSE IF @p_entity_type = N'obligation-execution'
    BEGIN
        DECLARE @ex_action              NVARCHAR(500) = JSON_VALUE(@p_payload, '$.action');
        DECLARE @ex_execution_freq_id   BIGINT        = TRY_CAST(JSON_VALUE(@p_payload, '$.executionFrequencyId') AS BIGINT);
        DECLARE @ex_trigger_condition   NVARCHAR(500) = JSON_VALUE(@p_payload, '$.triggerCondition');
        DECLARE @ex_responsible_party   NVARCHAR(250) = JSON_VALUE(@p_payload, '$.responsibleParty');
        DECLARE @ex_due_within          NVARCHAR(120) = JSON_VALUE(@p_payload, '$.dueWithin');
        EXEC dbo.sp_cm_obligation_execution_save
             @p_id                     = @p_id,
             @p_obligation_id          = @obligation_id,
             @p_action                 = @ex_action,
             @p_execution_frequency_id = @ex_execution_freq_id,
             @p_trigger_condition      = @ex_trigger_condition,
             @p_responsible_party      = @ex_responsible_party,
             @p_due_within             = @ex_due_within,
             @p_remarks                = @row_remarks,
             @p_status                 = @row_status,
             @p_usr_id                 = @p_usr_id;
        RETURN;
    END
    ELSE IF @p_entity_type = N'obligation-assurance'
    BEGIN
        DECLARE @asr_verification_method NVARCHAR(500) = JSON_VALUE(@p_payload, '$.verificationMethod');
        DECLARE @asr_scope               NVARCHAR(500) = JSON_VALUE(@p_payload, '$.scope');
        DECLARE @asr_frequency_id        BIGINT        = TRY_CAST(JSON_VALUE(@p_payload, '$.assuranceFrequencyId') AS BIGINT);
        DECLARE @asr_party               NVARCHAR(250) = JSON_VALUE(@p_payload, '$.assuranceParty');
        DECLARE @asr_trigger_mode        NVARCHAR(20)  = JSON_VALUE(@p_payload, '$.triggerMode');
        DECLARE @asr_event_type_id       BIGINT        = TRY_CAST(JSON_VALUE(@p_payload, '$.eventTypeId') AS BIGINT);
        DECLARE @asr_sla_days            INT           = TRY_CAST(JSON_VALUE(@p_payload, '$.slaDays') AS INT);
        EXEC dbo.sp_cm_obligation_assurance_save
             @p_id                     = @p_id,
             @p_obligation_id          = @obligation_id,
             @p_verification_method    = @asr_verification_method,
             @p_scope                  = @asr_scope,
             @p_assurance_frequency_id = @asr_frequency_id,
             @p_assurance_party        = @asr_party,
             @p_trigger_mode           = @asr_trigger_mode,
             @p_event_type_id          = @asr_event_type_id,
             @p_sla_days               = @asr_sla_days,
             @p_remarks                = @row_remarks,
             @p_status                 = @row_status,
             @p_usr_id                 = @p_usr_id;
        RETURN;
    END
    ELSE IF @p_entity_type = N'obligation-event-response'
    BEGIN
        DECLARE @evt_trigger_event   NVARCHAR(500)  = JSON_VALUE(@p_payload, '$.triggerEvent');
        DECLARE @evt_response_action NVARCHAR(500)  = JSON_VALUE(@p_payload, '$.responseAction');
        DECLARE @evt_sla_value       INT            = TRY_CAST(JSON_VALUE(@p_payload, '$.slaValue') AS INT);
        DECLARE @evt_sla_unit        NVARCHAR(40)   = JSON_VALUE(@p_payload, '$.slaUnit');
        DECLARE @evt_escalation_path NVARCHAR(250)  = JSON_VALUE(@p_payload, '$.escalationPath');
        -- 086: the event and the deadline in days.
        DECLARE @evt_event_type_id   BIGINT         = TRY_CAST(JSON_VALUE(@p_payload, '$.eventTypeId') AS BIGINT);
        DECLARE @evt_sla_days        INT            = TRY_CAST(JSON_VALUE(@p_payload, '$.slaDays') AS INT);
        EXEC dbo.sp_cm_obligation_event_response_save
             @p_id              = @p_id,
             @p_obligation_id   = @obligation_id,
             @p_trigger_event   = @evt_trigger_event,
             @p_response_action = @evt_response_action,
             @p_sla_value       = @evt_sla_value,
             @p_sla_unit        = @evt_sla_unit,
             @p_escalation_path = @evt_escalation_path,
             @p_event_type_id   = @evt_event_type_id,
             @p_sla_days        = @evt_sla_days,
             @p_remarks         = @row_remarks,
             @p_status          = @row_status,
             @p_usr_id          = @p_usr_id;
        RETURN;
    END
    ELSE IF @p_entity_type = N'obligation-constraint'
    BEGIN
        DECLARE @cn_prohibited_condition NVARCHAR(500) = JSON_VALUE(@p_payload, '$.prohibitedCondition');
        DECLARE @cn_scope                NVARCHAR(500) = JSON_VALUE(@p_payload, '$.scope');
        DECLARE @cn_exception_policy     NVARCHAR(500) = JSON_VALUE(@p_payload, '$.exceptionPolicy');
        EXEC dbo.sp_cm_obligation_constraint_save
             @p_id                   = @p_id,
             @p_obligation_id        = @obligation_id,
             @p_prohibited_condition = @cn_prohibited_condition,
             @p_scope                = @cn_scope,
             @p_exception_policy     = @cn_exception_policy,
             @p_remarks              = @row_remarks,
             @p_status               = @row_status,
             @p_usr_id               = @p_usr_id;
        RETURN;
    END
    ELSE IF @p_entity_type = N'obligation-retention'
    BEGIN
        DECLARE @rt_retained_object    NVARCHAR(250) = JSON_VALUE(@p_payload, '$.retainedObject');
        DECLARE @rt_min_value          INT           = TRY_CAST(JSON_VALUE(@p_payload, '$.minRetentionValue') AS INT);
        DECLARE @rt_min_unit           NVARCHAR(40)  = JSON_VALUE(@p_payload, '$.minRetentionUnit');
        DECLARE @rt_max_value          INT           = TRY_CAST(JSON_VALUE(@p_payload, '$.maxRetentionValue') AS INT);
        DECLARE @rt_max_unit           NVARCHAR(40)  = JSON_VALUE(@p_payload, '$.maxRetentionUnit');
        DECLARE @rt_disposal_policy    NVARCHAR(250) = JSON_VALUE(@p_payload, '$.disposalPolicy');
        EXEC dbo.sp_cm_obligation_retention_save
             @p_id                  = @p_id,
             @p_obligation_id       = @obligation_id,
             @p_retained_object     = @rt_retained_object,
             @p_min_retention_value = @rt_min_value,
             @p_min_retention_unit  = @rt_min_unit,
             @p_max_retention_value = @rt_max_value,
             @p_max_retention_unit  = @rt_max_unit,
             @p_disposal_policy     = @rt_disposal_policy,
             @p_remarks             = @row_remarks,
             @p_status              = @row_status,
             @p_usr_id              = @p_usr_id;
        RETURN;
    END

    RAISERROR('cm_manage_obligation_taxonomy: unknown entity_type %s.', 16, 1, @p_entity_type);
END
GO

-- fn_cm_assurance_specs_for_event (from 038): reads Event Response.
CREATE OR ALTER FUNCTION GRAC_New.fn_cm_assurance_specs_for_event(@p_event_type_id BIGINT)
RETURNS TABLE
AS
RETURN
(
    -- 086: the obligations an event raises are now the EVENT RESPONSE
    -- obligations for that event; an assurance spec can no longer be
    -- event driven.  The function keeps its name and its columns, so the
    -- manual raise (040) and the people auto-raise trigger (038) read it
    -- unchanged:
    --   assurance_spec_id    NULL -- assurance_checklist_item's FK to the
    --                        spec is nullable, and there is no spec
    --   verification_method  the response action (the checklist snapshot
    --                        column is 500 wide)
    SELECT
        CAST(NULL AS BIGINT)                AS assurance_spec_id,
        r.obligation_id,
        LEFT(r.response_action, 500)        AS verification_method,
        CAST(NULL AS NVARCHAR(250))         AS assurance_party,
        CAST(NULL AS NVARCHAR(500))         AS scope,
        r.sla_days,
        LEFT(COALESCE(ro.obligation_name, ro.obligation_text,
                      CONCAT(N'Obligation #', ro.obligation_id)), 500) AS obligation_name
    FROM GRAC_New.obligation_event_response r
    JOIN GRAC_New.requirement_obligation ro
      ON ro.obligation_id = r.obligation_id
     AND ro.status = N'Active'
    WHERE r.status        = N'Active'
      AND r.event_type_id = @p_event_type_id
);
GO


-- ---------------------------------------------------------------------
-- 6. Report
-- ---------------------------------------------------------------------
PRINT '086 complete.';
PRINT '  Assurance is Scheduled only; event-driven rules are Event Response rows.';
PRINT '  Next: PracticeManagement 513, then restart both APIs.';
GO

-- 086-a  Converted (this and earlier runs)
SELECT N'086-a converted' AS [Check], c.obligation_id AS ObligationId,
       COALESCE(ro.obligation_name, LEFT(ro.obligation_text, 120)) AS Obligation,
       e.event_name AS Event, er.sla_days AS DueWithinDays
FROM   GRAC_New.migration_086_assurance_conversion c
JOIN   GRAC_New.requirement_obligation ro ON ro.obligation_id = c.obligation_id
JOIN   GRAC_New.obligation_event_response er ON er.event_response_id = c.event_response_id
LEFT JOIN GRAC_New.event_type_master e ON e.event_type_id = er.event_type_id
ORDER BY c.obligation_id;
GO

-- 086-b  NOT converted: still event driven (obligation not typed
--        Assurance, or it already had an active Event Response).  Fix by
--        hand in Obligation Master, then re-run 086.
SELECT N'086-b not converted' AS [Check], s.obligation_id AS ObligationId,
       t.type_code AS ObligationType,
       CASE WHEN EXISTS (SELECT 1 FROM GRAC_New.obligation_event_response er
                         WHERE er.obligation_id = s.obligation_id AND er.status = N'Active')
            THEN N'already has an active Event Response'
            ELSE N'obligation is not typed Assurance' END AS Reason
FROM   GRAC_New.obligation_assurance_spec s
JOIN   GRAC_New.requirement_obligation ro ON ro.obligation_id = s.obligation_id
LEFT JOIN GRAC_New.obligation_type_master t ON t.obligation_type_id = ro.obligation_type_id
WHERE  s.status = N'Active' AND s.trigger_mode = N'EventDriven';
GO

-- 086-c  Event Response obligations with NO event yet (written before
--        086 with free text only).  They are not raised by any event
--        until someone picks one in Obligation Master.
SELECT N'086-c needs an event' AS [Check], er.obligation_id AS ObligationId,
       COALESCE(ro.obligation_name, LEFT(ro.obligation_text, 120)) AS Obligation,
       er.trigger_event AS OldTriggerText
FROM   GRAC_New.obligation_event_response er
JOIN   GRAC_New.requirement_obligation ro ON ro.obligation_id = er.obligation_id
WHERE  er.status = N'Active' AND er.event_type_id IS NULL
ORDER BY er.obligation_id;
GO

-- 086-d  Approval bundles still waiting that would set an assurance spec
--        to Event Driven.  Approving one now fails with 52837 -- send it
--        back so the maker re-submits it as Event Response.
SELECT N'086-d pending event-driven assurance' AS [Check],
       cm.change_request_id AS ChangeRequestId, cm.bundle_id AS BundleId,
       cm.maker_user AS Maker, cm.entered_dt AS SubmittedOn
FROM   GRAC_New.change_management cm
WHERE  cm.status = N'Pending Approval'
  AND  cm.entity_type = N'obligation-assurance'
  AND  JSON_VALUE(cm.proposed_data_json, '$.triggerMode') = N'EventDriven';
GO

-- Re-enable execution: harmless when the preflight passed, essential
-- when it did not.
SET NOEXEC OFF;
GO
