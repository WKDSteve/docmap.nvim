---@module 'docmap'
--- docmap.nvim: generated module map. Scans an annotated Lua tree,
--- builds an intermediate representation, checks it for documentation drift,
--- and renders it.
---
--- Nothing here is tied to one repository — `opts.root`/`opts.source` point it
--- at any tree whose files carry `---@module`, so a plugin generates its own
--- map with the same code. Nothing below hardcodes a module prefix, a
--- directory layout or a repo URL. (It grew inside `lib.nvim` as
--- `lib.nvim.docmap`; extracting it changed the module path and the command
--- names, not the pipeline.)
---
--- Pipeline:
---   scan       → Docmap.IR          (filesystem walk + header parse)
---   luals      → merges into the IR     (opt-in: @class/@alias detail, type edges)
---   check      → Docmap.Finding[]   (drift between docs and reality)
---   render     → html / mermaid / markdown / json
---
--- The IR is the contract between the halves: renderers never touch the
--- filesystem, and the scanner never knows what will be drawn.
---
--- Two ways to drive the pipeline:
---   generate(opts)  — one-shot: scan, check, render, write to opts.out_dir.
---                      What :DocMap and the CI/hook CLI use.
---   install(opts)   — live: keeps a scanned IR in memory, optionally
---                      rescanning on save, with subscribers. What another
---                      plugin's source code reaches for instead of parsing
---                      module_map.json off disk.
---
--- `M.cli` is the `--check`/`--full` entry point `scripts/gen_map.lua` and
--- `scripts/hooks/pre-commit` both call through — see cli.lua.
---
--- Usage:
---   require("docmap").setup({})            -- register :DocMap/:DocBrowse
---   require("docmap").generate({
---     root = "/path/to/repo",
---     source = "lua/myplugin",
---     title = "myplugin.nvim",
---     repo_url = "https://github.com/user/repo",
---   })
---
--- See @types/init.lua for Docmap.*.

require("docmap.@types")

local scan = require("docmap.core.scan")
local check = require("docmap.core.check")
local mkdirp = require("lib.nvim.fs.mkdirp")
local json = require("docmap.core.json")

local M = {}

M.scan = scan.scan
M.parse_header = scan.parse_header
M.check = check.run
M.tally = check.tally

---Reject a malformed options table at the published boundary.
---
---Only here, not on every function in the tree. Inside the pipeline LuaLS
---already catches a wrong argument from the annotations, and asserts on 270
---internal functions would be noise that never fires. What LuaLS cannot see is
---a caller *outside* this repository — a plugin passing its own table, a
---script, a `:lua` line — and there the difference is between a message that
---names the mistake and an "attempt to index a nil value" three frames deep in
---a scanner.
---@param opts any
---@param where string Function name, for the message.
---@raises string When `opts` is not a table with a non-empty string `root`.
local function assert_opts(opts, where)
  assert(type(opts) == "table", where .. ": opts must be a table, got " .. type(opts))
  assert(
    type(opts.root) == "string" and opts.root ~= "",
    where .. ": opts.root is required (absolute path to the repository root)"
  )
end

