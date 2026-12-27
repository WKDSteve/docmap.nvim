---@module 'docmap.core.cli'
--- The `nvim --headless -l ... [--check|--full]` entry point, as a function
--- rather than a script. Extracted out of `scripts/gen_map.lua` so a
--- consuming plugin's own generator script — and its own pre-commit hook —
--- can be the same three lines calling into this, instead of a second copy of
--- the staleness check and the reporting format drifting from this repo's.
---
--- `scripts/gen_map.lua` is the thin, repo-specific wrapper:
---
---   local root = vim.uv.cwd():gsub("\\", "/"):gsub("/+$", "")
---   vim.opt.runtimepath:prepend(root)
---   local opts = require("docmap.core.config")(root)
---   vim.cmd("cq " .. require("docmap.core.cli").run(opts, _G.arg or {}))
---
--- Returns an exit code rather than calling `vim.cmd("cq ...")` itself, so it
--- stays a plain function a test can call and assert on, and so the one
--- caller that actually needs the process to exit is the wrapper script, not
--- this module.

local i18n = require("docmap.core.i18n")
local git_read = require("docmap.core.git_read")

local M = {}

---Exit code of a run that refused to go on and so reached no verdict: `--check`
---asked to read the committed map through an `out_dir` that is not a plain
---relative path, or through a link; or a generate asked to write the map
---through one (see `docs/SECURITY.md`).
---
---Not 1, which says "the map is stale, or the tree has error-severity drift".
---`--check --lenient` is how a caller reads that code as staleness alone
---(docmap-desktop's "is the map current?" does), and a refusal sharing it would
---be reported as an out-of-date map that regenerating cannot fix.
local REFUSED = 2

---@param findings Docmap.Finding[]
---@param ir Docmap.IR? When given, the checks that did not apply are listed.
---@param opts Docmap.Opts? Its `checks` policy hides checks switched off.
---@return table<Docmap.Severity, integer>
local function report(findings, ir, opts)
  local docmap = require("docmap")
  local tally = docmap.tally(findings)
  for _, f in ipairs(findings) do
    if f.severity ~= "info" then
      io.stderr:write(
        ("  [%s] %-22s %s\n"):format(f.severity, f.check, require("docmap.core.findings").format(f))
      )
    end
  end
  io.stdout:write("\n" .. i18n.t("cli.report.tally", {
    errors = ("%d"):format(tally.error),
    warnings = ("%d"):format(tally.warn),
    info = ("%d"):format(tally.info),
  }) .. "\n")
  -- A skipped check is not a pass: say so, with how many nodes it skipped.
  for _, na in ipairs(ir and require("docmap.core.check").not_applicable(ir, opts) or {}) do
    io.stdout:write(require("docmap.core.findings").format_not_applicable(na) .. "\n")
  end
  return tally
end

---Why the report may not be written to `path`, or `nil` when it may.
---
---The report goes where the person said, and a link on the way leads somewhere
---they did not say: `drift.sarif` checked out as a symlink, or a `reports/`
---that is one, would have this run overwrite whatever it leads to. So the
---map's writer rule applies (see `core/safe_fs.lua`): a link in the name or on
---the way is refused, however far it stays inside the project.
---
---Where the looking starts is the one difference. A relative path starts at the
---directory the run was started in, which the person chose, so every name
---below it is looked at. An absolute one is looked at below `root` when it lies
---there, and by its last name alone elsewhere: the directories above the
---project were not the repository's to choose. A relative `root` is compared as
---written.
---@param path string The `--sarif=` value, as given.
---@param root string Forward slashes, no trailing slash.
---@return string? reason A sentence for the person running the command.
local function sarif_refusal(path, root)
  local safe_fs = require("docmap.core.safe_fs")
  local windows = safe_fs.windows
  local function fold(s)
    return windows and s:lower() or s
  end

  local spelled = path
  if windows then
    spelled = path:gsub("\\", "/")
  end
  ---@type string?, string?
  local base, rel
  if spelled:sub(1, 1) == "/" or (windows and spelled:match("^%a:")) then
    if windows and spelled:match("^%a:[^/]") then
      -- `C:drift.sarif` starts at the current directory *of that drive*, which
      -- the string does not say.
      return i18n.t("cli.sarif.drive-relative")
    end
    if fold(spelled):sub(1, #root + 1) == fold(root) .. "/" then
      base, rel = root, spelled:sub(#root + 2)
    else
      base, rel = spelled:match("^(.*)/([^/]+)$")
    end
  else
    -- A leading `./` or `../` only says where the path starts.
    base, rel = ".", spelled
    while true do
      local step, rest = rel:match("^(%.%.?)/+(.*)$")
      if not step then
        break
      end
      base = step == ".." and (base .. "/..") or base
      rel = rest
    end
  end
  if not (base and rel) then
    return nil
  end

  safe_fs.forget()
  local link, err = safe_fs.link_in_chain(base, rel)
  if err then
    return err
  end
  if link then
    return i18n.t("cli.sarif.link", { link = link })
  end
  return nil
end

---Exported so a spec can drive the Windows spelling of a path from any host.
M.sarif_refusal = sarif_refusal

---The driver names a report of this engine carries; `documentation.nvim` is
---the name it had before the rename.
local SARIF_DRIVERS = { ["docmap.nvim"] = true, ["documentation.nvim"] = true }

---Whether `path` holds something a SARIF report must not replace: a file with
---content that this engine did not write. SARIF has no comment header, so the
---generator is recognised by the driver name of every run. No file, an empty
---one and anything that is not a regular file (`/dev/stdout`) hold nothing to
---lose.
---@param path string
---@return boolean
local function holds_foreign_file(path)
  local stat = (vim.uv or vim.loop).fs_stat(path)
  if not stat or stat.type ~= "file" or stat.size == 0 then
    return false
  end
  local fd = io.open(path, "rb")
  if not fd then
    return true
  end
  local text = fd:read("*a")
  fd:close()
  local ok, doc = pcall(vim.json.decode, text or "")
  if not ok or type(doc) ~= "table" or type(doc.runs) ~= "table" or #doc.runs == 0 then
    return true
  end
  for _, run in ipairs(doc.runs) do
    local tool = type(run) == "table" and run.tool
    local driver = type(tool) == "table" and tool.driver
    if type(driver) ~= "table" or not SARIF_DRIVERS[driver.name] then
      return true
    end
  end
  return false
end

---Write `findings` as SARIF to `path`, when one was asked for.
---
---A failure to write, and a refusal to write through a link, are reported and
---do not change the exit code: the drift verdict is what the run is *for*, and
---losing a machine-readable copy of it must not turn a passing tree into a
---failing build. A file at `path` that is no report of this engine is the
---exception: it is left alone unless `force` is set, and the caller is told.
---@param path string?
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
---@param opts Docmap.Opts
---@param force boolean
---@return boolean kept_foreign_file
local function write_sarif(path, ir, findings, opts, force)
  if not path or path == "" then
    return false
  end
  -- Before anything is rendered, let alone opened: a refusal leaves the tree as
  -- it was.
  local root = opts.root:gsub("\\", "/"):gsub("/+$", "")
  local refusal = sarif_refusal(path, root)
  if refusal then
    io.stderr:write(i18n.t("cli.sarif.refused", { path = path, reason = refusal }) .. "\n")
    return false
  end
  if not force and holds_foreign_file(path) then
    local reason = i18n.t("cli.sarif.foreign")
    io.stderr:write(i18n.t("cli.sarif.refused", { path = path, reason = reason }) .. "\n")
    return true
  end
  local body = require("docmap.core.render.sarif").render(ir, findings, opts)
  local fd, err = io.open(path, "w")
  if fd then
    -- a full disk fails at the write, or only at the flush of `close`
    local wrote, werr = fd:write(body)
    local closed, cerr = fd:close()
    if wrote and closed then
      io.stdout:write(i18n.t("cli.wrote", { path = path }) .. "\n")
      return false
    end
    err = werr or cerr
  end
  io.stderr:write(i18n.t("cli.sarif.write-failed", { path = path, error = tostring(err) }) .. "\n")
  return false
end

---The byte offset at which two strings first differ, or `nil` when they are
---equal.
---
---Chunked rather than byte-at-a-time: an artifact here is ~1.7 MB, and only
---the one chunk that already compared unequal is walked byte by byte.
---@param a string
---@param b string
---@return integer?
local function first_difference(a, b)
  local shared = math.min(#a, #b)
  local i = 1
  while i <= shared do
    local j = math.min(i + 4095, shared)
    if a:sub(i, j) ~= b:sub(i, j) then
      for k = i, j do
        if a:byte(k) ~= b:byte(k) then
          return k
        end
      end
    end
    i = j + 1
  end
  if #a ~= #b then
    return shared + 1
  end
  return nil
end

---A one-line, printable window around byte `at`.
---
---Control characters are escaped rather than printed: these artifacts are one
---enormous line of HTML or JSON in places and several thousand short ones in
---others, and a raw excerpt would either wrap the terminal or say nothing.
---@param s string
---@param at integer
---@return string
local function excerpt(s, at)
  local text = s:sub(math.max(1, at - 30), math.min(#s, at + 90))
  return (
    text:gsub("%c", function(c)
      return ({ ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" })[c] or "."
    end)
  )
end

---Every backend name this build knows, sorted — the "Known:" half of the
---unknown-language warning. Read off `lang_registry.report()` rather than a
---list here, so a twenty-fourth backend needs no edit in this file and the
---sentence cannot go stale.
---@return string[]
local function known_language_names()
  local names = {}
  for _, entry in ipairs(require("docmap.core.lang_registry").report()) do
    names[#names + 1] = entry.name
  end
  table.sort(names)
  return names
end

---Say which links the scan left alone, and why. On stderr, like the other
---notes about the run: stdout carries its report, which callers parse.
---
---Said rather than skipped silently because a person who put a link in their
---source tree and finds half of it missing from the map would otherwise have
---nothing to go on. Capped, because a tree that links its way out of the
---project in a thousand places has made its point after twenty.
local function report_skipped_links()
  local safe_fs = require("docmap.core.safe_fs")
  local skipped = safe_fs.skipped
  if #skipped == 0 then
    return
  end
  io.stderr:write(i18n.t("cli.links.skipped", { count = #skipped }) .. "\n")
  for i, entry in ipairs(skipped) do
    if i > 20 then
      io.stderr:write("  " .. i18n.t("cli.links.more", { count = #skipped - 20 }) .. "\n")
      break
    end
    io.stderr:write(
      ("  %s%s: %s\n"):format(
        entry.path,
        entry.target and (" -> " .. entry.target) or "",
        safe_fs.describe(entry.why, entry.target)
      )
    )
  end
end

---Say which `opts.exclude` entries matched no path in this run. On stderr, like
---the other notes about the run; a warning, never an error: a folder may be
---missing for a while.
local function report_unmatched_excludes()
  local unmatched = require("docmap.core.scan").unmatched_excludes()
  if #unmatched > 0 then
    io.stderr:write(
      i18n.t("cli.exclude.unmatched", { entries = table.concat(unmatched, ", ") }) .. "\n"
    )
  end
end

---The refusal in an error `write_artifacts` raised, or `nil` when the error is
---something else.
---
---Matched on the two sentences `write_artifacts` refuses with, as the catalog
---words them (`report.refuse.*`): the text in front of the placeholder, in each
---shipped locale, so a refusal raised under one language is still recognised
---when another is active, and no English word is hard-coded here. They are
---raised at level 0 and so start the message; anything in front (a caller that
---re-raised one with a position) is dropped all the same.
---@param err any
---@return string?
local function write_refusal(err)
  if type(err) ~= "string" then
    return nil
  end
  for _, key in ipairs({ "report.refuse.map", "report.refuse.out-dir" }) do
    for _, locale in ipairs(i18n.LOCALES) do
      -- The placeholder is the last thing in the sentence, so the text before it is the lead.
      local rendered = i18n.t(key, { reason = "\1", path = "\1" }, locale)
      local cut = rendered:find("\1", 1, true)
      local lead = cut and rendered:sub(1, cut - 1)
      local at = lead and lead ~= "" and err:find(lead, 1, true)
      if at then
        return err:sub(at)
      end
    end
  end
  return nil
end

---@private Exposed for `TESTS/i18n_editor_texts_spec.lua`.
M._write_refusal = write_refusal

---`--breaking=<ref>`: compare the published surface of the tree with the
---committed map at `<ref>` and fail on a change that can break a caller.
---
---The old side is `git show <ref>:<out_dir>/module_map.json`, the same
---retrieval `:DocMap diff` uses, so a CI job needs the base revision fetched
---and nothing generated for it. The new side is a fresh scan, not the
---committed map: the gate judges the code, and `--check` is what keeps the
---committed map accurate. Exit `0` for no breaking change, `1` for at least one,
---`2` when there is no verdict: `<ref>` unknown, the map absent there or not a
---readable artifact, or an `out_dir` that is not a plain relative path.
---@param opts Docmap.Opts
---@param root string
---@param ref string
---@return integer exit_code
local function run_breaking(opts, root, ref)
  local out_dir = require("docmap.core.safe_out_dir")(opts.out_dir)
  if not out_dir then
    io.stderr:write(i18n.t("cli.out-dir.unsafe", { out_dir = tostring(opts.out_dir) }) .. "\n")
    return REFUSED
  end
  -- `git show <ref>:<path>` is one argv element: a ref that starts with `-`
  -- would be read as an option (`--output=<file>` writes one), not a revision.
  if not require("docmap.core.history").is_revision(ref) then
    io.stderr:write(i18n.t("cli.breaking.not-a-revision", { ref = ("%q"):format(ref) }) .. "\n")
    return REFUSED
  end
  local rel = out_dir .. "/module_map.json"
  -- `vim.fn.system`, not `vim.system`: the standalone build runs this under
  -- plain Lua, where only the former exists. It merges stderr into the output,
  -- which on a failure is the message and on success is empty.
  local spec = require("docmap.core.history").map_spec(ref, out_dir)
  local shown = vim.fn.system(git_read.cmd({ "-C", root, "show", spec }))
  if vim.v.shell_error ~= 0 then
    io.stderr:write(
      i18n.t("cli.breaking.cannot-read", { file = rel, ref = ref, error = vim.trim(shown) }) .. "\n"
    )
    return REFUSED
  end
  local decoded, doc = pcall(vim.json.decode, shown, {
    luanil = { object = true, array = true },
  })
  if not decoded or type(doc) ~= "table" or type(doc.nodes) ~= "table" then
    io.stderr:write(i18n.t("cli.breaking.not-an-artifact", { ref = ref }) .. "\n")
    return REFUSED
  end

  local before = require("docmap.core.artifact").rehydrate(doc)
  local ir = require("docmap").scan_full(opts)
  local diff = require("docmap.core.diff")
  local surface = diff.surface(before, ir)
  for _, line in ipairs(diff.render_surface(surface, before, ir)) do
    io.stdout:write(line .. "\n")
  end
  if #surface.breaking > 0 then
    io.stderr:write(i18n.t("cli.breaking.found", { count = #surface.breaking, ref = ref }) .. "\n")
    return 1
  end
  io.stdout:write(i18n.t("cli.breaking.none", { ref = ref }) .. "\n")
  return 0
end

---`--at=<file>:<line>[-<last>]`: which node of the map holds that position. Writes one tab-separated line
---(`<node id>`, `<function key or ->`, `<fragment>`) and nothing to disk. Exit 0 when found, 1 when the map has
---no node for the file, 2 for an argument that is no position.
---@param opts Docmap.Opts
---@param root string
---@param spec string
---@return integer exit_code
local function run_at(opts, root, spec)
  local find = require("docmap.core.find")
  local file, first, last = find.parse_position(spec)
  if file == "" or not first then
    io.stderr:write(i18n.t("cli.at.usage") .. "\n")
    return REFUSED
  end
  local ir = require("docmap").scan_full(opts)
  local hit = find.at(ir, file, first, last, root)
  if not hit then
    io.stderr:write(i18n.t("editor.here.no-node", { file = file }) .. "\n")
    return 1
  end
  io.stdout:write(table.concat({ hit.id, hit.key or "-", find.fragment(hit) }, "\t") .. "\n")
  return 0
end

---`--report[=duplicates,quicks,findings]` (`--json`): what the Duplicates, Quicks and Findings tabs show, for this
---repository, on stdout. Nothing is written and no committed map is compared, so the verdict is the report, not an
---exit code: 0 when it was made, 2 for a section that does not exist. Text for a person, JSON (`--json`, one
---object, stable key order) for a loop over many repositories.
---@param opts Docmap.Opts
---@param root string
---@param spec string? What follows `--report=`.
---@param as_json boolean
---@return integer exit_code
local function run_report(opts, root, spec, as_json)
  local rep = require("docmap.core.report")
  local sections, unknown = rep.parse_sections(spec)
  if not sections then
    io.stderr:write(i18n.t("cli.report.unknown", {
      name = tostring(unknown),
      known = table.concat(rep.SECTIONS, ", "),
    }) .. "\n")
    return REFUSED
  end
  local ir, findings = require("docmap").scan_full(opts)
  report_skipped_links()
  report_unmatched_excludes()
  local name = root:match("([^/]+)$") or root
  local built = rep.build(ir, findings, sections, name)
  if as_json then
    io.stdout:write(require("docmap.core.json").encode(built) .. "\n")
  else
    io.stdout:write(table.concat(rep.render_text(built), "\n") .. "\n")
  end
  return 0
end

local FLAGS = { "--report", "--json", "--check", "--lenient", "--full", "--force" }
local VALUE_FLAGS = { "report", "at", "locale", "breaking", "sarif", "exclude", "languages" }

---The arguments `M.run` does not know. It refuses a run that has any: the default run writes the map, so a
---misspelled `--check` would overwrite what it was meant to verify. `--json` counts without `--report`, the only
---thing it shapes. A wrapper that writes files of its own asks this first.
---@param argv string[]
---@return string[]
function M.unknown_args(argv)
  local unknown, json, reporting = {}, false, false
  for _, a in ipairs(argv) do
    local known = vim.tbl_contains(FLAGS, a)
    for _, name in ipairs(VALUE_FLAGS) do
      local prefix = "--" .. name .. "="
      known = known or a:sub(1, #prefix) == prefix
    end
    json = json or a == "--json"
    reporting = reporting or a == "--report" or a:sub(1, 9) == "--report="
    if not known then
      unknown[#unknown + 1] = a
    end
  end
  if json and not reporting then
    unknown[#unknown + 1] = "--json"
  end
  return unknown
end

---Run the CLI over `opts` with `argv` (`_G.arg`-shaped: `--check`, `--lenient`,
---`--full`, `--sarif=<path>`, `--force` (let `--sarif` replace a file this engine did not write), `--breaking=<ref>`, `--at=<file>:<line>`, `--exclude=<path>`, `--languages=<a,b>`, `--locale=<tag>`). Writes to stdout/stderr
---as a side effect; returns the process exit code rather than calling
---`os.exit`/`vim.cmd("cq ...")`, so the caller decides how to actually exit.
---
---`0` is a pass, `1` a verdict against the tree (a stale map, or error-severity
---drift without `--lenient`) and `2` a refusal: a `--check` that refused to read
---the committed map and so has no verdict at all (`--lenient` does not soften
---it), or a generate that refused to write the map. A refusal is one
---`docmap: refusing to ...` line on stderr, never a Lua traceback.
---@param opts Docmap.Opts
---@param argv string[]
---@return integer exit_code
function M.run(opts, argv)
  local docmap = require("docmap")
  local root = opts.root:gsub("\\", "/"):gsub("/+$", "")

  local check_only, strict = false, true
  local force = false
  ---@type string?
  local sarif_path = nil
  ---@type string?
  local breaking_ref = nil
  ---@type string[]
  local cli_exclude = {}
  ---@type string[]
  local cli_languages = {}
  ---@type string?
  local cli_locale = nil
  ---@type string?
  local at_spec = nil
  ---@type string? `--report` alone is the empty string: every section.
  local report_spec = nil
  local as_json = false
  for _, a in ipairs(argv) do
    if a == "--report" then
      report_spec = ""
    elseif a:match("^%-%-report=") then
      report_spec = a:sub(#"--report=" + 1)
    elseif a == "--json" then
      as_json = true
    elseif a:match("^%-%-at=") then
      at_spec = a:sub(#"--at=" + 1)
    elseif a:match("^%-%-locale=") then
      cli_locale = a:sub(#"--locale=" + 1)
    elseif a == "--check" then
      check_only = true
    elseif a == "--lenient" then
      strict = false
    elseif a == "--force" then
      force = true
    elseif a:match("^%-%-breaking=") then
      breaking_ref = a:sub(#"--breaking=" + 1)
    elseif a == "--full" then
      opts.luals = true
    elseif a:match("^%-%-sarif=") then
      -- A path rather than stdout: the report already owns stdout, and a CI
      -- step wants a file to hand to `upload-sarif` anyway.
      sarif_path = a:sub(#"--sarif=" + 1)
    elseif a:match("^%-%-exclude=") then
      -- **Repeatable rather than comma-separated**, unlike `--languages`
      -- below, and the asymmetry is the point: a backend name cannot
      -- contain a comma and a path can. Splitting paths on a delimiter is
      -- how a directory called `a,b` becomes two directories that do not
      -- exist.
      cli_exclude[#cli_exclude + 1] = a:sub(#"--exclude=" + 1)
    elseif a:match("^%-%-languages=") then
      for name in a:sub(#"--languages=" + 1):gmatch("[^,]+") do
        local trimmed = name:match("^%s*(.-)%s*$")
        if trimmed ~= "" then
          cli_languages[#cli_languages + 1] = trimmed
        end
      end
    end
  end

  -- The language of the report: `--locale=`, then `$DOCMAP_LOCALE`, else English (`docs/i18n.md`, "Choosing a
  -- language"). **Not `$LANG`**: hosts and CI scripts read this report as text, and a run that turned German
  -- because the machine is German would break every one of them without a line of theirs changing. Only what
  -- this run prints is affected; the artifacts it writes are the same bytes in every locale.
  -- Neither given leaves the locale alone: this function also runs inside an editor that chose its own.
  i18n.configure_run(cli_locale, os.getenv("DOCMAP_LOCALE"))

  -- Before any work, and above all before anything is written (see `M.unknown_args`).
  local unknown_args = M.unknown_args(argv)
  if #unknown_args > 0 then
    io.stderr:write(
      i18n.t("cli.unknown-argument", { arguments = table.concat(unknown_args, " ") }) .. "\n"
    )
    return REFUSED
  end

  -- **Replaced, not appended**, so parsing the same argv twice is the same
  -- as parsing it once. `standalone/docmap.lua` deliberately reads both
  -- flags itself *and* leaves them in `argv` — it has to, because
  -- `config.build` runs first and source detection needs the answer — and
  -- appending here would give that host every exclude path twice.
  if #cli_exclude > 0 then
    opts.exclude = cli_exclude
  end
  if #cli_languages > 0 then
    opts.languages = cli_languages
  end

  -- **`--languages` has to reach source detection, which already ran.**
  -- `config.build` derives `opts.source` before this function is ever
  -- called, so a caller narrowing to Lua on the command line would still be
  -- walked from the `src/` a now-disabled JavaScript backend named — and
  -- find nothing it is allowed to read.
  --
  -- Re-derived only when the source can be *shown* to have been detected
  -- rather than chosen: an explicitly passed `--source=` or `opts.source`
  -- must win over anything worked out here. Compared against an unfiltered
  -- detection rather than tracked with a flag, because a flag would have to
  -- be threaded from `config.build` through every caller to say the same
  -- thing this comparison measures directly.
  if opts.languages and #opts.languages > 0 then
    local config = require("docmap.config")
    local same = true
    local detected = config.detect_source(root)
    local current = type(opts.source) == "table" and opts.source or { opts.source }
    if #detected ~= #current then
      same = false
    else
      for i = 1, #detected do
        if detected[i] ~= current[i] then
          same = false
          break
        end
      end
    end
    if same then
      opts.source = config.detect_source(root, opts.languages)
    end
  end

  -- **Said once, before any work**, and only a warning: an unknown language
  -- name is a typo in somebody's configuration, not a reason to refuse to
  -- map their repository. Silence would be worse than either — `--languages=golang`
  -- reads nothing and produces an empty map, and without this line the
  -- repository takes the blame for the spelling.
  local unknown = require("docmap.core.lang_registry").unknown(opts.languages)
  if #unknown > 0 then
    io.stderr:write(i18n.t("cli.languages.unknown", {
      unknown = table.concat(unknown, ", "),
      known = table.concat(known_language_names(), ", "),
    }) .. "\n")
  end

  if at_spec then
    return run_at(opts, root, at_spec)
  end

  if report_spec then
    return run_report(opts, root, report_spec, as_json)
  end

  if breaking_ref then
    return run_breaking(opts, root, breaking_ref)
  end

  if check_only then
    -- The committed map is read from `out_dir`, which a `.docmap.json` in the
    -- repository can set: the same whitelist the writer applies, and the same
    -- distrust of links on the way there (see `core/safe_fs.lua`). This used
    -- to read whatever `root/out_dir/<name>` named, `..` and links included,
    -- and print an excerpt of it when it differed.
    local out_dir = require("docmap.core.safe_out_dir")(opts.out_dir)
    if not out_dir then
      io.stderr:write(i18n.t("cli.out-dir.unsafe", { out_dir = tostring(opts.out_dir) }) .. "\n")
      return REFUSED
    end

    local ir, findings = docmap.scan_full(opts)
    report_skipped_links()
    report_unmatched_excludes()

    -- Compared under the committed map's own generator stamp: a newer engine alone does not make a map stale.
    local generator = require("docmap.core.generator")
    local committed_json, committed_kind =
      require("docmap.core.safe_fs").read(root, root .. "/" .. out_dir .. "/module_map.json")
    local theirs = committed_kind ~= "refused" and generator.read(committed_json) or nil
    ir.meta.generator = theirs

    local expected = {
      ["module_map.json"] = docmap.to_json(ir),
      ["index.html"] = docmap.render.html(ir, findings, opts),
      ["overview.md"] = docmap.render.markdown(ir, findings, opts),
    }
    if opts.badge then
      expected["coverage.svg"] = require("docmap.core.doccoverage").badge_svg(ir)
    end

    local safe_fs = require("docmap.core.safe_fs")
    local startup_graph = require("docmap.core.startup_graph")
    local stale = {}
    for name, content in pairs(expected) do
      -- A link that leaves the project is not followed (a read through one
      -- reaches a file this repository does not own, and on Windows may
      -- reach another machine). Refused as a whole rather than read as "not
      -- committed": the answer to a map that cannot be read is not "stale".
      local actual, kind, why = safe_fs.read(root, root .. "/" .. out_dir .. "/" .. name)
      if kind == "refused" then
        io.stderr:write(
          i18n.t(
            "cli.check.read-refused",
            { file = out_dir .. "/" .. name, reason = tostring(why) }
          ) .. "\n"
        )
        return REFUSED
      end
      -- The baked-in startup flamegraph is compared out of `index.html` on
      -- both sides. It is machine-local and changes whenever somebody
      -- measures, so leaving it in would make a repository that once baked
      -- one in report itself stale forever — the same failure `action.yml`
      -- documents for the standalone build, from the other direction. See
      -- `core/startup_graph.lua#M.strip` for why this is what `--check`
      -- means rather than an exception to it.
      if name == "index.html" then
        actual = actual and startup_graph.strip(actual) or actual
        content = startup_graph.strip(content)
      end
      if actual ~= content then
        stale[#stale + 1] = {
          file = out_dir .. "/" .. name,
          committed = actual,
          generated = content,
        }
      end
    end
    table.sort(stale, function(a, b)
      return a.file < b.file
    end)

    if #stale > 0 then
      -- **Where, not just whether.** A byte-compare that reports only "stale"
      -- is undebuggable the moment the difference is not the obvious one:
      -- this repository's own `map` gate was red for five days on a tree that
      -- regenerating could not fix, because the two sides differed in 100
      -- bytes nobody could see from the failing machine (see
      -- `core/external_repos.lua`'s header for what they were). The first
      -- differing offset plus a window either side names that class of bug in
      -- the log itself, and costs nothing on a green run.
      local mine = generator.stamp()
      local newer = theirs ~= nil and mine ~= nil and theirs > mine
      io.stderr:write(i18n.t(newer and "cli.check.newer-map" or "cli.check.stale") .. "\n")
      for _, s in ipairs(stale) do
        io.stderr:write("  " .. s.file .. "\n")
        if not s.committed then
          io.stderr:write("    " .. i18n.t("cli.check.stale.missing") .. "\n")
        else
          local at = first_difference(s.committed, s.generated) or (#s.committed + 1)
          io.stderr:write("    " .. i18n.t("cli.check.stale.sizes", {
            committed = #s.committed,
            generated = #s.generated,
            at = ("%d"):format(at),
          }) .. "\n")
          io.stderr:write(
            "      "
              .. i18n.t("cli.check.stale.committed", { excerpt = excerpt(s.committed, at) })
              .. "\n"
          )
          io.stderr:write(
            "      "
              .. i18n.t("cli.check.stale.generated", { excerpt = excerpt(s.generated, at) })
              .. "\n"
          )
        end
      end
      -- Offsets into `index.html` are offsets into the *stripped* text, since
      -- that is what both sides were compared as.
      io.stderr:write(
        "\n" .. i18n.t(newer and "report.generator.older" or "cli.check.stale.advice") .. "\n\n"
      )
      report(findings, ir, opts)
      return 1
    end

    local kept = write_sarif(sarif_path, ir, findings, opts, force)
    local tally = report(findings, ir, opts)

    if tally.error > 0 then
      if strict then
        io.stderr:write("\n" .. i18n.t("cli.check.errors", { count = tally.error }) .. "\n")
        return 1
      end
      io.stdout:write(i18n.t("cli.check.errors-lenient", { count = tally.error }) .. "\n")
    end

    io.stdout:write(i18n.t("cli.check.up-to-date") .. "\n")
    return kept and REFUSED or 0
  end

  -- `docmap.generate` in its two halves, so the links the scan left alone are
  -- reported before the write can refuse: a refusal used to skip that list.
  local ir, findings = docmap.scan_full(opts)
  report_skipped_links()
  report_unmatched_excludes()
  local wrote, written, notice = pcall(docmap.write_artifacts, ir, findings, opts)
  if not wrote then
    -- A refusal to write the map (an `out_dir` that is not a plain relative
    -- path, or a link on the way to it) is said as the one line it is and
    -- has `--check`'s exit code for a refusal: no map was written, and
    -- regenerating will not change that. It used to escape as a Lua error,
    -- which the standalone binary printed as a traceback, exit 1. Anything
    -- else (a disk that will not take the file) is raised as before.
    local refusal = write_refusal(written)
    if not refusal then
      error(written, 0)
    end
    io.stderr:write(refusal .. "\n")
    return REFUSED
  end
  if notice then
    io.stderr:write(notice .. "\n")
  end
  for _, w in ipairs(written) do
    io.stdout:write(i18n.t("cli.wrote", { path = w }) .. "\n")
  end
  io.stdout:write(i18n.t("cli.generate.counts", {
    modules = ("%d"):format(ir.meta.counts.module),
    namespaces = ("%d"):format(ir.meta.counts.namespace),
    files = ("%d"):format(ir.meta.counts.file),
  }) .. "\n")
  -- The one coverage gap unambiguous enough to print on every run: a whole
  -- language that has files in this tree and contributed nothing to the map,
  -- because all of them sit outside every source root. That is a fixable
  -- configuration fact, not an opinion, and nothing else in this output
  -- would ever mention it.
  --
  -- `ir.meta.unclaimed` (files in scope that no backend reads) is
  -- deliberately *not* printed here. It is mostly READMEs in every healthy
  -- repository, so a line on every run would be noise; it stays in the
  -- artifact, where a surface that can rank and filter -- the page, the
  -- desktop app -- can show it usefully.
  if ir.meta.outside then
    local parts = {}
    for name, n in pairs(ir.meta.outside) do
      -- Only a language that contributed *nothing* to the map. A `scripts/`
      -- of Lua beside a `lua/` source root is outside it on purpose and
      -- reporting that on every run would be the noise this line exists to
      -- avoid being. A language with files in the tree and no nodes in the
      -- map is the opposite: nobody chose that, and nothing else says it.
      if not (ir.meta.claimed and ir.meta.claimed[name]) then
        parts[#parts + 1] = ("%s %d"):format(name, n)
      end
    end
    table.sort(parts)
    local total = 0
    for name, n in pairs(ir.meta.outside) do
      if not (ir.meta.claimed and ir.meta.claimed[name]) then
        total = total + n
      end
    end
    if total > 0 then
      io.stdout:write(
        i18n.t("cli.generate.outside", { count = total, languages = table.concat(parts, ", ") })
          .. "\n"
      )
    end
  end
  local tested, tested_total = require("docmap.core.coverage").summary(ir)
  if tested_total > 0 then
    io.stdout:write(i18n.t("cli.generate.tested", {
      tested = ("%d"):format(tested),
      total = ("%d"):format(tested_total),
      tests_dir = opts.tests_dir or "TESTS",
      percent = ("%.0f"):format(100 * tested / tested_total),
    }) .. "\n")
  end
  -- Silent for a tree whose languages have no owning construct, which is
  -- most of the Lua ones this runs against — see `core/scopes.lua`.
  local scope_line = require("docmap.core.scopes").summary(ir)
  if scope_line then
    io.stdout:write(scope_line .. "\n")
  end
  local doccoverage = require("docmap.core.doccoverage")
  local documented, doc_total = doccoverage.summary(ir)
  if doc_total > 0 then
    io.stdout:write(i18n.t("cli.generate.documented", {
      documented = ("%d"):format(documented),
      total = ("%d"):format(doc_total),
      percent = ("%.0f"):format(100 * documented / doc_total),
    }) .. "\n")
    -- The per-language split, and only when the tree has more than one
    -- language to split into: a breakdown of one row is the line above it
    -- with extra words. Nine backends do not set the same documentation bar
    -- — Javadoc has a tool behind it, an assembly label has no parameter
    -- list at all — so an average across them can be true of no language in
    -- the tree.
    local per = doccoverage.by_language(ir)
    if #per > 1 then
      for _, row in ipairs(per) do
        -- **Two numbers, because the bar is not the same in every language.**
        -- `summarised` is comparable across all of them; the full count is
        -- comparable only across the ones with a per-parameter convention,
        -- and is identical to the first for the ones without. Printing a
        -- single figure per language would put two different measures in one
        -- column and invite a comparison that means nothing.
        if row.judges_params then
          io.stdout:write("  " .. i18n.t("cli.generate.language-row", {
            language = ("%-8s"):format(row.language),
            summarised = ("%d"):format(row.summarised),
            total = ("%d"):format(row.total),
            summarised_percent = ("%.0f"):format(100 * row.summarised / row.total),
            documented = ("%d"):format(row.documented),
            documented_percent = ("%.0f"):format(100 * row.documented / row.total),
          }) .. "\n")
        else
          io.stdout:write("  " .. i18n.t("cli.generate.language-row-no-params", {
            language = ("%-8s"):format(row.language),
            summarised = ("%d"):format(row.summarised),
            total = ("%d"):format(row.total),
            summarised_percent = ("%.0f"):format(100 * row.summarised / row.total),
          }) .. "\n")
        end
      end
    end
  end
  -- ecosystem.md step 8's two aggregate lines — silently absent, not zero,
  -- when no telemetry data exists for this run: see telemetry_join.lua's own
  -- doc-comment for why "no data" and "zero" must never be the same message.
  local telemetry_summary = require("docmap.core.telemetry_join").doc_usage_summary(ir, opts)
  if telemetry_summary then
    io.stdout:write(
      i18n.t("cli.generate.documented-unused", { count = telemetry_summary.documented_unused })
        .. "\n"
    )
    io.stdout:write(
      i18n.t("cli.generate.undocumented-used", { count = telemetry_summary.undocumented_used })
        .. "\n"
    )
  end
  local kept = write_sarif(sarif_path, ir, findings, opts, force)
  local tally = report(findings, ir, opts)
  if strict and tally.error > 0 then
    return 1
  end
  return kept and REFUSED or 0
end

return M
