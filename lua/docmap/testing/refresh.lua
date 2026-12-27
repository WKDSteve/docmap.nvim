---@module 'docmap.testing.refresh'
--- Writes the local module maps of the sibling checkouts again where the code moved on.
---
--- The cross-repository answer of `affected_specs` reads the map of every consumer. Most repositories keep theirs out
--- of git (`docs/map/` in `.gitignore`), so nothing renews it, and the answer slowly turns into one about old code.
---
--- **Writes only what git does not see.** A map that is committed belongs to its repository (its own command and
--- options wrote it, its CI compares it) and a map git would list as a new file is nobody's wish: both are left alone,
--- with the reason. Nothing else in a checkout is touched, and no script of a checkout is run.
---
--- The command line is `scripts/refresh_maps.lua`; `M.main` is it, without the process around it.

local M = {}

M.USAGE = "usage: nvim -n -i NONE --headless -u NONE -l scripts/refresh_maps.lua "
  .. "--dir=<folder> [--only=<name>,...] [--create] [--all] [--dry-run]"

---Largest map file whose options are read.
M.MAX_MAP_BYTES = 64 * 1024 * 1024

---@class Docmap.Testing.RefreshStep
---@field repo string Folder name.
---@field root string
---@field action "write"|"current"|"skip"
---@field why string
---@field opts? table Options of the scan (`write` only).

