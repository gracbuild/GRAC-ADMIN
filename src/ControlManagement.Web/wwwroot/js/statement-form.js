(() => {
  "use strict";

  const cfg = window.cmStatementForm || {};
  const api = cfg.api || "";
  const mode = String(cfg.mode || "add").toLowerCase();
  const readonly = mode === "view";
  const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content || "";
  // Resolved against the application root (see gracUrl in site.js).
  const appUrl = path => window.gracUrl.app(path);
  const appAlert = (message, type = "info", title = "") => window.gracAlert ? window.gracAlert({ message, type, title }) : Promise.resolve(window.alert(message));

  const form = document.querySelector("#statementForm");
  const message = document.querySelector("#statementMessage");
  const saveButton = document.querySelector("#statementSave");
  const backButton = document.querySelector("#statementBack");
  const releaseInput = document.querySelector("#field-releaseId");     // <select>
  const authoritySelect = document.querySelector("#field-authorityId");
  const artifactSelect = document.querySelector("#field-artifactId");
  const classificationCombo = document.querySelector("#field-classificationId");
  const classificationField = classificationCombo?.closest(".form-field");
  const releaseContextText = document.querySelector("#releaseContextText");
  const sourceInput = document.querySelector("#field-structureNodeId");
  const sourceTree = document.querySelector("#statementSourceTree");
  const title = document.querySelector("#statementPageTitle");

  const state = {
    record: {},
    authorities: [],
    artifacts: [],
    releases: [],
    nodes: [],
    selectedNodeId: cfg.nodeId ? String(cfg.nodeId) : "",
    collapsed: new Set(),
    lockedRelease: Number(cfg.releaseId || 0) > 0 && Number(cfg.nodeId || 0) > 0,
    lockedNode: Number(cfg.nodeId || 0) > 0,
    autoStatementReference: ""
  };

  const escapeHtml = value => String(value ?? "").replace(/[&<>"']/g, char => ({ "&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#039;" })[char]);
  const dataOf = result => result.data?.[0] || result.Data?.[0] || [];
  const valueOf = (row, name) => row?.[name] ?? row?.[name[0].toUpperCase() + name.slice(1)] ?? "";
  const showMessage = text => { message.textContent = text; message.hidden = false; };
  const clearMessage = () => { message.textContent = ""; message.hidden = true; };

  async function fetchJson(url, options) {
    let response;
    try {
      response = await fetch(url, options);
    } catch {
      throw new Error(`Unable to reach the ControlManagement API at ${api}.`);
    }
    let result;
    try { result = await response.json(); }
    catch { throw new Error("The repository service returned an invalid response."); }
    if (response.status === 401) throw new Error("Your session has expired. Please sign in again.");
    if (response.status === 403) throw new Error("You do not have permission to perform this action.");
    if (!(result.success ?? result.Success)) throw new Error(result.message || result.Message || "Request failed.");
    return result;
  }

  async function fetchRows(entity, params = {}) {
    const qs = new URLSearchParams(params);
    return dataOf(await fetchJson(`${api}/${entity}?${qs}`));
  }

  function option(label, value, selected = false) {
    return `<option value="${escapeHtml(value)}"${selected ? " selected" : ""}>${escapeHtml(label)}</option>`;
  }

  function releaseLabel(row) {
    return [row.ArtifactCode || row.Artifact, row.Version || row.Release].filter(Boolean).join(" / ") || `Release #${row.Id}`;
  }

  function selectedSourceNode() {
    return state.nodes.find(row => String(row.Id) === String(state.selectedNodeId)) || null;
  }

  function sourceNodeReleaseId(row) {
    return String(row?.ReleaseId || row?.releaseId || "");
  }

  function releaseLabelFromSourceNode(row) {
    return [row?.ArtifactCode || row?.Artifact, row?.Version || row?.Release].filter(Boolean).join(" / ");
  }

  async function ensureReleaseLabel(releaseId = "") {
    const id = String(releaseId || releaseInput.value || "");
    const nodeLabel = releaseLabelFromSourceNode(selectedSourceNode());
    if (nodeLabel) {
      releaseContextText.textContent = `Release: ${nodeLabel}`;
      return;
    }
    if (!id) {
      releaseContextText.textContent = "Select a Release to load classifications.";
      return;
    }
    let release = state.releases.find(row => String(row.Id) === id);
    if (!release) {
      const rows = await fetchRows("releases", { releaseId: id, status: "" });
      state.releases = state.releases.filter(row => String(row.Id) !== id).concat(rows);
      release = rows[0];
    }
    releaseContextText.textContent = release ? `Release: ${releaseLabel(release)}` : `Release #${id}`;
  }

  // ---- Authority -> Artifact -> Release cascade -------------------------
  //
  // Each list offers only the children of the one above it; the Source
  // Structure tree and the classifications load for the chosen Release only.
  // Everything is read once (status "" so a saved record on a retired
  // release still resolves) and filtered here; inactive / retired entries
  // are offered only when they are the current value.
  const sameId = (a, b) => String(a ?? "") !== "" && String(a ?? "") === String(b ?? "");
  const isActiveRow = row => !["inactive", "retired"].includes(String(row?.Status || "").toLowerCase());
  const codeNameLabel = (row, fallback) => [row.Code, row.Name].filter(Boolean).join(" - ") || row.Name || `${fallback} #${row.Id}`;

  async function loadReleaseChain() {
    const [authorities, artifacts, releases] = await Promise.all([
      fetchRows("authorities", { status: "" }),
      fetchRows("artifacts", { status: "" }),
      fetchRows("releases", { status: "" })
    ]);
    state.authorities = authorities;
    state.artifacts = artifacts;
    state.releases = releases;
  }

  function fillSelect(select, rows, selected, placeholder, emptyText, labelOf) {
    if (!select) return;
    const offered = rows.filter(row => isActiveRow(row) || sameId(row.Id, selected));
    select.innerHTML = offered.length
      ? option(placeholder, "") + offered.map(row => option(labelOf(row), row.Id, sameId(row.Id, selected))).join("")
      : option(emptyText, "");
    select.disabled = readonly || state.lockedChain || !offered.length;
  }

  function fillAuthorities(selected = "") {
    fillSelect(authoritySelect, state.authorities, selected, "Select Authority", "No authorities configured",
      row => codeNameLabel(row, "Authority"));
  }
  function fillArtifacts(authorityId = "", selected = "") {
    const rows = authorityId ? state.artifacts.filter(row => sameId(row.AuthorityId, authorityId)) : [];
    fillSelect(artifactSelect, rows, selected, "Select Artifact",
      authorityId ? "No artifacts under this authority" : "Select an Authority first", row => codeNameLabel(row, "Artifact"));
  }
  function fillReleases(artifactId = "", selected = "") {
    const rows = artifactId ? state.releases.filter(row => sameId(row.ArtifactId, artifactId)) : [];
    fillSelect(releaseInput, rows, selected, "Select Release",
      artifactId ? "No releases under this artifact" : "Select an Artifact first",
      row => row.Version || row.Release || releaseLabel(row));
  }

  // Positions all three lists on a saved / passed-in release.
  function selectReleaseChain(releaseId) {
    const release = state.releases.find(row => sameId(row.Id, releaseId));
    const artifactId = release?.ArtifactId || "";
    const artifact = state.artifacts.find(row => sameId(row.Id, artifactId));
    const authorityId = release?.AuthorityId || artifact?.AuthorityId || "";
    fillAuthorities(authorityId);
    fillArtifacts(authorityId, artifactId);
    fillReleases(artifactId, release ? release.Id : "");
  }

  // A different release means a different source structure and a different
  // set of classifications, so the node pick and the ticks are dropped.
  async function releaseSelectionChanged() {
    clearMessage();
    if (state.autoStatementReference) {
      const reference = document.querySelector("#field-statementReference");
      if (reference && reference.value.trim() === state.autoStatementReference) reference.value = "";
      state.autoStatementReference = "";
    }
    await loadSourceTree("");
    await loadClassifications("");
  }

  // ---- Statement Classification checkbox combo (079) -------------------
  //
  // A statement carries several classifications now.  This is the same
  // control the repository forms use for multi-select -- same markup, same
  // class names, same behaviour -- so it looks and works identically and
  // picks up its styling from repository-actions.css, which this page
  // already loads.  Reimplemented rather than imported because
  // repository.js is an IIFE over the grid screens with no export surface;
  // the duplication is about 30 lines and is confined to this block.
  //
  // There is no "None" entry: checking nothing IS none, and an explicit
  // None box next to real ones reads as a contradiction.
  const comboSummary = () => classificationCombo?.querySelector("[data-checkbox-combo-summary]");
  const comboTrigger = () => classificationCombo?.querySelector(".checkbox-combo-trigger");
  const comboBoxes = () => Array.from(classificationCombo?.querySelectorAll('input[type="checkbox"]:not([data-checkbox-combo-all])') || []);
  const comboAllBox = () => classificationCombo?.querySelector("[data-checkbox-combo-all]");
  // Select All acts on the options currently shown (search narrows it) and
  // never on a disabled (read-only) option.
  const comboVisibleBoxes = () => comboBoxes().filter(box => !box.disabled && !box.closest(".checkbox-combo-option")?.hidden);

  function syncComboAll() {
    const allBox = comboAllBox();
    if (!allBox) return;
    const boxes = comboBoxes(), visible = comboVisibleBoxes();
    const row = allBox.closest(".checkbox-combo-option");
    if (row) row.hidden = !boxes.length;
    allBox.disabled = !visible.length;
    const checked = visible.filter(box => box.checked).length;
    allBox.checked = visible.length > 0 && checked === visible.length;
    allBox.indeterminate = checked > 0 && checked < visible.length;
  }

  function selectedIdSet(selected) {
    if (Array.isArray(selected)) return new Set(selected.map(String).filter(Boolean));
    return new Set(String(selected ?? "").split(",").map(part => part.trim()).filter(Boolean));
  }

  function updateComboSummary() {
    const labels = comboBoxes().filter(box => box.checked)
      .map(box => box.closest(".checkbox-combo-option")?.querySelector("span")?.textContent?.trim() || box.value);
    const summary = comboSummary();
    if (!summary) return;
    summary.textContent = labels.length > 3
      ? `${labels.slice(0, 3).join(", ")} +${labels.length - 3} more`
      : labels.join(", ") || "Select...";
    syncComboAll();
  }

  function closeCombo() {
    classificationCombo?.classList.remove("open");
    comboTrigger()?.setAttribute("aria-expanded", "false");
  }

  function setComboOptions(items, chosen, disabled) {
    const host = classificationCombo.querySelector("[data-checkbox-combo-options]");
    host.innerHTML = items.map(item =>
      `<label class="checkbox-combo-option"><input type="checkbox" value="${escapeHtml(item.value)}"` +
      `${chosen.has(String(item.value)) ? " checked" : ""}${disabled ? " disabled" : ""}>` +
      ` <span>${escapeHtml(item.label)}</span></label>`).join("");
    const trigger = comboTrigger();
    if (trigger) trigger.disabled = disabled;
    updateComboSummary();
  }

  function bindCombo() {
    if (!classificationCombo) return;
    // Select All row, added here (not in the view) so it ships with the JS.
    // It sits outside the options host so setComboOptions keeps it, and
    // data-checkbox-combo-all keeps it out of the saved values.
    const optionsHost = classificationCombo.querySelector("[data-checkbox-combo-options]");
    if (optionsHost && !comboAllBox()) {
      classificationCombo.classList.add("checkbox-combo-has-all");
      optionsHost.insertAdjacentHTML("beforebegin",
        '<label class="checkbox-combo-option checkbox-combo-all" hidden><input type="checkbox" data-checkbox-combo-all> <span>Select All</span></label>');
      syncComboAll();
    }
    classificationCombo.addEventListener("click", event => {
      if (event.target.closest(".checkbox-combo-trigger")) {
        const open = classificationCombo.classList.toggle("open");
        comboTrigger()?.setAttribute("aria-expanded", String(open));
        return;
      }
      const box = event.target.closest('input[type="checkbox"]');
      if (!box) return;
      if (box.matches("[data-checkbox-combo-all]")) comboVisibleBoxes().forEach(option => { option.checked = box.checked; });
      updateComboSummary();
    });
    classificationCombo.addEventListener("input", event => {
      const search = event.target.closest(".checkbox-combo-search");
      if (!search) return;
      const term = search.value.trim().toLowerCase();
      classificationCombo.querySelectorAll(".checkbox-combo-option:not(.checkbox-combo-all)").forEach(opt => {
        opt.hidden = term && !opt.textContent.toLowerCase().includes(term);
      });
      syncComboAll();
    });
    document.addEventListener("mousedown", event => {
      if (!classificationCombo.contains(event.target)) closeCombo();
    });
  }

  async function loadClassifications(selected = "") {
    const releaseId = releaseInput.value;
    const rows = releaseId ? await fetchRows("statement-classifications", { releaseId, status: "" }) : [];
    classificationField.hidden = false;
    if (!rows.length) {
      setComboOptions([], new Set(), true);
      const summary = comboSummary();
      if (summary) summary.textContent = releaseId ? "No classifications configured" : "Select a Release first";
      console.debug("Statement classifications loaded", { releaseId, count: 0 });
      return;
    }
    const chosen = selectedIdSet(selected);
    setComboOptions(rows.map(row => ({
      value: row.Id,
      label: row.ClassificationName || row.Name || `Classification #${row.Id}`
    })), chosen, readonly);
    console.debug("Statement classifications loaded", { releaseId, count: rows.length, selected: chosen.size });
  }

  function buildTree(records) {
    const map = new Map(records.map(row => [String(row.Id), { row, children: [] }]));
    const roots = [];
    map.forEach(node => {
      const parentId = String(node.row.ParentNodeId || "");
      if (parentId && map.has(parentId) && parentId !== String(node.row.Id)) map.get(parentId).children.push(node);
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

  function sourceTreeLabel(row) {
    return [row.Reference, row.Title].filter(Boolean).join(" - ") || row.NodeType || `Node #${row.Id}`;
  }

  function sourceTreePath(id) {
    const byId = new Map(state.nodes.map(row => [String(row.Id), row]));
    const parts = [];
    let current = byId.get(String(id));
    const guard = new Set();
    while (current && !guard.has(String(current.Id))) {
      guard.add(String(current.Id));
      parts.unshift(sourceTreeLabel(current));
      current = byId.get(String(current.ParentNodeId || ""));
    }
    return parts.join(" / ");
  }

  function sourceReference(id) {
    const row = state.nodes.find(item => String(item.Id) === String(id));
    return String(row?.Reference || row?.Code || "").trim();
  }

  function syncStatementReferenceFromSource(id) {
    const input = document.querySelector("#field-statementReference");
    if (!input || input.readOnly || input.disabled) return;
    const next = sourceReference(id);
    if (!next) return;
    if (!input.value.trim() || input.value.trim() === state.autoStatementReference) {
      input.value = next;
      state.autoStatementReference = next;
    }
  }

  function renderSourceTree() {
    if (!state.nodes.length) {
      sourceTree.innerHTML = releaseInput.value
        ? `<div class="source-tree-empty">No source structure configured for this release.</div>`
        : `<div class="source-tree-empty">Select Authority, Artifact and Release to load the source structure.</div>`;
      sourceInput.value = "";
      return;
    }
    const selectedPath = state.selectedNodeId ? sourceTreePath(state.selectedNodeId) : "";
    if ((readonly || state.lockedNode) && selectedPath) {
      sourceTree.innerHTML = `<div class="source-tree-selected readonly"><strong>Selected:</strong> ${escapeHtml(selectedPath)}</div>`;
      sourceInput.value = state.selectedNodeId;
      return;
    }
    const walk = (items, depth = 0) => items.map(item => {
      const row = item.row;
      const id = String(row.Id);
      const hasChildren = item.children.length > 0;
      const collapsed = state.collapsed.has(id);
      const selected = state.selectedNodeId === id;
      const toggle = hasChildren ? `<button type="button" class="map-tree-toggle" data-source-toggle="${escapeHtml(id)}"><i class="fa-solid fa-chevron-${collapsed ? "right" : "down"}"></i></button>` : `<span class="map-tree-spacer"></span>`;
      return `<div class="map-tree-row source-tree-option${hasChildren ? " parent" : ""}${selected ? " selected" : ""}" role="radio" aria-checked="${selected ? "true" : "false"}" tabindex="${readonly ? "-1" : "0"}" style="--tree-depth:${depth}" data-source-row="${escapeHtml(id)}">
        ${toggle}
        <span class="source-tree-check" aria-hidden="true">${selected ? `<i class="fa-solid fa-check"></i>` : ""}</span>
        <span class="map-node-text" title="${escapeHtml(sourceTreePath(id))}">${escapeHtml(sourceTreeLabel(row))}</span>
      </div>${collapsed ? "" : walk(item.children, depth + 1)}`;
    }).join("");
    sourceTree.innerHTML = `<div class="source-tree-selected">${selectedPath ? `<strong>Selected:</strong> ${escapeHtml(selectedPath)}` : "Select one source structure node."}</div><div class="source-tree-list">${walk(buildTree(state.nodes))}</div>`;
    sourceInput.value = state.selectedNodeId || "";
  }

  async function loadSourceTree(selectedId = "") {
    const releaseId = releaseInput.value;
    state.selectedNodeId = selectedId ? String(selectedId) : "";
    // Only the chosen release's structure; nothing until a release is picked.
    state.nodes = releaseId ? await fetchRows("source-structure", { releaseId, status: "Active" }) : [];
    if (state.selectedNodeId && !state.nodes.some(row => String(row.Id) === state.selectedNodeId)) state.selectedNodeId = "";
    const nodeReleaseId = sourceNodeReleaseId(selectedSourceNode());
    if (nodeReleaseId) releaseInput.value = nodeReleaseId;
    renderSourceTree();
    await ensureReleaseLabel();
  }

  async function loadRecord() {
    if (!cfg.id) return {};
    const row = (await fetchRows("framework-statements", { id: cfg.id, status: "" }))[0] || {};
    state.record = row;
    return row;
  }

  function setValue(name, value) {
    const element = document.querySelector(`#field-${name}`);
    if (element) element.value = value ?? "";
  }

  function setReadonlyFields() {
    form.querySelectorAll("input, textarea, select").forEach(element => {
      if (readonly) element.disabled = true;
    });
  }

  function collect() {
    const data = {
      releaseId: releaseInput.value,
      structureNodeId: sourceInput.value,
      // 079: an array, and always sent -- an empty array is a real
      // instruction ("clear every classification"), which a missing key
      // could not express.
      classificationIds: comboBoxes().filter(box => box.checked).map(box => box.value).filter(Boolean),
      statementReference: document.querySelector("#field-statementReference").value.trim(),
      statementTitle: document.querySelector("#field-statementTitle").value.trim(),
      statementText: document.querySelector("#field-statementText").value.trim(),
      displayOrder: Number(document.querySelector("#field-displayOrder")?.value || 0),
      status: document.querySelector("#field-status")?.value || "Active",
      remarks: document.querySelector("#field-remarks").value.trim()
    };
    const missing = [];
    if (!data.releaseId) missing.push("Release");
    if (!data.structureNodeId) missing.push("Source Structure Node");
    if (!data.statementReference) missing.push("Statement Reference");
    if (!data.statementText) missing.push("Statement Text");
    if (!data.status) missing.push("Status");
    if (missing.length) throw new Error(`Complete the required fields: ${missing.join(", ")}.`);
    return data;
  }

  function returnBack() {
    // cfg.returnUrl is Referer-derived.  It is honoured only when it points
    // inside THIS application -- an origin check alone would accept a page from
    // a sibling GRAC app on the same host and drop the user outside the base URL.
    window.location.assign(window.gracUrl.safeReturn(cfg.returnUrl, "/Repository/Index/framework-statements"));
  }

  async function save() {
    try {
      clearMessage();
      const result = await fetchJson(`${api}/framework-statements`, {
        method: "POST",
        headers: { "Content-Type":"application/json", "X-CSRF-TOKEN":csrfToken },
        body: JSON.stringify({ id: cfg.id || null, data: collect() })
      });
      const row = dataOf(result)[0] || {};
      const pending = String(row.Status || row.status || "").toLowerCase() === "pending approval";
      if (pending) await appAlert("Change submitted for approval. The main record will update after checker approval.", "success", "Submitted");
      returnBack();
    } catch (error) {
      showMessage(error.message);
    }
  }


  // ---------------------------------------------------------------
  // 087: Mapped Practices & Obligations panel (view mode only)
  //
  // Reads 'statement-practice-obligations' -- one row per Practice mapped to
  // this statement, each carrying ObligationsJson: the obligations assigned
  // to that Practice FOR THIS STATEMENT, from the Practices - Obligation
  // Mapping matrix. Not the Obligation Master's own Source Statement
  // declaration, which can name statements no Practice was mapped for.
  //
  // Never blocks the form. The statement itself has already rendered by the
  // time this runs; a failure here shows inside the panel and leaves
  // everything above it alone.
  // ---------------------------------------------------------------

  // Typed-detail labels and field order, mirroring TYPE_SCHEMA in
  // obligation-master-form.js. The form owns the contract; this is the view
  // side of it, so a field added there should be added here too -- otherwise
  // the editor asks for something the view never shows.
  //
  // Only `name` and `label` are copied. Everything else in TYPE_SCHEMA
  // (required, hint, showWhen, hidden) is about EDITING and means nothing
  // here: this panel shows whatever is stored, so a field the form has since
  // hidden still appears when it holds a legacy value. That is deliberate --
  // a reviewer needs to see what the record actually says.
  //
  // The keys match the Detail members the procedure emits. Reference fields
  // arrive resolved, so executionFrequencyId is read as executionFrequency.
  const OBLIGATION_DETAIL_FIELDS = {
    State: [
      ["attribute", "Attribute"], ["operator", "Operator"], ["value", "Value"],
      ["unit", "Unit"], ["tolerance", "Tolerance"]
    ],
    Execution: [
      ["action", "Action"], ["executionFrequency", "Execution Frequency"],
      ["dueWithin", "Due Within"], ["triggerCondition", "Trigger Condition"],
      ["responsibleParty", "Responsible Party"]
    ],
    Assurance: [
      ["verificationMethod", "Verification Method"], ["assuranceFrequency", "Assurance Frequency"],
      ["scope", "Scope"], ["assuranceParty", "Assurance Party"]
    ],
    EventResponse: [
      ["eventDomain", "Applies To"], ["eventType", "Event"],
      ["responseAction", "Response Action"], ["slaDays", "Due Within (days)"],
      ["triggerEvent", "Trigger Event"], ["escalationPath", "Escalation Path"]
    ],
    Constraint: [
      ["prohibitedCondition", "Prohibited Condition"], ["scope", "Scope"],
      ["exceptionPolicy", "Exception Policy"]
    ],
    Retention: [
      ["retainedObject", "Retained Object"],
      ["minRetentionValue", "Min Retention Value"], ["minRetentionUnit", "Min Retention Unit"],
      ["maxRetentionValue", "Max Retention Value"], ["maxRetentionUnit", "Max Retention Unit"],
      ["disposalPolicy", "Disposal Policy"]
    ]
  };

  // Long values read as prose, short ones as chips. Splitting on length keeps
  // an Action paragraph out of a pill and an operator out of its own block.
  const DETAIL_PROSE_MIN = 60;

  function parseJsonArray(value) {
    if (Array.isArray(value)) return value;
    if (!value) return [];
    try {
      const parsed = JSON.parse(value);
      return Array.isArray(parsed) ? parsed : [];
    } catch { return []; }
  }

  // The read returns PascalCase; tolerate camelCase so the panel survives a
  // serializer change, the way every other reader in this file does.
  function pick(row, ...names) {
    for (const name of names) {
      const value = row?.[name] ?? row?.[name[0].toLowerCase() + name.slice(1)];
      if (value !== undefined && value !== null && String(value).trim() !== "") return String(value).trim();
    }
    return "";
  }

  function chip(label, value) {
    return `<span class="sc-chip"><strong>${escapeHtml(label)}:</strong> ${escapeHtml(value)}</span>`;
  }

  function labelledBlock(label, value) {
    return `<div class="sc-block"><h4>${escapeHtml(label)}</h4><p>${escapeHtml(value)}</p></div>`;
  }

  function renderObligationDetail(typeCode, detail) {
    const fields = OBLIGATION_DETAIL_FIELDS[typeCode] || [];
    if (!detail || !fields.length) return "";
    const present = fields
      .map(([key, label]) => [label, String(detail[key] ?? "").trim()])
      .filter(([, value]) => value !== "");
    if (!present.length) {
      return `<p class="sc-none">No ${escapeHtml(typeCode)} detail has been captured for this obligation.</p>`;
    }
    const chips = present.filter(([, v]) => v.length < DETAIL_PROSE_MIN);
    const prose = present.filter(([, v]) => v.length >= DETAIL_PROSE_MIN);
    return (chips.length ? `<div class="sc-chip-row">${chips.map(([l, v]) => chip(l, v)).join("")}</div>` : "")
      + prose.map(([l, v]) => labelledBlock(l, v)).join("");
  }

  function renderObligation(ob) {
    const name = pick(ob, "ObligationName");
    const typeName = pick(ob, "ObligationType");
    const typeCode = pick(ob, "ObligationTypeCode");
    const description = pick(ob, "ObligationDescription");
    const release = pick(ob, "Release");
    const status = pick(ob, "Status");

    // Type and Release are always shown: the same obligation can be mapped
    // under several releases of one framework, and without them two rows
    // would be indistinguishable. Status only when it is not the Active
    // default, so the common case stays quiet.
    const facts = [
      typeName && ["Obligation Type", typeName],
      release && ["Release", release],
      status && status !== "Active" && ["Status", status]
    ].filter(Boolean);

    return `<li class="sc-obligation">
        <div class="sc-obligation-head">
          <h4>${escapeHtml(name)}</h4>
          ${typeName ? `<span class="sc-type">${escapeHtml(typeName)}</span>` : ""}
        </div>
        ${facts.length ? `<div class="sc-chip-row">${facts.map(([l, v]) => chip(l, v)).join("")}</div>` : ""}
        ${description ? labelledBlock("Obligation Description", description) : ""}
        ${renderObligationDetail(typeCode, ob.Detail || ob.detail)}
      </li>`;
  }

  function renderPractice(row) {
    const code = pick(row, "PracticeCode");
    const name = pick(row, "PracticeName");
    const description = pick(row, "PracticeDescription");
    const objective = pick(row, "PracticeObjective");
    const status = pick(row, "PracticeStatus");
    const obligations = parseJsonArray(row.ObligationsJson ?? row.obligationsJson);

    return `<article class="sc-practice">
        <div class="sc-practice-head">
          <span class="sc-code">${escapeHtml(code)}</span>
          <h3>${escapeHtml(name)}</h3>
          <span class="sc-count">${obligations.length} obligation${obligations.length === 1 ? "" : "s"}</span>
          ${status && status !== "Active" ? `<span class="sc-chip">${escapeHtml(status)}</span>` : ""}
        </div>
        ${description ? labelledBlock("Practice Description", description) : ""}
        ${objective ? labelledBlock("Practice Objective", objective) : ""}
        ${obligations.length
          ? `<ul class="sc-obligations">${obligations.map(renderObligation).join("")}</ul>`
          : `<p class="sc-none">No obligations are mapped to this practice for this statement.</p>`}
      </article>`;
  }

  function renderCoverage(rows) {
    const body = document.querySelector("#statementCoverageBody");
    const summary = document.querySelector("#statementCoverageSummary");
    if (!body) return;

    if (!rows.length) {
      if (summary) summary.textContent = "";
      body.innerHTML = `<p class="sc-empty">No practices are mapped to this statement yet.</p>`;
      return;
    }

    const obligationTotal = rows.reduce(
      (total, row) => total + parseJsonArray(row.ObligationsJson ?? row.obligationsJson).length, 0);
    if (summary) {
      summary.textContent = `${rows.length} practice${rows.length === 1 ? "" : "s"}`
        + ` / ${obligationTotal} obligation${obligationTotal === 1 ? "" : "s"}`;
    }
    body.innerHTML = rows.map(renderPractice).join("");
  }

  async function loadCoverage() {
    const card = document.querySelector("#statementCoverage");
    if (!card || !readonly || !cfg.id) return;
    card.hidden = false;
    const body = document.querySelector("#statementCoverageBody");
    body.innerHTML = `<p class="sc-empty">Loading...</p>`;
    try {
      renderCoverage(await fetchRows("statement-practice-obligations", { frameworkStatementId: cfg.id }) || []);
    } catch (error) {
      body.innerHTML = `<p class="sc-empty">${escapeHtml(error.message || "Unable to load mapped practices and obligations.")}</p>`;
    }
  }

  async function init() {
    try {
      clearMessage();
      const record = await loadRecord();
      const selectedReleaseId = valueOf(record, "releaseId") || cfg.releaseId || "";
      const selectedNodeId = valueOf(record, "structureNodeId") || cfg.nodeId || "";
      // 079: ClassificationIds (comma separated) is what the read returns
      // now.  classificationId is the pre-079 single value, kept as a
      // fallback so a record read through an older procedure still shows
      // its classification instead of silently appearing unclassified.
      const selectedClassificationId =
        valueOf(record, "classificationIds") || valueOf(record, "classificationId") || "";

      // Locked when the release is fixed by context: an existing record
      // (edit / view keep the release they were saved under, as before) or
      // an Add opened from a specific source structure node.
      state.lockedChain = Boolean(cfg.id) || state.lockedRelease;
      await loadReleaseChain();
      selectReleaseChain(selectedReleaseId);
      await loadSourceTree(selectedNodeId);
      // Bound before the first fill: setComboOptions replaces the options
      // markup, and these listeners sit on the combo itself, not on the
      // options, so they survive every refill.
      bindCombo();
      await loadClassifications(selectedClassificationId);

      setValue("statementReference", valueOf(record, "statementReference") || "");
      setValue("statementTitle", valueOf(record, "statementTitle") || "");
      setValue("statementText", valueOf(record, "statementText") || "");
      setValue("displayOrder", valueOf(record, "displayOrder") || 0);
      setValue("remarks", valueOf(record, "remarks") || "");

      const statuses = ["Active", "Draft", "Published", "Retired", "Inactive"];
      const selectedStatus = valueOf(record, "status") || "Active";
      const statusField = document.querySelector("#field-status");
      if (statusField) statusField.innerHTML = statuses.map(item => option(item, item, item === selectedStatus)).join("");

      if (!cfg.id && cfg.nodeId && !document.querySelector("#field-statementReference").value.trim()) {
        syncStatementReferenceFromSource(cfg.nodeId);
      }
      if (mode === "edit") title.textContent = "Edit Source Statement";
      if (mode === "view") title.textContent = "View Source Statement";
      setReadonlyFields();
      // Not awaited: the statement is already on screen and the panel fills
      // in behind it. Awaiting would hold the whole form on one extra round
      // trip for a section the user has to scroll to reach.
      loadCoverage();
    } catch (error) {
      showMessage(error.message);
    }
  }

  sourceTree.addEventListener("click", event => {
    const toggle = event.target.closest("[data-source-toggle]");
    if (toggle) {
      const id = toggle.dataset.sourceToggle;
      state.collapsed.has(id) ? state.collapsed.delete(id) : state.collapsed.add(id);
      renderSourceTree();
      return;
    }
    const row = event.target.closest("[data-source-row]");
    if (!row || readonly || state.lockedNode) return;
    state.selectedNodeId = row.dataset.sourceRow;
    sourceInput.value = state.selectedNodeId;
    syncStatementReferenceFromSource(state.selectedNodeId);
    const nodeReleaseId = sourceNodeReleaseId(selectedSourceNode());
    const releaseChanged = nodeReleaseId && String(releaseInput.value) !== String(nodeReleaseId);
    if (nodeReleaseId) releaseInput.value = nodeReleaseId;
    renderSourceTree();
    ensureReleaseLabel()
      .then(() => releaseChanged ? loadClassifications("") : null)
      .catch(error => showMessage(error.message));
  });

  authoritySelect?.addEventListener("change", () => {
    fillArtifacts(authoritySelect.value, "");
    fillReleases("", "");
    releaseSelectionChanged().catch(error => showMessage(error.message));
  });
  artifactSelect?.addEventListener("change", () => {
    fillReleases(artifactSelect.value, "");
    releaseSelectionChanged().catch(error => showMessage(error.message));
  });
  releaseInput.addEventListener("change", () => {
    releaseSelectionChanged().catch(error => showMessage(error.message));
  });

  document.querySelector("#field-statementReference").addEventListener("input", event => {
    if (event.target.value.trim() !== state.autoStatementReference) state.autoStatementReference = "";
  });
  saveButton?.addEventListener("click", save);
  backButton.addEventListener("click", returnBack);

  init();
})();
