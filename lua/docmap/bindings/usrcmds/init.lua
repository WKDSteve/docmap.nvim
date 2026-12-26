---@module 'docmap.bindings.usrcmds'
--- The user commands: `:DocMap` and `:DocBrowse` — registration, argument
--- dispatch and completion.
---
--- Opt-in: nothing here runs unless a caller invokes `setup()`, so requiring
--- `docmap` in a plugin does not silently register a command in the
--- user's editor.
---
--- Built on `editor/registry.lua`: `setup()` ensures a live handle exists for
--- `opts.root` (reusing one from a prior `docmap.install()` call rather
--- than scanning a second time) and drives every action through it, so
--- `:DocMap` and any `on_change` subscriber another plugin registered stay in
--- sync with the same IR instead of each holding their own stale copy.
---
--- `opts.command_name` (default "DocMap") is what lets a second `setup()`
--- call — a consuming plugin generating its own map — pick a different name
--- instead of silently overwriting this one; `usercmd.create` defaults to
--- `force = true`, so two `setup()` calls with the same name is not an error,
--- just a bug that changing the name avoids.
---
--- **Dispatch**, which is the reason this file is a dispatcher and not the
--- 700-line if-chain it replaced: the first word of the argument selects an
--- action from `ACTIONS`, the rest is passed to it verbatim. The old chain
--- tested each action's full pattern in turn and fell through to the default —
--- *regenerate the artifacts* — whenever none matched. So `:DocMap graph` with
--- a missing argument, or any typo, silently rewrote files instead of saying
--- anything. Only a genuinely empty argument regenerates now.

local i18n = require("docmap.core.i18n")

local M = {}

-- `Docmap.Bindings.Ctx` is declared in `bindings/@types`.

---The `:DocMap` actions.
---
---Values are thunks rather than module paths so `full` and the bare form can
---share one handler with a flag, and so every `require` stays lazy — a
---`:DocMap check` never loads the churn or diff code.
---@type table<string, fun(ctx: Docmap.Bindings.Ctx, arg: string)>
local ACTIONS = {
  open = function(ctx)
    require("docmap.bindings.usrcmds.open").run(ctx)
  end,
  serve = function(ctx, arg)
    require("docmap.bindings.usrcmds.serve").run(ctx, arg)
  end,
  graph = function(ctx, arg)
    require("docmap.bindings.usrcmds.graph").run(ctx, arg)
  end,
  here = function(ctx, arg)
    require("docmap.bindings.usrcmds.here").run(ctx, arg)
  end,
  at = function(ctx, arg)
    require("docmap.bindings.usrcmds.at").run(ctx, arg)
  end,
  dot = function(ctx, arg)
    require("docmap.bindings.usrcmds.dot").run(ctx, arg)
  end,
  mermaid = function(ctx, arg)
    require("docmap.bindings.usrcmds.mermaid").run(ctx, arg)
  end,
  consumers = function(ctx, arg)
    require("docmap.bindings.usrcmds.consumers").run(ctx, arg)
  end,
  why = function(ctx, arg)
    require("docmap.bindings.usrcmds.why").run(ctx, arg)
  end,
  diff = function(ctx, arg)
    require("docmap.bindings.usrcmds.diff").run(ctx, arg)
  end,
  impact = function(ctx, arg)
    require("docmap.bindings.usrcmds.impact").run(ctx, arg)
  end,
  churn = function(ctx, arg)
    require("docmap.bindings.usrcmds.churn").run(ctx, arg)
  end,
  untested = function(ctx)
    require("docmap.bindings.usrcmds.untested").run(ctx)
  end,
  -- Lives in `editor/` rather than beside its siblings here: it opens a
  -- buffer and moves a cursor, which is editor work, and the thunk is the
  -- whole binding.
  pick = function(ctx)
    require("docmap.editor.pick").run(ctx)
  end,
  checklist = function(ctx, arg)
    require("docmap.bindings.usrcmds.checklist").run(ctx, arg)
  end,
  plugins = function(ctx)
    require("docmap.bindings.usrcmds.plugins").run(ctx)
  end,
  bindings = function(ctx)
    require("docmap.bindings.usrcmds.bindings").run(ctx)
  end,
  tools = function(ctx)
    require("docmap.bindings.usrcmds.tools").run(ctx)
  end,
  endpoints = function(ctx)
    require("docmap.bindings.usrcmds.endpoints").run(ctx)
  end,
  helptags = function(ctx)
    require("docmap.bindings.usrcmds.helptags").run(ctx)
  end,
  annotate = function(ctx, arg)
    require("docmap.bindings.usrcmds.annotate").run(ctx, arg)
  end,
  check = function(ctx)
    require("docmap.bindings.usrcmds.generate").check(ctx)
  end,
  full = function(ctx)
    require("docmap.bindings.usrcmds.generate").run(ctx, { luals = true })
  end,
  all = function(ctx, arg)
    require("docmap.bindings.usrcmds.generate_all").run(ctx, arg == "full")
  end,
}

