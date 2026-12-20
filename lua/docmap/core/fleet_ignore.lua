---@module 'docmap.core.fleet_ignore'
---@brief The user's own list of what a fleet scan leaves out: whole repositories and folders inside one.
---@description
--- A fleet scan (`scripts/fleet_report.lua`, `docmap --fleet`) reads every repository of a folder. Some of them are
--- not worth a verdict: notes, dotfiles, vendored plugins, an archive folder, built bundles that no `dist-` rule
--- catches. That choice belongs to the person running the scan, not to a repository, so it lives in a file of the
--- user's own, never in a checkout: nothing in a repository changes and nobody else's scan is affected.
---
--- The file is `$DOCMAP_FLEET_IGNORE` when set, else `docmap/fleet-ignore` in `stdpath("config")`. One entry per
--- line; a blank line and a line that starts with `#` are comments:
---
---   notes              the repository folder `notes` (a repository is left out whole)
---   dot*               `*` stands for any text, `?` for one character; the match is on the whole folder name
---   my-zsh/plugins     the folder `plugins` inside `my-zsh`: findings, duplicates and shapes of its files are dropped
---   tasks-vault/*/_archive/*
---
--- Names are compared in lower case with `/` as separator. An entry does not reach into a repository that is named
--- on the command line as a root: asking for a repository by name is asking for it (only the path entries of the file
--- still apply to what is read).
---
--- A missing file means an empty list. Nothing here writes a file.

local M = {}

M.ENV = "DOCMAP_FLEET_IGNORE"

---Where the list is read from.
---@return string
function M.default_path()
  local env = os.getenv(M.ENV)
  if env and env ~= "" then
    return env
  end
  return (vim.fn.stdpath("config"):gsub("\\", "/")) .. "/docmap/fleet-ignore"
end

---A glob of the file as an anchored Lua pattern.
---@param glob string
---@return string
local function pattern_of(glob)
  local out = glob:lower():gsub("[%^%$%(%)%%%.%[%]%+%-]", "%%%0"):gsub("%*", ".*"):gsub("%?", ".")
  return "^" .. out .. "$"
end

---@param s string
---@return string
local function slashed(s)
  return (s:gsub("\\", "/"):gsub("^%./", ""):gsub("/+$", "")):lower()
end

---@class Docmap.FleetIgnoreRule
---@field text string The line as written.
---@field repo string Lua pattern of the repository folder name.
---@field path string? Lua pattern of a path inside the repository; nil: the whole repository.

---Read the entries.
---@param lines string[]
---@return Docmap.FleetIgnoreRule[] rules
---@return string[] problems One message per line that is no entry.
function M.parse(lines)
  local rules, problems = {}, {}
  for n, raw in ipairs(lines) do
    local line = raw:gsub("^%s+", ""):gsub("%s+$", "")
    if line ~= "" and line:sub(1, 1) ~= "#" then
      local clean = line:gsub("\\", "/"):gsub("^/+", ""):gsub("/+$", "")
      local repo, path = clean:match("^([^/]+)/(.+)$")
      repo = repo or clean
      if repo == "" or repo == "*" and not path then
        problems[#problems + 1] = ("line %d: %q would leave out every repository"):format(n, line)
      else
        rules[#rules + 1] = {
          text = line,
          repo = pattern_of(repo),
          path = path and pattern_of(path) or nil,
        }
      end
    end
  end
  return rules, problems
end

---Read the list from a file; a file that is not there is an empty list.
---@param path string?
---@return Docmap.FleetIgnoreRule[] rules
---@return string[] problems
function M.load(path)
  path = path or M.default_path()
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then
    return {}, {}
  end
  return M.parse(lines)
end

---Is the whole repository left out?
---@param rules Docmap.FleetIgnoreRule[]
---@param name string The repository's folder name.
---@return boolean
function M.repo_ignored(rules, name)
  local n = slashed(name)
  for _, rule in ipairs(rules) do
    if not rule.path and n:find(rule.repo) then
      return true
    end
  end
  return false
end

---Is a file (or folder) of a repository left out? A rule for a folder covers everything below it.
---@param rules Docmap.FleetIgnoreRule[]
---@param name string The repository's folder name (as the fleet names it; the last part is compared).
---@param file string? Path inside the repository.
---@return boolean
function M.path_ignored(rules, name, file)
  if not file or file == "" then
    return false
  end
  local n = slashed(name):match("([^/]+)$") or slashed(name)
  local p = slashed(file)
  for _, rule in ipairs(rules) do
    if rule.path and n:find(rule.repo) then
      -- the entry itself or any folder prefix of the path
      local prefix = ""
      for part in (p .. "/"):gmatch("([^/]*)/") do
        prefix = prefix == "" and part or (prefix .. "/" .. part)
        if prefix:find(rule.path) then
          return true
        end
      end
    end
  end
  return false
end

return M
