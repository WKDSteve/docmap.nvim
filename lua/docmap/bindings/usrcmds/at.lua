---@module 'docmap.bindings.usrcmds.at'
--- `:DocMap at <node>[#<function>] [--print]` — open the map at a key.
---
--- The counterpart of `here` for a caller that already holds the key instead of a position: the task apps link to
--- `<node>#<function>` (the keys the page itself uses), and this is the command that opens one. The key is resolved
--- by `find.by_key`, the page is opened with the fragment `find.fragment` builds, as `here` does. A key that does
--- not resolve opens nothing and says which half is stale.
---
--- `--print` writes `<node id>`, `<function key or ->`, `<fragment>` (tab separated) instead of opening.

local i18n = require("docmap.core.i18n")

local M = {}

---Where `--print` writes; replaced by a spec.
---@param text string
function M.out(text)
  io.stdout:write(text)
end

---@param ctx Docmap.Bindings.Ctx
---@param arg string `<node>[#<function>] [--print]`.
function M.run(ctx, arg)
  local print_only = false
  local spec = vim.trim((arg:gsub("%-%-print", function()
    print_only = true
    return ""
  end)))
  if spec == "" then
    ctx.notify.warn(i18n.t("editor.at.usage"))
    return
  end

  local find = require("docmap.core.find")
  local hit, missing = find.by_key(ctx.handle.ir(), spec, ctx.cfg.lua_root or "lua")
  if not hit then
    ctx.notify.warn(i18n.t("editor.at.no-" .. missing, { key = spec }))
    return
  end

  local fragment = find.fragment(hit)
  if print_only then
    M.out(table.concat({ hit.id, hit.key or "-", fragment }, "\t") .. "\n")
    return
  end
  ctx.open_map(fragment)
end

return M