---The body of `scan_full`, run inside its parse-cache scope.
---@param opts Docmap.Opts
---@param enriched { doc_json: table?, err: string? }? What `scan_full_async` already got from LuaLS; without
---it the pass runs here, and the scan waits for it.
---@return Docmap.IR
---@return Docmap.Finding[]
local function scan_full_body(opts, enriched)
  -- Instrumentation, off unless `opts.debug`. Attached to the IR rather than
  -- returned as a third value: every caller of `scan_full` would otherwise
  -- have to thread a value it mostly ignores, and `install()`'s rescan would
  -- have to invent somewhere to put it. `ir.timing` is read by
  -- `bindings/usrcmds/generate.lua` and by nothing on the render path — it is
  -- deliberately **not** serialised into the artifact, because a duration is
  -- different on every machine and `--check` byte-compares.
  local timing = require("docmap.core.timing")
  local t = timing.new(opts.debug)

  local ir = timing.measure(t, "scan", function()
    return M.scan(opts)
  end)
  ir.timing = t
  ir.edges = ir.edges or {}

  -- Always runs, even with no opts.tag_files: `tagfiles.resolve` sets
  -- `ir.tag_links = {}` unconditionally, so the field's presence (vs. the
  -- LuaLS-enrichment fields, which stay nil when never run) is not itself a
  -- signal — checking `next(opts.tag_files or {})` is what a caller wanting
  -- to know "was this configured" should do.
  timing.stage(t, "tagfiles", function()
    require("docmap.core.tagfiles").resolve(ir, opts)
  end)

  -- Must run after tagfiles above: it extends the same ir.tag_links table
  -- and deliberately never overwrites an entry tagfiles already set — see
  -- core/external_repos.lua's own header for why a local project's own map
  -- wins over a guessed GitHub URL for the same module. Same "always runs,
  -- no-op when unconfigured" shape as tagfiles.
  timing.stage(t, "external_repos", function()
    require("docmap.core.external_repos").resolve(ir, opts)
  end)

  -- Same reasoning: cheap, local, no reason to gate behind a flag. A
  -- missing opts.tests_dir just leaves every fn.tested false, same as a
  -- tree with no tag_files leaves every requires_external unresolved.
  timing.stage(t, "coverage", function()
    require("docmap.core.coverage").resolve(ir, opts)
  end)

  -- Same reasoning again: `fn.documented` is what the Analysis tab's
  -- Documentation panel reads to build a per-module breakdown without
  -- reimplementing `doccoverage.is_documented` in JS.
  timing.stage(t, "doccoverage", function()
    require("docmap.core.doccoverage").resolve(ir)
  end)

  -- Grouped here rather than in JS, unlike the fan-in/fan-out panel: that one
  -- aggregates data already serialised, this one groups by `fn.shape`, which
  -- only `functions.lua` can produce because only the scan holds the parse
  -- tree. Cheap — one pass and a sort over what is already in memory.
  ir.duplicates = timing.measure(t, "duplicates", function()
    return require("docmap.core.duplicates").resolve(ir)
  end)

  -- The prose half of the same tree: which `.md` file mentions which module
  -- or function. Runs unconditionally for the same reason coverage and
  -- doccoverage do — it is local, cheap, and a tree with no documentation
  -- files simply produces an empty corpus, which is a real answer rather
  -- than a missing one.
  timing.stage(t, "docs", function()
    require("docmap.core.docs").resolve_all(ir, opts)
  end)

  -- This repo's own `lib.nvim.deps` manifest, as declared — never as probed.
  -- Runs unconditionally, same reasoning as `docs` above: one file read (two
  -- at most), and a repo with neither `docs/install.json` nor
  -- `docs/INSTALL.md` simply leaves `ir.tools` nil, same as `ir.quicks`
  -- leaving fields nil is itself a real answer. Presence on this host is
  -- deliberately never resolved here — see `core/tools.lua`'s header for why
  -- that would break `--check`.
  ir.tools = timing.measure(t, "tools", function()
    return require("docmap.core.tools").resolve(opts.root, opts.install_dir)
  end)

  -- This repo's own docs/FEATURES/ folder, same posture as docs/tools above:
  -- one directory listing plus a handful of file reads, a repo with none
  -- simply leaves ir.features nil. See core/features.lua and
  -- docs/features_format.md.
  ir.features = timing.measure(t, "features", function()
    local features = require("docmap.core.features")
    -- `index` reads the `Module:` bullets backwards (which features name this
    -- module or function); it needs the finished tree, which is why it runs
    -- here and not inside `resolve`.
    return features.index(features.resolve(opts.root, opts.features_dir), ir, opts.root)
  end)

  -- The hand-verified ledger, same posture as `features`/`tools` above: a
  -- directory listing plus a few file reads, and a repo without one simply
  -- leaves `ir.checklist` nil. Only the *ledger* is resolved here — the
  -- "changed since verified" verdict needs git and would make the committed
  -- artifact invalidate itself, so it is computed live by `:DocMap checklist`
  -- and the serve tier instead. See core/checklist.lua.
  ir.checklist = timing.measure(t, "checklist", function()
    return require("docmap.core.checklist").resolve(opts.root, opts.checklist_dir)
  end)

  -- Opt-in (`opts.spec_state`): which modules have specs and how the last run
  -- of them ended. Never part of the committed artifact (`to_json` does not
  -- carry it: the last status differs per machine and run), only of the page
  -- and the markdown rendered from this very IR. A failure here leaves the
  -- field unset, so the rest of the map is exactly what it would have been.
  if opts.spec_state then
    timing.stage(t, "spec_state", function()
      local ok, state = pcall(function()
        return require("docmap.testing").spec_state({
          root = opts.root,
          ir = ir,
          tests_dir = opts.tests_dir,
          spec_roots = opts.spec_roots,
          status_file = opts.spec_state_file,
        })
      end)
      if ok and type(state) == "table" then
        ir.spec_state = state
      end
    end)
  end

  -- Opt-in (`opts.patterns`), one detector scan over the repository; see core/patterns.lua. Not for the editor's
  -- live rescans (registry.lua turns it off), because it costs seconds on a large tree.
  if opts.patterns then
    timing.stage(t, "patterns", function()
      require("docmap.core.patterns").resolve(ir, opts)
    end)
  end

  local luals_err
  if opts.luals then
    -- The standalone engine is packed without it (scripts/manifest_rules.lua).
    local found, luals = pcall(require, "docmap.core.luals")
    local doc_json, err = nil, tostring(luals):match("^[^\n]*")
    if not found and err:find("module 'docmap.core.luals' not found", 1, true) then
      err = "the standalone engine has no LuaLS support. For the type details run `:DocMap full` in Neovim; "
        .. "without them, leave out `--full` and `luals` in .docmap.json"
    end
    if found then
      if enriched then
        doc_json, err = enriched.doc_json, enriched.err
      else
        -- LuaLS is given one directory, so a multi-root tree gets the
        -- repository root rather than an arbitrary third of itself.
        doc_json, err = luals.run(
          opts.root,
          require("docmap.config").primary_source(opts) or ".",
          { timeout_ms = opts.luals_timeout_ms }
        )
      end
    end
    if doc_json then
      luals.merge(ir, doc_json, require("docmap.config").primary_source(opts) or ".")
    else
      -- Enrichment failing is not a reason to fail the whole scan — everything
      -- scan() produced is still valid. Surface it as a finding instead of
      -- letting it vanish silently.
      luals_err = err
    end
  end

  local findings = timing.measure(t, "check", function()
    return M.check(ir, opts)
  end)
  if luals_err then
    table.insert(findings, 1, {
      severity = "info",
      check = "luals-unavailable",
      node = nil,
      message = "opts.luals was set but enrichment did not run: " .. tostring(luals_err),
    })
  end

  -- Last, and it has to be: alone among the derived tables, this one reads the
  -- *findings* as well as the IR — "the map has drifted" is one of the
  -- verdicts, and drift is not knowable until `check` has run. Attached to the
  -- IR rather than returned as a third value, for the same reason `timing` is:
  -- every caller would otherwise thread a value most of them ignore, and
  -- `install()`'s rescan would need somewhere to put it.
  ir.quicks = timing.measure(t, "quicks", function()
    return require("docmap.core.quicks").compute(ir, findings, opts)
  end)

  return ir, findings
