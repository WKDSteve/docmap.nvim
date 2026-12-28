---@module 'docmap.core.quicks'
--- Quicks: the tree's own state, stated in sentences instead of tables.
---
--- Every other Analysis panel answers a question the reader already had.
--- This one answers the question they have *before* they have a question —
--- "how is this repository doing?" — which is the one thing nine tables of
--- rows are collectively bad at. Nothing here is new extraction: every number
--- below is read off fields the scan already produced, which is exactly why
--- this is a hundred lines and not a second pipeline.
---
--- ## Why each verdict carries its own `basis`
---
--- Quicks are, by construction, confident-sounding prose. That is a genuine
--- hazard in this plugin specifically, which everywhere else refuses to state
--- more than it knows: `calls_heuristic`, `docs_heuristic` and `dead_code` are
--- all default-off with paragraphs explaining that a wrong confident answer is
--- worse than an incomplete one. "Only 12% test coverage" written in that same
--- artifact would quietly break the rule those three flags exist to keep.
---
--- So `basis` is a required field, not a courtesy. It says what the number
--- actually measured — `tested` means "this function's bare name appears
--- somewhere under `tests_dir`", not "this function is covered by a test — and
--- `goto` points at the panel holding the rows the number came from. A reader
--- who distrusts a sentence is two clicks from the evidence, which is the only
--- thing that makes stating it in sentences defensible at all.
---
--- ## What is deliberately not here
---
--- **Purity** ("N% of your functions are pure"). Not derivable: nothing in the
--- IR records side effects, and the correct approximations — "returns a value
--- and calls no `vim.*`/`io.*`/`os.*`" — are exactly the kind of confident
--- guess the paragraph above rules out. It is buildable as a real scan-time
--- metric next to `complexity` and `shape`, where the parse tree exists; until
--- someone does that, it is absent rather than estimated.
---
--- **Orphan modules** ("N modules nothing requires"). A library consists of
--- functions and modules with no internal caller *by design* — the same
--- argument `opts.dead_code` makes for staying off by default. On a library
--- tree this would headline a number that is not a problem.
---
--- ## Determinism
---
--- The result is serialised into a committed artifact, and `--check`
--- byte-compares. So selection and ordering are total: sort by weight, then by
--- how far the value sits past its own threshold, then by `id`. No `pairs`
--- order reaches the output, and two runs over an unchanged tree produce
--- identical bytes.

local M = {}

local i18n = require("docmap.core.i18n")

---How many verdicts of each polarity `compute` returns.
M.DEFAULT_LIMIT = 5

