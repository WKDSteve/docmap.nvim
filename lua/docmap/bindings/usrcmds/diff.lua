---@module 'docmap.bindings.usrcmds.diff'
--- `:DocMap diff [ref]` — what changed about the tree's *shape* since `ref`.
---
--- The committed artifact is in every commit, so any revision can be compared
--- without generating anything. `git show <ref>:<artifact>` is the whole
--- retrieval; the comparison itself is `docmap.core.diff`, which is pure
--- and therefore also usable from a CI job with no editor involved.
---
--- The `git show` runs off the editor thread (`git_async`): the command
--- returns at once and answers when git does. A newer `:DocMap diff` takes the
--- slot, and the late answer of the older one is dropped.

local i18n = require("docmap.core.i18n")
local git_async = require("docmap.bindings.usrcmds.git_async")
local git_read = require("docmap.core.git_read")

local M = {}

---The answer of `run`'s `git show`, on the main loop.
---@param ctx Docmap.Bindings.Ctx
---@param ref string
---@param rel string
---@param asked { win: integer, buf: integer } Where the command was typed.
---@param proc Docmap.GitAsync.Result
local function answer(ctx, ref, rel, asked, proc)
  if proc.code ~= 0 then
    ctx.notify.warn(
      i18n.t(
        "editor.diff.cannot-read",
        { file = rel, ref = ref, error = vim.trim(proc.stderr or "") }
      )
    )
    return
  end

  -- `luanil` for the same reason `browse.source` needs it: the artifact writes
  -- a literal `null` for absent optional fields, and `vim.NIL` is truthy —
  -- without it every one of them reads as present.
  local ok_decode, doc = pcall(vim.json.decode, proc.stdout, {
    luanil = { object = true, array = true },
  })
  if not ok_decode or type(doc) ~= "table" or type(doc.nodes) ~= "table" then
    ctx.notify.warn(i18n.t("editor.diff.not-an-artifact", { ref = ref }))
    return
  end

  local before = require("docmap.editor.browse.source").rehydrate(doc)
  local diff_mod = require("docmap.core.diff")
  local result = diff_mod.compare(before, ctx.handle.ir())
  local lines = diff_mod.render(result, before, ctx.handle.ir(), ref)
  vim.list_extend(
    lines,
    diff_mod.render_surface(diff_mod.surface(before, ctx.handle.ir()), before, ctx.handle.ir())
  )

  -- The user may have gone on while git ran: the report goes to the window that was asked in, without taking the
  -- focus there, and stays hidden when that one is closed or shows another buffer.
  local buf
  if vim.api.nvim_win_is_valid(asked.win) and vim.api.nvim_win_get_buf(asked.win) == asked.buf then
    vim.api.nvim_win_call(asked.win, function()
      vim.cmd("enew")
      buf = vim.api.nvim_get_current_buf()
    end)
  else
    buf = vim.api.nvim_create_buf(true, false)
    ctx.notify.info(i18n.t("editor.report-hidden", { buffer = ("%d"):format(buf) }))
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = "markdown"
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false

  if diff_mod.is_empty(result) then
    ctx.notify.info(i18n.t("editor.diff.unchanged", { ref = ref }))
  else
    ctx.notify.info(i18n.join({
      { "editor.diff.summary.modules", #result.nodes_added + #result.nodes_removed },
      { "editor.diff.summary.functions", #result.functions_added + #result.functions_removed },
      { "editor.diff.summary.deps", #result.deps_added + #result.deps_removed },
      { "editor.diff.summary.since", { ref = ref } },
    }))
  end
end

---@param ctx Docmap.Bindings.Ctx
---@param arg string Everything after "diff" — a revision, or "" for HEAD.
function M.run(ctx, arg)
  local ref = vim.trim(arg or "")
  if ref == "" then
    ref = "HEAD"
  end
  if not require("docmap.core.history").is_revision(ref) then
    ctx.notify.warn(i18n.t("editor.not-a-revision", { ref = ref }))
    return
  end
  local rel = (ctx.cfg.out_dir or "docs/map") .. "/module_map.json"

  local asked = { win = vim.api.nvim_get_current_win(), buf = vim.api.nvim_get_current_buf() }
  local token = git_async.take("diff")
  local spec = require("docmap.core.history").map_spec(ref, ctx.cfg.out_dir)
  git_async.run(git_read.cmd({ "show", spec }, ctx.cfg.root), ctx.cfg.root, function(proc)
    if not git_async.current("diff", token) then
      return
    end
    git_async.release("diff", token)
    answer(ctx, ref, rel, asked, proc)
  end)
end

return M