end

---`scan_full_body` inside the scopes it needs.
---
---Runs inside a `core/ts_parse` scope: `markers` reuses the tree `functions`
---just parsed for the same module instead of parsing it a second time.
---@param opts Docmap.Opts
---@param enriched { doc_json: table?, err: string? }?
---@return Docmap.IR
---@return Docmap.Finding[]
local function scan_scoped(opts, enriched)
  local ir, findings
  -- The extraction cache stays open past `scan`: `coverage` and `check` read the spec files through it.
  require("docmap.core.scan_cache").scoped(function()
    require("docmap.core.ts_parse").scoped(function()
      ir, findings = scan_full_body(opts, enriched)
    end)
  end)
  return ir, findings
end

---`scan()` + optional LuaLS merge (`opts.luals`) + `check()`, in one call.
---The shared step `generate()` and `install()`'s rescan both build on, so the
---enrichment wiring exists in exactly one place rather than being repeated at
---every entry point that needs a fully-formed IR.
---
---Synchronous, also with `opts.luals`: it returns when lua-language-server has
---answered. An editor command that must not hold up typing takes
---`scan_full_async`.
---@param opts Docmap.Opts
---@return Docmap.IR
---@return Docmap.Finding[]
---@raises string When `opts.root` is missing, or `opts.source` names a directory that does not exist (from `scan`).
function M.scan_full(opts)
  assert_opts(opts, "docmap.scan_full")
  return scan_scoped(opts)
end

---`scan_full` for a running editor: returns at once and answers from a callback.
---
---Only the wait for lua-language-server moves off the caller. The scan itself
---runs in one piece when the answer is there, so it sees the tree as it is
---then. Without `opts.luals` there is nothing to wait for, and the scan runs on
---the next tick of the main loop.
---@param opts Docmap.Opts
---@param on_done fun(ir: Docmap.IR?, findings: Docmap.Finding[]?, err: string?) Called once, on the main loop,
---never before this function returned. `err` is set instead of `ir` when the scan raised.
---@raises string When `opts.root` is missing.
function M.scan_full_async(opts, on_done)
  assert_opts(opts, "docmap.scan_full_async")

  ---@param enriched { doc_json: table?, err: string? }?
  local function finish(enriched)
    local ok, ir, findings = pcall(scan_scoped, opts, enriched)
    if ok then
      on_done(ir, findings)
    else
      on_done(nil, nil, tostring(ir))
    end
  end

  -- Without the module (the standalone engine) `scan_full_body` says so itself.
  local found, luals = pcall(require, "docmap.core.luals")
  if not (opts.luals and found) then
    vim.schedule(function()
      finish(nil)
    end)
    return
  end

  luals.run_async(
    opts.root,
    require("docmap.config").primary_source(opts) or ".",
    { timeout_ms = opts.luals_timeout_ms },
    function(doc_json, err)
      finish({ doc_json = doc_json, err = err })
    end
  )
end

---A table that requires `modname` on the first field access and forwards every field to it, so a heavy
---module stays unloaded until somebody uses it (the generate/check path needs none of these).
---@param modname string
---@return table
local function lazy(modname)
  return setmetatable({}, {
    __index = function(_, k)
      return require(modname)[k]
    end,
  })
end

--- The editor-side map navigator (`:DocBrowse`). Lazily required: nothing
--- on the generate/check path needs it. Opening it needs ui.nvim; without that `open()` says so and answers false.
M.browse = lazy("docmap.editor.browse")