---Action names, sorted — the first completion level, and the "did you mean"
---list in the unknown-action message.
---@return string[]
local function action_names()
  local names = vim.tbl_keys(ACTIONS)
  table.sort(names)
  return names
end

-- Exported so `bindings/autocmds.lua` can derive its `:DocMap` args string
-- from the same table dispatch/completion already read, instead of a third
-- hand-typed copy that can (and did) drift out of sync.
M.action_names = action_names

-- Richer than a plain action-name list (`why <a> <b>`, `diff <ref>`,
-- `churn [range]`, ...) -- kept as hand-written prose rather than derived
-- from `action_names()`, because ACTIONS' plain name->thunk shape carries
-- no argument-shape data to derive from. Exported (rather than an inline
-- string literal inside `M.setup`) specifically so a test can assert every
-- `action_names()` entry appears here without registering a real command --
-- this is the string that drifted out of a completeness guarantee before;
-- the guarantee now lives in TESTS/usrcmds_actions_spec.lua instead of
-- "nobody forgets to update this by hand."
---@type string
M.action_usage_hints = "[check|full|open|here [file:line] [--print]|at <node>[#fn] [--print]|graph|why <a> <b>|dot|mermaid|consumers|diff <ref>|impact <ref>"
  .. "|churn [range]|untested|pick|checklist [all]|plugins|bindings|tools|endpoints|serve [stop]"
  .. "|helptags|annotate [--write|--sidecar]|all [full]]"

