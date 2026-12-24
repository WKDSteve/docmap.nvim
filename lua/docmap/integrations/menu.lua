---@module 'docmap.integrations.menu'
---@brief Context-menu entries (soft, opt-in integration).
---@description
--- docmap.nvim "owns" the `:DocBrowse` list buffer it creates, so
--- this ships both the item builder (this file) and the mouse trigger
--- (wired in `docmap.editor.browse`'s `bind(st)`, via
--- `ui.contextmenu.bind_buffer`). Entries mirror `st.keys` — the
--- browse session's resolved key table, already reflecting any
--- `opts.keys` overrides/disables — one-to-one, so right-click never
--- offers anything the keyboard doesn't already provide.
---
--- Only list-buffer entries are included (`where == "detail"` keys are
--- excluded, since the trigger lives on the list buffer, not the detail
--- pane), and only the ones applicable to the browser's *current* mode
--- (deps/calls/trail/history/endpoints/…), same as the `?` cheatsheet
--- shows. Self-gating via `opts.menu` (default true, mirrors
--- `opts.which_key`'s opt-out shape).

local i18n = require("docmap.core.i18n")
local soft_require = require("docmap.core.soft_require")

local M = {}

---@internal
--- `ui.contextmenu`, asked for when entries are built: a host may load this file without ui.nvim. The browser says
--- what is missing (`browse.open`); a menu has nothing to add for a browser that cannot be open.
---@return table?
local function load_contextmenu()
  return soft_require.probe("ui.contextmenu")
end

---@internal
--- Mirrors `docmap.editor.browse`'s private `applies_in` — duplicated
--- rather than exported, since it's an internal implementation detail of
--- the browse state machine, not part of its public surface.
---@param spec table
---@param mode string
---@return boolean
local function applies_in(spec, mode)
  if not spec.only then
    return true
  end
  if type(spec.only) == "string" then
    return spec.only == mode
  end
  return vim.tbl_contains(spec.only, mode)
end

--- Build the DocBrowse context-menu entries for a browse session.
--- Returns an empty list when `st` is missing/malformed or ui.nvim is not there,
--- so a trigger can call this unconditionally.
---@param st table browse session state, as bound in `browse/init.lua`'s `bind(st)` (`st.keys`, `st.mode`)
---@param on_row? boolean false: no row is meant, so what acts on the entry under the cursor is left out
---@return Ui.ContextMenu.Item[]
function M.items(st, on_row)
  if type(st) ~= "table" or type(st.keys) ~= "table" then
    return {}
  end
  local contextmenu = load_contextmenu()
  if not contextmenu then
    return {}
  end

  local out = {}
  for _, spec in ipairs(st.keys) do
    if
      spec.run
      and not spec.disabled
      and spec.where ~= "detail"
      and applies_in(spec, st.mode)
      and not (spec.row and on_row == false)
    then
      local label = (i18n.t(spec.desc_key):gsub("^%l", string.upper))
      local rtxt = spec.keys and spec.keys[1]
      local e = contextmenu.entry(true, "  " .. label, function()
        spec.run(st)
      end, rtxt)
      if e then
        out[#out + 1] = e
      end
    end
  end
  return out
end

---@internal
--- Put the cursor on the row under the mouse pointer. A mapped `<RightMouse>` replaces Neovim's own handling of the
--- click, and a lib.nvim older than the one whose `bind_buffer` does it leaves the cursor where it was: the menu would
--- pin, open or send another entry than the one clicked.
---@return "row"|"below"|nil # "below": under the last row; nil: not on the text area of the current window
local function cursor_to_click()
  local pos = vim.fn.getmousepos()
  local win = vim.api.nvim_get_current_win()
  if pos.winid ~= win or pos.line < 1 then
    return nil
  end
  -- Below the last row `line` is still the last one; only the screen row tells. The rows are counted from the top of
  -- the text, which the cursor's row gives: it is on screen however the window is scrolled.
  local view = vim.fn.winsaveview()
  local cursor_row = vim.fn.screenpos(win, view.lnum, view.col + 1).row
  local height = vim.api.nvim_win_text_height(win, {
    start_row = view.topline - 1,
    start_vcol = view.skipcol,
  }).all
  if pos.screenrow > cursor_row - vim.fn.winline() + height then
    return "below"
  end
  vim.api.nvim_win_set_cursor(win, { pos.line, math.max(0, pos.column - 1) })
  return "row"
end

--- The entries for a right click on the list (`contextmenu.bind_buffer`): for the row under the pointer, below the
--- last row only what is about the whole browser, elsewhere none.
---@param st table
---@return Ui.ContextMenu.Item[]
function M.at_click(st)
  local where = cursor_to_click()
  return where and M.items(st, where == "row") or {}
end

--- Convenience: the entries wrapped as a single nested submenu entry, for
--- hosts that prefer a "DocBrowse ▸" fly-out. Returns nil when there is
--- nothing to show, or no ui.nvim to show it with.
---@param label? string
---@param st table
---@return Ui.ContextMenu.Item|nil
function M.submenu(label, st)
  local contextmenu = load_contextmenu()
  return contextmenu and contextmenu.submenu(label or "  DocBrowse", M.items(st)) or nil
end

return M