---What the map on disk says about how it was made, so that the new one is the same map: the scanned directories and
---the title. Everything else is derived again. A field that names no directory of the checkout is dropped.
---@param root string
---@param map_abs string
---@param cfg table The checkout's `.docmap.json`; what it states is not asked of the map.
---@return table opts
local function options_of(root, map_abs, cfg)
  local opts = { root = root, luals = false }
  local text = require("docmap.core.safe_fs").read(root, map_abs, M.MAX_MAP_BYTES)
  local ok, doc = pcall(vim.json.decode, text or "")
  local meta = ok and type(doc) == "table" and type(doc.meta) == "table" and doc.meta or {}
  if cfg.title == nil and type(meta.title) == "string" and meta.title ~= "" then
    opts.title = meta.title
  end
  if cfg.source == nil and meta.source ~= nil then
    -- the first entry is the Lua root, which the function adds for git's sake
    local dirs = {}
    local named = type(meta.source) == "table" and meta.source or { meta.source }
    for _, dir in ipairs(named) do
      local clean = require("docmap.testing.freshness").source_pathspecs({ source = dir }, dir)[1]
      if clean and vim.fn.isdirectory(root .. "/" .. clean) == 1 then
        dirs[#dirs + 1] = clean
      end
    end
    if #dirs == #named and #dirs > 0 then
      opts.source = #dirs == 1 and dirs[1] or dirs
    end
  end
  return opts
end

---@param folder { name: string, root: string }
---@param opts { create?: boolean, all?: boolean }
---@return Docmap.Testing.RefreshStep|nil step `nil` for a folder that is no Lua checkout.
local function plan_one(folder, opts)
  local uv = vim.uv or vim.loop
  local gitq = require("docmap.testing.git")
  local root = folder.root
  local lua = uv.fs_stat(root .. "/lua")
  if not lua or lua.type ~= "directory" then
    return nil
  end
  local step = { repo = folder.name, root = root, action = "skip", why = "" }
  local loaded, cfg = pcall(require("docmap.config.file").load, root)
  cfg = loaded and type(cfg) == "table" and cfg or {}
  local out_dir = require("docmap.core.safe_out_dir")(cfg.out_dir)
  if not out_dir then
    step.why = "its out_dir is not a path inside the repository"
    return step
  end
  local map_rel = out_dir .. "/module_map.json"
  local map_abs = root .. "/" .. map_rel
  local tracked = gitq.run(root, { "ls-files", "--", out_dir })
  if tracked == nil then
    step.why = "no git repository: the age of a map cannot be judged"
    return step
  end
  if tracked ~= "" then
    step.why = "its map is committed: its own command writes it"
    return step
  end
  if (gitq.run(root, { "check-ignore", "--", map_rel }) or "") == "" then
    step.why = ("git does not ignore %s: a map would be a new file there"):format(out_dir)
    return step
  end
  local st = uv.fs_stat(map_abs)
  if not st and not opts.create then
    step.why = "no map (--create writes one)"
    return step
  end
  local scan = options_of(root, map_abs, cfg)
  if not st then
    step.why = "no map"
  elseif opts.all then
    step.why = "--all"
  else
    local fresh = require("docmap.testing.freshness").assess(
      root,
      map_rel,
      map_abs,
      { source = scan.source },
      cfg.lua_root
    )
    if not fresh.stale then
      step.action, step.why = "current", "no code came in since it was written"
      return step
    end
    step.why = fresh.stale_reason or "stale"
  end
  step.action, step.opts = "write", scan
  return step
end

---What would be done in a directory of checkouts. Reads only.
---@param dir string
---@param opts? { create?: boolean, all?: boolean, only?: table<string, true> }
---@return Docmap.Testing.RefreshStep[] steps
---@return string|nil note Set when not every folder was looked at.
function M.plan(dir, opts)
  opts = opts or {}
  local folders, note = require("docmap.testing.checkouts").list(dir)
  local steps = {}
  for _, folder in ipairs(folders) do
    if not opts.only or opts.only[folder.name] then
      steps[#steps + 1] = plan_one(folder, opts)
    end
  end
  return steps, note
end

---@param args string[]
---@return table|nil opts
---@return string|nil err
function M.parse_args(args)
  local opts = {}
  for _, a in ipairs(args) do
    local key, value = a:match("^%-%-(%a+)=(.+)$")
    if key == "dir" then
      opts.dir = (value:gsub("\\", "/"):gsub("(.)/+$", "%1"))
    elseif key == "only" then
      opts.only = opts.only or {}
      for name in value:gmatch("[^,]+") do
        opts.only[name] = true
      end
    elseif a == "--create" or a == "--all" then
      opts[a:sub(3)] = true
    elseif a == "--dry-run" then
      opts.dry_run = true
    else
      return nil, "unknown argument " .. a
    end
  end
  if not opts.dir then
    return nil, "--dir=<folder> is missing"
  end
  return opts, nil
end

---@param args string[]
---@param out file* One line per checkout, then a summary.
---@param err file*
---@return integer code 0 done, 1 when a map could not be written or a name of `--only` was not found, 2 wrong arguments.
function M.main(args, out, err)
  local opts, problem = M.parse_args(args)
  if opts and vim.fn.isdirectory(opts.dir) ~= 1 then
    problem = opts.dir .. " is not a folder"
  end
  if not opts or problem then
    err:write("refresh_maps: " .. tostring(problem) .. "\n" .. M.USAGE .. "\n")
    return 2
  end
  local steps, note = M.plan(opts.dir, opts)
  local count = { write = 0, current = 0, skip = 0, failed = 0 }
  local missing = opts.only and vim.deepcopy(opts.only) or {}
  for _, step in ipairs(steps) do
    missing[step.repo] = nil
    local word = step.action
    local why = step.why
    if step.action == "write" and not opts.dry_run then
      -- Through `config.build`: `generate()` reads no `.docmap.json`, and `plan` judged the `out_dir` named
      -- there, so without it the map went to `docs/map`, which git may well track.
      local ok, failure = pcall(function()
        require("docmap").generate(require("docmap.config").build(step.root, step.opts))
      end)
      word = ok and "written" or "FAILED"
      if not ok then
        why = tostring(failure):match("[^\n]*")
        count.failed = count.failed + 1
      end
    end
    if word ~= "FAILED" then
      count[step.action] = count[step.action] + 1
    end
    out:write(("%-8s %s: %s\n"):format(word, step.repo, why))
    out:flush()
  end
  local lost = vim.tbl_keys(missing)
  table.sort(lost)
  for _, name in ipairs(lost) do
    err:write(("refresh_maps: %s is no Lua checkout in %s\n"):format(name, opts.dir))
  end
  if note then
    err:write("refresh_maps: " .. note .. "\n")
  end
  out:write(
    ("%d %s, %d current, %d skipped, %d failed\n"):format(
      count.write,
      opts.dry_run and "to write" or "written",
      count.current,
      count.skip,
      count.failed
    )
  )
  return (count.failed > 0 or #lost > 0) and 1 or 0
end

return M