---Every module name `find_node` would resolve, for completion.
---
---Offers exactly what the command accepts, namespaces included — completing a
---name the command then rejects is worse than no completion at all.
---@param ir Docmap.IR
---@param lua_root string
---@return string[]
local function module_names(ir, lua_root)
  local check = require("docmap.core.check")
  local names = {}
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    local name = node.module or check.expected_module(node.path .. "/init.lua", lua_root)
    if name then
      names[#names + 1] = name
    end
  end
  table.sort(names)
  return names
end

---@param candidates string[]
---@param lead string
---@return string[]
local function starting_with(candidates, lead)
  return vim.tbl_filter(function(c)
    return c:find(lead, 1, true) == 1
  end, candidates)
end

---The refs cache of the revision completion.
---
---Cached for a few seconds rather than per session: branches come and go
---while an editor is open (a checkout, a new branch), so a session-long cache
---would go stale in the ordinary case. The TTL is only there to keep a held
---`<Tab>` from spawning one `git for-each-ref` per keystroke.
local function revisions_cache()
  return require("lib.nvim.cache.memory").namespace("docmap.revisions", { ttl = 5 })
end

---How long a `<Tab>` waits for the one query already on its way before it offers nothing.
local REVISIONS_WAIT_MS = 3000

---The background `for-each-ref` per repository root, at most one each. The entry itself is the token: an answer
---whose entry is no longer the one under its root (dropped on leaving the command line) is thrown away.
---@type table<string, { handle: { stop: fun() }, done: boolean, refs: string[]|nil }>
local revisions_pending = {}

---Start fetching the refs of `root` in the background, unless they are cached or already on their way.
---@param root string
---@return { handle: { stop: fun() }, done: boolean, refs: string[]|nil }|nil entry The query on its way, nil on a cache hit.
local function prefetch_revisions(root)
  local ns = revisions_cache()
  if ns.get(root) then
    return nil
  end
  local pending = revisions_pending[root]
  if pending then
    return pending
  end
  local entry = { done = false }
  revisions_pending[root] = entry
  -- Capped: past the first few dozen, a candidate list is not something
  -- anyone reads, and the newest-first ordering means the cut falls on the
  -- refs least likely to be wanted.
  entry.handle = require("lib.nvim.git").refs_async(
    root,
    { limit = 50, timeout_ms = 5000 },
    function(refs, err)
      if revisions_pending[root] ~= entry then
        return
      end
      revisions_pending[root] = nil
      entry.done, entry.refs = true, refs
      if not err then
        ns.set(root, refs)
      end
    end
  )
  return entry
end

---Drop every background query: their late answers are discarded and git is stopped.
local function drop_revision_prefetches()
  for root, entry in pairs(revisions_pending) do
    revisions_pending[root] = nil
    if entry.handle then
      pcall(entry.handle.stop)
    end
  end
end

---Named revisions of `root`, for completing `diff`'s and `churn`'s argument.
---
---The completion has to answer synchronously, but it never starts git synchronously: the refs were usually fetched
---in the background while the command line was typed (`CmdlineChanged`, see `M.setup`) and come from the cache; a
---`<Tab>` typed faster than that waits for that one query instead of starting a second.
---@param root string
---@return string[]
local function revisions(root)
  local hit = revisions_cache().get(root)
  if hit then
    return hit
  end
  local entry = prefetch_revisions(root)
  if not entry then
    return revisions_cache().get(root) or {}
  end
  vim.wait(REVISIONS_WAIT_MS, function()
    return entry.done
  end, 5)
  return entry.refs or {}
end

---@param p string
---@return string
local function norm(p)
  return (tostring(p):gsub("\\", "/"):gsub("/+$", ""))
end

---Resolve the repository root the map should be generated for, **at the
---moment the command runs** — from the current buffer's file, not from this
---file's own location and not from the process's startup directory.
---
---WHY THE BUFFER AND NOT `getcwd()`
---This resolved `getcwd()` once, in `setup()`, and closed the answer into the
---command. Because the plugin is `cmd`-lazy, "once" meant *the first `:DocMap`
---of the session*, and every later invocation regenerated that first
---repository no matter which one the user was looking at — silently, since the
---report said "Wrote 3 artifacts" without naming a tree. Verified the ugly
---way: a `:DocMap full` in one checkout, then the same command with another
---project's file open, rewrote the first project's artifact a second time and
---reported success.
---
---`getcwd()` is the wrong question even asked per invocation: `:e` a file in a
---sibling repository and the working directory does not follow. "Which project
---am I looking at" is a buffer question, which is how every other plugin that
---has to answer it (LSP roots, git signs, pickers) answers it.
---
---`vim.fs.root` rather than lib.nvim's `polymorphic_rootresolver`, which
---otherwise fits exactly: that helper collapses any root under
---`stdpath("config")` to the config directory itself. Correct for an LSP, wrong
---here — a git worktree checked out *inside* the config tree is its own
---repository with its own `docs/map`, and collapsing it would reintroduce the
---exact "wrote to the wrong tree" bug this function exists to fix. A `.git`
---file (worktrees) matches the marker the same as a `.git` directory.
---@param markers string[]
---@param name string The buffer's file name, "" when there is none.
---@return string
local function buffer_root(markers, name)
  -- No file behind the buffer (`:DocBrowse`'s own scratch buffer, a dashboard,
  -- a fresh `nvim`): there is nothing to walk up from, and the working
  -- directory is the only remaining statement about where the user is.
  if name ~= "" then
    local found = vim.fs.root(name, markers)
    if found then
      return norm(found)
    end
  end
  return norm(vim.fn.getcwd())
end

-- What the last `setup` said about roots, for `M.root_for`.
local last_pinned ---@type string?
local last_markers = { ".git" }

---The root a command issued in the buffer `name` would act on.
---@param name string The buffer's file name, "" when there is none.
---@return string
function M.root_for(name)
  return last_pinned or buffer_root(last_markers, name)
end

---@param opts Docmap.Opts?
---@return Docmap.Handle
function M.setup(opts)
  local usercmd = require("lib.nvim.bindings.usercmd")
  local notify = require("lib.nvim.notify").create("[docmap]")
  local registry = require("docmap.editor.registry")

  -- An explicit `root` pins, exactly as before: a caller who names a tree in
  -- their spec means "always this one", and a command that wandered off it
  -- would be a different bug of the same family. Only its *absence* — the
  -- `:DocMap`-in-whatever-repo-I-am-in case — resolves per invocation.
  local pinned_root = opts and opts.root and norm(opts.root) or nil
  local markers = (opts and opts.root_markers) or { ".git" }
  last_pinned, last_markers = pinned_root, markers

  ---@return string
  local function resolve_root()
    return pinned_root or buffer_root(markers, vim.api.nvim_buf_get_name(0))
  end

  ---Everything the actions read, for one repository.
  ---
  ---Rebuilt per invocation rather than closed over once. Cheap: `config.build`
  ---is a table merge plus one `vim.fs.dir` probe for `source`, and
  ---`registry.get` makes the handle a hash lookup for every root already
  ---scanned this session. Only a root seen for the first time pays for a scan,
  ---which is the work the user asked for by naming a new tree.
  ---@param root string
  ---@param range integer[]?
  ---@param install_opts { lazy: boolean?, scan_follows: boolean? }? How to make the handle, if there is none yet
  ---(`registry.install`).
  ---@return Docmap.Bindings.Ctx
  local function ctx_for(root, range, install_opts)
    -- Always through `config.build`: a caller passing a partial table (the
    -- common case from a plugin spec's `opts`) would otherwise arrive here with
    -- no `out_dir`, no `command_name` and no `source`, and every downstream
    -- `cfg.x or default` would have to repeat the default list.
    local cfg = require("docmap.config").build(root, opts)
    local handle = registry.get(cfg.root) or registry.install(cfg, install_opts)
    ---@type Docmap.Bindings.Ctx
    local ctx
    ctx = {
      cfg = cfg,
      handle = handle,
      notify = notify,
      command_name = cfg.command_name or "DocMap",
      -- a missing map is offered to be made, then opened: the generate action needs this very context
      open_map = require("docmap.bindings.usrcmds.open").opener(
        cfg,
        notify,
        cfg.command_name or "DocMap",
        function(then_open)
          require("docmap.bindings.usrcmds.generate").run(ctx, { on_done = then_open })
          return true
        end
      ),
      find_node = function(ir, name, lua_root)
        return require("docmap.core.find").node(ir, name, lua_root)
      end,
      generate_all = opts and opts.generate_all,
      range = range,
    }
    return ctx
  end

  ---Module names for completion, from the current root — but **only if that
  ---root is already installed**.
  ---
  ---`registry.get`, never `ctx_for`. Completion runs on every keystroke of an
  ---argument, and `ctx_for` installs on a miss: pressing Tab in a repository
  ---this session has not scanned would otherwise block the editor on a full
  ---scan (`full`-sized, with LuaLS, if that is how the tree was configured)
  ---for a list of candidates. An unscanned root simply offers no module names
  ---— the same thing it offered before any of this was dynamic, and the very
  ---next `:DocMap` installs the handle that makes them appear.
  ---@return string[]
  local function completion_names()
    local entry = registry.get(resolve_root())
    -- `scanned()`: `setup()` installs the handle lazily, and asking a handle
    -- nobody has read yet for its IR would scan on this keystroke.
    if not entry or not entry.scanned() then
      return {}
    end
    local cfg = require("docmap.config").build(resolve_root(), opts)
    return module_names(entry.ir(), cfg.lua_root or "lua")
  end

  -- The command *names* cannot be per-invocation — they are registered once —
  -- so they come from a config built for whichever root is current at setup
  -- time. Neither name depends on the tree, so this is a read of `opts`, not
  -- an early binding of a root.
  -- notify passed only here, not at ctx_for's/completion_names' own
  -- config.build calls below -- opts doesn't change between them, so
  -- warning again there would just repeat this same message on every
  -- command dispatch (or, for completion_names, every keystroke).
  local setup_cfg = require("docmap.config").build(resolve_root(), opts, notify)
  local command_name = setup_cfg.command_name or "DocMap"
  local browse_command_name = setup_cfg.browse_command_name or "DocBrowse"

  -- Lazy: `setup()` registers commands; the first scan (and the git processes
  -- `core/scan.lua` spawns for `repo_url`/`branch`) waits for the first
  -- command or handle read that needs the tree.
  local handle = registry.get(setup_cfg.root) or registry.install(setup_cfg, { lazy = true })

  -- Self-instrumentation: on by default, `opts.telemetry = false` to opt
  -- out, a no-op without runtime-analysis.nvim installed — see
  -- `docmap.core.telemetry_self`'s own doc-comment for the full
  -- reasoning and its limits. After `registry`/`config` above have
  -- already required their own dependencies, so this catches more of the
  -- tree than calling it first would.
  require("docmap.core.telemetry_self").setup(setup_cfg)

  -- Extracted so `:DocMapAll` (registered below, only when `opts.generate_all`
  -- is configured) can dispatch the exact same `all` path `:DocMap all`
  -- itself goes through, rather than a second, hand-rolled call to the
  -- `generate_all` handler that could drift from this one.
  ---@param action string Raw argument text, already trimmed — "" for bare `:DocMap`.
  local function dispatch(action, range)
    local verb, rest
    if action ~= "" then
      verb, rest = action:match("^(%S+)%s*(.-)$")
      -- Validate *before* resolving a root: an unknown verb must not install a
      -- handle (a full scan) for a tree the user never got to act on.
      if not (verb and ACTIONS[verb]) then
        notify.warn(i18n.t("editor.command.unknown-action", {
          action = verb or action,
          actions = table.concat(action_names(), ", "),
        }))
        return
      end
    end

    -- A handle made here must not scan on install for an action that scans anew itself (that would be the same
    -- scan twice, and with `luals` two LuaLS runs, the first of them waited for), nor for `open`, which only
    -- reads the written page.
    local rescans = action == "" or verb == "full" or verb == "check"
    local ctx =
      ctx_for(resolve_root(), range, { lazy = rescans or verb == "open", scan_follows = rescans })
    require("docmap.bindings.unwritten").report(ctx)

    -- Empty, and only empty, is the generate action. Anything typed that is
    -- not a known verb is a mistake, and saying so beats writing files.
    if action == "" then
      require("docmap.bindings.usrcmds.generate").run(ctx)
      return
    end

    ACTIONS[verb](ctx, rest or "")
  end

  usercmd.create(command_name, function(args)
    -- Only `here` reads the range: `:'<,'>DocMap here` is the selection as the position.
    dispatch(vim.trim(args.args or ""), args.range > 0 and { args.line1, args.line2 } or nil)
  end, {
    nargs = "*",
    range = true,
    desc = "Regenerate the module map (:" .. command_name .. " " .. M.action_usage_hints .. ")",
    complete = function(lead, line)
      -- Two completion levels: the action, then — once an action that takes a
      -- module is typed — the module paths the map actually knows, which is
      -- the argument nobody wants to type by hand.
      local after_graph = line:match("graph%s+%a*%s+(.*)$") or line:match("graph%s+(%a*)$")
      if line:match("graph%s+%a+%s") or line:match("why%s") or line:match("dot%s+%a+%s") then
        return starting_with(completion_names(), lead)
      elseif after_graph or line:match("dot%s+%a*$") then
        return starting_with({ "deps", "calls" }, lead)
      elseif line:match("diff%s") or line:match("churn%s") then
        -- Both take a revision, so both complete against the repo's own refs.
        -- Without this they fell through to the action list below, which
        -- offered `bindings`/`plugins`/... in a slot where an action is not
        -- what is wanted -- worse than no completion, since every candidate
        -- was wrong.
        local refs = revisions(resolve_root())
        -- `churn` takes a *range*: once the user has typed `A..`, complete the
        -- right-hand side and hand back the whole `A..B` token, since Vim
        -- replaces the entire lead rather than appending to it.
        local base, sep = lead:match("^(.-)(%.%.%.?)$")
        if not base then
          base, sep = lead:match("^(.-)(%.%.%.?)[^.]*$")
        end
        if base and sep and line:match("churn%s") then
          local rest = lead:sub(#base + #sep + 1)
          local out = {}
          for _, ref in ipairs(starting_with(refs, rest)) do
            out[#out + 1] = base .. sep .. ref
          end
          return out
        end
        return starting_with(refs, lead)
      end
      return starting_with(action_names(), lead)
    end,
  })

  -- The refs for `diff`/`churn` completion are fetched in the background as soon as the command line shows one of
  -- them, so the `<Tab>` that follows reads a cache instead of starting git. Only registered here, nothing is fetched
  -- by `setup()`. Per keystroke the cost is one `find` on the line, and only until the line has asked once: at most
  -- one `for-each-ref` per command line. Leaving the line drops what is still on its way.
  local revisions_line = "^[%s:]*" .. vim.pesc(command_name) .. "!?%s+(%a+)%s"
  local revisions_asked = false
  local cmdline_group =
    vim.api.nvim_create_augroup("docmap.revisions." .. command_name, { clear = true })
  vim.api.nvim_create_autocmd("CmdlineChanged", {
    group = cmdline_group,
    pattern = ":",
    desc = "docmap: fetch the refs for :"
      .. command_name
      .. " diff/churn completion in the background",
    callback = function()
      if revisions_asked then
        return
      end
      local verb = vim.fn.getcmdline():match(revisions_line)
      if verb == "diff" or verb == "churn" then
        revisions_asked = true
        prefetch_revisions(resolve_root())
      end
    end,
  })
  vim.api.nvim_create_autocmd("CmdlineLeave", {
    group = cmdline_group,
    pattern = ":",
    desc = "docmap: drop the background refs query of the command line just left",
    callback = function()
      revisions_asked = false
      drop_revision_prefetches()
    end,
  })

  usercmd.create(browse_command_name, function(args)
    require("docmap.bindings.usrcmds.browse").run(ctx_for(resolve_root()), args.args or "")
  end, {
    nargs = "*",
    desc = ("Browse the module map in the editor (:%s [live] [history|trail|endpoints|module])"):format(
      browse_command_name
    ),
    complete = function(lead, line)
      -- `live` only makes sense as the first token; after it (or after any
      -- module name) the only useful completion is a module path. `history`
      -- and `trail` stand where a module name would, so they stay on offer for
      -- as long as module names do.
      local candidates = { "history", "trail" }
      if not line:match("%s%S+%s") then
        candidates[#candidates + 1] = "live"
      end
      vim.list_extend(candidates, completion_names())
      table.sort(candidates)
      return starting_with(candidates, lead)
    end,
  })

  -- `:DocMapAll` / `:DocMapAllFull` — standalone aliases for `:DocMap all`
  -- / `:DocMap all full`, registered (like `all` itself in ACTIONS above)
  -- only when a caller actually configured `opts.generate_all.projects`.
  -- Reached for often enough, once configured, to earn command names of
  -- their own rather than a remembered subcommand — same reasoning
  -- `runtime-analysis.telemetry`'s `:RATelemetryStartAll` gives for its own
  -- bare-form alias. Split fast/full (2026-08-15) the same way `:DocMap`/
  -- `:DocMap full` already are for a single repo — see
  -- `bindings/usrcmds/generate_all.lua`'s own header for why the bulk path
  -- did not have this distinction before.
  if
    opts
    and opts.generate_all
    and opts.generate_all.projects
    and #opts.generate_all.projects > 0
  then
    local all_command_name = command_name .. "All"
    usercmd.create(all_command_name, function()
      dispatch("all")
    end, {
      desc = ("Generate every configured project's module map, fast scan (same as :%s all)"):format(
        command_name
      ),
    })

    usercmd.create(all_command_name .. "Full", function()
      dispatch("all full")
    end, {
      desc = ("Generate every configured project's module map, with LuaLS enrichment (same as :%s all full)"):format(
        command_name
      ),
    })

    if opts.generate_all.autoload then
      require("docmap.bindings.usrcmds.generate_all").autoload(opts.generate_all, notify)
    end
  end

  return handle
end

return M
