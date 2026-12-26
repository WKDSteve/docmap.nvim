---@module 'docmap.bindings.usrcmds.open'
--- `:DocMap open` — open the generated page in the system browser.
---
--- Also the home of the opener itself, which `graph` needs: the page's whole
--- navigable state lives in its URL fragment, so "open the deps graph for
--- module X" is this action with a hash appended rather than a second
--- rendering path. Keeping both here means the fragment-vs-filesystem-path
--- rule below is stated once.

local i18n = require("docmap.core.i18n")

local M = {}

---Hand the generated page to the system's opener: the one place that decides under which address. `:DocMap open`,
---`here`, `at`, `graph` and `gO` in `:DocBrowse` all come through here.
---@param root string  the project the page belongs to
---@param target string  absolute path of its `index.html`; the caller has checked that it exists
---@param hash string? Fragment including the leading "#", or nil for the default view.
function M.show(root, target, hash)
  -- Prefer the server when one is running: same page, but over an origin
  -- where `fetch` is allowed, which is the only way the History tab can
  -- ask anything. Without a server this stays exactly what it always was.
  -- Only the server of this very project: one started for another tree serves that tree's map.
  local info = require("docmap.editor.serve").info()
  if info and vim.fs.normalize(info.root) == vim.fs.normalize(root) then
    require("lib.nvim.cross.open_default")(info.url .. (hash or ""))
    return
  end

  -- A fragment is only meaningful on a URL. Appended to a bare filesystem
  -- path it becomes part of the filename, and every opener this dispatches
  -- to (`explorer.exe`, `open`, `xdg-open`) then looks for a file called
  -- `index.html#tab=…` and fails silently. The plain no-fragment path stays
  -- a filesystem path, which is what it has always been.
  require("lib.nvim.cross.open_default")(
    hash and (require("lib.nvim.uri").from_fname(target) .. hash) or target
  )
end

---Build the opener for `ctx`.
---
---A closure rather than a function taking the whole context, because it is
---built once in `usrcmds/init.lua` and then handed *to* the context — every
---action that opens the page uses the same one.
---@param cfg Docmap.Opts
---@param notify table
---@param command_name string
---@param generate? fun(then_open: fun()): boolean?  makes the map; given, a missing map is offered to be made
---(and then opened). True when it took `then_open` over and calls it itself once the map is written, which may be
---after it returned.
---@return fun(hash: string?): boolean
function M.opener(cfg, notify, command_name, generate)
  ---@param hash string? Fragment including the leading "#", or nil for the default view.
  ---@param made? boolean  the map was made for this call: do not offer it again
  ---@return boolean opened
  local function open(hash, made)
    local target = cfg.root .. "/" .. (cfg.out_dir or "docs/map") .. "/index.html"
    -- Through `safe_fs`: a page that is a link leading out of the project is not opened (it counts as missing).
    if not require("docmap.core.safe_fs").is_file(cfg.root, target) then
      if generate and not made then
        require("docmap.ask").yesno(
          i18n.t("editor.ask.no-map", { command = command_name }),
          i18n.t("editor.ask.generate-open"),
          function(accepted)
            if accepted then
              local function then_open()
                open(hash, true)
              end
              if not generate(then_open) then
                then_open()
              end
            end
          end
        )
        return false
      end
      notify.warn(i18n.t("editor.open.no-map", { command = command_name }))
      return false
    end

    M.show(cfg.root, target, hash)
    return true
  end
  return function(hash)
    return open(hash)
  end
end

---@param ctx Docmap.Bindings.Ctx
function M.run(ctx)
  ctx.open_map()
end

return M
