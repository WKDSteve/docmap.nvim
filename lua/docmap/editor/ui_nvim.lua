---@module 'docmap.editor.ui_nvim'
--- Whether the ui.nvim that `:DocBrowse` and the fallback list of `:DocMap pick` draw with can be used.
---
--- ui.nvim is needed by those two only, so nothing requires it at the top of a file: each asks here when it is about
--- to draw, and says what is missing instead of raising "module 'ui.contextmenu' not found".

local i18n = require("docmap.core.i18n")
local soft_require = require("docmap.core.soft_require")

local M = {}

---What the map browser draws with.
---@type string[]
M.BROWSER = { "ui.kit", "ui.kit.history", "ui.contextmenu" }

---Why `modules` cannot be used, as a sentence to show; nil when all of them load.
---@param modules string[]
---@return string?
function M.problem(modules)
  for _, name in ipairs(modules) do
    local _, state, err = soft_require.probe_detail(name)
    if state == "missing" then
      -- Not installed and too old look the same from here: the module is not there.
      return i18n.t("editor.ui-nvim.missing", { module = name })
    elseif state == "error" then
      return i18n.t("editor.ui-nvim.broken", { module = name, error = err })
    end
  end
  return nil
end

return M
