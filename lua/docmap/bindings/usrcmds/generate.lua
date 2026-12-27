---@module 'docmap.bindings.usrcmds.generate'
--- Bare `:DocMap` (regenerate), `:DocMap full` (regenerate with LuaLS
--- enrichment) and `:DocMap check` (verify without writing).
---
--- All three in one file because they are one operation with two switches:
--- rescan the tree, then either write the artifacts or only report. Splitting
--- them further would put `handle.rescan()` in three places and invite the
--- three to drift on how they tally findings.

local i18n = require("docmap.core.i18n")
local list = require("lib.nvim.ui.list")

local M = {}

---Warn about `opts.exclude` entries that excluded no path in the run just done.
---Here and not in `core/scan.lua`, which must not notify; a warning, not a
---`check` finding, because a folder may be missing for a while.
---@param ctx Docmap.Bindings.Ctx
local function report_unmatched_excludes(ctx)
  local unmatched = require("docmap.core.scan").unmatched_excludes()
  if #unmatched > 0 then
    ctx.notify.warn(
      i18n.t("editor.generate.exclude-unmatched", { entries = table.concat(unmatched, ", ") })
    )
  end
end

---Report `opts.debug` timings, if any were collected.
---
---The reporting half of `core/timing.lua`. It lives here because `core` must
---not notify — that rule is what keeps the pipeline runnable with no editor
---around it — so the pipeline collects durations and this decides a human sees
---them.
---
---A no-op without `opts.debug`: `timing.lines` returns an empty list, so
---there is no second condition to keep in sync with the flag.
---@param ctx Docmap.Bindings.Ctx
---@param ir Docmap.IR
local function report_timing(ctx, ir)
  local lines = require("docmap.core.timing").lines(ir.timing)
  if #lines == 0 then
    return
  end
  -- One notification rather than one per stage: a stack of six messages is
  -- something to dismiss, a block is something to read.
  ctx.notify.info(i18n.t("editor.generate.timing", { lines = table.concat(lines, "\n") }))
end

---Whether this scan goes on in the background. Only a LuaLS pass is worth it, and only where somebody is there
---to keep typing: without a UI, `+"DocMap full" +qa` would quit before anything is written.
---@param ctx Docmap.Bindings.Ctx
---@param luals boolean? Asked for on this call (`:DocMap full`); the handle's own `opts.luals` counts too.
---@return boolean
local function in_background(ctx, luals)
  local configured = (ctx.handle.cfg or ctx.cfg).luals
  return (luals or configured) and #vim.api.nvim_list_uis() > 0 or false
end

