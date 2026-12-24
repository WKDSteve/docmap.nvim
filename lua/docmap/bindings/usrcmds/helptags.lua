---@module 'docmap.bindings.usrcmds.helptags'
--- `:DocMap helptags` — regenerate this plugin's own `doc/tags`.
---
--- Mostly a convenience for working *on* the plugin: every plugin manager runs
--- `:helptags` on install and update, so a user who installed normally never
--- needs this. A local checkout on `runtimepath` — the way the plugin is
--- developed — has no such step, and `:help docmap.nvim` then fails with
--- a "Sorry, no help for" that looks like the docs are missing rather than
--- unindexed.
---
--- Finds the directory through `nvim_get_runtime_file` rather than by walking
--- up from this file: the answer wanted is "where is the `doc/` Neovim will
--- actually search", which is a runtimepath question, and a path derived from
--- `debug.getinfo` would be right about the checkout and wrong about the
--- installation whenever the two differ.
---
--- `doc/tags` is in `.gitignore` — it is a generated index over committed
--- `.txt` sources, and committing it would put a file in the tree that every
--- clone regenerates differently.

local i18n = require("docmap.core.i18n")

local M = {}

---Write the tags of `dir` from inside it. `:helptags` expands its argument itself, a `$NAME` or `[1]` in the name of a
---folder too, and no escape keeps it from that: from inside there is no name to give.
---@param dir string
---@return boolean ok
---@return string|nil err
local function write_tags(dir)
  local cwd, cwd_err = vim.uv.cwd()
  if not cwd then
    return false, cwd_err
  end
  local entered, enter_err = vim.uv.chdir(dir)
  if not entered then
    return false, enter_err
  end
  local ok, err = pcall(vim.cmd.helptags, ".")
  local back, back_err = vim.uv.chdir(cwd)
  if not back then
    return false, back_err
  end
  return ok, not ok and tostring(err) or nil
end

---@param ctx Docmap.Bindings.Ctx
function M.run(ctx)
  local found = vim.api.nvim_get_runtime_file("doc/docmap.txt", false)
  if #found == 0 then
    ctx.notify.warn(i18n.t("editor.helptags.not-found"), {
      i18n.t("editor.helptags.not-found-detail"),
    })
    return
  end

  local doc_dir = vim.fs.dirname(found[1])
  local ok, err = write_tags(doc_dir)
  if not ok then
    ctx.notify.warn(
      i18n.t("editor.helptags.write-failed", { dir = doc_dir, error = tostring(err) })
    )
    return
  end

  ctx.notify.info(i18n.t("editor.helptags.wrote", { dir = doc_dir }))
end

return M
