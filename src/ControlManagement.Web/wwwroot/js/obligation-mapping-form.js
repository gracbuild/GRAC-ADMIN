/*
  Practices - Obligation Mapping (full-page form).

  Flow:
    1. Page loads with empty matrix.
    2. User picks a Requirement (or the page boots with a Requirement pre-set
       from query string / from the row the user clicked Edit on).
    3. We call obligation-mapping-matrix to get every Statement / Release row
       reachable from that Requirement plus every currently-active obligation
       mapped for that (req, rel, stmt) cell (aggregated as a CSV of IDs).
    4. Each statement gets a block: Statement Reference (Authority / Artifact
       / Release / Reference) and Title, then Available | > >> < << | Mapped
       lists.  The eye icon opens the obligation's full details in a popup.
    5. Save posts to obligation-mapping-bulk; the SP de-activates removed
       rows and inserts new ones (compare on the (req, rel, stmt, obligation)
       tuple, so multiple obligations per cell are supported).  Cancel returns
       to the list grid.
*/
(function () {
    const ctx = window.cmObligationMappingForm || {};
    const api = (ctx.api || "").replace(/\/$/, "");
    const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content || "";
    // Resolved against the application root (see gracUrl in site.js).
    const appUrl = path => window.gracUrl.app(path);
    const message = document.querySelector("#omMessage");
    const requirementSelect = document.querySelector("#om-requirement");
    const matrixBody = document.querySelector("#om-matrix-body");
    const saveBtn = document.querySelector("#omSave");
    const cancelBtn = document.querySelector("#omCancel");
    const readonly = ctx.mode === "view";

    let requirementOptions = [];
    let obligationOptions = [];
    let obligationLabelById = new Map();
    // Source Statement eligibility (056 / 074).  Built from
    // 'obligation-statement-releases':
    //   statementsByObligation: obligationId -> Set<frameworkStatementId>
    //   releasesByObligation:   obligationId -> Set<releaseId>  (fallback when
    //                           the proc predates 074 and sends no statement id)
    // An obligation that mapped no source statement is absent from both maps
    // and is NOT offered on any row -- a row only lists the obligations mapped
    // to that row's statement on the Obligation Master screen.
    let statementsByObligation = new Map();
    let releasesByObligation = new Map();
    let hasStatementLevelData = false;
    // True only when the eligibility read itself failed; the picker then
    // shows every obligation rather than an empty list.
    let eligibilityUnavailable = false;
    let matrixRows = [];
    // Live selection state per statement block: rowIndex -> Array<string
    // obligationId> = the Mapped list.  Seeded from MappedObligationIdsCsv,
    // changed by the > >> < << buttons, serialized on Save.
    let rowSelections = [];
    // Ticked rows per block and side, and each side's search text.
    let rowPicks = [];
    let rowSearch = [];
    // Authority code by AuthorityId, for the Statement Reference label (the
    // matrix read carries the authority name only).
    let authorityCodeById = new Map();
    // Obligation details cache (keyed by obligationId) for the view popup.
    const obligationCache = new Map();

    init().catch(error => showError(error.message));

    async function init() {
        await Promise.all([loadRequirements(), loadObligationLookup(), loadStatementEligibility(), loadAuthorityCodes()]);
        initPracticeCombo();

        let initialRequirementId = String(ctx.requirementId || "");
        if (ctx.id && !initialRequirementId) {
            // Edit / View: derive Requirement from the picked mapping row.
            try {
                const rows = await fetchRows("obligation-mappings", { id: ctx.id, status: "" });
                if (rows.length > 0)
                    initialRequirementId = String(rows[0].RequirementId || rows[0].requirementId || "");
            } catch { /* ignore */ }
        }
        if (initialRequirementId) {
            requirementSelect.value = initialRequirementId;
            syncPracticeComboLabel();
            await loadMatrix(initialRequirementId);
        }

        if (!readonly) {
            requirementSelect.addEventListener("change", async () => {
                await loadMatrix(requirementSelect.value);
            });
            saveBtn?.addEventListener("click", saveMappings);
        }
        cancelBtn.addEventListener("click", goBack);
    }

    function buildBaseUrl() {
        return api || "/control-management-gateway";
    }
    async function fetchJson(url, init = {}) {
        const response = await fetch(url, { credentials: "same-origin", ...init });
        const text = await response.text();
        const data = text ? safeParse(text) : {};
        if (!response.ok || data?.success === false) {
            const detail = data?.message || data?.error || text || `HTTP ${response.status}`;
            throw new Error(detail);
        }
        return data;
    }
    function safeParse(text) {
        try { return JSON.parse(text); } catch { return null; }
    }
    function apiData(result) { return result?.data?.[0] || result?.Data?.[0] || []; }
    async function fetchRows(entity, params = {}) {
        const query = Object.entries(params)
            .filter(([, value]) => value !== undefined && value !== null && value !== "")
            .map(([key, value]) => `${encodeURIComponent(key)}=${encodeURIComponent(value)}`)
            .join("&");
        const result = await fetchJson(`${buildBaseUrl()}/${entity}${query ? `?${query}` : ""}`);
        return apiData(result);
    }

    async function loadRequirements() {
        const rows = await fetchRows("requirements", { status: "" });
        requirementOptions = rows.map(row => ({
            value: String(row.Id || row.id || ""),
            label: [row.Code || row.code, row.Name || row.name].filter(Boolean).join(" - ")
        })).filter(option => option.value);
        const placeholder = `<option value="">${escapeHtml("-- Select Practice --")}</option>`;
        requirementSelect.innerHTML = placeholder + requirementOptions
            .map(option => `<option value="${escapeHtml(option.value)}">${escapeHtml(option.label)}</option>`)
            .join("");
    }

    /* ---------- searchable Practice picker ----------
       A plain <select> got hard to use as the practice list grew.  Mirrors
       initPracticeCombo() in repository.js (Practices - Statement Mapping):
       trigger + search box + filtered list, with the hidden <select> kept as
       the value holder - picking sets its value and fires "change", so the
       existing loadMatrix flow is unchanged. */
    const PRACTICE_COMBO_MAX_OPTIONS = 200;

    function syncPracticeComboLabel() {
        const combo = document.querySelector("#omPracticeCombo");
        if (!combo) return;
        const item = requirementOptions.find(o => o.value === String(requirementSelect.value));
        const valueEl = combo.querySelector("[data-practice-combo-value]");
        const trigger = combo.querySelector(".practice-combo-trigger");
        valueEl.textContent = item ? item.label : "-- Select Practice --";
        trigger.title = item ? item.label : "";
    }

    function initPracticeCombo() {
        const combo = document.querySelector("#omPracticeCombo");
        if (!combo) return;
        const trigger = combo.querySelector(".practice-combo-trigger");
        const panelEl = combo.querySelector(".practice-combo-panel");
        const search = combo.querySelector(".practice-combo-search");
        const host = combo.querySelector(".practice-combo-options");
        let activeIndex = -1;
        syncPracticeComboLabel();
        if (readonly) return;

        const isOpen = () => !panelEl.hidden;
        const optionButtons = () => Array.from(host.querySelectorAll(".practice-combo-option"));
        function setActive(index) {
            const buttons = optionButtons();
            if (!buttons.length) { activeIndex = -1; return; }
            activeIndex = Math.max(0, Math.min(index, buttons.length - 1));
            buttons.forEach((btn, i) => btn.classList.toggle("is-active", i === activeIndex));
            buttons[activeIndex].scrollIntoView({ block: "nearest" });
        }
        function renderOptions() {
            const query = search.value.trim().toLowerCase();
            const items = requirementOptions;
            const matches = query ? items.filter(o => o.label.toLowerCase().includes(query)) : items;
            activeIndex = -1;
            if (!items.length) { host.innerHTML = `<p class="practice-combo-empty">No practices available.</p>`; return; }
            if (!matches.length) { host.innerHTML = `<p class="practice-combo-empty">No practice matches "${escapeHtml(search.value.trim())}".</p>`; return; }
            const shown = matches.slice(0, PRACTICE_COMBO_MAX_OPTIONS);
            const more = matches.length - shown.length;
            const current = String(requirementSelect.value);
            host.innerHTML = shown.map(o =>
                `<button type="button" class="practice-combo-option${o.value === current ? " is-selected" : ""}" role="option"
                         aria-selected="${o.value === current}" data-practice-value="${escapeHtml(o.value)}"
                         title="${escapeHtml(o.label)}">${escapeHtml(o.label)}</button>`).join("")
                + (more > 0 ? `<p class="practice-combo-more">${more} more match${more === 1 ? "" : "es"} - keep typing to narrow the list.</p>` : "");
        }
        function open() {
            panelEl.hidden = false;
            combo.classList.add("is-open");
            trigger.setAttribute("aria-expanded", "true");
            search.value = "";
            renderOptions();
            search.focus();
        }
        function close(focusTrigger = false) {
            if (!isOpen()) return;
            panelEl.hidden = true;
            combo.classList.remove("is-open");
            trigger.setAttribute("aria-expanded", "false");
            if (focusTrigger) trigger.focus();
        }
        function pick(value) {
            close(true);
            if (String(requirementSelect.value) === String(value)) return;
            requirementSelect.value = String(value);
            syncPracticeComboLabel();
            requirementSelect.dispatchEvent(new Event("change", { bubbles: true }));
        }

        trigger.addEventListener("click", () => (isOpen() ? close() : open()));
        trigger.addEventListener("keydown", event => {
            if (event.key === "ArrowDown" || event.key === "Enter" || event.key === " ") { event.preventDefault(); open(); }
        });
        search.addEventListener("input", renderOptions);
        search.addEventListener("keydown", event => {
            if (event.key === "ArrowDown") { event.preventDefault(); setActive(activeIndex + 1); }
            else if (event.key === "ArrowUp") { event.preventDefault(); setActive(activeIndex - 1); }
            else if (event.key === "Enter") {
                event.preventDefault();
                const buttons = optionButtons();
                const target = buttons[activeIndex] || (buttons.length === 1 ? buttons[0] : null);
                if (target) pick(target.dataset.practiceValue);
            }
            else if (event.key === "Escape") { event.preventDefault(); close(true); }
            else if (event.key === "Tab") close();
        });
        host.addEventListener("click", event => {
            const option = event.target.closest("[data-practice-value]");
            if (option) pick(option.dataset.practiceValue);
        });
        document.addEventListener("mousedown", event => {
            if (!combo.contains(event.target)) close();
        });
    }

    // Best effort: without codes the label falls back to the authority name.
    async function loadAuthorityCodes() {
        try {
            const rows = await fetchRows("authorities", { status: "" });
            authorityCodeById = new Map(rows.map(row => [String(row.Id ?? row.id ?? ""), String(row.Code ?? row.code ?? "").trim()])
                .filter(([id, code]) => id && code));
        } catch {
            authorityCodeById = new Map();
        }
    }

    async function loadObligationLookup() {
        const result = await fetchJson(`${buildBaseUrl()}/lookups`);
        const rows = apiData(result);
        // De-duplicated on Value: /lookups unions several branches with a
        // catch-all, so the same obligation can come back more than once and
        // would otherwise appear twice in every picker on the matrix.
        const seen = new Set();
        obligationOptions = rows
            .filter(row => String(row.LookupKey || row.lookupKey || "").toLowerCase() === "obligations")
            .map(row => ({
                value: String(row.Value || row.value || ""),
                label: String(row.Label || row.label || "")
            }))
            .filter(option => option.value && !seen.has(option.value) && seen.add(option.value));
        obligationLabelById = new Map(obligationOptions.map(o => [o.value, o.label]));
    }

    // One flat read of every active obligation -> release pair, folded into a
    // lookup once.  Cheaper than asking per row: a practice mapped to fifty
    // statements would otherwise mean fifty round-trips for a filter.
    //
    // A failure here degrades to the pre-056 behaviour -- an empty map means
    // every obligation is unrestricted, so the picker shows everything rather
    // than nothing.  Silently showing too much is recoverable; silently
    // showing nothing looks like the obligation library has been wiped.
    async function loadStatementEligibility() {
        try {
            const rows = await fetchRows("obligation-statement-releases", { status: "" });
            statementsByObligation = new Map();
            releasesByObligation = new Map();
            hasStatementLevelData = false;
            eligibilityUnavailable = false;
            for (const row of rows) {
                const obligationId = String(row.ObligationId ?? row.obligationId ?? "");
                const releaseId = String(row.ReleaseId ?? row.releaseId ?? "");
                const statementId = String(row.FrameworkStatementId ?? row.frameworkStatementId ?? "");
                if (!obligationId) continue;
                if (statementId) {
                    hasStatementLevelData = true;
                    if (!statementsByObligation.has(obligationId)) statementsByObligation.set(obligationId, new Set());
                    statementsByObligation.get(obligationId).add(statementId);
                }
                if (releaseId) {
                    if (!releasesByObligation.has(obligationId)) releasesByObligation.set(obligationId, new Set());
                    releasesByObligation.get(obligationId).add(releaseId);
                }
            }
        } catch {
            statementsByObligation = new Map();
            releasesByObligation = new Map();
            eligibilityUnavailable = true;
        }
    }

    // The filter rule, in one place.
    //
    // Release level, not statement level: an obligation is authored once for a
    // release and reused across that release's statements, so requiring an
    // exact statement match would force the same fact to be maintained twice.
    //
    // Unmapped obligations pass everything.  That is the whole backward
    // compatibility story: mapping statements NARROWS the picker, mapping none
    // leaves it exactly as it was.
    //
    // 074: statement level and strict.  A row (one Practice-linked Framework
    // Statement) offers only the obligations whose source statements, on the
    // Obligation Master screen, include that exact statement.  Obligations
    // with no source statement are not offered anywhere.  If the database
    // proc has not been upgraded to 074 yet (no FrameworkStatementId in the
    // read), the same strict rule is applied at release level instead.
    function isObligationEligible(obligationId, row) {
        if (eligibilityUnavailable) return true;
        const id = String(obligationId);
        if (hasStatementLevelData) {
            const statements = statementsByObligation.get(id);
            return !!statements && statements.has(rowStatementId(row));
        }
        const releases = releasesByObligation.get(id);
        return !!releases && releases.has(rowReleaseId(row));
    }

    function rowStatementId(row) {
        return String(row?.FrameworkStatementId ?? row?.frameworkStatementId ?? "");
    }

    function rowReleaseId(row) {
        return String(row?.ReleaseId ?? row?.releaseId ?? "");
    }

    async function loadMatrix(requirementId) {
        message.hidden = true;
        const id = Number(requirementId);
        if (!id) {
            matrixRows = [];
            rowSelections = [];
            renderMatrixEmpty("Pick a Practice to load mapped statement releases.");
            return;
        }
        renderMatrixEmpty("Loading…");
        try {
            matrixRows = await fetchRows("obligation-mapping-matrix", { requirementId: id, status: "" });
        } catch (error) {
            matrixRows = [];
            rowSelections = [];
            showError(error.message);
            renderMatrixEmpty("Could not load the matrix. See the message above for details.");
            return;
        }
        // Seed per-row selections from the CSV the SP returns.  Fall back to
        // the legacy single-id column if the SP hasn't been redeployed yet.
        rowSelections = matrixRows.map(row => {
            const csv = String(row.MappedObligationIdsCsv || row.mappedObligationIdsCsv || "").trim();
            if (csv) return csv.split(",").map(s => s.trim()).filter(Boolean);
            const legacy = String(row.MappedObligationId || row.mappedObligationId || "").trim();
            return legacy ? [legacy] : [];
        });
        rowPicks = matrixRows.map(() => ({ available: new Set(), mapped: new Set() }));
        rowSearch = matrixRows.map(() => ({ available: "", mapped: "" }));
        renderMatrix();
    }

    function renderMatrixEmpty(text) {
        matrixBody.innerHTML = `<div class="om-stmt-empty">${escapeHtml(text)}</div>`;
    }

    /* ---------- statement blocks ----------
       One block per Practice-linked source statement:
         row 1  Statement Reference (Authority Code / Artifact Code / Release /
                Statement Reference) and Statement Title
         row 2  Available Obligations | > >> < << | Mapped Obligations
       Moving between the lists only changes rowSelections; the single
       Save Mappings button posts every block together, exactly as before. */

    function statementReferenceLabel(row) {
        const authorityCode = authorityCodeById.get(String(row.AuthorityId ?? row.authorityId ?? "")) || row.Authority || "";
        return [authorityCode, row.ArtifactCode, row.Release || row.ReleaseLabel, row.StatementReference]
            .map(part => String(part ?? "").trim()).filter(Boolean).join("/");
    }

    function obligationLabel(id) {
        return obligationLabelById.get(String(id)) || `Obligation #${id}`;
    }

    // Available = eligible for this statement (056 / 074) and not mapped yet.
    // Mapped keeps every saved id, even one no longer eligible, so nothing
    // already mapped silently disappears from the screen.
    function sideIds(index, side) {
        const mapped = rowSelections[index] || [];
        if (side === "mapped") return mapped.slice();
        return obligationOptions
            .filter(o => isObligationEligible(o.value, matrixRows[index]) && !mapped.includes(o.value))
            .map(o => o.value);
    }
    function visibleIds(index, side) {
        const query = String(rowSearch[index]?.[side] || "").trim().toLowerCase();
        const ids = sideIds(index, side);
        return query ? ids.filter(id => obligationLabel(id).toLowerCase().includes(query)) : ids;
    }

    function renderMatrix() {
        if (matrixRows.length === 0) {
            renderMatrixEmpty("No mapped Framework Statements found for this Requirement.");
            return;
        }
        matrixBody.innerHTML = matrixRows.map((row, index) => renderBlock(row, index)).join("");
        matrixRows.forEach((_, index) => renderLists(index));
        bindMatrixEvents();
    }

    function renderBlock(row, index) {
        const panel = (side, title) => `
            <div class="om-dual-panel" data-om-panel="${index}|${side}">
                <div class="om-dual-head">
                    <div><strong>${title}</strong><small data-om-count="${index}|${side}"></small></div>
                    <input type="search" data-om-search="${index}|${side}" placeholder="Search..." autocomplete="off"
                           aria-label="Search ${escapeHtml(title)}" value="${escapeHtml(rowSearch[index]?.[side] || "")}" />
                </div>
                <div class="om-ob-list" data-om-list="${index}|${side}"></div>
            </div>`;
        const button = (move, icon, title) =>
            `<button type="button" class="button om-move" data-om-move="${index}|${move}" title="${title}" aria-label="${title}">${icon}</button>`;
        const actions = readonly ? `<div class="om-dual-actions"></div>` : `<div class="om-dual-actions">
                ${button("right", `<i class="fa-solid fa-angle-right"></i>`, "Map selected obligations")}
                ${button("all-right", `<i class="fa-solid fa-angles-right"></i>`, "Map all available obligations")}
                ${button("left", `<i class="fa-solid fa-angle-left"></i>`, "Remove selected obligations")}
                ${button("all-left", `<i class="fa-solid fa-angles-left"></i>`, "Remove all mapped obligations")}
            </div>`;
        return `<section class="om-stmt-block" data-om-block="${index}">
            <div class="om-stmt-head">
                <div class="om-stmt-label"><span>Statement Reference</span><strong>${escapeHtml(statementReferenceLabel(row))}</strong></div>
                <div class="om-stmt-label"><span>Statement Title</span><strong>${escapeHtml(row.StatementTitle || "-")}</strong></div>
            </div>
            <div class="om-dual">
                ${panel("available", "Available Obligations")}
                ${actions}
                ${panel("mapped", "Mapped Obligations")}
            </div>
        </section>`;
    }

    // Re-paints both lists, counts and button states of one block.  The
    // search boxes are left alone so typing keeps focus.
    function renderLists(index) {
        const picks = rowPicks[index];
        for (const side of ["available", "mapped"]) {
            const all = sideIds(index, side);
            // Picks only ever refer to rows currently on this side.
            picks[side].forEach(id => { if (!all.includes(id)) picks[side].delete(id); });
            const ids = visibleIds(index, side);
            const host = matrixBody.querySelector(`[data-om-list="${index}|${side}"]`);
            if (host) host.innerHTML = ids.length ? ids.map(id => {
                const label = obligationLabel(id);
                return `<div class="om-ob-row">
                    <label class="om-ob-pick" title="${escapeHtml(label)}">
                        <input type="checkbox" data-om-pick="${index}|${side}|${escapeHtml(id)}"${picks[side].has(id) ? " checked" : ""}${readonly ? " disabled" : ""}>
                        <span class="om-ob-name">${escapeHtml(label)}</span>
                    </label>
                    <button type="button" class="om-ob-view" data-om-view="${escapeHtml(id)}" title="View obligation" aria-label="View ${escapeHtml(label)}"><i class="fa-solid fa-eye"></i></button>
                </div>`;
            }).join("") : `<p class="om-ob-empty">${escapeHtml(emptyText(index, side, all.length))}</p>`;
            const count = matrixBody.querySelector(`[data-om-count="${index}|${side}"]`);
            if (count) count.textContent = `${all.length} ${side === "mapped" ? "mapped" : "available"}${readonly ? "" : ` · ${picks[side].size} selected`}`;
        }
        const move = name => matrixBody.querySelector(`[data-om-move="${index}|${name}"]`);
        if (move("right")) move("right").disabled = !picks.available.size;
        if (move("left")) move("left").disabled = !picks.mapped.size;
        if (move("all-right")) move("all-right").disabled = !visibleIds(index, "available").length;
        if (move("all-left")) move("all-left").disabled = !visibleIds(index, "mapped").length;
    }

    // Distinct empty states, because they call for different actions -- one
    // "nothing to show" sends a maker hunting for a record that is filtered.
    function emptyText(index, side, total) {
        if (total && rowSearch[index]?.[side]) return "No obligation matches the search.";
        if (side === "mapped") return "No obligations mapped yet.";
        const eligible = obligationOptions.some(o => isObligationEligible(o.value, matrixRows[index]));
        return eligible
            ? "Every obligation for this statement is already mapped."
            : "No obligation is mapped to this source statement. Map it on the Obligation Master screen to list it here.";
    }

    // > / < move the ticked rows; >> / << move every row currently shown (a
    // search narrows what "all" means, the same way it narrows the list).
    function moveObligations(index, move) {
        const mapped = rowSelections[index] || (rowSelections[index] = []);
        const picks = rowPicks[index];
        if (move === "right" || move === "all-right") {
            const ids = move === "right" ? [...picks.available] : visibleIds(index, "available");
            ids.forEach(id => { if (!mapped.includes(id)) mapped.push(id); });
            picks.available.clear();
        } else {
            const ids = new Set(move === "left" ? [...picks.mapped] : visibleIds(index, "mapped"));
            rowSelections[index] = mapped.filter(id => !ids.has(id));
            picks.mapped.clear();
        }
        renderLists(index);
    }

    function bindMatrixEvents() {
        if (matrixBody.dataset.matrixBound) return;
        matrixBody.dataset.matrixBound = "1";
        matrixBody.addEventListener("click", event => {
            const view = event.target.closest("[data-om-view]");
            if (view) { event.preventDefault(); openObligationView(view.dataset.omView); return; }
            const move = event.target.closest("[data-om-move]");
            if (move && !readonly) {
                const [index, name] = move.dataset.omMove.split("|");
                moveObligations(Number(index), name);
            }
        });
        matrixBody.addEventListener("change", event => {
            const pick = event.target.closest("[data-om-pick]");
            if (!pick || readonly) return;
            const [index, side, id] = pick.dataset.omPick.split("|");
            const picks = rowPicks[Number(index)][side];
            if (pick.checked) picks.add(id); else picks.delete(id);
            renderLists(Number(index));
        });
        matrixBody.addEventListener("input", event => {
            const search = event.target.closest("[data-om-search]");
            if (!search) return;
            const [index, side] = search.dataset.omSearch.split("|");
            rowSearch[Number(index)][side] = search.value;
            renderLists(Number(index));
        });
    }

    /* ---------- obligation view popup ----------
       Opened only from the eye icon.  One <dialog> reused for every view;
       Esc, the close button and a click on the backdrop all close it. */
    let obligationDialog = null;
    function ensureObligationDialog() {
        if (obligationDialog) return obligationDialog;
        obligationDialog = document.createElement("dialog");
        obligationDialog.className = "om-ob-dialog";
        obligationDialog.innerHTML = `<div class="om-ob-dialog-head">
                <h2 data-om-dialog-title>Obligation</h2>
                <button type="button" class="om-ob-dialog-close" data-om-dialog-close aria-label="Close"><i class="fa-solid fa-xmark"></i></button>
            </div>
            <div class="om-ob-dialog-body" data-om-dialog-body></div>`;
        document.body.appendChild(obligationDialog);
        obligationDialog.addEventListener("click", event => {
            if (event.target === obligationDialog || event.target.closest("[data-om-dialog-close]")) obligationDialog.close();
        });
        return obligationDialog;
    }

    async function openObligationView(obligationId) {
        const dialog = ensureObligationDialog();
        const body = dialog.querySelector("[data-om-dialog-body]");
        dialog.querySelector("[data-om-dialog-title]").textContent = obligationLabel(obligationId);
        body.innerHTML = `<p class="om-preview-loading">Loading obligation details...</p>`;
        if (!dialog.open) dialog.showModal();
        try {
            const ob = await loadObligation(Number(obligationId));
            dialog.querySelector("[data-om-dialog-title]").textContent = ob.ObligationName || ob.obligationName || obligationLabel(obligationId);
            body.innerHTML = renderObligationDetails(ob);
        } catch (error) {
            body.innerHTML = `<p class="om-preview-error">${escapeHtml(error.message || "Could not load obligation details.")}</p>`;
        }
    }

    function renderObligationDetails(ob) {
        const pick = (...names) => {
            for (const name of names) {
                const value = ob[name] ?? ob[name[0].toLowerCase() + name.slice(1)];
                if (value !== undefined && value !== null && String(value).trim() !== "") return String(value).trim();
            }
            return "";
        };
        const facts = [
            ["Obligation Type", pick("ObligationTypeName", "ObligationType", "ObligationTypeCode")],
            ["Execution Frequency", pick("ExecutionFrequency")],
            ["Assurance Frequency", pick("AssuranceFrequency")],
            ["Retention Period", pick("RetentionPeriod", "RetentionRequirement")],
            ["Evidence", String(Number(ob.EvidenceCount ?? ob.evidenceCount ?? 0))],
            ["Status", pick("Status")]
        ].filter(([, value]) => value);
        const text = pick("ObligationText", "Description");
        const keywords = pick("Keywords");
        const evidenceTypes = pick("EvidenceTypes");
        const remarks = pick("Remarks");
        const evidence = parseJsonArray(ob.EvidenceRequirementsJson || ob.evidenceRequirementsJson);
        const evidenceTable = evidence.length === 0
            ? `<p class="om-preview-empty">No evidence rows configured for this Obligation.</p>`
            : `<table class="om-preview-evidence-table">
                <thead><tr><th>Evidence Type</th><th>Cadence</th><th>Assurance Frequency</th><th>Retention Period</th><th>Remarks</th></tr></thead>
                <tbody>${evidence.map(e => `<tr>
                    <td>${escapeHtml(e.EvidenceType || "")}</td>
                    <td>${escapeHtml(e.EvidenceCadenceLabel || e.EvidenceCadence || "")}</td>
                    <td>${escapeHtml(e.Frequency || "")}</td>
                    <td>${escapeHtml(e.RetentionRequirement || "")}</td>
                    <td>${escapeHtml(e.Remarks || "")}</td>
                </tr>`).join("")}</tbody>
              </table>`;
        return `<div class="om-preview-row">${facts.map(([label, value]) =>
                `<span class="om-preview-chip"><strong>${escapeHtml(label)}:</strong> ${escapeHtml(value)}</span>`).join("")}</div>
            ${text ? `<div class="om-ob-dialog-section"><h3>Obligation Description</h3><p>${escapeHtml(text)}</p></div>` : ""}
            ${keywords ? `<div class="om-ob-dialog-section"><h3>Keywords</h3><p>${escapeHtml(keywords)}</p></div>` : ""}
            ${evidenceTypes ? `<div class="om-ob-dialog-section"><h3>Evidence Types</h3><p>${escapeHtml(evidenceTypes)}</p></div>` : ""}
            ${remarks ? `<div class="om-ob-dialog-section"><h3>Remarks</h3><p>${escapeHtml(remarks)}</p></div>` : ""}
            <div class="om-ob-dialog-section"><h3>Evidence Details</h3>${evidenceTable}</div>`;
    }

    async function loadObligation(id) {
        if (obligationCache.has(id)) return obligationCache.get(id);
        const rows = await fetchRows("obligations", { id, status: "" });
        const ob = rows[0] || {};
        obligationCache.set(id, ob);
        return ob;
    }

    function parseJsonArray(raw) {
        if (Array.isArray(raw)) return raw;
        if (!raw) return [];
        try { const x = JSON.parse(raw); return Array.isArray(x) ? x : []; } catch { return []; }
    }

    async function saveMappings() {
        message.hidden = true;
        const requirementId = Number(requirementSelect.value || 0);
        if (!requirementId) {
            showError("Pick a Practice before saving.");
            return;
        }
        // Flatten rowSelections into one payload entry per (row, obligation).
        // The SP compares on the (req, rel, stmt, obligation) tuple so multi-
        // obligation cells save cleanly without any additional payload shape.
        const mappings = [];
        matrixRows.forEach((row, idx) => {
            const ids = rowSelections[idx] || [];
            ids.forEach(id => {
                const obligationId = Number(id);
                if (!obligationId) return;
                mappings.push({
                    releaseId: Number(row.ReleaseId || row.releaseId || 0),
                    frameworkStatementId: Number(row.FrameworkStatementId || row.frameworkStatementId || 0) || null,
                    obligationId
                });
            });
        });

        try {
            saveBtn.disabled = true;
            await fetchJson(`${buildBaseUrl()}/obligation-mapping-bulk`, {
                method: "POST",
                headers: { "Content-Type": "application/json", "X-CSRF-TOKEN": csrfToken },
                body: JSON.stringify({ id: null, data: { requirementId, mappings } })
            });
            showSuccess(mappings.length
                ? "Obligation mappings saved."
                : "All obligation mappings for this Requirement were cleared.");
            setTimeout(goBack, 800);
        } catch (error) {
            showError(error.message);
        } finally {
            saveBtn.disabled = false;
        }
    }

    function goBack() {
        // Referer-derived: accepted only when it points inside this application,
        // otherwise fall back to the list grid under the application root.
        window.location.assign(window.gracUrl.safeReturn(ctx.returnUrl, "/Repository/Index?areaKey=obligation-mappings"));
    }

    function showError(text) {
        message.textContent = text || "Something went wrong.";
        message.classList.remove("success");
        message.classList.add("error");
        message.hidden = false;
        window.scrollTo({ top: 0, behavior: "smooth" });
    }
    function showSuccess(text) {
        message.textContent = text;
        message.classList.add("success");
        message.classList.remove("error");
        message.hidden = false;
    }
    function escapeHtml(value) {
        return String(value ?? "").replace(/[&<>"']/g, ch => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[ch]));
    }
})();
