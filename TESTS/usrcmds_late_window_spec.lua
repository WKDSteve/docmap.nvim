-- TESTS/usrcmds_late_window_spec.lua — `:DocMap diff` and a wide `:DocMap annotate` answer after the command
-- returned. The result goes to the window the command was typed in; what the user went on to is not replaced.

return function(H)
  H.with_restore(nil, function()
    local eq, ok = H.eq, H.ok
    local api = vim.api
    local docmap = require("docmap")
    local scan = require("docmap.core.scan")
    local git_async = require("docmap.bindings.usrcmds.git_async")

    local root = H.tmpfile("_late_window")
    ---@param rel string
    ---@param lines string[]
    local function write(rel, lines)
      vim.fn.mkdir(vim.fs.dirname(root .. "/" .. rel), "p")
      vim.fn.writefile(lines, root .. "/" .. rel)
    end
    write("lua/demo/a.lua", { "---@module 'demo.a'", "--- A.", "local M = {}", "return M" })
    docmap.generate({ root = root, source = "lua/demo", lua_root = "lua" })
    local artifact = table.concat(vim.fn.readfile(root .. "/docs/map/module_map.json"), "\n")
    -- more than one tick of `annotate` (CHUNK is 10)
    for i = 1, 15 do
      write(("lua/demo/m%02d.lua"):format(i), { "local M = {}", "function M.go() end", "return M" })
    end
    local ir = scan.scan({ root = root, source = "lua/demo", lua_root = "lua" })

    local infos = {}
    local ctx = {
      cfg = { root = root, out_dir = "docs/map", lua_root = "lua", progress_style = "notify" },
      command_name = "DocMap",
      handle = {
        ir = function()
          return ir
        end,
      },
      notify = {
        info = function(msg)
          infos[#infos + 1] = msg
        end,
        warn = function(msg)
          error("unexpected warning: " .. msg)
        end,
      },
    }

    local real_system = vim.system
    local on_exit
    local commands = {
      diff = {
        text = "M.go",
        run = function()
          require("docmap.bindings.usrcmds.diff").run(ctx, "HEAD")
        end,
        answer = function()
          on_exit({ code = 0, stdout = artifact, stderr = "" })
          ok(vim.wait(2000, git_async.idle, 5), "diff: the answer settles")
        end,
      },
      annotate = {
        text = "-- lua/demo/m01.lua",
        run = function()
          require("docmap.bindings.usrcmds.annotate").run(ctx, "")
        end,
        answer = function()
          ok(
            vim.wait(5000, function()
              return #infos > 0 and infos[#infos]:find("preview only", 1, true) ~= nil
            end, 5),
            "annotate: the plan settles"
          )
        end,
      },
    }

    local home, home_buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
    -- one window, the one of the harness, which no case closes
    local function alone()
      api.nvim_set_current_win(home)
      vim.cmd("silent! only")
      api.nvim_win_set_buf(home, home_buf) -- deleting the preview would close a window that shows it
    end
    local function buffer(lines)
      local buf = api.nvim_create_buf(true, false)
      api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      return buf
    end
    local function text(buf)
      return table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    end

    local ok_all, err = pcall(function()
      ---@diagnostic disable-next-line: duplicate-set-field
      vim.system = function(_, _, cb)
        on_exit = cb
        return { kill = function() end }
      end

      for _, name in ipairs({ "annotate", "diff" }) do
        local command = commands[name]
        local asked_win, other_win, other_buf
        local function ask_and_leave()
          alone()
          vim.cmd("split")
          asked_win = api.nvim_get_current_win()
          api.nvim_win_set_buf(asked_win, buffer({ "asked" }))
          infos = {}
          command.run()
          vim.cmd("split")
          other_win, other_buf = api.nvim_get_current_win(), buffer({ "a", "b", "c" })
          api.nvim_win_set_buf(other_win, other_buf)
          api.nvim_win_set_cursor(other_win, { 2, 0 })
        end
        local function undisturbed(what)
          eq(api.nvim_get_current_win(), other_win, what .. ": the focus stays")
          eq(
            api.nvim_win_get_buf(other_win),
            other_buf,
            what .. ": the visited window keeps its buffer"
          )
          eq(api.nvim_win_get_cursor(other_win)[1], 2, what .. ": and its cursor")
        end
        local function named_hidden(what)
          local nr = tonumber(infos[1]:match(":buffer (%d+)"))
          ok(nr ~= nil, what .. ": the user is told the buffer")
          ok(text(nr):find(command.text, 1, true) ~= nil, what .. ": which holds the result")
          eq(#vim.fn.win_findbuf(nr), 0, what .. ": and is in no window")
        end

        -- twice: `annotate` makes its preview buffer the first time and uses it again
        for round = 1, 2 do
          local what = ("%s, round %d"):format(name, round)
          ask_and_leave()
          command.answer()
          ok(
            text(api.nvim_win_get_buf(asked_win)):find(command.text, 1, true) ~= nil,
            what .. ": the result is where it was asked for"
          )
          undisturbed(what)
        end

        for _, preview in ipairs({ "there", "gone" }) do
          local function forget()
            for _, buf in ipairs(api.nvim_list_bufs()) do
              if
                preview == "gone" and api.nvim_buf_get_name(buf):find("annotate-preview", 1, true)
              then
                api.nvim_buf_delete(buf, { force = true })
              end
            end
          end
          ask_and_leave()
          forget()
          api.nvim_win_close(asked_win, true)
          command.answer()
          undisturbed(name .. ", window closed")
          named_hidden(name .. ", window closed")

          ask_and_leave()
          forget()
          local later = buffer({ "opened later" })
          api.nvim_win_set_buf(asked_win, later)
          command.answer()
          eq(api.nvim_win_get_buf(asked_win), later, name .. ": what the window shows by now stays")
          undisturbed(name .. ", other buffer")
          named_hidden(name .. ", other buffer")
        end

        -- the user who stayed gets it as before
        alone()
        local win = api.nvim_get_current_win()
        api.nvim_win_set_buf(win, buffer({ "asked" }))
        infos = {}
        command.run()
        command.answer()
        eq(api.nvim_get_current_win(), win, name .. ": stayed, same window")
        ok(text(0):find(command.text, 1, true) ~= nil, name .. ": stayed, the result is there")
        ok(infos[1]:find(":buffer", 1, true) == nil, name .. ": stayed, no buffer is named")
      end
    end)
    vim.system = real_system
    alone()
    api.nvim_win_set_buf(home, home_buf)
    for _, buf in ipairs(api.nvim_list_bufs()) do
      if buf ~= home_buf then
        pcall(api.nvim_buf_delete, buf, { force = true })
      end
    end
    vim.fn.delete(root, "rf")
    if not ok_all then
      error(err, 0)
    end
  end)
end
