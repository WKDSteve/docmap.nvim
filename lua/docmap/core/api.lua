---@module 'docmap.core.api'
--- The answers behind the generated page's `/api/*` routes, as plain Lua
--- tables — no sockets, no HTTP, no editor.
---
--- ## Why this is separate from `editor/serve.lua`
---
--- Because there is now more than one host. `editor/serve.lua` answers these
--- routes from inside Neovim; `docmap-desktop` answers them from a Rust HTTP
--- server that shells out to the standalone binary. Those are two transports
--- for one set of answers, and the join logic (`telemetry_join`,
--- `loaded_diff`) must exist exactly once or the two hosts will drift into
--- disagreeing about the same project — the expensive failure, since both
--- would look like they were working.
---
--- So: the *answers* live here, in `core/`, reachable from the standalone
--- build. The *transport* stays with each host. `editor/serve.lua` keeps its
--- socket, its security checks and its response encoding; it just stopped
--- computing the bodies itself.
---
--- ## The shape every route returns
---
--- A table, always, never `nil` and never an error for "there is nothing to
--- show". Absence answers `{ available = false, reason = "..." }` — the
--- posture `telemetry_join.lua` insists on everywhere else and the reason the
--- panels can stay visible instead of being hidden when a project has no
--- data. A panel that says *why* it is empty beats one that is silently
--- blank, and beats one that is missing entirely.

local M = {}

---@param opts table A resolved `Docmap.Opts`.
---@return Docmap.IR|nil ir
---@return string|nil err Set only when an artifact exists but is not readable — never for a project that has none yet.
local function current_ir(opts)
  return require("docmap.core.artifact").load(opts)
end

