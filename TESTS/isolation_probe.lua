-- TESTS/isolation_probe.lua -- the child editor of TESTS/isolation_spec.lua. Its environment points into a decoy
-- folder, as the environment of a machine points at its real data.
--
--   nvim -n -i NONE --headless -u NONE -l TESTS/isolation_probe.lua <decoy> <result file>
--
-- It loads what starts a spec, then does what specs do, and writes down: the variables and `stdpath()` folders that
-- still name the decoy, every path below it the editor looked at, and what its git reads as the user.

local decoy, result = arg[1], arg[2]
local tests =
  vim.fs.dirname(vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")))
local needle = vim.fs.normalize(decoy):lower()

---@param value any
---@return boolean
local function in_decoy(value)
  return type(value) == "string" and value:gsub("\\", "/"):lower():find(needle, 1, true) ~= nil
end

local touched = {}
-- the one look TESTS/isolate.lua takes on purpose: for the checkout of lib.nvim, where `$LIB_NVIM_DIR` names none
local LIB = "/repos/lib.nvim/lua/lib/nvim"

---Note every call of `lib[name]` whose first argument is a path below the decoy.
---@param lib table
---@param names string[]
local function watch(lib, names)
  for _, name in ipairs(names) do
    local real = lib[name]
    lib[name] = function(path, ...)
      if in_decoy(path) and not (name == "isdirectory" and path:sub(-#LIB) == LIB) then
        touched[#touched + 1] = name .. " " .. path
      end
      return real(path, ...)
    end
  end
end

-- before anything of the plugin is loaded: a module may keep one of these in a local
watch(vim.uv, { "fs_open", "fs_stat", "fs_lstat", "fs_scandir", "fs_opendir", "fs_mkdir" })
watch(vim.fn, { "readfile", "writefile", "mkdir", "isdirectory", "filereadable", "readdir" })
watch(io, { "open", "lines" })

dofile(tests .. "/minimal_init.lua")

-- the home folders are not redirected (testing.nvim leaves them alone too); git is asked below what it reads there
local HOMES = {
  HOME = true,
  USERPROFILE = true,
  APPDATA = true,
  LOCALAPPDATA = true,
  HOMEDRIVE = true,
  HOMEPATH = true,
}

local out = { leaked = {}, stdpaths = {} }
for name, value in pairs(vim.fn.environ()) do
  if not HOMES[name:upper()] and in_decoy(value) then
    out.leaked[#out.leaked + 1] = name
  end
end
table.sort(out.leaked)
for _, what in ipairs({ "config", "data", "state", "cache" }) do
  if in_decoy(vim.fn.stdpath(what)) then
    out.stdpaths[#out.stdpaths + 1] = what
  end
end

-- where the plugin keeps and looks up its own files
out.paths = {}
local ignore = require("docmap.core.fleet_ignore")
if in_decoy(ignore.default_path()) then
  out.paths[#out.paths + 1] = "fleet-ignore"
end
ignore.load(ignore.default_path())
if in_decoy(require("docmap.editor.browse.trail_store").path()) then
  out.paths[#out.paths + 1] = "trails"
end

local folder = vim.fn.tempname()
vim.fn.mkdir(folder, "p")
local git = vim
  .system({ "git", "config", "--get-regexp", "^user[.]" }, { cwd = folder, text = true })
  :wait()
out.git_user = vim.trim(git.stdout or "")

out.nosystem = vim.env.GIT_CONFIG_NOSYSTEM
out.touched = touched
local file = assert(io.open(result, "wb"))
file:write(vim.json.encode(out))
file:close()
os.exit(0)
