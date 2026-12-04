/*
  Framework Repository Dashboard (092)
  Repository landing page: one card / row per framework version (release)
  with its Controls (source statements), Practices and Obligations.

  Data: GET {gateway}/framework-dashboard  -> dbo.cm_get_framework_dashboard
    data[0]  one row per framework
    data[1]  one totals row (distinct practices / obligations across frameworks)
*/
(() => {
  "use strict";

  const cfg = window.cmFrameworkDashboard || {};
  const api = cfg.api || "";
  const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content || "";
  const appUrl = path => (window.gracUrl ? window.gracUrl.app(path) : path);

  const root = document.querySelector("#frameworkDashboard");
  if (!root) return;

  const el = {
    search: root.querySelector("#fwSearch"),
    status: root.querySelector("#fwStatus"),
    message: root.querySelector("#fwMessage"),
    loading: root.querySelector("#fwLoading"),
    cards: root.querySelector("#fwCards"),
    tableWrap: root.querySelector("#fwTableWrap"),
    tableBody: root.querySelector("#fwTableBody"),
    tableFoot: root.querySelector("#fwTableFoot"),
    exportBtn: root.querySelector("#fwExport"),
    toggles: root.querySelectorAll("[data-view]")
  };

  const VIEW_KEY = "cm.frameworkDashboard.view";
  const state = { rows: [], totals: {}, view: readView(), loadVersion: 0 };

  const escapeHtml = value => String(value ?? "").replace(/[&<>"']/g, c => ({ "&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#039;" })[c]);
  const num = value => Number(value ?? 0) || 0;
  const fmt = value => num(value).toLocaleString();
  const pct = (part, whole) => (num(whole) > 0 ? Math.round((num(part) / num(whole)) * 100) : 0);
  const pick = (row, name) => row?.[name] ?? row?.[name[0].toLowerCase() + name.slice(1)];
  const parseJson = text => { try { const v = JSON.parse(text || "[]"); return Array.isArray(v) ? v : []; } catch { return []; } };

  function readView() {
    try { return localStorage.getItem(VIEW_KEY) === "table" ? "table" : "cards"; } catch { return "cards"; }
  }
  function saveView(view) {
    try { localStorage.setItem(VIEW_KEY, view); } catch { /* storage unavailable */ }
  }

  async function fetchJson(url, options) {
    let response;
    try { response = await fetch(url, options); }
    catch { throw new Error("Unable to reach the repository service."); }
    if (response.status === 401) throw new Error("Your session has expired. Please sign in again.");
    if (response.status === 403) throw new Error("You do not have permission to view the framework dashboard.");
    let result;
    try { result = await response.json(); }
    catch { throw new Error("The repository service returned an invalid response."); }
    if (!(result.success ?? result.Success)) throw new Error(result.message || result.Message || "Request failed.");
    return result;
  }

  function showMessage(text) { el.message.textContent = text; el.message.hidden = false; }
  function clearMessage() { el.message.textContent = ""; el.message.hidden = true; }

  async function load() {
    const version = ++state.loadVersion;
    clearMessage();
    el.loading.hidden = false;
    el.loading.textContent = "Loading frameworks...";
    const qs = new URLSearchParams({ search: el.search.value.trim(), status: el.status.value });
    try {
      const result = await fetchJson(`${api}/framework-dashboard?${qs}`);
      if (version !== state.loadVersion) return;
      const tables = result.data || result.Data || [];
      state.rows = tables[0] || [];
      state.totals = (tables[1] || [])[0] || {};
      render();
    } catch (error) {
      if (version !== state.loadVersion) return;
      state.rows = []; state.totals = {};
      render();
      showMessage(error.message);
    }
  }

  function render() {
    renderKpis();
    const empty = state.rows.length === 0;
    el.loading.hidden = !empty;
    el.loading.textContent = empty ? "No frameworks match the current filters." : "";
    el.cards.hidden = state.view !== "cards" || empty;
    el.tableWrap.hidden = state.view !== "table" || empty;
    el.toggles.forEach(btn => btn.classList.toggle("active", btn.dataset.view === state.view));
    el.exportBtn.disabled = empty;
    if (state.view === "cards") renderCards(); else renderTable();
  }

  function renderKpis() {
    const t = state.totals;
    const set = (key, value) => { const node = root.querySelector(`[data-kpi="${key}"]`); if (node) node.textContent = value; };
    set("FrameworkCount", fmt(pick(t, "FrameworkCount")));
    set("ControlCount", fmt(pick(t, "ControlCount")));
    set("PracticeCount", fmt(pick(t, "PracticeCount")));
    set("ObligationCount", fmt(pick(t, "ObligationCount")));
    set("Coverage", `${pct(pick(t, "MappedControlCount"), pick(t, "ControlCount"))}%`);
    const note = root.querySelector('[data-kpi-note="AuthorityCount"]');
    if (note) {
      const n = num(pick(t, "AuthorityCount"));
      note.textContent = `${fmt(n)} ${n === 1 ? "authority" : "authorities"}`;
    }
  }

  function statusBadge(status) {
    const s = String(status || "");
    return `<span class="fw-badge fw-badge-${escapeHtml(s.toLowerCase())}">${escapeHtml(s || "-")}</span>`;
  }

  function coverageBar(label, part, whole, hint) {
    const p = pct(part, whole);
    const tone = p >= 90 ? "good" : p >= 50 ? "mid" : "low";
    return `<div class="fw-cov" title="${escapeHtml(hint)}">
        <div class="fw-cov-label"><span>${escapeHtml(label)}</span><span>${fmt(part)} / ${fmt(whole)} <b>${p}%</b></span></div>
        <div class="fw-cov-track"><div class="fw-cov-fill fw-${tone}" style="width:${p}%"></div></div>
      </div>`;
  }

  function chips(items, title) {
    if (!items.length) return "";
    return `<div class="fw-chips"><span class="fw-chips-title">${escapeHtml(title)}</span>${items.map(i =>
      `<span class="fw-chip">${escapeHtml(i.Name || i.name || i.Code || "-")} <b>${fmt(i.Count ?? i.count)}</b></span>`).join("")}</div>`;
  }

  function formatDate(value) {
    if (!value) return "";
    const d = new Date(value);
    return isNaN(d) ? String(value) : d.toLocaleDateString(undefined, { year: "numeric", month: "short", day: "numeric" });
  }

  function renderCards() {
    el.cards.innerHTML = state.rows.map(row => {
      const controls = num(row.ControlCount);
      const practices = num(row.PracticeCount);
      const types = parseJson(row.ObligationTypesJson);
      const classes = parseJson(row.ClassificationsJson);
      const effective = formatDate(row.EffectiveDate);
      const structureLink = cfg.canViewStructure
        ? `<button type="button" class="fw-link" data-structure="${escapeHtml(row.ReleaseId)}">Source structure <i class="fa-solid fa-arrow-right"></i></button>`
        : "";
      return `<article class="fw-card">
          <header class="fw-card-head">
            <div class="fw-card-title">
              <span class="fw-authority" title="${escapeHtml(row.Authority)}">${escapeHtml(row.AuthorityCode || row.Authority)}</span>
              <h3 title="${escapeHtml(row.Artifact)}">${escapeHtml(row.Artifact)}</h3>
              <p>${escapeHtml(row.ArtifactCode)}${row.Version ? ` &middot; ${escapeHtml(row.Version)}` : ""}</p>
            </div>
            ${statusBadge(row.ReleaseStatus)}
          </header>
          <div class="fw-counts">
            <div><strong>${fmt(controls)}</strong><span>Controls</span></div>
            <div><strong>${fmt(practices)}</strong><span>Practices</span></div>
            <div><strong>${fmt(row.ObligationCount)}</strong><span>Obligations</span></div>
          </div>
          <div class="fw-coverage">
            ${coverageBar("Controls with practices", row.MappedControlCount, controls, "Controls mapped to at least one practice")}
            ${coverageBar("Controls with obligations", row.ControlsWithObligations, controls, "Controls with at least one obligation")}
            ${coverageBar("Practices with obligations", row.PracticesWithObligations, practices, "Practices with at least one obligation assigned for this framework")}
          </div>
          ${chips(types, "Obligation types")}
          ${chips(classes, "Classification")}
          <footer class="fw-card-foot">
            <span>${fmt(row.SectionCount)} sections${effective ? ` &middot; effective ${escapeHtml(effective)}` : ""}</span>
            ${structureLink}
          </footer>
        </article>`;
    }).join("");
  }

  function renderTable() {
    el.tableBody.innerHTML = state.rows.map(row => {
      const controls = num(row.ControlCount);
      return `<tr>
          <td title="${escapeHtml(row.Authority)}">${escapeHtml(row.AuthorityCode || row.Authority)}</td>
          <td><strong>${escapeHtml(row.Artifact)}</strong><div class="fw-sub">${escapeHtml(row.ArtifactCode)}</div></td>
          <td>${escapeHtml(row.Version)}</td>
          <td>${statusBadge(row.ReleaseStatus)}</td>
          <td class="num">${fmt(row.SectionCount)}</td>
          <td class="num">${fmt(controls)}</td>
          <td class="num">${fmt(row.PracticeCount)}</td>
          <td class="num">${fmt(row.ObligationCount)}</td>
          <td class="num">${pct(row.MappedControlCount, controls)}%</td>
          <td class="num">${pct(row.ControlsWithObligations, controls)}%</td>
        </tr>`;
    }).join("");
    const t = state.totals;
    el.tableFoot.innerHTML = `<tr>
        <td colspan="4">Total &middot; ${fmt(pick(t, "FrameworkCount"))} frameworks <span class="fw-sub">(practices and obligations counted once)</span></td>
        <td class="num">${fmt(state.rows.reduce((s, r) => s + num(r.SectionCount), 0))}</td>
        <td class="num">${fmt(pick(t, "ControlCount"))}</td>
        <td class="num">${fmt(pick(t, "PracticeCount"))}</td>
        <td class="num">${fmt(pick(t, "ObligationCount"))}</td>
        <td class="num">${pct(pick(t, "MappedControlCount"), pick(t, "ControlCount"))}%</td>
        <td class="num"></td>
      </tr>`;
  }

  function exportCsv() {
    const header = ["Authority", "Authority Code", "Framework", "Framework Code", "Version", "Status", "Effective Date",
      "Sections", "Controls", "Practices", "Obligations", "Controls With Practices", "Controls With Obligations", "Practices With Obligations", "Obligation Types"];
    const cell = v => {
      const s = String(v ?? "");
      // Neutralise spreadsheet formula injection, then quote.
      const safe = /^[=+\-@]/.test(s) ? `'${s}` : s;
      return `"${safe.replace(/"/g, '""')}"`;
    };
    const lines = [header.map(cell).join(",")].concat(state.rows.map(r => [
      r.Authority, r.AuthorityCode, r.Artifact, r.ArtifactCode, r.Version, r.ReleaseStatus, r.EffectiveDate ? String(r.EffectiveDate).slice(0, 10) : "",
      num(r.SectionCount), num(r.ControlCount), num(r.PracticeCount), num(r.ObligationCount),
      num(r.MappedControlCount), num(r.ControlsWithObligations), num(r.PracticesWithObligations),
      parseJson(r.ObligationTypesJson).map(t => `${t.Name}: ${t.Count}`).join("; ")
    ].map(cell).join(",")));
    const blob = new Blob(["﻿" + lines.join("\r\n")], { type: "text/csv;charset=utf-8" });
    const link = document.createElement("a");
    link.href = URL.createObjectURL(blob);
    link.download = `framework-repository-${new Date().toISOString().slice(0, 10)}.csv`;
    document.body.appendChild(link);
    link.click();
    link.remove();
    setTimeout(() => URL.revokeObjectURL(link.href), 1000);
  }

  // Drill-through to the release's Source Structure, using the existing
  // releases -> source-structure navigation context (see IsAllowedNavigation).
  async function openStructure(releaseId) {
    const row = state.rows.find(r => String(r.ReleaseId) === String(releaseId));
    if (!row) return;
    try {
      const result = await fetchJson(`${api}/navigation-code`, {
        method: "POST",
        headers: { "Content-Type": "application/json", "X-CSRF-TOKEN": csrfToken },
        body: JSON.stringify({
          sourceArea: "releases",
          targetArea: "source-structure",
          filterType: "Release",
          filterId: Number(row.ReleaseId),
          parentAuthorityId: Number(row.AuthorityId) || null,
          parentArtifactId: Number(row.ArtifactId) || null,
          displayCode: row.Version || "",
          displayName: row.ArtifactCode || row.Artifact || ""
        })
      });
      const code = result.code || result.Code || "";
      window.location.href = appUrl(`/Repository/Index/source-structure?code=${encodeURIComponent(code)}`);
    } catch (error) {
      showMessage(error.message);
    }
  }

  let searchTimer = 0;
  el.search.addEventListener("input", () => { clearTimeout(searchTimer); searchTimer = setTimeout(load, 300); });
  el.status.addEventListener("change", load);
  el.exportBtn.addEventListener("click", exportCsv);
  el.toggles.forEach(btn => btn.addEventListener("click", () => {
    state.view = btn.dataset.view === "table" ? "table" : "cards";
    saveView(state.view);
    render();
  }));
  el.cards.addEventListener("click", event => {
    const button = event.target.closest("[data-structure]");
    if (button) openStructure(button.dataset.structure);
  });

  load();
})();
