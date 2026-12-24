-- TESTS/i18n_browse_panel_spec.lua — the `?` panel of `:DocBrowse` and a filter that matches nothing speak the active
-- locale: the title of the float, the marks behind a key and the row that stands for an empty list.
-- The real browser is opened and its real keys pressed; TESTS/i18n_browse_spec.lua holds the texts `view` builds.

return function(H)
  local ok = H.ok
  local i18n = require("docmap.core.i18n")

  H.with_restore({ groups = { "docmap.trail_store" } }, function()
    local browse = require("docmap.editor.browse")

    ---@param filetype string
    ---@return integer? win
    local function pane(filetype)
      for _, win in ipairs(vim.api.nvim_list_wins()) do
        if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == filetype then
          return win
        end
      end
    end
    local function text(win)
      local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)
      return table.concat(lines, "\n")
    end
    local function press(keys)
      vim.api.nvim_feedkeys(vim.keycode(keys), "x", false)
    end

    ---@param locale string
    ---@return string title, string panel, string empty list
    local function read(locale)
      i18n.configure({ locale = locale })
      browse.open({ root = vim.fn.getcwd(), keys = { impact = false } })
      vim.api.nvim_set_current_win(assert(pane("docmap-browse-list")))
      press("?")
      local help = assert(pane("docmap-browse-help"), "no ? panel")
      local title = vim.api.nvim_win_get_config(help).title
      title = type(title) == "table" and title[1][1] or tostring(title)
      local panel = text(help)
      vim.api.nvim_buf_delete(vim.api.nvim_win_get_buf(help), { force = true })

      local kit = require("ui.kit")
      local input = kit.input
      kit.input = function(opts)
        opts.on_submit("no-such-row-anywhere")
      end
      vim.api.nvim_set_current_win(assert(pane("docmap-browse-list")))
      press("f")
      kit.input = input
      local list = text(assert(pane("docmap-browse-list")))
      browse.close()
      return title, panel, list
    end

    local read_ok, err = pcall(function()
      local title, panel, list = read("de")
      ok(title:find("Tasten in DocBrowse — structure", 1, true), "de: the title: " .. title)
      ok(panel:find("(abgeschaltet)", 1, true), "de: a disabled key is marked in German")
      ok(panel:find("(nicht in diesem Modus)", 1, true), "de: a key of another mode too")
      ok(
        panel:find("Kontextmenü mit den Zeilen oben", 1, true),
        "de: the right click is explained"
      )
      ok(
        list:find("(keine Zeile passt — ", 1, true),
        "de: a filter without a match says so: " .. list
      )

      title, panel, list = read("en")
      ok(title:find("DocBrowse keys — structure", 1, true), "en: the title: " .. title)
      ok(panel:find("(disabled)", 1, true), "en: a disabled key")
      ok(panel:find("(not in this mode)", 1, true), "en: a key of another mode")
      ok(list:find("(no row matches — ", 1, true), "en: a filter without a match: " .. list)
    end)
    i18n.configure({ locale = "en" })
    browse.close()
    ok(read_ok, "the panel is read in both languages: " .. tostring(err))
  end)
end
