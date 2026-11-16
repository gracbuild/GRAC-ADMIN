-- =====================================================================
-- 086 ROLLBACK -- event-driven obligations back to Assurance
--
-- Undoes 086 from its logs:
--   * every converted obligation is re-typed as it was, its assurance
--     spec re-activated, its Event Response row set Inactive and its
--     evidence links moved back;
--   * Event Response deadlines return to their original value + unit;
--   * assurance specs 086 stamped 'Scheduled' return to unclassified;
--   * the 'EventDriven' trigger mode option is re-activated;
--   * the five procedures / function are restored from 028 / 038;
--   * event_type_id / sla_days are dropped and trigger_event is NOT NULL
--     again (a row with no text gets its event's name first).
--
-- An Event Response created AFTER 086 is kept (Active), with its event
-- name written into trigger_event so it survives the column drop -- it
-- loses its event link, because the column goes.
--
-- Run PracticeManagement 513's rollback FIRST.
-- ASCII-only.
-- =====================================================================
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF OBJECT_ID('GRAC_New.migration_086_assurance_conversion','U') IS NULL
BEGIN
    RAISERROR('086 rollback: 086 is not applied (its log table is missing). Nothing was changed.', 16, 1);
    SET NOEXEC ON;
END
GO

-- 1. Restore procedures first, so nothing compiled after this point
--    references the columns being dropped.
-- sp_cm_obligation_assurance_save -- 038 body.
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

    IF @p_trigger_mode IS NOT NULL
       AND NOT EXISTS(
            SELECT 1 FROM GRAC_New.reference_option ro
            WHERE ro.option_group = N'assurance-trigger-modes'
              AND ro.option_value = @p_trigger_mode
              AND ro.status = N'Active')
        THROW 52833, 'sp_cm_obligation_assurance_save: invalid assurance trigger mode.', 1;

    IF @p_trigger_mode = N'EventDriven'
    BEGIN
        IF @p_event_type_id IS NULL
            THROW 52834, 'sp_cm_obligation_assurance_save: an event is required for event-driven assurance.', 1;

        IF NOT EXISTS(
            SELECT 1
            FROM GRAC_New.event_type_master e
            JOIN GRAC_New.event_type_master p ON p.event_type_id = e.parent_event_type_id
            WHERE e.event_type_id = @p_event_type_id
              AND e.status = N'Active'
              AND p.status = N'Active')
            THROW 52835, 'sp_cm_obligation_assurance_save: event must be an active event under an active domain.', 1;
    END
    ELSE
    BEGIN
        SET @p_event_type_id = NULL;
        -- An SLA is measured from an event, so it is meaningless on a
        -- scheduled spec.  Clear rather than throw, so switching modes
        -- cleans up after itself.
        SET @p_sla_days = NULL;
    END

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

-- sp_cm_obligation_event_response_get -- 028 body.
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
        e.remarks            AS Remarks,
        e.status             AS Status,
        e.entered_by         AS EnteredBy,
        e.entered_dt         AS EnteredDt,
        e.updated_by         AS UpdatedBy,
        e.updated_dt         AS UpdatedDt
    FROM GRAC_New.obligation_event_response e
    WHERE e.obligation_id = @p_obligation_id
      AND (@p_include_inactive = 1 OR e.status = N'Active')
    ORDER BY e.entered_dt DESC, e.event_response_id DESC;
END
GO

-- sp_cm_obligation_event_response_save -- 028 body.
CREATE OR ALTER PROCEDURE dbo.sp_cm_obligation_event_response_save
    @p_id              BIGINT       = 0,
    @p_obligation_id   BIGINT,
    @p_trigger_event   NVARCHAR(500),
    @p_response_action NVARCHAR(1000),
    @p_sla_value       INT           = NULL,
    @p_sla_unit        NVARCHAR(30)  = NULL,
    @p_escalation_path NVARCHAR(500) = NULL,
    @p_remarks         NVARCHAR(MAX) = NULL,
    @p_status          NVARCHAR(30)  = N'Active',
    @p_usr_id          NVARCHAR(100) = 'system'
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;

    IF @p_obligation_id IS NULL OR @p_obligation_id <= 0
        THROW 52840, 'sp_cm_obligation_event_response_save: @p_obligation_id required.', 1;
    IF NULLIF(LTRIM(RTRIM(@p_trigger_event)), N'') IS NULL
        THROW 52841, 'sp_cm_obligation_event_response_save: @p_trigger_event required.', 1;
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

    DECLARE @new_id BIGINT = @p_id;
    IF ISNULL(@p_id, 0) = 0
    BEGIN
        INSERT INTO GRAC_New.obligation_event_response(
            obligation_id, trigger_event, response_action, sla_value, sla_unit,
            escalation_path, remarks, status, entered_by
        )
        VALUES(@p_obligation_id, @p_trigger_event, @p_response_action, @p_sla_value, @p_sla_unit,
               @p_escalation_path, @p_remarks, @p_status, @p_usr_id);
        SET @new_id = SCOPE_IDENTITY();
    END
    ELSE
    BEGIN
        UPDATE GRAC_New.obligation_event_response
        SET trigger_event    = @p_trigger_event,
            response_action  = @p_response_action,
            sla_value        = @p_sla_value,
            sla_unit         = @p_sla_unit,
            escalation_path  = @p_escalation_path,
            remarks          = @p_remarks,
            status           = @p_status,
            updated_by       = @p_usr_id,
            updated_dt       = SYSUTCDATETIME()
        WHERE event_response_id = @p_id AND obligation_id = @p_obligation_id;
    END

    SELECT @new_id AS Id;
END
GO

-- cm_manage_obligation_taxonomy -- 038 body.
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
        EXEC dbo.sp_cm_obligation_event_response_save
             @p_id              = @p_id,
             @p_obligation_id   = @obligation_id,
             @p_trigger_event   = @evt_trigger_event,
             @p_response_action = @evt_response_action,
             @p_sla_value       = @evt_sla_value,
             @p_sla_unit        = @evt_sla_unit,
             @p_escalation_path = @evt_escalation_path,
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

-- fn_cm_assurance_specs_for_event -- 038 body.
CREATE OR ALTER FUNCTION GRAC_New.fn_cm_assurance_specs_for_event(@p_event_type_id BIGINT)
RETURNS TABLE
AS
RETURN
(
    SELECT
        s.assurance_spec_id,
        s.obligation_id,
        s.verification_method,
        s.assurance_party,
        s.scope,
        s.sla_days,
        LEFT(COALESCE(ro.obligation_name, ro.obligation_text,
                      CONCAT(N'Obligation #', ro.obligation_id)), 500) AS obligation_name
    FROM GRAC_New.obligation_assurance_spec s
    JOIN GRAC_New.requirement_obligation ro
      ON ro.obligation_id = s.obligation_id
     AND ro.status = N'Active'
    WHERE s.status        = N'Active'
      AND s.trigger_mode  = N'EventDriven'
      AND s.event_type_id = @p_event_type_id
);
GO


-- 2. Data
BEGIN TRANSACTION;

IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_cm_assurance_spec_scheduled_only')
    ALTER TABLE GRAC_New.obligation_assurance_spec DROP CONSTRAINT ck_cm_assurance_spec_scheduled_only;

UPDATE er
SET    er.status     = N'Inactive',
       er.updated_by = N'rollback-086',
       er.updated_dt = SYSUTCDATETIME()
FROM   GRAC_New.obligation_event_response er
JOIN   GRAC_New.migration_086_assurance_conversion c ON c.event_response_id = er.event_response_id
WHERE  er.status = N'Active';

UPDATE x
SET    x.status     = N'Inactive',
       x.updated_by = N'rollback-086',
       x.updated_dt = SYSUTCDATETIME()
FROM   GRAC_New.obligation_event_response_evidence_link x
JOIN   GRAC_New.migration_086_evidence_link l
       ON l.obligation_id = x.obligation_id AND l.obligation_evidence_id = x.obligation_evidence_id
WHERE  x.status = N'Active' AND x.entered_by = N'migration-086';

UPDATE a
SET    a.status     = N'Active',
       a.updated_by = N'rollback-086',
       a.updated_dt = SYSUTCDATETIME()
FROM   GRAC_New.obligation_assurance_evidence_link a
JOIN   GRAC_New.migration_086_evidence_link l ON l.assurance_evidence_link_id = a.assurance_evidence_link_id
WHERE  NOT EXISTS (SELECT 1 FROM GRAC_New.obligation_assurance_evidence_link y
                   WHERE y.obligation_id = a.obligation_id
                     AND y.obligation_evidence_id = a.obligation_evidence_id
                     AND y.status = N'Active');

UPDATE s
SET    s.status     = N'Active',
       s.updated_by = N'rollback-086',
       s.updated_dt = SYSUTCDATETIME()
FROM   GRAC_New.obligation_assurance_spec s
JOIN   GRAC_New.migration_086_assurance_conversion c ON c.assurance_spec_id = s.assurance_spec_id
WHERE  NOT EXISTS (SELECT 1 FROM GRAC_New.obligation_assurance_spec y
                   WHERE y.obligation_id = s.obligation_id AND y.status = N'Active');

UPDATE ro
SET    ro.obligation_type_id = c.previous_type_id,
       ro.updated_by         = N'rollback-086',
       ro.updated_dt         = SYSUTCDATETIME()
FROM   GRAC_New.requirement_obligation ro
JOIN   GRAC_New.migration_086_assurance_conversion c ON c.obligation_id = ro.obligation_id;

UPDATE s
SET    s.trigger_mode = NULL,
       s.updated_by   = N'rollback-086',
       s.updated_dt   = SYSUTCDATETIME()
FROM   GRAC_New.obligation_assurance_spec s
JOIN   GRAC_New.migration_086_assurance_mode m ON m.assurance_spec_id = s.assurance_spec_id
WHERE  s.trigger_mode = N'Scheduled' AND s.event_type_id IS NULL;

UPDATE er
SET    er.sla_value  = l.sla_value,
       er.sla_unit   = l.sla_unit,
       er.updated_by = N'rollback-086',
       er.updated_dt = SYSUTCDATETIME()
FROM   GRAC_New.obligation_event_response er
JOIN   GRAC_New.migration_086_event_response_sla l ON l.event_response_id = er.event_response_id;

UPDATE GRAC_New.reference_option
SET    status     = N'Active',
       updated_by = N'rollback-086',
       updated_dt = SYSUTCDATETIME()
WHERE  option_group = N'assurance-trigger-modes'
  AND  option_value = N'EventDriven';

COMMIT;
GO

-- trigger_event becomes NOT NULL again: a row without text gets the name
-- of its event (or a plain placeholder) first.
UPDATE er
SET    er.trigger_event = COALESCE(NULLIF(LTRIM(RTRIM(er.trigger_event)), N''), e.event_name, N'Event')
FROM   GRAC_New.obligation_event_response er
LEFT JOIN GRAC_New.event_type_master e ON e.event_type_id = er.event_type_id
WHERE  NULLIF(LTRIM(RTRIM(er.trigger_event)), N'') IS NULL;
GO

-- 3. Schema
IF EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_cm_event_response_event_type'
                                       AND object_id = OBJECT_ID('GRAC_New.obligation_event_response'))
    DROP INDEX ix_cm_event_response_event_type ON GRAC_New.obligation_event_response;
