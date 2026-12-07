/* Read-only spectator gallery renderer (DOM textContent only, zero write endpoints). */
(function () {
  "use strict";

  var REFRESH_MS = 10000;
  var timerId = null;
  var summaryInFlight = false;

  var statusLine = document.getElementById("statusLine");
  var refreshBtn = document.getElementById("refreshBtn");
  var autoToggle = document.getElementById("autoRefreshToggle");
  var saveKpis = document.getElementById("saveKpis");
  var saveEmpty = document.getElementById("saveEmpty");
  var reposBody = document.getElementById("reposBody");
  var reposEmpty = document.getElementById("reposEmpty");
  var promotionsBody = document.getElementById("promotionsBody");
  var promotionsEmpty = document.getElementById("promotionsEmpty");
  var policiesBody = document.getElementById("policiesBody");
  var policiesEmpty = document.getElementById("policiesEmpty");

  function clearNode(node) {
    while (node.firstChild) {
      node.removeChild(node.firstChild);
    }
  }

  function makeCell(label, text, className) {
    var td = document.createElement("td");
    td.setAttribute("data-label", label);
    if (className) {
      td.className = className;
    }
    td.textContent = text;
    return td;
  }

  function makeBadgeCell(label, text, tone) {
    var td = document.createElement("td");
    td.setAttribute("data-label", label);
    var span = document.createElement("span");
    span.className = "badge " + (tone || "");
    span.textContent = text;
    td.appendChild(span);
    return td;
  }

  function formatBytes(numBytes) {
    var n = Number(numBytes || 0);
    if (!Number.isFinite(n) || n <= 0) {
      return "0 B";
    }
    if (n >= 1048576) {
      return (n / 1048576).toFixed(2) + " MiB";
    }
    if (n >= 1024) {
      return (n / 1024).toFixed(1) + " KiB";
    }
    return String(Math.round(n)) + " B";
  }

  function formatShortSha(sha) {
    if (typeof sha !== "string" || !sha) {
      return "--";
    }
    return sha.slice(0, 8);
  }

  function stateTone(syncState) {
    if (syncState === "synced") {
      return "badge-ok";
    }
    if (syncState === "ahead" || syncState === "behind") {
      return "badge-warn";
    }
    return "badge-bad";
  }

  function renderSaveMeta(meta) {
    clearNode(saveKpis);
    if (!meta || typeof meta !== "object") {
      saveEmpty.hidden = false;
      return;
    }
    saveEmpty.hidden = true;
    var items = [
      ["Day", meta.day !== null && meta.day !== undefined ? String(meta.day) : "--"],
      ["Biome", meta.biome_id || "--"],
      ["Fleet Count", meta.fleet_count !== null && meta.fleet_count !== undefined ? String(meta.fleet_count) : "--"],
      ["Experiments", meta.experiment_count !== null && meta.experiment_count !== undefined ? String(meta.experiment_count) : "0"],
      ["Slot / Rev", (meta.slot || "main") + " (v" + String(meta.version || 0) + ")"],
      ["Updated (UTC)", meta.updated_at || "--"]
    ];
    for (var i = 0; i < items.length; i++) {
      var card = document.createElement("div");
      card.className = "kpi-card";
      var lbl = document.createElement("div");
      lbl.className = "kpi-label";
      lbl.textContent = items[i][0];
      var val = document.createElement("div");
      val.className = "kpi-value";
      val.textContent = items[i][1];
      card.appendChild(lbl);
      card.appendChild(val);
      saveKpis.appendChild(card);
    }
  }

  function driftTone(driftState) {
    if (driftState === "pinned") {
      return "badge-ok";
    }
    if (driftState === "ahead" || driftState === "behind" || driftState === "dirty" || driftState === "drifted") {
      return "badge-warn";
    }
    return "";
  }

  function renderRepos(repos) {
    clearNode(reposBody);
    if (!Array.isArray(repos) || repos.length === 0) {
      reposEmpty.hidden = false;
      return;
    }
    reposEmpty.hidden = true;
    for (var i = 0; i < repos.length; i++) {
      var r = repos[i];
      var tr = document.createElement("tr");
      var titleText = (r.title || r.id || "repo") + " (" + (r.id || "") + ")";
      var syncText = String(r.sync_state || "unknown");
      if (r.ahead || r.behind) {
        syncText += " (+" + String(r.ahead || 0) + "/-" + String(r.behind || 0) + ")";
      }
      var driftLabel = String(r.drift_state || "unpinned");
      if (r.pinned_sha) {
        driftLabel = formatShortSha(r.pinned_sha) + " [" + driftLabel + "]";
      }
      var actionText = "none";
      if (r.latest_action && r.latest_action.action_id) {
        actionText = r.latest_action.action_id + " [" + (r.latest_action.status || "unknown") + "]";
      }
      var intakeText = r.intake_ready ? "ready" : "none";
      var intakeTone = r.intake_ready ? "badge-ok" : "";
      tr.appendChild(makeCell("Repository", titleText, ""));
      tr.appendChild(makeCell("Zone", String(r.zone_id || "--"), "mono"));
      tr.appendChild(makeBadgeCell("Sync State", syncText, stateTone(r.sync_state)));
      tr.appendChild(makeBadgeCell("Pinned / Drift", driftLabel, driftTone(r.drift_state)));
      tr.appendChild(makeCell("HEAD SHA", formatShortSha(r.head_sha), "mono"));
      tr.appendChild(makeCell("Latest Action", actionText, "mono"));
      tr.appendChild(makeCell("Promotions", String(r.promotion_count || 0), "mono"));
      tr.appendChild(makeBadgeCell("Intake", intakeText, intakeTone));
      tr.appendChild(makeCell("Artifacts", String(r.artifact_count || 0), "mono"));
      reposBody.appendChild(tr);
    }
  }

  function renderPromotions(promotions) {
    if (!promotionsBody || !promotionsEmpty) {
      return;
    }
    clearNode(promotionsBody);
    if (!Array.isArray(promotions) || promotions.length === 0) {
      promotionsEmpty.hidden = false;
      return;
    }
    promotionsEmpty.hidden = true;
    for (var i = 0; i < promotions.length; i++) {
      var p = promotions[i];
      var tr = document.createElement("tr");
      var modeTone = p.author_mode === "external_contributor" ? "badge-warn" : "badge-ok";
      tr.appendChild(makeCell("Contribution ID", String(p.contribution_id || "--"), "mono"));
      tr.appendChild(makeCell("Target Repo", String(p.repo_id || "--"), "mono"));
      tr.appendChild(makeCell("Direction", String(p.direction || "--"), "mono"));
      tr.appendChild(makeBadgeCell("Provenance", String(p.author_mode || "single_user"), modeTone));
      tr.appendChild(makeCell("Review Status", String(p.review_status || "pending_owner_review"), "mono"));
      tr.appendChild(makeCell("Created (UTC)", String(p.created_at || "--"), "mono"));
      promotionsBody.appendChild(tr);
    }
  }

  function renderPolicies(policies) {
    clearNode(policiesBody);
    if (!Array.isArray(policies) || policies.length === 0) {
      policiesEmpty.hidden = false;
      return;
    }
    policiesEmpty.hidden = true;
    for (var i = 0; i < policies.length; i++) {
      var p = policies[i];
      var tr = document.createElement("tr");
      var qualityTone = p.is_untrained ? "badge-warn" : "badge-ok";
      var qualityLabel = String(p.quality || "unknown") + (p.is_untrained ? " (untrained)" : "");
      var steps = Number(p.training_steps || 0);
      tr.appendChild(makeCell("Policy ID", String(p.policy_id || "--"), "mono"));
      tr.appendChild(makeBadgeCell("Quality", qualityLabel, qualityTone));
      tr.appendChild(makeCell("Steps", Number.isFinite(steps) ? steps.toLocaleString("en-US") : "0", "mono"));
      tr.appendChild(makeCell("Task", String(p.task || "stand_balance"), "mono"));
      tr.appendChild(makeCell("Size", formatBytes(p.bytes), "mono"));
      tr.appendChild(makeCell("Updated (UTC)", String(p.mtime_utc || "--"), "mono"));
      policiesBody.appendChild(tr);
    }
  }

  function setStatus(text, isError) {
    statusLine.textContent = text;
    statusLine.setAttribute("data-state", isError ? "error" : "ok");
  }

  function fetchSummary() {
    if (summaryInFlight) {
      return;
    }
    summaryInFlight = true;
    setStatus("Refreshing summary...", false);
    fetch("/api/spectator/summary", { credentials: "same-origin", cache: "no-store" })
      .then(function (resp) {
        if (!resp.ok) {
          throw new Error("HTTP " + String(resp.status));
        }
        return resp.json();
      })
      .then(function (data) {
        summaryInFlight = false;
        renderSaveMeta(data.latest_save_meta || null);
        renderRepos(data.repos || []);
        renderPromotions(data.recent_promotions || []);
        renderPolicies(data.anthro_policies || []);
        setStatus("Updated at " + String(data.generated_at || "now") + " (read-only)", false);
      })
      .catch(function (err) {
        summaryInFlight = false;
        setStatus("Unable to load spectator summary: " + String(err && err.message ? err.message : err), true);
      });
  }

  function syncTimer() {
    if (timerId !== null) {
      window.clearInterval(timerId);
      timerId = null;
    }
    if (autoToggle && autoToggle.checked) {
      timerId = window.setInterval(fetchSummary, REFRESH_MS);
    }
  }

  if (refreshBtn) {
    refreshBtn.addEventListener("click", fetchSummary);
  }
  if (autoToggle) {
    autoToggle.addEventListener("change", syncTimer);
  }

  fetchSummary();
  syncTimer();
})();
