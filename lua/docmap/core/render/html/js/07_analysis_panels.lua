---@module 'docmap.core.render.html.js.07_analysis_panels'
--- A slice of the page's script: Analysis tab (second part).
---
--- Not a script of its own: the slices are joined in order inside one function (see `html/js/init.lua`), so a
--- slice may use what an earlier one declared and may stop between two statements.

return [[
  // ---------------------------------------------------------------------
  // Analysis -> Telemetry: the runtime-analysis.nvim join, on demand.
  //
  // Not computed from the embedded IR, and cannot be: call counts change
  // between runs, and baking them into `module_map.json` would make
  // `--check`'s byte-for-byte comparison depend on when it happened to run
  // relative to real usage — the same reason `core/tools.lua`'s own header
  // keeps host-presence checks out of the artifact, one step further
  // (there, the *shape* is deterministic and only presence is not; here,
  // the counts themselves are the volatile part). `/api/telemetry` reads
  // `runtime-analysis.telemetry` straight off disk on every request, so
  // this is always the latest aggregate, never a stale snapshot baked in
  // at generate() time — see `docmap.editor.serve`'s own header for
  // why that means a server, exactly the History tab's own reasoning.
  //
  // `state.tsnap` (which capture the single-view table reads) and
  // `state.tsnapb` (set only in compare mode — `null` means "not
  // comparing", the string `"latest"` means "compare against the live
  // aggregate explicitly", anything else is a snapshot name) both default
  // to `null`/`"latest"` meaning the live aggregate, matching what this
  // panel always showed before named snapshots existed. Threaded through
  // `navigate()`/the URL the same way `atool`/`asort` already are, so a
  // link to a specific comparison is shareable.
  // ---------------------------------------------------------------------
  var telSnapLoaded = false, telSnapList = null;
  var telCache = {}, telReqToken = 0;

  // Fetch (and cache) /api/telemetry's response for one capture. `name` is
  // null/"latest" for the live aggregate, otherwise a snapshot name — both
  // forms state.tsnap/state.tsnapb can hold.
  function telFetch(name){
    var key = (!name || name === "latest") ? "" : name;
    if(telCache[key]) return Promise.resolve(telCache[key]);
    var url = key ? ("/api/telemetry?snapshot=" + encodeURIComponent(key)) : "/api/telemetry";
    return fetch(url).then(function(r){ return r.json(); }).then(function(d){
      telCache[key] = d;
      return d;
    });
  }

  // The rows of an answer, one per function. Several telemetry keys can mean one function: `functions` has them
  // added up, `rows` has one row per key. A host from before `functions` answers `rows` alone.
  function telRows(d){ return d.functions || d.rows || []; }

  function drawAnalysisTelemetry(){
    var host = document.getElementById("anbody");
    if(!historyAvailable()){
      setMarkup(host, '<p class="hmsg">' + paragraphs(t("page.telemetry.file")) + '</p>');
      return;
    }

    var token = ++telReqToken;
    setMarkup(host, '<p class="hmsg">' + esc(t("page.telemetry.loading")) + '</p>');

    var snapListPromise = telSnapLoaded
      ? Promise.resolve(telSnapList)
      : fetch("/api/telemetry/snapshots").then(function(r){ return r.json(); }).then(function(d){
          telSnapLoaded = true;
          telSnapList = (d && d.snapshots) || [];
          return telSnapList;
        }).catch(function(){ telSnapLoaded = true; telSnapList = []; return telSnapList; });

    var fetches = [telFetch(state.tsnap)];
    if(state.tsnapb) fetches.push(telFetch(state.tsnapb));

    Promise.all([snapListPromise].concat(fetches))
      .then(function(results){
        if(token !== telReqToken) return; // a newer selection superseded this one
        renderAnalysisTelemetryBody(results[1], state.tsnapb ? results[2] : null);
      })
      .catch(function(e){
        if(token !== telReqToken) return;
        explainFetchFailure(e, "telemetry").then(function(msg){
          // The token is re-checked after the probe: a newer selection may
          // have superseded this one while it was in flight.
          if(token === telReqToken) setMarkup(host, msg);
        });
      });
  }

  // The picker row: "Snapshot:" (single view) plus, once at least one
  // snapshot exists, a "Compare vs:" second select that switches into the
  // diff render below. Rendered even with zero snapshots saved yet — the
  // "Snapshot:" select still lets a reader pick "Latest" explicitly, and
  // an empty picker row would read as a missing feature rather than "no
  // snapshots saved yet".
  // {v, l} (value, label) objects to <option> HTML, marking whichever
  // matches "selected" -- one small builder instead of the fragile "join
  // then string-replace the right value= in afterward" a first draft of
  // this used, which risked matching the wrong option whenever one value
  // was a substring of another. Objects rather than [value, label]
  // tuples for a second, entirely mechanical reason: this whole script is
  // one Lua long-bracket string, and two adjacent closing square brackets
  // anywhere inside it -- which a tuple array closing right after a
  // nested one produces -- close that Lua string early. Not a style
  // preference; the first draft of this function shipped with exactly
  // that bug.
  function telOptionsHTML(items, selected){
    return items.map(function(it){
      return '<option value="' + esc(it.v) + '"' + (it.v === selected ? " selected" : "") + '>' +
        esc(it.l) + "</option>";
    }).join("");
  }

  function telPickerHTML(){
    var aItems = [{ v: "", l: t("page.telemetry.latest") }].concat((telSnapList || []).map(function(s){
      return { v: s.name, l: s.name + " (" + fmtMoment(s.saved_at) + ")" };
    }));
    var h = ['<div class="telpicker">'];
    h.push('<label>' + esc(t("page.telemetry.snapshot")) + ' <select id="telsnap">' +
      telOptionsHTML(aItems, state.tsnap || "") + '</select></label>');
    if((telSnapList || []).length > 0){
      var bItems = [{ v: "", l: t("page.telemetry.not-comparing") }, { v: "latest", l: t("page.telemetry.latest") }]
        .concat((telSnapList || []).map(function(s){ return { v: s.name, l: s.name }; }));
      h.push('<label>' + esc(t("page.telemetry.compare-vs")) + ' <select id="telsnapb">' +
        telOptionsHTML(bItems, state.tsnapb || "") + '</select></label>');
    }
    h.push("</div>");
    return h.join("");
  }

  function telWirePicker(){
    var snapSel = document.getElementById("telsnap");
    if(snapSel) snapSel.addEventListener("change", function(){
      navigate({ tab: "analysis", atool: "telemetry", tsnap: snapSel.value || null });
    });
    var snapBSel = document.getElementById("telsnapb");
    if(snapBSel) snapBSel.addEventListener("change", function(){
      navigate({ tab: "analysis", atool: "telemetry", tsnapb: snapBSel.value || null });
    });
  }

  function telUnavailableMessage(d){
    // `reason_code` is the host's stable word for why runtime-analysis cannot be read at all; each code has a
    // text of its own. A code this page does not know shows the host's `reason` as text (escaped, never
    // evaluated); no code at all goes on to the comparisons below.
    var code = d && d.reason_code;
    if(code === "runtime-analysis-not-found") return rich(t("page.telemetry.not-found"));
    if(code === "runtime-analysis-load-failed"){
      return rich(t("page.telemetry.load-failed", { reason: String((d && d.reason) || "") }));
    }
    if(code && d.reason) return esc(String(d.reason));
    // `reason` is the host's word for what is missing, compared, never shown.
    var reason = (d && d.reason) || "unknown";
    if(reason === "no namespace") return rich(t("page.telemetry.no-namespace"));
    if(reason === "no map generated yet") return rich(t("page.runtime.no-map"));
    if(reason === "snapshot not found"){
      return rich(t("page.runtime.snapshot-missing", { snapshot: (d && d.snapshot) || "" }));
    }
    return rich(t("page.telemetry.no-data", { namespace: (d && d.namespace) || "" }));
  }

  function renderAnalysisTelemetryBody(dA, dB){
    var host = document.getElementById("anbody");

    if(!dA || !dA.available){
      setMarkup(host, telPickerHTML() + '<p class="ntext none">' + telUnavailableMessage(dA) + '</p>');
      telWirePicker();
      return;
    }
    if(dB !== null && (!dB || !dB.available)){
      setMarkup(host, telPickerHTML() + '<p class="ntext none">' + telUnavailableMessage(dB) + '</p>');
      telWirePicker();
      return;
    }

    var parts = [telPickerHTML()];

    if(dB === null){
      // Single-capture view — unchanged from before the picker existed,
      // just fed by whichever capture is currently selected instead of
      // always the live aggregate.
      var totalRows = telRows(dA).length;
      var rows = anFilter(telRows(dA).map(function(r){
        return {
          id: r.id, fn: r.fn, ir_key: r.ir_key, calls: r.calls,
          has_static_caller: r.has_static_caller,
          haystack: r.ir_key, sortkey: r.ir_key
        };
      }));

      if(totalRows === 0){
        parts.push('<p class="ntext none">' + rich(t("page.telemetry.unresolved", { namespace: dA.namespace })) + '</p>');
        setMarkup(host, parts.join(""));
        telWirePicker();
        return;
      }

      var cols = [
        { label: t("page.an.col.function"), key: "ir_key", get: function(r){ return r.ir_key; }, initial: "asc" },
        { label: t("page.telemetry.col.calls"), key: "calls", get: function(r){ return r.calls; }, initial: "desc" },
        { label: t("page.telemetry.col.static"), key: "has_static_caller",
          get: function(r){ return r.has_static_caller ? 1 : 0; }, initial: "desc" }
      ];
      anSort(rows, cols, function(a, b){ return b.calls - a.calls; });

      parts.push('<p class="nsub">' + rich(t(state.tsnap ? "page.telemetry.sub.snapshot" : "page.telemetry.sub.latest",
        { count: rows.length, namespace: dA.namespace, snapshot: state.tsnap })) +
        anFilterNote(rows.length, totalRows) + '</p>');
      if(rows.length === 0){
        parts.push('<p class="ntext none">' + esc(t("page.an.nomatch.function")) + '</p>');
        setMarkup(host, parts.join(""));
        telWirePicker();
        return;
      }
      parts.push('<table class="antable">' + anHead(cols) + '<tbody>');
      rows.forEach(function(r){
        parts.push('<tr class="anrow" data-node="' + esc(r.id) + '">' +
          '<td><code>' + esc(r.ir_key) + '</code></td>' +
          '<td>' + r.calls + '</td>' +
          '<td>' + esc(t(r.has_static_caller ? "page.an.yes" : "page.telemetry.no-static")) + '</td>' +
          '</tr>');
      });
      parts.push("</tbody></table>");
      setMarkup(host, parts.join(""));
      host.querySelectorAll(".anrow").forEach(function(tr){
        tr.addEventListener("click", function(){
          navigate({ tab: "tree", id: tr.dataset.node });
        });
      });
      telWirePicker();
      return;
    }

    // A/B diff — the point of naming snapshots at all: "what changed
    // between these two captures", not just "what does one look like".
    // Union of both sides' functions, not an intersection: a function only
    // one side has data for is exactly as real a result as one both do —
    // it either did not exist yet, or was never called, at the other
    // point in time, which is itself the answer to "what changed".
    var byKeyA = {}, byKeyB = {};
    telRows(dA).forEach(function(r){ byKeyA[r.ir_key] = r; });
    telRows(dB).forEach(function(r){ byKeyB[r.ir_key] = r; });
    var allKeys = Object.keys(byKeyA);
    Object.keys(byKeyB).forEach(function(k){ if(!(k in byKeyA)) allKeys.push(k); });

    var diffRows = anFilter(allKeys.map(function(k){
      var ra = byKeyA[k], rb = byKeyB[k];
      var callsA = ra ? ra.calls : 0, callsB = rb ? rb.calls : 0;
      return {
        id: (ra || rb).id, ir_key: k, callsA: callsA, callsB: callsB,
        delta: callsB - callsA, haystack: k, sortkey: k
      };
    }));

    var cols = [
      { label: t("page.an.col.function"), key: "ir_key", get: function(r){ return r.ir_key; }, initial: "asc" },
      { label: "A", key: "callsA", get: function(r){ return r.callsA; }, initial: "desc" },
      { label: "B", key: "callsB", get: function(r){ return r.callsB; }, initial: "desc" },
      { label: "Δ (B − A)", key: "delta", get: function(r){ return Math.abs(r.delta); }, initial: "desc" }
    ];
    anSort(diffRows, cols, function(a, b){ return Math.abs(b.delta) - Math.abs(a.delta); });

    // "latest" is the name of the live capture, the same word the link carries.
    var aLabel = state.tsnap ? state.tsnap : "latest";
    var bLabel = (state.tsnapb === "latest" || !state.tsnapb) ? "latest" : state.tsnapb;
    parts.push('<p class="nsub">' + rich(t("page.telemetry.comparing", { a: aLabel, b: bLabel, count: diffRows.length })) +
      anFilterNote(diffRows.length, allKeys.length) + '</p>');
    if(diffRows.length === 0){
      parts.push('<p class="ntext none">' + esc(t("page.an.nomatch.function")) + '</p>');
      setMarkup(host, parts.join(""));
      telWirePicker();
      return;
    }
    parts.push('<table class="antable">' + anHead(cols) + '<tbody>');
    diffRows.forEach(function(r){
      var sign = r.delta > 0 ? "+" : "";
      parts.push('<tr class="anrow" data-node="' + esc(r.id) + '">' +
        '<td><code>' + esc(r.ir_key) + '</code></td>' +
        '<td>' + r.callsA + '</td>' +
        '<td>' + r.callsB + '</td>' +
        '<td class="' + (r.delta > 0 ? "telup" : r.delta < 0 ? "teldown" : "") + '">' +
          sign + r.delta + '</td>' +
        '</tr>');
    });
    parts.push("</tbody></table>");
    setMarkup(host, parts.join(""));
    host.querySelectorAll(".anrow").forEach(function(tr){
      tr.addEventListener("click", function(){
        navigate({ tab: "tree", id: tr.dataset.node });
      });
    });
    telWirePicker();
  }

  // ---------------------------------------------------------------------
  // Analysis -> Loaded: the runtime-analysis.loaded persisted-snapshot join,
  // "cold viewing" of a loaded-vs-declared diff taken
  // in a process that is not this one.
  //
  // Unlike Telemetry, there is no "live aggregate" fallback here: a loaded
  // diff is inherently a property of *some* live session's package.loaded,
  // and the only such session `:DocBrowse loaded` can read is the one the
  // browser was opened from — a browser tab, running in a different
  // process entirely, has no live package.loaded of its own to read. So
  // this panel only ever reads named snapshots (`:RA loaded snapshot
  // <prefix> [name]`, runtime-analysis.nvim's own §5.4 command) — never a
  // "Latest" option the way Telemetry's picker has one. `state.lsnap` is
  // `null` until a snapshot is actually chosen; the panel prompts for one
  // rather than guessing.
  // ---------------------------------------------------------------------
  var loadedSnapLoaded = false, loadedSnapList = null;
  var loadedCache = {};

  function loadedFetch(name){
    if(loadedCache[name]) return Promise.resolve(loadedCache[name]);
    return fetch("/api/loaded?snapshot=" + encodeURIComponent(name))
      .then(function(r){ return r.json(); })
      .then(function(d){ loadedCache[name] = d; return d; });
  }

  // ── Checklist ────────────────────────────────────────────────────────────
  //
  // The one Analysis panel whose data is baked but whose *verdict* is not.
  // `IR.checklist` carries the whole ledger, so every item, citation and
  // date renders from `file://` with no server. What cannot be baked is
  // whether the cited files have moved since verification: that comes from
  // `git log`, and core/churn.lua established that git data in a
  // byte-compared artifact leaves the map with no fixed point.
  //
  // So the panel renders twice — immediately from the IR, then again with
  // the verdict once `/api/checklist` answers. A reader on a static page
  // gets a complete ledger and a one-line note saying what is missing and
  // how to get it, rather than a blank panel.

  // Verdict by "<file>:<line>", or null before the fetch resolves / when
  // there is no server to ask.
  var checklistStatus = null, checklistFailed = false;
  var checklistTried = false;

  function checklistStateLabel(st){
    if(!st) return { cls: "cl-unknown", text: "—" };
    if(st.state === "stale"){
      return { cls: "cl-stale", text: t("page.checklist.state.stale", { count: st.commits }) };
    }
    if(st.state === "unverified") return { cls: "cl-unverified", text: t("page.checklist.state.unverified") };
    if(st.state === "uncited") return { cls: "cl-uncited", text: t("page.checklist.state.uncited") };
    return { cls: "cl-current", text: t("page.checklist.state.current") };
  }

  function renderChecklistBody(){
    var led = IR.checklist;
    if(!led){
      return '<p class="ntext none">' + rich(t("page.checklist.none")) + '</p>';
    }

    var out = [];
    var note;
    if(checklistStatus){
      var c = checklistStatus.counts || {};
      note = '<p class="ntext">' + esc(t("page.checklist.counts", { stale: c.stale || 0, unverified: c.unverified || 0,
        current: c.current || 0, uncited: c.uncited || 0, items: t("page.checklist.n.items", { count: led.total }) })) + '</p>';
    } else if(!historyAvailable() || checklistFailed){
      // `checklistFailed` covers the published copy: the protocol says
      // fetching is possible, the enrichment still cannot be answered, and
      // without this the note sat on "Reading history…" forever. The wording
      // below is already right for both — the verdict needs git *and* a local
      // server, neither of which a static host has.
      note = '<p class="ntext">' + esc(t("page.checklist.done", { done: led.done, total: led.total, cited: led.cited })) +
        ' ' + rich(t("page.checklist.no-git")) + '</p>';
    } else {
      note = '<p class="ntext">' + esc(t("page.checklist.done", { done: led.done, total: led.total, cited: led.cited })) +
        ' ' + esc(t("page.checklist.reading")) + '</p>';
    }
    out.push(note);

    (led.files || []).forEach(function(f){
      (f.sections || []).forEach(function(sec){
        if(!sec.items || sec.items.length === 0) return;
        var heading = sec.name || f.name;
        out.push('<h3 class="cl-h">' + esc(heading) +
          ' <span class="cl-src">' + esc(f.path) + '</span></h3>');
        out.push('<ul class="cl-list">');
        sec.items.forEach(function(it){
          var st = checklistStatus && checklistStatus.status
            ? checklistStatus.status[it.file + ":" + it.line] : null;
          var lab = checklistStateLabel(st);
          var bits = [];
          bits.push('<li class="cl-item ' + (it.done ? "cl-done" : "cl-open") + '">');
          bits.push('<span class="cl-box">' + (it.done ? "✓" : " ") + '</span>');
          bits.push('<span class="cl-text">' + esc(it.text) + '</span>');
          if(it.ref){
            bits.push('<span class="cl-ref">' + esc(it.ref) +
              (it.ref_line ? ":" + it.ref_line : "") + '</span>');
          }
          if(it.verified) bits.push('<span class="cl-date">' + esc(t("page.checklist.verified", { date: fmtDay(it.verified) })) + '</span>');
          if(st) bits.push('<span class="cl-state ' + lab.cls + '">' + esc(lab.text) + '</span>');
          (it.meta || []).forEach(function(m){
            bits.push('<span class="cl-meta"><b>@' + esc(m.key) + '</b> ' + esc(m.value) + '</span>');
          });
          bits.push('</li>');
          out.push(bits.join(""));
        });
        out.push('</ul>');
      });
    });

    return out.join("");
  }

  // ---------------------------------------------------------------------
  // Analysis -> Startup: the flamegraph, already in this document.
  //
  // Nothing is built or fetched here. `core/startup_graph.lua` read the SVG
  // `:RATelemetry flamegraph` wrote, refused it unless it was the shape a
  // flamegraph has, and the document carries it inside
  // `<template id="startup-graph">`. This clones that node into the panel.
  //
  // **A node, not a string, and that is the reason this is not a case in
  // `renderAnalysis`.** Everything there returns HTML that reaches `#anbody`
  // through `setMarkup`, which would parse this content a second time —
  // once by the HTML parser at load, once by the assignment. Cloning a
  // `<template>`'s content parses it exactly once, at load, from bytes Lua
  // wrote after checking them. It also means a `<script>` could not run even
  // if one got this far, which is worth keeping as a second line behind
  // `startup_graph.is_safe` rather than instead of it.
  // ---------------------------------------------------------------------
  function drawAnalysisStartup(){
    var host = document.getElementById("anbody");
    var tpl = document.getElementById("startup-graph");

    if(!tpl){
      setMarkup(host, '<p class="ntext none">' + rich(t("page.startup.none")) + '</p>');
      return;
    }

    setMarkup(host, '<p class="nsub">' + rich(t(tpl.dataset.measured ? "page.startup.sub.measured" : "page.startup.sub",
      { measured: tpl.dataset.measured })) + '</p>');

    var frame = document.createElement("div");
    frame.className = "startup-graph";
    frame.appendChild(document.importNode(tpl.content, true));
    host.appendChild(frame);
  }

  function drawAnalysisChecklist(){
    var host = document.getElementById("anbody");
    setMarkup(host, renderChecklistBody());

    // One fetch per page load, not per panel open: the answer only changes
    // when someone commits, and re-asking on every tab switch would spawn a
    // whole-history `git log` each time.
    if(!IR.checklist || checklistTried || !historyAvailable()) return;
    checklistTried = true;

    fetch("/api/checklist").then(function(r){ return r.json(); }).then(function(d){
      if(d && d.available) checklistStatus = d;
      if(state.tab === "analysis" && state.atool === "checklist"){
        setMarkup(document.getElementById("anbody"), renderChecklistBody());
      }
    }).catch(function(){
      // Still silent — the panel above is already complete and correct
      // without a verdict, and a scary error over a missing enrichment would
      // overstate what went wrong. But the note has to stop claiming it is
      // still reading, which is what this flag is for.
      checklistFailed = true;
      if(state.tab === "analysis" && state.atool === "checklist"){
        setMarkup(document.getElementById("anbody"), renderChecklistBody());
      }
    });
  }

  function drawAnalysisLoaded(){
    var host = document.getElementById("anbody");
    if(!historyAvailable()){
      setMarkup(host, '<p class="hmsg">' + paragraphs(t("page.loaded.file")) + '</p>');
      return;
    }

    // Two separate fetches can run below — the snapshot list (once per page
    // load) and, once a snapshot is picked, that snapshot's own data (every
    // time the picker changes) — and either one left in flight with nothing
    // shown was the same bug from two different code paths. The list-fetch
    // case: switching tabs to Loaded left whatever panel was on screen
    // before sitting there unchanged, so the toolbar said "Loaded" while
    // the body still showed a different panel's table. The snapshot-fetch
    // case, found the same way right after: picking a snapshot from the
    // dropdown left the *previous* "choose a snapshot" message on screen
    // for the length of the request, which reads as "nothing happened" and
    // not as "loading". Telemetry never had either problem — it shows its
    // own loading message unconditionally because it re-fetches live data on
    // every draw; here the same message needs a wider gate than "not yet
    // fetched" because a *second*, later fetch is just as real as the first.
    // Left un-gated only for the true no-op case: an already-loaded list
    // with no snapshot picked resolves with nothing to wait for.
    if(!loadedSnapLoaded || state.lsnap) setMarkup(host, '<p class="hmsg">' + esc(t("page.loaded.loading")) + '</p>');

    var snapListPromise = loadedSnapLoaded
      ? Promise.resolve(loadedSnapList)
      : fetch("/api/loaded/snapshots").then(function(r){ return r.json(); }).then(function(d){
          loadedSnapLoaded = true;
          loadedSnapList = (d && d.snapshots) || [];
          return loadedSnapList;
        });
    // No `.catch` swallowing the failure into an empty list, deliberately.
    // A server that simply has no snapshots answers `{"snapshots":[]}` with
    // a 200, so this promise only rejects when the request genuinely failed
    // — and turning that into "No snapshots saved yet" states something
    // about the *data* when the truth is about the *server*. On a published
    // copy of the map that reading is plainly wrong, which is how it was
    // found. Letting it reject hands it to the outer catch, which explains
    // the real situation; `loadedSnapLoaded` staying false also means the
    // next draw retries rather than caching a failure forever.

    snapListPromise.then(function(list){
      if(!state.lsnap){
        renderAnalysisLoadedBody(null, list);
        return;
      }
      return loadedFetch(state.lsnap).then(function(d){
        renderAnalysisLoadedBody(d, list);
      });
    }).catch(function(e){
      explainFetchFailure(e, "loaded").then(function(msg){ setMarkup(host, msg); });
    });
  }

  function loadedPickerHTML(list){
    var items = [{ v: "", l: t(list.length === 0 ? "page.loaded.no-snapshots" : "page.loaded.choose") }]
      .concat(list.map(function(s){
        return { v: s.name, l: s.name + " (" + fmtMoment(s.saved_at) + ")" };
      }));
    return '<div class="telpicker"><label>' + esc(t("page.telemetry.snapshot")) + ' <select id="loadedsnap">' +
      telOptionsHTML(items, state.lsnap || "") + '</select></label></div>';
  }

  function loadedWirePicker(){
    var sel = document.getElementById("loadedsnap");
    if(sel) sel.addEventListener("change", function(){
      navigate({ tab: "analysis", atool: "loaded", lsnap: sel.value || null });
    });
  }

  function loadedUnavailableMessage(d){
    // `reason` is the host's word for what is missing, compared, never shown.
    var reason = (d && d.reason) || "unknown";
    if(reason === "no map generated yet") return rich(t("page.runtime.no-map"));
    if(reason === "no single root module prefix for this tree") return esc(t("page.loaded.no-prefix"));
    if(reason === "snapshot not found"){
      return rich(t("page.runtime.snapshot-missing", { snapshot: (d && d.snapshot) || "" }));
    }
    return rich(t("page.loaded.no-data", { prefix: (d && d.prefix) || "", command: (d && d.prefix) || "<prefix>" }));
  }

  function renderAnalysisLoadedBody(d, list){
    var host = document.getElementById("anbody");
    var parts = [loadedPickerHTML(list || [])];

    if(!state.lsnap){
      parts.push('<p class="ntext none">' + esc(t("page.loaded.choose-above")) + '</p>');
      setMarkup(host, parts.join(""));
      loadedWirePicker();
      return;
    }
    if(!d || !d.available){
      parts.push('<p class="ntext none">' + loadedUnavailableMessage(d) + '</p>');
      setMarkup(host, parts.join(""));
      loadedWirePicker();
      return;
    }

    var totalRows = (d.rows || []).length;
    var rows = anFilter((d.rows || []).map(function(r){
      var key = r.id + "#" + r.name;
      return {
        id: r.id, kind: r.kind, name: r.name, declared_name: r.declared_name,
        line: r.line, haystack: key, sortkey: key
      };
    }));

    var capturedAt = d.captured_at ? fmtMoment(d.captured_at) : t("page.loaded.unknown-time");
    if(totalRows === 0){
      parts.push('<p class="ntext none">' + rich(t("page.loaded.agrees", { snapshot: d.snapshot, captured: capturedAt,
        prefix: d.prefix })) + '</p>');
      setMarkup(host, parts.join(""));
      loadedWirePicker();
      return;
    }

    var cols = [
      { label: t("page.an.col.module"), key: "id", get: function(r){ return r.id; }, initial: "asc" },
      { label: t("page.loaded.col.name"), key: "name", get: function(r){ return r.name; }, initial: "asc" },
      { label: t("page.loaded.col.discrepancy"), key: "kind", get: function(r){ return r.kind; }, initial: "asc" }
    ];
    anSort(rows, cols, function(a, b){
      if(a.id !== b.id) return a.id < b.id ? -1 : 1;
      return a.name < b.name ? -1 : 1;
    });

    parts.push('<p class="nsub">' + rich(t("page.loaded.sub", { count: rows.length, snapshot: d.snapshot,
      captured: capturedAt, prefix: d.prefix })) + anFilterNote(rows.length, totalRows) + '</p>');
    if(rows.length === 0){
      parts.push('<p class="ntext none">' + esc(t("page.an.nomatch.function")) + '</p>');
      setMarkup(host, parts.join(""));
      loadedWirePicker();
      return;
    }
    parts.push('<table class="antable">' + anHead(cols) + '<tbody>');
    rows.forEach(function(r){
      var label = esc(t(r.kind === "declared_only" ? "page.loaded.declared-only" : "page.loaded.loaded-only"));
      parts.push('<tr class="anrow" data-node="' + esc(r.id) + '">' +
        '<td><code>' + esc(r.id) + '</code></td>' +
        '<td><code>' + esc(r.name) + '</code></td>' +
        '<td class="' + (r.kind === "declared_only" ? "teldown" : "telup") + '">' + label + '</td>' +
        '</tr>');
    });
    parts.push("</tbody></table>");
    setMarkup(host, parts.join(""));
    host.querySelectorAll(".anrow").forEach(function(tr){
      tr.addEventListener("click", function(){
        navigate({ tab: "tree", id: tr.dataset.node });
      });
    });
    loadedWirePicker();
  }

]]
