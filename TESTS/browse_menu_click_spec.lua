-- TESTS/browse_menu_click_spec.lua — the right-click menu of the :DocBrowse list: it opens, and its entries act on the
-- row under the pointer, not on the one the cursor was left on.
--
-- A headless run has no pointer, so an embedded Neovim with an attached screen gets real clicks (`nvim_input_mouse`).
-- `contextmenu.open` is a stand-in there that keeps the items: what matters is what they act on, not how they are drawn.

return function(H)
  local eq, ok = H.eq, H.ok

  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  local env = {}
  for _, name in ipairs({ "STATE", "DATA", "CACHE", "CONFIG" }) do
    env["XDG_" .. name .. "_HOME"] = tmp .. "/" .. name:lower()
  end
  local chan = vim.fn.jobstart(
    { vim.v.progpath, "--embed", "--clean", "-n", "-i", "NONE" },
    { rpc = true, env = env }
  )
  assert(chan > 0, "could not start an embedded Neovim: " .. tostring(chan))

  local function lua(code, ...)
    return vim.rpcrequest(chan, "nvim_exec_lua", code, { ... })
  end

  ---Right-click a screen cell (1-based); the names of the menu, or nil when none opened.
  ---@param row integer
  ---@param col integer
  ---@return table<string, boolean>|nil
  local function click(row, col)
    lua("_G.ITEMS, _G.SEEN = nil, false")
    vim.rpcrequest(chan, "nvim_command", "redraw")
    vim.rpcrequest(chan, "nvim_input_mouse", "right", "press", "", 0, row - 1, col - 1)
    vim.rpcrequest(chan, "nvim_input_mouse", "right", "release", "", 0, row - 1, col - 1)
    vim.wait(3000, function()
      return lua("return _G.SEEN")
    end, 5)
    ok(lua("return _G.SEEN"), "the click was read")
    local names = lua([[
      if not _G.ITEMS then return "none" end
      local names = {}
      for _, item in ipairs(_G.ITEMS) do names[vim.trim(item.name)] = true end
      return names
    ]])
    return names ~= "none" and names or nil
  end

  local PIN = "Pin / unpin the entry under the cursor"
  local CLOSE = "Close"

  local done, err = pcall(function()
    vim.rpcrequest(chan, "nvim_ui_attach", 120, 40, {})
    lua("vim.o.runtimepath = ...", vim.o.runtimepath)
    lua([[
      vim.o.mouse, vim.o.mousemodel, vim.o.mousetime = "a", "extend", 0
      _G.NOTES = {}
      vim.notify = function(msg) _G.NOTES[#_G.NOTES + 1] = msg end
      require("lib.nvim.contextmenu").open = function(items) _G.ITEMS = items end
      vim.on_key(function(key)
        if vim.fn.keytrans(key):find("RightRelease") then
          vim.schedule(function() _G.SEEN = true end)
        end
      end)
      local nodes, order, children = {}, { "lua/x" }, {}
      for _, name in ipairs({ "alpha", "beta", "gamma" }) do
        local id = "lua/x/" .. name
        order[#order + 1], children[#children + 1] = id, id
        nodes[id] = {
          id = id, kind = "module", name = name, path = id, source = id .. ".lua", module = "x." .. name,
          summary = "", body = "", parent = "lua/x", children = {}, functions = {}, requires = {},
          required_by = {}, requires_external = {}, symbols = {}, types = {}, depth = 1,
        }
      end
      nodes["lua/x"] = {
        id = "lua/x", kind = "namespace", name = "x", path = "lua/x", summary = "", body = "",
        children = children, functions = {}, requires = {}, required_by = {}, requires_external = {},
        symbols = {}, types = {}, depth = 0,
      }
      require("docmap.editor.browse.source").acquire = function()
        return { root = "lua/x", meta = { title = "x" }, order = order, nodes = nodes }
      end
    ]])
    eq(lua([[return require("docmap.editor.browse").open({ root = ... })]], tmp), true, "it opens")
    local at = lua([[
      _G.LIST = vim.api.nvim_get_current_win()
      local rows = {}
      for i, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
        rows[line:match("alpha") or line:match("beta") or line:match("gamma") or i] = i
      end
      local first = vim.fn.screenpos(0, 1, 1)
      return { rows = rows, top = first.row - 1, col = first.col + 3, last = vim.api.nvim_buf_line_count(0) }
    ]])
    ok(at.rows.alpha and at.rows.beta, "the fixture is listed: " .. vim.inspect(at.rows))
    local function cursor(line)
      if line then
        lua("vim.api.nvim_win_set_cursor(_G.LIST, { ..., 0 })", line)
      end
      return lua("return vim.api.nvim_win_get_cursor(_G.LIST)[1]")
    end

    cursor(at.rows.alpha)
    local names = click(at.top + at.rows.beta, at.col)
    ok(names, "a click on a row opens the menu: " .. vim.inspect(lua("return _G.NOTES")))
    ok(names[PIN] and names[CLOSE], "row and page entries: " .. vim.inspect(names))
    eq(cursor(), at.rows.beta, "the cursor is on the clicked row")
    lua(
      [[
      for _, item in ipairs(_G.ITEMS) do
        if vim.trim(item.name) == ... then item.cmd() end
      end
    ]],
      PIN
    )
    eq(
      lua(
        [[
        local source = require("docmap.editor.browse.source")
        local pins = require("docmap.editor.browse.trail").list(source.norm_root(...))
        return table.concat(vim.tbl_map(function(pin) return pin.id end, pins), " ")
      ]],
        tmp
      ),
      "lua/x/beta",
      "the clicked entry is pinned, not the one the cursor was on"
    )

    cursor(at.rows.alpha)
    names = click(at.top + at.last + 2, at.col)
    ok(names, "below the last row there is a menu too")
    ok(names[CLOSE] and not names[PIN], "without what acts on a row: " .. vim.inspect(names))
    eq(cursor(), at.rows.alpha, "and the cursor stays")

    eq(click(at.top + at.rows.beta, 80), nil, "a click in the detail pane: no menu")
    eq(cursor(), at.rows.alpha, "and the cursor stays")
  end)
  vim.fn.jobstop(chan)
  vim.fn.jobwait({ chan }, 3000)
  vim.fn.delete(tmp, "rf")
  if not done then
    error(err, 0)
  end
end