--- Structural diff between two maps. Lazily required: pure, and nothing on
--- the generate/check path needs it.
M.diff = lazy("docmap.core.diff")

--- The `--check`/`--full` CLI entry point, as a callable module rather than a
--- script — see cli.lua. Lazily required: only the CLI wrapper and hooks need
--- it, not `:DocMap` or `install()`.
M.cli = lazy("docmap.core.cli")

--- Where a diff radiates to: changed lines -> functions -> callers. Lazily
--- required for the same reason as `diff`: pure, and nothing on the
--- generate/check path needs it.
M.history = lazy("docmap.core.history")

--- Which specs does a change touch, and which modules have specs: the
--- provider side of the affected-selection contract for a test runner (see
--- `docs/testing-contract.md`). Lazily required: it shells out to git and reads
--- spec files, which nothing on the generate/check path does by default.
M.testing = lazy("docmap.testing")

--- `generate()` for a *list* of projects, one real headless Neovim
--- subprocess per project — see editor/generate_all.lua's own header for
--- why a subprocess and why no usercmd is registered here. Lazily
--- required: nothing on the single-project generate/check/install path
--- needs it.
M.generate_all = lazy("docmap.editor.generate_all")

M.render = {
  html = function(...)
    return require("docmap.core.render.html")(...)
  end,
  mermaid = function(...)
    return require("docmap.core.render.mermaid")(...)
  end,
  mermaid_deps = function(...)
    return require("docmap.core.render.mermaid").render_deps(...)
  end,
  markdown = function(...)
    return require("docmap.core.render.markdown")(...)
  end,
  mdview = function(...)
    return require("docmap.core.render.mdview")(...)
  end,
  dot = function(...)
    return require("docmap.core.render.dot")(...)
  end,
  badge = function(...)
    return require("docmap.core.render.badge").render(...)
  end,
  sarif = function(...)
    return require("docmap.core.render.sarif").render(...)
  end,
}

---`ir.quicks` as the artifact carries it: the numbers, without the three
---strings that phrase them.
---
---**`headline`, `basis` and `detail` are interface text, not repository
---data.** Everything else `module_map.json` holds describes the tree — a
---module summary is the *subject*, and `I18N.md` rule 2.4 is explicit that
---the subject is never translated. These three are the tool talking about
---the tree in English, and measured over this repository's own artifact
---they are the only such sentences in it: 820 of the English sentences in
---`module_map.json` are node summaries, 118 more are the repository's own
---docs and features, and exactly 10 are these.
---
---They stay on the *page*, which builds its own payload — the same split
---`glossaries` and `marker_kinds` already take, and for the same stated
---reason: the artifact is byte-deterministic and describes the repository,
---while the renderer's own vocabulary rides along with the renderer.
---Nothing is lost by dropping them here, because `n` and `total` now travel
---beside `value`, so a consumer can phrase "45 of 72" in its own language
---instead of receiving it in English.
---`key`, `basis_key` and `params` go with them: they are how the page says the same three sentences in the
---reader's language (`report.quicks.*` in the catalog), and the page builds its own payload.
local PAGE_ONLY_QUICK_FIELDS =
  { headline = true, basis = true, detail = true, key = true, basis_key = true, params = true }

---@param quicks Docmap.Quicks.Result?
---@return table
local function strip_quicks_prose(quicks)
  local out = { good = {}, bad = {}, total_good = 0, total_bad = 0 }
  if not quicks then
    return out
  end
  out.total_good = quicks.total_good or 0
  out.total_bad = quicks.total_bad or 0
  for _, bucket in ipairs({ "good", "bad" }) do
    for i, q in ipairs(quicks[bucket] or {}) do
      local copy = {}
      for k, v in pairs(q) do
        if not PAGE_ONLY_QUICK_FIELDS[k] then
          copy[k] = v
        end
      end
      out[bucket][i] = copy
    end
  end
  return out
end

