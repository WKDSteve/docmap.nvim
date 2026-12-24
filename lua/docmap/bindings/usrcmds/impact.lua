---@module 'docmap.bindings.usrcmds.impact'
--- `:DocMap impact [ref]` — where the changed *lines* radiate to.
---
--- `diff` answers what changed about the tree's shape; this answers which
--- functions the changed lines touch and who calls those.
--- `docmap.core.history` does all of it purely; this module is the git
--- and quickfix half.
---
--- Semantics are deliberately the same as `diff`: everything between `ref` and
--- the working tree, `HEAD` by default. So bare `:DocMap impact` is "what does
--- my uncommitted work affect" — the pre-commit question — and on a clean tree
--- `impact HEAD~1` is exactly "what did the last commit affect". One rule, and
--- it puts the *live* IR on the `+` side, which matters: the live IR always
--- carries `line_end`, so the new side is always attributed exactly and only
--- the historical side can degrade.
---
--- The out_dir exclusion is not optional. Measured on one commit here, the full
--- diff is 4.8 MB of which all but 27 KB is the regenerated map — without it
--- this analyses mostly its own output.
---
--- ## The runtime column
---
--- With `runtime-analysis.nvim` collecting, the list is ordered by what
--- actually ran and each row carries its counts. That is the difference
--- between a set and a queue: thirty touched functions are thirty equal rows
--- until something says which six of them anyone reached this week.
---
--- **Soft, and silent about it.** This is not a telemetry command. No
--- namespace, no plugin, or nothing recorded produces no notice and no
--- degraded output — the list is then byte-identical to what it was before the
--- column existed, order included. `usercmds/untested.lua` says all three
--- causes out loud because the user asked for telemetry there; here they would
--- be an answer to a question nobody asked.

local i18n = require("docmap.core.i18n")
local list = require("lib.nvim.ui.list")
local git_async = require("docmap.bindings.usrcmds.git_async")
local git_read = require("docmap.core.git_read")

local M = {}

---@internal
--- Runtime reach for the touched functions, or nil when there is none to be
--- had.
---
--- Deliberately swallows every reason: not installed, no namespace, nothing
--- recorded, or a join that matched nothing all mean the same thing to the
--- caller — render the list the way it has always been rendered.
---@param cfg table A resolved `Docmap.Opts`.
---@param ir Docmap.IR
---@return table<string, Docmap.TelemetryJoin.Row>|nil
local function runtime_reach(cfg, ir)
  local ok, join = pcall(require, "docmap.core.telemetry_join")
  if not ok then
    return nil
  end
  local namespace = join.namespace(cfg)
  if not namespace then
    return nil
  end
  local data = join.load(namespace)
  if not data then
    return nil
  end
  local reach = join.by_key(ir, data)
  return next(reach) ~= nil and reach or nil
end

---The answer of `run`'s two git requests, on the main loop.
---@param ctx Docmap.Bindings.Ctx
---@param ref string
---@param out_dir string
---@param dproc Docmap.GitAsync.Result `git diff`
---@param sproc Docmap.GitAsync.Result `git show` of the committed map
local function answer(ctx, ref, out_dir, dproc, sproc)
  if dproc.code ~= 0 then
    ctx.notify.warn(
      i18n.t("editor.impact.cannot-diff", { ref = ref, error = vim.trim(dproc.stderr or "") })
    )
    return
  end
  if vim.trim(dproc.stdout or "") == "" then
    ctx.notify.info(i18n.t("editor.impact.unchanged", { ref = ref, out_dir = out_dir }))
    return
  end

  -- The parent artifact is a convenience, not a requirement: without it the
  -- `-` side simply contributes nothing, which is the correct result for a
  -- revision that predates the map. So a failure here is a notice, not an
  -- abort.
  local before
  if sproc.code == 0 then
    local ok_decode, doc = pcall(vim.json.decode, sproc.stdout, {
      luanil = { object = true, array = true },
    })
    if ok_decode and type(doc) == "table" and type(doc.nodes) == "table" then
      before = require("docmap.editor.browse.source").rehydrate(doc)
    end
  end

  local ir = ctx.handle.ir()
  local history = require("docmap.core.history")
  local result = history.analyze(dproc.stdout, ir, before)
  local reach = runtime_reach(ctx.cfg, ir)

  list.qf(
    history.quickfix_items(result, ir, ctx.cfg.root, reach),
    i18n.t("editor.qf.impact", { ref = ref }),
    { open = false }
  )

  if #result.touched == 0 then
    ctx.notify.info(
      i18n.t("editor.impact.no-function-touched", { files = #result.files, ref = ref })
    )
  else
    -- How many of the touched functions telemetry could speak for at all.
    -- Without it the ranking would be read as a claim about every row, and
    -- the rows it cannot speak for are at the bottom looking like cold code
    -- rather than like unmeasured code. Counted rather than implied.
    local measured
    if reach then
      measured = 0
      for _, t in ipairs(result.touched) do
        if reach[t.node .. "#" .. t.fn] then
          measured = measured + 1
        end
      end
    end

    -- Said out loud rather than implied: an approximated span means the
    -- attribution over-reaches into the gaps between functions, and a
    -- reader deserves to know which kind of answer this is.
    local parts = {
      { "editor.impact.summary.touched", #result.touched },
      { "editor.impact.summary.callers", #result.calling_modules },
      { "editor.impact.summary.impacted", #result.impacted_modules },
    }
    if result.approximate then
      parts[#parts + 1] = { "editor.impact.summary.approximate", {} }
    end
    if measured then
      parts[#parts + 1] = { "editor.impact.summary.measured", measured }
    end
    ctx.notify.info(i18n.join(parts))
  end
  vim.cmd("copen")
end

---@param ctx Docmap.Bindings.Ctx
---@param arg string Everything after "impact" — a revision, or "" for HEAD.
function M.run(ctx, arg)
  local ref = vim.trim(arg or "")
  if ref == "" then
    ref = "HEAD"
  end
  if not require("docmap.core.history").is_revision(ref) then
    ctx.notify.warn(i18n.t("editor.not-a-revision", { ref = ref }))
    return
  end
  local out_dir = ctx.cfg.out_dir or "docs/map"
  -- The changed lines and the committed map are independent questions, so
  -- both run at once (`git_async.all`) and the command answers once, when
  -- the later of the two is in. Nothing waits on the editor thread, and a
  -- newer `:DocMap impact` takes the slot: the older answer is dropped.
  local token = git_async.take("impact")
  git_async.all(
    {
      git_read.cmd(
        require("docmap.core.history").patch_args(
          "diff",
          { ref, "--", ".", (":(exclude)%s"):format(out_dir) }
        ),
        ctx.cfg.root
      ),
      git_read.cmd({ "show", require("docmap.core.history").map_spec(ref, out_dir) }, ctx.cfg.root),
    },
    ctx.cfg.root,
    function(results)
      if not git_async.current("impact", token) then
        return
      end
      git_async.release("impact", token)
      answer(ctx, ref, out_dir, results[1], results[2])
    end
  )
end

return M
