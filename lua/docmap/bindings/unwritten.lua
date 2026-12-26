---@module 'docmap.bindings.unwritten'
--- A map that was not written because Neovim was quit while its run was on its way.
---
--- A run with lua-language-server writes long after the command returned. A message at exit does not help: it
--- goes to the alternate screen and leaves the terminal with it. So the exit leaves one small file per project
--- root under `stdpath('state')`, and the next `:DocMap` in that project says it, once.
---
--- Nothing here raises or reports a failure of its own: a note that cannot be written is left out.

local autocmd = require("lib.nvim.bindings.autocmd")
local i18n = require("docmap.core.i18n")

local M = {}

---Runs on their way, counted per normalised root.
---@type table<string, integer>
local open = {}

---@return string
function M.dir()
  return vim.fn.stdpath("state") .. "/docmap.nvim/unwritten"
end

---@param root string
---@return string
local function key_of(root)
  return require("docmap.config").normalise_root(root)
end

---The note of one project.
---@param root string
---@return string
function M.path(root)
  return M.dir() .. "/" .. vim.fn.sha256(key_of(root)):sub(1, 24)
end

---Write a note for every root with a run still open. What `VimLeavePre` does.
function M.leave()
  for root, runs in pairs(open) do
    if runs > 0 then
      pcall(function()
        vim.fn.mkdir(M.dir(), "p")
        vim.fn.writefile({ root }, M.path(root))
      end)
    end
  end
end

---A run that will write the map of `root` starts.
---@param root string
---@return fun() ended Call it once, when that run is over.
function M.begin(root)
  local key = key_of(root)
  open[key] = (open[key] or 0) + 1
  -- the group is cleared, so there is one hook however many runs there were
  autocmd.create("VimLeavePre", M.leave, {
    group = vim.api.nvim_create_augroup("docmap.unwritten", { clear = true }),
    desc = "docmap: note the maps this exit leaves unwritten",
  })
  local done = false
  return function()
    if not done then
      done = true
      open[key] = open[key] - 1
    end
  end
end

---The map of `root` is written: there is nothing left to say about it.
---@param root string
function M.clear(root)
  pcall(os.remove, M.path(root))
end

---Say that an earlier exit left the map of this project unwritten, once. The note is removed first, so one that
---cannot be removed is not repeated on every command.
---@param ctx Docmap.Bindings.Ctx
function M.report(ctx)
  local ok, removed = pcall(os.remove, M.path(ctx.cfg.root))
  if ok and removed then
    local where = ctx.cfg.title or vim.fn.fnamemodify(ctx.cfg.root, ":t")
    ctx.notify.warn(i18n.t("editor.generate.not-written", { where = where }))
  end
end

return M