---What `run` does with a finished scan: write the artifacts and report.
---@param ctx Docmap.Bindings.Ctx
---@param luals boolean
---@param progress table?
---@param ir Docmap.IR
---@param findings Docmap.Finding[]
local function write(ctx, luals, progress, ir, findings)
  local docmap = require("docmap")
  -- The handle's rescans leave the design patterns out (they cost seconds on a large tree), but this writes the
  -- map: without them `:DocMap` dropped the layer a map made by the command line had.
  if ctx.cfg.patterns then
    require("docmap.core.patterns").resolve(ir, ctx.cfg)
  end
  local written, notice = docmap.write_artifacts(ir, findings, ctx.cfg)
  if notice then
    ctx.notify.warn(notice)
  end
  require("docmap.bindings.unwritten").clear(ctx.cfg.root)
  local tally = docmap.tally(findings)

  if progress then
    progress:finish(i18n.t("editor.progress.wrote", { count = #written }))
  end

  report_timing(ctx, ir)
  report_unmatched_excludes(ctx)

  -- Asynchronous (pandoc, via pdfport.nvim) and opt-in, so it is reported
  -- separately from the "wrote N artifacts" notification above rather than
  -- folded into it -- write_artifacts() stays a synchronous, dependency-free
  -- path even with opts.pdf set.
  if ctx.cfg.pdf then
    docmap.write_pdf_artifact(ir, findings, ctx.cfg, function(ok, path_or_err)
      if ok then
        ctx.notify.info(i18n.t("editor.generate.pdf-written", { path = path_or_err }))
      else
        ctx.notify.warn(i18n.t("editor.generate.pdf-failed", { error = path_or_err }))
      end
    end)
  end

  -- Naming the tree is not decoration. `:DocMap` resolves its root per
  -- invocation (see `usrcmds/init.lua`'s `buffer_root`), so "Wrote 3
  -- artifacts" without a subject is a report the reader cannot check — and
  -- back when the root was resolved once per session, that missing subject is
  -- precisely what let a `:DocMap` regenerate the *previous* repository twice
  -- and look like it had worked. The label is the repo directory name
  -- (`cfg.title`, derived from `root`), not the whole path: it is the word the
  -- user would use for the project.
  local where = ctx.cfg.title or vim.fn.fnamemodify(ctx.cfg.root, ":t")

  if luals then
    ctx.notify.info(i18n.t("editor.generate.wrote-luals", {
      where = where,
      artifacts = #written,
      modules = ("%d"):format(ir.meta.counts.module),
      edges = #(ir.edges or {}),
      errors = ("%d"):format(tally.error),
    }))
  else
    ctx.notify.info(i18n.t("editor.generate.wrote", {
      where = where,
      artifacts = #written,
      modules = ("%d"):format(ir.meta.counts.module),
      errors = ("%d"):format(tally.error),
    }))
  end
end

---Rescan and write. `opts.luals` is the `full` variant.
---
---With LuaLS in a running editor this returns before the map is written (`in_background`); what has to happen
---after the writing goes into `opts.on_done`, which is called in both cases and only when the writing worked.
---@param ctx Docmap.Bindings.Ctx
---@param opts { luals: boolean?, on_done: fun()? }?
---@raises string Re-raised from `ctx.handle.rescan` when the scan itself fails (e.g. `opts.root` gone missing under the handle); the progress indicator is closed first so a failed scan doesn't leave it stuck. A run in the background reports the failure instead.
function M.run(ctx, opts)
  local luals = opts and opts.luals or false
  local on_done = opts and opts.on_done
  local rescan_opts = luals and { luals = true } or nil

  -- Indeterminate rather than counted: `rescan` hands back a finished IR, so
  -- there is no per-module tick to report without threading a callback through
  -- the whole pipeline — and that pipeline must not know about the UI. What the
  -- user actually needs here is "still working", which is the `full` variant's
  -- problem: `lua-language-server --doc` over a whole tree is tens of seconds.
  -- It is visible because nothing here holds the main loop for that long
  -- (see bindings/progress.lua).
  local background = in_background(ctx, luals)
  local text = i18n.t("editor.progress.scanning")
  if background then
    -- quitting before "wrote" loses the run, so the start says it
    text = i18n.t("editor.progress.scanning-luals-write")
  elseif luals then
    text = i18n.t("editor.progress.scanning-luals")
  end
  local progress = require("docmap.bindings.progress").create(ctx, text)

  local function failed()
    if progress then
      progress:finish(i18n.t("editor.progress.scan-failed"))
    end
  end

  if background then
    local ended = require("docmap.bindings.unwritten").begin(ctx.cfg.root)
    local started, start_err = pcall(
      ctx.handle.rescan_async,
      rescan_opts,
      function(ir, findings, err)
        ended()
        local ok, failure = false, err
        if not err then
          ok, failure = pcall(write, ctx, luals, progress, ir, findings)
        end
        if not ok then
          failed()
          ctx.notify.error(tostring(failure))
        elseif on_done then
          on_done()
        end
      end
    )
    if not started then
      ended()
      failed()
      error(start_err, 0)
    end
    return
  end

  local ok_rescan, ir, findings = pcall(ctx.handle.rescan, rescan_opts)
  if not ok_rescan then
    -- Close the indicator before re-raising, or a failed scan leaves it stuck
    -- in the statusline for the rest of the session.
    failed()
    error(ir, 0)
  end

  write(ctx, luals, progress, ir, findings)
  if on_done then
    on_done()
  end
end

---What `check` does with a finished scan.
---@param ctx Docmap.Bindings.Ctx
---@param findings Docmap.Finding[]
---@param later boolean The command returned long ago: the quickfix window must not take the cursor.
local function report_check(ctx, findings, later)
  local docmap = require("docmap")
  report_unmatched_excludes(ctx)
  local tally = docmap.tally(findings)
  local counts = {
    errors = ("%d"):format(tally.error),
    warnings = ("%d"):format(tally.warn),
    info = ("%d"):format(tally.info),
  }

  -- Named for the same reason `run` names it, and it matters more here: the
  -- pre-commit hook runs this, and "0 errors" about the wrong tree is a green
  -- light nobody earned.
  local where = ctx.cfg.title or vim.fn.fnamemodify(ctx.cfg.root, ":t")

  counts.where = where

  if tally.error > 0 then
    ctx.notify.warn(i18n.t("editor.check.drift", counts))
  else
    ctx.notify.info(i18n.t("editor.check.clean", counts))
  end

  -- Route the detail through the quickfix list rather than a notification so
  -- findings are navigable instead of scrolling past.
  local items = {}
  for _, f in ipairs(findings) do
    if f.severity ~= "info" then
      items[#items + 1] = {
        filename = ctx.cfg.root .. "/" .. (f.node or ""),
        text = ("[%s] %s: %s"):format(
          f.severity,
          f.check,
          require("docmap.core.findings").format(f)
        ),
        type = f.severity == "error" and "E" or "W",
      }
    end
  end
  local focus
  if later then
    focus = "source"
  end
  list.qf(items, i18n.t("editor.qf.drift"), { open = "auto", focus = focus })
end

---Rescan and report, writing nothing. What the pre-commit hook runs.
---
---With LuaLS configured, a running editor gets the report when it is ready, like `run`.
---@param ctx Docmap.Bindings.Ctx
function M.check(ctx)
  if in_background(ctx) then
    local progress =
      require("docmap.bindings.progress").create(ctx, i18n.t("editor.progress.scanning-luals"))
    ctx.handle.rescan_async(nil, function(_, findings, err)
      if err then
        if progress then
          progress:finish(i18n.t("editor.progress.scan-failed"))
        end
        ctx.notify.error(err)
        return
      end
      if progress then
        progress:finish()
      end
      report_check(ctx, findings, true)
    end)
    return
  end

  local _, findings = ctx.handle.rescan()
  report_check(ctx, findings, false)
end

return M
