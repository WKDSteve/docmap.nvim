-- TESTS/serve_host.lua — the host behind TESTS/sheets/history-tab-served.sheet.lua, as a process of its own.
--
--   nvim --headless -u NONE -l TESTS/serve_host.lua <host dir> <port>
--
-- Run from the repo root as the app `serve-host` of `.testing.lua` (`sheets.apps`), like TESTS/shape_host.lua, but
-- with nothing stood in for: the host dir becomes a real git repository (the maps_page fixture, two commits) and
-- `:DocMap serve` (`editor/serve.lua`, `core/api.lua`) answers `/api/commits` from a real `git log`.
--
--   first commit:  the sources of the fixture
--   second commit: the generated map (docs/map)
--
-- The subjects below are what the sheet waits for on the History tab. Its first stdout line, the URL, becomes
-- `${host}` of the sheet. The repository is the sheet's preparation: its git calls are made here, in a process of the
-- sheet's own, with the identity and the hooks of the machine out of the way (`-c`), and it lives in `${temp}`.

local host, port = arg[1], tonumber(arg[2])
assert(host and port, "usage: serve_host.lua <host dir> <port>")
local root = vim.fs.normalize(vim.fn.getcwd())

local SUBJECTS = { "first: the sources of the fixture", "second: the generated map" }

---The runtimepath this host adds: the caller's, or the repo and its dependencies found the way testing.nvim does.
---@return string
local function added_rtp()
  local given = vim.env.DOCMAP_SHAPE_HOST_RTP
  if given and given ~= "" then
    return given
  end
  local dirs = { root }
  for _, dep in ipairs({ "lib.nvim", "runtime-analysis.nvim", "ui.nvim" }) do
    local env = vim.env[dep:gsub("%.nvim$", ""):gsub("%-", "_"):upper() .. "_NVIM_DIR"]
    dirs[#dirs + 1] = (env and env ~= "") and env or vim.fs.dirname(root) .. "/" .. dep
  end
  return table.concat(dirs, ",")
end
vim.o.runtimepath = added_rtp() .. "," .. vim.o.runtimepath

---Say why the host cannot run, the way the sheet's `ready` line shows it, and stop.
---@param why string
local function die(why)
  io.stdout:write("failed " .. why .. "\n")
  io.stdout:flush()
  os.exit(1)
end

---@param dir string
---@param args string[]
local function git(dir, args)
  local cmd = {
    "git",
    "-c",
    "user.name=Ada",
    "-c",
    "user.email=ada@example.test",
    "-c",
    "commit.gpgsign=false",
    "-c",
    "core.hooksPath=" .. dir .. "/.git/no-hooks",
  }
  vim.list_extend(cmd, args)
  local done = vim.system(cmd, { cwd = dir, text = true }):wait(30000)
  if done.code ~= 0 then
    die("git " .. table.concat(args, " ") .. ": " .. vim.trim(done.stderr or ""))
  end
end

---@param from string
---@param to string
local function copy_tree(from, to)
  vim.fn.mkdir(to, "p")
  for name, kind in vim.fs.dir(from) do
    if kind == "directory" then
      copy_tree(from .. "/" .. name, to .. "/" .. name)
    else
      local src = assert(io.open(from .. "/" .. name, "rb"))
      local out = assert(io.open(to .. "/" .. name, "wb"))
      out:write(src:read("*a"))
      src:close()
      out:close()
    end
  end
end

copy_tree(root .. "/TESTS/fixtures/maps_page", host)
git(host, { "init", "-q", "-b", "main" })
git(host, { "add", "-A" })
git(host, { "commit", "-q", "-m", SUBJECTS[1] })

local docmap = require("docmap")
local opts = require("docmap.config").build(host, { source = "lua/app" })
local ir, findings = docmap.scan_full(opts)
vim.fn.mkdir(host .. "/docs/map", "p")
for name, body in pairs({
  ["index.html"] = docmap.render.html(ir, findings, opts),
  ["module_map.json"] = docmap.to_json(ir),
}) do
  local f = assert(io.open(host .. "/docs/map/" .. name, "wb"))
  f:write(body)
  f:close()
end
git(host, { "add", "-A" })
git(host, { "commit", "-q", "-m", SUBJECTS[2] })

-- no `git` option: the server asks the real one
local url, err = require("docmap.editor.serve").start({
  root = host,
  out_dir = "docs/map",
  serve_port = port,
})
if not url then
  die(tostring(err))
end
-- the line `ready` of the app waits for; it becomes `${host}` of the sheet
io.stdout:write(url .. "\n")
io.stdout:flush()
-- Until the spec that started this stops it. Bounded, so a spec that died leaves no server behind for long.
vim.wait(120000, function()
  return false
end, 200)