---Bound on `quick.evidence`. The list exists so a reader can act on a verdict
---(the page's compare marks take exactly these keys); it is not a second copy
---of the panel, and an unbounded one on a large tree would be.
M.MAX_EVIDENCE = 20

---Cut points, all inclusive on the "good" side.
---
---Chosen to be unremarkable rather than aspirational: a threshold that
---nobody's real tree clears makes every verdict negative, and a page that is
---always scolding gets closed. Override wholesale or per key through
---`opts.quicks.thresholds`.
M.DEFAULT_THRESHOLDS = {
  doc_coverage = { good = 80, bad = 50 },
  test_coverage = { good = 70, bad = 30 },
  module_summary = { good = 90, bad = 60 },
  complexity = { good = 90, bad = 70 },
  examples = { good = 25, bad = 5 },
  -- Never bad on its own (no share is below 0): documentation for users names commands and options, not the modules
  -- behind them. A repository whose docs are meant to walk through the code sets its own `bad`.
  docs_mentions = { good = 50, bad = 0 },
  -- The share of functions that stand in a group, so lower is better. One pair in a large tree is no verdict; as a
  -- count, "any group at all" was bad in 37 of 41 repositories, the one with a single group beside the one with 72.
  duplicates = { good = 0, bad = 10 },
  -- Absolute counts, not percentages: "bad at or above".
  avg_fn_lines = { good = 25, bad = 45 },
  drift_errors = { good = 0, bad = 1 },
  drift_warnings = { good = 0, bad = 10 },
  deprecated = { good = 0, bad = 1 },
  todos = { good = 0, bad = 15 },
  -- Any at all, like `deprecated` above, and unlike
  -- `todos` (15): a `TODO:` is work someone scheduled and a tree accumulates
  -- them harmlessly, while the `FIX` family says a line is wrong right now.
  -- One of those is worth a sentence; a band that stayed silent up to
  -- nineteen would be silent for almost every repository that has any.
  recorded_defects = { good = 0, bad = 1 },
}

---A function is "simple" at or below this cyclomatic complexity. McCabe's own
---original paper proposed 10 as the point to look harder at a routine, which
---is old but is also the number every tool since has anchored on.
M.SIMPLE_COMPLEXITY = 10

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

---@param n integer
---@param total integer
---@return number percent Rounded to one decimal so the artifact is stable.
local function pct(n, total)
  if total <= 0 then
    return 0
  end
  return math.floor((1000 * n / total) + 0.5) / 10
end

---Walk every function in the tree.
---@param ir Docmap.IR
---@param fn fun(fninfo: Docmap.FunctionInfo, node: Docmap.Node)
local function each_function(ir, fn)
  for _, id in ipairs(ir.order or {}) do
    local node = ir.nodes[id]
    for _, f in ipairs((node and node.functions) or {}) do
      fn(f, node)
    end
  end
end

---The key scheme the rest of this plugin already uses for a function:
---`"<node id>#<name>"`. Shared with the HTML page's `fnKey`, which is what
---lets a verdict's `evidence` be handed straight to the compare marks.
---@param node_id string
---@param fn_name string
---@return string
local function fn_key(node_id, fn_name)
  return node_id .. "#" .. fn_name
end

-- ---------------------------------------------------------------------------
-- Probes
-- ---------------------------------------------------------------------------

---One measurement, before it is judged.
---@class Docmap.Quicks.Probe
---@field id string
---@field weight integer Higher sorts first within a polarity.
---@field value number
---@field unit "percent"|"count"
---@field good_when "high"|"low"
---@field n integer? Numerator, for the headline.
---@field total integer? Denominator, for the headline.
---@field good_key string Catalog key of the headline when the verdict lands good (`report.quicks.<id>.good`).
---@field bad_key string The same, when it lands bad.
---@field basis_key string Catalog key of what the number measured, including its blind spots.
---@field params table<string, string|number>? The parameters of the three sentences (`count` picks a plural).
---@field tab string Page tab a reader should land on to see the rows.
---@field atool string? Analysis panel within that tab.
---@field evidence string[]? Bounded list of node/function keys behind the number.

---@param list string[]
---@return string[]
local function bounded(list)
  table.sort(list)
  if #list <= M.MAX_EVIDENCE then
    return list
  end
  local out = {}
  for i = 1, M.MAX_EVIDENCE do
    out[i] = list[i]
  end
  return out
end

---Every probe, unjudged. Split from `compute` so the judging rule exists once
---and reads as a rule rather than as twelve near-copies of an `if`.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@return Docmap.Quicks.Probe[]
local function probes(ir, findings)
  local out = {}

  -- R4, already aggregated by the module that owns the definition of
  -- "documented" — recomputing the rule here is how two answers to one
  -- question start drifting apart.
  local documented, publishable = require("docmap.core.doccoverage").summary(ir)

  local tested, testable, untested = 0, 0, {}
  local simple, complex_fns, complex_list, unmeasured = 0, 0, {}, 0
  local with_example = 0
  local deprecated = {}
  local todos = 0
  local fn_lines, fn_count = 0, 0
  local long_fns = {}

  each_function(ir, function(f, node)
    fn_count = fn_count + 1

    -- `line_end` is absent on an artifact written before spans existed; a
    -- missing span contributes nothing rather than a bogus zero-line function.
    if f.line_end and f.line and f.line_end >= f.line then
      local len = f.line_end - f.line + 1
      fn_lines = fn_lines + len
      if len > 60 then
        long_fns[#long_fns + 1] = fn_key(node.id, f.name)
      end
    end

    -- Only Lua and JavaScript/TypeScript are measured; a function without a value is no simple one.
    local c = f.complexity
    if not c then
      unmeasured = unmeasured + 1
    elseif c <= M.SIMPLE_COMPLEXITY then
      simple = simple + 1
    else
      complex_fns = complex_fns + 1
      complex_list[#complex_list + 1] = fn_key(node.id, f.name)
    end

    if f.deprecated ~= nil then
      deprecated[#deprecated + 1] = fn_key(node.id, f.name)
    end
    todos = todos + #(f.todo or {}) + #(f.bug or {})

    -- Published surface only, matching `doccoverage`'s own scope: an
    -- `@internal` helper's test and example bar is the author's business, and
    -- folding it in answers a question nobody asked.
    if not f.internal then
      testable = testable + 1
      if f.tested then
        tested = tested + 1
      else
        untested[#untested + 1] = fn_key(node.id, f.name)
      end
      if f.example and f.example ~= "" then
        with_example = with_example + 1
      end
    end
  end)

  if publishable > 0 then
    out[#out + 1] = {
      id = "doc-coverage",
      weight = 90,
      value = pct(documented, publishable),
      unit = "percent",
      good_when = "high",
      n = documented,
      total = publishable,
      good_key = "report.quicks.doc-coverage.good",
      bad_key = "report.quicks.doc-coverage.bad",
      basis_key = "report.quicks.doc-coverage.basis",
      tab = "analysis",
      atool = "doc",
    }

    out[#out + 1] = {
      id = "test-coverage",
      weight = 85,
      value = pct(tested, testable),
      unit = "percent",
      good_when = "high",
      n = tested,
      total = testable,
      good_key = "report.quicks.test-coverage.good",
      bad_key = "report.quicks.test-coverage.bad",
      basis_key = "report.quicks.test-coverage.basis",
      tab = "analysis",
      atool = "test",
      evidence = bounded(untested),
    }

    -- A tree that writes no `@example` at all has not adopted the tag; that is a question that does not apply, not a
    -- bad score. Over 41 repositories the verdict was bad in every one, so it told nobody anything.
    if with_example > 0 then
      out[#out + 1] = {
        id = "examples",
        weight = 40,
        value = pct(with_example, testable),
        unit = "percent",
        good_when = "high",
        n = with_example,
        total = testable,
        good_key = "report.quicks.examples.good",
        bad_key = "report.quicks.examples.bad",
        basis_key = "report.quicks.examples.basis",
        tab = "index",
      }
    end
  end

  local measured = fn_count - unmeasured
  if measured > 0 then
    out[#out + 1] = {
      id = "complexity",
      weight = 70,
      value = pct(simple, measured),
      unit = "percent",
      good_when = "high",
      n = simple,
      total = measured,
      good_key = "report.quicks.complexity.good",
      bad_key = "report.quicks.complexity.bad",
      basis_key = "report.quicks.complexity.basis",
      params = { threshold = M.SIMPLE_COMPLEXITY, count = complex_fns },
      tab = "analysis",
      atool = "complexity",
      evidence = bounded(complex_list),
    }
  end

  if fn_count > 0 then
    out[#out + 1] = {
      id = "avg-fn-lines",
      weight = 35,
      value = math.floor((10 * fn_lines / fn_count) + 0.5) / 10,
      unit = "count",
      good_when = "low",
      good_key = "report.quicks.avg-fn-lines.good",
      bad_key = "report.quicks.avg-fn-lines.bad",
      basis_key = "report.quicks.avg-fn-lines.basis",
      params = { count = fn_count },
      tab = "index",
      evidence = bounded(long_fns),
    }
  end

  -- Module-level annotation: the "are my files described at all" question,
  -- which is separate from whether their *functions* are. Namespaces (a
  -- directory with no `init.lua`) are excluded — there is no file there to
  -- have written a header in.
  local described, describable = 0, 0
  for _, id in ipairs(ir.order or {}) do
    local node = ir.nodes[id]
    if node and node.kind ~= "namespace" then
      describable = describable + 1
      if node.summary and node.summary ~= "" then
        described = described + 1
      end
    end
  end
  if describable > 0 then
    out[#out + 1] = {
      id = "module-summary",
      weight = 80,
      value = pct(described, describable),
      unit = "percent",
      good_when = "high",
      n = described,
      total = describable,
      good_key = "report.quicks.module-summary.good",
      bad_key = "report.quicks.module-summary.bad",
      basis_key = "report.quicks.module-summary.basis",
      tab = "tree",
    }
  end

  -- Prose corpus, only when there is one. On a tree with no `.md` files this
  -- is not a bad score, it is a question that does not apply.
  local docs = ir.docs
  if docs and docs.files and #docs.files > 0 and describable > 0 then
    local mentioned = 0
    local refs = docs.refs or {}
    for _, id in ipairs(ir.order or {}) do
      local node = ir.nodes[id]
      if node and node.kind ~= "namespace" and refs[id] and #refs[id] > 0 then
        mentioned = mentioned + 1
      end
    end
    out[#out + 1] = {
      id = "docs-mentions",
      weight = 30,
      value = pct(mentioned, describable),
      unit = "percent",
      good_when = "high",
      n = mentioned,
      total = describable,
      good_key = "report.quicks.docs-mentions.good",
      bad_key = "report.quicks.docs-mentions.bad",
      basis_key = "report.quicks.docs-mentions.basis",
      params = { count = #docs.files },
      tab = "analysis",
      atool = "docs",
    }
  end

  local dups = ir.duplicates
  -- Without the number of functions looked at (an IR of an older artifact) there is no share to judge.
  local looked_at = dups and dups.considered or 0
  if dups and dups.groups and (looked_at > 0 or #dups.groups == 0) then
    out[#out + 1] = {
      id = "duplicates",
      weight = 60,
      value = pct(dups.functions or 0, looked_at),
      unit = "percent",
      n = dups.functions or 0,
      total = looked_at,
      good_when = "low",
      good_key = "report.quicks.duplicates.good",
      bad_key = "report.quicks.duplicates.bad",
      basis_key = "report.quicks.duplicates.basis",
      params = { count = #dups.groups },
      tab = "analysis",
      atool = "duplicates",
    }
  end

  local errors, warnings = 0, 0
  for _, f in ipairs(findings or {}) do
    if f.severity == "error" then
      errors = errors + 1
    elseif f.severity == "warn" then
      warnings = warnings + 1
    end
  end
  out[#out + 1] = {
    id = "drift-errors",
    weight = 100,
    value = errors,
    unit = "count",
    good_when = "low",
    good_key = "report.quicks.drift-errors.good",
    bad_key = "report.quicks.drift-errors.bad",
    basis_key = "report.quicks.drift-errors.basis",
    tab = "notes",
  }
  out[#out + 1] = {
    id = "drift-warnings",
    weight = 50,
    value = warnings,
    unit = "count",
    good_when = "low",
    good_key = "report.quicks.drift-warnings.good",
    bad_key = "report.quicks.drift-warnings.bad",
    basis_key = "report.quicks.drift-warnings.basis",
    tab = "notes",
  }

  if #deprecated > 0 then
    out[#out + 1] = {
      id = "deprecated",
      weight = 45,
      value = #deprecated,
      unit = "count",
      good_when = "low",
      good_key = "report.quicks.deprecated.good",
      bad_key = "report.quicks.deprecated.bad",
      basis_key = "report.quicks.deprecated.basis",
      tab = "index",
      evidence = bounded(deprecated),
    }
  end

  -- `FIX`-family markers: `-- FIXME:`, `// BUG:`, `# ISSUE:`.
  --
  -- **Counted, never gated.** This was the open question the entry in
  -- `WORKPLAN.md` refused to answer without an argument, and the argument is
  -- the line between a measurement and a claim. Every finding `check.lua`
  -- produces is something this tool *found* by comparing documentation to
  -- reality; a `BUG:` marker contradicts nothing, it is the author stating a
  -- fact about their own code, and it is almost certainly true. Failing
  -- `:DocMap check` on one would mix the two kinds in one list and, worse,
  -- fail the repository that wrote the defect down while passing the one
  -- that kept quiet about it. So: a sentence on the dashboard, with `basis`
  -- saying whose sentence it is, and no severity anywhere.
  --
  -- **Only the `FIX` family**, not every marker. `TODO`, `HACK` and `PERF`
  -- are work the author scheduled; `FIX`/`FIXME`/`BUG`/`FIXIT`/`ISSUE` is
  -- the one keyword group whose `sub` in `core/markers.lua` says the code is
  -- wrong *now*. The rest stay in the Notes tab, where they already are.
  --
  -- **Separate from `todos` above**, which counts `@todo`/`@bug` annotations
  -- on functions. Two different measurements over two different things --
  -- annotations at a doc block, markers at a line -- and adding them would
  -- produce one number that answers neither question.
  -- The count is of markers; the evidence is of files. Three `BUG:` in one
  -- module is three defects and one thing to open, and a mark list that
  -- named it three times would spend the `MAX_EVIDENCE` budget saying the
  -- same word.
  local recorded, recorded_files = 0, {}
  for _, id in ipairs(ir.order or {}) do
    local node = ir.nodes[id]
    local named = false
    -- `markers` is absent throughout an artifact written before schema 4,
    -- which is not the same fact as "this tree has none" -- an older map
    -- contributes nothing here rather than a confident zero.
    for _, m in ipairs((node and node.markers) or {}) do
      if m.kind == "FIX" then
        recorded = recorded + 1
        if not named then
          recorded_files[#recorded_files + 1] = id
          named = true
        end
      end
    end
  end
  if recorded > 0 then
    out[#out + 1] = {
      id = "recorded-defects",
      weight = 55,
      value = recorded,
      unit = "count",
      good_when = "low",
      good_key = "report.quicks.recorded-defects.good",
      bad_key = "report.quicks.recorded-defects.bad",
      basis_key = "report.quicks.recorded-defects.basis",
      tab = "notes",
      evidence = bounded(recorded_files),
    }
  end

  if todos > 0 then
    out[#out + 1] = {
      id = "todos",
      weight = 25,
      value = todos,
      unit = "count",
      good_when = "low",
      good_key = "report.quicks.todos.good",
      bad_key = "report.quicks.todos.bad",
      basis_key = "report.quicks.todos.basis",
      tab = "notes",
    }
  end

  return out
end

-- ---------------------------------------------------------------------------
-- Judging
-- ---------------------------------------------------------------------------

---Turn one probe into a verdict, or `nil` when it lands between the two cut
---points — the "unremarkable" band, which is most of a healthy tree and has
---nothing worth a sentence.
---@param p Docmap.Quicks.Probe
---@param th table
---@return Docmap.Quick?
local function judge(p, th)
  local t = th[(p.id:gsub("%-", "_"))]
  if not t then
    return nil
  end

  local polarity, distance
  if p.good_when == "high" then
    if p.value >= t.good then
      polarity, distance = "good", p.value - t.good
    elseif p.value < t.bad then
      polarity, distance = "bad", t.bad - p.value
    end
  else
    if p.value <= t.good then
      polarity, distance = "good", t.good - p.value
    elseif p.value >= t.bad then
      polarity, distance = "bad", p.value - t.bad
    end
  end

  if not polarity then
    return nil
  end

  -- `%s`/`tostring` on a number is host-Lua-specific: LuaJIT renders an
  -- integral float as `100`, PUC Lua 5.3+ as `100.0`. That leaked into the
  -- byte-compared artifact as `"detail":"100.0% — 85 of 85"`, which is the
  -- same defect `core/json.lua` fixes for *values* — this is the second
  -- place it surfaces, because these details are pre-formatted strings
  -- rather than numbers the encoder ever sees. `%.14g` renders an integral
  -- value without a fractional part and a real one with it, matching what
  -- LuaJIT's `tostring` produced here.
  ---@param n number
  ---@return string
  local function numstr(n)
    return (("%.14g"):format(n))
  end

  -- The sentences are said from the catalog (`report.quicks.*`), in English: the page is one artifact for every
  -- language and speaks them again from `key`, `basis_key` and `params` in the reader's (docs/i18n.md).
  local detail
  if p.unit == "percent" and p.total then
    detail = i18n.t(
      "report.quicks.detail.share",
      { percent = numstr(p.value), n = p.n, total = p.total },
      i18n.SOURCE
    )
  elseif p.unit == "percent" then
    detail = i18n.t("report.quicks.detail.percent", { percent = numstr(p.value) }, i18n.SOURCE)
  else
    detail = numstr(p.value)
  end
  local key = polarity == "good" and p.good_key or p.bad_key

  ---@type Docmap.Quick
  return {
    id = p.id,
    polarity = polarity,
    value = p.value,
    unit = p.unit,
    -- The two numbers `detail` renders. Carried in their own right because
    -- the artifact keeps the data and drops the sentence: without these,
    -- stripping `detail` would take "45 of 72" out of `module_map.json`
    -- along with the English, and that is a fact about the repository
    -- rather than a phrasing of it.
    n = p.n,
    total = p.total,
    detail = detail,
    headline = i18n.t(key, p.params, i18n.SOURCE),
    basis = i18n.t(p.basis_key, p.params, i18n.SOURCE),
    key = key,
    basis_key = p.basis_key,
    params = p.params,
    weight = p.weight,
    distance = distance,
    tab = p.tab,
    atool = p.atool,
    evidence = (polarity == "bad" and p.evidence and #p.evidence > 0) and p.evidence or nil,
  }
end

---@param a Docmap.Quick
---@param b Docmap.Quick
---@return boolean
local function rank(a, b)
  if a.weight ~= b.weight then
    return a.weight > b.weight
  end
  if a.distance ~= b.distance then
    return a.distance > b.distance
  end
  return a.id < b.id
end

---Verdicts over `ir`, split by polarity and capped.
---
---Pure: an IR and a finding list in, a table out. No filesystem, no git, no
---editor — the same contract `coverage`, `doccoverage` and `duplicates` keep,
---and the reason this can be called from the renderer, the CLI and a spec
---alike.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]?
---@param opts Docmap.Opts?
---@return Docmap.Quicks.Result
function M.compute(ir, findings, opts)
  local qopts = (opts and opts.quicks) or {}

  -- Same guard shape as `docs.lua`'s `context_max`/`refs_per_entity` and
  -- 19ef5f3's other sites: a wrong-typed or non-positive
  -- `qopts.limit_good`/`qopts.limit_bad` (a string, `0`, a negative number
  -- from a typo'd config) must fall back to the real default rather than
  -- reach `math.min` below as-is -- `math.min(n, #list)` throws on a
  -- non-number instead of silently misbehaving, which is worse, not better.
  local limit_good = (type(qopts.limit_good) == "number" and qopts.limit_good > 0)
      and qopts.limit_good
    or M.DEFAULT_LIMIT
  local limit_bad = (type(qopts.limit_bad) == "number" and qopts.limit_bad > 0) and qopts.limit_bad
    or M.DEFAULT_LIMIT

  -- `qopts.thresholds` is merged into the defaults with
  -- `vim.tbl_deep_extend`, which throws on a non-table third argument
  -- instead of ignoring it -- a wrong-typed `thresholds` (a string from a
  -- typo'd config) must degrade to the defaults untouched rather than crash
  -- every call to `compute`.
  local thresholds_opt = type(qopts.thresholds) == "table" and qopts.thresholds or {}
  local th = vim.tbl_deep_extend("force", {}, M.DEFAULT_THRESHOLDS, thresholds_opt)

  local good, bad = {}, {}
  for _, p in ipairs(probes(ir, findings or {})) do
    local q = judge(p, th)
    if q then
      local bucket = q.polarity == "good" and good or bad
      bucket[#bucket + 1] = q
    end
  end

  table.sort(good, rank)
  table.sort(bad, rank)

  ---@param list Docmap.Quick[]
  ---@param n integer
  ---@return Docmap.Quick[]
  local function take(list, n)
    local out = {}
    for i = 1, math.min(n, #list) do
      out[i] = list[i]
    end
    return out
  end

  return {
    good = take(good, limit_good),
    bad = take(bad, limit_bad),
    -- Counts *before* the cap, so the page can say "3 of 7 shown" rather than
    -- implying the capped list is everything there was.
    total_good = #good,
    total_bad = #bad,
  }
end

return M