---Serialize the IR deterministically: nodes in `ir.order`, object keys in a
---fixed sequence, and every nested value through `docmap.json` rather than
---`vim.json.encode`, whose key order is unspecified.
---@param ir Docmap.IR
---@return string
function M.to_json(ir)
  local out = {}
  local function put(s)
    out[#out + 1] = s
  end
  local function str(s)
    return json.encode(s or "")
  end

  put('{\n  "meta": ')
  put(json.encode(ir.meta))
  put(',\n  "root": ' .. str(ir.root))
  put(',\n  "nodes": [\n')

  for i, id in ipairs(ir.order) do
    local n = ir.nodes[id]
    local fields = {
      '"id": ' .. str(n.id),
      '"kind": ' .. str(n.kind),
      '"name": ' .. str(n.name),
      '"path": ' .. str(n.path),
      -- Added with schema 3. Found missing here by measurement, not by
      -- reading: the scan set it on every node and the artifact reported
      -- `null` for all hundred of them, because this field list and
      -- `Docmap.Node` are maintained separately by hand. That is the
      -- fifth time this exact trap has caught a field (see
      -- `core/render/html.lua`'s own payload comment for the previous four)
      -- and it is what `IDEAS.md` section 9's payload-contract test exists
      -- to end.
      '"language": ' .. (n.language and str(n.language) or "null"),
      '"source": ' .. (n.source and str(n.source) or "null"),
      '"module": ' .. (n.module and str(n.module) or "null"),
      '"summary": ' .. str(n.summary),
      '"body": ' .. str(n.body),
      '"readme": ' .. (n.readme and str(n.readme) or "null"),
      '"types": ' .. json.encode(n.types),
      '"types_detail": ' .. (n.types_detail and json.encode(n.types_detail) or "null"),
      '"functions": ' .. json.encode(n.functions),
      -- Lua files only (core/classes.lua): `null` means "not read for this language", `[]` "read, none found".
      '"classes": ' .. (n.classes and (#n.classes > 0 and json.encode(n.classes) or "[]") or "null"),
      '"plugins": ' .. json.encode(n.plugins),
      -- Emitted unconditionally, like `plugins` above rather than like the
      -- `#x > 0 and ... or "[]"` fields below: a cold consumer has to be able
      -- to tell "this artifact predates bindings extraction" from "this tree
      -- registers none", and an always-present key is the only thing that
      -- distinguishes them. `bindings_explorer.source` in the author's own
      -- config relies on exactly that difference to report a stale artifact
      -- instead of silently claiming zero bindings.
      '"bindings": ' .. json.encode(n.bindings or {}),
      -- The sixth field this list has been caught missing, and the first
      -- found by measuring rather than by someone opening the page: the
      -- scanner has extracted route registrations since `core/endpoints.lua`
      -- shipped, the *page* shows them (it encodes node tables wholesale),
      -- and `module_map.json` carried none -- so `--check` could not see
      -- endpoint drift at all, and every consumer reading the artifact
      -- rather than the page saw a tree with no routes in it. Emitted
      -- unconditionally for the same reason `bindings` above is.
      '"endpoints": ' .. json.encode(n.endpoints or {}),
      -- The seventh candidate for this list, and the first that was a
      -- failing test instead of a discovery: `artifact_contract_spec.lua`
      -- named it before the page ever rendered one. Unconditional for the
      -- same reason as its two neighbours -- an empty array is "this file
      -- has no markers", an absent key is "this artifact predates marker
      -- scanning", and the Notes tab shows very different things for the
      -- two.
      '"markers": ' .. json.encode(n.markers or {}),
      -- Present only when `opts.patterns` ran (core/patterns.lua): absent means "not scanned", an empty array
      -- "scanned, nothing found". Emitted as null when absent, like `language` above (a null key is read back as absent).
      '"patterns": ' .. (n.patterns and json.encode(n.patterns) or "null"),
      '"export": ' .. (n.export and str(n.export) or "null"),
      '"parent": ' .. (n.parent and str(n.parent) or "null"),
      '"depth": ' .. tostring(n.depth),
      '"children": ' .. (#n.children > 0 and json.encode(n.children) or "[]"),
      -- The unresolved `requires_raw`/`calls_raw` stay out of the artifact on
      -- purpose: they are scratch input to the graph stages, already fully
      -- represented by `ir.edges`, and serializing them would roughly double
      -- the file to say the same thing twice.
      '"requires": ' .. (#n.requires > 0 and json.encode(n.requires) or "[]"),
      '"required_by": ' .. (#n.required_by > 0 and json.encode(n.required_by) or "[]"),
      '"requires_external": '
        .. (#n.requires_external > 0 and json.encode(n.requires_external) or "[]"),
      -- Same "empty array, not left off" rule as requires_external right
      -- above it, for the same reason: this is a per-node field the
      -- generated page's own Deps view reads directly, and an absent key
      -- reads as "never computed" where an empty array correctly reads as
      -- "computed, nothing found".
      '"calls_external": ' .. (#n.calls_external > 0 and json.encode(n.calls_external) or "[]"),
      '"symbols": ' .. json.encode(n.symbols),
      '"stats": ' .. json.encode(n.stats),
    }
    put("    {" .. table.concat(fields, ", ") .. "}")
    put(i < #ir.order and ",\n" or "\n")
  end

  put('  ],\n  "edges": ')
  put(json.encode(ir.edges or {}))
  put(',\n  "tag_links": ')
  put(json.encode(ir.tag_links or {}))
  -- Derived, and carried anyway: the grouping needs `fn.shape`, which exists
  -- only while the parse tree does, so a page reading the artifact could not
  -- redo it. Same reason `stats` is serialised rather than recomputed in JS.
  put(',\n  "duplicates": ')
  put(json.encode(ir.duplicates or { groups = {}, functions = 0, considered = 0, min_size = 0 }))
  -- Carried for the same reason `duplicates` is: the page has no filesystem
  -- to re-read `.md` files from, so a reference index it could rebuild
  -- itself does not exist. Bounded at the source — `docs.lua` caps both the
  -- stored context length and the references kept per entity — rather than
  -- trimmed here, so what the check reasons about and what the page shows
  -- are the same data.
  put(',\n  "docs": ')
  put(json.encode(ir.docs or { files = {}, refs = {}, missing = {} }))
  -- Carried rather than left for a consumer to recompute, and here the reason
  -- is not "the page cannot rebuild it" — it could — but that `quicks` reads
  -- the *findings*, which this artifact does not carry. Recomputed from
  -- `module_map.json` alone it would silently lose the drift verdicts and
  -- report a cleaner tree than the one that was scanned.
  put(',\n  "quicks": ')
  put(json.encode(strip_quicks_prose(ir.quicks)))
  -- Unlike duplicates/docs/quicks above, `nil` here is not "scan_full didn't
  -- run yet" — it is the real, common answer "this repo ships no
  -- lib.nvim.deps manifest" / "no docs/FEATURES/ folder", and `json.encode`
  -- turns a bare Lua `nil` into JSON `null` on its own, which is exactly
  -- the falsy value the Tools/Features renderers already check for. No
  -- default-shape fallback, unlike the three above, because there is no
  -- "ran but found nothing" shape to distinguish from "did not run" here —
  -- both core/tools.lua and core/features.lua always run, unconditionally.
  put(',\n  "tools": ')
  put(json.encode(ir.tools))
  put(',\n  "features": ')
  put(json.encode(ir.features))
  -- Same shape and same reasoning as tools/features directly above. Only the
  -- ledger is serialized — every staleness field is deliberately absent,
  -- because it is derived from `git log` and a byte-compared artifact cannot
  -- carry git data without invalidating itself. See core/checklist.lua.
  put(',\n  "checklist": ')
  put(json.encode(ir.checklist))
  put("\n}\n")
  return table.concat(out)
end

---Reject an `out_dir` that would write outside `root`, rather than trust it.
---
---`opts.out_dir` is repository input — `config/file.lua`'s `REPO_KEYS.out_dir`
---lets a cloned tree's own `.docmap.json` set it — and `write_artifacts` below
---used to paste it straight onto `root` with no check at all: a value like
---`"../../../../.config/nvim/lua"` made `mkdirp` create that tree and wrote
---the generated artifacts into it, outside the repository, just from running
---`:DocMap` in an untrusted checkout.
---
---Extracted to `core/safe_out_dir.lua` (SEC-42) — `editor/serve.lua`'s static
---route pastes the same `opts.out_dir` onto `root` to build a path and needs
---the identical whitelist, not a second copy of it. See that module for the
---whitelist-vs-blacklist reasoning.
local safe_out_dir = require("docmap.core.safe_out_dir")

---Put `content` into `path` and say whether all of it arrived: a full disk fails at the write, or only at the
---flush of `close`.
---@param path string
---@param content string
---@return boolean ok
---@return string? err
local function put_file(path, content)
  local fd, ferr = io.open(path, "wb")
  if not fd then
    return false, ferr
  end
  local wrote, werr = fd:write(content)
  local closed, cerr = fd:close()
  if not wrote or not closed then
    return false, tostring(werr or cerr)
  end
  return true
end

---Write `content` to `path`, creating parent directories. Written beside the file first and moved over it, so a
---write that fails leaves the file that was there as it was.
---@param path string
---@param content string
---@return boolean ok
---@return string? err
local function write(path, content)
  local ok, err = mkdirp(vim.fs.dirname(path))
  if not ok then
    return false, err
  end
  local uv = vim.uv or vim.loop
  local tmp = ("%s.%d.tmp"):format(path, uv.os_getpid())
  -- removes a link planted under that name, not what it leads to
  pcall(uv.fs_unlink, tmp)
  local put, perr = put_file(tmp, content)
  if not put then
    pcall(uv.fs_unlink, tmp)
    return false, perr
  end
  if uv.fs_rename(tmp, path) then
    return true
  end
  -- Windows does not move a file over one that another program holds open: write it in place then.
  pcall(uv.fs_unlink, tmp)
  return put_file(path, content)
end

---@private For `scripts/gen_map.lua`, which writes a doc page beside the map.
M._write_file = write

---Render and write `module_map.json`/`index.html`/`overview.md` into
---`opts.out_dir` for an already-scanned `ir`/`findings` pair. Split out of
---`generate()` so a caller that already has a fresh IR (e.g. `:DocMap full`,
---which scans through a registry handle to also update its cached IR) does
---not have to scan a second time just to get the artifacts written.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
---@return string[] written Repo-relative paths of the files written
---@return string? notice Set when the map there came from a newer docmap than this one and was changed.
---@raises string When `opts.root` is missing, `opts.out_dir` is not a safe relative path, or a file under it cannot be written.
function M.write_artifacts(ir, findings, opts)
  assert_opts(opts, "docmap.write_artifacts")
  assert(
    type(ir) == "table" and type(ir.order) == "table",
    "docmap.write_artifacts: ir must be a scanned Docmap.IR"
  )
  local root = opts.root:gsub("\\", "/"):gsub("/+$", "")
  local out_dir = safe_out_dir(opts.out_dir)
  if not out_dir then
    error(
      require("docmap.core.i18n").t("report.refuse.out-dir", { path = tostring(opts.out_dir) }),
      0
    )
  end
  local written = {}

  -- Who made the map that is there (`core/generator.lua`). If this run would write the same page and the same
  -- json, its stamp stays: an engine update alone changes no committed byte. Otherwise the stamp is this one's.
  local generator = require("docmap.core.generator")
  local safe_fs = require("docmap.core.safe_fs")
  local mine = generator.stamp()
  local function there(name)
    local text, kind = safe_fs.read(root, root .. "/" .. out_dir .. "/" .. name)
    return kind ~= "refused" and text or nil
  end
  local old_json = there("module_map.json")
  local theirs = generator.read(old_json)
  local notice = nil
  ir.meta.generator = mine
  if theirs and theirs ~= mine then
    ir.meta.generator = theirs
    local strip = require("docmap.core.startup_graph").strip
    local old_page = there("index.html")
    if
      M.to_json(ir) ~= old_json
      or not old_page
      or strip(old_page) ~= strip(M.render.html(ir, findings, opts))
    then
      ir.meta.generator = mine
      if mine and theirs > mine then
        notice = require("docmap.core.i18n").t("report.generator.older")
      end
    end
  end

  local artifacts = {
    ["module_map.json"] = M.to_json(ir),
    ["index.html"] = M.render.html(ir, findings, opts),
    ["overview.md"] = M.render.markdown(ir, findings, opts),
  }
  if opts.badge then
    artifacts["coverage.svg"] = require("docmap.core.doccoverage").badge_svg(ir)
  end

  -- **Before the first byte.** `out_dir` is a clean string and can still lead
  -- anywhere: `docs/map` checked out as a symlink or a junction -- or an
  -- `out_dir` a `.docmap.json` points at one -- would have these files
  -- overwrite same-named ones wherever it goes. Nothing on the way from the
  -- root to the files may be a link; see `core/safe_fs.lua`. Asked of the names
  -- in `artifacts` itself, so a fifth artifact is covered the day it is added.
  local names = {}
  for name in pairs(artifacts) do
    names[#names + 1] = name
  end
  table.sort(names)
  local plain, refusal = safe_fs.check_output(root, out_dir, names)
  if not plain then
    -- Level 0: the message is the whole message. `core/cli.lua` prints it
    -- as it stands, and a `[string "docmap"]:594:` in front of it
    -- says nothing to the person whose `docs/map` is a link.
    error(require("docmap.core.i18n").t("report.refuse.map", { reason = refusal }), 0)
  end

  for name, content in pairs(artifacts) do
    local rel = out_dir .. "/" .. name
    local ok, err = write(root .. "/" .. rel, content)
    if not ok then
      error(("docmap: cannot write %s: %s"):format(rel, tostring(err)))
    end
    written[#written + 1] = rel
  end

  table.sort(written)
  return written, notice
end

---The exports on their way, by the file they write: two pandoc runs on one file would write over each other. A
---call that comes while one runs is kept (the newest one wins, every caller is answered) and runs after it.
---@type table<string, { next: { ir: Docmap.IR, findings: Docmap.Finding[], opts: Docmap.Opts, callbacks: function[] }? }>
local pdf_running = {}

---Writes `overview.pdf` via pdfport.nvim (github.com/WKDSteve/
---pdfport.nvim, optional dependency, soft-required) -- byte-for-byte the
---same content `overview.md` gets, just handed to pdfport as text instead of
---read back from disk. Unlike `write_artifacts`, this is asynchronous
---(pdfport's markdown producer shells out to pandoc) and reports through
---`callback` rather than a return value, so it is not folded into
---`write_artifacts`'s synchronous `written` list -- call it separately, after
---`write_artifacts`, when `opts.pdf` is set (see `bindings/usrcmds/generate.lua`).
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
---@param callback fun(ok: boolean, path_or_err: string) `path_or_err` is the
---repo-relative written path on success, an error message otherwise.
---@return nil
function M.write_pdf_artifact(ir, findings, opts, callback)
  local pdfport = require("docmap.core.soft_require").probe("pdfport")
  if not pdfport or type(pdfport.create) ~= "function" then
    callback(false, "pdfport.nvim not installed -- PDF export unavailable")
    return
  end
  if type(pdfport.can_create) ~= "function" or not pdfport.can_create("markdown") then
    callback(false, "pdfport.nvim has no available markdown producer (needs pandoc + a PDF engine)")
    return
  end

  assert_opts(opts, "docmap.write_pdf_artifact")
  local root = opts.root:gsub("\\", "/"):gsub("/+$", "")
  -- The same vetting `write_artifacts` gives the directory it writes into:
  -- this path used to take `opts.out_dir` as it came, which a cloned tree's
  -- `.docmap.json` can set, and `pdf` is a key it may set too.
  local out_dir = safe_out_dir(opts.out_dir)
  if not out_dir then
    callback(
      false,
      ("docmap: opts.out_dir is not a safe relative path: %s"):format(tostring(opts.out_dir))
    )
    return
  end
  local plain, refusal =
    require("docmap.core.safe_fs").check_output(root, out_dir, { "overview.pdf" })
  if not plain then
    callback(false, ("docmap: refusing to write the PDF: %s"):format(refusal))
    return
  end
  local rel = out_dir .. "/overview.pdf"

  local output = root .. "/" .. rel
  local running = pdf_running[output]
  if running then
    local callbacks = running.next and running.next.callbacks or {}
    callbacks[#callbacks + 1] = callback
    running.next = { ir = ir, findings = findings, opts = opts, callbacks = callbacks }
    return
  end
  local job = {}
  pdf_running[output] = job

  ---@param done boolean
  ---@param answer string
  local function settle(done, answer)
    if pdf_running[output] ~= job then
      return
    end
    pdf_running[output] = nil
    local after = job.next
    if after then
      M.write_pdf_artifact(after.ir, after.findings, after.opts, function(is_ok, msg)
        for _, cb in ipairs(after.callbacks) do
          cb(is_ok, msg)
        end
      end)
    end
    callback(done, answer)
  end

  local started, start_err = pcall(function()
    pdfport.create({
      text = M.render.markdown(ir, findings, opts),
      from = "markdown",
      output = output,
      on_conflict = "overwrite",
      __callback = function(result)
        if result.status == "ok" then
          settle(true, rel)
        else
          settle(false, result.error or "pdfport export failed")
        end
      end,
    })
  end)
  if not started then
    settle(false, tostring(start_err))
  end
end

---Scan, check and render everything into `opts.out_dir`.
---@param opts Docmap.Opts
---@return Docmap.IR
---@return Docmap.Finding[]
---@return string[] written Repo-relative paths of the files written
---@return string? notice See `write_artifacts`.
---@raises string When `opts.root` is missing, `opts.source` does not exist, or an artifact cannot be written.
function M.generate(opts)
  assert_opts(opts, "docmap.generate")
  local ir, findings = M.scan_full(opts)
  local written, notice = M.write_artifacts(ir, findings, opts)
  return ir, findings, written, notice
end

---Install a live handle: a scanned IR kept in memory, optionally rescanned on
---save, with `on_change` subscribers. See `lua/docmap/registry.lua`
---for the collision reason this is a separate module from `command.lua`
---rather than `install()` auto-registering a usercmd itself.
---@param opts Docmap.Opts
---@return Docmap.Handle
---@raises string When `opts.root` is missing — `registry.install` asserts it too, and does so before it can key a handle on a bad root.
function M.install(opts)
  assert_opts(opts, "docmap.install")
  return require("docmap.editor.registry").install(opts)
end

---Tear down a handle from `install()`. Accepts the handle itself or its root
---path. Idempotent: uninstalling twice is a no-op, not an error.
---@param handle_or_root Docmap.Handle|string
---@return boolean uninstalled
function M.uninstall(handle_or_root)
  return require("docmap.editor.registry").uninstall(handle_or_root)
end

---Plugin entry point: register `:DocMap`/`:DocBrowse` for `opts` (defaults
---filled in by `docmap.config`, which resolves the tree from the
---current working directory).
---
---A thin alias for `docmap.bindings.usrcmds.setup` rather than a second
---wiring path — `require("docmap")` on its own still creates no command,
---so a plugin embedding the pipeline is never forced to also take the commands.
---@param opts Docmap.Opts?
---@return Docmap.Handle
function M.setup(opts)
  -- The language this editor is spoken to in, before the first message can be shown: the option, then the
  -- environment, then Neovim's own message language (`docs/i18n.md`, "Which locale"). A tag no catalog answers
  -- leaves English.
  local i18n = require("docmap.core.i18n")
  i18n.configure({
    locale = i18n.resolve(opts and opts.locale, vim.env.DOCMAP_LOCALE, vim.v.lang, vim.env.LANG),
  })

  -- Tell hover.nvim what a dotted module name under the cursor is, out of the
  -- map this plugin already writes. Soft: without hover.nvim it does nothing,
  -- and hover.nvim never names this plugin -- the contribution goes through
  -- its registry. `hover = false` in the spec turns it off.
  if not opts or opts.hover ~= false then
    require("docmap.hover").setup()
  end

  -- Report the declared external tools (docs/install.json) once, ever, on
  -- the first setup after installation. pcall'd because an older lib.nvim
  -- without lib.nvim.deps must not break setup() over an informational
  -- popup; `:Lib deps show docmap.nvim` stays available either way.
  -- Turn it off with `vim.g.lib_nvim_deps_disable_first_run` (or the
  -- per-plugin `vim.g.lib_nvim_deps_disabled_plugins`).
  local ok_deps, deps = pcall(require, "lib.nvim.deps")
  if ok_deps then
    deps.show_once("docmap.nvim")
  end

  return require("docmap.bindings.usrcmds").setup(opts)
end

return M
