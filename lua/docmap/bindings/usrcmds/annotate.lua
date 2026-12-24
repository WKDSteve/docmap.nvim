---@module 'docmap.bindings.usrcmds.annotate'
--- `:DocMap annotate [--write|--sidecar] [--dry-run]` — scaffold a
--- `---@module` header (and a `---@class`/`---@field` block, when the file
--- returns a table) for every file `missing-module-tag` already flags.
---
--- No flag (or `--dry-run`) previews everything in a scratch buffer and
--- writes nothing — the safe default for a command that edits source files.
--- `--write` splices the header into each file in place; `--sidecar` writes
--- it to `<path>.annot.lua` next to the original instead, for review before
--- merging it in by hand.

local i18n = require("docmap.core.i18n")
local list = require("lib.nvim.ui.list")
local progress = require("docmap.bindings.progress")

local M = {}

--- Files planned/annotated per event-loop tick once the candidate set is
--- larger than this. `annotate.plan` reads and parses each file and
--- `annotate.apply` writes it, so a repo with dozens of files missing
--- `---@module` is a multi-second freeze done in one loop. A smaller set is
--- handled synchronously, exactly as before, with no indicator.
local CHUNK = 10

---@param arg string
---@return "inline"|"sidecar"|nil write_mode `nil` means dry-run.
---@return string? err
local function parse_flags(arg)
  local write_mode, force_dry_run
  for token in vim.gsplit(vim.trim(arg or ""), "%s+") do
    if token == "--write" then
      write_mode = "inline"
    elseif token == "--sidecar" then
      write_mode = "sidecar"
    elseif token == "--dry-run" then
      force_dry_run = true
    elseif token ~= "" then
      return nil, i18n.t("editor.annotate.unknown-flag", { flag = token })
    end
  end
  if force_dry_run then
    write_mode = nil
  end
  return write_mode
end

---Show every plan in a scratch buffer, none of it written anywhere.
---@param plans table[]
---@param asked { win: integer, buf: integer } Where the command was typed.
---@return integer|nil hidden The buffer, when that window is closed or shows another one by now.
local function preview(plans, asked)
  local annotate = require("docmap.core.annotate")
  local lines = {}
  for _, p in ipairs(plans) do
    if #lines > 0 then
      lines[#lines + 1] = ""
    end
    vim.list_extend(lines, annotate.preview_lines(p))
  end

  local safe_api = require("lib.nvim.safe_api")
  local name = "docmap-annotate-preview.lua"
  local existing
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if safe_api.is_valid_buffer(b) and vim.fs.basename(vim.api.nvim_buf_get_name(b)) == name then
      existing = b
      break
    end
  end

  local there = vim.api.nvim_win_is_valid(asked.win)
    and vim.api.nvim_win_get_buf(asked.win) == asked.buf

  -- Reuse in place rather than force-delete + enew: the previous buffer may
  -- still be visible in another window (e.g. the user split it to compare
  -- runs), and force-deleting a visible buffer swaps that window to an
  -- auto-created empty scratch buffer instead. Asking the same query twice
  -- should just refresh the content the reader is already looking at.
  if existing then
    vim.bo[existing].modifiable = true
    vim.api.nvim_buf_set_lines(existing, 0, -1, false, lines)
    if there then
      vim.api.nvim_win_set_buf(asked.win, existing)
    end
    return not there and existing or nil
  end

  -- A wide plan takes several ticks, and the user may be in another window by now: the focus stays there.
  local buf
  if there then
    vim.api.nvim_win_call(asked.win, function()
      vim.cmd("enew")
      buf = vim.api.nvim_get_current_buf()
    end)
  else
    buf = vim.api.nvim_create_buf(true, false)
  end
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].filetype = "lua"
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  pcall(vim.api.nvim_buf_set_name, buf, name)
  return not there and buf or nil
end