---A commit-ish the caller supplied, or nil if it is not one.
---
---Whitelist, deliberately not an escape or a quoting helper: the value is
---about to become an argument to a subprocess, and the only safe answer to
---"is this a sha" is a shape check that rejects everything else — including
---the `--upload-pack=…`-style arguments that make argument injection into git
---interesting in the first place. Even `HEAD` is refused: it is a perfectly
---good revision but not what this route accepts, and a whitelist that starts
---making exceptions stops being one.
---
---Moved here from `editor/serve.lua` unchanged: it is this module's
---security property now, not that transport's — every caller that turns a
---request into a sha (this file's own `M.answer`, and `docmap-desktop`'s
---`server.rs` before it ever reaches the standalone binary) goes through it.
---Exported for the same reason it always was: a security property that
---cannot be tested without exercising it does not get tested.
---@param s string
---@return string|nil
function M.safe_sha(s)
  return (type(s) == "string" and s:match("^%x%x%x%x%x%x%x+$") and #s <= 40) and s or nil
end

---Read a committed artifact and rehydrate it into an IR, via the host's own
---`git` function.
---
---Absence is a normal outcome, not an error: a revision older than the map
---itself simply has none, and `history.analyze` accepts `nil` for exactly
---that reason.
---@param opts table
---@param rev string Already validated.
---@return Docmap.IR|nil
local function ir_at(opts, rev)
  local spec = require("docmap.core.history").map_spec(rev, opts.out_dir)
  local out = opts.git(opts, { "show", spec, "--" })
  if not out or out == "" then
    return nil
  end
  local ir = require("docmap.core.artifact").decode(out)
  return ir
end

---Percent-decode one query-string value.
---
---**`+` first, `%XX` second.** `%2B` is the encoding of a literal `+`, so
---percent-decoding first produces a `+` that the plus-expansion then
---corrupts into a space — a name containing a real `+` comes back wrong and
---the snapshot silently "does not exist". Expanding `+` first is the
---standard `application/x-www-form-urlencoded` order and leaves the decoded
---`+` untouched, because nothing looks at it again.
---
---This is the order `editor/serve.lua` documented and, until this moved
---here and got a test, did not implement — it decoded `%XX` first. Found by
---`TESTS/api_spec.lua`, not by reading it; the comment above the old code
---described the correct property convincingly enough to survive several
---readings.
---@param raw string|nil
---@return string|nil
function M.decode_param(raw)
  if type(raw) ~= "string" or raw == "" then
    return nil
  end
  return (
    raw:gsub("%+", " "):gsub("%%(%x%x)", function(h)
      return string.char(tonumber(h, 16))
    end)
  )
end

---What both telemetry routes read: the map on disk and the stored counts.
---@param opts table
---@param snapshot string|nil Already decoded.
---@return { namespace: string, ir: Docmap.IR, data: RA.Telemetry.Data }|nil input
---@return table|nil unavailable The route's answer when there is nothing to join.
local function telemetry_input(opts, snapshot)
  local telemetry_join = require("docmap.core.telemetry_join")

  local namespace = telemetry_join.namespace(opts)
  if not namespace then
    return nil, { available = false, reason = "no namespace" }
  end

  local ir, ir_err = current_ir(opts)
  if not ir then
    return nil,
      { available = false, namespace = namespace, reason = ir_err or "no map generated yet" }
  end

  -- "not installed" and "does not load" are not "no store": a host shows them differently, and the second is
  -- the one that hid a missing `bit` in the standalone engine behind "no data" (2026-11-23)
  local state, load_err = telemetry_join.availability()
  if state ~= "ok" then
    local i18n = require("docmap.core.i18n")
    return nil,
      {
        available = false,
        namespace = namespace,
        reason_code = state == "missing" and "runtime-analysis-not-found"
          or "runtime-analysis-load-failed",
        reason = state == "missing" and i18n.t("cli.api.telemetry.not-found")
          or i18n.t("cli.api.telemetry.load-failed", { error = load_err }),
      }
  end

  local data
  if snapshot and snapshot ~= "" then
    local telemetry = require("docmap.core.soft_require").probe("runtime-analysis.telemetry")
    if not telemetry then
      return nil, { available = false, namespace = namespace, reason = "no data" }
    end
    local ok_load, snap = pcall(telemetry.load_snapshot, namespace, snapshot)
    data = ok_load and snap or nil
    if not data then
      return nil,
        {
          available = false,
          namespace = namespace,
          snapshot = snapshot,
          reason = "snapshot not found",
        }
    end
  else
    data = telemetry_join.load(namespace)
    if not data then
      return nil, { available = false, namespace = namespace, reason = "no data" }
    end
  end

  return { namespace = namespace, ir = ir, data = data }, nil
end

---`/api/telemetry` — the `runtime-analysis.telemetry` join for the
---Analysis → Telemetry panel.
---
---No `snapshot`: the live/latest aggregate. With one: that exact named
---capture instead. Nothing here touches git — telemetry is not a revision,
---it is "whatever this namespace's counts are right now", read straight off
---disk on every call, which is why no live Neovim instance is required and
---why this can answer from the standalone build at all.
---
---`rows` has one row per telemetry key, `functions` one per function: keys that
---mean the same function are added up there. A reader that looks a function up
---by its `ir_key` wants `functions`; in `rows` it would find any one of them.
---@param opts table
---@param snapshot string|nil Already decoded.
---@return table
function M.telemetry(opts, snapshot)
  local input, unavailable = telemetry_input(opts, snapshot)
  if not input then
    return unavailable --[[@as table]]
  end
  local join = require("docmap.core.telemetry_join")
  return {
    available = true,
    namespace = input.namespace,
    snapshot = snapshot,
    rows = join.rows(input.ir, input.data),
    functions = join.by_function(input.ir, input.data),
  }
end

---`/api/telemetry/keys` — which function each telemetry key means: file, line
---and name (`telemetry_join.resolve`). For a caller that holds telemetry keys
---and wants places in the source.
---
---Every stored key is in exactly one of `resolved`, `unresolved` (with a
---`reason`) and `ambiguous` (with its `candidates`); `counts` holds the length
---of each. A caller that shows `resolved` alone should show the other two
---counts beside it: they are calls that happened and are not in that list.
---
---**The lines come from the map on disk, `map`, not from the source files.**
---They are as old as the last `:DocMap` run; no file is opened to check them.
---Regenerate the map, or look the function up by its name, where the exact line
---matters.
---@param opts table Needs `root` and a namespace (`telemetry_namespace` or `title`), optionally `out_dir`.
---@param snapshot string|nil A named telemetry snapshot, already decoded; the latest counts without one.
---@return table
function M.telemetry_keys(opts, snapshot)
  local input, unavailable = telemetry_input(opts, snapshot)
  if not input then
    return unavailable --[[@as table]]
  end
  local found = require("docmap.core.telemetry_join").resolve(input.ir, input.data)
  return {
    available = true,
    namespace = input.namespace,
    snapshot = snapshot,
    map = (opts.out_dir or "docs/map") .. "/module_map.json",
    counts = {
      resolved = #found.resolved,
      unresolved = #found.unresolved,
      ambiguous = #found.ambiguous,
    },
    resolved = found.resolved,
    unresolved = found.unresolved,
    ambiguous = found.ambiguous,
  }
end

---`/api/telemetry/snapshots` — every named snapshot for this project's
---telemetry namespace, newest first. What the panel's picker populates from.
---@param opts table
---@return table
function M.telemetry_snapshots(opts)
  local telemetry_join = require("docmap.core.telemetry_join")

  local namespace = telemetry_join.namespace(opts)
  if not namespace then
    return { available = false, reason = "no namespace" }
  end

  local telemetry = require("docmap.core.soft_require").probe("runtime-analysis.telemetry")
  if not telemetry then
    return { available = false, namespace = namespace, snapshots = {} }
  end

  local ok_list, list = pcall(telemetry.list_snapshots, namespace)
  return { available = true, namespace = namespace, snapshots = (ok_list and list) or {} }
end

---`/api/loaded` — the `runtime-analysis.loaded` persisted-snapshot join for
---the Analysis → Loaded panel.
---
---Unlike telemetry, `snapshot` is **required**: there is no "live aggregate"
---reading here. The live path is `loaded_diff.rows(ir)`, which needs the
---running process's own `package.loaded` and is what `:DocBrowse loaded`
---reads directly. This route exists for the *cold* case a live browse mode
---structurally cannot serve.
---@param opts table
---@param snapshot string|nil Already decoded.
---@return table
function M.loaded(opts, snapshot)
  local loaded_diff = require("docmap.core.loaded_diff")

  local ir, ir_err = current_ir(opts)
  if not ir then
    return { available = false, reason = ir_err or "no map generated yet" }
  end

  local prefix = loaded_diff.prefix(opts)
  if not prefix then
    return { available = false, reason = "no single root module prefix for this tree" }
  end

  if not snapshot or snapshot == "" then
    return { available = false, prefix = prefix, reason = "no snapshot named" }
  end

  local loaded_mod = require("docmap.core.soft_require").probe("runtime-analysis.loaded")
  if not loaded_mod then
    return { available = false, prefix = prefix, reason = "no data" }
  end

  local ok_load, snap = pcall(loaded_mod.load_snapshot, prefix, snapshot)
  if not ok_load or not snap then
    return {
      available = false,
      prefix = prefix,
      snapshot = snapshot,
      reason = "snapshot not found",
    }
  end

  return {
    available = true,
    prefix = prefix,
    snapshot = snapshot,
    captured_at = snap.captured_at,
    rows = loaded_diff.rows_from_snapshot(ir, snap),
  }
end

---`/api/loaded/snapshots` — every named `runtime-analysis.loaded` snapshot
---for this project's root prefix, newest first.
---@param opts table
---@return table
function M.loaded_snapshots(opts)
  local loaded_diff = require("docmap.core.loaded_diff")

  local prefix = loaded_diff.prefix(opts)
  if not prefix then
    return { available = false, reason = "no single root module prefix for this tree" }
  end

  local loaded_mod = require("docmap.core.soft_require").probe("runtime-analysis.loaded")
  if not loaded_mod then
    return { available = false, prefix = prefix, snapshots = {} }
  end

  local ok_list, list = pcall(loaded_mod.list_snapshots, prefix)
  return { available = true, prefix = prefix, snapshots = (ok_list and list) or {} }
end

---`/api/traffic` -- what `:RA send` recorded for this project, one row per
---endpoint, for the Analysis -> Endpoints panel.
---
---On demand and never in the committed map, for the reason telemetry is not
---in it: the numbers change with use. Metadata only: how often an endpoint
---was sent, how it answered, median and maximum duration, the size and the
---shape (a one-line summary, no values) of the last answer; never a body,
---header or credential. The rows are what was *recorded*, not all traffic
---(`runtime-analysis.traffic`'s own header says the same), and the history
---is read for `opts.root`, not for whatever the process's cwd is.
---@param opts table
---@return table
function M.traffic(opts)
  local soft = require("docmap.core.soft_require")
  local history, history_state, history_err = soft.probe_detail("runtime-analysis.history")
  local traffic, traffic_state, traffic_err = soft.probe_detail("runtime-analysis.traffic")
  if not (history and traffic) then
    -- As in `M.telemetry`: "not found" and "does not load" are not "nothing recorded". A standalone engine built
    -- without these two modules said "no data" here, with the plugin on the machine and sends recorded. The text
    -- "no data" stays for "not found": docmap-desktop reads it.
    local load_err = history_state == "error" and history_err
      or traffic_state == "error" and traffic_err
    if load_err then
      return {
        available = false,
        reason_code = "runtime-analysis-load-failed",
        reason = require("docmap.core.i18n").t(
          "cli.api.telemetry.load-failed",
          { error = load_err }
        ),
      }
    end
    return { available = false, reason_code = "runtime-analysis-not-found", reason = "no data" }
  end

  local ok_list, entries, err = pcall(history.list, { root = opts.root })
  if not ok_list then
    return { available = false, reason = "history unreadable" }
  end
  if err then
    return { available = false, reason = "history unreadable" }
  end

  local ok_rows, rows = pcall(traffic.summarize, entries)
  if not ok_rows or #rows == 0 then
    return { available = false, reason = "no recorded sends" }
  end

  local shape = soft.probe("runtime-analysis.shape")
  local out = {}
  for _, r in ipairs(rows) do
    out[#out + 1] = {
      method = r.method,
      endpoint = r.endpoint,
      sends = r.sends,
      ok = r.ok,
      errors = r.errors,
      failed = r.failed,
      median_ms = r.median_ms,
      max_ms = r.max_ms,
      last_status = r.last_status,
      last_bytes = r.last_bytes,
      shape = shape and r.last_shape and select(2, pcall(shape.summary, r.last_shape)) or nil,
    }
  end
  return { available = true, rows = out }
end

---The commit dates of every path of the project, for `core/checklist.lua`'s pure `status`: from the host's git.
---@param opts table
---@return table<string, string[]>|nil dates
---@return string|nil reason
local function commit_dates(opts)
  if not opts.git then
    return nil, "no git access configured"
  end
  local checklist = require("docmap.core.checklist")
  local out, err = opts.git(opts, checklist.history_args(opts.out_dir))
  if not out then
    return nil, err or "git log failed"
  end
  return checklist.parse_history(out), nil
end

---`/api/checklist` — the staleness verdict for the Analysis → Checklist
---panel.
---
---The panel's *content* is baked into the page, unlike Telemetry's: a
---ledger is parsed Markdown and `ir.checklist` carries it. What cannot be
---baked is exactly this — whether the cited files have moved since the
---items were verified — because it comes from `git log`, and
---`core/churn.lua` already established that git data in a byte-compared
---artifact leaves the map with no fixed point.
---@param opts table Needs `opts.git`, a `(opts, args) -> stdout|nil, err|nil` function the host supplies.
---@return table
function M.checklist(opts)
  local ir, ir_err = current_ir(opts)
  if not ir then
    return { available = false, reason = ir_err or "no map generated yet" }
  end

  local ledger = ir.checklist
  if not ledger then
    return { available = false, reason = "this repository has no checklist" }
  end

  local dates, err = commit_dates(opts)
  if not dates then
    return { available = false, reason = err }
  end

  local statuses = require("docmap.core.checklist").status(ledger, dates)

  -- Keyed by `file:line`, not sent as an array: the page already holds
  -- every item from the baked ledger and only needs the verdict to attach
  -- to each one. Sending the items back would duplicate what the page has
  -- and make the two copies able to disagree.
  local by_key, counts = {}, { stale = 0, unverified = 0, uncited = 0, current = 0 }
  for _, status in ipairs(statuses) do
    by_key[("%s:%d"):format(status.item.file, status.item.line)] = {
      state = status.state,
      commits = status.commits,
      last_commit = status.last_commit,
    }
    counts[status.state] = (counts[status.state] or 0) + 1
  end

  return { available = true, counts = counts, status = by_key }
end

---`checklist/items` -- the items of the checklist as an agent run can be asked about them: each with its id
---(`core/checklist_agent.lua`), its state, and whether a request could carry it. `stale` is the selection a host
---offers: the ids of the items whose cited file has moved since a person verified them, for `rules/plan`.
---
---Unlike `/api/checklist` this reads the Markdown, not the map: `rules/plan` and `rules/accept` read it too, and an id
---listed here must be one they find. Nothing is sent, nothing is written.
---
---An item a person accepted a model's answer about carries it as `answer`: what it said, the day, who accepted it and
---the model. It never changes `state` or `verified`: a stale item under a model's answer is still a stale item.
---`answers_unreadable` is the reason when the verdicts file is there and cannot be used.
---@param opts table Needs `opts.git`.
---@return table
function M.checklist_items(opts)
  local root = (vim.fn.fnamemodify(opts.root or ".", ":p"):gsub("\\", "/"):gsub("/+$", ""))
  local checklist = require("docmap.core.checklist")
  local ledger = checklist.resolve(root, opts.checklist_dir)
  if not ledger then
    return { available = false, reason = "this repository has no checklist" }
  end
  local dates, err = commit_dates(opts)
  if not dates then
    return { available = false, reason = err }
  end

  local agent = require("docmap.core.checklist_agent")
  local one_path = require("docmap.core.rules_api").one_path
  local entry_of = {}
  for _, entry in ipairs(agent.items(ledger)) do
    entry_of[entry.item] = entry
  end
  local answers, unreadable = {}, nil
  local verdicts = require("docmap.core.soft_require").probe("rules.engine.verdicts")
  if verdicts and type(verdicts.load) == "function" then
    answers, unreadable = verdicts.load(root)
  end

  local items, stale = {}, {}
  local counts = { stale = 0, unverified = 0, uncited = 0, current = 0 }
  for _, status in ipairs(checklist.status(ledger, dates)) do
    local item, entry = status.item, entry_of[status.item]
    local rule, why = agent.rule(entry, one_path)
    local answer = answers[entry.id]
    items[#items + 1] = {
      id = entry.id,
      file = item.file,
      line = item.line,
      section = entry.section,
      text = item.text,
      ref = item.ref,
      ref_line = item.ref_line,
      verified = item.verified,
      state = status.state,
      commits = status.commits,
      last_commit = status.last_commit,
      askable = rule ~= nil,
      reason = why,
      answer = answer and {
        verdict = answer.verdict,
        date = answer.date,
        by = answer.by,
        model = answer.from_proposal and answer.from_proposal.model or nil,
      } or nil,
    }
    counts[status.state] = counts[status.state] + 1
    if status.state == "stale" and rule then
      stale[#stale + 1] = entry.id
    end
  end
  return {
    available = true,
    source = ledger.source,
    items = items,
    stale = stale,
    counts = counts,
    answers_unreadable = unreadable,
  }
end

---`/api/commits`, `param` an optional commit count — the list the History
---tab opens with.
---@param opts table Needs `opts.git`.
---@param param string|nil Decimal count, default 50, clamped to [1, 500].
---@return table
function M.commits(opts, param)
  if not opts.git then
    return { available = false, reason = "no git access configured" }
  end
  -- Digits only: `tonumber` also reads `0x10`, `1.5` and, in LuaJIT, `nan`, which no bound catches.
  local n = tonumber(tostring(param or ""):match("^%d+$")) or 50
  n = math.max(1, math.min(n, 500))

  -- Unit/record separators rather than a printable delimiter: a commit
  -- subject can contain anything, including whatever character looked safe.
  local fmt = "%H\31%h\31%an\31%ad\31%s\30"
  local out, err = opts.git(opts, { "log", "-n", tostring(n), "--date=short", "--format=" .. fmt })
  if not out then
    return { available = false, reason = err or "git log failed" }
  end

  local commits = {}
  for record in out:gmatch("([^\30]+)") do
    local rec = vim.trim(record)
    if rec ~= "" then
      local f = vim.split(rec, "\31", { plain = true })
      if #f >= 5 then
        commits[#commits + 1] =
          { sha = f[1], short = f[2], author = f[3], date = f[4], subject = f[5] }
      end
    end
  end

  return { available = true, commits = commits }
end

---`/api/commit/<sha>` — the analysis for one commit, plus its diff text.
---@param opts table Needs `opts.git`.
---@param sha string Already validated by the caller (`M.safe_sha`).
---@return table
function M.commit(opts, sha)
  if not opts.git then
    return { available = false, reason = "no git access configured" }
  end
  local out_dir = opts.out_dir or "docs/map"

  local meta, meta_err = opts.git(opts, {
    "show",
    "-s",
    "--date=short",
    "--format=%H\31%h\31%an\31%ad\31%s\31%b",
    sha,
    "--",
  })
  if not meta then
    return { available = false, reason = meta_err or "no such commit" }
  end
  local mf = vim.split(vim.trim(meta), "\31", { plain = true })

  -- `git show` rather than `git diff <sha>^ <sha>`: it produces the same
  -- diff and additionally handles the root commit, which has no parent to
  -- name. The out_dir exclusion is not cosmetic — measured in
  -- `editor/serve.lua`'s own history, one commit's full diff was 4.8 MB of
  -- which all but ~16 KB was the regenerated map.
  local history = require("docmap.core.history")
  local diff_text, diff_err = opts.git(
    opts,
    history.patch_args("show", { "--format=", sha, "--", ".", (":(exclude)%s"):format(out_dir) })
  )
  if not diff_text then
    return { available = false, reason = diff_err or "git show failed" }
  end

  local ir_after = ir_at(opts, sha)
  -- A root commit has no parent; `git show` above already handled that,
  -- and here the absent parent IR is simply nil, which `analyze` accepts.
  local ir_before = ir_at(opts, sha .. "^")

  local impact = history.analyze(diff_text, ir_after, ir_before)

  -- Module display names are resolved here rather than in the browser: the
  -- page has the *current* IR embedded, and a commit can name nodes that
  -- no longer exist, so only this side can label them correctly.
  local names = {}
  local function name_of(id)
    if names[id] then
      return names[id]
    end
    local n = ir_after and ir_after.nodes[id]
    names[id] = (n and (n.module or n.path)) or id
    return names[id]
  end
  for _, t in ipairs(impact.touched) do
    name_of(t.node)
    for _, c in ipairs(impact.callers[t.node .. "#" .. t.fn] or {}) do
      name_of(c.node)
    end
  end
  for _, id in ipairs(impact.calling_modules) do
    name_of(id)
  end
  for _, id in ipairs(impact.impacted_modules) do
    name_of(id)
  end

  return {
    available = true,
    commit = {
      sha = mf[1] or sha,
      short = mf[2] or sha:sub(1, 7),
      author = mf[3] or "",
      date = mf[4] or "",
      subject = mf[5] or "",
      body = vim.trim(mf[6] or ""),
    },
    impact = impact,
    names = names,
    diff = diff_text,
    -- Said explicitly rather than inferred from an empty list: "the map
    -- did not exist yet at this revision" and "this commit touched no
    -- function" are different answers and the UI must not merge them.
    has_map = ir_after ~= nil,
  }
end

---`/api/shape/<a>` and `/api/shape/<a>/<b>` — what changed about the shape
---of the tree between two committed maps, for the page to mark in the
---Hierarchy tab. `a` is the older side. Without `b` the newer side is the map
---on disk, which is the one the page is showing.
---
---Two path segments rather than git's own `a..b`: a transport is right to
---refuse a path with `..` in it, and `editor/serve.lua`'s does.
---
---The comparison is `core/diff.lua`'s (`shape` for the graph, `compare` and
---`render` for the same change as text), so the page and `:DocMap diff`
---cannot come to different answers about one pair of maps.
---@param opts table Needs `opts.git`.
---@param a string Already validated (`M.safe_sha`).
---@param b string|nil Already validated; nil for the map on disk.
---@return table
function M.shape(opts, a, b)
  if not opts.git then
    return { available = false, reason = "no git access configured" }
  end
  local function missing(sha)
    return {
      available = false,
      reason = ("no map is committed at %s (the revision does not exist, or it is older than the map)"):format(
        sha:sub(1, 8)
      ),
    }
  end
  local before = ir_at(opts, a)
  if not before then
    return missing(a)
  end
  local after
  if b then
    after = ir_at(opts, b)
    if not after then
      return missing(b)
    end
  else
    local err
    after, err = current_ir(opts)
    if not after then
      return { available = false, reason = err or "this project has no map on disk yet" }
    end
  end

  local diff = require("docmap.core.diff")
  -- One `compare` for both forms of the answer: it walks the blast radius of every node of both maps.
  local compared = diff.compare(before, after)
  local shape = diff.shape(before, after, compared)
  local label = b and (a:sub(1, 8) .. ".." .. b:sub(1, 8)) or a:sub(1, 8)
  return {
    available = true,
    before = { sha = a, schema = shape.schema.before },
    after = { sha = b, current = b == nil, schema = shape.schema.after },
    deps_comparable = shape.deps_comparable,
    reasons = shape.reasons,
    nodes_added = shape.nodes_added,
    nodes_removed = shape.nodes_removed,
    deps_added = shape.deps_added,
    deps_removed = shape.deps_removed,
    cycles_added = shape.cycles_added,
    cycles_removed = shape.cycles_removed,
    -- The same change the way `:DocMap diff` prints it, functions and blast
    -- radius included: the graph can mark nodes and edges and nothing else.
    text = diff.render(compared, before, after, label),
  }
end

---Every fixed-name route this module answers, by the path segment that
---names it. `commit/<sha>` is not in here — see `M.answer` — because its
---name is parametrised by the sha itself, not fixed.
---
---Exported as data rather than left implicit in a dispatch chain so both
---hosts enumerate the same set — the standalone CLI validates `--api=<name>`
---against it, and a name added here reaches every host without either one
---having to be told separately.
---@type table<string, fun(opts: table, param: string|nil): table>
M.routes = {
  telemetry = M.telemetry,
  ["telemetry/keys"] = M.telemetry_keys,
  ["telemetry/snapshots"] = M.telemetry_snapshots,
  loaded = M.loaded,
  ["loaded/snapshots"] = M.loaded_snapshots,
  checklist = M.checklist,
  -- the checklist as an agent selection: ids for `rules/plan`, `rules/validate` and `rules/accept`
  ["checklist/items"] = M.checklist_items,
  traffic = M.traffic,
  commits = M.commits,
  -- `rules.nvim`'s engine for the Rules tab (`core/rules_api.lua`): the catalog of the configured rulesets, and the
  -- mechanical run of a selection (`param`, see `rules_api.parse_selection`).
  ["rules/catalog"] = function(opts)
    return require("docmap.core.rules_api").catalog(opts)
  end,
  ["rules/run"] = function(opts, param)
    return require("docmap.core.rules_api").run(opts, param)
  end,
  -- what a person decided: the verdicts and waivers of the project, read by `rules.nvim`'s readers (no writing)
  ["rules/judged"] = function(opts)
    return require("docmap.core.rules_api").judged(opts)
  end,
  -- the agent half (`rules.engine.agent.*`): what a run would send (`param` the selection), and the check of one
  -- model answer about one rule (`param` the rule id, the answer in `opts.rules_answer[_file]`). Neither sends.
  ["rules/plan"] = function(opts, param)
    return require("docmap.core.rules_api").plan(opts, param)
  end,
  ["rules/validate"] = function(opts, param)
    return require("docmap.core.rules_api").validate(opts, param)
  end,
  -- one file of the project as a request would carry it, or why it may not go into one (`param` the relative path):
  -- what a host's conversation about a rule attaches. Listed in `M.NOT_SERVED`: it reads any file a request may.
  ["rules/attach"] = function(opts, param)
    return require("docmap.core.rules_api").attach(opts, param)
  end,
  -- which specs require each module and their last state, from a `testing-export/1` repository document the host
  -- names (`opts.spec_export_file`, the standalone flag `--spec-state-file=`; never a key of `.docmap.json`, never
  -- the route's parameter). Read-only, runs nothing (`docmap.testing.export_state`).
  ["testing/state"] = function(opts)
    return require("docmap.testing").export_state({
      root = opts.root,
      export_file = opts.spec_export_file,
      out_dir = opts.out_dir,
      tests_dir = opts.tests_dir,
      spec_roots = opts.spec_roots,
    })
  end,
  -- The two routes that write into the project (`docs/hosting.md`, "rules/accept and rules/waive"): a verdict
  -- accepted from one proposal (`rules.engine.verdicts.accept`) and a waiver (`rules.ops`, `:Rules waive`'s code).
  -- `param` the rule id. Listed in `M.WRITES` as well: a host that serves routes to a page must not offer them.
  ["rules/accept"] = function(opts, param)
    return require("docmap.core.rules_api").accept(opts, param)
  end,
  ["rules/waive"] = function(opts, param)
    return require("docmap.core.rules_api").waive(opts, param)
  end,
}

---The source files of a map: the file of every node and its `@types/` members. What `M.blame` may hand to git.
---@param ir Docmap.IR
---@return table<string, true>
local function source_files(ir)
  local set = {}
  for _, node in pairs(ir.nodes or {}) do
    if type(node.source) == "string" and node.source ~= "" then
      set[node.source] = true
    end
    for _, t in ipairs(node.types or {}) do
      if type(t) == "string" then
        set[t] = true
      end
    end
  end
  return set
end

---Whether `path` is a plain relative path: not absolute, no `..` segment, no control character.
---@param path string
---@return boolean
local function inside_project(path)
  local p = path:gsub("\\", "/")
  return p:sub(1, 1) ~= "/"
    and not p:match("^%a:")
    and not p:find("%c")
    and not ("/" .. p .. "/"):find("/../", 1, true)
end

---`/api/blame/<line>?select=<path>` — the commit that last touched one line of a source file of the map: the
---answer behind a click on a line of a snippet.
---
---Nothing but a known source path and a number reaches git. The line is a whole number (the route name is matched
---against `^%d+$`, and the value is below `M.BLAME_MAX_LINE`); the path must be one of the files the map itself
---lists (`source_files`), so a request cannot ask about `.git/config`, a file outside the project or a path with
---`..` in it: none of them is in the map, and one a map lists all the same is refused. The path goes after `--` and
---is taken literally (`--literal-pathspecs`), the range is built from the number.
---
---It blames the file as it is in the work tree, which is the file the line number was read from; the map may be
---older than the file, and the answer says what the line is now. A line that is not committed yet is no commit:
---`available = false` with that reason.
---@param opts table Needs `opts.git`.
---@param line integer Already validated.
---@param path string|nil The `select` parameter.
---@return table
function M.blame(opts, line, path)
  if not opts.git then
    return { available = false, reason = "no git access configured" }
  end
  if type(path) ~= "string" or path == "" then
    return { available = false, reason = "no file named" }
  end
  local ir, err = current_ir(opts)
  if not ir then
    return { available = false, reason = err or "this project has no map on disk yet" }
  end
  if not source_files(ir)[path] then
    return { available = false, reason = "not a source file of this map" }
  end
  -- The map is a file of the repository, so what it lists is checked as well.
  if not inside_project(path) then
    return { available = false, reason = "not a path inside this project" }
  end
  local range = ("-L%d,%d"):format(line, line)
  local out, gerr =
    opts.git(opts, { "--literal-pathspecs", "blame", "--porcelain", range, "--", path })
  if not out then
    return { available = false, reason = gerr or "git blame failed" }
  end
  local sha = out:match("^(%x+) ")
  if not sha then
    return { available = false, reason = "git blame gave no commit" }
  end
  if sha:match("^0+$") then
    return { available = false, reason = "the line is not committed yet" }
  end
  local when = tonumber(out:match("\nauthor%-time (%d+)"))
  return {
    available = true,
    line = line,
    path = path,
    sha = sha,
    short = sha:sub(1, 8),
    author = out:match("\nauthor ([^\n]*)") or "",
    date = when and os.date("!%Y-%m-%d", when) or "",
    subject = out:match("\nsummary ([^\n]*)") or "",
  }
end

---Largest line number `M.blame` accepts.
M.BLAME_MAX_LINE = 10000000

---The routes of `M.routes` that write into the project. The command line answers them (one person, one process,
---their own folder); `editor/serve.lua` refuses them, because anything that can send a request to loopback could ask.
---@type table<string, true>
M.WRITES = { ["rules/accept"] = true, ["rules/waive"] = true }

---Routes that read and are still not offered by `editor/serve.lua`: `rules/attach` hands out the text of any file of
---the project a request may carry, not only the files a rule's scope names, and a page that can reach loopback must
---not be able to ask for that. The command line answers it (the desktop app's conversation about a rule).
---@type table<string, true>
M.NOT_SERVED = { ["rules/attach"] = true }

---Answer one route by name.
---@param name string
---@param opts table
---@param param string|nil Route-specific parameter (a snapshot name, a commit count — each route's own doc comment says which).
---@return table|nil result
---@return string|nil err Set only when `name` is not a route, or names a syntactically invalid commit.
function M.answer(name, opts, param)
  -- `commit/<sha>` first: it is not in `M.routes` because its name carries
  -- the sha, which cannot be a fixed table key. Validated here rather than
  -- inside `M.commit` for the same reason `editor/serve.lua` validated it
  -- in its own dispatcher: an invalid sha is a routing failure ("this is
  -- not a request this module answers"), not a "nothing to show" case a
  -- route function would report.
  local sha_part = name:match("^commit/(.+)$")
  if sha_part then
    local sha = M.safe_sha(sha_part)
    if not sha then
      -- Deliberately not echoed back: refusing to repeat an unvalidated
      -- value is free, and this is the one input that would otherwise
      -- reach a subprocess.
      return nil, "not a commit hash"
    end
    return M.commit(opts, sha), nil
  end

  -- `shape/<a>` and `shape/<a>/<b>`: the same reasoning, for one or two
  -- shas. Each is validated on its own, so nothing but hex ever reaches git.
  local spec = name:match("^shape/(.+)$")
  if spec then
    local a, b = spec:match("^([^/]+)/([^/]+)$")
    if not a then
      a, b = spec, nil
    end
    local sha_a, sha_b = M.safe_sha(a), b and M.safe_sha(b) or nil
    if not sha_a or (b and not sha_b) then
      return nil, "not a commit hash"
    end
    return M.shape(opts, sha_a, sha_b), nil
  end

  -- `blame/<line>`: one whole number in the name, the path in the parameter (`select`).
  local line_part = name:match("^blame/(.+)$")
  if line_part then
    local line = line_part:match("^%d+$") and tonumber(line_part) or nil
    if not line or line < 1 or line > M.BLAME_MAX_LINE then
      return nil, "not a line number"
    end
    return M.blame(opts, line, param), nil
  end

  local route = M.routes[name]
  if not route then
    local names = {}
    for k in pairs(M.routes) do
      names[#names + 1] = k
    end
    table.sort(names)
    names[#names + 1] = "commit/<sha>"
    names[#names + 1] = "shape/<sha>[/<sha>]"
    names[#names + 1] = "blame/<line>"
    return nil, ("no such route: %s (have: %s)"):format(tostring(name), table.concat(names, ", "))
  end
  return route(opts, param), nil
end

return M
