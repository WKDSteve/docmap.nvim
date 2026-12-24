-- TESTS/browse_without_ui_nvim_spec.lua — `:DocBrowse` without ui.nvim, or with one that has no `ui.contextmenu`.
--
-- The browser needs ui.nvim; without it every way in ended in "module 'ui.contextmenu' not found" and a traceback.
-- It has to say what is missing, and what does not draw a browser has to go on working.

return function(H)
  local eq, ok = H.eq, H.ok
  local i18n = require("docmap.core.i18n")

  -- What requires ui.nvim, loaded anew while it is hidden.
  local OWN = {
    "docmap.editor.browse",
    "docmap.editor.health",
    "docmap.editor.pick",
    "docmap.integrations.menu",
    "docmap.bindings.docs",
  }

  ---Run `f` with the modules hidden: `require` answers for them what it answers for a module that is not there.
  ---@param hidden string[]
  ---@param f fun(said: { msg: string, level: integer? }[])
  local function without(hidden, f)
    local loaded = {}
    for _, name in ipairs(OWN) do
      loaded[name] = package.loaded[name] or false
      package.loaded[name] = nil
    end
    -- Not `package.preload` with a function that raises: LuaJIT keeps a mark for a loader that failed, and the
    -- second `require` then says "loop or previous error", which a module that is not there never does.
    local real_require = require
    _G.require = function(name)
      if vim.tbl_contains(hidden, name) then
        error(("module '%s' not found:\n\tno field package.preload['%s']"):format(name, name), 0)
      end
      return real_require(name)
    end
    local said = {}
    local notify = vim.notify
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.notify = function(msg, level)
      said[#said + 1] = { msg = msg, level = level }
    end
    local ran, err = pcall(f, said)
    vim.notify = notify
    _G.require = real_require
    for name, was in pairs(loaded) do
      package.loaded[name] = was or nil
    end
    if not ran then
      error(err, 0)
    end
  end

  local ALL = { "ui.kit", "ui.kit.history", "ui.contextmenu" }
  local OLD = { "ui.contextmenu" }
  local root = vim.fn.getcwd()

  for what, hidden in pairs({ ["no ui.nvim"] = ALL, ["an old ui.nvim"] = OLD }) do
    without(hidden, function(said)
      local windows = #vim.api.nvim_list_wins()
      local run = require("docmap.bindings.usrcmds.browse").run
      local wanted = i18n.t("editor.browse.needs-ui-nvim", {
        problem = i18n.t("editor.ui-nvim.missing", { module = hidden[1] }),
      })
      for _, arg in ipairs({
        "",
        "live",
        "history",
        "trail",
        "endpoints",
        "telemetry",
        "loaded",
        "rules",
        "traffic",
        "docmap.core",
      }) do
        local before = #said
        local ran, err = pcall(run, { cfg = { root = root } }, arg)
        local name = what .. ": :DocBrowse " .. arg
        ok(ran, name .. " does not raise: " .. tostring(err))
        eq(#said - before, 1, name .. " says one thing")
        local last = said[#said] or {}
        ok(
          tostring(last.msg):find(wanted, 1, true) ~= nil,
          name .. " names what is missing: " .. tostring(last.msg)
        )
        eq(last.level, vim.log.levels.ERROR, name .. " says it as an error")
      end

      -- the API
      local browse = require("docmap").browse
      eq(browse.open({ root = root }), false, what .. ": open() answers that nothing opened")
      ok(pcall(browse.toggle, { root = root }), what .. ": toggle() does not raise")
      eq(browse.is_open(), false, what .. ": no browser is open")
      ok(pcall(browse.close), what .. ": close() does not raise")
      eq(#vim.api.nvim_list_wins(), windows, what .. ": no window is left behind")

      -- the menu entries for a host
      local menu = require("docmap.integrations.menu")
      local st = {
        mode = "structure",
        keys = { { desc_key = "editor.browse.load-failed", keys = { "x" }, run = function() end } },
      }
      eq(#menu.items(st), 0, what .. ": no menu entries")
      eq(menu.submenu(nil, st), nil, what .. ": no submenu")

      -- the list of the bindings describes the browser and does not open it
      ok(
        require("docmap.bindings.docs").render():find("DocBrowse", 1, true) ~= nil,
        what .. ": the bindings page is still written"
      )
    end)
  end

  -- `:DocMap pick` without a picker of pickers.nvim falls back to the kit
  without(ALL, function()
    local soft_require = require("docmap.core.soft_require")
    local probe = soft_require.probe
    soft_require.probe = function()
      return nil
    end
    local errors = {}
    local ran, err = pcall(require("docmap.editor.pick").run, {
      cfg = { root = root, title = "app" },
      handle = {
        ir = function()
          return {
            root = "a",
            order = { "a" },
            nodes = { a = { id = "a", module = "app", source = "lua/app.lua", children = {} } },
          }
        end,
      },
      notify = {
        error = function(msg)
          errors[#errors + 1] = msg
        end,
      },
      command_name = "DocMap",
    })
    soft_require.probe = probe
    ok(ran, "pick without ui.nvim does not raise: " .. tostring(err))
    eq(
      errors[1],
      i18n.t("editor.pick.needs-ui-nvim", {
        problem = i18n.t("editor.ui-nvim.missing", { module = "ui.kit" }),
      }),
      "pick without ui.nvim says what is missing"
    )
  end)

  -- `:checkhealth docmap`
  local function health(hidden)
    local lines = {}
    without(hidden, function()
      local saved, saved_deps = rawget(vim, "health"), package.loaded["lib.nvim.deps.health"]
      local function sink(kind)
        return function(message)
          lines[#lines + 1] = kind .. " " .. tostring(message)
        end
      end
      vim.health = {
        start = sink("start"),
        ok = sink("ok"),
        warn = sink("warn"),
        error = sink("error"),
        info = sink("info"),
      }
      package.loaded["lib.nvim.deps.health"] = { report_for = function() end }
      local ran, err = pcall(function()
        require("docmap.editor.health").check()
      end)
      vim.health = saved
      package.loaded["lib.nvim.deps.health"] = saved_deps
      ok(ran, "health: the report finishes: " .. tostring(err))
    end)
    return lines
  end
  local function missing(name)
    return "warn "
      .. i18n.t("health.ui-nvim.missing", {
        problem = i18n.t("editor.ui-nvim.missing", { module = name }),
      })
  end
  ok(vim.tbl_contains(health(ALL), missing("ui.kit")), "health: no ui.nvim")
  ok(vim.tbl_contains(health(OLD), missing("ui.contextmenu")), "health: an old ui.nvim")
  ok(vim.tbl_contains(health({}), "ok " .. i18n.t("health.ui-nvim.ok")), "health: ui.nvim is there")
end