---@param ctx Docmap.Bindings.Ctx
---@param arg string Everything after "annotate".
function M.run(ctx, arg)
  local write_mode, err = parse_flags(arg)
  if err then
    ctx.notify.warn(err)
    return
  end

  local annotate = require("docmap.core.annotate")
  local ir = ctx.handle.ir()
  local candidates = annotate.candidates(ir)
  if #candidates == 0 then
    ctx.notify.info(i18n.t("editor.annotate.nothing-to-do"))
    return
  end

  local asked = { win = vim.api.nvim_get_current_win(), buf = vim.api.nvim_get_current_buf() }
  local root = ctx.cfg.root
  local lua_root = ctx.cfg.lua_root or "lua"

  -- One indicator for both phases (plan, then apply). Countable, so it also
  -- renders a bar under the "statusline" style. nil when lib.nvim is absent.
  local wide = #candidates > CHUNK
  local handle = wide and progress.create(ctx, i18n.t("editor.progress.planning"), #candidates)
    or nil

  ---Report the outcome and finish the indicator. Shared by every exit.
  ---@param written string[]
  ---@param failed string[]
  local function report(written, failed)
    for _, msg in ipairs(failed) do
      ctx.notify.warn(msg)
    end
    if #written > 0 then
      list.qf(
        vim.tbl_map(function(path)
          return {
            filename = root .. "/" .. path,
            lnum = 1,
            text = i18n.t("editor.qf.annotate-line"),
          }
        end, written),
        "docmap annotate"
      )
    end
    if handle then
      handle:finish(i18n.t("editor.progress.annotated", { count = #written }))
    end
    -- One sentence per outcome, not a sentence with two optional clauses: a translation has to be able to
    -- move "failed" to wherever its grammar wants it.
    local variant = (write_mode == "sidecar" and "sidecar" or "in-place")
      .. (#failed > 0 and "-failed" or "")
    ctx.notify.info(
      i18n.t("editor.annotate.done." .. variant, { count = #written, failed = #failed })
    )
  end

  ---Apply `plans` — chunked when `wide`, otherwise one pass.
  ---@param plans table[]
  local function apply_all(plans)
    local written, failed = {}, {}
    local function apply_one(p)
      local ok, werr = annotate.apply(p, root, write_mode)
      if ok then
        written[#written + 1] = p.path
      else
        failed[#failed + 1] = ("%s: %s"):format(p.path, werr)
      end
    end

    if not wide then
      for _, p in ipairs(plans) do
        apply_one(p)
      end
      report(written, failed)
      return
    end

    local i = 0
    local function step()
      local last = math.min(i + CHUNK, #plans)
      for j = i + 1, last do
        apply_one(plans[j])
      end
      i = last
      if handle then
        handle:update({ text = "writing annotations…", current = i, total = #plans })
      end
      if i < #plans then
        vim.schedule(step)
        return
      end
      report(written, failed)
    end
    step()
  end

  ---Build every plan — chunked when `wide` — then branch into preview or apply.
  local plans = {}
  local function planned()
    table.sort(plans, function(a, b)
      return a.path < b.path
    end)

    if write_mode == nil then
      if handle then
        handle:finish(i18n.t("editor.progress.missing-module", { count = #plans }))
      end
      local hidden = preview(plans, asked)
      if hidden then
        ctx.notify.info(i18n.t("editor.report-hidden", { buffer = ("%d"):format(hidden) }))
      end
      ctx.notify.info(i18n.t("editor.annotate.preview", { count = #plans }))
      return
    end

    apply_all(plans)
  end

  if not wide then
    for _, node in ipairs(candidates) do
      local plan = annotate.plan(node, root, lua_root)
      if plan then
        plans[#plans + 1] = plan
      end
    end
    planned()
    return
  end

  local i = 0
  local function step()
    local last = math.min(i + CHUNK, #candidates)
    for j = i + 1, last do
      local plan = annotate.plan(candidates[j], root, lua_root)
      if plan then
        plans[#plans + 1] = plan
      end
    end
    i = last
    if handle then
      handle:update({ text = "planning annotations…", current = i, total = #candidates })
    end
    if i < #candidates then
      vim.schedule(step)
      return
    end
    planned()
  end
  step()
end

return M
