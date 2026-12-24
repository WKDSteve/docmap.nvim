-- TESTS/open_literal_spec.lua -- the source of a map entry is opened by its real name, whatever characters the name holds.

local windows = vim.fn.has("win32") == 1
---@type string[]
local names = {
  "plain.md",
  "with space.md",
  "ümläut.md",
  "$LITERAL_NAME.md",
  "`mkdir marker`.md",
  "+x.md",
  "50%.md",
  "#1.md",
  "[1].md",
}
if not windows then
  table.insert(names, "line\nbreak.md") -- no file can have this name on Windows
end

local work, cwd, tab, before

---@param rel string
---@return string
local function put(rel)
  local path = work .. "/" .. rel
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local f = assert(io.open(path, "wb"))
  f:write("one\ntwo\nthree\n")
  f:close()
  return path
end

---The name of the buffer in the current window.
---@return string
local function shown()
  return vim.fs.normalize(vim.api.nvim_buf_get_name(0), { expand_env = false })
end

---Whether a name was read as syntax: that makes this folder.
---@return boolean
local function marked()
  return vim.uv.fs_stat(work .. "/marker") ~= nil
end

---An empty buffer of its own in the current window: `:edit` reuses it, never the one the editor started with.
local function blank()
  vim.api.nvim_win_set_buf(0, vim.api.nvim_create_buf(true, false))
end

local function begin()
  cwd = vim.fn.getcwd()
  work = vim.fn.tempname()
  vim.fn.mkdir(work, "p")
  work = vim.fs.normalize(assert(vim.uv.fs_realpath(work)), { expand_env = false })
  vim.api.nvim_set_current_dir(work)
  vim.env.LITERAL_NAME = "expanded"
  tab, before = vim.api.nvim_get_current_tabpage(), {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    before[buf] = true
  end
  vim.cmd("tab split")
  blank()
end

local function finish()
  if vim.api.nvim_tabpage_is_valid(tab) then
    vim.api.nvim_set_current_tabpage(tab)
  end
  vim.cmd("silent! tabonly!")
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if not before[buf] then
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end
  end
  vim.env.LITERAL_NAME = nil
  vim.api.nvim_set_current_dir(cwd)
  vim.fn.delete(work, "rf")
end

return function(H)
  begin()
  local ok, err = pcall(function()
    local pick = require("docmap.editor.pick")
    local kit = require("ui.kit")
    local select = kit.select
    local engines = package.loaded["pickers.engines"]
    package.loaded["pickers.engines"] = {} -- none: the kit is asked
    ---@diagnostic disable-next-line: duplicate-set-field
    kit.select = function(o)
      o.on_select(o.items[1])
    end
    local done, why = pcall(function()
      for _, name in ipairs(names) do
        local path = put(name)
        blank()
        local ir = { order = { "m" }, nodes = { m = { name = "m", module = "m", source = name } } }
        pick.run({
          handle = {
            ir = function()
              return ir
            end,
          },
          cfg = { root = work },
          notify = { warn = error, info = error },
        })
        H.eq(shown(), path, "pick")
        H.eq(marked(), false, "nothing ran: " .. name)
      end
    end)
    kit.select = select
    package.loaded["pickers.engines"] = engines
    assert(done, why)
    -- `gd` of the browser, which registers a hook for its trails
    H.with_restore({ groups = { "docmap.trail_store" } }, function()
      local dir = work .. "/map"
      vim.fn.mkdir(dir .. "/lua/t", "p")
      local f = assert(io.open(dir .. "/lua/t/init.lua", "wb"))
      f:write("---@module 't'\nlocal M = {}\nreturn M\n")
      f:close()
      local ir = require("docmap.core.scan").scan({
        root = dir,
        source = "lua/t",
        lua_root = "lua",
        extra_checks = {},
      })
      local source = require("docmap.editor.browse.source")
      local browse = require("docmap.editor.browse")
      local acquire = source.acquire
      ---@diagnostic disable-next-line: duplicate-set-field
      source.acquire = function()
        return ir
      end
      done, why = pcall(function()
        for _, name in ipairs(names) do
          local path = put("browse/" .. name)
          blank()
          for _, node in pairs(ir.nodes) do
            node.source = name
          end
          H.ok(browse.open({ root = work .. "/browse" }), "the browser opens")
          vim.api.nvim_feedkeys("gd", "x", false)
          H.eq(browse.is_open(), false, "gd closes the browser")
          H.eq(shown(), path, "gd")
          H.eq(marked(), false, "nothing ran: " .. name)
        end
      end)
      source.acquire = acquire
      assert(done, why)
    end)
  end)
  finish()
  assert(ok, err)
end
