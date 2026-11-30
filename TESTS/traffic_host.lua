-- TESTS/traffic_host.lua — the host behind TESTS/sheets/endpoints-traffic*.sheet.lua, as a process of its own.
--
--   nvim --headless -u NONE -l TESTS/traffic_host.lua <host dir> <port> [empty]
--
-- Run from the repo root as the apps `traffic-host` and `traffic-host-empty` of `.testing.lua` (`sheets.apps`), like
-- TESTS/telemetry_host.lua: the real `:DocMap serve` (`editor/serve.lua`, `core/api.lua`) over the map of the
-- lookup_page fixture, on a free port. `/api/traffic` reads runtime-analysis' request history through the real
-- `runtime-analysis.traffic` and `shape`; the history itself (what `:RA send` recorded) is a stand-in for
-- `runtime-analysis.history.list` with three sends to two endpoints, as TESTS/api_spec.lua has them, so nothing
-- of the machine's real history is read. With `empty` the history holds nothing. Its first stdout line, the URL,
-- becomes `${host}`.

local host, port, mode = arg[1], tonumber(arg[2]), arg[3]
assert(host and port, "usage: traffic_host.lua <host dir> <port> [empty]")
local root = vim.fs.normalize(vim.fn.getcwd())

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

if not pcall(require, "runtime-analysis.traffic") then
  die("runtime-analysis.nvim is not beside this repository (runtime-analysis.traffic)")
end

local SENDS = {
  {
    method = "GET",
    url = "https://api.example.com/users?page=1",
    status = 200,
    duration_ms = 30,
    bytes = 120,
    shape = { type = "object", keys = { id = "number", name = "string" } },
  },
  {
    method = "GET",
    url = "https://api.example.com/users",
    status = 500,
    duration_ms = 10,
    bytes = 12,
  },
  { method = "POST", url = "https://api.example.com/users" },
}
package.loaded["runtime-analysis.history"] = {
  list = function()
    return mode == "empty" and {} or vim.deepcopy(SENDS)
  end,
}

-- the map of the page, as shape_host.lua writes it
local docmap = require("docmap")
local opts =
  require("docmap.config").build(root .. "/TESTS/fixtures/lookup_page", { source = "lua/look" })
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

local url, err = require("docmap.editor.serve").start({
  root = host,
  out_dir = "docs/map",
  serve_port = port,
  title = "docmap-sheet-traffic",
})
if not url then
  die(tostring(err))
end
io.stdout:write(url .. "\n")
io.stdout:flush()
vim.wait(120000, function()
  return false
end, 200)
