/*
  Obligation Master -- merged full-page form (Phase 3).

  Replaces the previous two-step flow:
      Obligation Master (generic dialog)  ->  Manage Obligation Type Details (page)

  Everything an obligation IS now lives on one page and saves in one click:
      * master fields      (name, description, execution frequency, retention, keywords, status)
      * taxonomy type      (one of the 7 atomic types)
      * typed detail       (fields specific to that type)
      * evidence details   (master-owned specs)
      * evidence links     (M:M attachments to specs owned elsewhere)

  Save posts ONE payload to the 'obligation-composite' entity type.  Under
  maker-checker that dispatcher emits one change_management row per
  sub-entity, tied together by a bundle_id and approved atomically -- so the
  checker can never approve the master while rejecting its typed detail.
  See migrations 031 / 032.

  Reads still use the per-entity GET endpoints ('obligations',
  'obligation-<type>', 'obligation-evidence-links') -- there is deliberately
  no composite read.

  TYPE_SCHEMA below mirrors the SP contract in cm_manage_obligation_taxonomy.
  Keep the two in sync when adding fields.
*/
(function () {
    const ctx = window.cmObligationMasterForm || {};
    const api = (ctx.api || "").replace(/\/$/, "");
    const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content || "";
    // Resolved against the application root (see gracUrl in site.js).
    const appUrl = path => window.gracUrl.app(path);
    const readonly = ctx.mode === "view";

    const message        = document.querySelector("#omfMessage");
    const nameInput      = document.querySelector("#omf-name");
    // Execution Frequency has no common control any more (see the note in
    // ObligationMasterForm.cshtml).  This is now a hidden input: it carries the
    // value loaded from the server and, for an Execution obligation, mirrors
    // whatever the typed panel's Execution Frequency is set to.
    const execFreqField  = document.querySelector("#omf-execution-frequency");
    const retentionInput = document.querySelector("#omf-retention");
    const keywordsInput  = document.querySelector("#omf-keywords");
    // Obligation Description -- bound to requirement_obligation.obligation_text.
    // Replaced the Remarks box in migration 055; remarks is a back-end column
    // now and this form neither reads nor posts it.
    const descriptionInput = document.querySelector("#omf-description");
    const statusSelect   = document.querySelector("#omf-status");
    const typeSelect     = document.querySelector("#omf-type");
    const typeDescription= document.querySelector("#omf-type-description");
    const typedWrap      = document.querySelector("#omf-typed-detail-wrap");
    const typedHeading   = document.querySelector("#omf-typed-heading");
    const typedSubheading= document.querySelector("#omf-typed-subheading");
    const typedFields    = document.querySelector("#omf-typed-fields");
    const typeChip       = document.querySelector("#omf-type-chip");
    const evidenceNote   = document.querySelector("#omf-evidence-type-note");
    const evidenceBody   = document.querySelector("#omf-evidence-body");
    const addEvidenceBtn = document.querySelector("#omfAddEvidence");
    // Source Statement Mapping (056).
    const statementTreeHost   = document.querySelector("#omfStatementTree");
    const statementSearchBox  = document.querySelector("#omfStatementSearch");
    const statementCountLabel = document.querySelector("#omfStatementCount");
    const saveBtn        = document.querySelector("#omfSave");
    const cancelBtn      = document.querySelector("#omfCancel");
    const confirmHost    = document.querySelector("#omfConfirm");
    const confirmBody    = document.querySelector("#omfConfirmBody");
    const confirmAccept  = document.querySelector("#omfConfirmAccept");

    // Per-type field schemas.  Mirrors dbo.cm_manage_obligation_taxonomy.
    // 'Evidence' is intentionally absent: standalone Evidence obligations
    // carry no typed-detail row, they express themselves through the
    // master-owned Evidence Details grid.
    //
    // ---- `hidden: true` ------------------------------------------------
    // A field retired from the UI but KEPT in the schema.  It is never drawn,
    // never required, and never blocks Save -- but its stored value is still
    // read on load and written straight back on save.
    //
    // Deleting the entry instead would destroy data.  Every
    // sp_cm_obligation_<type>_save assigns every column on UPDATE rather than
    // COALESCEing them, so a field the form stops sending is written back as
    // NULL.  A plain deletion would therefore wipe that column on the next
    // edit of every existing obligation of that type -- silently, and only
    // for the records someone happened to re-save, which is the worst
    // possible distribution for a data loss.
    //
    // `hidden` is NOT the same as `showWhen` returning false.  showWhen means
    // "this no longer applies, clear it" and DOES send NULL (the Assurance
    // cascade depends on that).  hidden means "the form no longer asks, keep
    // what is stored".  See buildTypedDetailPayload.
    //
    // To genuinely retire a column: drop the entry here AND write a migration
    // that nulls it, so the intent is recorded rather than inferred from
    // whoever edited last.
    const TYPE_SCHEMA = {
        State: {
            heading: "State Rule",
            subheading: "Positive parametric assertion (e.g. password.length >= 12).",
            fields: [
                { name: "attribute", label: "Attribute", type: "text", required: true, hint: "e.g. password.length" },
                { name: "operator",  label: "Operator",  type: "text", required: true, hint: "e.g. >=, =, in, contains" },
                { name: "value",     label: "Value",     type: "text", required: true, hint: "e.g. 12, true, AES-256" },
                { name: "unit",      label: "Unit",      type: "text", hint: "e.g. characters, days" },
                { name: "tolerance", label: "Tolerance", type: "text" }
            ]
        },
        Execution: {
            heading: "Execution Spec",
            subheading: "What must be done and when.",
            fields: [
                { name: "action",               label: "Action",              type: "textarea", required: true, full: true },
                { name: "executionFrequencyId", label: "Execution Frequency", type: "reference", refGroup: "frequency-types" },
                { name: "dueWithin",            label: "Due Within",          type: "text", hint: "e.g. 30 days, quarter-end" },
                // Removed from the panel; see the `hidden: true` note above.
                { name: "triggerCondition",     label: "Trigger Condition",   type: "text", hidden: true },
                { name: "responsibleParty",     label: "Responsible Party",   type: "text", hidden: true }
            ]
        },
        // Migration 086: an Assurance obligation is SCHEDULED only, so the
        // panel no longer asks for a trigger mode -- the frequency is the
        // whole "when".  An obligation raised every time something happens
        // is an Event Response (below).  sp_cm_obligation_assurance_save
        // stamps trigger_mode = 'Scheduled' itself.
        Assurance: {
            heading: "Assurance Spec",
            subheading: "What must be verified, and how often.",
            fields: [
                { name: "verificationMethod", label: "Verification Method", type: "textarea", required: true, full: true },
                { name: "assuranceFrequencyId", label: "Assurance Frequency", type: "reference", refGroup: "frequency-types",
                  required: true },
                // Removed from the panel; see the `hidden: true` note above.
                { name: "scope",              label: "Scope",               type: "text", hidden: true },
                { name: "assuranceParty",     label: "Assurance Party",     type: "text", hidden: true }
            ]
        },
        // Event Response carries the event cascade (086, moved here from
        // Assurance):  People / Asset -> the event (Onboarding, Offboarding,
        // Commissioning, Decommissioning).  `controls: true` re-renders the
        // panel on change, so the Event list follows the People / Asset
        // choice.  Both levels come from event_type_master, so a new event is
        // a data change, not a release.
        EventResponse: {
            heading: "Event Response",
            subheading: "When the event occurs, what must be done and within how many days.",
            fields: [
                // UI-only step: the server stores only the leaf event, which
                // already knows its parent.
                { name: "eventDomainId",  label: "Applies To",      type: "event-domain", required: true, controls: true, transient: true,
                  hint: "People or Asset." },
                { name: "eventTypeId",    label: "Event",           type: "event-leaf", required: true,
                  hint: "This response is raised every time the selected event occurs." },
                { name: "responseAction", label: "Response Action", type: "textarea", required: true, full: true },
                // Interval, not a date: the rule applies to every future
                // occurrence, so the runtime layer resolves this against the
                // event date into a concrete due date.  Days only (086) --
                // SLA Value / SLA Unit were converted to days and retired.
                { name: "slaDays",        label: "Due Within (days)", type: "number",
                  hint: "Days after the event to complete this. Leave blank for no deadline." },
                // Removed from the panel; see the `hidden: true` note above.
                // Trigger Event is the free text 086 replaced with the event
                // picker -- kept so a stored value is not wiped on edit.
                { name: "triggerEvent",   label: "Trigger Event",   type: "textarea", hidden: true },
                { name: "escalationPath", label: "Escalation Path", type: "text", hidden: true }
            ]
        },
        Constraint: {
            heading: "Constraint Rule",
            subheading: "A prohibition -- what must never be true.",
            fields: [
                { name: "prohibitedCondition", label: "Prohibited Condition", type: "textarea", required: true, full: true },
                // Removed from the panel; see the `hidden: true` note above.
                // Constraint is left with a single visible field, which is
                // fine: a prohibition IS the condition, and the panel heading
                // already says so.
                { name: "scope",               label: "Scope",                type: "text", hidden: true },
                { name: "exceptionPolicy",     label: "Exception Policy",     type: "text", hidden: true }
            ]
        },
        Retention: {
            heading: "Retention Spec",
            subheading: "What must be preserved and for how long.",
            fields: [
                { name: "retainedObject",    label: "Retained Object",     type: "text", required: true, hint: "e.g. audit_log, contract_pdf" },
                { name: "minRetentionValue", label: "Min Retention Value", type: "number" },
                { name: "minRetentionUnit",  label: "Min Retention Unit",  type: "select", options: ["", "Days", "Weeks", "Months", "Years"] },
                { name: "maxRetentionValue", label: "Max Retention Value", type: "number" },
                { name: "maxRetentionUnit",  label: "Max Retention Unit",  type: "select", options: ["", "Days", "Weeks", "Months", "Years"] },
                { name: "disposalPolicy",    label: "Disposal Policy",     type: "text" }
            ]
        }
    };

    // ---- state -------------------------------------------------------
    let typeOptions       = [];
    let frequencyOptions  = [];
    let statusOptions     = [];
    let evidenceTypeOptions = [];
    // Evidence cadence (077): Recurring | OneTime.  Served by the /lookups
    // catch-all over reference_option, so the labels are admin-editable and
    // a third cadence would appear here without a release.
    let evidenceCadenceOptions = [];
    // The conservative answer, and the same value the column defaults to.
    // A new row starts Recurring so forgetting the field cannot quietly
    // un-require a piece of evidence.
    const DEFAULT_EVIDENCE_CADENCE = "Recurring";
    // Event cascade vocabulary (033; on Event Response since 086).
    let eventTypes        = [];      // flat tree rows from event_type_master
    let evidenceRows      = [];   // [{ evidenceTypeId, frequencyId, retentionRequirement, remarks }]
    let currentTypeCode   = "";   // the type currently rendered
    let loadedTypeCode    = "";   // the type as loaded from the server
    let typedDetailId     = 0;
    let typedDetailValues = {};
    let evidenceSeq       = 0;

    // ---- Source Statement Mapping state (056) ------------------------
    // statementNodes  -- Source Structure folders, from 'source-structure'.
    // statementRows   -- every Framework Statement with an IsMapped flag,
    //                    from 'obligation-statement-mappings'.
    // statementSelected is the live selection and the ONLY thing Save reads;
    // IsMapped on statementRows is just the server's starting position, left
    // untouched so a re-render never has to guess what the user changed.
    let statementNodes    = [];
    let statementRows     = [];
    let statementSelected = new Set();      // Set<string frameworkStatementId>
    const statementCollapsed = new Set();   // Set<string node key>, collapsed folders

    // ---- Similar Obligations (duplicate detection) -------------------
    // Ported from the shared dialog's similarConfigs["obligations"] wiring.
    // Warn-only: surfaces existing obligations that share the keywords being
    // typed so the maker can spot a duplicate before saving.  Never blocks Save.
    const SIMILAR = {
        hostId: "similarObligations",
        entity: "obligations-similar",
        title: "Similar Obligations Found",
        emptyResult: "No similar records found.",
        warnMessage: "Similar records found. Please review before saving.",
        columns: [
            ["ObligationName",     "Obligation Name"],
            ["ExecutionFrequency", "Execution Frequency"],
            ["AssuranceFrequency", "Assurance Frequency"],
            ["RetentionPeriod",    "Retention Period"],
            ["EvidenceCount",      "Evidence Count"],
            ["Keywords",           "Existing Keywords"],
            ["Status",             "Status"]
        ]
    };
    let similarRecords     = [];
    let similarKeywords    = [];
    let similarQuickFilter = "";
    let similarSort        = { key: "MatchCount", direction: "desc" };
    let similarTimer       = null;

    init().catch(error => showError(error.message));

    async function init() {
        await Promise.all([loadTypes(), loadLookups(), loadEventTypes()]);

        if (ctx.obligationId) await loadObligation(ctx.obligationId);

        renderEvidence();

        // Independent of the obligation load above: the tree is the same for a
        // new obligation, it just starts with nothing ticked.  Failing to read
        // it must not take the whole form down -- the maker can still save
        // everything else -- so loadStatementMap swallows into an inline
        // message of its own.
        await loadStatementMap();
        // 088: after the statements, because the picker's Available column is
        // derived from the statement selection loadStatementMap just resolved.
        await loadPracticeOptions();

        // Duplicate detection: run once on open (so an edited record with saved
        // keywords shows its peers immediately) and on every keystroke after.
        scheduleSimilarRefresh();

        if (!readonly) {
            keywordsInput.addEventListener("input", scheduleSimilarRefresh);
            typeSelect.addEventListener("change", onTypeChanged);
            addEvidenceBtn?.addEventListener("click", () => {
                evidenceRows.push({ key: `new-${evidenceSeq++}`, evidenceTypeId: "", frequencyId: "",
                                    retentionRequirement: "", remarks: "",
                                    evidenceCadence: DEFAULT_EVIDENCE_CADENCE });
                renderEvidence();
            });
            saveBtn?.addEventListener("click", save);
        }
        cancelBtn.addEventListener("click", goBack);

        confirmHost.addEventListener("click", event => {
            if (event.target.closest("[data-confirm-dismiss]")) dismissConfirm(false);
        });
    }

    // ---- plumbing ----------------------------------------------------
    function buildBaseUrl() { return api || "/control-management-gateway"; }

    async function fetchJson(url, init = {}) {
        const response = await fetch(url, { credentials: "same-origin", ...init });
        const text = await response.text();
        const data = text ? safeParse(text) : {};
        if (!response.ok || data?.success === false) {
            throw new Error(data?.message || data?.error || text || `HTTP ${response.status}`);
        }
        return data;
    }
    function safeParse(text) { try { return JSON.parse(text); } catch { return null; } }
    function apiRows(result) { return result?.data?.[0] || result?.Data?.[0] || []; }

    async function fetchRows(entity, params = {}) {
        const query = Object.entries(params)
            .filter(([, v]) => v !== undefined && v !== null && v !== "")
            .map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(v)}`)
            .join("&");
        return apiRows(await fetchJson(`${buildBaseUrl()}/${entity}${query ? `?${query}` : ""}`));
    }

    // ---- lookups -----------------------------------------------------
    // Retired Obligation Types.  Both are cross-cutting concerns, not kinds of
    // obligation, and neither is a valid choice on this form:
    //   * Evidence  -- every type attaches evidence through the master-owned
    //                  Evidence Details grid, so a standalone Evidence
    //                  obligation is a duplicate way to say the same thing.
    //   * Retention -- retention is captured by the Retention Period field.
    // Filtered here rather than deactivated in obligation_type_master so that
    // records already saved under either code still read back correctly; see
    // the reinstate branch below.
    const RETIRED_TYPE_CODES = new Set(["Evidence", "Retention"]);

    async function loadTypes() {
        const rows = await fetchRows("obligation-types");
        const seen = new Set();
        typeOptions = rows.map(r => ({
            code: String(r.TypeCode ?? r.typeCode ?? ""),
            name: String(r.TypeName ?? r.typeName ?? ""),
            description: String(r.Description ?? r.description ?? "")
        })).filter(t => t.code && !seen.has(t.code) && seen.add(t.code))
           .filter(t => !RETIRED_TYPE_CODES.has(t.code));
        renderTypeOptions();
    }

    // Kept separate from loadTypes so an existing obligation saved under a
    // retired type can put its own code back on the list before the form binds
    // to it -- dropping the option would silently blank the field on edit.
    function renderTypeOptions() {
        typeSelect.innerHTML = `<option value="">-- Select Type --</option>` + typeOptions
            .map(t => `<option value="${escapeHtml(t.code)}">${escapeHtml(t.name)}</option>`).join("");
    }

    function reinstateRetiredType(code) {
        if (!code || !RETIRED_TYPE_CODES.has(code)) return;
        if (typeOptions.some(t => t.code === code)) return;
        typeOptions.push({ code, name: `${code} (retired)`, description: "This obligation type is no longer offered for new records." });
        renderTypeOptions();
    }

    // One /lookups round-trip serves frequency, status and evidence-type
    // options -- the endpoint returns every group in a single result set
    // keyed by LookupKey.
    async function loadLookups() {
        const rows = apiRows(await fetchJson(`${buildBaseUrl()}/lookups`));
        // De-duplicated on Value.  /lookups is a UNION of branches and a
        // catch-all over reference_option, so a group can legitimately come
        // back twice (an older deployment of cm_get_reference_data, or a
        // duplicate reference_option row entered through admin).  Trigger Mode
        // showed Scheduled / Event Driven twice for exactly this reason.
        // Filtering here fixes every group at once instead of one dropdown.
        const byKey = key => {
            const seen = new Set();
            return rows
                .filter(r => String(r.LookupKey ?? r.lookupKey ?? "").toLowerCase() === key)
                .map(r => ({ value: String(r.Value ?? r.value ?? ""), label: String(r.Label ?? r.label ?? "") }))
                .filter(o => o.value && !seen.has(o.value) && seen.add(o.value));
        };

        frequencyOptions = byKey("frequency-master");
        if (frequencyOptions.length === 0) frequencyOptions = byKey("frequency-types");
        statusOptions = byKey("status-active");
        if (statusOptions.length === 0) statusOptions = [{ value: "Active", label: "Active" }, { value: "Inactive", label: "Inactive" }];
        evidenceTypeOptions = byKey("evidence-types");
        evidenceCadenceOptions = byKey("evidence-cadence");
        // Falling back to a hard-coded pair would hide a failed migration
        // behind a working-looking dropdown, so the grid reports it instead
        // (see renderEvidence) rather than inventing options.

        // Assurance trigger modes are no longer read: since migration 086 an
        // Assurance obligation is Scheduled only and the save procedure
        // stamps the mode itself.

        statusSelect.innerHTML = statusOptions
            .map(o => `<option value="${escapeHtml(o.value)}">${escapeHtml(o.label)}</option>`).join("");
        statusSelect.value = "Active";
    }

    // ---- event taxonomy (033) ----------------------------------------
    // One flat read; the cascade is derived client-side from
    // ParentEventTypeId so a single call serves every level.
    async function loadEventTypes() {
        try {
            const rows = await fetchRows("event-types");
            eventTypes = rows.map(r => ({
                id: String(r.EventTypeId ?? r.Id ?? ""),
                parentId: r.ParentEventTypeId === null || r.ParentEventTypeId === undefined
                    ? "" : String(r.ParentEventTypeId),
                code: String(r.EventCode ?? ""),
                name: String(r.EventName ?? ""),
                subjectEntity: String(r.SubjectEntity ?? ""),
                isDomain: r.IsDomain === true || r.IsDomain === 1 || String(r.IsDomain) === "1"
            })).filter(e => e.id);
        } catch { eventTypes = []; }
    }

    function eventDomains() {
        return eventTypes.filter(e => e.isDomain);
    }
    function eventLeaves(domainId) {
        if (!domainId) return [];
        return eventTypes.filter(e => !e.isDomain && e.parentId === String(domainId));
    }

    // ---- load existing obligation ------------------------------------
    async function loadObligation(id) {
        const rows = await fetchRows("obligations", { id, status: "" });
        const ob = rows[0] || {};

        nameInput.value      = ob.ObligationName ?? ob.obligationName ?? "";
        execFreqField.value  = String(ob.ExecutionFrequencyId ?? ob.executionFrequencyId ?? "");
        retentionInput.value = ob.RetentionPeriod ?? ob.RetentionRequirement ?? ob.retentionRequirement ?? "";
        keywordsInput.value  = ob.Keywords ?? ob.keywords ?? "";
        descriptionInput.value = ob.ObligationText ?? ob.obligationText ?? "";
        statusSelect.value   = ob.Status ?? ob.status ?? "Active";

        evidenceRows = parseJsonArray(ob.EvidenceRequirementsJson ?? ob.evidenceRequirementsJson)
            .map(e => ({
                key: `existing-${evidenceSeq++}`,
                evidenceTypeId: String(e.EvidenceTypeId ?? e.evidenceTypeId ?? ""),
                frequencyId: String(e.FrequencyId ?? e.frequencyId ?? ""),
                retentionRequirement: e.RetentionRequirement ?? e.retentionRequirement ?? "",
                evidenceCadence: String(e.EvidenceCadence ?? e.evidenceCadence ?? DEFAULT_EVIDENCE_CADENCE),
                remarks: e.Remarks ?? e.remarks ?? ""
            }));

        const typeCode = String(ob.TypeCode ?? ob.typeCode ?? "");
        if (typeCode) {
            reinstateRetiredType(typeCode);
            typeSelect.value = typeCode;
            currentTypeCode = typeCode;
            loadedTypeCode  = typeCode;
            await loadTypedDetail(id, typeCode);
        }
        renderTypedDetail();
    }

    async function loadTypedDetail(obligationId, typeCode) {
        const entity = typeEntity(typeCode);
        if (!entity) { typedDetailValues = {}; typedDetailId = 0; return; }
        try {
            // NOTE: the parent obligation is passed as `id`, not `obligationId`.
            // RepositoryQuery has no ObligationId property, so an `obligationId`
            // query param is silently dropped before it ever reaches the
            // dispatcher.  cm_get_obligation_taxonomy falls back to @p_id for
            // exactly this reason (see 029's header).  Passing `obligationId`
            // here would make typed detail always load empty on edit.
            const rows = await fetchRows(entity, { id: obligationId });
            const row = rows[0] || {};
            typedDetailId = Number(row.Id ?? row.id ?? 0) || 0;
            typedDetailValues = {};
            (TYPE_SCHEMA[typeCode]?.fields || []).forEach(f => {
                const pascal = f.name.charAt(0).toUpperCase() + f.name.slice(1);
                const v = row[pascal] ?? row[f.name];
                typedDetailValues[f.name] = v === null || v === undefined ? "" : String(v);
            });
            // eventDomainId is a UI-only cascade step and is therefore not a
            // stored column.  The get proc returns the parent domain of the
            // saved event as EventDomainId so the first cascade level can be
            // pre-selected on edit; without this the Event dropdown would
            // render empty even though an event is saved.  The event lives on
            // the Event Response spec since migration 086.
            if (typeCode === "EventResponse") {
                const domain = row.EventDomainId ?? row.eventDomainId;
                typedDetailValues.eventDomainId =
                    domain === null || domain === undefined ? "" : String(domain);
            }
        } catch {
            typedDetailValues = {};
            typedDetailId = 0;
        }
    }

    function typeEntity(typeCode) {
        return ({
            State: "obligation-state",
            Execution: "obligation-execution",
            Assurance: "obligation-assurance",
            EventResponse: "obligation-event-response",
            Constraint: "obligation-constraint",
            Retention: "obligation-retention"
        })[typeCode] || null;
    }

    // ---- type change (with discard confirmation) ---------------------
    let confirmResolver = null;

    function onTypeChanged() {
        const next = String(typeSelect.value || "");
        const previous = currentTypeCode;

        // Nothing authored yet, or no real change -> switch silently.
        const hasAuthoredDetail = previous
            && TYPE_SCHEMA[previous]
            && Object.values(typedDetailValues).some(v => String(v ?? "").trim() !== "");

        if (!previous || next === previous || !hasAuthoredDetail) {
            currentTypeCode = next;
            typedDetailValues = {};
            typedDetailId = 0;
            renderTypedDetail();
            return;
        }

        // Authored detail exists and the type is genuinely changing --
        // confirm, because the old typed-detail row is discarded.
        askConfirm(previous, next).then(accepted => {
            if (!accepted) {
                typeSelect.value = previous;   // revert the dropdown
                return;
            }
            currentTypeCode = next;
            typedDetailValues = {};
            typedDetailId = 0;               // 0 => the SP inserts a fresh row
            renderTypedDetail();
        });
    }

    function askConfirm(previousCode, nextCode) {
        const prevLabel = TYPE_SCHEMA[previousCode]?.heading || previousCode;
        const nextLabel = typeOptions.find(t => t.code === nextCode)?.name || nextCode || "none";
        confirmBody.textContent =
            `The ${prevLabel} detail you have entered will be discarded when this obligation `
            + `becomes "${nextLabel}". This cannot be undone once you save.`;
        confirmHost.hidden = false;
        confirmHost.classList.add("is-open");
        return new Promise(resolve => {
            confirmResolver = resolve;
            confirmAccept.onclick = () => dismissConfirm(true);
        });
    }

    function dismissConfirm(accepted) {
        confirmHost.classList.remove("is-open");
        confirmHost.hidden = true;
        const resolve = confirmResolver;
        confirmResolver = null;
        if (resolve) resolve(accepted);
    }

    // ---- typed detail rendering --------------------------------------
    function renderTypedDetail() {
        const schema = TYPE_SCHEMA[currentTypeCode];
        const selected = typeOptions.find(t => t.code === currentTypeCode);
        // Inline hint under the Type select -- empty when nothing is chosen so
        // the row keeps its natural height on a fresh form.
        if (typeDescription) typeDescription.textContent = selected?.description || "";

        // 'Evidence' (and no selection) have no typed-detail form.
        evidenceNote.hidden = currentTypeCode !== "Evidence";

        if (!schema) {
            typedWrap.hidden = true;
            typedFields.innerHTML = "";
            return;
        }

        typedWrap.hidden = false;
        typedHeading.textContent = schema.heading;
        typedSubheading.textContent = schema.subheading;
        // Name the type driving this panel so the dependency on the Type
        // dropdown is stated, not inferred.
        if (typeChip) {
            const label = selected?.name || currentTypeCode;
            typeChip.innerHTML = `<i class="fa-solid fa-tag" aria-hidden="true"></i> ${escapeHtml(label)}`;
            typeChip.hidden = false;
        }
        // Two independent reasons a field is not drawn:
        //   hidden   -- retired from the UI for good, but still carried in the
        //               payload so its stored value survives an edit.
        //   showWhen -- a field that only applies in some states of the
        //               panel (none of the current types uses it since 086
        //               removed the Assurance trigger mode; kept because
        //               buildTypedDetailPayload honours it).
        // Only showWhen affects what the payload sends (see
        // buildTypedDetailPayload); hidden fields are sent as they were loaded.
        const visible = schema.fields.filter(f =>
            !f.hidden && (typeof f.showWhen !== "function" || f.showWhen()));
        typedFields.innerHTML = visible.map(f => renderField(f)).join("");

        if (readonly) return;

        typedFields.querySelectorAll("[data-typed-field]").forEach(el => {
            const name = el.dataset.typedField;
            const field = schema.fields.find(f => f.name === name);
            const commit = () => { typedDetailValues[name] = el.value; };

            if (field?.controls) {
                // A controlling field changes which other fields exist, so it
                // re-renders the panel.  Clear whatever it invalidates first:
                // an event chosen under People must not survive a switch to
                // Asset.
                el.addEventListener("change", () => {
                    commit();
                    if (name === "eventDomainId") typedDetailValues.eventTypeId = "";
                    renderTypedDetail();
                });
                return;
            }

            el.addEventListener("input", commit);
            el.addEventListener("change", commit);
        });
    }

    function renderField(field) {
        const value = typedDetailValues[field.name] ?? "";
        const dis = readonly ? " disabled" : "";
        const req = field.required ? ` <span class="required">*</span>` : "";
        const hint = field.hint ? `<span class="form-field-hint">${escapeHtml(field.hint)}</span>` : "";
        // 12-column grid: long-form inputs take the full row, everything else
        // sits three-to-a-row so a six-field type (Retention) fits in two rows
        // instead of six.
        const span = field.full || field.type === "textarea" ? 12 : 4;
        const cls = `form-field omf-span-${span}`;

        let control;
        if (field.type === "textarea") {
            control = `<textarea data-typed-field="${escapeHtml(field.name)}" rows="2"${dis}>${escapeHtml(value)}</textarea>`;
        } else if (field.type === "number") {
            control = `<input type="number" data-typed-field="${escapeHtml(field.name)}" value="${escapeHtml(value)}"${dis} />`;
        } else if (field.type === "select") {
            control = `<select data-typed-field="${escapeHtml(field.name)}"${dis}>`
                + (field.options || []).map(o =>
                    `<option value="${escapeHtml(o)}"${String(o) === String(value) ? " selected" : ""}>${escapeHtml(o || "-- Select --")}</option>`).join("")
                + `</select>`;
        } else if (field.type === "reference") {
            control = `<select data-typed-field="${escapeHtml(field.name)}"${dis}>`
                + `<option value="">-- Select --</option>`
                + frequencyOptions.map(o =>
                    `<option value="${escapeHtml(o.value)}"${o.value === String(value) ? " selected" : ""}>${escapeHtml(o.label)}</option>`).join("")
                + `</select>`;
        } else if (field.type === "event-domain") {
            control = optionSelect(field, value,
                eventDomains().map(d => ({ value: d.id, label: d.name })),
                "-- Select People / Asset --", dis);
        } else if (field.type === "event-leaf") {
            // Depends on the People / Asset choice one step earlier.
            const domainId = String(typedDetailValues.eventDomainId ?? "");
            const leaves = eventLeaves(domainId).map(l => ({ value: l.id, label: l.name }));
            control = optionSelect(field, value, leaves,
                domainId ? "-- Select Event --" : "-- Select People / Asset first --",
                domainId ? dis : " disabled");
        } else {
            control = `<input type="text" data-typed-field="${escapeHtml(field.name)}" value="${escapeHtml(value)}"${dis} />`;
        }

        return `<div class="${cls}">
            <span class="form-field-label">${escapeHtml(field.label)}${req}</span>
            ${control}${hint}
        </div>`;
    }

    // Shared <select> builder for the cascade field types.
    function optionSelect(field, value, options, placeholder, disabledAttr) {
        return `<select data-typed-field="${escapeHtml(field.name)}"${disabledAttr}>`
            + `<option value="">${escapeHtml(placeholder)}</option>`
            + options.map(o =>
                `<option value="${escapeHtml(o.value)}"${String(o.value) === String(value) ? " selected" : ""}>${escapeHtml(o.label)}</option>`).join("")
            + `</select>`;
    }

    // ---- evidence grid -----------------------------------------------
    // Columns: Evidence Type | Retention Period | Remarks | (actions).
    // Assurance Frequency used to sit between type and retention.  It was
    // removed because assurance cadence belongs to the obligation TYPE -- an
    // Assurance obligation states it on its typed-detail panel -- and asking
    // again per evidence row gave one fact two owners.  row.frequencyId stays
    // in the model and in the save payload so a value stored before this
    // change round-trips untouched instead of being silently cleared.
    function renderEvidence() {
        // An empty cadence lookup means migration 077 has not run, or its
        // reference_option group was removed.  Say so: a blank dropdown on
        // every row looks like a rendering bug and would silently post no
        // cadence at all.
        if (evidenceRows.length > 0 && evidenceCadenceOptions.length === 0)
            showError("Evidence Cadence options are missing. Run migration 077_evidence_cadence.sql, or ask an administrator to restore the 'evidence-cadence' reference options.");

        if (evidenceRows.length === 0) {
            evidenceBody.innerHTML = `<tr><td colspan="5" class="empty">No evidence rows yet.</td></tr>`;
            return;
        }
        const dis = readonly ? " disabled" : "";
        evidenceBody.innerHTML = evidenceRows.map((row, index) => `
            <tr data-evidence-row="${index}">
                <td>
                    <select data-ev-field="evidenceTypeId" data-ev-row="${index}"${dis}>
                        <option value="">-- Select --</option>
                        ${evidenceTypeOptions.map(o =>
                            `<option value="${escapeHtml(o.value)}"${o.value === String(row.evidenceTypeId) ? " selected" : ""}>${escapeHtml(o.label)}</option>`).join("")}
                    </select>
                </td>
                <td>
                    <select data-ev-field="evidenceCadence" data-ev-row="${index}"${dis}>
                        ${evidenceCadenceOptions.map(o =>
                            `<option value="${escapeHtml(o.value)}"${o.value === String(row.evidenceCadence || DEFAULT_EVIDENCE_CADENCE) ? " selected" : ""}>${escapeHtml(o.label)}</option>`).join("")}
                    </select>
                </td>
                <td><input type="text" data-ev-field="retentionRequirement" data-ev-row="${index}" value="${escapeHtml(row.retentionRequirement || "")}"${dis} /></td>
                <td><input type="text" data-ev-field="remarks" data-ev-row="${index}" value="${escapeHtml(row.remarks || "")}"${dis} /></td>
                <td class="omf-ev-actions">
                    ${readonly ? "" : `<button type="button" class="omf-ev-remove" data-ev-remove="${index}" aria-label="Remove evidence row">&times;</button>`}
                </td>
            </tr>`).join("");

        if (readonly) return;
        evidenceBody.querySelectorAll("[data-ev-field]").forEach(el => {
            const handler = () => {
                const idx = Number(el.dataset.evRow);
                if (evidenceRows[idx]) evidenceRows[idx][el.dataset.evField] = el.value;
            };
            el.addEventListener("input", handler);
            el.addEventListener("change", handler);
        });
        evidenceBody.querySelectorAll("[data-ev-remove]").forEach(btn => {
            btn.addEventListener("click", () => {
                evidenceRows.splice(Number(btn.dataset.evRemove), 1);
                renderEvidence();
            });
        });
    }

    // ---- Source Statement Mapping (056) ------------------------------
    //
    // Unmapped | > < | Mapped dual list, the same pattern as Practices -
    // Statement Mapping.  Both sides show the Authority -> Release -> Source
    // Structure -> Framework Statement hierarchy; the left keeps only the
    // statements not mapped yet, the right only the mapped ones.  Ticking
    // statements and pressing > or < moves them between the two lists in
    // the browser only -- nothing is written until Save, which sends what
    // sits in the Mapped list (statementSelected), exactly as before.
    //
    // The two-panel layout is built here rather than in the view so the
    // change ships with the script; the view's single tree and search box
    // are hidden.

    const statementPicked = { left: new Set(), right: new Set() };
    let statementOriginal = new Set();      // server's mapped set, for the badge
    const statementPanels = {};             // side -> { tree, search, count }
    let statementMoveRight = null, statementMoveLeft = null;

    function buildStatementDualLayout() {
        const map = statementTreeHost?.closest(".omf-statement-map");
        if (!map || map.querySelector(".omf-dual")) return;
        map.querySelector(".requirement-control-head")?.setAttribute("hidden", "");
        statementTreeHost.hidden = true;
        const note = map.querySelector(".control-source-note");
        if (note) note.innerHTML = "Release &rarr; Source Structure &rarr; Framework Statements. Tick Framework Statements and use "
            + "<strong>&gt;</strong> to map them or <strong>&lt;</strong> to remove them; changes apply when the Obligation is saved. "
            + "Leave Mapped empty to keep the obligation available on every release.";
        const panel = (side, title, hint) =>
            `<section class="source-map-panel omf-dual-panel">`
            + `<div class="source-map-panel-head"><div><strong>${title}</strong><small data-omf-count="${side}">0 selected</small><small class="map-hint">${hint}</small></div>`
            + `<input type="search" data-omf-search="${side}" placeholder="Search ${side === "left" ? "unmapped" : "mapped"}..." /></div>`
            + `<div class="requirement-control-tree omf-dual-tree" data-omf-tree="${side}"></div></section>`;
        const actions = readonly ? `<div class="omf-dual-actions"></div>`
            : `<div class="omf-dual-actions">`
            + `<button type="button" class="button" data-omf-move="right" title="Map selected statements" aria-label="Map selected statements"><i class="fa-solid fa-angle-right"></i></button>`
            + `<button type="button" class="button" data-omf-move="left" title="Remove selected statements" aria-label="Remove selected statements"><i class="fa-solid fa-angle-left"></i></button>`
            + `</div>`;
        statementTreeHost.insertAdjacentHTML("afterend",
            `<div class="omf-dual">${panel("left", "Unmapped Framework Statements", "Framework Statements not mapped to this obligation.")}`
            + `${actions}${panel("right", "Mapped Framework Statements", "Framework Statements this obligation is written against.")}</div>`);
        for (const side of ["left", "right"]) {
            statementPanels[side] = {
                tree: map.querySelector(`[data-omf-tree="${side}"]`),
                search: map.querySelector(`[data-omf-search="${side}"]`),
                count: map.querySelector(`[data-omf-count="${side}"]`)
            };
        }
        statementMoveRight = map.querySelector('[data-omf-move="right"]');
        statementMoveLeft = map.querySelector('[data-omf-move="left"]');
    }

    async function loadStatementMap() {
        if (!statementTreeHost) return;
        buildStatementDualLayout();
        const loading = `<div class="similar-empty">Loading framework statements...</div>`;
        Object.values(statementPanels).forEach(panel => { if (panel.tree) panel.tree.innerHTML = loading; });
        try {
            const [nodes, rows] = await Promise.all([
                fetchRows("source-structure", { status: "" }),
                fetchRows("obligation-statement-mappings", { id: ctx.obligationId || 0, status: "" })
            ]);
            // Retired / inactive folders are dropped, matching the Practice
            // tree: a statement under a retired node is not something a maker
            // should be picking up for new work.
            statementNodes = nodes.filter(node =>
                !["inactive", "retired"].includes(String(node.Status || "").toLowerCase()));
            statementRows = rows;
            statementSelected = new Set(rows.filter(isMappedRow).map(statementId));
            statementOriginal = new Set(statementSelected);
        } catch (error) {
            statementNodes = [];
            statementRows = [];
            const failed = `<div class="similar-empty">${escapeHtml(error.message || "Could not load framework statements.")}</div>`;
            Object.values(statementPanels).forEach(panel => { if (panel.tree) panel.tree.innerHTML = failed; });
            return;
        }
        renderStatementTree();

        // Search and collapse are wired in view mode too: a reviewer needs to
        // narrow and fold a long tree as much as an editor does, and neither
        // changes anything that could be saved.
        for (const side of ["left", "right"]) {
            const panel = statementPanels[side];
            panel.search?.addEventListener("input", () => renderStatementSide(side));
            panel.tree?.addEventListener("click", event => {
                const toggle = event.target.closest("[data-omf-node-toggle]");
                if (!toggle) return;
                event.preventDefault();
                const key = `${side}|${toggle.dataset.omfNodeToggle}`;
                if (statementCollapsed.has(key)) statementCollapsed.delete(key);
                else statementCollapsed.add(key);
                renderStatementSide(side);
            });
            if (readonly) continue;
            panel.tree?.addEventListener("change", event => {
                const box = event.target.closest("[data-omf-statement]");
                if (!box) return;
                if (box.checked) statementPicked[side].add(String(box.value));
                else statementPicked[side].delete(String(box.value));
                updateStatementCount();
            });
        }
        if (readonly) return;
        // > maps the ticked Unmapped statements, < un-maps the ticked Mapped
        // ones.  Only statementSelected changes; Save does the rest.
        statementMoveRight?.addEventListener("click", () => {
            statementPicked.left.forEach(id => statementSelected.add(id));
            statementPicked.left.clear();
            renderStatementTree();
            // 088: the Available practices are derived from this selection, so
            // the picker below has to be redrawn whenever it moves.
            renderPracticeTree();
        });
        statementMoveLeft?.addEventListener("click", () => {
            statementPicked.right.forEach(id => statementSelected.delete(id));
            statementPicked.right.clear();
            renderStatementTree();
            renderPracticeTree();
        });
    }


    // ===============================================================
    // 088: Practice Mapping picker.
    //
    // Mirrors the Source Statement dual list above it -- same .omf-dual
    // shell, same > < semantics, same "nothing happens until Save".  What
    // differs is where the Available column comes from: it is derived from
    // the statement selection, so ticking a statement above changes the
    // practices on offer here with no network in between.
    //
    // practiceOptions is every active (statement -> practice) pair, fetched
    // once.  practiceSelected is the maker's chosen practice ids.
    // ===============================================================
    const practicePicked = { left: new Set(), right: new Set() };
    const practiceSelected = new Set();     // requirement ids, as strings
    let practiceOptions = [];               // rows from 'statement-practice-options'
    let practiceLoadFailed = false;
    const practicePanels = {};
    let practiceMoveRight = null, practiceMoveLeft = null;

    const practiceTreeHost   = document.querySelector("#omfPracticeTree");
    const practiceSearchBox  = document.querySelector("#omfPracticeSearch");
    const practiceCountLabel = document.querySelector("#omfPracticeCount");
    const practiceNote       = document.querySelector("#omfPracticeNote");

    function buildPracticeDualLayout() {
        const map = practiceTreeHost?.closest(".omf-practice-map");
        if (!map || map.querySelector(".omf-dual")) return;
        map.querySelector(".requirement-control-head")?.setAttribute("hidden", "");
        practiceTreeHost.hidden = true;
        if (practiceNote) {
            practiceNote.innerHTML = readonly
                ? "Practices mapped to this obligation, for the Framework Statements selected above."
                : "Practices mapped to the Framework Statements selected above. Tick practices and use "
                  + "<strong>&gt;</strong> to map them or <strong>&lt;</strong> to remove them; changes apply when the "
                  + "Obligation is saved. A practice is mapped for <em>every</em> selected statement it sits under.";
        }
        const panel = (side, title, hint) =>
            `<section class="source-map-panel omf-dual-panel">`
            + `<div class="source-map-panel-head"><div><strong>${title}</strong><small data-omf-pcount="${side}">0 selected</small><small class="map-hint">${hint}</small></div>`
            + `<input type="search" data-omf-psearch="${side}" placeholder="Search ${side === "left" ? "available" : "mapped"}..." /></div>`
            + `<div class="requirement-control-tree omf-dual-tree" data-omf-ptree="${side}"></div></section>`;
        const actions = readonly ? `<div class="omf-dual-actions"></div>`
            : `<div class="omf-dual-actions">`
            + `<button type="button" class="button" data-omf-pmove="right" title="Map selected practices" aria-label="Map selected practices"><i class="fa-solid fa-angle-right"></i></button>`
            + `<button type="button" class="button" data-omf-pmove="left" title="Remove selected practices" aria-label="Remove selected practices"><i class="fa-solid fa-angle-left"></i></button>`
            + `</div>`;
        practiceTreeHost.insertAdjacentHTML("afterend",
            `<div class="omf-dual">${panel("left", "Available Practices", "Mapped to a selected Framework Statement, not yet to this obligation.")}`
            + `${actions}${panel("right", "Mapped Practices", "Practices this obligation will be mapped to.")}</div>`);
        for (const side of ["left", "right"]) {
            practicePanels[side] = {
                tree: map.querySelector(`[data-omf-ptree="${side}"]`),
                search: map.querySelector(`[data-omf-psearch="${side}"]`),
                count: map.querySelector(`[data-omf-pcount="${side}"]`)
            };
        }
        practiceMoveRight = map.querySelector('[data-omf-pmove="right"]');
        practiceMoveLeft = map.querySelector('[data-omf-pmove="left"]');
    }

    const practiceId = row => String(row?.PracticeId ?? row?.practiceId ?? "");

    // One entry per practice reachable from the ticked statements, carrying the
    // statement references it covers. Collapsing the pairs here is what makes
    // the picker a flat practice list: the same practice under three selected
    // statements is one row, and the save expands it back across all three.
    function reachablePractices() {
        const byPractice = new Map();
        for (const row of practiceOptions) {
            const statement = String(row.FrameworkStatementId ?? row.frameworkStatementId ?? "");
            if (!statementSelected.has(statement)) continue;
            const id = practiceId(row);
            if (!id) continue;
            if (!byPractice.has(id)) {
                byPractice.set(id, {
                    id,
                    code: String(row.PracticeCode ?? row.practiceCode ?? ""),
                    name: String(row.PracticeName ?? row.practiceName ?? ""),
                    statements: []
                });
            }
            const label = String(row.StatementReference ?? row.statementReference ?? "").trim();
            const entry = byPractice.get(id);
            if (label && !entry.statements.includes(label)) entry.statements.push(label);
        }
        return [...byPractice.values()].sort((a, b) => a.code.localeCompare(b.code));
    }

    // Only reachable practices are shown, and only reachable ones are saved --
    // but practiceSelected is NOT pruned when a statement is unticked. Untick
    // by accident, tick again, and the selection is still there. Pruning would
    // have thrown it away silently.
    function practiceMappingsPayload() {
        const reachable = new Set(reachablePractices().map(entry => entry.id));
        return [...practiceSelected].filter(id => reachable.has(id))
            .map(Number).filter(Number.isFinite).sort((a, b) => a - b);
    }

    function renderPracticeSide(side) {
        const host = practicePanels[side]?.tree;
        if (!host) return;
        if (practiceLoadFailed) {
            host.innerHTML = `<div class="similar-empty">Could not load practices.</div>`;
            return;
        }
        if (!statementSelected.size) {
            host.innerHTML = `<div class="similar-empty">Select a Framework Statement above to see its practices.</div>`;
            return;
        }
        const term = String(practicePanels[side]?.search?.value || "").trim().toLowerCase();
        const rows = reachablePractices()
            .filter(entry => practiceSelected.has(entry.id) === (side === "right"))
            .filter(entry => !term
                || entry.code.toLowerCase().includes(term)
                || entry.name.toLowerCase().includes(term));
        if (!rows.length) {
            host.innerHTML = `<div class="similar-empty">${
                term ? "No practices match the search."
                     : side === "right" ? "No practices mapped yet."
                                        : "Every available practice is already mapped."}</div>`;
            return;
        }
        host.innerHTML = rows.map(entry => {
            const picked = practicePicked[side].has(entry.id);
            // The statement references are the answer to "why is this practice
            // here" -- without them a maker cannot tell which ticked statement
            // pulled it in, and a flat list gives no other clue.
            const via = entry.statements.length
                ? `<small class="map-hint">via ${escapeHtml(entry.statements.join(", "))}</small>` : "";
            // req-tree-control for the grid, hover and type scale -- but NOT
            // req-tree-statement, which is a 4-column grid (checkbox, icon,
            // text, trailing). This row has no icon, so the text would land in
            // its 18px icon column and ellipsis away to "R...".
            return `<label class="req-tree-control omf-practice-row">`
                + `<input type="checkbox" data-omf-practice="${escapeHtml(entry.id)}" value="${escapeHtml(entry.id)}"`
                + `${picked ? " checked" : ""}${readonly ? " disabled" : ""} />`
                + `<span><strong>${escapeHtml(entry.code)}</strong> - ${escapeHtml(entry.name)}${via}</span></label>`;
        }).join("");
    }

    function renderPracticeTree() {
        // Drop ticks that no longer belong to the side they were made on --
        // moving a practice across flips which list it is in.
        for (const side of ["left", "right"]) {
            practicePicked[side].forEach(id => {
                if (practiceSelected.has(id) !== (side === "right")) practicePicked[side].delete(id);
            });
            renderPracticeSide(side);
        }
        updatePracticeCount();
    }

    function updatePracticeCount() {
        const shown = practiceMappingsPayload().length;
        if (practiceCountLabel) practiceCountLabel.textContent = `${shown} selected`;
        for (const side of ["left", "right"]) {
            const label = practicePanels[side]?.count;
            if (!label) continue;
            const total = reachablePractices()
                .filter(entry => practiceSelected.has(entry.id) === (side === "right")).length;
            label.textContent = `${total} ${side === "right" ? "mapped" : "available"} - ${practicePicked[side].size} selected`;
        }
        if (practiceMoveRight) practiceMoveRight.disabled = !practicePicked.left.size;
        if (practiceMoveLeft) practiceMoveLeft.disabled = !practicePicked.right.size;
    }

    function bindPracticePicker() {
        for (const side of ["left", "right"]) {
            const panel = practicePanels[side];
            panel?.search?.addEventListener("input", () => renderPracticeSide(side));
            if (readonly) continue;
            panel?.tree?.addEventListener("change", event => {
                const box = event.target.closest("[data-omf-practice]");
                if (!box) return;
                if (box.checked) practicePicked[side].add(String(box.value));
                else practicePicked[side].delete(String(box.value));
                updatePracticeCount();
            });
        }
        if (readonly) return;
        practiceMoveRight?.addEventListener("click", () => {
            practicePicked.left.forEach(id => practiceSelected.add(id));
            practicePicked.left.clear();
            renderPracticeTree();
        });
        practiceMoveLeft?.addEventListener("click", () => {
            practicePicked.right.forEach(id => practiceSelected.delete(id));
            practicePicked.right.clear();
            renderPracticeTree();
        });
    }

    async function loadPracticeOptions() {
        if (!practiceTreeHost) return;
        buildPracticeDualLayout();
        Object.values(practicePanels).forEach(panel => {
            if (panel.tree) panel.tree.innerHTML = `<div class="similar-empty">Loading practices...</div>`;
        });
        try {
            practiceOptions = await fetchRows("statement-practice-options",
                { id: ctx.obligationId || 0, status: "" }) || [];
            practiceLoadFailed = false;
            // IsMapped is this obligation's existing mapping for that exact
            // (statement, practice) pair, so an edit opens with the Mapped
            // column already right.
            practiceOptions.forEach(row => {
                if (isMappedRow(row)) practiceSelected.add(practiceId(row));
            });
        } catch {
            practiceLoadFailed = true;
            practiceOptions = [];
        }
        bindPracticePicker();
        renderPracticeTree();
    }

    function isMappedRow(row) {
        const value = row?.IsMapped ?? row?.isMapped;
        return value === true || value === 1 || value === "1" || String(value).toLowerCase() === "true";
    }
    function statementId(row) {
        return String(row?.FrameworkStatementId ?? row?.Id ?? "");
    }
    function statementLabel(row) {
        return row?.StatementTitle || row?.StatementText || "Framework Statement";
    }

    function updateStatementCount() {
        if (statementCountLabel) statementCountLabel.textContent = `${statementSelected.size} selected`;
        for (const side of ["left", "right"]) {
            const label = statementPanels[side]?.count;
            if (!label) continue;
            const total = side === "right" ? statementSelected.size
                : statementRows.filter(row => statementId(row) && !statementSelected.has(statementId(row))).length;
            label.textContent = `${total} ${side === "right" ? "mapped" : "unmapped"} · ${statementPicked[side].size} selected`;
        }
        if (statementMoveRight) statementMoveRight.disabled = !statementPicked.left.size;
        if (statementMoveLeft) statementMoveLeft.disabled = !statementPicked.right.size;
    }

    // Authority and Release are not rows in source_structure_node -- they are
    // the artifact/release the node hangs off.  Synthesising them as folders
    // here gives the maker the same three-level context the Practice tree
    // shows, without the read having to return a second hierarchy.
    function statementHierarchy(nodes) {
        const records = [];
        const seenAuthority = new Set();
        const seenRelease = new Set();
        for (const node of nodes) {
            const authorityKey = `authority:${node.AuthorityId ?? "unknown"}`;
            if (!seenAuthority.has(authorityKey)) {
                seenAuthority.add(authorityKey);
                records.push({
                    Id: authorityKey, Reference: "", Title: node.Authority || "Authority",
                    ParentNodeId: null, IsAuthorityGroup: true
                });
            }
            const releaseKey = `release:${node.ReleaseId ?? "unknown"}`;
            if (!seenRelease.has(releaseKey)) {
                seenRelease.add(releaseKey);
                records.push({
                    Id: releaseKey,
                    Reference: node.ArtifactCode || "",
                    Title: [node.Artifact || "", node.Version || node.Release || ""].filter(Boolean).join(" / "),
                    ParentNodeId: authorityKey, IsReleaseGroup: true
                });
            }
            records.push({ ...node, ParentNodeId: node.ParentNodeId || releaseKey });
        }
        return records;
    }

    function buildStatementTree(records) {
        const map = new Map(records.map(row => [String(row.Id), { row, children: [] }]));
        const roots = [];
        map.forEach(node => {
            const parentId = String(node.row.ParentNodeId || "");
            // The self-parent guard is not paranoia: a bad import can point a
            // node at itself, and without it buildTree loops forever.
            if (parentId && map.has(parentId) && parentId !== String(node.row.Id))
                map.get(parentId).children.push(node);
            else roots.push(node);
        });
        const sort = items => {
            items.sort((a, b) => Number(a.row.DisplayOrder || 0) - Number(b.row.DisplayOrder || 0)
                || String(a.row.Reference || "").localeCompare(String(b.row.Reference || "")));
            items.forEach(item => sort(item.children));
        };
        sort(roots);
        return roots;
    }

    function flattenStatementTree(records, side) {
        const output = [];
        const walk = (items, depth) => items.forEach(item => {
            output.push({ row: item.row, depth, hasChildren: item.children.length > 0 });
            if (!statementCollapsed.has(`${side}|${item.row.Id}`)) walk(item.children, depth + 1);
        });
        walk(buildStatementTree(records), 0);
        return output;
    }

    // Every ancestor of a kept node is kept too, so a statement is never
    // stranded under a folder that is not in the result set.
    function includeStatementAncestors(records, ids) {
        const byId = new Map(records.map(row => [String(row.Id), row]));
        const keep = new Set(ids);
        ids.forEach(id => {
            let current = byId.get(String(id));
            while (current?.ParentNodeId) {
                keep.add(String(current.ParentNodeId));
                current = byId.get(String(current.ParentNodeId));
            }
        });
        return records.filter(row => keep.has(String(row.Id)));
    }

    function renderStatementTree() {
        renderStatementSide("left");
        renderStatementSide("right");
    }

    function renderStatementSide(side) {
        const host = statementPanels[side]?.tree;
        if (!host) return;
        const search = String(statementPanels[side].search?.value || "").trim().toLowerCase();
        const records = statementHierarchy(statementNodes);
        const byId = new Map(records.map(row => [String(row.Id), row]));
        const folderText = row => `${row.Authority || ""} ${row.Reference || ""} ${row.Title || ""} ${row.ArtifactCode || ""} ${row.Artifact || ""} ${row.Version || row.Release || ""}`.toLowerCase();
        // A statement matches when its own text or any folder above it does.
        const pathMatches = nodeId => {
            let current = byId.get(String(nodeId));
            while (current) {
                if (folderText(current).includes(search)) return true;
                current = current.ParentNodeId ? byId.get(String(current.ParentNodeId)) : null;
            }
            return false;
        };

        // Drop picks that are no longer on this side (moved, or filtered by
        // a re-load) so the counts and buttons never act on hidden rows.
        statementPicked[side].forEach(id => {
            if (statementSelected.has(id) !== (side === "right")) statementPicked[side].delete(id);
        });

        const rowsByNode = {};
        for (const row of statementRows) {
            const id = statementId(row);
            if (!id || statementSelected.has(id) !== (side === "right")) continue;
            if (search) {
                const text = `${row.StatementReference || ""} ${row.StatementTitle || ""} ${row.StatementText || ""} ${row.ArtifactCode || ""} ${row.Release || ""}`.toLowerCase();
                if (!text.includes(search) && !pathMatches(row.StructureNodeId)) continue;
            }
            (rowsByNode[String(row.StructureNodeId || "")] ||= []).push(row);
        }
        // Only folders that lead to a statement on this side are shown.
        const visible = includeStatementAncestors(records,
            new Set(Object.keys(rowsByNode).filter(key => byId.has(key))));

        const html = flattenStatementTree(visible, side).map(({ row, depth, hasChildren }) => {
            const nodeId = String(row.Id);
            const leaves = rowsByNode[nodeId] || [];
            const expandable = hasChildren || leaves.length > 0;
            const collapsed = statementCollapsed.has(`${side}|${nodeId}`);
            const toggle = expandable
                ? `<button type="button" class="req-tree-toggle" data-omf-node-toggle="${escapeHtml(nodeId)}"><i class="fa-solid fa-chevron-${collapsed ? "right" : "down"}"></i></button>`
                : `<span class="tree-toggle-spacer"></span>`;
            const folderIcon = row.IsAuthorityGroup ? "fa-building-columns"
                : row.IsReleaseGroup ? "fa-tags" : "fa-folder";
            const folderClass = row.IsAuthorityGroup ? " authority" : row.IsReleaseGroup ? " release" : "";
            const nodeRow = `<div class="req-tree-source${folderClass}" style="--tree-depth:${depth}">${toggle}<i class="fa-solid ${folderIcon}"></i><span><strong>${escapeHtml(row.Reference || "")}</strong>${row.Reference ? " - " : ""}${escapeHtml(row.Title || "")}</span></div>`;
            if (collapsed) return nodeRow;
            return nodeRow + leaves.map(statement => renderStatementRow(statement, depth + 1, side)).join("");
        }).join("");

        const empty = search ? "No framework statements match the search."
            : side === "right" ? "No framework statements mapped yet." : "No unmapped framework statements.";
        host.innerHTML = html || `<div class="similar-empty">${empty}</div>`;
        updateStatementCount();
    }

    function renderStatementRow(statement, depth, side) {
        const id = statementId(statement);
        if (!id) return "";
        const picked = statementPicked[side].has(id);
        const reference = statement.StatementReference || "";
        // Badge says where the row stands against what is saved: a row moved
        // but not yet saved reads "To Map" / "To Remove".
        const saved = statementOriginal.has(id);
        const status = side === "right" ? (saved ? "Mapped" : "To Map") : (saved ? "To Remove" : "Available");
        return `<label class="req-tree-control req-tree-statement" style="--tree-depth:${depth}">`
            + `<input type="checkbox" value="${escapeHtml(id)}" data-omf-statement${picked ? " checked" : ""}${readonly ? " disabled" : ""}>`
            + `<i class="fa-solid fa-file-lines"></i>`
            + `<span><strong>${escapeHtml(reference)}</strong>${reference ? " - " : ""}${escapeHtml(statementLabel(statement))}</span>`
            + `${badge(status)}</label>`;
    }

    // ---- save ---------------------------------------------------------
    async function save() {
        message.hidden = true;

        const name = String(nameInput.value || "").trim();
        if (!name) return showError("Obligation Name is required.");
        if (!currentTypeCode) return showError("Obligation Type is required.");

        const schema = TYPE_SCHEMA[currentTypeCode];
        if (schema) {
            // Only fields currently on screen can be required -- nothing may
            // block Save on a `hidden` field the maker has no way to fill in,
            // or on a field a showWhen rule has taken off the panel.
            const missing = schema.fields
                .filter(f => !f.hidden && (typeof f.showWhen !== "function" || f.showWhen()))
                .filter(f => f.required && !String(typedDetailValues[f.name] ?? "").trim())
                .map(f => f.label);
            if (missing.length) return showError(`Complete the required fields: ${missing.join(", ")}.`);
        }

        // Evidence rows must at least name a type.
        const evidence = evidenceRows
            .filter(r => String(r.evidenceTypeId || "").trim())
            .map(r => ({
                evidenceTypeId: Number(r.evidenceTypeId),
                frequencyId: r.frequencyId ? Number(r.frequencyId) : null,
                retentionRequirement: r.retentionRequirement || null,
                remarks: r.remarks || null,
                // Always sent, never null: the SP treats an absent key as
                // 'Recurring', and an explicit value keeps the screen and the
                // stored row saying the same thing.
                evidenceCadence: r.evidenceCadence || DEFAULT_EVIDENCE_CADENCE
            }));

        // Local duplicate guard -- the SP enforces this too, but failing
        // here gives the maker a faster, clearer message.
        //
        // The key used to be evidenceTypeId + frequencyId, because the same
        // Evidence Type was allowed to repeat at a different Assurance
        // Frequency.  Frequency is no longer captured here, so that escape
        // hatch is gone: an Evidence Type may appear once.  Keying on the pair
        // would now compare null against null on every row and reject the
        // second one with a message naming a field the form no longer shows.
        const seen = new Set();
        for (const e of evidence) {
            if (seen.has(e.evidenceTypeId))
                return showError("The same Evidence Type is listed more than once. Remove the duplicate row.");
            seen.add(e.evidenceTypeId);
        }

        // Execution Frequency is owned by the Execution typed panel now.  For an
        // Execution obligation the master column mirrors the typed value; every
        // other type keeps whatever was already stored (blank on a new record).
        const typedExecFreq = currentTypeCode === "Execution"
            ? String(typedDetailValues.executionFrequencyId ?? "")
            : String(execFreqField.value || "");

        const payload = {
            obligationName: name,
            executionFrequencyId: typedExecFreq ? Number(typedExecFreq) : null,
            retentionRequirement: retentionInput.value || null,
            obligationText: descriptionInput.value || null,
            keywords: String(keywordsInput.value || "")
                .split(",").map(s => s.trim()).filter(Boolean),
            status: statusSelect.value || "Active",
            evidenceRequirements: evidence,
            // Source Statement Mapping (056).  Always sent, including as an
            // empty array: the SP treats an absent key as "leave the map
            // alone" for older callers, so a maker who unticks every statement
            // must send [] to actually clear it.  Sorted numerically so an
            // unchanged selection produces an identical string and the
            // checker's field diff stays quiet.
            sourceStatements: [...statementSelected]
                .map(Number).filter(Number.isFinite).sort((a, b) => a - b),
            // 088: Practice Mapping.  Always sent, including as an empty
            // array, for the same reason sourceStatements is: the SP reads an
            // absent key as "leave the mapping alone" so the matrix screen and
            // the upload paths are not disturbed, which means a maker who
            // clears the Mapped column must send [] to actually clear it.
            //
            // Only practices reachable from the current statement selection go
            // out -- see practiceMappingsPayload.  Sorted numerically so an
            // unchanged selection serialises identically and the checker's
            // field diff stays quiet.
            practiceMappings: practiceMappingsPayload(),
            obligationTypeCode: currentTypeCode,
            typedDetailId: typedDetailId || 0,
            typedDetail: schema ? buildTypedDetailPayload(schema) : null
            // evidenceLinks is intentionally not sent.  The M:M evidence-reuse
            // section was removed before release (see the note in
            // ObligationMasterForm.cshtml).  cm_manage_obligation_composite
            // treats the key as optional, so omitting it is a no-op.
        };

        try {
            saveBtn.disabled = true;
            const result = await fetchJson(`${buildBaseUrl()}/obligation-composite`, {
                method: "POST",
                headers: { "Content-Type": "application/json", "X-CSRF-TOKEN": csrfToken },
                body: JSON.stringify({ id: ctx.obligationId || null, data: payload })
            });

            // The composite dispatcher reports whether the save applied
            // directly or was routed into an approval bundle.
            const row = apiRows(result)[0] || {};
            const status = String(row.Status ?? row.status ?? "");
            showSuccess(status === "Pending Approval"
                ? "Obligation submitted for approval. The master, type, detail and evidence will be approved together."
                : "Obligation saved.");
            setTimeout(goBack, 1200);
        } catch (error) {
            showError(error.message);
        } finally {
            saveBtn.disabled = false;
        }
    }

    // Numeric field types whose value is an id or a count, so the payload
    // carries a number rather than a string.
    const NUMERIC_FIELD_TYPES = new Set([
        "number", "reference", "event-domain", "event-leaf"
    ]);

    function buildTypedDetailPayload(schema) {
        const out = {};
        schema.fields.forEach(f => {
            // `transient` fields exist only to drive the cascade in the UI and
            // have no stored column -- eventDomainId is implied by the leaf
            // event, so sending it would be meaningless to the SP.
            if (f.transient) return;

            // A field a showWhen rule has hidden must be sent as NULL, not
            // with a stale value: "no longer applies" means clear it.  (This
            // was the old Assurance Scheduled / Event Driven switch; since
            // 086 no type uses showWhen, but the contract stands.)
            //
            // `f.hidden` is deliberately NOT consulted here.  A cascade-hidden
            // field means "this no longer applies, clear it"; a `hidden` field
            // means "the form no longer asks, keep what is stored".  Testing
            // showWhen only is what makes the second case work -- the value
            // loaded by loadTypedDetail is written straight back.
            const visible = typeof f.showWhen !== "function" || f.showWhen();
            const raw = visible ? typedDetailValues[f.name] : "";

            if (raw === undefined || raw === null || String(raw).trim() === "") {
                out[f.name] = null;
                return;
            }
            out[f.name] = NUMERIC_FIELD_TYPES.has(f.type) ? Number(raw) : raw;
        });
        return out;
    }

    // ---- Similar Obligations -----------------------------------------
    function tagList(value) {
        return Array.isArray(value)
            ? value.map(String).filter(Boolean)
            : String(value || "").split(",").map(s => s.trim()).filter(Boolean);
    }

    function similarValue(row, key) {
        return row?.[key] ?? row?.[key?.[0]?.toUpperCase() + key?.slice(1)] ?? "";
    }

    // Wrap keyword matches in <mark> AFTER escaping, so user input can never
    // inject markup.  Regex specials in keywords are escaped so "." or "*"
    // match literally.
    function highlightKeywords(text) {
        const escaped = escapeHtml(text ?? "");
        const keywords = similarKeywords.map(k => String(k || "").trim()).filter(Boolean);
        if (!escaped || !keywords.length) return escaped;
        const pattern = keywords.map(k => k.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")).join("|");
        try {
            return escaped.replace(new RegExp(`(${pattern})`, "gi"),
                match => `<mark class="similar-highlight">${match}</mark>`);
        } catch { return escaped; }
    }

    function similarFiltered() {
        const quick = String(similarQuickFilter || "").trim().toLowerCase();
        const keys = SIMILAR.columns.map(([key]) => key);
        const rows = [...similarRecords].filter(row => !quick || keys.some(key =>
            String(similarValue(row, key) || "").toLowerCase().includes(quick)));
        rows.sort((a, b) => {
            const left = similarValue(a, similarSort.key);
            const right = similarValue(b, similarSort.key);
            const result = Number.isFinite(Number(left)) && Number.isFinite(Number(right))
                ? Number(left) - Number(right)
                : String(left || "").localeCompare(String(right || ""), undefined, { sensitivity: "base" });
            return similarSort.direction === "desc" ? -result : result;
        });
        return rows;
    }

    function renderSimilarRows() {
        const host = document.querySelector(`#${SIMILAR.hostId}`);
        if (!host) return;
        const rows = similarFiltered();
        const total = similarRecords.length;
        const count = host.querySelector("[data-similar-count]");
        if (count) count.textContent = `${rows.length} of ${total} record${total === 1 ? "" : "s"}`;
        const body = host.querySelector("[data-similar-body]");
        if (!body) return;
        body.innerHTML = rows.length
            ? rows.map(row => `<tr>${SIMILAR.columns.map(([key], columnIndex) => {
                const raw = similarValue(row, key);
                const display = raw === null || raw === undefined || raw === "" ? "-" : String(raw);
                if (key === "Status") return `<td>${badge(display)}</td>`;
                const cell = display === "-" ? "-" : highlightKeywords(display);
                return `<td title="${escapeHtml(display)}">${columnIndex === 0 ? `<strong>${cell}</strong>` : cell}</td>`;
              }).join("")}</tr>`).join("")
            : `<tr><td colspan="${SIMILAR.columns.length}" class="similar-empty-cell">No records match the current filters.</td></tr>`;

        host.querySelectorAll("[data-similar-sort]").forEach(button => {
            const icon = button.querySelector("i");
            if (!icon) return;
            icon.className = similarSort.key === button.dataset.similarSort
                ? `fa-solid fa-sort-${similarSort.direction === "desc" ? "down" : "up"}`
                : "fa-solid fa-sort";
        });
    }

    function renderSimilarGrid() {
        const host = document.querySelector(`#${SIMILAR.hostId}`);
        if (!host) return;
        if (!similarRecords.length) {
            host.innerHTML = `<div class="similar-empty">${escapeHtml(SIMILAR.emptyResult)}</div>`;
            return;
        }
        const sortIcon = key => similarSort.key === key
            ? `<i class="fa-solid fa-sort-${similarSort.direction === "desc" ? "down" : "up"}"></i>`
            : `<i class="fa-solid fa-sort"></i>`;
        host.innerHTML = `<div class="similar-grid-header">
                <div>
                    <div class="similar-title">${escapeHtml(SIMILAR.title)}</div>
                    <div class="similar-count" data-similar-count></div>
                    <div class="similar-warn">${escapeHtml(SIMILAR.warnMessage)}</div>
                </div>
                <div class="similar-toolbar">
                    <input type="search" class="similar-quick-filter" data-similar-quick-filter
                           placeholder="Search similar..." value="${escapeHtml(similarQuickFilter)}">
                </div>
            </div>
            <div class="similar-grid-wrap">
                <table class="similar-grid">
                    <thead>
                        <tr>${SIMILAR.columns.map(([key, label]) =>
                            `<th><button type="button" data-similar-sort="${escapeHtml(key)}">${escapeHtml(label)} ${sortIcon(key)}</button></th>`).join("")}</tr>
                    </thead>
                    <tbody data-similar-body></tbody>
                </table>
            </div>`;

        host.querySelector("[data-similar-quick-filter]")?.addEventListener("input", event => {
            similarQuickFilter = event.target.value;
            renderSimilarRows();
        });
        host.querySelectorAll("[data-similar-sort]").forEach(button => {
            button.addEventListener("click", () => {
                const key = button.dataset.similarSort;
                similarSort = similarSort.key === key
                    ? { key, direction: similarSort.direction === "desc" ? "asc" : "desc" }
                    : { key, direction: "desc" };
                renderSimilarRows();
            });
        });
        renderSimilarRows();
    }

    async function refreshSimilar() {
        const host = document.querySelector(`#${SIMILAR.hostId}`);
        if (!host) return;
        const keywords = tagList(keywordsInput.value);
        // No keywords -> collapse entirely so the form looks untouched.
        if (!keywords.length) {
            similarRecords = [];
            similarKeywords = [];
            host.hidden = true;
            host.innerHTML = "";
            return;
        }
        similarKeywords = keywords;
        host.hidden = false;
        // `id` excludes the record being edited from its own duplicate list.
        similarRecords = await fetchRows(SIMILAR.entity, {
            search: keywords.join(","),
            id: ctx.obligationId || 0
        });
        renderSimilarGrid();
    }

    function scheduleSimilarRefresh() {
        clearTimeout(similarTimer);
        similarTimer = setTimeout(() => refreshSimilar().catch(error => {
            const host = document.querySelector(`#${SIMILAR.hostId}`);
            if (host) {
                host.hidden = false;
                host.innerHTML = `<div class="similar-empty">${escapeHtml(error.message)}</div>`;
            }
        }), 300);
    }

    // ---- misc ---------------------------------------------------------
    // Status pill.  Identical to repository.js's helper (a plain .badge span)
    // so the similar-records grid renders exactly as it did on the old dialog.
    const badge = value => `<span class="badge">${escapeHtml(value)}</span>`;

    function goBack() {
        // ctx.returnUrl is Referer-derived.  It is honoured only when it points
        // inside THIS application -- an origin check alone would accept a page
        // from a sibling GRAC app on the same host and drop the user outside the
        // base URL.  The fallback is resolved against the application root.
        window.location.assign(window.gracUrl.safeReturn(ctx.returnUrl, "/Repository/Index?areaKey=obligations"));
    }
    function parseJsonArray(raw) {
        if (Array.isArray(raw)) return raw;
        if (!raw) return [];
        try { const x = JSON.parse(raw); return Array.isArray(x) ? x : []; } catch { return []; }
    }
    function showError(text) {
        message.textContent = text || "Something went wrong.";
        message.classList.remove("success"); message.classList.add("error");
        message.hidden = false;
        window.scrollTo({ top: 0, behavior: "smooth" });
    }
    function showSuccess(text) {
        message.textContent = text;
        message.classList.add("success"); message.classList.remove("error");
        message.hidden = false;
        window.scrollTo({ top: 0, behavior: "smooth" });
    }
    function escapeHtml(value) {
        return String(value ?? "").replace(/[&<>"']/g, ch =>
            ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[ch]));
    }
})();
