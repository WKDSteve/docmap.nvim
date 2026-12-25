---@module 'scripts.fleet_report'
--- The Duplicates, Quicks and Findings tabs over many repositories, and what turns up in more than one of them.
---
---   nvim -n -i NONE --headless -u NONE -l scripts/fleet_report.lua <root>...             # Markdown on stdout
---   nvim -n -i NONE --headless -u NONE -l scripts/fleet_report.lua --dir=E:/repos        # every repository in a folder
---   nvim -n -i NONE --headless -u NONE -l scripts/fleet_report.lua --dir=E:/repos --json # the data, one JSON object
---
--- Options:
---   --dir=<folder>      add every subfolder that holds a `.git` (repeatable); `--skip=` filters them
---   --skip=<pattern>    a Lua pattern of folder names to leave out of `--dir`, repeatable; `%-wt%-` (worktree copies) is always skipped
---   --include-private   let `--dir` take folders whose name matches the built-in private list (`fleet.PRIVATE`);
---                       without it they are never read, and stderr names each one left out
---   --json              the joined data instead of Markdown
---   --top=<n>           rows per table (default 25)
---   --findings=<check>  list each single finding of that check (repo, file, line where known, message), repeatable
---   --ignore-file=<f>   the user's list of repositories and folders a scan leaves out (default: `$DOCMAP_FLEET_IGNORE`, else
---                       `docmap/fleet-ignore` in the Neovim config folder); see `docmap.core.fleet_ignore`
---   --no-ignore         read without that list
---   --with-generated    keep built output (`dist-*`, bundles, `node_modules`), left out by default
---
--- A `<root>` named on the command line is read even when it matches the private list, with a warning on stderr. A
--- `<root>` that is no repository itself but holds a private one is refused (exit 2) without `--include-private`.
---
--- Reads every repository and writes nothing into any of them. Progress goes to stderr, the report to stdout.
--- Exit 0 when a report was made, 1 when at least one repository could not be scanned (the report still lists the
--- others), 2 for wrong arguments or no repository at all.

