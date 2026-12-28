---@module 'docmap.core.telemetry_join'
--- The static x runtime join — ecosystem.md step 8. This tree.s own static
--- analysis (`check.used_keys`) knows which
--- functions have a *caller docmap.nvim can see*; `runtime-analysis.
--- telemetry` knows which functions were *actually entered*. Neither answers
--- the other's blind spot alone: a callback bound as a value, or dynamic
--- dispatch, looks dead to static analysis while telemetry proves it is
--- alive; a function with a real static caller that nothing has exercised in
--- 30 days is a cold path, not a caller docmap.nvim invented.
---
--- **Soft dependency throughout.** `core.soft_require.probe("runtime-analysis.
--- telemetry")` — absent entirely, or telemetry simply never enabled for this
--- namespace, is not an error; every caller of `M.load` must treat `nil` as
--- "no data", never as evidence of anything. Stated plainly in the design
--- doc's own Limits section: absence of runtime data is not evidence
--- of death.
---
--- **Key-matching is "record it, don't guess it".** A telemetry key is
--- whatever the wrap call labelled it (`t.wrap(require("lsp.servers"),
--- "servers")` yields `servers.attach`), which does not line up with this
--- tree's own `module_id .. "#" .. fn.name` IR keys on its own. Only keys
--- `runtime-analysis.telemetry` itself already resolved to a real module path
--- (`Data.modules`, populated by `wrap_loaded()` automatically or a plain
--- `wrap()`'s explicit `opts.module_id`) are ever joined; every other key is
--- left out of `M.rows`, not guessed at, and never surfaces as "zero calls" for
--- a function it does not actually describe. `M.resolve` names those keys and
--- says why each has no place; `core/api.lua`'s `telemetry_keys` is the public
--- way to ask.

local i18n = require("docmap.core.i18n")

local M = {}

---@class Docmap.TelemetryJoin.Row
---@field id string IR node id the function belongs to (the resolved module path)
---@field fn string Function name, the IR node's own `fn.name`
---@field ir_key string `id .. "#" .. fn` — the same key shape `check.used_keys` returns
---@field calls integer Every call ever recorded for this key, across every session since `data.started_at`.
---@field calls_recent integer Calls in the last `M.RECENT_DAYS` calendar days, from `data.days`. `0` is a real answer and a different one from `calls == 0`: a function with a large `calls` and a `calls_recent` of zero is a cold path, which is the reading `calls` alone cannot give.
---@field has_static_caller boolean Whether `check.used_keys(ir)` already considers this function used
---@field errors integer? Raised errors; `nil` when the error count was not measured for this key (`nil` is not `0`)
---@field timed integer? Calls that were timed; `nil` when duration was not measured
---@field mean_ms number? Mean duration of the timed calls
---@field max_ms number? Slowest timed call
---@field callers Docmap.TelemetryJoin.Top? Most frequent callers (`short_src:line`); `nil` when `call_tree` was not on
---@field args Docmap.TelemetryJoin.Top? Most frequent argument fingerprints; `nil` unless `profile_args` was on

---@class Docmap.TelemetryJoin.Top
---@field top { value: string, n: integer }[] Highest counts first, at most `M.TOP_N`
---@field distinct integer Distinct values seen, including evicted ones
---@field other integer Calls whose value did not fit in the stored table

---How many calendar days `Row.calls_recent` looks back over.
---
---**Seven, because the question it answers is "is this alive", and a week is
---the shortest window that survives a weekend.** A day is noise — a function
---nobody happened to reach on Tuesday is not cold. A month is long enough
---that a path abandoned three weeks ago still reads as busy, which is the
---one wrong answer this number exists to prevent.
---
---Named rather than inlined so the hover, the browse mode and any later
---reader all say the same number, and so changing it is one edit rather than
---a search for `7`.
M.RECENT_DAYS = 7

---How many callers / argument fingerprints a row carries. The stored tables hold up to 32; a detail pane wants the head.
M.TOP_N = 5

---The head of an `RA.Telemetry.ArgStats` table, or `nil` when the stats do not exist.
---
---Values are passed through untouched: runtime-analysis already shortened them and kept the text out
---(`fingerprint.lua`), so nothing here may widen them again. Ties sort by value so one data set gives one order.
---@param stats RA.Telemetry.ArgStats?
---@return Docmap.TelemetryJoin.Top?
local function top_of(stats)
  if type(stats) ~= "table" or type(stats.values) ~= "table" then
    return nil
  end
  local list = {}
  for value, n in pairs(stats.values) do
    if type(n) == "number" then
      list[#list + 1] = { value = tostring(value), n = n }
    end
  end
  table.sort(list, function(a, b)
    if a.n ~= b.n then
      return a.n > b.n
    end
    return a.value < b.value
  end)
  for i = #list, M.TOP_N + 1, -1 do
    list[i] = nil
  end
  return { top = list, distinct = stats.distinct or #list, other = stats.other or 0 }
end

---How a runtime column reads, or `""` when nobody measured this at all.
---
---**"in your sessions", never "unused".** Telemetry only ever sees this
---machine. Something cold here may be the hot path for every other user of
---the plugin, and a line saying "unused" would be a confident wrong answer in
---exactly the place someone is deciding whether to delete something.
---`runtime-analysis.nvim`'s `IDEAS.md` §1.1 states this limit as a requirement
---on the render — so it lives here, beside the data whose meaning it is,
---rather than in each render. `churn`'s ranking and `history`'s impact list
---are both renders of the same three states and must not word them
---differently.
---
---Three outputs, because there are three states and the middle one is the
---point: nobody measured, ran but not lately, ran lately. `nil` and `0` are
---kept apart here as everywhere else in this module — "no entry" means the
---function was never wrapped or no longer resolves, which is not the same
---claim as "wrapped, watched, never called".
---@param calls integer|nil Total calls, or nil when there is no entry at all.
---@param calls_recent integer|nil Calls inside `M.RECENT_DAYS`; treated as 0 when absent.
---@return string # Leading-separator suffix, ready to append to a line.
function M.session_note(calls, calls_recent)
  if calls == nil then
    return ""
  end
  if calls == 0 then
    return "  · " .. i18n.t("editor.session-note.never")
  end
  if (calls_recent or 0) == 0 then
    return "  · " .. i18n.t("editor.session-note.quiet", { count = calls })
  end
  return "  · " .. i18n.t("editor.session-note.active", { count = calls, recent = calls_recent })
end

---Calls recorded for `key` in the last `M.RECENT_DAYS` calendar days.
---
---**Calendar days, from `data.days`' own `YYYY-MM-DD` keys, not a rolling
---timestamp window.** That is what telemetry stores, and reconstructing an
---hour-accurate window from day buckets would be a precision the data does
---not have. Today counts as one of the seven, so a fresh install that has
---only ever run today still reports its calls rather than nothing.
---@param data RA.Telemetry.Data
---@param key string The telemetry key, not the IR key — `data.days` is keyed the way telemetry wrapped it.
---@return integer
local function recent_calls(data, key)
  if type(data.days) ~= "table" then
    return 0
  end
  local total = 0
  local now = os.time()
  for back = 0, M.RECENT_DAYS - 1 do
    -- `os.date` on a shifted timestamp rather than arithmetic on the date
    -- string: this has to be right across a month boundary and a DST
    -- change, and the C library already is.
    local day = os.date("%Y-%m-%d", now - back * 86400)
    local bucket = data.days[day]
    if type(bucket) == "table" and type(bucket[key]) == "number" then
      total = total + bucket[key]
    end
  end
  return total
end

---Read `namespace`'s telemetry data straight off disk, no live instance
---required — the same `telemetry.load()` a `:DocMap check` run in a fresh
---Neovim session needs, since the tree being analyzed usually has no live
---instance for itself.
---@param namespace string
---@return RA.Telemetry.Data? data `nil` when `runtime-analysis.nvim` is not
---installed, or nothing was ever persisted for `namespace` — the same "no
---opinion" case, never distinguished further by this function since every
---caller already has to treat both as "no data". A caller that must tell
---the cases apart (`api.telemetry`) asks `M.availability` first.
function M.load(namespace)
  local telemetry = require("docmap.core.soft_require").probe("runtime-analysis.telemetry")
  if not telemetry then
    return nil
  end
  local ok_load, data = pcall(telemetry.load, namespace)
  if not ok_load then
    return nil
  end
  return data
end

---Whether `runtime-analysis.telemetry` can be used at all, and if not, why: the question `M.load` cannot answer
---because it folds "not installed", "does not load" and "nothing stored" into one `nil`.
---@return "ok"|"missing"|"error" state `missing`: not found; `error`: found, but it (or one of its requires) throws
---@return string? err One line without paths, only with `"error"`
function M.availability()
  local _, state, err =
    require("docmap.core.soft_require").probe_detail("runtime-analysis.telemetry")
  return state, err
end

---`node.module` (dotted, from an `@module` header) to the node itself —
---built once per call rather than once per row.
---
---**Half of a bug fixed 2026-08-10, found by actually curling a real join
---against this tree's own self-instrumentation instead of trusting the code
---read alone.** `Docmap.IR.nodes` is keyed by `node.id`, which
---`core/scan.lua` sets to a *file path* (`local id = rel`) — never the
---dotted form. `runtime-analysis.telemetry`'s `wrap_loaded()` (and
---`telemetry.auto()`, which this tree's own `core/telemetry_self.lua` uses)
---resolves `Data.modules` values to the dotted require-path instead (e.g.
---`"docmap.core.doccoverage"`). A plain `ir.nodes[module_id]` lookup
---never sees those — the two key spaces do not intersect — so every row
---from an auto-instrumented tree silently failed to match, unconditionally.
---This made `:DocBrowse telemetry` (ecosystem.md step 8) show "no telemetry
---data" for every function regardless of real usage, and
---`M.doc_usage_summary` always report 0/0, on any project using `auto()`/
---`wrap_loaded()` — which is the common case, not an edge one.
---@param ir Docmap.IR
---@return table<string, Docmap.Node> module (dotted) -> node
local function module_index(ir)
  local by_module = {}
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    if node.module then
      by_module[node.module] = node
    end
  end
  return by_module
end

---The IR function name behind a telemetry key's last segment.
---
---**The second half of the key-space bug, fixed 2026-08-20 — the same shape
---as the first, in the other half of the key.** `module_index`'s header
---above records how the *module* side was found to be joining two key spaces
---that never intersect. The *function* side had the identical defect and
---survived that fix: a telemetry key's last segment is the table field name
---(`docmap.scan_full`), while `Docmap.FunctionInfo.name` is the
---name **as written** (`M.scan_full`). Building `node.id .. "#" .. field`
---produced `lua/docmap#scan_full`, and `used_keys(ir)` — and every
---consumer that looks a row up by IR key — has `lua/docmap#M.scan_full`.
---
---**So the join silently matched nothing but bare-named locals**, which is a
---small minority of any Lua module: every `function M.foo()` in this
---ecosystem, meaning nearly every exported function there is, came back as
---"no telemetry data". `:DocBrowse telemetry` said so per function,
---`doc_usage_summary` counted both of its numbers far too low, and
---`dead-function`'s telemetry suppression never applied to an export.
---
---Measured rather than reasoned, the same way the first half was: the join
---was run against this repository's own real IR with the telemetry key
---`wrap_loaded()` would actually produce, and asked whether the key it
---emitted was one the IR has. It was not.
---
---**Exact first, then the bare tail.** A node could in principle hold both
---`read` and `M.read`; the exact match is the specific answer and wins. Two
---functions sharing one tail with no exact match is genuinely ambiguous, and
---an ambiguous key is dropped rather than guessed — the same treatment a key
---that resolves to no node at all already gets, and for the same reason:
---attributing somebody's call counts to the wrong function is worse than
---attributing them to nothing.
---@param node Docmap.Node
---@param field string The telemetry key's last segment — the table field name.
---@return Docmap.FunctionInfo[] exact Functions named exactly `field`
---@return Docmap.FunctionInfo[] bare Functions whose last name segment is `field`
local function matching_functions(node, field)
  local exact, bare = {}, {}
  for _, fn in ipairs(node.functions or {}) do
    if fn.name == field then
      exact[#exact + 1] = fn
    elseif (fn.name:match("([%w_]+)$") or fn.name) == field then
      bare[#bare + 1] = fn
    end
  end
  return exact, bare
end

---@param node Docmap.Node
---@param field string
---@return string? name The IR's own `fn.name`, or `nil` when nothing matches or several do.
local function resolve_fn_name(node, field)
  local exact, bare = matching_functions(node, field)
  if exact[1] then
    return exact[1].name
  end
  return #bare == 1 and bare[1].name or nil
end

---@class Docmap.TelemetryJoin.Match
---@field key string Telemetry key
---@field id string IR node id
---@field fn string The IR's own `fn.name`

---The telemetry keys that name one function of `ir` (see `M.rows`).
---@param ir Docmap.IR
---@param data RA.Telemetry.Data
---@return Docmap.TelemetryJoin.Match[]
local function matches(ir, data)
  local by_module = module_index(ir)
  local out = {}
  for key, module_id in pairs(data.modules) do
    local field = key:match("([^.]+)$")
    local node = field and (ir.nodes[module_id] or by_module[module_id])
    local fn_name = node and resolve_fn_name(node, field)
    if node and fn_name then
      -- `node.id` (the real, file-path IR key) rather than `module_id`
      -- verbatim: the two coincide for the direct-id convention but not for
      -- the dotted one, and this is what `used_keys(ir)` is itself keyed by,
      -- and what a `navigate({id=...})` call on the client side needs to
      -- actually find the node.
      out[#out + 1] = { key = key, id = node.id, fn = fn_name }
    end
  end
  return out
end

---@param match Docmap.TelemetryJoin.Match
---@param stats RA.Telemetry.FnStats? `nil`: wrapped and never called
---@param recent integer
---@param used table<string, true>
---@return Docmap.TelemetryJoin.Row
local function build_row(match, stats, recent, used)
  local ir_key = match.id .. "#" .. match.fn
  local timing = stats and stats.timing
  local timed = type(timing) == "table" and type(timing.n) == "number" and timing.n > 0
  return {
    id = match.id,
    fn = match.fn,
    ir_key = ir_key,
    calls = stats and stats.calls or 0,
    calls_recent = recent,
    has_static_caller = used[ir_key] == true,
    errors = stats and type(stats.errors) == "number" and stats.errors or nil,
    timed = timed and timing.n or nil,
    mean_ms = timed and (timing.total_ms or 0) / timing.n or nil,
    max_ms = timed and timing.max_ms or nil,
    callers = top_of(stats and stats.callers),
    args = top_of(stats and stats.args),
  }
end

---One `ArgStats` for several: the counts of a value add up.
---
---`distinct` cannot be exact once values were evicted, because nobody knows
---whether two tables evicted the same one. The evicted ones count as
---different, the rule `runtime-analysis.telemetry`'s own store merges by.
---@param list RA.Telemetry.ArgStats[]
---@return RA.Telemetry.ArgStats? # nil when none of them measured it
local function merge_top(list)
  if #list == 0 then
    return nil
  end
  local out = { values = {}, distinct = 0, other = 0 }
  for _, stats in ipairs(list) do
    local stored = 0
    for value, n in pairs(stats.values) do
      if type(n) == "number" then
        stored = stored + 1
        if not out.values[value] then
          out.distinct = out.distinct + 1
        end
        out.values[value] = (out.values[value] or 0) + n
      end
    end
    out.distinct = out.distinct + math.max(0, (stats.distinct or 0) - stored)
    out.other = out.other + (stats.other or 0)
  end
  return out
end

---The stats of several keys that mean one function, as if one key had counted.
---
---Each call went through exactly one of the keys, so:
---  * `calls`, `errors`, the number of timed calls and their total time add up.
---    The mean follows from the last two; it is never a mean of means.
---  * the slowest call is the largest maximum.
---  * callers and arguments are merged from the full stored tables, before
---    `M.TOP_N` cuts them: a value sixth in both lists can be first in the sum.
---  * a figure no key measured stays `nil`; measured by some, it covers those.
---@param list RA.Telemetry.FnStats[]
---@return RA.Telemetry.FnStats?
local function merge_stats(list)
  if #list < 2 then
    return list[1]
  end
  local out = { calls = 0 }
  local callers, args = {}, {}
  for _, stats in ipairs(list) do
    out.calls = out.calls + (stats.calls or 0)
    if type(stats.errors) == "number" then
      out.errors = (out.errors or 0) + stats.errors
    end
    local timing = stats.timing
    if type(timing) == "table" and type(timing.n) == "number" and timing.n > 0 then
      local sum = out.timing or { n = 0, total_ms = 0 }
      sum.n = sum.n + timing.n
      sum.total_ms = sum.total_ms + (timing.total_ms or 0)
      if timing.max_ms then
        sum.max_ms = math.max(sum.max_ms or timing.max_ms, timing.max_ms)
      end
      out.timing = sum
    end
    if type(stats.callers) == "table" and type(stats.callers.values) == "table" then
      callers[#callers + 1] = stats.callers
    end
    if type(stats.args) == "table" and type(stats.args.values) == "table" then
      args[#args + 1] = stats.args
    end
  end
  out.callers, out.args = merge_top(callers), merge_top(args)
  return out
end

---Every function `data.modules` can resolve to a real node still present in
---`ir`, joined against `check.used_keys(ir)` for the static half.
---
---**Two resolution conventions, tried in order, because both are real.** A
---plain `runtime-analysis.telemetry` `wrap(tbl, label, {module_id=...})`
---call lets the *caller* choose any string, including one that happens to
---equal a real `node.id` directly (`TESTS/browse_telemetry_spec.lua`'s own
---fixture does exactly this) — checked first since it is the more specific,
---already-a-real-key case. `wrap_loaded()`/`telemetry.auto()` resolve to the
---dotted `@module` form instead (`module_index`'s own header has the full
---story of why that needs a second index rather than a second key on the
---same table) — checked second. A telemetry key that matches neither (the
---module was renamed or removed since telemetry last ran, or a `wrap()`
---call with no `module_id` at all) has no row, the same
---"declared but no longer real" case `history` mode already treats as "no
---longer in the map" rather than an error. `M.resolve` lists those keys.
---
---**One row per telemetry key, not per function.** Two keys can mean one
---function (`trim` and `strings.trim` of lib.nvim), and then two rows share an
---`ir_key`. `M.by_key` is the reading per function.
---@param ir Docmap.IR
---@param data RA.Telemetry.Data
---@return Docmap.TelemetryJoin.Row[]
function M.rows(ir, data)
  local check = require("docmap.core.check")
  local used = check.used_keys(ir)

  local rows = {}
  for _, match in ipairs(matches(ir, data)) do
    rows[#rows + 1] =
      build_row(match, data.functions[match.key], recent_calls(data, match.key), used)
  end
  return rows
end

---@class Docmap.TelemetryJoin.Place
---@field id string IR node id
---@field file string? Repo-relative source file of the node
---@field fn string Function name as the source writes it (`M.scan_full`)
---@field line integer? First line of the definition, as the map recorded it
---@field line_end integer? Last line of the definition, from the same map

---@class Docmap.TelemetryJoin.Resolved: Docmap.TelemetryJoin.Place
---@field key string The telemetry key
---@field module string What telemetry recorded as the key's module
---@field calls integer Every call ever recorded for the key

---@class Docmap.TelemetryJoin.Unresolved
---@field key string
---@field module string? Absent with `no-module`
---@field calls integer
---@field reason "no-module"|"module-not-in-map"|"function-not-in-map" `no-module`: telemetry recorded no module for the key (a `wrap()` without `module_id`)

---@class Docmap.TelemetryJoin.Ambiguous
---@field key string
---@field module string
---@field calls integer
---@field candidates Docmap.TelemetryJoin.Place[] Every function the key could mean

---@class Docmap.TelemetryJoin.Resolution
---@field resolved Docmap.TelemetryJoin.Resolved[]
---@field unresolved Docmap.TelemetryJoin.Unresolved[]
---@field ambiguous Docmap.TelemetryJoin.Ambiguous[]

---Where each telemetry key's function is defined: file, line and name.
---
---Every key of `data` ends up in exactly one of the three lists, each sorted by
---key, so the lengths add up to the number of keys and nothing is dropped
---unsaid. The matching is that of `M.rows` with one difference: where `M.rows`
---settles on one of several answers, a *place* would be a guess, so the key is
---`ambiguous` here. That is two definitions of one name in a file, two files
---that claim one module name, and a local function beside an exported one of the
---same name (`forget` and `M.forget`): telemetry wraps what the module's table
---holds, and the name alone does not say which of the two that is.
---
---**A line is the map's, not the file's.** It is what the scan that made `ir`
---saw. With a map read from disk it is as old as that map: an edit above the
---function since then moves the function and not this number.
---@param ir Docmap.IR
---@param data RA.Telemetry.Data
---@return Docmap.TelemetryJoin.Resolution
function M.resolve(ir, data)
  local modules, functions = data.modules or {}, data.functions or {}

  local nodes_of = {}
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    if node.module then
      nodes_of[node.module] = nodes_of[node.module] or {}
      table.insert(nodes_of[node.module], node)
    end
  end

  local keys = {}
  for key in pairs(modules) do
    keys[#keys + 1] = key
  end
  for key in pairs(functions) do
    if modules[key] == nil then
      keys[#keys + 1] = key
    end
  end
  table.sort(keys)

  ---@type Docmap.TelemetryJoin.Resolution
  local out = { resolved = {}, unresolved = {}, ambiguous = {} }
  for _, key in ipairs(keys) do
    local module_id, stats = modules[key], functions[key]
    local calls = stats and stats.calls or 0
    local nodes = module_id
      and (ir.nodes[module_id] and { ir.nodes[module_id] } or nodes_of[module_id])

    ---@type Docmap.TelemetryJoin.Place[]
    local places = {}
    for _, node in ipairs(nodes or {}) do
      local exact, bare = matching_functions(node, key:match("([^.]+)$") or key)
      for _, fn in ipairs(vim.list_extend(exact, bare)) do
        places[#places + 1] = {
          id = node.id,
          file = node.source,
          fn = fn.name,
          line = fn.line,
          line_end = fn.line_end,
        }
      end
    end

    if #places == 1 then
      local place = places[1] --[[@as Docmap.TelemetryJoin.Resolved]]
      place.key, place.module, place.calls = key, module_id, calls
      out.resolved[#out.resolved + 1] = place
    elseif #places > 1 then
      out.ambiguous[#out.ambiguous + 1] =
        { key = key, module = module_id, calls = calls, candidates = places }
    else
      out.unresolved[#out.unresolved + 1] = {
        key = key,
        module = module_id,
        calls = calls,
        reason = not module_id and "no-module"
          or not nodes and "module-not-in-map"
          or "function-not-in-map",
      }
    end
  end
  return out
end

---One row per function, by `ir_key` — what both the `telemetry` browse mode
---and dead-function suppression actually want, rather than a linear scan of
---`M.rows` per function. Keys that mean the same function are one row here,
---with their figures put together by `merge_stats`.
---@param ir Docmap.IR
---@param data RA.Telemetry.Data
---@return table<string, Docmap.TelemetryJoin.Row>
function M.by_key(ir, data)
  local used = require("docmap.core.check").used_keys(ir)
  ---@type table<string, { match: Docmap.TelemetryJoin.Match, stats: RA.Telemetry.FnStats[], recent: integer }>
  local groups = {}
  for _, match in ipairs(matches(ir, data)) do
    local ir_key = match.id .. "#" .. match.fn
    local group = groups[ir_key]
    if not group then
      group = { match = match, stats = {}, recent = 0 }
      groups[ir_key] = group
    end
    group.stats[#group.stats + 1] = data.functions[match.key]
    group.recent = group.recent + recent_calls(data, match.key)
  end
  local out = {}
  for ir_key, group in pairs(groups) do
    out[ir_key] = build_row(group.match, merge_stats(group.stats), group.recent, used)
  end
  return out
end

---`M.by_key` as a list sorted by `ir_key`, for an answer that has to have an
---order (the `functions` of the route `telemetry`).
---@param ir Docmap.IR
---@param data RA.Telemetry.Data
---@return Docmap.TelemetryJoin.Row[]
function M.by_function(ir, data)
  local out = {}
  for _, row in pairs(M.by_key(ir, data)) do
    out[#out + 1] = row
  end
  table.sort(out, function(a, b)
    return a.ir_key < b.ir_key
  end)
  return out
end

---Per-module call totals, for a ranking that already has its own rows.
---
---**The third axis `churn.lua` says it is missing.** That module ranks by
---change frequency x complexity and its own header calls the product a
---scalarization; what neither factor can say is whether anyone runs the
---module. Complex, churning and hot is a *refactoring* candidate; complex,
---churning and cold is a *deletion* candidate, and today they render
---identically while calling for opposite actions.
---
---Summed over the module's matched functions only. A module whose functions
---were never wrapped contributes no entry at all rather than a zero: "no
---telemetry for this" and "telemetry watched it and saw nothing" are the two
---answers this join keeps apart everywhere else, and the second is the only
---one worth acting on.
---@param ir Docmap.IR
---@param data RA.Telemetry.Data
---@return table<string, { calls: integer, calls_recent: integer, functions: integer }> by IR node id
function M.by_node(ir, data)
  local out = {}
  -- per function, not per key: `functions` would count one with two keys twice
  for _, row in pairs(M.by_key(ir, data)) do
    local acc = out[row.id]
    if not acc then
      acc = { calls = 0, calls_recent = 0, functions = 0 }
      out[row.id] = acc
    end
    acc.calls = acc.calls + row.calls
    acc.calls_recent = acc.calls_recent + row.calls_recent
    acc.functions = acc.functions + 1
  end
  return out
end

---@class Docmap.TelemetryJoin.Untested
---@field id string IR node id
---@field module string? The node's dotted `@module` name, when it has one
---@field source string? Repo-relative path of the file it lives in
---@field fn string Function name
---@field calls integer Every call ever recorded
---@field calls_recent integer Calls in the last `M.RECENT_DAYS` days
---@field internal boolean Whether the function is `@internal` — kept rather than filtered, because a hot internal is a real answer to a different question

---Functions telemetry saw running that no spec names — the bottom-left cell.
---
---`coverage.lua` derives `tested` by counting bare-name mentions in the test
---tree and documents its blind spot: a function exercised only *indirectly*
---never lights up. Crossing that with call counts gives four cells, and this
---returns the one worth a list: **ran, and no spec mentions it**. A test
---backlog sorted by evidence rather than alphabetically.
---
---The other three cells are deliberately not returned. "Tested and called"
---is fine, "tested and never called" is a question about the test rather
---than the code, and "untested and never called" is `dead-function`'s
---territory and has its own suppression rules — producing it here would put
---a second, weaker verdict beside an existing one.
---
---**`calls > 0`, not `calls_recent > 0`.** Recency answers "is this alive";
---this answers "did this ever run without a test watching", and a function
---that ran ten thousand times last month and is quiet this week is exactly
---as untested as it was.
---
---Sorted by total calls, descending, then by key, so two runs over one data
---set produce one order.
---@param ir Docmap.IR
---@param data RA.Telemetry.Data
---@return Docmap.TelemetryJoin.Untested[]
function M.untested_hot(ir, data)
  local by_key = M.by_key(ir, data)
  local out = {}
  for _, id in ipairs(ir.order or {}) do
    local node = ir.nodes[id]
    for _, fn in ipairs((node and node.functions) or {}) do
      local row = by_key[id .. "#" .. fn.name]
      -- `fn.tested` is false both for "no spec names it" and for "coverage
      -- never ran". The second is not distinguishable here and does not need
      -- to be: with no coverage data every function is untested and the list
      -- becomes "everything telemetry saw", which is a true statement about
      -- a tree nobody measured.
      if row and row.calls > 0 and not fn.tested then
        out[#out + 1] = {
          id = id,
          module = node.module,
          source = node.source,
          fn = fn.name,
          calls = row.calls,
          calls_recent = row.calls_recent,
          internal = fn.internal == true,
        }
      end
    end
  end
  table.sort(out, function(a, b)
    if a.calls ~= b.calls then
      return a.calls > b.calls
    end
    if a.id ~= b.id then
      return a.id < b.id
    end
    return a.fn < b.fn
  end)
  return out
end

---Two aggregate numbers crossing "documented" (`doccoverage.is_documented`)
---against "actually called" (this join) — the two most immediately useful
---readings of the whole join: a maintenance-cost set, and
---a documentation backlog prioritized by evidence of real use rather than
---alphabetically. `@internal` functions are excluded, the same scope
---`doccoverage.summary` already uses — a published-API question, not an
---internals one. Restricted to functions telemetry has an actual row for
---(matched key, real Data): an unmatched or telemetry-absent function is
---"no data" for this pairing exactly as it is everywhere else this join
---appears, never silently folded into either count.
---@param ir Docmap.IR
---@param opts Docmap.Opts
---@return { documented_unused: integer, undocumented_used: integer }? `nil` when no telemetry data is available for `opts` at all.
function M.doc_usage_summary(ir, opts)
  local namespace = M.namespace(opts)
  local data = namespace and M.load(namespace)
  if not data then
    return nil
  end

  local doccoverage = require("docmap.core.doccoverage")
  local by_key = M.by_key(ir, data)

  local documented_unused, undocumented_used = 0, 0
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    for _, fn in ipairs(node.functions) do
      if not fn.internal then
        local row = by_key[id .. "#" .. fn.name]
        if row then
          local documented = doccoverage.is_documented(fn, node.language)
          if documented and row.calls == 0 then
            documented_unused = documented_unused + 1
          elseif not documented and row.calls > 0 then
            undocumented_used = undocumented_used + 1
          end
        end
      end
    end
  end
  return { documented_unused = documented_unused, undocumented_used = undocumented_used }
end

---The namespace `opts` joins against — `opts.telemetry_namespace` if set,
---`opts.title` otherwise. Every telemetry instance in this ecosystem is
---namespaced by the plugin's own display name already, so this needs no
---separate opt for the common case; see `Docmap.Opts.
---telemetry_namespace`'s own doc-comment for when the two genuinely differ.
---@param opts Docmap.Opts
---@return string?
function M.namespace(opts)
  return opts.telemetry_namespace or opts.title
end

return M
