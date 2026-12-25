-- TESTS/pick_late_window_spec.lua — the list of `:DocMap pick` stays open while another window is entered. The entry
-- opens in the window the list was asked in; what the user went on to is not replaced.

return function(H)
  H.with_restore(nil, function()
    local eq, ok = H.eq, H.ok
    local api = vim.api
    local root = H.tmpfile("_pick_late")
    vim.fn.mkdir(root .. "/lua", "p")
    vim.fn.writefile({ "local M = {}", "function M.go() end", "return M" }, root .. "/lua/a.lua")

    local said = {}
    local function say(msg)
      said[#said + 1] = msg
    end
    local ctx = {
      cfg = { root = root, title = "demo" },
      handle = {
        ir = function()
          return {
            order = { "a" },
            nodes = {
              a = {
                module = "a",
                source = "lua/a.lua",
                functions = { { name = "M.go", line = 2 } },
              },
            },
          }
        end,
      },
      notify = { info = say, warn = say, error = say },
    }

    local answer
    local names = { "pickers.engines", "pickers.engines.telescope", "ui.kit" }
    local before = {}
    for _, name in ipairs(names) do
      before[name] = package.loaded[name]
    end
    local lists = {
      ["an engine"] = function()
        package.loaded["pickers.engines.telescope"] = {
          available = function()
            return true
          end,
        }
        package.loaded["pickers.engines"] = {
          load = function()
            return {
              pick_item = function(o)
                answer = function()
                  o.on_select(o.items[2])
                end
              end,
            }
          end,
        }
      end,
      ["the kit"] = function()
        package.loaded["pickers.engines"] = {}
        package.loaded["ui.kit"] = {
          select = function(o)
            answer = function()
              o.on_select(o.items[2])
            end
          end,
        }
      end,
    }

    vim.o.hidden = true
    local first = api.nvim_get_current_win()
    local function back_to_one()
      api.nvim_set_current_win(first)
      vim.cmd("silent! only!")
    end
    local a, b
    local function detour(interlude)
      back_to_one()
      vim.cmd.enew()
      b = { win = api.nvim_get_current_win(), buf = api.nvim_get_current_buf() }
      vim.cmd.new()
      a = { win = api.nvim_get_current_win(), buf = api.nvim_get_current_buf() }
      said, answer = {}, nil
      require("docmap.editor.pick").run(ctx)
      api.nvim_set_current_win(b.win)
      if interlude then
        interlude()
      end
      assert(answer, "no list was opened")()
    end

    local done, err = pcall(function()
      for name, stub in pairs(lists) do
        stub()
        detour()
        local shown = api.nvim_buf_get_name(api.nvim_win_get_buf(a.win))
        ok(shown:find("a%.lua$") ~= nil, name .. ": opens in the window it was asked in: " .. shown)
        eq(api.nvim_win_get_buf(b.win), b.buf, name .. ": the other window keeps its buffer")
        eq(api.nvim_get_current_win(), a.win, name .. ": the focus is on the entry")
        eq(api.nvim_win_get_cursor(a.win)[1], 2, name .. ": on its line")

        for how, interlude in pairs({
          closed = function()
            api.nvim_win_close(a.win, true)
          end,
          ["another buffer"] = function()
            api.nvim_win_set_buf(a.win, api.nvim_create_buf(true, false))
          end,
        }) do
          local what = name .. ", window: " .. how
          detour(interlude)
          eq(api.nvim_win_get_buf(b.win), b.buf, what .. ": the other window keeps its buffer")
          eq(api.nvim_get_current_win(), b.win, what .. ": the focus stays")
          ok(
            (said[1] or ""):find("a#M.go", 1, true) ~= nil,
            what .. ": said: " .. vim.inspect(said)
          )
        end
      end
    end)
    for _, name in ipairs(names) do
      package.loaded[name] = before[name]
    end
    back_to_one()
    vim.fn.delete(root, "rf")
    assert(done, err)
  end)
end
