  // ---------- Practice details drawer (094) ----------
  // A practice in the Mapped Practices list (Source Structure statement panel
  // and Source Statements row panel) opens this drawer: the practice itself,
  // the obligations assigned to it FOR THIS STATEMENT with their typed detail,
  // and each obligation's evidence. Reads 'statement-practice-obligations'
  // (087/088, + PracticeKeywords / EvidenceJson from 094), one fetch per
  // statement, cached until the grid reloads.
  //
  // Field labels mirror OBLIGATION_DETAIL_FIELDS in statement-form.js, which
  // mirrors TYPE_SCHEMA in obligation-master-form.js. Keep the three in step.
  const PRACTICE_OBLIGATION_FIELDS = {
    State: [["attribute","Attribute"],["operator","Operator"],["value","Value"],["unit","Unit"],["tolerance","Tolerance"]],
    Execution: [["action","Action"],["executionFrequency","Execution Frequency"],["dueWithin","Due Within"],["triggerCondition","Trigger Condition"],["responsibleParty","Responsible Party"]],
    Assurance: [["verificationMethod","Verification Method"],["assuranceFrequency","Assurance Frequency"],["scope","Scope"],["assuranceParty","Assurance Party"]],
    EventResponse: [["eventDomain","Applies To"],["eventType","Event"],["responseAction","Response Action"],["slaDays","Due Within (days)"],["triggerEvent","Trigger Event"],["escalationPath","Escalation Path"]],
    Constraint: [["prohibitedCondition","Prohibited Condition"],["scope","Scope"],["exceptionPolicy","Exception Policy"]],
    Retention: [["retainedObject","Retained Object"],["minRetentionValue","Min Retention Value"],["minRetentionUnit","Min Retention Unit"],["maxRetentionValue","Max Retention Value"],["maxRetentionUnit","Max Retention Unit"],["disposalPolicy","Disposal Policy"]]
  };
  function pdJsonArray(value) {
    if (Array.isArray(value)) return value;
    if (!value) return [];
    try { const parsed = JSON.parse(value); return Array.isArray(parsed) ? parsed : []; } catch { return []; }
  }
  function pdText(value) {
    return value === undefined || value === null ? "" : String(value).trim();
  }
  function pdField(label, value, full = false) {
    const text = pdText(value);
    return `<div class="pd-field${full || text.length > 60 ? " full" : ""}"><dt>${escapeHtml(label)}</dt><dd>${text ? escapeHtml(text) : `<span class="pd-muted">Not set</span>`}</dd></div>`;
  }
  async function ensurePracticeDetails(statementId) {
    const key = String(statementId || "");
    const cached = state.practiceDetails.get(key);
    if (cached) return cached;
    const pending = fetchRows("statement-practice-obligations", { frameworkStatementId: key, status: "" })
      .then(rows => rows || [])
      .catch(error => { state.practiceDetails.delete(key); throw error; });
    state.practiceDetails.set(key, pending);
    return pending;
  }
  function ensurePracticeDetailsPanel() {
    let panel = document.getElementById("practiceDetailsPanel");
    if (panel) return panel;
    panel = document.createElement("div");
    panel.id = "practiceDetailsPanel";
    panel.className = "pd-drawer";
    panel.setAttribute("aria-hidden", "true");
    panel.innerHTML = `
      <div class="pd-drawer-overlay" data-practice-panel-close></div>
      <div class="pd-drawer-card" role="dialog" aria-modal="true" aria-labelledby="practiceDetailsPanelTitle">
        <div class="pd-drawer-head">
          <div><span class="pd-drawer-kicker">Practice Details</span><h2 id="practiceDetailsPanelTitle">Practice</h2></div>
          <button type="button" class="pd-drawer-close" data-practice-panel-close aria-label="Close"><i class="fa-solid fa-xmark" aria-hidden="true"></i></button>
        </div>
        <div class="pd-drawer-body" id="practiceDetailsPanelBody"></div>
      </div>`;
    document.body.appendChild(panel);
    panel.addEventListener("click", event => {
      if (event.target.closest("[data-practice-panel-close]")) closePracticeDetails();
    });
    document.addEventListener("keydown", event => {
      if (event.key === "Escape" && panel.classList.contains("is-open")) closePracticeDetails();
    });
    return panel;
  }
  function closePracticeDetails() {
    const panel = document.getElementById("practiceDetailsPanel");
    if (!panel || !panel.classList.contains("is-open")) return;
    panel.classList.remove("is-open");
    panel.setAttribute("aria-hidden", "true");
    const opener = panel._opener;
    panel._opener = null;
    if (opener && document.contains(opener)) opener.focus({ preventScroll: true });
  }
  function findStatementForPractice(statementId) {
    const key = String(statementId || "");
    const fromGrid = (state.records || []).find(row => String(row.Id) === key && (row.StatementReference || row.StatementTitle));
    if (fromGrid) return fromGrid;
    for (const entry of state.sourceNodeStatements.values()) {
      const match = (entry?.rows || []).find(row => String(row.Id) === key);
      if (match) return match;
    }
    return null;
  }
  async function openPracticeDetails(statementId, practiceId) {
    const panel = ensurePracticeDetailsPanel();
    const title = panel.querySelector("#practiceDetailsPanelTitle");
    const body = panel.querySelector("#practiceDetailsPanelBody");
    const listRow = (state.statementPractices.get(String(statementId))?.rows || [])
      .find(row => String(row.RequirementId) === String(practiceId)) || {};
    const statement = findStatementForPractice(statementId);
    panel._opener = document.activeElement;
    panel._request = `${statementId}:${practiceId}`;
    title.textContent = [listRow.PracticeCode, listRow.PracticeName].filter(Boolean).join(" - ") || "Practice";
    body.innerHTML = `<div class="pd-state"><i class="fa-solid fa-spinner fa-spin" aria-hidden="true"></i> Loading practice details...</div>`;
    panel.classList.add("is-open");
    panel.setAttribute("aria-hidden", "false");
    panel.querySelector(".pd-drawer-close")?.focus({ preventScroll: true });
    try {
      const rows = await ensurePracticeDetails(statementId);
      if (panel._request !== `${statementId}:${practiceId}`) return;
      const practice = rows.find(row => String(row.PracticeId ?? row.Id) === String(practiceId));
      body.innerHTML = renderPracticeDetailsBody(practice, listRow, statement);
    } catch (error) {
      if (panel._request !== `${statementId}:${practiceId}`) return;
      body.innerHTML = `<div class="pd-state is-error"><i class="fa-solid fa-triangle-exclamation" aria-hidden="true"></i> ${escapeHtml(error.message || "Could not load the practice details.")}</div>`;
    }
  }
  function renderPracticeEvidence(evidence) {
    if (!evidence.length) return `<p class="pd-empty">No evidence is configured for this obligation.</p>`;
    return `<div class="pd-evidence-wrap"><table class="pd-evidence">
      <thead><tr><th>Evidence Type</th><th>Assurance Frequency</th><th>Cadence</th><th>Retention</th><th>Remarks</th></tr></thead>
      <tbody>${evidence.map(item => `<tr>
        <td>${escapeHtml(pdText(item.EvidenceType))}</td>
        <td>${escapeHtml(pdText(item.Frequency))}</td>
        <td>${escapeHtml(pdText(item.EvidenceCadence))}</td>
        <td>${escapeHtml(pdText(item.RetentionRequirement))}</td>
        <td>${escapeHtml(pdText(item.Remarks))}</td>
      </tr>`).join("")}</tbody>
    </table></div>`;
  }
  function renderPracticeObligation(ob, index) {
    const typeCode = pdText(ob.ObligationTypeCode);
    const detail = ob.Detail || {};
    const fields = (PRACTICE_OBLIGATION_FIELDS[typeCode] || []).filter(([name]) => pdText(detail[name]) !== "");
    const evidence = pdJsonArray(ob.EvidenceJson);
    const status = pdText(ob.Status);
    return `<article class="pd-obligation">
      <header class="pd-obligation-head">
        <span class="pd-obligation-no">${index + 1}</span>
        <h4>${escapeHtml(pdText(ob.ObligationName) || "Obligation")}</h4>
        ${ob.ObligationType ? `<span class="pd-type">${escapeHtml(ob.ObligationType)}</span>` : ""}
        ${status && status !== "Active" ? badge(status) : ""}
      </header>
      ${pdText(ob.ObligationDescription) && pdText(ob.ObligationDescription) !== pdText(ob.ObligationName) ? `<p class="pd-obligation-text">${escapeHtml(ob.ObligationDescription)}</p>` : ""}
      <h5 class="pd-subhead">${escapeHtml(pdText(ob.ObligationType) || "Obligation")} Details</h5>
      ${fields.length
        ? `<dl class="pd-grid">${fields.map(([name, label]) => pdField(label, detail[name])).join("")}${ob.Release ? pdField("Release", ob.Release) : ""}</dl>`
        : `<p class="pd-empty">No ${escapeHtml(pdText(ob.ObligationType) || "typed")} detail has been captured for this obligation.</p>`}
      <h5 class="pd-subhead">Evidence <span class="pd-count">${evidence.length}</span></h5>
      ${renderPracticeEvidence(evidence)}
    </article>`;
  }
  function renderPracticeDetailsBody(practice, listRow, statement) {
    const source = practice || {};
    const code = pdText(source.PracticeCode || listRow.PracticeCode);
    const name = pdText(source.PracticeName || listRow.PracticeName);
    const status = pdText(source.PracticeStatus || listRow.PracticeStatus || listRow.Status);
    const keywords = pdText(source.PracticeKeywords).split(/[,;|]/).map(item => item.trim()).filter(Boolean);
    const obligations = pdJsonArray(source.ObligationsJson);
    const statementLine = statement
      ? `<div class="pd-context"><i class="fa-solid fa-file-lines" aria-hidden="true"></i> Mapped to <strong>${escapeHtml(statement.StatementReference || "")}</strong>${statement.StatementTitle ? ` &middot; ${escapeHtml(statement.StatementTitle)}` : ""}</div>`
      : "";
    return `
      ${statementLine}
      <section class="pd-section">
        <div class="pd-practice-head">
          <span class="pd-code">${escapeHtml(code)}</span>
          <h3>${escapeHtml(name)}</h3>
          ${status ? badge(status) : ""}
        </div>
        <dl class="pd-grid">
          ${pdField("Practice Statement", source.PracticeDescription, true)}
          ${pdField("Objective", source.PracticeObjective, true)}
          <div class="pd-field full"><dt>Keywords</dt><dd>${keywords.length ? `<span class="pd-tags">${keywords.map(word => `<span class="pd-tag">${escapeHtml(word)}</span>`).join("")}</span>` : `<span class="pd-muted">Not set</span>`}</dd></div>
        </dl>
        ${practice ? "" : `<p class="pd-empty">The full practice record could not be read for this statement.</p>`}
      </section>
      <section class="pd-section">
        <h4 class="pd-section-title"><i class="fa-solid fa-scale-balanced" aria-hidden="true"></i> Mapped Obligations <span class="pd-count">${obligations.length}</span></h4>
        ${obligations.length
          ? obligations.map(renderPracticeObligation).join("")
          : `<p class="pd-empty">No obligation is mapped to this practice for this statement.</p>`}
      </section>`;
  }
