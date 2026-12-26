---@module 'docmap.core.generator'
--- Which docmap made a map, so that an older one can say so before it takes newer things out of it.
---
--- The stamp is the commit time of docmap's own checkout (`meta.generator`), not the time of the run: the same
--- engine over the same tree writes the same bytes. A copy without its `.git` (the standalone engine, a packed
--- install) has none and says nothing.

local M = {}

---@type table<string, integer|false>
local known = {}

---The folder docmap itself was loaded from.
---@return string?
local function own_root()
  local source = debug.getinfo(1, "S").source
  return source:sub(1, 1) == "@"
      and source:sub(2):gsub("\\", "/"):match("^(.*)/lua/docmap/core/[^/]+$")
    or nil
end

---Commit time (seconds) of the checkout in `dir`, by default docmap's own; `nil` without one.
---@param dir? string
---@return integer?
function M.stamp(dir)
  dir = dir or own_root()
  if not dir then
    return nil
  end
  if known[dir] == nil then
    known[dir] = false
    local git_dir = dir .. "/.git"
    -- only a checkout of its own: an install inside another repository must not take that one's time.
    -- `--git-dir` also wins over the `GIT_DIR` a git hook sets.
    if (vim.uv or vim.loop).fs_stat(git_dir) then
      local ok, out = pcall(function()
        local git_read = require("docmap.core.git_read")
        local text =
          vim.fn.system(git_read.cmd({ "--git-dir=" .. git_dir, "log", "-1", "--format=%ct" }, dir))
        return vim.v.shell_error == 0 and text or nil
      end)
      if ok and out then
        known[dir] = tonumber(out:match("%d+")) or false
      end
    end
  end
  return known[dir] or nil
end

---The stamp a written `module_map.json` carries, from its `meta` line.
---@param text string?
---@return integer?
function M.read(text)
  local meta = text and text:match('"meta":%s*([^\n]*)')
  return meta and tonumber(meta:match('"generator":%s*(%d+)')) or nil
end

return M
