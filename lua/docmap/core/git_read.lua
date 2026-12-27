---@module 'docmap.core.git_read'
--- The command line of every git call docmap makes, so that reading a repository starts no program it names.
---
--- docmap only ever reads: `log`, `show`, `diff`, `blame`, `status`, `merge-base`. The configuration a repository
--- brings itself can name programs git runs on the way -- a textconv, an external diff, `gpg.program` behind
--- `log.showSignature`, `core.fsmonitor`, hooks -- and drawing the map of a cloned project must not run them.
---
--- The list of switches is `lib.nvim.git.safe`'s where the installed lib.nvim has it: it looks at what the repository
--- names itself and leaves the settings of the user in force. With an older lib.nvim, and in the standalone build
--- (no `vim.system`, a small `vim.uv`), the fixed list below applies instead, so the protection does not hang on the
--- version of another plugin. It is blunter (a textconv or external diff of the user is off, too) and leaves one case
--- open that the other one closes: a missing object of a partial clone is fetched the way the repository says.
---
--- Not covered by either: `filter.<name>.clean` and `.process`, which `status`, `diff` and `blame` run for a file
--- whose time stamp changed. Without the filter git would call such a file modified, which is wrong.
---
--- A new place that starts git takes its command from `M.cmd`; `TESTS/git_read_calls_spec.lua` fails on one that does
--- not.

local M = {}

---`-c` settings of every call.
local SETTINGS = {
  "core.hooksPath=/dev/null",
  "core.fsmonitor=false",
  "log.showSignature=false",
  "protocol.ext.allow=never",
}

---The options a verb takes against an external diff and a textconv.
---@type table<string, string[]>
local FLAGS = {
  blame = { "--no-textconv" },
  diff = { "--no-ext-diff", "--no-textconv" },
  log = { "--no-ext-diff", "--no-textconv" },
  show = { "--no-ext-diff", "--no-textconv" },
}

---Options before the verb whose value is the next argument.
local WITH_VALUE = { ["-c"] = true, ["-C"] = true }

---Where the verb stands: the first argument that is neither an option of git itself nor the value of one.
---@param args string[]
---@return integer|nil index
function M.verb_index(args)
  local i = 1
  while args[i] do
    if args[i]:sub(1, 1) ~= "-" then
      return i
    end
    i = i + (WITH_VALUE[args[i]] and 2 or 1)
  end
  return nil
end

---The arguments with the fixed list: settings in front, options right behind the verb.
---@param args string[]
---@return string[]
function M.fixed_args(args)
  local out = {}
  for _, setting in ipairs(SETTINGS) do
    out[#out + 1] = "-c"
    out[#out + 1] = setting
  end
  local at = M.verb_index(args)
  for i, a in ipairs(args) do
    out[#out + 1] = a
    if i == at then
      for _, flag in ipairs(FLAGS[a] or {}) do
        out[#out + 1] = flag
      end
    end
  end
  return out
end

---The arguments of a reading git call, with the switches.
---@param args string[] What comes after `git`; not changed.
---@param dir string|nil The folder git runs in.
---@return string[]
function M.args(args, dir)
  -- Not in the standalone build: its `vim.uv` has not all that module asks of it.
  local vim_ = rawget(_G, "vim")
  if type(vim_) == "table" and type(vim_.system) == "function" then
    local found, safe = pcall(require, "lib.nvim.git.safe")
    if found and type(safe) == "table" and type(safe.args) == "function" then
      local ok, out = pcall(safe.args, "read", args, { dir = dir })
      if ok and type(out) == "table" then
        return out
      end
    end
  end
  return M.fixed_args(args)
end

---The command `{ "git", ... }` of a reading call.
---@param args string[] What comes after `git`; not changed.
---@param dir string|nil The folder git runs in.
---@return string[]
function M.cmd(args, dir)
  local cmd = { "git" }
  for _, a in ipairs(M.args(args, dir)) do
    cmd[#cmd + 1] = a
  end
  -- The git of $PATH, never a file of the current folder. Not in the standalone build (no `vim.system`).
  local vim_ = rawget(_G, "vim")
  if type(vim_) == "table" and type(vim_.system) == "function" then
    return require("docmap.core.start_argv")(cmd)
  end
  return cmd
end

return M
