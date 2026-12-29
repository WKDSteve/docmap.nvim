---@module 'docmap.core.check'
--- Drift checks over a docmap IR.
---
--- This is the half of docmap that earns its keep. A rendered map is a nice
--- artifact; a map that *fails* when documentation and reality diverge is a
--- test. Every check here corresponds to a defect class actually observed in
--- the tree it was written against — most sharply `lib.find_root`, which was
--- declared on the aggregate `Lib` class but wired into none of the export
--- strategies, so the published type was simply false and stayed that way
--- until it was found by accident.
---
--- Checks are pluggable: the generic ones below make no assumption beyond
--- "annotated Lua tree", and anything repo-specific (aggregator wiring, for
--- instance) is passed in through `opts.extra_checks` so another plugin can
--- reuse this file without inheriting another repository's conventions.

local M = {}

local uv = vim.uv
local docs = require("docmap.core.docs")
local scopes = require("docmap.core.scopes")

---Record a finding.
---
---`params` rather than a rendered sentence: the text is produced at the
---edge that shows it, by `core/findings.lua`. See that module's header for
---why — in one line, a sentence built here cannot be reordered for a
---language that puts its pieces in a different order.
---
---Nothing here validates that the catalog has a key for `check`. That is
---`findings_spec.lua`'s job, because a scan must not die over a missing
---string, and an unknown key still renders visibly rather than blank.
---@param list Docmap.Finding[]
---@param severity Docmap.Severity
---@param check string
---@param node_id string?
---@param params table<string, any> Values for the catalog template. `variant` selects a sub-template.
local function add(list, severity, check, node_id, params)
  list[#list + 1] = { severity = severity, check = check, node = node_id, params = params }
end

---Derive the module path a file *should* declare from where it lives.
---
---Exported because it is also the only sane way to name a **namespace**: a
---directory without `init.lua` declares no `@module` at all, but
---`lua/lib/nvim/fs` is still "lib.nvim.fs" to anyone typing it — and those
---directories are exactly the aggregation points a dependency graph is asked
---about. Deriving it in a second place would be a drift risk.
---@param path string Repo-relative, forward slashes
---@param lua_root string
---@return string|nil
function M.expected_module(path, lua_root)
  local prefix = lua_root .. "/"
  if path:sub(1, #prefix) ~= prefix then
    return nil
  end
  local rest = path:sub(#prefix + 1)
  rest = rest:gsub("%.lua$", ""):gsub("/init$", "")
  return (rest:gsub("/", "."))
end

---What each check needs from a language's documentation convention, declared
---in one place. A check named here reports **not applicable** for a node
---whose language lacks the convention, instead of passing silently: the skip
---stays visible (`M.not_applicable`) and never reads as a clean result. The
---values are the `Docmap.LangBackend` capability fields (`module_tag`,
---`param_docs`), where an absent field means "the language has it".
---
---A check missing from this table needs nothing language-specific.
---@type table<string, "module_tag"|"param_docs">
M.NEEDS = {
  ["missing-module-tag"] = "module_tag",
  ["undocumented-param"] = "param_docs",
}

---Whether the convention `need` exists for the language of `node`.
---
---Read through the registry, never a specific backend: the same rule
---`layer-violation` enforces everywhere else in `core`. A node whose language
---is unknown, or a backend that never states an opinion, keeps today's
---behaviour (the check applies) rather than silently waiving it.
---@param need "module_tag"|"param_docs"
---@param node Docmap.Node
---@return boolean
local function node_has(need, node)
  local registry = require("docmap.core.lang_registry")
  local backend
  if need == "module_tag" then
    if not node.source then
      return true
    end
    backend = registry.for_file(node.source:match("([^/]+)$") or node.source)
  else
    backend = node.language and registry.get(node.language)
  end
  return not backend or backend[need] ~= false
end

---Whether check `name` applies to `node`'s language.
---@param name string Check identifier, a key of `M.NEEDS` or any other.
---@param node Docmap.Node
---@return boolean
function M.applies(name, node)
  local need = M.NEEDS[name]
  return need == nil or node_has(need, node)
end

---One check that skipped part of the tree because its convention is absent.
---@class Docmap.NotApplicable
---@field check string
---@field needs string The `LangBackend` capability the check requires.
---@field count integer Nodes the check did not apply to.
---@field languages string[] Sorted language names of those nodes.

---The checks that did not apply somewhere, counted. Empty for a tree whose
---languages all have the conventions (Lua), so it adds nothing to such a
---report. Kept apart from `M.run`'s findings: a skip is not a finding, and the
---committed artifact must not change for a tree that skipped nothing new.
---
---A check switched off by `opts.checks` (`= false`) never ran, so it skipped
---nothing and is not listed: "not applicable" is about the language, not about
---policy.
---@param ir Docmap.IR
---@param opts Docmap.Opts? Reads `checks`; omitted, every check counts as on.
---@return Docmap.NotApplicable[]
function M.not_applicable(ir, opts)
  local policy = opts and opts.checks or {}
  local by_check = {}
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    if node.kind ~= "namespace" then
      for name, need in pairs(M.NEEDS) do
        -- Per-parameter docs only matter for a node that has functions.
        local relevant = policy[name] ~= false
          and (need == "module_tag" or #(node.functions or {}) > 0)
        if relevant and not node_has(need, node) then
          local e = by_check[name] or { check = name, needs = need, count = 0, seen = {} }
          by_check[name] = e
          e.count = e.count + 1
          e.seen[node.language or "?"] = true
        end
      end
    end
  end
  local out = {}
  for _, e in pairs(by_check) do
    local langs = {}
    for lang in pairs(e.seen) do
      langs[#langs + 1] = lang
    end
    table.sort(langs)
    out[#out + 1] = { check = e.check, needs = e.needs, count = e.count, languages = langs }
  end
  table.sort(out, function(a, b)
    return a.check < b.check
  end)
  return out
end

--- Is this path a test file by the conventions of the languages the map reads?
---
--- A test says what it is in its name and its suite title; a header sentence
--- above `import { test } from "vitest"` repeats the file name. Measured over
--- the fleet: 430 of 700 `missing-summary` findings were such files. Path
--- conventions only, never the content: `*.test.*`, `*.spec.*`, `test_*`,
--- `*_test.*`, `tests.*` (Rust's `mod tests;` file), and a directory named `test`, `tests`, `__tests__`, `spec` or `e2e`.
---@param path string?
---@return boolean
function M.is_test_path(path)
  if type(path) ~= "string" or path == "" then
    return false
  end
  local p = path:gsub("\\", "/"):lower()
  local name = p:match("([^/]+)$") or p
  if name:find(".test.", 1, true) or name:find(".spec.", 1, true) then
    return true
  end
  if name:match("^test_") or name:match("_test%.%w+$") or name:match("^tests%.%w+$") then
    return true
  end
  local dir = p:match("^(.*)/[^/]+$") or ""
  for seg in dir:gmatch("[^/]+") do
    if seg == "test" or seg == "tests" or seg == "__tests__" or seg == "spec" or seg == "e2e" then
      return true
    end
  end
  return false
end

--- Every module and helper file should say what it is in one sentence — that
--- sentence is what the map, the README tables and the vimdoc all render.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
local function check_summaries(ir, findings)
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    if node.kind ~= "namespace" then
      if M.applies("missing-module-tag", node) and not node.module then
        add(findings, "error", "missing-module-tag", id, { file = node.source or id })
      elseif node.summary == "" and not M.is_test_path(node.path or node.source or id) then
        add(findings, "warn", "missing-summary", id, { file = node.source or id })
      end
    end
  end
end

--- A copy-pasted module header that still names its origin is invisible in
--- review and actively misleading in the map.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
local function check_module_paths(ir, findings, opts)
  local lua_root = opts.lua_root or "lua"
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    if node.module and node.source then
      local want = M.expected_module(node.source, lua_root)
      if want and want ~= node.module then
        add(
          findings,
          "error",
          "module-path-mismatch",
          id,
          { file = node.source, declared = node.module, expected = want }
        )
      end
    end
  end
end

--- Whether a module scope is a test module rather than a published one.
---
--- Rust writes `#[cfg(test)] mod tests { … }` in the file it tests, and the
--- book, `cargo new` and every crate in this ecosystem write it under that
--- exact name. A test module is emphatically *not* a candidate for an
--- identity of its own — it is the file's own tests, living where the thing
--- it tests lives — so counting it would make the check fire on the one Rust
--- shape that is not the defect.
---
--- Read off the last segment, because a scope name arrives qualified
--- (`x::tests`, `Foo.Bar`) and the separator differs per language.
--- `#[cfg(test)] mod helpers` is not caught by this and is reported; that
--- form is rare, and there the finding is not even wrong.
---@param name string A scope name as `Docmap.FunctionInfo.owner` carries it.
---@return boolean
local function is_test_module(name)
  local last = name:match("([^.:]+)$") or name
  return last == "test" or last == "tests"
end

--- One file, several module identities — and the map keys all of them on the
--- file.
---
--- **What this reports is a limit of the map, not a defect in the tree.**
--- `Docmap.Node` is keyed on a path: a Rust `mod x { … }` and the
--- second `defmodule` in an Elixir file are grouped under their file by
--- `core/scopes.lua` and have no id, no summary, no coverage and no edges of
--- their own. Asking "how documented is module X" in such a tree gets the
--- *file's* answer, silently — which is why this exists: to say so out loud
--- instead of letting a consumer read an inherited number as X's own.
---
--- Making them real nodes is the open "one file, many modules" entry in
--- the project plan (kept outside the repositories). It is an id-shape change reaching the
--- walk, `stats`, every `id` and both artifact consumers, and nothing has
--- asked the question yet. Reporting the case costs a loop over data the
--- scan already produced, and it is the half that is useful today.
---
--- **`info`, not `warn`.** Rust and Elixir are written this way on purpose;
--- there is nothing here for the author of the scanned tree to fix. Grading
--- it a warning would paint a correct Elixir repository yellow forever — the
--- same reason `missing-readme` is an `info`.
---
--- Counted through `core/scopes.lua` rather than over `fn.owner` directly:
--- that module states itself as the single reader of `owner`/`owner_kind`,
--- and a second grouping here is exactly the kind of thing this plugin
--- exists to notice.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
local function check_many_modules(ir, findings)
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    local free, groups = scopes.split(node.functions)

    -- The file's own identity counts as one, and it has one whenever
    -- anything in the file belongs to the file: a free function, or a
    -- method of a class or `impl` block, which are owned but not by a
    -- module.
    local own = #free > 0
    local names = {}
    for _, scope in ipairs(groups) do
      if scope.kind ~= "module" then
        own = true
      elseif not is_test_module(scope.name) then
        names[#names + 1] = scope.name
      end
    end

    if own then
      -- Named, not "this file": the message lists identities, and the
      -- file's own is one of them. `module` when it declared one — Elixir
      -- fills it from `defmodule` — and the node name otherwise.
      table.insert(names, 1, node.module or node.name)
    end

    -- Source order, the order `scopes.group` returns and the order a reader
    -- opening the file will meet them in. Deterministic either way, which
    -- `--check`'s byte comparison requires.
    if #names > 1 then
      add(findings, "info", "file-holds-many-modules", id, {
        file = node.source or id,
        count = #names,
        modules = table.concat(names, ", "),
      })
    end
  end
end

--- A module is "big" at this many source files (of any language a backend
--- claims: `stats.files_lua` counts them all, despite its name).
local BIG_MODULE_FILES = 10

--- Whether `check_readmes` asks this module for a README.
---
--- A module is asked when nothing above it is a module — the plugin itself,
--- or each source root of a multi-root tree — or when it is big enough to be a
--- subsystem of its own. Small nested folders (`config/`, `marks/`) are not.
---
--- **Structural, not numeric.** `node.depth` is relative to wherever the scan
--- started, and that differs by layout: with `source = "lua/<plugin>"` the
--- plugin is depth 0, with `source = "lua"` it is depth 1 below a namespace,
--- and with several roots it is depth 1 below a synthetic `.`. A fixed depth
--- is therefore right for one of them and wrong for the others (the first
--- version used `depth <= 1` and still asked `sessions.nvim` for `config/`).
--- Walking `parent` to find a module ancestor answers the question in every
--- layout.
---@param ir Docmap.IR
---@param node Docmap.Node
---@param front_door_covered boolean The repository has a README of its own.
---@return boolean
local function wants_readme(ir, node, front_door_covered)
  local seen = {}
  local parent = node.parent
  while parent and not seen[parent] do
    seen[parent] = true
    local up = ir.nodes[parent]
    if not up then
      break
    end
    if up.kind == "module" then
      return ((node.stats or {}).files_lua or 0) >= BIG_MODULE_FILES
    end
    parent = up.parent
  end
  return not front_door_covered
end

---Whether the repository itself has a README, which is the one a reader of a
---plugin lands on: `lua/<plugin>/README.md` beside it would only repeat it.
---@param opts Docmap.Opts
---@return boolean
local function has_root_readme(opts)
  local fd = opts.root and io.open(opts.root .. "/README.md", "rb")
  if fd then
    fd:close()
  end
  return fd ~= nil
end

--- Not every module needs a README, but the absence on the front door should
--- be a decision rather than an oversight, so this is reported at `info`.
---
--- **The rule used to be "every module".** On `sessions.nvim` that reported
--- five README-less subfolders (`bindings/autocmds`, `bindings/keymaps`,
--- `config`, `marks`, ...), none of which anyone would write a README for, and
--- the findings list became a column of `info` lines to scroll past. A finding
--- that is true of nearly every tree is not a finding. See `wants_readme` for
--- what is asked now; a repository that disagrees has
--- `checks = { ["missing-readme"] = false }` (or a re-grade), which
--- `check_policy` applies after every check has run.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
local function check_readmes(ir, findings, opts)
  local covered = has_root_readme(opts)
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    if node.kind == "module" and not node.readme and wants_readme(ir, node, covered) then
      add(findings, "info", "missing-readme", id, { path = node.path })
    end
  end
end

--- Resolve a markdown link `target` relative to `base_dir` (repo-relative,
--- no trailing slash), walking `..`/`.` segments. Shared by both passes
--- below: a module README and a bare `docs/` file resolve their own
--- relative links identically, only `base_dir` differs, and it is always
--- the linking file's own directory — verified against every `node.readme`
--- in this repo's own map, never a mismatch.
---
--- **Moved to `docs.resolve_link` 2026-08-20**, when `render/markdown.lua`
--- turned out to need the same walk to rebase a summary's links into the
--- artifact directory. Two copies of a path resolver is the drift this
--- plugin reports in other people's trees.
local resolve_relative_link = docs.resolve_link

--- Blank out fenced code blocks, inline code spans and HTML comments, so link-shaped text
--- inside an example (this repo's own `` `[text](url)` `` in
--- `features_format.md`, describing markdown link syntax rather than
--- linking anywhere) is never mistaken for a real link. Mirrors
--- `docs.code_spans`'s own fence/double-backtick handling, but blanks
--- rather than extracts, and preserves line structure (irrelevant here,
--- since callers only re-scan the result for links, but cheap to keep).
---@param content string
---@return string
local function strip_code(content)
  local out = {}
  local fence, comment = nil, false
  for line in (content .. "\n"):gmatch("([^\n]*)\n") do
    -- An HTML comment (`<!-- [old]: old.md -->`, often over several lines) is not rendered either: only what
    -- follows its `-->` is text.
    if comment then
      local close = line:find("-->", 1, true)
      comment = not close
      line = close and line:sub(close + 3) or ""
    end
    local f = line:find("^%s*[`~]") and (line:match("^%s*(```+)") or line:match("^%s*(~~~+)"))
    if fence then
      if f and f:sub(1, 1) == fence:sub(1, 1) and #f >= #fence then
        fence = nil
      end
      out[#out + 1] = ""
    elseif f then
      fence = f
      out[#out + 1] = ""
    else
      if line:find("`", 1, true) then
        line = line:gsub("``.-``", ""):gsub("`[^`]+`", "")
      end
      local open = line:find("<!--", 1, true)
      if open then
        line = line:gsub("<!%-%-.-%-%->", "")
        open = line:find("<!--", 1, true)
      end
      if open then
        comment = true
        line = line:sub(1, open - 1)
      end
      out[#out + 1] = line
    end
  end
  return table.concat(out, "\n")
end

--- A template's links are filled in, or their targets created, when a copy of it is made: a Markdown file in a
--- folder named `templates` (not that folder's README, which is read where it lies).
---@param rel_path string
---@return boolean
local function is_template_file(rel_path)
  local name = rel_path:match("[^/]+$") or rel_path
  return ("/" .. rel_path):find("/templates/", 1, true) ~= nil and name:lower() ~= "readme.md"
end

--- Is this file test data: below a folder named `fixtures` that itself lies below a folder named `tests`, at any
--- depth of either? A link to nothing is there on purpose, as the input of a test. Whole folder names in any case,
--- since `TESTS/` and `tests/` are both in use; a `fixtures` folder outside a tests folder is no test data, and
--- neither is the README of the tests folder.
---@param path string repo-relative, with either separator
---@return boolean
function M.is_test_fixture_path(path)
  local in_tests = false
  for seg in path:gsub("\\", "/"):lower():gmatch("([^/]+)/") do
    if in_tests and seg == "fixtures" then
      return true
    end
    in_tests = in_tests or seg == "tests"
  end
  return false
end

--- A `{name}` field in a link target, as a template writes it. `${name}` is the shell's form, which has its own
--- finding (`placeholder-readme-link`).
---@param path string
---@return boolean
local function has_template_field(path)
  return (" " .. path):find("[^$]{[%a_][%w_.%-]*}") ~= nil
end

--- Relative links in any repo markdown file, checked against the tree.
---
--- Two passes over the same idea: a module README (`node.readme`, attached
--- to a scanned node) and every other `.md` file in the repository
--- (`docs.corpus(opts)`, already built for `doc-references-missing` and
--- reused here rather than walking the tree a second time). A moved module
--- or a docs reorganisation silently leaves 404s behind in either — this
--- checked only the first half until now.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
local function check_readme_links(ir, findings, opts)
  local root = opts.root:gsub("\\", "/"):gsub("/+$", "")
  local checked = {}

  local function check_file(rel_path, node_id)
    checked[rel_path] = true
    if is_template_file(rel_path) then
      return
    end
    local fd = io.open(root .. "/" .. rel_path, "r")
    if not fd then
      return
    end
    local content = strip_code(fd:read("*a"))
    fd:close()
    local base_dir = rel_path:match("(.*)/[^/]+$") or ""
    local dead_on_purpose = M.is_test_fixture_path(rel_path)
    local seen = {}
    for _, link in ipairs(docs.links(content)) do
      local target = link.dest
      -- A URL scheme (`mailto:`, `tel:`, `https://`) names no file. It takes
      -- two characters, so a Windows drive letter (`C:/x`) is not one. A bare
      -- `#anchor` points into the same file.
      local path = docs.link_path(target)
      if path ~= "" and not target:match("^%a[%w+.-]+:") and not seen[target] then
        seen[target] = true
        -- Through `safe_fs`: a target is the repository's own text, and
        -- `a/link/x` reaches wherever `link` leads. A target that cannot be
        -- reached without leaving the project is not judged dead -- it is not
        -- looked at, whichever way it leaves. A name Windows cannot hold
        -- (`C:/x`) is as absent there as on POSIX, so both judge it dead.
        -- The name as written first, then `%xx`-decoded: a file may carry a literal `%`.
        local safe_fs = require("docmap.core.safe_fs")
        local st, why = safe_fs.stat(root, root .. "/" .. resolve_relative_link(base_dir, path))
        local decoded = docs.percent_decoded(path)
        if not st and decoded ~= path then
          st, why = safe_fs.stat(root, root .. "/" .. resolve_relative_link(base_dir, decoded))
        end
        if not st and (why == "missing" or why == "name") then
          -- A shell-style placeholder is not expanded: no Markdown viewer does, so the link is dead for every
          -- reader, and reading the scanning person's environment would make the verdict depend on whose
          -- machine ran the check. Its own finding says why, instead of "does not exist". Only once the name
          -- is not there: a file literally called `$x.md` is found, not reported.
          local var = path:match("^%$%{?([%a_][%w_]*)")
          if has_template_field(path) then -- luacheck: ignore 542
            -- filled in when the text is rendered: nothing to judge yet
          elseif var then
            add(
              findings,
              "warn",
              "placeholder-readme-link",
              node_id,
              { file = rel_path, target = target, var = var }
            )
          elseif not dead_on_purpose then
            add(findings, "warn", "dead-readme-link", node_id, { file = rel_path, target = target })
          end
        end
      end
    end
  end

  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    if node.readme then
      check_file(node.readme, id)
    end
  end

  for _, rel_path in ipairs(docs.corpus(opts)) do
    if not checked[rel_path] then
      check_file(rel_path, rel_path)
    end
  end
end

--- Prose describing a function that is no longer there.
---
--- Dead code's mirror image, and the one drift in this plugin's whole
--- catalogue that lives outside the source tree entirely: every other check
--- reads annotations sitting next to the code they describe, where a rename
--- at least moves them both in one diff. A `.md` file has no such coupling —
--- it goes stale silently, and nothing but a reader ever notices.
---
--- Reads `ir.docs.missing`, which `docs.lua` fills during `scan_full`. The
--- rule there is deliberately narrow (the mention's longest dotted prefix
--- must be a real module in this map), so this fires on
--- `docmap.core.scan.parse_headr` and stays quiet on `vim.fn.expand`
--- — see that module's header.
---
--- `warn`, matching `dead-see-target` and `dead-readme-link`: a stale
--- reference is a real defect a reader will hit, but it breaks nothing at
--- runtime, so it is not an error.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
local function check_doc_references(ir, findings)
  for _, m in ipairs((ir.docs or {}).missing or {}) do
    add(
      findings,
      "warn",
      "doc-references-missing",
      m.node,
      { doc = m.doc, line = m.line, text = m.text, module = m.module, missing = m.missing }
    )
  end
end

--- A feature description that names a module the tree no longer has.
---
--- The fourth reference shape, after links, code identifiers and sibling
--- paths: a `- **Module:** …` bullet in `docs/FEATURES`. The page reads those
--- bullets in both directions (a feature card links to its node, a node lists
--- its features), and a bullet whose file was renamed or deleted drops out of
--- both without a word.
---
--- Reads `ir.features.unresolved`, which `features.index` fills during
--- `scan_full`. Narrow on purpose, see that function: only the file or module
--- token is judged, never the member list after it, and only where the token
--- claims a place in this tree (a path of a language the map holds, or a
--- dotted name under one of its modules).
---
--- `warn`, matching `doc-references-missing`.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
local function check_feature_modules(ir, findings)
  for _, u in ipairs((ir.features or {}).unresolved or {}) do
    add(
      findings,
      "warn",
      "feature-module-missing",
      nil,
      { file = u.file, line = u.line, text = u.text, feature = u.feature }
    )
  end
end

--- References to a *sibling repository's* files, checked against the checkouts
--- `opts.external_repos` declares.
---
--- **The third shape, and the reason the other two cannot cover it.**
--- `doc-references-missing` resolves *code identifiers* against the scanned
--- repository's own module map; `dead-readme-link` resolves *markdown links*
--- within one repository, after `strip_code` has deliberately removed every
--- code span. Neither is wrong. But a citation of another repository's file is
--- written as neither: it is a path, in a code span, naming a tree this
--- repository does not contain.
---
--- Measured, not hypothetical. On 2026-08-30 `runtime-analysis.nvim` cited
--- `docs/ecosystem.md` -- a path that exists only in `docmap.nvim` --
--- **nine times**, twice in its README and six times in `lua/**` module
--- headers. Every one was dead from the moment it was written, and nothing in
--- this ecosystem could have reported it.
---
--- **A closed set, never a guess.** Only a path whose first segment is a
--- declared sibling's `name` is considered at all, and that name has to be
--- declared by hand in `external_repos`. So an ordinary relative path, a URL
--- fragment or a prose slash cannot be mistaken for a broken sibling
--- reference: the check has nothing to say about repositories nobody named.
--- The same discipline `external_repos` already applies to module prefixes.
---
--- **Code spans are the point here, so `strip_code` is not applied.** All nine
--- real cases were code spans; that is simply how a path is written in prose.
--- `check_readme_links` keeps stripping them, because a *link* inside a code
--- span is a quoted example rather than a claim -- two different questions
--- about the same text, and folding them together would make one check louder
--- than anyone asked for.
---
--- Silent when no sibling declares a `local_path`: without a checkout on disk
--- there is nothing to resolve against, and `uv.fs_stat` is the only lookup
--- this does -- no network, so `--check` stays offline and deterministic like
--- every other stage.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
local function check_sibling_references(ir, findings, opts)
  local root = opts.root:gsub("\\", "/"):gsub("/+$", "")

  ---@type { name: string, root: string }[]
  local siblings = {}
  for _, entry in pairs(opts.external_repos or {}) do
    if type(entry) == "table" and entry.name and entry.local_path then
      local declared = entry.local_path:gsub("\\", "/"):gsub("/+$", "")
      -- Relative against `opts.root`, so a committed `.docmap.json` can name
      -- `../sibling` and stay true on every machine. An absolute path still
      -- works and is what a one-off call passes; what must not happen is a
      -- machine-specific absolute path being the only expressible form, since
      -- this declaration is meant to be committed.
      -- Joined, not normalised: `core/` may only call what the standalone
      -- shim implements (TESTS/shim_contract_spec.lua), and `uv.fs_stat`
      -- resolves `..` itself on every platform this runs on. The joined form
      -- is never printed -- only stat'ed.
      local abs = declared:match("^%a:/") or declared:sub(1, 1) == "/"
      local base = abs and declared or (root .. "/" .. declared)
      if uv.fs_stat(base) then
        siblings[#siblings + 1] = { name = entry.name, root = base }
      end
    end
  end
  -- Nothing declared, or nothing checked out: silence, not a finding. On CI
  -- there are no siblings on disk, and a warning there would say only that CI
  -- is CI.
  if #siblings == 0 then
    return
  end

  -- Longest name first, so a repository whose name is a prefix of another's
  -- cannot swallow it -- the same rule `tagfiles.match_prefix` applies to
  -- module prefixes, for the same reason.
  table.sort(siblings, function(a, b)
    return #a.name > #b.name
  end)

  ---@param text string
  ---@param where string Repo-relative file the text came from, for the finding.
  ---@param node_id string|nil
  local function scan(text, where, node_id)
    if type(text) ~= "string" or text == "" then
      return
    end
    -- URLs first, and this is not an optimisation. A GitHub blob link contains
    -- the repository name followed by a path
    -- (`github.com/WKDSteve/lib.nvim/blob/main/lua/…/init.lua`), so a
    -- pattern looking for `<name>/<path>` finds one inside every such link and
    -- reports it against a tree where `blob/main/…` was never going to exist.
    -- Caught on this repository's own FEATURE_LOG.md the first time the check
    -- ran. A URL is somebody else's namespace; only repo-relative paths are
    -- claims about a checkout.
    text = text:gsub("%a[%w+%-.]*://%S+", " ")

    local seen = {}
    -- Code spans and bare paths both, since a citation is written either way.
    for candidate in text:gmatch("[%w%._%-]+/[%w%._%-/]+%.%a+") do
      if not seen[candidate] then
        seen[candidate] = true
        for _, sib in ipairs(siblings) do
          local rest = candidate:match("^" .. vim.pesc(sib.name) .. "/(.+)$")
          if rest then
            -- `<repo>/blob/<ref>/…` and `<repo>/tree/<ref>/…` are GitHub URL
            -- paths written without their scheme, which is a normal way to
            -- shorten a link in prose. They are not repo-relative paths, and
            -- resolving them against a checkout looks for a `blob/` directory
            -- that will never exist. Found on this repository's own
            -- FEATURE_LOG.md, where the target file is real and the citation
            -- was correct.
            if not (rest:match("^blob/[^/]+/") or rest:match("^tree/[^/]+/")) then
              if not uv.fs_stat(sib.root .. "/" .. rest) then
                add(findings, "warn", "sibling-reference-missing", node_id, {
                  file = where,
                  target = candidate,
                  repo = sib.name,
                })
              end
            end
            break
          end
        end
      end
    end
  end

  -- The markdown corpus and the module headers, because the nine real cases
  -- were split across both and a check that saw only one half would have
  -- reported two of them.
  for _, rel in ipairs(require("docmap.core.docs").corpus(opts)) do
    local fd = io.open(root .. "/" .. rel, "r")
    if fd then
      local content = fd:read("*a")
      fd:close()
      scan(content, rel, nil)
    end
  end
  for _, id in ipairs(ir.order or {}) do
    local node = ir.nodes[id]
    if node then
      scan(node.summary, node.source or id, id)
      scan(node.body, node.source or id, id)
    end
  end
end

--- A malformed `docs/install.json`/`docs/INSTALL.md` entry — missing `bin`,
--- empty `why`, no `pkg` map — fails validation in `lib.nvim.deps.spec`
--- silently as far as this plugin is concerned: the entry is simply dropped
--- from `ir.tools.tools`, and nothing before this check ever looked at
--- `ir.tools.errors`. Surfacing it here is what makes a typo'd manifest
--- visible instead of a tool quietly never showing up in the Tools panel.
---
--- `node` is nil on every finding here, same as `luals-unavailable` in
--- `init.lua`: a manifest error belongs to the repo, not to any one scanned
--- module.
---
--- `warn`, matching `doc-references-missing`: a real defect a reader (or
--- `:Lib deps show`) will hit, but nothing at runtime breaks from it.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
local function check_tools_spec(ir, findings)
  for _, e in ipairs((ir.tools or {}).errors or {}) do
    add(
      findings,
      "warn",
      "tools-spec-invalid",
      nil,
      { source = ir.tools.source, index = e.index, reason = e.message }
    )
  end
end

--- A `require` reaching into another project, checked against that
--- project's own artifact.
---
--- **The mirror of `consumer-require-missing`, from the other side.** That
--- check asks "does a project under `opts.consumers` require something this
--- library no longer declares"; this one asks the same question of *this*
--- tree's own dependencies, using `opts.tag_files` — and between them the
--- two directions of one cross-repository edge are both covered. Neither
--- needs any new extraction: both artifacts already exist.
---
--- **Only `tag_files`, never `external_repos`.** Both resolvers fill
--- `ir.tag_links`, and only one of them is authoritative: a tag file is
--- another checkout's *generated map*, which can say a module is not in it,
--- while `external_repos` is a declared GitHub repo whose URL is often an
--- unverified guess about the path shape. Reading a miss out of the second
--- would be reporting a broken dependency on the strength of a guessed
--- link. This reads `ir.tag_audit`, which `tagfiles.lua` fills and
--- `external_repos.lua` never touches.
---
--- **`tag-file-unavailable` is not an error path — it is the normal one
--- here,** and it exists so this check cannot report a clean bill it did
--- not earn. Every plugin in this ecosystem but `docmap.nvim` itself
--- gitignores `docs/map/`, with a reason worth respecting: a committed map
--- is stale the moment anything it describes changes, nothing but this
--- repository's CI gates that, and across these plugins it came to ~40 MB
--- of artifacts nobody asked for. So the map a tag file points at exists on
--- the author's disk and in no clone — which makes this a local check by
--- nature, and makes silence about it the one unacceptable outcome.
---
--- **Both severities match their mirrors.** A miss is `warn`, like
--- `consumer-require-missing`, and its message carries the same second
--- reading, because the same two explanations always fit: either the
--- require is broken now, or the map it was checked against predates a
--- rename the dependency has already followed. An unreadable tag file is
--- `info`, like `luals-unavailable` — a thing that did not run is not a
--- defect in the tree.
---
--- Measured across this ecosystem before being written: 18 external
--- requires under `lib` from `docmap.nvim` and 23 from
--- `runtime-analysis.nvim`, all 41 resolving against `lib.nvim`'s own map.
--- Zero findings, which is what a healthy ecosystem should produce — so
--- the proof this works is the positive control in its spec, not its
--- silence.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
local function check_tag_requires(ir, findings)
  local audit = ir.tag_audit
  if not audit then
    return
  end

  for _, miss in ipairs(audit.missing) do
    add(
      findings,
      "warn",
      "tag-require-missing",
      miss.nodes[1],
      { module = miss.module, who = table.concat(miss.nodes, ", "), prefix = miss.prefix }
    )
  end

  for _, gap in ipairs(audit.unavailable) do
    add(findings, "info", "tag-file-unavailable", nil, { prefix = gap.prefix, dir = gap.dir })
  end
end

--- `<plugin>.health` is loaded by name, never by `require`: `:checkhealth
--- sessions` finds `lua/sessions/health.lua` itself. Every plugin that
--- implements a health check has exactly this module, and none of them has a
--- caller anywhere in its own tree, so reporting it as orphaned was a standing
--- false positive on every such repository.
---
--- `telescope._extensions.<name>` is the same case: `load_extension("<name>")`
--- finds the file.
---@param module string
---@return boolean
local function is_loaded_by_name(module)
  return module == "health"
    or module:match("%.health$") ~= nil
    or module:match("^telescope%._extensions%.[^.]+$") ~= nil
end

---The modules of `suspects` that another file of the tree spells as text, in a
---dispatch table or as the head of a computed name (`deps.spelled_modules`).
---
---Reads the sources, so only for what is about to be reported: a tree without
---a suspect costs nothing. A file that cannot be read vouches for nothing.
---@param ir Docmap.IR
---@param opts Docmap.Opts
---@param suspects string[] Node ids.
---@return table<string, true> spelled by node id
local function spelled_elsewhere(ir, opts, suspects)
  local out = {}
  if #suspects == 0 or not opts.root then
    return out
  end
  local deps = require("docmap.core.deps")
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    local fd = node.source
      and node.source:match("%.lua$")
      and io.open(opts.root .. "/" .. node.source, "rb")
    if fd then
      local spelled = deps.spelled_modules(fd:read("*a") or "")
      fd:close()
      for _, suspect in ipairs(suspects) do
        -- its own name in its own file (a log scope, a title) is no caller
        if suspect ~= id and deps.is_spelled(spelled, ir.nodes[suspect].module) then
          out[suspect] = true
        end
      end
    end
  end
  return out
end

--- A module that exists on disk but is required by nothing above it was
--- either written and never wired up, or orphaned by a refactor.
---
--- Reads `node.required_by`, which `docmap.deps` fills during the scan. An
--- earlier version re-read every source file here to collect `require` strings
--- into one flat set — which answered this one question and discarded the
--- thing that made a dependency graph possible, namely *which* file each
--- require came from. Same answer now, from data that also draws the Deps
--- view. The sources are read again only for the modules left over, to see
--- whether one is named without a `require` (`spelled_elsewhere`).
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
local function check_orphans(ir, findings, opts)
  -- The second place runtime evidence is allowed to *suppress* a finding,
  -- after `dead-function`'s telemetry join. The case is the one this check
  -- has always named in its own comment below: a module reached through an
  -- aggregator's string map has no literal `require` anywhere, so no static
  -- scan can see the edge, and `lib.nvim`'s aggregator is built entirely that
  -- way. A session that actually loaded the module settles it.
  --
  -- Suppression only, never escalation — the line `PLAN.md` §7 draws and the
  -- reason it holds: a warning that appears on one machine and not another is
  -- worse than no warning. `nil` here (no snapshot, no runtime-analysis, no
  -- single root prefix) means this check behaves exactly as it always has,
  -- which is also CI's normal state.
  local loaded = require("docmap.core.loaded_diff").loaded_modules(opts)

  local suspects = {}
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    if
      node.module
      and node.kind ~= "namespace"
      and id ~= ir.root
      and not is_loaded_by_name(node.module)
    then
      -- A module may legitimately be reached only through the aggregator's
      -- string map rather than a literal require, so this stays at `info`.
      if #(node.required_by or {}) == 0 and not (loaded and loaded[node.module]) then
        suspects[#suspects + 1] = id
      end
    end
  end

  local spelled = spelled_elsewhere(ir, opts, suspects)
  for _, id in ipairs(suspects) do
    if not spelled[id] then
      add(findings, "info", "unreferenced-module", id, { module = ir.nodes[id].module })
    end
  end
end

--- A `@class` or `@alias` that is declared, documented, and pointed at by
--- nothing. `unreferenced-module` one level down, and structurally the same
--- check: a name the tree carries but no longer uses.
---
--- **Only runs when LuaLS enrichment did.** `node.types_detail` is `nil`
--- when it did not and `{}` when it ran and found nothing, and that
--- distinction is the whole reason this can stay silent instead of
--- reporting every type in the tree as an orphan on a plain `:DocMap`.
---
--- **What counts as a reference, and why it is a token match.** Every
--- `.lua` file the map covers — each node's own source and its `@types`
--- files — is read once and split into dotted-identifier tokens; a type is
--- referenced if its full name is one of them. Tokens rather than a
--- substring search, because the first version of this used
--- `line:find(name)` and `Lib.Fs.Read` was then "referenced" by every
--- mention of `Lib.Fs.ReadAsync`. Measured on lib.nvim, that one difference
--- hid four real orphans.
---
--- **The corpus is the mapped tree, and that was measured rather than
--- assumed.** Two candidates were rejected by counting: adding the test
--- tree changed the result on neither lib.nvim nor runtime-analysis.nvim
--- (0 types referenced only from a spec), and no type in lib.nvim was
--- referenced only from a `.lua` file outside the map — 52 such files,
--- 0 references.
---
--- A type's own declaration line is not a use, but the rest of that line
--- is: `---@class Child : Parent` is the only place `Parent` may ever be
--- named, and dropping the whole line would have made every base class an
--- orphan.
---
--- `info`, matching `unreferenced-module` for the same reason: a published
--- type may legitimately be referenced only by a *consumer* annotating
--- against this library, which is outside anything this tree can see. Real
--- on the tree it was measured against — 24 in lib.nvim, one in
--- runtime-analysis.nvim, all four spot-checked by hand and none a false
--- positive — but not a failure.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
local function check_orphaned_types(ir, findings, opts)
  local root = opts.root:gsub("\\", "/"):gsub("/+$", "")

  ---Every declared type, and the node that owns it.
  local declared = {} ---@type table<string, { node: string, info: Docmap.TypeInfo }>
  local ran = false
  for _, id in ipairs(ir.order) do
    local detail = ir.nodes[id].types_detail
    if detail then
      ran = true
      for _, t in ipairs(detail) do
        declared[t.name] = { node = id, info = t }
      end
    end
  end
  if not ran or not next(declared) then
    return
  end

  local files, seen_file = {}, {}
  local function want(rel)
    if rel and not seen_file[rel] then
      seen_file[rel] = true
      files[#files + 1] = rel
    end
  end
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    want(node.source)
    for _, t in ipairs(node.types or {}) do
      want(t)
    end
  end

  local referenced = {}
  for _, rel in ipairs(files) do
    local fd = io.open(root .. "/" .. rel, "rb")
    if fd then
      for line in fd:lines() do
        local self_decl = line:match("^%s*%-%-%-@class%s+([%w_%.]+)")
          or line:match("^%s*%-%-%-@alias%s+([%w_%.]+)")
        for tok in line:gmatch("[%a_][%w_%.]*") do
          if tok ~= self_decl then
            referenced[tok] = true
          end
        end
      end
      fd:close()
    end
  end

  local names = {}
  for name in pairs(declared) do
    names[#names + 1] = name
  end
  table.sort(names)

  for _, name in ipairs(names) do
    if not referenced[name] then
      local entry = declared[name]
      add(
        findings,
        "info",
        "orphaned-class-alias",
        entry.node,
        { kind = entry.info.kind, name = name, file = entry.info.file }
      )
    end
  end
end

---One spec file: resolve its require-bound members against the tree.
---@param findings Docmap.Finding[]
---@param root string
---@param path string Absolute path of the spec file.
---@param idx Docmap.Docs.Index
---@param surface_of fun(module: string): { enumerable: boolean, members: table<string, boolean> }
local function check_one_test_file(findings, root, path, idx, surface_of)
  -- One read and one parse per spec per scan, shared with `coverage.resolve`
  -- (`core/spec_scan`).
  local facts = require("docmap.core.spec_scan").facts(path)
  if not facts then
    return
  end
  local bound, module_of, members = facts.bound, facts.module_of, facts.members

  if not next(module_of) then
    return
  end

  -- An `alias` bound by `local alias = require(…)` is itself a binding, so
  -- the ordinary case counts one. Anything above that is a name this file
  -- reuses, and the check says nothing about it.
  local rel = path:gsub("\\", "/"):gsub("^" .. vim.pesc(root .. "/"), "")
  local reported = {}
  for _, m in ipairs(members) do
    local module = module_of[m.alias]
    -- A field the spec sets itself (a seam, a stub) or only asserts to be absent (`eq(mod.removed, nil)`) names
    -- nothing that has to exist. A name starting with `__` is a metamethod or a test/debug hook, often set from
    -- another module (`term.__debug_draw`), and is not looked up.
    if
      module
      and bound[m.alias] == 1
      and not m.negative
      and m.field:sub(1, 2) ~= "__"
      and not facts.assigned[m.alias .. "." .. m.field]
    then
      local surface = surface_of(module)
      local key = module .. "." .. m.field
      -- `kit.async` after `local kit = require("lib.ui.kit")`: a field that is itself a module of the tree
      -- (a submodule reached through the alias) is a member, whatever the module's own table holds.
      if
        surface.enumerable
        and not surface.members[m.field]
        and not idx.modules[key]
        and not reported[key]
      then
        reported[key] = true
        add(
          findings,
          "warn",
          "test-references-missing",
          idx.modules[module],
          { file = rel, line = m.row + 1, alias = m.alias, field = m.field, module = module }
        )
      end
    end
  end
end

--- A spec that names a function which no longer exists.
---
--- `doc-references-missing` for the test tree — the same drift class from
--- the other side. `coverage.lua` already maps specs to functions in one
--- direction (`fn.tested`); this is the reverse, and it is where a rename
--- rots most quietly, because a spec can keep passing while naming
--- something gone: `eq(mod.removed, nil)` asserts exactly what a deleted
--- function returns.
---
--- **The coarse technique `coverage.lua` uses would be useless here.** It
--- counts bare identifiers, which errs toward "tested" — the safe direction
--- when the answer only adds a badge. Reversed, that same coarseness would
--- report every local variable in a spec as a missing function. So this
--- resolves a *qualified* shape instead: a `local mod = require("...")`
--- binding, and a `mod.field` access through it.
---
--- **Three classes of false positive, each found by measuring against a
--- real repository rather than reasoned about, and each answered here:**
---
--- 1. **A module-scope re-export.** `M.safe_sha = require("…").safe_sha` is
---    a real member, but `symbols.lua` deliberately drops require bindings
---    (`deps` owns them) and `functions.lua` never saw a declaration. Four
---    findings in this repo, all wrong. Answered by also reading the
---    module's own module-scope assignments.
--- 2. **A surface assembled at runtime.** `lib/init.lua` is literally
---    `return require(require("lib.config").strategy_module())`, and
---    `fs/path/object.lua` returns a `class.new("Path")` result whose
---    `new` no static reader can see. Five findings in lib.nvim, all wrong.
---    Answered by staying silent on any module that does not end in a bare
---    `return <ident>` for an `<ident>` bound to a table constructor — if
---    the surface cannot be enumerated, the check has nothing to say about
---    it.
--- 3. **A shadowing local.** `local config = { host = … }` inside a test
---    body, where the file also has `local config = require(…)` at the top.
---    One finding in runtime-analysis.nvim, wrong. Answered without a scope
---    model: a name declared more than once in a file is skipped entirely,
---    which is the same "fewer findings beat a confident wrong one" trade
---    `calls_heuristic` and `unreferenced-module` already make.
---
--- After all three, the measurement is 0 findings across this repo (694
--- member accesses), lib.nvim (786) and runtime-analysis.nvim (560) — three
--- trees with no such drift in them, which is the result a healthy tree
--- should produce.
---
--- `warn`, matching `doc-references-missing`: a spec naming something gone
--- is a real defect, and usually one the spec's own run would not catch.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
local function check_test_references(ir, findings, opts)
  local root = opts.root:gsub("\\", "/"):gsub("/+$", "")
  local tests_dir = root .. "/" .. (opts.tests_dir or "TESTS")

  local ok_files, files = pcall(function()
    return require("docmap.core.scan").walk_included(root, tests_dir, opts.exclude)
  end)
  if not ok_files or not files or #files == 0 then
    return
  end
  -- The walk lists in the host's order. Several specs naming one missing
  -- member give findings that tie in `run`'s sort, so they keep this order.
  table.sort(files)

  local idx = docs.build_index(ir)

  ---Module-scope members of `module` that no other stage records, plus
  ---whether its surface can be enumerated statically at all. One read per
  ---module, cached, and only for modules a spec actually names.
  ---@type table<string, { enumerable: boolean, members: table<string, boolean> }>
  local surface = {}
  local function surface_of(module)
    if surface[module] then
      return surface[module]
    end
    local id = idx.modules[module]
    local node = id and ir.nodes[id]
    local entry = { enumerable = false, members = {} }
    surface[module] = entry
    if not (node and node.source) then
      return entry
    end

    local lines = {}
    local fd = io.open(root .. "/" .. node.source, "r")
    if not fd then
      return entry
    end
    for line in fd:lines() do
      lines[#lines + 1] = line
    end
    fd:close()

    -- The exported table, and whether it is a plain one. A bare
    -- `return M` only: `return setmetatable(M, {...})` is how this tree
    -- adds a lazy `__index`, which is exactly a surface no static reader
    -- can enumerate, so it belongs with case 2 above rather than beside a
    -- literal table.
    local exported
    for i = #lines, 1, -1 do
      local name = lines[i]:match("^return%s+([%a_][%w_]*)%s*$")
      if name then
        exported = name
        break
      end
      if lines[i]:match("%S") and not lines[i]:match("^%s*%-%-") then
        break
      end
    end
    if not exported then
      return entry
    end
    local literal = false
    for _, line in ipairs(lines) do
      if
        line:find(exported, 1, true)
        and line:match("^local%s+" .. exported .. "%s*=%s*{%s*}%s*$")
      then
        literal = true
        break
      end
    end
    if not literal then
      return entry
    end

    -- A table the module fills at runtime (`setmetatable(M, …)` for a lazy field, `M["copy_" .. kind] = …`) has
    -- members no static reader sees: like a surface that is not a plain table, it has nothing to say.
    for _, line in ipairs(lines) do
      if
        line:find(exported, 1, true)
        and (
          line:find("setmetatable%(%s*" .. exported .. "%s*,")
          or line:match("^%s*" .. exported .. "%[[^%]]+%]%s*=[^=]")
        )
      then
        return entry
      end
    end

    entry.enumerable = true
    for _, line in ipairs(lines) do
      -- Looking for the name first costs a fraction of the patterns, which few lines match.
      local name = line:find(exported, 1, true)
        and (
          line:match("^%s*" .. exported .. "%.([%w_]+)%s*=")
          or line:match("^%s*function%s+" .. exported .. "[%.:]([%w_]+)%s*%(")
        )
      if name then
        entry.members[name] = true
      end
      -- A lazy field map (`keys = "viewer_keys"`, resolved by a `__index`): the field is a member when its value
      -- names a submodule of this module.
      local field, target
      if line:find('"', 1, true) then
        field, target = line:match('^%s*([%w_]+)%s*=%s*"([%w_]+)"%s*,?%s*$')
      end
      if field and idx.modules[module .. "." .. target] then
        entry.members[field] = true
      end
    end
    for _, s in ipairs(node.symbols or {}) do
      entry.members[docs.bare_name(s.name)] = true
    end
    for member in pairs(idx.fns_by_module[module] or {}) do
      entry.members[member] = true
    end
    return entry
  end

  for _, path in ipairs(files) do
    if path:sub(-4) == ".lua" then
      check_one_test_file(findings, root, path, idx, surface_of)
    end
  end
end

--- Strongly connected components of the **load-time** require graph.
---
--- Exported because two callers need exactly this: the drift check below, and
--- `docmap.diff`, which reports cycles a change introduced. Duplicating
--- Tarjan for the second one would have been two implementations of the one
--- thing in this module most likely to be subtly wrong.
---
--- Deferred requires — `require(...)` inside a function body, the standard way
--- this tree breaks initialisation order on purpose — are excluded, which is
--- why this builds its own adjacency instead of reusing `node.requires`. Run
--- against lib.nvim without that exclusion, every cycle reported was a
--- deliberate lazy load: a check that only ever fires on intentional code is
--- one people learn to skim past, so it would have cost the real ones too.
---
--- Iterative rather than recursive: the graph is as deep as the tree is wide
--- and Lua's default C stack is not something to spend here.
---@param ir Docmap.IR
---@return string[][] components Each sorted, each with at least two members.
function M.require_cycles(ir)
  local adj = {}
  for _, id in ipairs(ir.order) do
    adj[id] = {}
  end
  for _, edge in ipairs(ir.edges or {}) do
    if edge.kind == "require" and not edge.deferred and not edge.unordered and adj[edge.from] then
      adj[edge.from][#adj[edge.from] + 1] = edge.to
    end
  end

  local components = {}
  local index, low, on_stack, idx = {}, {}, {}, 0
  local stack = {}

  for _, start in ipairs(ir.order) do
    if index[start] == nil then
      -- Each frame carries its own child cursor, which is what turns the
      -- recursive formulation into a loop without changing the algorithm.
      local frames = { { id = start, child = 1 } }

      while #frames > 0 do
        local frame = frames[#frames]
        local id = frame.id

        if frame.child == 1 then
          index[id], low[id] = idx, idx
          idx = idx + 1
          stack[#stack + 1] = id
          on_stack[id] = true
        end

        local children = adj[id] or {}
        local advanced = false

        while frame.child <= #children do
          local child = children[frame.child]
          frame.child = frame.child + 1
          if index[child] == nil then
            frames[#frames + 1] = { id = child, child = 1 }
            advanced = true
            break
          elseif on_stack[child] then
            low[id] = math.min(low[id], index[child])
          end
        end

        if not advanced then
          if low[id] == index[id] then
            local component = {}
            repeat
              local popped = table.remove(stack)
              on_stack[popped] = false
              component[#component + 1] = popped
            until popped == id
            if #component > 1 then
              table.sort(component)
              components[#components + 1] = component
            end
          end

          table.remove(frames)
          local parent = frames[#frames]
          if parent then
            low[parent.id] = math.min(low[parent.id], low[id])
          end
        end
      end
    end
  end

  table.sort(components, function(a, b)
    return a[1] < b[1]
  end)
  return components
end

---Two places registering the same binding, where the second silently wins.
---
---The one check in this file that is meaningless for a plugin and valuable
---for a *config*. A Neovim config is where `<leader>ff` gets bound in
---`lua/bindings/mappings/telescope.lua` and again, months later, in
---`lua/plugins/fzf.lua` — after which one of them simply never fires, with
---nothing anywhere saying so. `:map <leader>ff` shows the winner and gives
---no hint that there was a loser.
---
---No new extraction: `core/bindings.lua` has collected `lhs`, `modes`,
---`buffer` and the registering line since it shipped. This is a check over
---data the artifact already carries.
---
---Three things it deliberately does not report, each of which would make it
---the noisy check nobody keeps enabled:
---
---  * **Buffer-local against global.** Shadowing a global map inside one
---    buffer is the mechanism, not a mistake — it is what `buffer = true` is
---    *for*. Only global-against-global is a conflict.
---  * **A non-literal `lhs`.** `bindings.lua` records `nil` rather than
---    guessing at `prefix .. "x"`, and two unknowns are not a known clash.
---  * **One call, several modes.** `vim.keymap.set({ "n", "v" }, ...)` is one
---    registration, and counting it twice would make every multi-mode map in
---    every config a finding.
---
---User commands are the same statement about a different namespace (two
---`nvim_create_user_command("Foo")` calls, the second wins), so they share
---this check rather than getting a near-identical second one.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
local function check_binding_conflicts(ir, findings)
  ---Registration sites per key, plus the human name of what that key means.
  ---
  ---The description is carried rather than parsed back out of the key. An
  ---earlier draft packed mode and `lhs` into one string separated by NUL and
  ---unpacked it with `%z`, which works under LuaJIT and **does not exist** in
  ---PUC Lua 5.4 — the interpreter `standalone/` is built against. Two fields
  ---cost nothing and cannot break on a host this file never sees.
  ---@type table<string, { what: string, sites: { node: string, line: integer, callee: string }[] }>
  local seen = {}
  ---Key order, so the findings come out in `ir.order` and not in whatever
  ---order `pairs` feels like — the same determinism `--check` needs
  ---everywhere else.
  ---@type string[]
  local order = {}

  ---@param key string
  ---@param what string
  ---@param node_id string
  ---@param binding Docmap.BindingSpec
  local function record(key, what, node_id, binding)
    if not seen[key] then
      seen[key] = { what = what, sites = {} }
      order[#order + 1] = key
    end
    local sites = seen[key].sites
    sites[#sites + 1] = { node = node_id, line = binding.line, callee = binding.callee }
  end

  for _, id in ipairs(ir.order) do
    for _, b in ipairs(ir.nodes[id].bindings or {}) do
      if b.kind == "keymap" and b.lhs and not b.buffer then
        for _, mode in ipairs(b.modes) do
          record(
            ("keymap/%s/%s"):format(mode, b.lhs),
            ("keymap %s in mode %s"):format(b.lhs, mode),
            id,
            b
          )
        end
      elseif b.kind == "usercmd" and b.name then
        record(("usercmd/%s"):format(b.name), ("user command :%s"):format(b.name), id, b)
      end
    end
  end

  for _, key in ipairs(order) do
    local entry = seen[key]

    -- Distinct *sites*, not distinct records: one call declaring several
    -- modes is recorded once per mode, with the same node and line each
    -- time, and is one registration.
    local at_seen, sites = {}, {}
    for _, site in ipairs(entry.sites) do
      local at = ("%s:%d"):format(site.node, site.line)
      if not at_seen[at] then
        at_seen[at] = true
        sites[#sites + 1] = site
      end
    end

    if #sites > 1 then
      local where = {}
      for _, site in ipairs(sites) do
        where[#where + 1] = ("%s:%d (%s)"):format(site.node, site.line, site.callee)
      end
      -- Reported against the *last* site, because that is the one that wins:
      -- the finding lands on the file whose author is most likely looking at
      -- it, rather than on the one whose binding silently disappeared.
      add(
        findings,
        "warn",
        "binding-conflict",
        sites[#sites].node,
        { what = entry.what, count = #sites, where = table.concat(where, ", ") }
      )
    end
  end
end

---Whether `name` stands anywhere in `content` as a whole word (`[%a_][%w_]*`, read from the left: in `1x` the word is
---`x`), other than on line `skip`. Looks for the name itself and stops at the first one: cutting a file into its words
---once per require was a third of the time of all checks.
---@param content string
---@param name string A name that is no word is never found.
---@param skip integer? 1-based line that does not count.
---@return boolean
function M.mentions(content, name, skip)
  if not name:match("^[%a_][%w_]*$") then
    return false
  end
  local from = 1
  local line, line_start = 1, 1
  while true do
    local a, b = content:find(name, from, true)
    if not a then
      return false
    end
    -- Digits right before it belong to no word; behind a letter or `_` it is the rest of a longer one.
    local before = a - 1
    while before > 0 and content:find("^%d", before) do
      before = before - 1
    end
    if
      not content:find("^[%w_]", b + 1) and (before == 0 or not content:find("^[%a_]", before))
    then
      while true do
        local newline = content:find("\n", line_start, true)
        if not newline or newline > a then
          break
        end
        line, line_start = line + 1, newline + 1
      end
      if line ~= skip then
        return true
      end
    end
    from = a + 1
  end
end

---A `require` bound to a local name that is never mentioned again.
---
---The mirror of `require-not-declared`: that one finds a dependency the
---module uses without declaring, this one finds a dependency it declares
---without using. Left behind by a refactor that removed the last call, and
---invisible afterwards — the line still reads like a dependency, the module
---still loads it, and nothing anywhere says it is dead weight.
---
---**Only aliased requires.** `require("x")` with no binding is a load for
---its side effects, which is a real and deliberate pattern (registering a
---backend, installing a metatable), and there is no name to look for.
---Reporting those would mean reporting the one shape that cannot be wrong.
---
---**The reference count is deliberately coarse**, the same way
---`Docmap.FunctionInfo.local_refs` is and for the same reason: a
---mention inside a comment or a string counts as a use. Over-counting errs
---toward "used", which is the safe direction — a missed dead require costs
---a line nobody deletes, a false one costs trust in the check.
---
---Measured before it was written: 144 aliased requires in this repository,
---none unreferenced. A check that fires on a healthy tree is a check people
---turn off, so knowing the floor is zero here mattered more than knowing it
---works on a fixture.
---
---**A package file whose imports are its exports is skipped**
---(`Docmap.LangBackend.module_file_reexports`): `from . import sub` in
---a Python `__init__.py` is how `pkg.sub` becomes reachable, a use no name
---search can see.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
local function check_unused_requires(ir, findings, opts)
  local read = require("lib.nvim.fs.read")
  local registry = require("docmap.core.lang_registry")
  local root = (tostring(opts.root):gsub("\\", "/"):gsub("/+$", ""))

  ---@param node Docmap.Node
  ---@return boolean
  local function reexports(node)
    local backend = node.language and registry.get(node.language)
    return backend ~= nil
      and backend.module_file_reexports == true
      and node.source:match("([^/]+)$") == backend.module_file
  end

  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    -- `requires_raw` is scan-internal and absent from a rehydrated artifact
    -- (see `to_json`'s own note on why it is not serialised), so this check
    -- runs on a live scan and quietly does nothing on anything else rather
    -- than reporting every require in a loaded map as unused.
    if node.source and node.requires_raw and #node.requires_raw > 0 and not reexports(node) then
      local content = read(root .. "/" .. node.source)
      if content then
        for _, req in ipairs(node.requires_raw) do
          if req.alias then
            -- The requiring line itself is skipped: the binding occurrence
            -- is not a use of the binding.
            if not M.mentions(content, req.alias, req.line) then
              add(
                findings,
                "info",
                "unused-require",
                id,
                { file = node.source, line = req.line, module = req.module, alias = req.alias }
              )
            end
          end
        end
      end
    end
  end
end

---An `@example` block that is not valid Lua.
---
---Extraction and rendering already existed — `functions.lua` collects the
---block, the annotation popup shows it — so this is one call to the
---interpreter's own parser over text already in the IR. An example that does
---not parse is documentation demonstrating something that cannot be typed.
---
---**Two attempts, not one.** An `@example` is as often a fragment as a
---chunk: `{ timeout = 5000 }` is a perfectly good illustration of an options
---table and not a valid statement. Parsed as a chunk first, then as an
---expression (`return (…)`), and only reported when both fail. Without the
---second attempt this check would fire on the most common shape of example
---there is, which is the definition of a check nobody keeps.
---
---**Accurate about its evidence.** No tree in this ecosystem uses `@example` —
---measured before writing it: zero blocks in this repository, and none in
---the thirty-odd sibling plugins. So the false-positive question is settled
---against fixtures and reasoning, not against real usage, and this check has
---never fired on anything real. Recorded because "cheapest real check in the
---backlog" (`IDEAS.md` §1.2) was true about the cost and optimistic about
---the *real*.
---
---`loadstring or load`: the first exists under LuaJIT, the second under PUC
---Lua 5.4 with string support. `standalone/` runs the second.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
local function check_examples(ir, findings)
  local loader = loadstring or load
  if not loader then
    return
  end
  for _, id in ipairs(ir.order) do
    for _, fn in ipairs(ir.nodes[id].functions or {}) do
      if fn.example and vim.trim(fn.example) ~= "" then
        local ok_chunk, err = loader(fn.example, "@example")
        if not ok_chunk then
          local ok_expr = loader("return (" .. fn.example .. "\n)", "@example")
          if not ok_expr then
            add(findings, "warn", "example-does-not-parse", id, {
              fn = fn.name,
              -- The chunk error, not the expression one: the reader wrote
              -- a statement far more often than a value, so that message
              -- points at what they meant.
              error = (tostring(err):gsub('^%[string "@example"%]:', "line ")),
            })
          end
        end
      end
    end
  end
end

---A consumer requires something under this library's namespace that this
---library does not have.
---
---The check half of the endpoint-coverage idea, and the *only* half
---that can be a check.
---
---## Why the obvious one was not built
---
---"A module no consumer requires" is the finding this section invites, and it
---cannot be an assertion. `core/consumers.lua`'s own header says why: the
---number is a floor, not a fact — a project not in the set, a map not
---regenerated since its last require was added, and a user who never
---committed a map are all invisible and all normal. Against `lib.nvim` it
---would raise 33 findings today, nearly all of them wrong, and a check whose
---premise is "I may not have seen all your consumers" is a check nobody can
---act on. It stays a report, where the caveat can be read.
---
---This direction has no such problem. A consumer's map says, in writing,
---that it requires `lib.nvim.thing`; if the library has no such module, that
---is a positive claim about data that exists. Two explanations, both worth
---knowing and both named in the message: the consumer is broken right now, or
---its map predates a rename it has already followed in code.
---
---`warn`, not `error`. The stale-map explanation is real and common, and a
---library failing its own CI because a downstream project has not
---regenerated would make this the check people disable rather than the one
---they read.
---
---**Inert unless `opts.consumers` names a directory.** Most projects are not
---libraries with a knowable consumer set, and a check that silently reads
---whatever happens to sit beside a checkout would be guessing at the most
---important input it has.
---
---Measured before it shipped: 29 sibling maps, 0 broken references. A check
---that fires on a healthy ecosystem is a check people turn off, so knowing
---the floor is zero mattered more than knowing it works on a fixture.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
local function check_consumer_requires(ir, findings, opts)
  local dir = opts.consumers
  if not dir or dir == "" then
    return
  end

  local consumers = require("docmap.core.consumers")
  local root = (tostring(opts.root):gsub("\\", "/"):gsub("/+$", ""))
  local maps = consumers.load((tostring(dir):gsub("\\", "/"):gsub("/+$", "")), root)
  if #maps == 0 then
    return
  end

  local namespaces = consumers.namespaces(ir)
  local mine = {}
  for _, id in ipairs(ir.order) do
    local module = ir.nodes[id].module
    if module then
      mine[module] = true
    end
  end

  ---@type table<string, string[]>
  local broken = {}
  local order = {}
  for _, map in ipairs(maps) do
    for _, id in ipairs(map.ir.order or {}) do
      local node = map.ir.nodes[id]
      for _, ext in ipairs((node and node.requires_external) or {}) do
        -- Only under a namespace this library owns. A consumer requiring
        -- `plenary.async` or `vim.fn` is not this library's business, and
        -- reporting every foreign require would bury the one that matters.
        local ns = ext:match("^([^.]+)") or ext
        if namespaces[ns] and not mine[ext] then
          if not broken[ext] then
            broken[ext] = {}
            order[#order + 1] = ext
          end
          local who = broken[ext]
          -- A set by construction: one consumer requiring the same missing
          -- module from six of its files is one broken consumer.
          local seen = false
          for _, name in ipairs(who) do
            if name == map.name then
              seen = true
              break
            end
          end
          if not seen then
            who[#who + 1] = map.name
          end
        end
      end
    end
  end

  table.sort(order)
  for _, module in ipairs(order) do
    local who = broken[module]
    table.sort(who)
    add(
      findings,
      "warn",
      "consumer-require-missing",
      nil,
      { module = module, who = table.concat(who, ", ") }
    )
  end
end

--- A cycle among load-time requires is the one that actually breaks: two
--- modules that require each other at the top of the file get a
--- half-initialised table on the second one in, and the failure reads as
--- anything but a cycle. Reported at `warn`, so `--check` does not go red over
--- a deliberate one.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
local function check_require_cycles(ir, findings)
  for _, component in ipairs(M.require_cycles(ir)) do
    local names = {}
    for _, member in ipairs(component) do
      names[#names + 1] = ir.nodes[member].module or member
    end
    local joined = table.concat(names, " → ")
    -- Reported once per member, not once per cycle: findings attach to a
    -- node, and a cycle with no node attached is unclickable in the HTML
    -- findings table and unjumpable in the quickfix list.
    for _, member in ipairs(component) do
      add(findings, "warn", "require-cycle", member, { count = #component, members = joined })
    end
  end
end

--- A `require()` of a module inside this tree's **own** namespace that no file
--- in the tree declares.
---
--- The gap this closes: an unresolvable require lands in `requires_external`,
--- which is the same place a genuine third-party dependency lands. That is
--- correct for `plenary.async` and silently wrong for
--- `docmap.brwose.trail` — a typo, a module that was renamed, or one
--- deleted while a caller kept requiring it. All three break at runtime, and
--- none of them look any different in the map from a dependency the scan was
--- never meant to cover.
---
--- Telling them apart on the **first path segment**: a require whose leading
--- segment matches one this tree declares as its own is a claim about this
--- tree, and this tree is exactly what the scan can be authoritative about.
--- `lib.nvim.fs` from a `docmap`-rooted tree is somebody else's
--- module and unknowable from here; `docmap.anything` is not.
---
--- Whole first segment, never a raw string prefix — `docmap` must not
--- match a `docmapx.util` that happens to start with the same letters.
---
--- The one false positive left is a project deliberately split across repos
--- under one namespace, and it already has an answer: `opts.tag_files` is the
--- declaration that a prefix lives in another project's map, so anything it
--- covers is skipped. Matched the same way `tagfiles.lua` matches it, because
--- two different notions of "covered by a tag file" would be a bug waiting to
--- be found by whoever configures one.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
local function check_require_not_declared(ir, findings, opts)
  -- The first segments this tree claims, per file extension: a Kotlin package `io.x` is no claim about what a
  -- Python file means by `import io`, and `lua/telescope/_extensions/x.lua` plugs into Telescope's namespace
  -- rather than owning it, so `require("telescope.pickers")` is the third-party plugin, not a typo.
  -- A directory (a package, `lua/demo/init.lua`) has no extension of its own: it speaks for the languages of the
  -- files below it.
  local function ext_of(path)
    return (path or ""):match("%.([^./]+)$")
  end
  local exts_of = {}
  for _, id in ipairs(ir.order) do
    local ext = ext_of(ir.nodes[id].path)
    local up = ir.nodes[id].parent
    while ext and up and ir.nodes[up] do
      exts_of[up] = exts_of[up] or {}
      exts_of[up][ext] = true
      up = ir.nodes[up].parent
    end
  end
  local own = {}
  local any = false
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    local mod = node.module
    if mod and not mod:find("._extensions", 1, true) then
      local mine = ext_of(node.path)
      -- A package whose module is its own `init` file has no file node below it: any language may mean it.
      for ext in pairs(mine and { [mine] = true } or exts_of[id] or { ["*"] = true }) do
        own[ext] = own[ext] or {}
        own[ext][mod:match("^[^.]+") or mod] = true
        any = true
      end
    end
  end
  if not any then
    return
  end

  local tag_files = opts.tag_files or {}
  ---@param mod string
  ---@return boolean
  local function tagged(mod)
    for prefix in pairs(tag_files) do
      if mod == prefix or mod:sub(1, #prefix + 1) == prefix .. "." then
        return true
      end
    end
    return false
  end

  -- The same index `deps.build` resolved against, not a second walk deciding
  -- the same question — "does this module exist in the tree" must have one
  -- answer, or a require can be an edge and a finding at once.
  local by_module = require("docmap.core.deps").module_index(ir)

  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]

    -- `requires_raw` rather than `requires_external`, purely for the line
    -- numbers: a file can require the same missing module twice, and
    -- "somewhere in this file" is not an answer. It is available because
    -- checks run against the in-memory IR straight after the scan — it is
    -- deliberately not serialized into the artifact.
    local reported = {}
    -- A package node (`lua/demo/init.lua` as `lua/demo`) reads as the languages of the files below it.
    local mine = ext_of(node.path)
    local langs = mine and { [mine] = true } or exts_of[id] or {}
    ---@param segment string
    ---@return boolean
    local function is_own(segment)
      if own["*"] and own["*"][segment] then
        return true
      end
      for ext in pairs(langs) do
        if own[ext] and own[ext][segment] then
          return true
        end
      end
      return false
    end
    for _, req in ipairs(node.requires_raw or {}) do
      local mod = req.module
      if
        is_own(mod:match("^[^.]+"))
        and mod ~= node.module
        and not by_module[mod]
        and not reported[mod]
        and not tagged(mod)
      then
        reported[mod] = true
        add(findings, "warn", "require-not-declared", id, { module = mod, line = req.line })
      end
    end
  end
end

--- Architectural layering, expressed as module-path prefixes: modules under
--- `rule.from` may not require modules under `rule.to`, or, in the sibling
--- form, no direct child of `rule.siblings` may require another one; targets
--- under a `rule.allow` prefix are exempt in both forms. Opt-in via
--- `opts.layers`, because a layering that is not declared cannot be violated —
--- there is no generic default that would be true of an arbitrary tree.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
local function check_layers(ir, findings, opts)
  local rules = opts.layers or {}
  if #rules == 0 then
    return
  end

  -- What "breaks a rule" means lives in `core/layers.lua`, which also lays the
  -- tree out in bands for the Layers view of the page: one function decides
  -- for both, so the picture cannot mark an edge this check does not report.
  local crossing = require("docmap.core.layers").crossing

  for _, edge in ipairs(ir.edges or {}) do
    if edge.kind == "require" then
      local from = ir.nodes[edge.from]
      local to = ir.nodes[edge.to]
      if from.module and to.module then
        for _, rule in ipairs(rules) do
          local from_layer, to_layer = crossing(from.module, to.module, rule)
          if from_layer then
            add(findings, "warn", "layer-violation", edge.from, {
              from = from.module,
              to = to.module,
              from_layer = from_layer,
              to_layer = to_layer,
              -- Carried as a value rather than a second template: the
              -- rule's `why` is the *caller's* prose, not this
              -- catalogue's, so it is never translatable and never
              -- belongs in the catalog.
              why = rule.why and (" — " .. rule.why) or "",
            })
          end
        end
      end
    end
  end
end

--- `@see` is only useful if its target actually resolves to something in the
--- map — same reasoning as `dead-readme-link` for README links. A target
--- resolves against a node's `module` path, a qualified `module.bare_name`,
--- or a function's raw declared name (e.g. "M.scan_full", as written).
---
--- A `---@class` or `---@alias` of the tree is a target as well (`---@see MyProvider`): a type is something to read
--- about, and it is declared in the source files the map covers and in each node's `@types` file.
---
--- A target in a tree this one only requires from (`lib.lua.strings.safe.clean`, with `lib.nvim.…` required somewhere)
--- is not judged: the map holds nothing about that tree. The first segment decides, and one that also names a module
--- of this tree is this tree's.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts?
local function check_see_targets(ir, findings, opts)
  -- The same name -> entity index the documentation-reference resolver uses
  -- (`docs.build_index`), rather than a second loop building a boolean
  -- version of it here. Two answers to "what names does this tree export"
  -- would drift, and this plugin exists to notice that kind of thing.
  -- `idx.exact` holds exactly what this check used to collect: module
  -- paths, declared function names, and qualified `module.bare` forms.
  local known = require("docmap.core.docs").build_index(ir).exact

  -- Only read when a target does not resolve, and only the files that can declare a type.
  local types
  local function is_type(target)
    if not types then
      types = {}
      local root = opts and opts.root and opts.root:gsub("\\", "/"):gsub("/+$", "")
      local seen = {}
      local function read(rel)
        if not root or not rel or seen[rel] then
          return
        end
        seen[rel] = true
        local fd = io.open(root .. "/" .. rel, "rb")
        if not fd then
          return
        end
        for line in fd:lines() do
          local name = line:match("^%s*%-%-%-@class%s+%b()%s*([%w_%.]+)")
            or line:match("^%s*%-%-%-@class%s+([%w_%.]+)")
            or line:match("^%s*%-%-%-@alias%s+([%w_%.]+)")
          if name then
            types[name] = true
          end
        end
        fd:close()
      end
      for _, id in ipairs(ir.order) do
        local node = ir.nodes[id]
        read(node.source)
        for _, t in ipairs(node.types or {}) do
          read(t)
        end
      end
    end
    return types[target] == true
  end

  local own, foreign = {}, {}
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    if node.module then
      own[node.module:match("^[^.]+") or ""] = true
    end
    for _, ext in ipairs(node.requires_external or {}) do
      foreign[ext:match("^[^.]+") or ""] = true
    end
  end
  local function elsewhere(target)
    local first = target:match("^([%w_%-]+)%.")
    return first ~= nil and foreign[first] == true and not own[first]
  end

  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    for _, fn in ipairs(node.functions) do
      for _, target in ipairs(fn.see) do
        if not known[target] and not is_type(target) and not elsewhere(target) then
          add(findings, "warn", "dead-see-target", id, { fn = fn.name, target = target })
        end
      end
    end
  end
end

--- `---@type Foo` on a local table, when fields are LATER assigned onto
--- that same table, is a real LuaLS defect class rather than a style nit:
--- it produces `missing-fields` and "fields cannot be injected"
--- diagnostics on every one of those assignments, because `@type` tells
--- the language server "this value already has exactly this shape", and a
--- later `x.foo = ...` looks like an attempt to add a field the type never
--- declared. `---@class X : Foo` (optionally with a `@see` on the type
--- definition) is the annotation that actually means "this table's own
--- shape, which happens to satisfy `Foo`" — declaring it lets the table
--- keep growing fields instead of freezing it at the literal.
---
--- **Both halves are verified, not assumed — this took two real, wrong
--- attempts to get right, both against a real config, and both worth
--- keeping as the reason for the shape below:**
---
--- 1. A `---@type` line only counts when it is immediately adjacent to the
---    file's first real code line — `---@type` always applies to the
---    statement right after it. An earlier version of this check read
---    `scan.parse_header`'s `tags.type` (the first `@type` tag anywhere in
---    the leading comment run, however far from any code), and
---    misattributed an unrelated LOCAL variable's own, entirely correct
---    `@type` to the module whenever nothing but comments, blank lines or
---    a divider sat between the header prose and that local's declaration
---    (`config.neotest.init.icons`, an `@alias` block in between).
--- 2. Adjacency alone is not enough either — fixed second, after adjacency
---    was verified against real data and STILL fired on files where
---    nothing was ever assigned to the annotated local at all. The
---    previous version used `#node.functions` (does this FILE have any
---    functions anywhere) as a stand-in for "are fields assigned to THIS
---    local" — two unrelated questions. `autocmds.general.defaults` was
---    the case that exposed it: `AUTOCMDS_GENERAL_DEFAULTS` is a complete,
---    static `---@type` table, never touched again; the file's one
---    function lives on a SEPARATE `local M = {}` that merely returns it.
---    `@type` there was already correct, and converting it to `@class`
---    would have added a needless global type name for no real defect.
---    So this now greps the rest of the file for an actual assignment onto
---    that local's own name (`name.field = ...` or the `function
---    name.field(...)` sugar for the same thing) and fires only when at
---    least one is found — the exact shape the LuaLS diagnostic itself
---    requires to exist.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
local function check_type_vs_class(ir, findings, opts)
  local root = opts.root:gsub("\\", "/"):gsub("/+$", "")

  ---The `@type` tag and the local name it annotates, read off the line
  ---immediately before the file's first real code line — nil unless that
  ---line is both a `---@type` tag AND the next line is a `local NAME = `
  ---assignment. Returns `nil` for a `---@type` on anything else (a
  ---parameter-typed local reused later, a scalar): only a table literal is
  ---even a candidate for the "fields injected later" defect this check
  ---exists for.
  ---@param path string
  ---@return string|nil declared_type
  ---@return string|nil local_name
  ---@return string[]|nil rest_of_file  # remaining lines, for the field-assignment scan below
  local function adjacent_type_tag(path)
    local fd = io.open(path, "r")
    if not fd then
      return nil, nil, nil
    end
    local prev
    local declared, name
    local rest = {}
    local in_header = true
    for line in fd:lines() do
      if in_header then
        if not line:match("^%s*%-%-") and line:match("%S") then
          in_header = false
          if prev then
            declared = prev:match("^%-%-%-@type%s+(.+)$")
          end
          if declared then
            name = line:match("^local%s+([%w_]+)%s*=%s*{")
            if not name then
              -- Not a table literal on that line -- nothing to check.
              declared = nil
            end
          end
          if not declared then
            -- Almost every file: the rest of it has nothing to say.
            break
          end
        else
          prev = line
        end
      end
      if not in_header then
        rest[#rest + 1] = line
      end
    end
    fd:close()
    if not declared then
      return nil, nil, nil
    end
    return declared, name, rest
  end

  ---How many times `name` is assigned a field after its own declaration.
  ---@param name string
  ---@param lines string[]
  ---@return integer
  local function count_field_assignments(name, lines)
    local escaped = name:gsub("%p", "%%%0")
    local assign = "^%s*" .. escaped .. "%.[%w_]+%s*="
    local method = "^%s*function%s+" .. escaped .. "%.[%w_]+%s*%("
    local n = 0
    for _, line in ipairs(lines) do
      if line:match(assign) or line:match(method) then
        n = n + 1
      end
    end
    return n
  end

  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    if node.source then
      local declared_type, name, rest = adjacent_type_tag(root .. "/" .. node.source)
      if declared_type and name and rest then
        local n = count_field_assignments(name, rest)
        if n > 0 then
          add(
            findings,
            "warn",
            "type-vs-class",
            id,
            { module = node.module or id, name = name, type = declared_type, count = n }
          )
        end
      end
    end
  end
end

--- Comma-split the raw signature parameter list into declared names, in
--- source order. `...` is kept as its own token (both checks below treat it
--- specially rather than dropping it silently) so a caller comparing
--- positions still sees a real entry there instead of the list quietly
--- shifting.
---
--- Exported (not `local`) because `doccoverage.lua` (R4) needs the same
--- "how many params does the signature actually declare" question
--- `undocumented-param` already answers, and duplicating the comma-split
--- would be a second place for the two to quietly disagree.
---@param fn Docmap.FunctionInfo
---@return string[]
function M.declared_param_names(fn)
  local inside = fn.signature:match("%((.-)%)")
  local names = {}
  if not inside or inside == "" then
    return names
  end
  for token in inside:gmatch("[^,]+") do
    token = vim.trim(token)
    if token ~= "" then
      names[#names + 1] = token
    end
  end
  return names
end

---Is the parameter `documented` in an `@param` line the one the signature calls `declared`? `_` and `_prev` say "not
---used here"; the doc line keeps the name the caller knows. `...` has no name to compare. One answer for
---`param-name-mismatch` and for the coverage number (`doccoverage`).
---@param declared string
---@param documented string
---@return boolean
function M.same_param(declared, documented)
  return declared == "..."
    or declared == documented
    or declared == "_"
    or declared == "_" .. documented
end

---Are the parameters of a function without any `@param` line described elsewhere? Also asked by `doccoverage`.
---
---A function documented entirely through @overload — zero @param lines, its real parameter list living inside the
---fun(...) literals instead — is not undocumented; @overload is the alternative convention to credit, not a gap. It
---counts when one overload's own parsed params cover the declared count. TypeScript is the same case: the type stands
---in the signature, and a doc comment without any `@param` is its normal form. A function that has *some* @param lines
---but fewer than the signature declares is incomplete, overloads and types or not.
---@param fn Docmap.FunctionInfo
---@param language string?
---@param declared integer How many parameters the signature declares.
---@return boolean
function M.params_elsewhere(fn, language, declared)
  if #fn.params > 0 then
    return false
  end
  if language == "ts" or language == "tsx" then
    return true
  end
  for _, ov in ipairs(fn.overload or {}) do
    if #ov.params >= declared then
      return true
    end
  end
  return false
end

--- Text-based heuristic, not a real arity check: counts comma-separated
--- names in the raw signature parameter list and compares against the
--- number of `@param` lines. Deliberately `info`, not `warn`/`error` — a
--- complex signature (default-valued table unpacking, `...`) can make this
--- heuristic wrong, and it should never be the thing that fails `--check`.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
local function check_undocumented_params(ir, findings)
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    -- A language with no per-parameter documentation convention cannot fail
    -- this check, and reporting it would be reporting the absence of
    -- something that cannot be present — the same reason `missing-module-tag`
    -- skips a language whose identity is its path. Zig documents a
    -- declaration with one `///` block; an assembly label has no parameter
    -- list to name at all.
    local params_documentable = M.applies("undocumented-param", node)
    for _, fn in ipairs(node.functions) do
      -- `@internal` says this is implementation, not published surface, so
      -- the documentation bar is the author's own. Nagging about it is how a
      -- heuristic check earns its way onto someone's ignore list.
      if params_documentable and not fn.internal then
        local declared = 0
        for _, token in ipairs(M.declared_param_names(fn)) do
          if token ~= "..." then
            declared = declared + 1
          end
        end
        if declared > #fn.params then
          if not M.params_elsewhere(fn, node.language, declared) then
            add(
              findings,
              "info",
              "undocumented-param",
              id,
              { fn = fn.name, declared = declared, documented = #fn.params }
            )
          end
        end
      end
    end
  end
end

--- R5: `undocumented-param` only ever compares *counts*, so a renamed
--- parameter whose `@param` line was never updated — the signature says
--- `path`, the doc still says `file` — passes it silently as long as both
--- lists are the same length. This compares the *names* at each shared
--- position instead.
---
--- Positional, not set-based: Lua has no keyword arguments, so "the doc's
--- third `@param` describes the signature's third parameter" is the actual
--- contract a reader relies on, not "every doc name appears somewhere in the
--- signature" (which would happily accept two params silently swapped).
---
--- Deliberately `info`, same reasoning as `undocumented-param`: text-based,
--- can be wrong on a signature this heuristic does not really understand,
--- and must never be the thing that fails `--check`.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
local function check_param_name_mismatch(ir, findings)
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    for _, fn in ipairs(node.functions) do
      if not fn.internal then
        local declared = M.declared_param_names(fn)
        local doc_params = fn.params
        -- A colon-declared method's own `self` is Lua's implicit sugar, so
        -- `declared_param_names` never sees it — but documenting it
        -- explicitly (`---@param self Foo`) is common and legitimate LuaCATS
        -- style, verified against this repo's own `Lru:get`/`Lru:put`.
        -- Left uncorrected, every such function would misreport every real
        -- parameter shifted one position early. Skipping the doc's leading
        -- `self` line realigns the comparison instead of guessing it away.
        if fn.name:find(":") and doc_params[1] and doc_params[1].name == "self" then
          local shifted = {}
          for i = 2, #doc_params do
            shifted[#shifted + 1] = doc_params[i]
          end
          doc_params = shifted
        end
        local n = math.min(#declared, #doc_params)
        for i = 1, n do
          local sig_name = declared[i]
          local doc_name = doc_params[i].name
          if not M.same_param(sig_name, doc_name) then
            add(
              findings,
              "info",
              "param-name-mismatch",
              id,
              { fn = fn.name, index = i, documented = doc_name, actual = sig_name }
            )
          end
        end
      end
    end
  end
end

--- Functions nothing appears to use.
---
--- The trap this check is built around, stated plainly: **a library consists
--- of functions with no internal caller by design.** That is what a library
--- is. A naive "no callers ⇒ dead" would report most of the published API of
--- any tree worth mapping, and be switched off the same day. So it fires in
--- two tiers.
---
--- Always on, because there the statement holds:
---   * a **file-local** function (`local function foo`) that its own file
---     never mentions again, and that no call edge reaches;
---   * an `@internal` function no call edge reaches — the tag is the author
---     saying this is not surface, so "nobody calls it" is a real finding.
---
--- Only with `opts.dead_code`, because there it is a question rather than an
--- answer: any other function with no caller in the tree.
---
--- Three things deliberately count as "used", each because it would otherwise
--- produce a confident wrong answer:
---   * `local_refs` — a function passed as a *value* (`vim.system(cmd,
---     on_exit)`) has no call site naming it, and flagging every callback in
---     the tree is exactly the failure this check must not have;
---   * a heuristic call edge, even though it is a guess — for *this* question
---     a guess that something is used is the safe direction;
---   * being someone's `@see` target, which is a documented relationship.
---
--- A colon-declared method (`function Lru:put()`) is qualified on a table
--- exactly as `M.foo` is, just spelled with `:` — not a private local.
--- Treating it as file-local would be doubly wrong: not only is it not
--- private, but `calls.lua`'s callee resolution has no case for method-call
--- syntax at all (`self:put(...)` never becomes a call edge, colon call
--- sites are structurally invisible to it), so every colon method in the
--- tree would be misreported as dead the moment its only callers use `:`.
--- Verified against this repo's own `Lru:get`/`Lru:put`
--- (`lua/lib/lua/memo/lru.lua`), which are the public API and are called
--- only from other files, only via `:` — an earlier name-shape heuristic
--- here (`"^%u[%w_]*%."`, requiring a literal dot) flagged both as dead by
--- default; run against this tree it produced 76 findings where checking the
--- declared name for `:` as well as `.` produces 0.
---
--- Never above `info`, and never a reason for `--check` to fail: dynamic
--- dispatch is invisible to the scanner (`lib.nvim.require`'s metatable and
--- lazy strategies call things that appear nowhere in the source), so a
--- confident verdict here is not available at any severity.
---Every function `key` (`id .. "#" .. fn.name`) this tree's own static
---analysis considers "used" — a real call edge, a `@see` reference, or a
---non-zero `local_refs` count (a function passed as a *value*, which never
---gets a call edge no matter how public its name is). Exactly the definition
---`check_dead_functions` below is built around, extracted so a second
---consumer — `docmap.core.telemetry_join`'s static x runtime join,
---ecosystem.md step 8 — reads the identical "has a static caller" set rather
---than a second, potentially-drifting reimplementation of it. See that
---check's own doc-comment for the full reasoning behind each of the three
---signals folded in here.
---@param ir Docmap.IR
---@return table<string, true> used key -> true for every function this analysis considers used
function M.used_keys(ir)
  local called = {}
  for _, e in ipairs(ir.edges or {}) do
    if (e.kind == "call" or e.kind == "bridge") and e.to and e.to_fn then
      called[e.to .. "#" .. e.to_fn] = true
    end
  end

  -- Anything a `@see` points at is documented as related, which is a use.
  local seen_by_see = {}
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    for _, fn in ipairs(node.functions) do
      for _, target in ipairs(fn.see or {}) do
        seen_by_see[target] = true
      end
    end
  end

  local used = {}
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    for _, fn in ipairs(node.functions) do
      local key = id .. "#" .. fn.name
      local bare = fn.name:match("([%w_]+)$") or fn.name
      if
        called[key]
        or seen_by_see[fn.name]
        or seen_by_see[bare]
        or (node.module and seen_by_see[node.module .. "." .. bare])
        or (fn.local_refs or 0) > 0
      then
        used[key] = true
      end
    end
  end
  return used
end

---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
local function check_dead_functions(ir, findings, opts)
  local used = M.used_keys(ir)

  -- ecosystem.md step 8: a runtime call is stronger evidence than this
  -- check's own static analysis can ever produce for the exact case it is
  -- weakest at — a callback bound as a value, or dynamic dispatch, both
  -- structurally invisible to a call-edge scan. `by_key` is `nil` whenever
  -- `runtime-analysis.nvim` is not installed or telemetry was never enabled
  -- for this tree, in which case every lookup below is simply absent and
  -- this check behaves exactly as it always has — telemetry only ever
  -- *suppresses* a finding here, never manufactures one, matching the design
  -- doc's own "never above info, never a reason for --check to fail" rule
  -- for this check applying equally to what evidence can silence it.
  local telemetry_join = require("docmap.core.telemetry_join")
  local namespace = telemetry_join.namespace(opts)
  local data = namespace and telemetry_join.load(namespace)
  local by_key = data and telemetry_join.by_key(ir, data)

  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    for _, fn in ipairs(node.functions) do
      local key = id .. "#" .. fn.name
      -- `commands["new"]` is an entry of a table, reached through its key; an
      -- exported JS/TS function is public by its keyword, not by its name.
      local file_local = not fn.name:find("[.:%[]") and not fn.exported

      if not used[key] then
        local row = by_key and by_key[key]
        if row and row.calls > 0 then
          goto continue
        end

        -- Three genuinely different statements, so three catalog entries
        -- rather than one sentence with a clause spliced in. A translator
        -- needs to see them apart; a reader of this code does too.
        local variant
        if file_local then
          variant = "file-local"
        elseif fn.internal then
          -- `M._reset`: the underscore marks a hook for the specs, and one of them names it (`coverage.resolve`).
          local hook = fn.tested and fn.name:find("[.:]_[%w_]*$")
          variant = not hook and "internal" or nil
        elseif opts.dead_code then
          variant = "no-caller"
        end

        if variant then
          add(findings, "info", "dead-function", id, { variant = variant, fn = fn.name })
        end
      end
      ::continue::
    end
  end
end

--- A Tauri command nothing invokes, or an `invoke` that reaches no command.
---
--- `info`, and silent wherever one of the two sides is not known in full; `core/bridges.lua` (`M.orphans`) says when
--- that is. Needs a live scan: a map read from disk has no raw calls.
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
local function check_bridge_orphans(ir, findings, opts)
  local root = (tostring(opts.root):gsub("\\", "/"):gsub("/+$", ""))
  local safe_fs = require("docmap.core.safe_fs")
  local orphans = require("docmap.core.bridges").orphans(ir, M.is_test_path, function(path)
    return (safe_fs.read(root, root .. "/" .. path))
  end)
  for _, orphan in ipairs(orphans) do
    local node = ir.nodes[orphan.node]
    add(findings, "info", "bridge-orphan", orphan.node, {
      variant = orphan.variant,
      file = node.source or node.path,
      line = orphan.line,
      command = orphan.command,
      fn = orphan.fn,
    })
  end
end

---Run every check and return findings sorted by severity.
---@param ir Docmap.IR
---@param opts Docmap.Opts
---@return Docmap.Finding[]
function M.run(ir, opts)
  local findings = {}

  check_summaries(ir, findings)
  check_examples(ir, findings)
  check_module_paths(ir, findings, opts)
  check_many_modules(ir, findings)
  check_readmes(ir, findings, opts)
  check_readme_links(ir, findings, opts)
  check_doc_references(ir, findings)
  check_sibling_references(ir, findings, opts)
  check_tools_spec(ir, findings)
  check_feature_modules(ir, findings)
  check_orphans(ir, findings, opts)
  check_tag_requires(ir, findings)
  check_orphaned_types(ir, findings, opts)
  check_test_references(ir, findings, opts)
  check_binding_conflicts(ir, findings)
  check_require_cycles(ir, findings)
  check_require_not_declared(ir, findings, opts)
  check_unused_requires(ir, findings, opts)
  check_consumer_requires(ir, findings, opts)
  check_layers(ir, findings, opts)
  check_see_targets(ir, findings, opts)
  check_type_vs_class(ir, findings, opts)
  check_undocumented_params(ir, findings)
  check_param_name_mismatch(ir, findings)
  check_dead_functions(ir, findings, opts)
  check_bridge_orphans(ir, findings, opts)

  for _, extra in ipairs(opts.extra_checks or {}) do
    for _, f in ipairs(extra(ir, opts) or {}) do
      findings[#findings + 1] = f
    end
  end

  -- `opts.checks` last, so it reaches `extra_checks` results too: a project
  -- that writes its own check has exactly the same reason to want it graded
  -- `info` on a branch as it has for any built-in one, and a policy that
  -- covered only the checks this repository ships would be arbitrary.
  --
  -- Before the sort, not after — the list is serialized in severity order
  -- and byte-compared by `--check`. See `core/check_policy.lua`.
  findings = require("docmap.core.check_policy").apply(findings, opts.checks)

  local rank = { error = 1, warn = 2, info = 3 }
  table.sort(findings, function(a, b)
    if rank[a.severity] ~= rank[b.severity] then
      return rank[a.severity] < rank[b.severity]
    end
    if a.check ~= b.check then
      return a.check < b.check
    end
    return (a.node or "") < (b.node or "")
  end)

  return findings
end

---Group findings by severity for reporting.
---@param findings Docmap.Finding[]
---@return table<Docmap.Severity, integer>
function M.tally(findings)
  local t = { error = 0, warn = 0, info = 0 }
  for _, f in ipairs(findings) do
    t[f.severity] = (t[f.severity] or 0) + 1
  end
  return t
end

return M