GO
IF EXISTS (SELECT 1 FROM sys.check_constraints WHERE name = 'ck_cm_event_response_sla_days')
    ALTER TABLE GRAC_New.obligation_event_response DROP CONSTRAINT ck_cm_event_response_sla_days;
GO
IF EXISTS (SELECT 1 FROM sys.foreign_keys WHERE name = 'fk_cm_event_response_event_type')
    ALTER TABLE GRAC_New.obligation_event_response DROP CONSTRAINT fk_cm_event_response_event_type;
GO
IF COL_LENGTH('GRAC_New.obligation_event_response','sla_days') IS NOT NULL
    ALTER TABLE GRAC_New.obligation_event_response DROP COLUMN sla_days;
GO
IF COL_LENGTH('GRAC_New.obligation_event_response','event_type_id') IS NOT NULL
    ALTER TABLE GRAC_New.obligation_event_response DROP COLUMN event_type_id;
GO
IF EXISTS (SELECT 1 FROM sys.columns
           WHERE object_id = OBJECT_ID('GRAC_New.obligation_event_response')
             AND name = 'trigger_event' AND is_nullable = 1)
    ALTER TABLE GRAC_New.obligation_event_response ALTER COLUMN trigger_event NVARCHAR(500) NOT NULL;
GO

-- 4. Logs last: everything above has read them.
DROP TABLE IF EXISTS GRAC_New.migration_086_assurance_conversion;
DROP TABLE IF EXISTS GRAC_New.migration_086_evidence_link;
DROP TABLE IF EXISTS GRAC_New.migration_086_event_response_sla;
DROP TABLE IF EXISTS GRAC_New.migration_086_assurance_mode;
GO

PRINT '086 rollback complete. Restart the Control Management API.';
GO
SET NOEXEC OFF;
GO
