-- TESTS/browse_menu_spec.lua — the right-click menu of `:DocBrowse` (`docmap.integrations.menu`)
--
-- The entries are built from the browser's own key table (`st.keys`), whose text is a catalog key (`desc_key`, read
-- when it is shown). The menu once read a `desc` only the copies of `keyspecs()` have, and every right click raised:
-- the real browser is opened here, not a state made up for the menu.

return function(H)
  local ok, eq = H.ok, H.eq
  local i18n = require("docmap.core.i18n")
  local menu = require("docmap.integrations.menu")

  H.with_restore({ groups = { "docmap.trail_store" } }, function()
    local contextmenu = require("ui.contextmenu")
    local bind_buffer = contextmenu.bind_buffer
    local build
    contextmenu.bind_buffer = function(_, items)
      build = items
    end
    local browse = require("docmap.editor.browse")
    local opened = browse.open({ root = vim.fn.getcwd(), keys = { up = false, search = "s" } })
    contextmenu.bind_buffer = bind_buffer
    -- the entries are for the row under the pointer: a click on the row of the cursor
    local getmousepos = vim.fn.getmousepos
    vim.fn.getmousepos = function()
      local at = vim.api.nvim_win_get_cursor(0)
      local row = vim.fn.screenpos(0, at[1], at[2] + 1).row
      return {
        winid = vim.api.nvim_get_current_win(),
        line = at[1],
        column = at[2] + 1,
        screenrow = row,
      }
    end
    local built, items = pcall(build or error)
    vim.fn.getmousepos = getmousepos
    browse.close()

    ok(opened, "browse menu: the browser opens")
    ok(built, "browse menu: a right click builds its entries — " .. tostring(items))
    local by_key = {}
    for _, item in ipairs(built and items or {}) do
      by_key[item.rtxt or ""] = item
    end
    ok(by_key["gd"] ~= nil, "browse menu: the source entry is there, with its key")
    eq(
      by_key["gd"] and vim.trim(by_key["gd"].name),
      (i18n.t("editor.browse.key.goto_source"):gsub("^%l", string.upper)),
      "browse menu: an entry reads what the ? panel says"
    )
    ok(by_key["s"] ~= nil, "browse menu: a rebound key is shown as it is bound")
    ok(by_key["-"] == nil, "browse menu: a disabled action has no entry")
    ok(by_key["gD"] == nil, "browse menu: an action of another mode has no entry")
    ok(by_key["K"] == nil, "browse menu: a key of the detail pane has no entry")
    eq(#menu.items({}), 0, "browse menu: no state, no entries")
  end)
end