-- The working directory can be a repository nobody trusts, so no module comes from there: the relative entries leave
-- the search paths before the first `require` (testing.module_path; the same lines in every script).
local search = { path = package.path, cpath = package.cpath }
do
  local windows = package.config:sub(1, 1) == "\\"
  local function absolute(entry)
    if windows then
      return entry:find("^%a:[/\\]") ~= nil or entry:find("^[/\\][/\\][^/\\]") ~= nil
    end
    return entry:sub(1, 1) == "/"
  end
  local function filter(text, separator)
    local kept, all = {}, true
    for entry in text:gmatch("[^" .. separator .. "]+") do
      if absolute(entry) then
        kept[#kept + 1] = entry
      else
        all = false
      end
    end
    return table.concat(kept, separator), all
  end
  package.path, package.cpath = filter(search.path, ";"), filter(search.cpath, ";")
  for _, option in ipairs({ "runtimepath", "packpath" }) do
    -- a comma in a directory name is written `\,`
    local text, all = filter(vim.o[option]:gsub("\\,", "\1"), ",")
    if not all then
      vim.o[option] = text:gsub("\1", "\\,")
    end
  end
end

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local engine_root = here:match("^(.*)/scripts/[^/]+$") or "."

--- Put a dependency on the runtimepath, if it is not already reachable: an environment variable, a `.deps/` checkout,
--- a sibling checkout (the same three places `scripts/gen_map.lua` looks).
---@param modname string
---@param dirname string
local function ensure(modname, dirname)
  if pcall(require, modname) then
    return
  end
  local candidates = {}
  local env_dir = vim.env[dirname:upper():gsub("[.-]", "_") .. "_DIR"]
  if env_dir and env_dir ~= "" then
    candidates[#candidates + 1] = env_dir
  end
  candidates[#candidates + 1] = engine_root .. "/.deps/" .. dirname
  candidates[#candidates + 1] = vim.fs.dirname(engine_root) .. "/" .. dirname
  for _, dir in ipairs(candidates) do
    if vim.fn.isdirectory(dir) == 1 then
      vim.opt.runtimepath:prepend(dir)
      if pcall(require, modname) then
        return
      end
    end
  end
  io.stderr:write(("fleet_report: %s not found (probed require('%s')).\n"):format(dirname, modname))
  os.exit(2)
end

vim.opt.runtimepath:prepend(engine_root)
ensure("lib.nvim.fs.read", "lib.nvim")

---@param message string
local function usage(message)
  io.stderr:write("fleet_report: " .. message .. "\n")
  io.stderr:write(
    "usage: nvim -n -i NONE --headless -u NONE -l scripts/fleet_report.lua "
      .. "[--dir=<folder>]... [--skip=<pattern>]... [--include-private] [--json] [--top=<n>] [--with-generated] [--findings=<check>]... "
      .. "[<root>...]\n"
  )
  os.exit(2)
end

local dirs, roots = {}, {}
-- A folder name that matches one of these Lua patterns is not taken by `--dir`; `--skip=` adds one (a Lua pattern has
-- no alternation, so each pattern is its own option).
local skips = { "%-wt%-" }
local as_json, with_generated, include_private = false, false, false
local top = 25
local findings = {}
local no_ignore, ignore_file = false, nil
for _, a in ipairs(_G.arg or {}) do
  if a:match("^%-%-dir=") then
    dirs[#dirs + 1] = a:sub(#"--dir=" + 1)
  elseif a:match("^%-%-skip=") then
    skips[#skips + 1] = a:sub(#"--skip=" + 1)
  elseif a:match("^%-%-findings=") then
    local check = a:sub(#"--findings=" + 1)
    if check == "" then
      usage("--findings wants a check name")
    end
    findings[#findings + 1] = check
  elseif a == "--json" then
    as_json = true
  elseif a == "--with-generated" then
    with_generated = true
  elseif a == "--include-private" then
    include_private = true
  elseif a == "--no-ignore" then
    no_ignore = true
  elseif a:match("^%-%-ignore%-file=") then
    ignore_file = a:sub(#"--ignore-file=" + 1)
  elseif a:match("^%-%-top=") then
    top = tonumber(a:sub(#"--top=" + 1))
    if not top or top < 1 then
      usage("--top wants a positive number")
    end
  elseif a:sub(1, 2) == "--" then
    usage("unknown option " .. a)
  else
    roots[#roots + 1] = a
  end
end

local fleet = require("docmap.core.fleet")
local fleet_ignore = require("docmap.core.fleet_ignore")

-- The user's own list of what a scan leaves out (`docmap.core.fleet_ignore`): never a file of a repository.
local ignore_path = ignore_file or fleet_ignore.default_path()
local ignore_rules, ignore_problems = {}, {}
if not no_ignore then
  ignore_rules, ignore_problems = fleet_ignore.load(ignore_path)
end
for _, problem in ipairs(ignore_problems) do
  io.stderr:write(("fleet_report: warning: %s: %s\n"):format(ignore_path, problem))
end

-- A root named on the command line was asked for: read, but say so when its name looks private. Its name is the one
-- of the resolved folder (`.` in a private repository is that repository). A root that is no repository itself but
-- holds a private one (the parent folder named without `--dir=`) would read it unasked, since the scan walks into
-- nested checkouts: refused unless `--include-private`.
for _, root in ipairs(roots) do
  local real = vim.uv.fs_realpath(root) or root
  local private = fleet.private_match(real)
  if private then
    io.stderr:write(
      ("fleet_report: warning: %s looks like a private repository (its name matches %q); read because it was named\n"):format(
        root,
        private
      )
    )
  elseif
    not include_private
    and vim.fn.isdirectory(real) == 1
    and not vim.uv.fs_stat(real .. "/.git")
  then
    for name, kind in vim.fs.dir(real) do
      local held = kind == "directory"
        and vim.uv.fs_stat(real .. "/" .. name .. "/.git")
        and fleet.private_match(name)
      if held then
        usage(
          ("%s holds the private repository %s (its name matches %q): name it as a root, use --dir=, or pass --include-private"):format(
            root,
            name,
            held
          )
        )
      end
    end
  end
end

-- `--dir` never takes a private one unless asked: a mistyped `--skip` (a Lua pattern has no `|`) must not be what
-- keeps it out.
for _, dir in ipairs(dirs) do
  if vim.fn.isdirectory(dir) == 0 then
    usage(dir .. " is not a folder")
  end
  local names = {}
  for name, kind in vim.fs.dir(dir) do
    local skipped = false
    for _, pattern in ipairs(skips) do
      if name:find(pattern) then
        skipped = true
        break
      end
    end
    if kind == "directory" and not skipped and vim.uv.fs_stat(dir .. "/" .. name .. "/.git") then
      local private = not include_private and fleet.private_match(name)
      if fleet_ignore.repo_ignored(ignore_rules, name) then
        io.stderr:write(
          ("fleet_report: skipped %s: on the ignore list (%s)\n"):format(name, ignore_path)
        )
      elseif private then
        io.stderr:write(
          ("fleet_report: skipped %s: a private repository (its name matches %q; --include-private reads it)\n"):format(
            name,
            private
          )
        )
      else
        names[#names + 1] = name
      end
    end
  end
  table.sort(names)
  for _, name in ipairs(names) do
    roots[#roots + 1] = dir:gsub("\\", "/"):gsub("/+$", "") .. "/" .. name
  end
end
if #roots == 0 then
  usage("no repository given")
end

local repos, failed = fleet.scan_roots(roots, {
  with_generated = with_generated,
  ignore = ignore_rules,
  progress = function(line)
    io.stderr:write(line .. "\n")
  end,
})
fleet.write(
  fleet.join(repos, { findings = findings }),
  failed,
  { json = as_json, top = top },
  io.stdout
)
vim.cmd("cq " .. (#failed > 0 and 1 or 0))
