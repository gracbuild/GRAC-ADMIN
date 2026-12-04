/* =====================================================================
   bulk_upload_reference_values.sql
   READ ONLY. Lists the values the Bulk Upload workbook accepts on THIS
   database -- the same lists the template's ReferenceValues sheet is
   filled from when it is downloaded from the Bulk Upload screen.

   Run in SSMS against the target database (e.g. grac_newphase_uat).
   Copy the result grids into the workbook / give them to whoever fills it.

   State obligations have NO fixed list: attribute, operator, value, unit
   and tolerance are free text on the Obligation Master screen too.
   Result 6 shows what is already in use, as a style guide.
   ===================================================================== */
SET NOCOUNT ON;

-- 1. Obligation types the workbook loads (one sheet each)
SELECT type_code AS ObligationType, type_name AS TypeName, status AS Status
FROM GRAC_New.obligation_type_master
WHERE type_code IN (N'State', N'Execution', N'Assurance', N'EventResponse', N'Constraint')
ORDER BY display_order;

-- 2. Event Response: eventDomain + event (name or code both accepted)
SELECT root.event_name AS eventDomain, root.event_code AS DomainCode,
       leaf.event_name AS event,      leaf.event_code AS EventCode,
       leaf.description AS Description
FROM GRAC_New.event_type_master leaf
JOIN GRAC_New.event_type_master root ON root.event_type_id = leaf.parent_event_type_id
WHERE leaf.status = N'Active' AND root.status = N'Active'
ORDER BY root.display_order, leaf.display_order;

-- 3. Frequencies: executionFrequency / assuranceFrequency / evidence assuranceFrequency
--    (value or label). Use Event Response, not 'Event Driven', for event-raised work.
SELECT option_value AS Value, option_label AS Label
FROM GRAC_New.reference_option
WHERE option_group = N'frequency-types' AND status = N'Active'
ORDER BY display_order, option_label;

-- 4. Evidence types: evidenceTypeCode (code or name)
SELECT evidence_type_name AS Name, evidence_type_code AS Code
FROM GRAC_New.evidence_type_master
WHERE is_active = 1
ORDER BY display_order, evidence_type_name;

-- 5. Evidence cadence
SELECT option_value AS evidenceCadence, option_label AS Label
FROM GRAC_New.reference_option
WHERE option_group = N'evidence-cadence' AND status = N'Active'
ORDER BY display_order;

-- 6. State rules already in use (style guide only -- not a restriction)
SELECT operator AS Operator, COUNT(*) AS TimesUsed,
       MIN(attribute) AS ExampleAttribute, MIN(value) AS ExampleValue, MIN(unit) AS ExampleUnit
FROM GRAC_New.obligation_state_rule
WHERE status = N'Active'
GROUP BY operator
ORDER BY COUNT(*) DESC;

SELECT unit AS Unit, COUNT(*) AS TimesUsed
FROM GRAC_New.obligation_state_rule
WHERE status = N'Active' AND NULLIF(LTRIM(RTRIM(unit)), N'') IS NOT NULL
GROUP BY unit
ORDER BY COUNT(*) DESC;
