---@module 'scripts.refresh_maps'
--- Writes the local module maps of a folder of checkouts again where the code moved on, for the cross-repository
--- answer of `scripts/affected_specs.lua --consumers`. What it does and leaves alone: `docmap.testing.refresh`.
---
---   nvim -n -i NONE --headless -u NONE -l scripts/refresh_maps.lua --dir=E:/repos --dry-run
---   nvim -n -i NONE --headless -u NONE -l scripts/refresh_maps.lua --dir=E:/repos
---
--- Options:
---   --dir=<folder>      the folder of the checkouts
---   --only=<name>,...   only these folders of it
---   --create            also write a map where there is none (only where git ignores it)
---   --all               also write the maps that are current
---   --dry-run           say what would be written, write nothing
---
--- Exit 0 when done, 1 when a map could not be written or a name of `--only` was not found, 2 for wrong arguments.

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
  io.stderr:write(("refresh_maps: %s not found (probed require('%s')).\n"):format(dirname, modname))
  os.exit(2)
end

vim.opt.runtimepath:prepend(engine_root)
ensure("lib.nvim.fs.read", "lib.nvim")

os.exit(require("docmap.testing.refresh").main(_G.arg or {}, io.stdout, io.stderr))
