-- Each stand-in below is a second value for a field on purpose.
---@diagnostic disable: duplicate-set-field
-- TESTS/luals_async_spec.lua -- in a running editor the LuaLS pass does not hold up the command: `:DocMap full`,
-- and every command of a tree with `luals = true`, returns before lua-language-server has answered, and starts it
-- once. Without a UI the commands stay synchronous.
--
-- No language server here: `spawn_capture` is a stand-in that keeps each run until the spec answers it, so "the
-- command came back first" is something to look at, not a timing.

return function(H)
  H.with_restore({ groups = { "docmap.revisions.", "docmap.unwritten", "LibDocmap" } }, function()
    local eq, ok = H.eq, H.ok
    local registry = require("docmap.editor.registry")

    local root = (H.tmpfile("_luals_async"):gsub("\\", "/"))
    H.write(
      root .. "/lua/demo/init.lua",
      { "---@module 'demo'", "--- Demo.", "local M = {}", "return M" }
    )
    H.write(
      root .. "/lua/demo/@types/init.lua",
      { "---@meta", "---@class Demo.Thing", "---@field name string" }
    )
    root = H.canonical(root)

    ---@type fun()[] One per started run: answers it.
    local runs = {}
    local answer_at_once = false

    local SPAWN, LUALS = "lib.nvim.cross.uv.spawn_capture", "docmap.core.luals"
    local saved_spawn, saved_luals = package.loaded[SPAWN], package.loaded[LUALS]
    local real_executable, real_uis = vim.fn.executable, vim.api.nvim_list_uis

    package.loaded[SPAWN] = function(argv, _, on_done)
      local out
      for _, arg in ipairs(argv) do
        out = arg:match("^%-%-doc_out_path=(.*)$") or out
      end
      local function answer()
        local doc = {
          {
            name = "Demo.Thing",
            defines = { { file = "@types/init.lua", type = "doc.class" } },
          },
        }
        vim.fn.writefile({ vim.json.encode(doc) }, out .. "/doc.json")
        on_done({ ok = true, code = 0, signal = 0, stdout = "", stderr = "", timed_out = false })
      end
      runs[#runs + 1] = answer
      if answer_at_once then
        vim.schedule(answer)
      end
    end
    package.loaded[LUALS] = nil -- it takes `spawn_capture` when it loads
    vim.fn.executable = function(name)
      if name == "lua-language-server" then
        return 1
      end
      return real_executable(name)
    end

    local function with_ui(attached)
      vim.api.nvim_list_uis = function()
        return attached and { {} } or {}
      end
    end

    ---@return string? artifact
    local function map()
      return H.slurp(root .. "/docs/map/module_map.json")
    end

    local function fresh()
      registry.uninstall(root)
      vim.fn.delete(root .. "/docs", "rf")
      runs = {}
    end

    ---@param extra table?
    ---@return Docmap.Handle
    local function setup(extra)
      return require("docmap.bindings.usrcmds").setup(vim.tbl_extend("force", {
        root = root,
        source = "lua/demo",
        lua_root = "lua",
        command_name = "DocMapAsyncSpec",
        browse_command_name = "DocBrowseAsyncSpec",
        hover = false,
        telemetry = false,
        progress_style = "notify",
        luals_timeout_ms = 500,
      }, extra or {}))
    end

    local done, failure = pcall(function()
      with_ui(true)

      -- ── :DocMap full ─────────────────────────────────────────────────────
      local handle = setup()
      local changes = 0
      handle.on_change(function()
        changes = changes + 1
      end)

      vim.cmd("DocMapAsyncSpec full")
      eq(#runs, 1, "full: lua-language-server is started")
      eq(map(), nil, "full: the command returns before the map is written")

      vim.cmd("DocMapAsyncSpec full")
      eq(#runs, 1, "full again: joins the run on its way")

      runs[1]()
      ok((map() or ""):find("Demo.Thing", 1, true), "full: the answer writes the enriched map")
      eq(changes, 1, "full: one scan, the subscribers are told once")

      -- ── luals = true, on a tree no handle was made for yet ───────────────
      fresh()
      setup({ luals = true })
      fresh()

      vim.cmd("DocMapAsyncSpec")
      eq(#runs, 1, "luals configured: one run, not one on install and one for the command")
      eq(map(), nil, "luals configured: the plain command returns first too")
      local made = assert(registry.get(root), "the command made a handle")
      ok(made.ir().nodes, "a read meanwhile is answered")
      eq(#runs, 1, "... without a second lua-language-server")
      runs[1]()
      ok((map() or ""):find("Demo.Thing", 1, true), "luals configured: the map is written")

      -- ── :DocMap check ────────────────────────────────────────────────────
      runs = {}
      local list = vim.fn.getqflist({ id = 0 }).id
      vim.cmd("DocMapAsyncSpec check")
      eq(#runs, 1, "check: one run")
      eq(vim.fn.getqflist({ id = 0 }).id, list, "check: returns before it reports")
      runs[1]()
      ok(vim.fn.getqflist({ id = 0 }).id ~= list, "check: the answer fills the quickfix list")

      -- ── :DocMap open on a tree no handle was made for yet ────────────────
      fresh()
      setup({ luals = true })
      fresh()

      local ask = require("docmap.ask")
      local open_cmd = require("docmap.bindings.usrcmds.open")
      local real_confirm, real_show = ask.confirm, open_cmd.show
      local accept
      local shown = 0
      ask.confirm = function(_, _, cb)
        accept = cb
      end
      open_cmd.show = function()
        shown = shown + 1
      end
      local opened, open_failure = pcall(function()
        vim.cmd("DocMapAsyncSpec open")
        eq(#runs, 0, "open: no scan on the way to the question")
        assert(accept, "open: a missing map is asked about")(true)
        eq(#runs, 1, "open: accepted, one run")
        eq(shown, 0, "open: not before the map is written")
        runs[1]()
        eq(shown, 1, "open: the page is opened once the answer is there")
      end)
      ask.confirm, open_cmd.show = real_confirm, real_show
      if not opened then
        error(open_failure, 0)
      end

      -- ── diagnostics on a tree no handle was made for yet ─────────────────
      fresh()
      answer_at_once = true -- `setup()` itself publishes, from a scan of its own
      setup({ luals = true, diagnostics = true })
      answer_at_once = false
      fresh()

      vim.cmd("DocMapAsyncSpec")
      eq(#runs, 1, "diagnostics: no scan of their own on install before the command's")
      eq(map(), nil, "diagnostics: the command returns first")
      runs[1]()
      ok((map() or ""):find("Demo.Thing", 1, true), "diagnostics: the map is written")

      -- ── no UI: nobody to keep typing, and `+qa` must not cut the run off ──
      fresh()
      with_ui(false)
      setup()
      answer_at_once = true
      vim.cmd("DocMapAsyncSpec full")
      ok((map() or ""):find("Demo.Thing", 1, true), "no UI: written when the command returns")
      eq(#runs, 1, "no UI: one run")

      -- ── the watch ────────────────────────────────────────────────────────
      fresh()
      local live = require("docmap").install({
        root = root,
        source = "lua/demo",
        lua_root = "lua",
        luals = true,
        luals_timeout_ms = 500,
        watch = true,
        watch_ms = 30,
      })
      local rescans = 0
      live.on_change(function()
        rescans = rescans + 1
      end)
      answer_at_once = false
      runs = {}

      local function saved()
        vim.api.nvim_exec_autocmds("User", { pattern = "ReplacerDone", data = { applied = true } })
      end
      saved()
      ok(
        vim.wait(2000, function()
          return #runs == 1
        end, 5),
        "watch: a change starts a run"
      )
      saved()
      vim.wait(200)
      eq(#runs, 1, "watch: none beside the one on its way")
      runs[1]()
      eq(rescans, 1, "watch: the first answer is told")
      ok(
        vim.wait(2000, function()
          return #runs == 2
        end, 5),
        "watch: the change made during the run is read after it"
      )
      runs[2]()
      eq(rescans, 2, "watch: and told")
    end)

    registry.uninstall(root)
    -- `setup({ root = ... })` pins that root in the module, and `:checkhealth` asks it later
    package.loaded["docmap.bindings.usrcmds"] = nil
    package.loaded[SPAWN], package.loaded[LUALS] = saved_spawn, saved_luals
    vim.fn.executable, vim.api.nvim_list_uis = real_executable, real_uis
    vim.fn.setqflist({}, "f")
    vim.fn.delete(root, "rf")
    if not done then
      error(failure, 0)
    end
  end)
end
