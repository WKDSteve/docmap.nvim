---@module 'standalone.vim_shim'
--- A closed-scope polyfill of the small `vim.*` surface docmap.nvim's
--- `core/*.lua` pipeline (and the two `lib.nvim.fs.*` helpers it calls into,
--- `read`/`collect_recursive`) actually touches during a **parser-less**
--- scan/check/render pass — see `docs/FEATURE_LOG.md`s "standalone CLI, MVP"
--- entry for how this list
--- was derived (grep against every real `vim.*` call site under `core/`,
--- doc-comment mentions excluded).
---
--- NOT a general-purpose Neovim polyfill — it implements exactly the
--- following, nothing more, and is expected to grow only when a new `core/`
--- call site needs it (checked, not guessed):
---
---   vim.trim, vim.pesc, vim.split, vim.tbl_map, vim.tbl_extend,
---   vim.tbl_deep_extend,
---   vim.list_extend, vim.deepcopy, vim.json.encode/decode, vim.NIL,
---   vim.fn.isdirectory, vim.fs.{dir, dirname}, vim.uv (= vim.loop) with
---   vim.uv.{fs_stat, fs_lstat, fs_scandir, fs_scandir_next, fs_readlink,
---   fs_mkdir, hrtime}, vim.treesitter (inert stub — see below).
---
--- and, added for running `rules.nvim`'s engine (and the Neovim-API calls its
--- real rulesets make inside `lua_predicate`s) without an editor — measured by
--- loading that engine and a 430-rule ruleset under this shim, not guessed:
---
---   vim.islist, vim.tbl_contains, vim.tbl_filter, vim.env (read-only), vim.log.levels,
---   vim.fn.{filereadable, readfile, getcwd, glob, system, fnamemodify
---   (":t", ":p"), has ("win32", "mac", "unix"; every other feature is 0)},
---   vim.v.shell_error, vim.fs.{basename, normalize},
---   vim.uv.{os_getenv, os_homedir}.
---
--- and vim.fn.stdpath ("cache", "data", "config", "state", "log"), which
--- `runtime-analysis.nvim`'s telemetry store asks at load time (see there).
---
--- and vim.fn.strchars (a text's length in characters, an invalid byte counting one), which `rules.nvim`'s waiver
--- and verdict validation ask for the limits they tell in characters.
---
--- and, added for the `rules/*` routes (`core/rules_api.lua`), which resolve a project's `.rules.json` through
--- `rules.settings` -- measured by running that under this shim until it answered as the editor does:
---
---   vim.empty_dict (and `vim.json.decode` marking an empty object with it, `vim.islist` saying no to it: the
---   settings schema tells `{}` from `[]`), vim.fn.tolower (ASCII, Latin-1, Greek, Cyrillic), the stat fields
---   `size` and `mtime` on vim.uv.{fs_stat, fs_lstat}, and vim.uv.{fs_realpath, fs_open (read-only), fs_fstat,
---   fs_read, fs_close, constants} (`lib.nvim.fs.read_bounded`, `lib.nvim.fs.normkey`); and vim.fs.find (downward
---   only), which predicates of the real Lua ruleset walk a project with.
---
--- and, added for the two routes that write (`rules/accept`, `rules/waive`), which run `rules.nvim`'s own writers
--- (`rules.engine.verdicts.accept`, `rules.ops`) and through them `lib.nvim`'s atomic write, lock and etag --
--- measured by running both routes under this shim on Linux and Windows until they wrote what the editor writes:
---
---   vim.fn.sha256, vim.tbl_keys, vim.tbl_count, vim.list_slice, vim.deep_equal, vim.wait (a busy wait),
---   vim.notify (stderr; `lib.nvim.notify.popup` is preloaded to the same), vim.in_fast_event, vim.version (`none`),
---   the stat field `mode`, and vim.uv.{fs_open ("w", "wx"), fs_write, fs_fsync (a flush), fs_fchmod, fs_unlink,
---   fs_rename, fs_utime, os_getpid, os_uname}. What is weaker than libuv is said at each: `wx` is not exclusive
---   against a racing process, `fs_fsync` does not reach the disk, `fs_rename` over a file is not atomic on Windows,
---   `os_getpid` is a per-process number but not the pid off Linux. `docs/hosting.md` ("rules/accept and rules/waive")
---   states what that means for the two routes.
---
--- and, for the route `traffic`, whose store `runtime-analysis.history` keeps per project root (measured by running it
--- under this shim until it answered as the editor does): vim.fs.joinpath.
---
--- `TESTS/shim_contract_spec.lua` holds this list to the file: a `vim.fn`,
--- `vim.fs` or `vim.uv` function defined below and missing here fails it.
---
--- Each has cases in `TESTS/fixtures/shim_behavior_cases.lua`, compared against
--- the editor on both interpreters. What is *refused* rather than approximated
--- (`glob` with `nosuf` or a trailing separator, `fnamemodify(":p")` on `~`,
--- `readfile` on a file with NUL bytes, `system` with stdin or on a Lua that
--- cannot report an exit status) raises, and is pinned in
--- `TESTS/shim_behavior_spec.lua`.
---
--- **Backed by `luafilesystem` (lfs), not real `luv`.** PORTABILITY.md's own
--- reading was "`vim.uv` → `luv` is close to a rename" — true, and worth
--- reconsidering if this ever needs libuv's actual async model (it does
--- not: a batch CLI scanner is a straight-line synchronous walk, the same
--- shape `lib.nvim.fs.collect_recursive`'s own synchronous `collect()` already
--- has). `lfs` is a smaller, synchronous-only, cross-platform-proven
--- dependency for exactly that shape, with no libuv event-loop machinery
--- this tool never needs. `vim.uv.hrtime()` is approximated with
--- `os.clock()` (CPU time, not wall time) — a cosmetic difference for the
--- scan-stage timing `core/timing.lua` reports, not a correctness one;
--- disclosed here rather than silently assumed equivalent.
---
--- **`vim.treesitter` is an inert stub, not a missing global.** Several
--- `core/*.lua` files call `vim.treesitter.query.parse(lang, pattern)` at
--- module load time (`local CALL_QUERY = vim.treesitter.query.parse(...)` —
--- top-level, unguarded) — if this were nil, `require`ing those modules
--- would fail outright and the whole pipeline would come down with it. Every
--- *use* of the query's results is downstream of `vim.treesitter.
--- get_string_parser`, and every one of those call sites already wraps it in
--- `pcall` (checked: `coverage.lua`, `functions.lua`, `lang/ecma.lua` — all
--- four call sites, not assumed). So `get_string_parser` here simply
--- `error()`s, which those existing `pcall`s already catch and treat exactly
--- like "no parser available" — the same degradation path `opts.luals`'s own
--- absence already exercises. `query.parse` itself must succeed (nothing
--- downstream of it is ever reached without a parser, so its returned stub's
--- `iter_captures`/`iter_matches` are never actually called — they exist only
--- so `query.parse(...)` doesn't error at load time). Net effect, matching
--- PORTABILITY.md's own prediction exactly: the module tree, require graph
--- (minus the deferred/load-time distinction — everything reads as
--- load-time), and every check that doesn't need per-function facts still
--- work; `fn`-level data (functions, calls, complexity, duplicates) comes
--- back empty rather than wrong.

local lfs = require("lfs")
local dkjson = require("dkjson")

if _G.vim then
  return _G.vim -- real Neovim: never shadow the real global
end

local vim = {}

-- Only *used* on Windows, where `lfs` cannot tell a link from a directory (see
-- the links section further down). Loaded on every platform nonetheless:
-- `scripts/bundle_manifest.lua` measures `package.loaded` on a Linux run, so a
-- module only a Windows branch requires would never be staged into the binary
-- that needs it. `pcall` because a Neovim-hosted spec loads this file without
-- the repository root on `package.path`, as `standalone.treesitter` below is.
local ok_win_links, win_links = pcall(require, "standalone.win_links")
if not ok_win_links then
  win_links = nil
end

---Whether a backslash is a path separator here.
---
---Neovim asks `has('win32')`; this asks the interpreter what its directory
---separator is. The two agree on every host either of them runs on, and the
---distinction matters because several functions below are *platform*-
---dependent rather than merely path-dependent: `\` separates directories on
---Windows and is an ordinary filename character everywhere else. A shim that
---picks one of the two answers is wrong on the other host, silently — which
---is what `TESTS/shim_behavior_spec.lua` was written to notice.
local IS_WINDOWS = (package.config:sub(1, 1) == "\\")

---Fold the platform's separators to `/`, so one rule covers both.
---@param path string
---@return string
local function to_slashes(path)
  if IS_WINDOWS then
    return (path:gsub("\\", "/"))
  end
  return path
end

-- ---------------------------------------------------------------- stdlib

---@param s string
---@return string
function vim.trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

---Escape a string so it matches itself as a Lua pattern.
---
---Neovim's own implementation, which is one `gsub` and worth having exactly
---right: the magic set is `^$()%.[]*+-?`, and the escape character is `%`.
---Getting this subtly wrong -- forgetting `-`, say -- produces a pattern that
---still matches most inputs and silently mismatches a path with a hyphen in
---it, which is the kind of failure that reads as a scanner bug.
---
---**Added 2026-08-20, after a release build failed on it.**
---`core/check.lua`'s test-reference check has called `vim.pesc` since it
---shipped that morning, which works under Neovim and raised "attempt to call
---a nil value" here. Local runs missed it because the `standalone` gate
---skips on a machine with no PUC Lua on `PATH` -- see this file's header on
---why that makes local green worth less than it looks.
---@param s string
---@return string
function vim.pesc(s)
  return (s:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%1"))
end

---Split, on a literal separator with `plain = true` and on a Lua **pattern**
---without it — the same rule Neovim applies.
---
---**This used to be plain-only, and that was the quiet kind of wrong.** Every
---call site under `core/` passes `{ plain = true }`, so the restriction cost
---nothing the day it was written; what it cost was a guarantee. A future
---`vim.split(s, "%s+")` would not have raised here — it would have searched
---for the four literal characters `%s+`, found none, and returned the whole
---string as a single element. Under Neovim the same line splits on runs of
---whitespace. A scanner that reads one field where the editor reads five
---does not crash, it under-reports, which is the failure class this build
---has already shipped three times.
---
---The empty-pattern guard is Neovim's too: a separator that can match the
---empty string (`"%s*"`) never advances the cursor, so the loop would spin
---forever rather than return something wrong. Neovim raises there, and so
---does this.
---@param s string
---@param sep string
---@param opts { plain?: boolean, trimempty?: boolean }|nil
---@return string[]
function vim.split(s, sep, opts)
  opts = opts or {}
  local out = {}
  if sep == "" then
    for i = 1, #s do
      out[#out + 1] = s:sub(i, i)
    end
    return out
  end
  local pos = 1
  while true do
    local start_idx, end_idx = s:find(sep, pos, opts.plain == true)
    if not start_idx then
      out[#out + 1] = s:sub(pos)
      break
    end
    if end_idx < start_idx then
      error("Infinite loop detected", 0)
    end
    out[#out + 1] = s:sub(pos, start_idx - 1)
    pos = end_idx + 1
  end
  if opts.trimempty then
    while out[1] == "" do
      table.remove(out, 1)
    end
    while out[#out] == "" do
      table.remove(out)
    end
  end
  return out
end

---@generic T, U
---@param fn fun(v: T): U
---@param t T[]
---@return U[]
function vim.tbl_map(fn, t)
  local out = {}
  for i, v in ipairs(t) do
    out[i] = fn(v)
  end
  return out
end

local BEHAVIORS = { force = true, keep = true, error = true }

---Reject a behavior string the editor would reject.
---
---A misspelled `"forse"` is not a table-merging question, it is a typo — and
---without this it silently means `"keep"`, so the override the caller wrote
---simply does not happen and the old value survives looking deliberate.
---@param behavior string
local function check_behavior(behavior)
  if not BEHAVIORS[behavior] then
    error(('invalid "behavior": %s'):format(tostring(behavior)), 0)
  end
end

---Neovim takes at least two tables and says so when it does not get them.
---Accepting one and quietly returning a copy hides the call-site mistake at
---the only moment anyone would have looked at it.
---@param behavior "force"|"keep"|"error"
---@param ... table
---@return table
function vim.tbl_extend(behavior, ...)
  check_behavior(behavior)
  if select("#", ...) < 2 then
    error(
      ("wrong number of arguments (given %d, expected at least 3)"):format(1 + select("#", ...)),
      0
    )
  end
  local out = {}
  for _, t in ipairs({ ... }) do
    for k, v in pairs(t) do
      if out[k] == nil or behavior == "force" then
        out[k] = v
      elseif behavior == "error" and out[k] ~= nil then
        error("key found in more than one map: " .. tostring(k), 0)
      end
    end
  end
  return out
end

---Whether a value is something `tbl_deep_extend` merges *into* rather than
---replaces.
---
---Neovim's rule, and it is not the obvious one: a list is **replaced**
---wholesale, a map is merged, and an empty table counts as a map because it
---is not yet either. The obvious implementation — merge anything that is a
---table on both sides — leaves the tail of the longer list behind, so
---`{ 1, 2, 3 }` overridden by `{ 9 }` comes out as `{ 9, 2, 3 }`: a value no
---caller wrote, that still looks like configuration.
---@param v any
---@return boolean
local function can_merge(v)
  if type(v) ~= "table" then
    return false
  end
  local n = 0
  for k in pairs(v) do
    n = n + 1
    if type(k) ~= "number" then
      return true -- has a non-list key: a map, so mergeable
    end
  end
  if n == 0 then
    return true -- empty: not yet a list, so mergeable
  end
  -- All keys numeric: a list exactly when they are 1..n with no holes.
  for i = 1, n do
    if v[i] == nil then
      return true
    end
  end
  return false
end

---@param behavior "force"|"keep"|"error"
---@param ... table
---@return table
function vim.tbl_deep_extend(behavior, ...)
  check_behavior(behavior)
  local out = {}
  for _, t in ipairs({ ... }) do
    for k, v in pairs(t) do
      if can_merge(out[k]) and can_merge(v) then
        -- A fresh table, never a write through `out[k]`. `out[k]` may still
        -- be a table the *caller* passed — it was assigned by reference on
        -- first sight — so merging in place would reach back out of this
        -- function and edit an argument. Neovim does not, and a caller that
        -- reuses its defaults table would find them rewritten.
        out[k] = vim.tbl_deep_extend(behavior, out[k], v)
      elseif out[k] == nil or behavior == "force" then
        out[k] = v
      elseif behavior == "error" and out[k] ~= nil then
        error("key found in more than one map: " .. tostring(k), 0)
      end
    end
  end
  return out
end

---Append `src[start..finish]` to `dst`, defaulting to all of `src`.
---
---The two bounds are the part that was missing, and their absence was not
---visible from any call site: `vim.list_extend(dst, src, 2, 3)` appended the
---whole of `src` here and a two-element slice under Neovim, with nothing
---raised on either side.
---@param dst table
---@param src table
---@param start integer|nil
---@param finish integer|nil
---@return table dst
function vim.list_extend(dst, src, start, finish)
  for i = start or 1, finish or #src do
    dst[#dst + 1] = src[i]
  end
  return dst
end

---The marker of an empty dictionary: what `vim.empty_dict()` returns and what
---`vim.json.decode` gives an empty JSON object (and only an empty one, as in the
---editor: a non-empty object needs no marker to be told from a list).
---`__jsontype` is what dkjson reads, so `vim.json.encode` writes `{}` for it.
local EMPTY_DICT_MT = { __jsontype = "object" }

---@return table
function vim.empty_dict()
  return setmetatable({}, EMPTY_DICT_MT)
end

---Neovim's own definition, key for key: `{}` is a list, and so is any table
---whose keys are exactly `1..n`. A hole or a string key is not.
---
---`vim.empty_dict()` and an empty object out of `vim.json.decode` are not
---lists: both carry the marker metatable `EMPTY_DICT_MT`, as both carry one in
---the editor. Added when `rules.nvim`'s settings schema had to tell `{}` from
---`[]` in a `.rules.json` (a `gates` that is `[]` is a mistake it reports).
---The marker counts only while the table is empty, as in the editor: an
---`empty_dict` filled with `[1]` afterwards is a list there (nvim 0.12.2).
---@param t any
---@return boolean
function vim.islist(t)
  if type(t) ~= "table" then
    return false
  end
  if next(t) == nil then
    return getmetatable(t) ~= EMPTY_DICT_MT
  end
  local j = 1
  for _ in pairs(t) do
    if t[j] == nil then
      return false
    end
    j = j + 1
  end
  return true
end

---`vim.tbl_contains(t, value)` or, with `{ predicate = true }`, whether any
---entry satisfies the function passed as `value`. Walks with `pairs`, as the
---editor does, so it answers for dictionaries too.
---@param t table
---@param value any|fun(v: any): boolean
---@param opts { predicate?: boolean }|nil
---@return boolean
function vim.tbl_contains(t, value, opts)
  if type(t) ~= "table" then
    error("t: expected table, got " .. type(t), 2)
  end
  local predicate = opts and opts.predicate
  for _, v in pairs(t) do
    if predicate then
      if value(v) then
        return true
      end
    elseif v == value then
      return true
    end
  end
  return false
end

---The entries `func` says yes to, as a new list, in `pairs` order (added for `rules.nvim`'s verdict store).
---@param func fun(v: any): any
---@param t table
---@return any[]
function vim.tbl_filter(func, t)
  if type(func) ~= "function" then
    error("func: expected function, got " .. type(func), 2)
  end
  if type(t) ~= "table" then
    error("t: expected table, got " .. type(t), 2)
  end
  local kept = {}
  for _, v in pairs(t) do
    if func(v) then
      kept[#kept + 1] = v
    end
  end
  return kept
end

-- `vim.tbl_keys`, `vim.tbl_count`, `vim.list_slice` and `vim.deep_equal`: added for `rules.nvim`'s write door
-- (`rules/waive`: `rules.waiver_ops`, `rules.ops`, `lib.nvim.contract.doc`), as Neovim 0.12 defines them.

---The keys of a table, in `pairs` order.
---@param t table
---@return any[]
function vim.tbl_keys(t)
  local keys = {}
  for k in pairs(t) do
    keys[#keys + 1] = k
  end
  return keys
end

---How many keys a table has.
---@param t table
---@return integer
function vim.tbl_count(t)
  local n = 0
  for _ in pairs(t) do
    n = n + 1
  end
  return n
end

---A copy of `list[start..finish]` (defaults: the whole list).
---@param list any[]
---@param start integer|nil
---@param finish integer|nil
---@return any[]
function vim.list_slice(list, start, finish)
  local out = {}
  for i = start or 1, finish or #list do
    out[#out + 1] = list[i]
  end
  return out
end

---Whether two values are equal, tables by their contents (recursively, both directions). Two numbers that are
---equal are equal, and so are two tables that hold the same keys with deep-equal values.
---@param a any
---@param b any
---@return boolean
function vim.deep_equal(a, b)
  if a == b then
    return true
  end
  if type(a) ~= "table" or type(b) ~= "table" then
    return false
  end
  for k, v in pairs(a) do
    if not vim.deep_equal(v, b[k]) then
      return false
    end
  end
  for k in pairs(b) do
    if a[k] == nil then
      return false
    end
  end
  return true
end

---The severity numbers, as Neovim 0.12 defines them. Nothing here logs: it is
---a lookup table, there because a `lib.nvim` module reads
---`vim.log.levels.INFO` at *load* time to fill a config default — and the
---`standalone` build and the engine release both failed on `field 'log'` the
---day that module landed, with no change in this repository at all.
vim.log = {
  levels = { TRACE = 0, DEBUG = 1, INFO = 2, WARN = 3, ERROR = 4, OFF = 5 },
}

---`vim.notify`: one line on stderr, as a headless Neovim writes a message -- stdout carries only the answer.
---Added for `rules.nvim`'s write door (`rules/waive`), whose settings warn through `lib.nvim.notify`.
---@param msg any
---@param _level integer|nil
---@param _opts table|nil
function vim.notify(msg, _level, _opts)
  io.stderr:write(tostring(msg), "\n")
end

---`vim.version()`: this is not a Neovim, and says so -- `0.0.0`, printed as `none`. `lib.nvim.contract.doc` puts it
---into the head of a document (`engine.nvim`) of `rules.nvim`'s write door; no answer of this engine shows that head.
---@return table
function vim.version()
  return setmetatable({ major = 0, minor = 0, patch = 0 }, {
    __tostring = function()
      return "none"
    end,
  })
end

---Never: this is not an editor, there is no event loop whose callback could be running.
---@return boolean
function vim.in_fast_event()
  return false
end

-- `lib.nvim.notify`'s toast (`popup = true`, which `rules.nvim` asks for) is a window of the editor: here its
-- `deliver` is the same line on stderr as `vim.notify`. Preloaded, so the editor's module (windows, highlights, a
-- message history) is never loaded by this host.
package.preload["lib.nvim.notify.popup"] = function()
  return {
    deliver = function(message)
      vim.notify(message)
    end,
  }
end

---The process environment, read-only. `vim.env.NAME` is `nil` when unset.
---
---Read-only because `os.getenv` has no counterpart for writing in standard
---Lua, and a silent no-op on assignment would be the worst of the options:
---`vim.env.X = "1"` would appear to work and nothing downstream would see it.
vim.env = setmetatable({}, {
  __index = function(_, name)
    return os.getenv(name)
  end,
  __newindex = function(_, name)
    error(("standalone vim_shim: vim.env is read-only (assigning %s)"):format(tostring(name)), 2)
  end,
})

---@param v any
---@param seen table<table, table>|nil
---@return any
local function deepcopy(v, seen)
  if type(v) ~= "table" then
    return v
  end
  if seen then
    if seen[v] then
      return seen[v]
    end
  end
  local out = {}
  if seen then
    seen[v] = out
  end
  for k, val in pairs(v) do
    out[deepcopy(k, seen)] = deepcopy(val, seen)
  end
  return setmetatable(out, getmetatable(v))
end

---A deep copy that preserves sharing, survives cycles, and carries
---metatables — all three of which Neovim's does.
---
---**The cache is not an optimisation.** Without it, a table that reaches
---itself is not copied wrongly, it overflows the stack; and a table reachable
---by two paths becomes two tables, so a later write through one of them stops
---being visible through the other. Neither shows up as a missing name, which
---is why the static contract could not see it.
---
---**The second parameter is Neovim's `noref`, not an internal one.** It was
---the cache for one commit, and `editor/browse/init.lua` calls
---`vim.deepcopy(KEYS, true)` — so the shim raised *attempt to index a boolean*
---on a call the editor answers perfectly well. That is precisely the class of
---defect this file's tests exist to prevent, introduced while fixing another
---one: a signature narrower than the editor's is a behavioural difference too.
---The cache therefore lives in a local helper, out of reach of callers.
---@param orig any
---@param noref boolean|nil When true, every occurrence of a table becomes a
---new copy instead of one shared copy — which also means a cyclic reference
---makes the call fail, exactly as it does in Neovim.
---@return any
function vim.deepcopy(orig, noref)
  return deepcopy(orig, not noref and {} or nil)
end

---`vim.wait(timeout, condition, interval)`: wait until `condition()` is true or `timeout` milliseconds passed;
---`true` then, else `false, -1`. Without a condition it waits the whole time. Added for `lib.nvim`'s lock and retry
---(`with_lock` waits on a lock another process holds, `cross.fs.mutate` backs off before a second try).
---
---**A busy wait.** This is not an editor: there is no event loop to process meanwhile, and plain Lua has no sleep.
---It measures with `os.clock` (CPU time, which a busy loop spends at the rate of wall time) and asks the condition
---every `interval` milliseconds of it. Its callers wait milliseconds, at most two seconds on a contended lock.
---@param timeout integer milliseconds
---@param condition (fun(): boolean)|nil
---@param interval integer|nil milliseconds between two asks (default 200, as the editor's)
---@return boolean met
---@return integer|nil code `-1` when the time ran out
function vim.wait(timeout, condition, interval)
  local step = (interval or 200) / 1000
  local deadline = os.clock() + (timeout or 0) / 1000
  local next_ask = os.clock()
  while true do
    local now = os.clock()
    if condition and now >= next_ask then
      if condition() then
        return true
      end
      next_ask = now + step
    end
    if now >= deadline then
      if condition then
        return false, -1
      end
      return true
    end
  end
end

-- ------------------------------------------------------------------ json

vim.NIL = dkjson.null or setmetatable({}, {
  __tostring = function()
    return "null"
  end,
})

vim.json = {}

local STRING_ESCAPE = {
  ['"'] = '\\"',
  ["\\"] = "\\\\",
  ["\b"] = "\\b",
  ["\f"] = "\\f",
  ["\n"] = "\\n",
  ["\r"] = "\\r",
  ["\t"] = "\\t",
}

---A JSON string exactly as Neovim writes one.
---
---Measured against the editor rather than assumed: the five short escapes
---above, `\u00xx` in **lower-case** hex for every other control byte and for
---DEL, `/` left alone, and UTF-8 passed through raw rather than escaped to
---`\uXXXX`.
---
---That last one is why this is written out instead of delegated. The
---artifact is byte-compared — by `map --check` and by a pre-commit hook —
---so a docstring with an umlaut in it escaped one way by the editor and
---another way by the rock is not a cosmetic difference: it is the same
---"the map is stale" report that host-dependent *number* formatting already
---produced once, from a different direction. Delegating left that answer
---up to a dependency nobody here had measured.
---
---The character class avoids an embedded zero byte on purpose: LuaJIT's
---patterns are Lua 5.1's and cannot carry one, and `%z` — 5.1's way of
---saying it — was removed in 5.3. `%c` covers the whole control range
---including NUL on both.
---@param s string
---@return string
local function encode_string(s, escape_slash)
  local body = s:gsub(escape_slash and '[%c"\\/\127]' or '[%c"\\\127]', function(c)
    if c == "/" then
      return "\\/"
    end
    local short = STRING_ESCAPE[c]
    if short then
      return short
    end
    local byte = c:byte()
    -- `%c` is whatever `iscntrl` says under the current `LC_CTYPE`, and a
    -- locale where that also covers 0x80-0x9F would match the continuation
    -- bytes of a UTF-8 character and escape them one by one — silently
    -- corrupting exactly the umlaut this function is careful about. Returning
    -- the byte unchanged makes the over-match harmless instead of relying on
    -- the locale being C. (Not reproduced on any locale available here; this
    -- is the cheap way to stop depending on the answer.)
    if byte > 0x7f then
      return c
    end
    return string.format("\\u%04x", byte)
  end)
  return '"' .. body .. '"'
end

---A JSON number exactly as Neovim writes one.
---
---Two rules, both measured: an integral value that fits a 64-bit integer is
---written without a decimal point (`100.0` -> `100`, `2^53` ->
---`9007199254740992`), and anything else gets the shortest `%g` that reads
---back as the same double — which is how `1/3` comes out as
---`0.3333333333333333` (16 digits) where a plain `%.14g` would truncate it,
---and how `1e20`, too large for the integer rule, stays `1e+20`.
---@param v number
---@return string
local function encode_number(v)
  if v ~= v or v == math.huge or v == -math.huge then
    error("Cannot serialise number: must not be NaN or Infinity", 0)
  end
  if v % 1 == 0 and math.abs(v) < 2 ^ 63 then
    return string.format("%d", v)
  end
  for _, fmt in ipairs({ "%.14g", "%.15g", "%.16g", "%.17g" }) do
    local out = string.format(fmt, v)
    if tonumber(out) == v then
      return out
    end
  end
  return string.format("%.17g", v)
end

---@param ... any The value to encode. Exactly one argument, `nil` included.
---@return string
function vim.json.encode(...)
  -- Varargs so that `encode()` and `encode(nil)` stay two different calls:
  -- the editor answers `null` to the second and raises on the first, and a
  -- plain `function(value)` parameter cannot tell them apart.
  if select("#", ...) == 0 then
    error("expected 1 or 2 arguments", 0)
  end
  -- The second argument is Neovim's options table, and the one option that
  -- changes the bytes is `escape_slash`. Nothing in this tree passes it, but
  -- accepting the argument and ignoring it is how a shim ends up quietly
  -- disagreeing with the editor — the same shape as `deepcopy`'s `noref`.
  local value, opts = ...
  local escape_slash = opts ~= nil and opts.escape_slash == true
  -- Scalars are written here rather than handed to dkjson: they are the only
  -- thing `core/json.lua` ever delegates (that module encodes every container
  -- itself, to get a deterministic key order), they are what ends up in the
  -- byte-compared artifact, and writing them here is what lets
  -- `TESTS/shim_behavior_spec.lua` compare them against the editor without
  -- needing the rock.
  if value == nil or value == vim.NIL then
    return "null"
  end
  local ty = type(value)
  if ty == "boolean" then
    return value and "true" or "false"
  elseif ty == "number" then
    return encode_number(value)
  elseif ty == "string" then
    return encode_string(value, escape_slash)
  end
  -- Containers still go to dkjson, and are deliberately *not* compared:
  -- Neovim gives no ordering guarantee for object keys, so "the same output"
  -- is not a thing either side can promise. Nothing in the standalone path
  -- takes this branch — `core/json.lua` handles its own containers — and it
  -- stays only so a caller that did would keep working. `escape_slash` does
  -- not reach it, which is one more reason not to start using it.
  return (dkjson.encode(value))
end

---Strip what dkjson adds and Neovim does not, and apply `luanil`.
---
---Two jobs, one walk over a tree that is by construction acyclic:
---
---  * `luanil` sets a JSON null to `nil` — which removes the key from an
---    object and leaves a **hole** in an array, both measured against the
---    editor. Without it the value is a sentinel.
---  * any metatable dkjson may have attached is removed. Neovim hands back
---    plain tables, and a stray `__index` or `__jsontype` is the kind of
---    difference that surfaces three call sites later as an impossible
---    `pairs` result.
---@param value any
---@param drop boolean
---@return any
local function normalize_decoded(value, drop)
  if type(value) ~= "table" then
    return value
  end
  local meta = getmetatable(value)
  local empty_object = meta ~= nil and meta.__jsontype == "object" and next(value) == nil
  setmetatable(value, empty_object and EMPTY_DICT_MT or nil)
  for k, v in pairs(value) do
    -- Setting a field to `nil` during a `pairs` traversal is explicitly
    -- allowed; adding one is not, and nothing here adds.
    if drop and v == vim.NIL then
      value[k] = nil
    elseif type(v) == "table" then
      -- Tested before the call rather than inside it: this walk runs over
      -- every decoded document, and `module_map.json` is ~1.9 MB of mostly
      -- string and number leaves. Recursing into each of those only to
      -- return immediately is one function call per leaf for nothing.
      normalize_decoded(v, drop)
    end
  end
  return value
end

---@param s string
---@param opts { luanil?: { object?: boolean, array?: boolean } }|nil
---@return any
function vim.json.decode(s, opts)
  opts = opts or {}
  local luanil = opts.luanil or {}
  -- The null value is passed explicitly and then dealt with above, rather
  -- than leaning on what dkjson does when the argument is omitted. The
  -- version this replaces asked for a sentinel precisely when the caller
  -- had said it wanted nulls *dropped* — inverted, in other words, so every
  -- `luanil` call site in this tree (all of them: artifact.lua,
  -- tagfiles.lua, luals.lua, …) got `vim.NIL` where Neovim gives nothing.
  -- `vim.NIL` is truthy, which `editor/browse/README.md` already calls out
  -- as very easy to mishandle, so the failure would have been a field that
  -- reads as present and renders as garbage.
  local obj, _, err = dkjson.decode(s, 1, vim.NIL)
  if err then
    error(err, 0)
  end
  return normalize_decoded(obj, luanil.object == true or luanil.array == true)
end

-- -------------------------------------------------------------------- fs

vim.fn = {}

---@param path string
---@return integer 1 if `path` is a directory, 0 otherwise
function vim.fn.isdirectory(path)
  return lfs.attributes(path, "mode") == "directory" and 1 or 0
end

---@param path string
---@return integer 1 if `path` is a regular file that can be opened for reading
function vim.fn.filereadable(path)
  if lfs.attributes(path, "mode") ~= "file" then
    return 0
  end
  local fd = io.open(path, "rb")
  if not fd then
    return 0
  end
  fd:close()
  return 1
end

---The lines of a file, the way the editor reads them — and the way is not
---"split on newlines": without the `"b"` flag a CR before an NL is dropped, a
---trailing NL adds no empty last line, and a UTF-8 byte-order mark is removed;
---with it nothing is dropped and a trailing NL *does* add an empty last
---element. `max` keeps the first `max` lines, or the last `-max` for a
---negative one. An unreadable file raises, as `E484` does.
---
---A NUL byte is not translated (the editor stores it as an NL inside the
---line); a file that has one raises here rather than returning lines that
---differ from the editor's.
---@param path string
---@param flags string|nil `"b"` for binary mode
---@param max integer|nil
---@return string[]
function vim.fn.readfile(path, flags, max)
  if flags ~= nil and flags ~= "" and flags ~= "b" then
    error(
      'standalone vim_shim: vim.fn.readfile only implements the "b" flag, got ' .. tostring(flags),
      0
    )
  end
  local fd = io.open(path, "rb")
  if not fd or lfs.attributes(path, "mode") ~= "file" then
    if fd then
      fd:close()
    end
    error("E484: Can't open file " .. tostring(path), 0)
  end
  local data = fd:read("*a") or ""
  fd:close()
  if data:find("\0", 1, true) then
    error(
      "standalone vim_shim: vim.fn.readfile does not translate NUL bytes: " .. tostring(path),
      0
    )
  end

  local binary = flags == "b"
  if not binary and data:sub(1, 3) == "\239\187\191" then
    data = data:sub(4)
  end

  local lines = {}
  local pos = 1
  while true do
    local nl = data:find("\n", pos, true)
    if not nl then
      lines[#lines + 1] = data:sub(pos)
      break
    end
    lines[#lines + 1] = data:sub(pos, nl - 1)
    pos = nl + 1
  end
  -- `"a\nb\n"` split on NL ends in an empty piece. Binary mode keeps it (the
  -- file really does end in a line break); text mode does not care.
  if not binary and lines[#lines] == "" then
    lines[#lines] = nil
  end
  if not binary then
    for i, line in ipairs(lines) do
      -- Only a CR *before an NL*: the last line has none after it, so a CR
      -- that ends the file is content.
      if i < #lines or data:sub(-1) == "\n" then
        lines[i] = (line:gsub("\r$", ""))
      end
    end
  end

  if max ~= nil then
    local out = {}
    if max >= 0 then
      for i = 1, math.min(max, #lines) do
        out[i] = lines[i]
      end
    else
      for i = math.max(1, #lines + max + 1), #lines do
        out[#out + 1] = lines[i]
      end
    end
    return out
  end
  return lines
end

---@return string
function vim.fn.getcwd()
  return (lfs.currentdir())
end

---The length of a text in characters, the way the editor counts (`strchars(text)`, composing characters counted on
---their own): a well-formed UTF-8 sequence is one character, and so is every byte that starts none (a stray
---continuation byte, a truncated sequence, 0xFE, 0xFF). The leads 0xC0 to 0xFD start sequences of 2 to 6 bytes, as
---in the editor.
---
---The editor's second argument, `skipcc`, asks to leave composing characters out. Counting those needs the Unicode
---combining table, which the shim does not carry, so a true `skipcc` raises: refused, not guessed.
---@param text string
---@param skipcc? boolean|integer
---@return integer
function vim.fn.strchars(text, skipcc)
  if skipcc ~= nil and skipcc ~= 0 and skipcc ~= false then
    error("vim.fn.strchars: skipcc is not supported by the standalone shim", 2)
  end
  -- plain ASCII: one byte, one character
  if not text:find("[\128-\255]") then
    return #text
  end
  local count, i, len = 0, 1, #text
  while i <= len do
    local byte = text:byte(i)
    local size = 1
    -- the editor's length table: the leads 0xC0 to 0xFD start sequences of 2 to 6 bytes, 0xFE and 0xFF none
    if byte >= 0xC0 and byte <= 0xDF then
      size = 2
    elseif byte >= 0xE0 and byte <= 0xEF then
      size = 3
    elseif byte >= 0xF0 and byte <= 0xF7 then
      size = 4
    elseif byte >= 0xF8 and byte <= 0xFB then
      size = 5
    elseif byte >= 0xFC and byte <= 0xFD then
      size = 6
    end
    if size > 1 then
      local whole = i + size - 1 <= len
      for k = i + 1, math.min(i + size - 1, len) do
        local cont = text:byte(k)
        if cont < 0x80 or cont > 0xBF then
          whole = false
        end
      end
      if not whole then
        size = 1
      end
    end
    count = count + 1
    i = i + size
  end
  return count
end

---Lower case for the letters a path on a case-folding file system is likely to hold: ASCII, Latin-1 (`Ä` to `Þ`
---but not `×`), Greek (`Α` to `Ω`), Cyrillic (`Ѐ` to `Я`) and `ẞ`. The editor folds every script Unicode knows;
---this does not, and a letter outside these stays as it is. Its one caller here (`lib.nvim.fs.normkey`'s keys,
---through `rules.settings`) builds both sides of a comparison with it, so a letter left alone still compares equal
---with itself; only two spellings of a name that differ in such a letter compare unequal, which errs toward "not the
---same folder".
---@param text string
---@return string
function vim.fn.tolower(text)
  local ascii = text:lower()
  if not ascii:find("[\195-\211\225]") then
    return ascii
  end
  local out = ascii:gsub("\195([\128-\158])", function(c)
    local b = c:byte()
    if b == 0x97 then
      return nil
    end
    return "\195" .. string.char(b + 0x20)
  end)
  -- Greek capitals U+0391..U+03A9 (not U+03A2): CE 91..A9 -> CE B1..BF, CF 80..89
  out = out:gsub("\206([\145-\169])", function(c)
    local b = c:byte()
    if b == 0xA2 then
      return nil
    end
    local lower = b + 0x20
    if lower <= 0xBF then
      return "\206" .. string.char(lower)
    end
    return "\207" .. string.char(lower - 0x40)
  end)
  -- Cyrillic U+0400..U+040F -> U+0450..U+045F (D0 80..8F -> D1 90..9F), U+0410..U+042F -> U+0430..U+044F
  out = out:gsub("\208([\128-\175])", function(c)
    local b = c:byte()
    if b <= 0x8F then
      return "\209" .. string.char(b + 0x10)
    elseif b <= 0x9F then
      return "\208" .. string.char(b + 0x20)
    end
    return "\209" .. string.char(b - 0x20)
  end)
  -- U+1E9E capital sharp s -> U+00DF
  out = out:gsub("\225\186\158", "\195\159")
  return out
end

---Whether this host's filesystem ignores case by default, which is what
---makes the editor's `glob` ignore it too: Windows, and macOS (APFS and HFS+
---default to case-insensitive). Found by CI: the first version folded case on
---Windows only, passed there and on Linux, and failed on macOS. macOS is
---recognised once with `uname`, the one portable way plain Lua has to ask.
---@type boolean|nil
local folds_case_cache
---@return boolean
local function folds_case()
  if folds_case_cache == nil then
    folds_case_cache = IS_WINDOWS
    if not IS_WINDOWS then
      local fh = io.popen("uname -s 2>/dev/null", "r")
      if fh then
        folds_case_cache = (fh:read("*a") or ""):match("^Darwin") ~= nil
        fh:close()
      end
    end
  end
  return folds_case_cache
end

-- ---------------------------------------------------------------- sha256

---The 32-bit operations SHA-256 needs, on whichever interpreter loads this file: the native operators of Lua 5.3+
---(compiled from a string, so LuaJIT -- which loads this file in `TESTS/shim_behavior_spec.lua` -- never parses them),
---else LuaJIT's `bit` (signed results, made unsigned here). Every result is an integer in `[0, 2^32)`.
---@return { band: fun(a: integer, b: integer): integer, bxor: fun(...): integer, bnot: fun(a: integer): integer, ror: fun(a: integer, n: integer): integer, shr: fun(a: integer, n: integer): integer }
local function u32_ops()
  local native = load
    and load([[
    return {
      band = function(a, b) return a & b end,
      bxor = function(a, b, c) if c then return a ~ b ~ c end return a ~ b end,
      bnot = function(a) return ~a & 0xffffffff end,
      ror = function(a, n) return ((a >> n) | (a << (32 - n))) & 0xffffffff end,
      shr = function(a, n) return a >> n end,
    }
  ]])
  if native and math.type then
    return native()
  end
  local bit = require("bit")
  local function u(x)
    return x % 4294967296
  end
  return {
    band = function(a, b)
      return u(bit.band(a, b))
    end,
    bxor = function(a, b, c)
      return u(c and bit.bxor(a, b, c) or bit.bxor(a, b))
    end,
    bnot = function(a)
      return u(bit.bnot(a))
    end,
    ror = function(a, n)
      return u(bit.ror(a, n))
    end,
    shr = function(a, n)
      return u(bit.rshift(a, n))
    end,
  }
end

local SHA256_K = {
  0x428a2f98,
  0x71374491,
  0xb5c0fbcf,
  0xe9b5dba5,
  0x3956c25b,
  0x59f111f1,
  0x923f82a4,
  0xab1c5ed5,
  0xd807aa98,
  0x12835b01,
  0x243185be,
  0x550c7dc3,
  0x72be5d74,
  0x80deb1fe,
  0x9bdc06a7,
  0xc19bf174,
  0xe49b69c1,
  0xefbe4786,
  0x0fc19dc6,
  0x240ca1cc,
  0x2de92c6f,
  0x4a7484aa,
  0x5cb0a9dc,
  0x76f988da,
  0x983e5152,
  0xa831c66d,
  0xb00327c8,
  0xbf597fc7,
  0xc6e00bf3,
  0xd5a79147,
  0x06ca6351,
  0x14292967,
  0x27b70a85,
  0x2e1b2138,
  0x4d2c6dfc,
  0x53380d13,
  0x650a7354,
  0x766a0abb,
  0x81c2c92e,
  0x92722c85,
  0xa2bfe8a1,
  0xa81a664b,
  0xc24b8b70,
  0xc76c51a3,
  0xd192e819,
  0xd6990624,
  0xf40e3585,
  0x106aa070,
  0x19a4c116,
  0x1e376c08,
  0x2748774c,
  0x34b0bcb5,
  0x391c0cb3,
  0x4ed8aa4a,
  0x5b9cca4f,
  0x682e6ff3,
  0x748f82ee,
  0x78a5636f,
  0x84c87814,
  0x8cc70208,
  0x90befffa,
  0xa4506ceb,
  0xbef9a3f7,
  0xc67178f2,
}

---`vim.fn.sha256`: the SHA-256 of a string as 64 lowercase hex digits, as the editor answers. Added for
---`rules.nvim`'s writers (`rules/accept`, `rules/waive`): the verdict store keeps the hash of the files a request
---carried, and `lib.nvim.fs.etag` versions the waivers file by it. Pure Lua (FIPS 180-4), byte by byte; the texts it
---hashes here are a list of paths and a waivers file, kilobytes, not a corpus.
---@param text string
---@return string
function vim.fn.sha256(text)
  local op = u32_ops()
  local band, bxor, bnot, ror, shr = op.band, op.bxor, op.bnot, op.ror, op.shr
  local h = {
    0x6a09e667,
    0xbb67ae85,
    0x3c6ef372,
    0xa54ff53a,
    0x510e527f,
    0x9b05688c,
    0x1f83d9ab,
    0x5be0cd19,
  }
  local len = #text
  -- the padding: 0x80, zeros up to 56 mod 64, then the length in bits as 64 bits big-endian
  local bits = len * 8
  local tail = { "\128", string.rep("\0", (55 - len) % 64) }
  local len_bytes = {}
  for i = 8, 1, -1 do
    len_bytes[i] = string.char(bits % 256)
    bits = math.floor(bits / 256)
  end
  local msg = text .. table.concat(tail) .. table.concat(len_bytes)
  local w = {}
  for block = 1, #msg, 64 do
    for i = 0, 15 do
      local b1, b2, b3, b4 = msg:byte(block + i * 4, block + i * 4 + 3)
      w[i] = ((b1 * 256 + b2) * 256 + b3) * 256 + b4
    end
    for i = 16, 63 do
      local s0 = bxor(ror(w[i - 15], 7), ror(w[i - 15], 18), shr(w[i - 15], 3))
      local s1 = bxor(ror(w[i - 2], 17), ror(w[i - 2], 19), shr(w[i - 2], 10))
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) % 4294967296
    end
    local a, b, c, d, e, f, g, hh = h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8]
    for i = 0, 63 do
      local s1 = bxor(ror(e, 6), ror(e, 11), ror(e, 25))
      local ch = bxor(band(e, f), band(bnot(e), g))
      local t1 = (hh + s1 + ch + SHA256_K[i + 1] + w[i]) % 4294967296
      local s0 = bxor(ror(a, 2), ror(a, 13), ror(a, 22))
      local maj = bxor(band(a, b), band(a, c), band(b, c))
      local t2 = (s0 + maj) % 4294967296
      hh, g, f, e, d, c, b, a = g, f, e, (d + t1) % 4294967296, c, b, a, (t1 + t2) % 4294967296
    end
    h[1], h[2], h[3], h[4] =
      (h[1] + a) % 4294967296,
      (h[2] + b) % 4294967296,
      (h[3] + c) % 4294967296,
      (h[4] + d) % 4294967296
    h[5], h[6], h[7], h[8] =
      (h[5] + e) % 4294967296,
      (h[6] + f) % 4294967296,
      (h[7] + g) % 4294967296,
      (h[8] + hh) % 4294967296
  end
  local out = {}
  for i = 1, 8 do
    out[i] = string.format("%08x", h[i])
  end
  return table.concat(out)
end

---`vim.fn.has` for the three host features a library may branch on: `win32`,
---`mac` and `unix`. Every other feature answers 0 -- this is not a Neovim, so
---`has("nvim")` and its relatives are deliberately not claimed. Added when
---`rules.nvim`'s waivers module asked `has("win32")` at load time and took the
---whole rules-engine run down with `attempt to call a nil value`.
---@param feature string
---@return integer 1 when the host has it, 0 otherwise
function vim.fn.has(feature)
  if feature == "win32" then
    return IS_WINDOWS and 1 or 0
  elseif feature == "mac" then
    return (not IS_WINDOWS and folds_case()) and 1 or 0
  elseif feature == "unix" then
    return IS_WINDOWS and 0 or 1
  end
  return 0
end

---One glob path segment as a Lua pattern: `*` and `?` stay inside a segment,
---`[abc]`/`[!abc]` are classes, everything else is literal.
---@param seg string
---@return string
local function glob_segment_pattern(seg)
  local out = {}
  local i = 1
  while i <= #seg do
    local c = seg:sub(i, i)
    local close = c == "[" and seg:find("]", i + 2, true) or nil
    if c == "*" then
      out[#out + 1] = "[^/]*"
    elseif c == "?" then
      out[#out + 1] = "[^/]"
    elseif close then
      local body = seg:sub(i + 1, close - 1):gsub("^[!^]", "^"):gsub("%%", "%%%%")
      out[#out + 1] = "[" .. body .. "]"
      i = close
    else
      out[#out + 1] = (c:gsub("%W", "%%%0"))
    end
    i = i + 1
  end
  return "^" .. table.concat(out) .. "$"
end

---`glob(pattern, nosuf, list)`, for the forms a caller here uses: `*`, `?`,
---`[...]` within a segment and `**` for any number of directory levels
---(including none). Measured against the editor on Windows, and each rule
---below is one of its findings:
---
---  * a name starting with `.` matches only a segment that starts with `.`
---    (and that one also yields `.` and `..`), so `*` and `**` skip dotfiles;
---  * matching ignores case on Windows and macOS, where the filesystem does;
---  * directories come back without a trailing separator, and so does a file;
---  * `/**` as the last segment lists everything below, not the root itself.
---  * **Differs on purpose:** `**` enters only real directories (a symlink to one
---    is listed, not entered) and at most 64 levels down. `lfs.attributes`
---    follows links, and a link to an ancestor made the walk revisit the same
---    tree until the OS link limit stopped it.
---
---**The order is not specified.** The editor sorts with the platform's file
---name comparison (case-insensitive on Windows), and nothing here depends on
---it; this returns case-folded alphabetical order, which is the same on both
---hosts and equal to the editor's on Windows.
---
---Refused, not guessed: `nosuf = true`, a pattern ending in `/` (the editor
---answers with trailing separators on *files* too), and a backslash in a
---pattern on a host where it is an escape.
---@param pattern string
---@param nosuf boolean|nil
---@param list boolean|nil Return a list instead of a newline-joined string.
---@return string[]|string
function vim.fn.glob(pattern, nosuf, list)
  if nosuf then
    error("standalone vim_shim: vim.fn.glob does not implement nosuf", 0)
  end
  if pattern:sub(-1) == "/" or (IS_WINDOWS and pattern:sub(-1) == "\\") then
    error("standalone vim_shim: vim.fn.glob does not implement a pattern ending in a separator", 0)
  end
  if not IS_WINDOWS and pattern:find("\\", 1, true) then
    error("standalone vim_shim: vim.fn.glob does not implement backslash escapes", 0)
  end

  local folded = folds_case()
  local slashed = to_slashes(pattern)
  local segments = {}
  for seg in (slashed .. "/"):gmatch("([^/]*)/") do
    segments[#segments + 1] = seg
  end

  -- The literal head (`E:`, the empty first segment of `/abs`, plain
  -- directories) is walked as a path; wildcards start at the first segment
  -- that has one.
  local base = ""
  local first = 1
  if segments[1] == "" and #segments > 1 then
    base, first = "/", 2
  elseif IS_WINDOWS and segments[1]:match("^%a:$") then
    base, first = segments[1] .. "/", 2
  end
  while first < #segments and not segments[first]:find("[*?%[]") do
    base = base .. segments[first] .. "/"
    first = first + 1
  end
  local function join(dir, name)
    if dir == "" then
      return name
    end
    return dir:sub(-1) == "/" and (dir .. name) or (dir .. "/" .. name)
  end

  local out = {}

  ---@param dir string
  ---@return string[] names
  local function entries(dir)
    local names = {}
    -- `stat` on Windows refuses a path with a trailing separator, so it is
    -- dropped for the question (but never from a bare root: `/`, `C:/`).
    local target = dir == "" and "." or dir
    local bare = target
    if #target > 1 and target:sub(-1) == "/" and not target:match("^%a:/$") then
      bare = target:sub(1, -2)
    end
    if lfs.attributes(bare, "mode") ~= "directory" then
      return names
    end
    local ok, iter_fn, dir_obj = pcall(lfs.dir, target)
    if not ok then
      return names
    end
    for name in iter_fn, dir_obj do
      names[#names + 1] = name
    end
    return names
  end

  -- `**` descends only into real directories and at most `MAX_GLOB_DEPTH`
  -- levels. `lfs.attributes` follows symlinks, so a link that points at an
  -- ancestor (`a/loop -> ..`) made the walk revisit the same tree until the
  -- operating system's link limit stopped it -- exponentially so with more
  -- than one such link. The editor bounds this too (it documents a depth limit
  -- for `**`); a symlinked directory is still *listed*, just not entered.
  local MAX_GLOB_DEPTH = 64
  local lstat = lfs.symlinkattributes or lfs.attributes
  ---@param path string
  ---@return boolean
  local function is_real_dir(path)
    return lstat(path, "mode") == "directory"
  end

  ---@param dir string
  ---@param i integer
  ---@param depth integer|nil levels already entered by `**`
  local function walk(dir, i, depth)
    depth = depth or 0
    local seg = segments[i]
    local is_last = i == #segments

    if seg == "**" then
      if depth >= MAX_GLOB_DEPTH then
        return
      end
      if is_last then
        for _, name in ipairs(entries(dir)) do
          if name:sub(1, 1) ~= "." then
            local path = join(dir, name)
            out[#out + 1] = path
            if is_real_dir(path) then
              walk(path, i, depth + 1)
            end
          end
        end
      else
        walk(dir, i + 1, depth)
        for _, name in ipairs(entries(dir)) do
          local path = join(dir, name)
          if name:sub(1, 1) ~= "." and is_real_dir(path) then
            walk(path, i, depth + 1)
          end
        end
      end
      return
    end

    if not seg:find("[*?%[]") then
      local path = join(dir, seg)
      local mode = lfs.attributes(path, "mode")
      if is_last then
        if mode then
          out[#out + 1] = path
        end
      elseif mode == "directory" then
        walk(path, i + 1, depth)
      end
      return
    end

    local want_dot = seg:sub(1, 1) == "."
    local lua_pat = glob_segment_pattern(folded and seg:lower() or seg)
    for _, name in ipairs(entries(dir)) do
      local hidden = name:sub(1, 1) == "."
      local candidate = folded and name:lower() or name
      if (not hidden or want_dot) and candidate:match(lua_pat) then
        local path = join(dir, name)
        if is_last then
          out[#out + 1] = path
        elseif lfs.attributes(path, "mode") == "directory" and name ~= "." and name ~= ".." then
          walk(path, i + 1, depth)
        end
      end
    end
  end

  walk(base, first)

  -- Sort on a precomputed lower-case key: the comparator runs O(n log n)
  -- times, and lowering both sides inside it allocated two strings per
  -- comparison -- noticeable on a `**` over a large tree.
  local keyed = {}
  for n, path in ipairs(out) do
    keyed[n] = { path:lower(), path }
  end
  table.sort(keyed, function(a, b)
    if a[1] ~= b[1] then
      return a[1] < b[1]
    end
    return a[2] < b[2]
  end)
  for n, entry in ipairs(keyed) do
    out[n] = entry[2]
  end
  if list then
    return out
  end
  return table.concat(out, "\n")
end

---Neovim's own standard directories, reimplemented rather than guessed.
---
---**Why this is here at all**, since nothing in the scan pipeline wants it:
---`runtime-analysis.nvim`'s telemetry store resolves its cache root from
---`vim.fn.stdpath("cache")` at *module load time*, so the `--api=telemetry`
---and `--api=loaded` routes cannot even `require` it without this. That is
---the only reason this exists, and the reason it must be exact: a shim that
---resolves a *different* directory than the running editor would report
---"no telemetry data" for data that is sitting on disk — silent degradation,
---the failure class this build has already paid for once.
---
---Verified against a real `nvim --headless` on this platform rather than
---read off the documentation: on Windows `cache` is `$TEMP/nvim` (not
---`%LOCALAPPDATA%`, which is the intuitive wrong answer), `data` is
---`nvim-data`, `config` is plain `nvim`. Elsewhere the XDG variables win
---when set, with the documented defaults underneath.
---
---`NVIM_APPNAME` replaces `nvim` in every directory name, and the `XDG_*`
---variables win over the defaults on Windows too -- both measured on Windows
---(`foo` -> `<Local>/foo`, `<Local>/foo-data`, `$TEMP/foo`; `XDG_DATA_HOME=D`
---gives `D/nvim-data`). There `data`, `state` and `log` carry a `-data`
---suffix; `log` is the `logs` directory below the state one (Neovim 0.13; older editors used the state directory itself).
---@param what string One of "cache"|"data"|"config"|"state"|"log".
---@return string
function vim.fn.stdpath(what)
  local function env(name, fallback)
    local v = os.getenv(name)
    return (v and v ~= "") and v or fallback
  end

  local appname = env("NVIM_APPNAME", "nvim")
  local data_name = IS_WINDOWS and (appname .. "-data") or appname

  local base
  if IS_WINDOWS then
    local local_app = env("LOCALAPPDATA", env("USERPROFILE", ".") .. "/AppData/Local")
    local temp = env("TEMP", env("TMP", local_app .. "/Temp"))
    local state = env("XDG_STATE_HOME", local_app) .. "/" .. data_name
    base = {
      cache = env("XDG_CACHE_HOME", temp) .. "/" .. appname,
      data = env("XDG_DATA_HOME", local_app) .. "/" .. data_name,
      config = env("XDG_CONFIG_HOME", local_app) .. "/" .. appname,
      -- Neovim 0.13 keeps the log in a `logs` directory below the state one (0.12: the state
      -- directory itself).
      state = state,
      log = state .. "/logs",
    }
  else
    local home = env("HOME", ".")
    local state = env("XDG_STATE_HOME", home .. "/.local/state") .. "/" .. appname
    base = {
      cache = env("XDG_CACHE_HOME", home .. "/.cache") .. "/" .. appname,
      data = env("XDG_DATA_HOME", home .. "/.local/share") .. "/" .. appname,
      config = env("XDG_CONFIG_HOME", home .. "/.config") .. "/" .. appname,
      state = state,
      log = state .. "/logs",
    }
  end

  local dir = base[what]
  if not dir then
    error("standalone vim_shim: vim.fn.stdpath does not implement " .. tostring(what), 0)
  end
  return (dir:gsub("\\", "/"))
end

---Make a path absolute, the way `:p` does for the paths this tree passes it:
---a relative one is joined onto the working directory (with `.` and `..`
---resolved, empty components kept), an absolute one is left as written, and
---a directory that exists gets a trailing separator. Measured against the
---editor, including the parts that look like bugs — an absolute path keeps its
---own slashes and only the added separator is native.
---
---`~` and a drive-relative `C:foo` are refused rather than guessed: neither is
---reached by a caller, and both have editor behaviour that differs by host.
---@param path string
---@return string
local function absolute_path(path)
  if path:sub(1, 1) == "~" then
    error('standalone vim_shim: vim.fn.fnamemodify ":p" does not expand "~"', 0)
  end
  local slashed = to_slashes(path)
  if IS_WINDOWS and slashed:match("^%a:[^/]") then
    error('standalone vim_shim: vim.fn.fnamemodify ":p" does not resolve a drive-relative path', 0)
  end

  local sep = IS_WINDOWS and "\\" or "/"
  local full
  if slashed:sub(1, 1) == "/" or (IS_WINDOWS and slashed:match("^%a:/")) then
    full = path
  else
    local parts = {}
    local cwd = to_slashes(lfs.currentdir()):gsub("/+$", "")
    for component in (slashed .. "/"):gmatch("([^/]*)/") do
      if component == ".." then
        parts[#parts] = nil
      elseif component ~= "." then
        parts[#parts + 1] = component
      end
    end
    -- A trailing separator in the input survives as an empty last component.
    full = cwd:gsub("/", sep) .. sep .. table.concat(parts, sep)
    if path == "" then
      full = cwd:gsub("/", sep)
    end
  end

  if lfs.attributes(full, "mode") == "directory" and not full:match("[/\\]$") then
    full = full .. sep
  end
  return full
end

---The `":t"` (tail/basename) and `":p"` (absolute) modifiers — the only ones
---a real call site passes.
---
---**The tail of a path that ends in a separator is empty.** This used to
---strip trailing separators first and then take the last component, which
---turns `"a/b/"` into `"b"` — a name the editor never reports for that path,
---and one that reads perfectly plausibly in a title.
---@param path string
---@param mods string
---@return string
function vim.fn.fnamemodify(path, mods)
  if mods == ":t" then
    return (to_slashes(path):match("[^/]*$")) or ""
  elseif mods == ":p" then
    return absolute_path(path)
  end
  error(
    'standalone vim_shim: vim.fn.fnamemodify only implements ":t" and ":p", got ' .. tostring(mods),
    0
  )
end

---The exit status of the last `vim.fn.system`, as in the editor.
vim.v = { shell_error = 0 }

---Run a command and return what it printed, **stderr merged into stdout** as
---the editor's `system()` does with its default `shellredir`. `cmd` is an
---argument list or a string; the list is quoted by `standalone.shell_quote`,
---which refuses what it cannot quote safely rather than quoting it wrongly.
---Sets `vim.v.shell_error`.
---
---**Needs an interpreter whose `file:close()` reports the exit status.** PUC
---Lua 5.2+ does (`true|nil, "exit", code` — measured on 5.4: 128 for a failed
---`git rev-parse`); LuaJIT and 5.1 return a bare `true` for a failure too, so
---there this raises instead of reporting a status it cannot know.
---@param cmd string|string[]
---@param input string|nil Not supported.
---@return string output
function vim.fn.system(cmd, input)
  if input ~= nil then
    error("standalone vim_shim: vim.fn.system does not implement the stdin argument", 0)
  end
  local line
  local cleanup = function() end
  if type(cmd) == "table" then
    -- The same quoting as the `--api=` routes' git runner: on Windows a git
    -- format with a `%` travels in a temporary git configuration instead of
    -- on the cmd.exe line (`standalone/git_run.lua`); any other `%` is refused.
    local built, done = require("standalone.git_run").command_line(cmd, IS_WINDOWS)
    if not built then
      error("standalone vim_shim: vim.fn.system: " .. tostring(done), 0)
    end
    ---@cast done fun()
    line, cleanup = built, done
  else
    -- As written: on Windows a program in it without a folder is looked for in
    -- the current directory first. No caller hands over a string.
    line = tostring(cmd)
  end

  -- `cmd /c` strips the first and last quote of a line that starts with one
  -- and holds more of them, which would eat the quoting of `"git" "-C" ...`
  -- and leave `git" "-C" "...` — so on Windows the whole line gets one more
  -- pair, which is the pair `cmd` removes.
  local full = line .. " 2>&1"
  if IS_WINDOWS then
    full = '"' .. full .. '"'
  end
  local fh = io.popen(full, "r")
  if not fh then
    cleanup()
    error("standalone vim_shim: vim.fn.system could not start: " .. line, 0)
  end
  local out = fh:read("*a") or ""
  local ok, how, code = fh:close()
  cleanup()
  if how == nil then
    error(
      "standalone vim_shim: vim.fn.system cannot see the exit status on this Lua ("
        .. _VERSION
        .. ")",
      0
    )
  end
  vim.v.shell_error = (ok == true) and 0 or (code or 1)
  return out
end

vim.fs = {}

---Everything before the last separator, with the three edges Neovim has and
---the old one-line pattern did not.
---
---The pattern this replaces skipped *past* a trailing separator, so
---`"a/b/"` answered `"a"` — the grandparent — and `"/a"` answered the empty
---string rather than the root. Each is a plausible-looking path, and a
---scanner that files a module under the wrong parent reports a tree nobody
---has.
---@param path string
---@return string
function vim.fs.dirname(path)
  path = to_slashes(path)
  local parent = path:match("^(.*)/[^/]*$")
  if not parent then
    return "."
  end
  -- Neovim 0.13 also drops the separators in front of the last component
  -- (`a//b` -> `a`, `/a//b` -> `/a`); 0.12 and older keep them (`a/`). The
  -- shim has no editor to ask, so it answers as the newest one does and the
  -- differential corpus names the older answer (`split` on the case). A path
  -- that is only separators stays a root: a path that starts with exactly two
  -- of them keeps `//` (POSIX leaves that one implementation-defined), any
  -- other count is `/`.
  local stripped = parent:gsub("/+$", "")
  if stripped ~= "" then
    -- three or more leading separators collapse to one (`///a/b` -> `/a`)
    parent = stripped:gsub("^///+", "/")
  elseif path:match("^//[^/]") or path:match("^//$") then
    return "//"
  else
    return "/"
  end
  if IS_WINDOWS and parent:match("^%a:$") then
    -- `C:/a` -> `C:/`, not `C:`: the drive root is a directory, the bare
    -- drive letter is a different thing entirely.
    --
    -- **Only on Windows**, and that guard was missing for one CI run. A
    -- drive letter is not a path concept on Linux, where the editor answers
    -- a plain `C:` and treats it as an ordinary directory name — so a shim
    -- applying the rule unconditionally is wrong on exactly the host the
    -- `standalone` gate actually runs on. The differential caught it on its
    -- first run in CI, which is the argument for the differential.
    return parent .. "/"
  end
  return parent
end

---The last component, as Neovim 0.12 defines it: empty for a path that ends in
---a separator, and on Windows empty for a bare drive (`C:`, `C:/`).
---@param file string|nil
---@return string|nil
function vim.fs.basename(file)
  if file == nil then
    return nil
  end
  if type(file) ~= "string" then
    error("file: expected string, got " .. type(file), 2)
  end
  if IS_WINDOWS then
    file = to_slashes(file)
    if file:match("^%w:/?$") then
      return ""
    end
  end
  return file:match("/$") and "" or file:match("[^/]*$")
end

---Partial paths joined by one `/`, as Neovim 0.12 defines it: nil and empty segments are left out, repeated slashes
---become one, on Windows backslashes become slashes. `lib.nvim.fs.find_upward_dir` joins the marker it looks for
---(`.git`) with it, and so every read of a store that is kept per project root.
---@param ... string
---@return string
function vim.fs.joinpath(...)
  local segments = {}
  for i = 1, select("#", ...) do
    local segment = select(i, ...)
    if segment and #segment > 0 then
      segments[#segments + 1] = segment
    end
  end
  return (table.concat(segments, "/"):gsub(IS_WINDOWS and "[/\\]+" or "//+", "/"))
end

---Windows prefix and body of a path, as `vim.fs` splits it: `C:/foo` ->
---`C:`, `/foo`; `//server/share/foo` -> `//server/share`, `/foo`. Ported from
---Neovim 0.12's `runtime/lua/vim/fs.lua`, not reinvented — normalising a path
---is exactly the place where a plausible rule and the real one diverge on the
---edges (UNC, device paths, a drive with no slash).
---@param path string
---@return string prefix
---@return string body
---@return boolean valid
local function split_windows_path(path)
  local prefix = ""

  local function match_to_prefix(pattern)
    local match = path:match(pattern)
    if match then
      prefix = prefix .. match
      path = path:sub(#match + 1)
    end
    return match
  end

  local function process_unc_path()
    return match_to_prefix("[^/]+/+[^/]+/+")
  end

  if match_to_prefix("^//[?.]/") then
    local device = match_to_prefix("[^/]+/+")
    if not device or (device:match("^UNC/+$") and not process_unc_path()) then
      return prefix, path, false
    end
  elseif match_to_prefix("^//") then
    if not process_unc_path() then
      return prefix, path, false
    end
  elseif path:match("^%w:") then
    prefix, path = path:sub(1, 2), path:sub(3)
  end

  local trailing_slash = prefix:match("/+$")
  if trailing_slash then
    prefix = prefix:sub(1, -1 - #trailing_slash)
    path = trailing_slash .. path
  end

  return prefix, path, true
end

---Resolve `.` and `..` in a `/`-separated path and drop empty components.
---`..` that would climb above a relative start is kept.
---@param path string
---@return string
local function path_resolve_dot(path)
  local is_absolute = path:sub(1, 1) == "/"
  local out = {}
  for component in (path .. "/"):gmatch("([^/]*)/") do
    if component == "." or component == "" then -- luacheck: ignore 542
      -- skipped
    elseif component == ".." then
      if #out > 0 and out[#out] ~= ".." then
        out[#out] = nil
      elseif is_absolute then -- luacheck: ignore 542
        -- at the root: nothing to climb
      else
        out[#out + 1] = component
      end
    else
      out[#out + 1] = component
    end
  end
  return (is_absolute and "/" or "") .. table.concat(out, "/")
end

---Normalise a path: `~` and `$VAR` expanded, `\` folded to `/` on Windows,
---`.`/`..` resolved, a double slash at the start preserved. Ported from
---Neovim 0.12; see `split_windows_path` for why.
---@param path string
---@param opts { expand_env?: boolean, win?: boolean }|nil
---@return string
function vim.fs.normalize(path, opts)
  opts = opts or {}
  if type(path) ~= "string" then
    error("path: expected string, got " .. type(path), 2)
  end

  local win = opts.win
  if win == nil then
    win = IS_WINDOWS
  end
  local sep = win and "\\" or "/"

  if path == "" then
    return ""
  end

  if path:sub(1, 1) == "~" then
    local home = vim.uv.os_homedir() or "~"
    if home:sub(-1) == sep then
      home = home:sub(1, -2)
    end
    path = home .. path:sub(2)
  end

  if opts.expand_env == nil or opts.expand_env then
    path = path:gsub("%$([%w_]+)", vim.uv.os_getenv)
  end

  if win then
    path = path:gsub("\\", "/")
  end

  local double_slash = path:sub(1, 2) == "//" and path:sub(1, 3) ~= "///"

  local prefix = ""
  if win then
    local valid
    prefix, path, valid = split_windows_path(path)
    if not valid then
      return prefix .. path
    end
    prefix = prefix:gsub("^%a:", string.upper):gsub("/+", "/")
  end

  path = path_resolve_dot(path)
  path = (double_slash and "/" or "") .. prefix .. path
  if path == "" then
    path = "."
  end
  return path
end

-- ------------------------------------------------------------------ links

-- **A directory entry is reported as what it is, not as what it leads to.**
-- Neovim's `uv.fs_scandir_next` and `vim.fs.dir` have always said `"link"`
-- for a symlink or junction, and the shim used to answer with the *target's*
-- type instead -- by calling `lfs.attributes`, which follows. Two things went
-- wrong with that. A listing of a cloned repository opened every link in it
-- just to name its type, and on Windows opening a link to `\\host\share\x`
-- makes the machine contact that host (a stall, and an NTLM negotiation) before
-- any caller can look at the answer. And the standalone build disagreed with
-- the editor about what a directory holds, which is the class of difference
-- `TESTS/shim_behavior_spec.lua` exists to keep out.
--
-- `lfs.symlinkattributes` is the lstat. It does not exist as one on Windows
-- (there it is `lfs.attributes` under another name), so the question is put
-- to `cmd.exe` instead -- see `standalone/win_links.lua` for what is asked and
-- why the answer is only trusted where it is exact.

---What `dir /a:l` said about each directory, kept for the run. A directory is
---listed once however many of its entries are asked about; `false` records a
---listing that failed, so a failure is reported once and not once per entry.
---@type table<string, Standalone.WinLinks.Census|false>
local win_census = {}

---@param path string
---@return string dir
---@return string name
local function split_parent(path)
  local slashed = (to_slashes(path):gsub("/+$", ""))
  local dir, name = slashed:match("^(.*)/([^/]+)$")
  if not dir then
    return ".", slashed
  end
  if dir == "" then
    return "/", name
  end
  if IS_WINDOWS and dir:match("^%a:$") then
    -- `C:` is "the current directory on drive C"; the drive's root is `C:/`.
    return dir .. "/", name
  end
  return dir, name
end

---The key a directory's census is kept under: the path as the file system
---compares it.
---@param dir string
---@return string
local function census_key(dir)
  return (to_slashes(dir):gsub("/+$", "")):lower()
end

---The census already taken of `dir`, if it was a good one. A census is only
---ever taken of a directory that could be entered, so having one also answers
---whether `dir` is there.
---@param dir string
---@return Standalone.WinLinks.Census?
local function cached_census(dir)
  return win_census[census_key(dir)] or nil
end

---Is `path` a network or device path (`//host/share`, `//?/C:`)? `cmd.exe`
---does not start there: it says so and runs in the Windows directory instead,
---and the listing of that is a clean one that reads as "no links here".
---@param path string
---@return boolean
local function on_network(path)
  return to_slashes(path):sub(1, 2) == "//"
end

---Run `command` through `cmd.exe` with `dir` as its working directory, and
---what it wrote to stdout, or `nil` and why it was not run.
---
---The working directory is changed for the length of the command rather than
---the path being put on the command line: nothing in a path can then be
---mistaken for `cmd.exe` syntax (`%`, `&`, `^`, a quote), and no path has to
---be quoted in a language with no reliable way to do it.
---
---For that reason `command` holds words of `cmd.exe` itself only (`dir`, `set`,
---`echo`, `cd`, `pushd`, `popd`): a program would be looked for in `dir` first.
---@param dir string
---@param command string
---@return string? text
---@return string? why
local function run_in(dir, command)
  local no_cmd = "cmd.exe cannot start in a network or device path"
  if on_network(dir) then
    -- Not even entered.
    return nil, no_cmd
  end
  local previous = lfs.currentdir()
  if not previous or not lfs.chdir(dir) then
    return nil, "it cannot be entered"
  end
  -- A relative `dir` (`docmap .` keeps the root as `.`) says nothing about
  -- where it leads, so where the process now stands is what is asked.
  if on_network(lfs.currentdir() or "//") then
    lfs.chdir(previous)
    return nil, no_cmd
  end
  local pipe = io.popen(command, "r")
  local text = pipe and pipe:read("*a") or ""
  if pipe then
    pipe:close()
  end
  lfs.chdir(previous)
  return text
end

---Tell `census` which names `dir` holds when it lists a link (see
---`win_links.note_names`): one line may be read by two names, a real
---directory `evil` beside a link ` evil`. `false` when they cannot be listed.
---@param census Standalone.WinLinks.Census
---@param dir string
---@return boolean
local function with_names(census, dir)
  if #census.links == 0 then
    return true
  end
  local names = {}
  local listed = pcall(function()
    for name in lfs.dir(dir) do
      if name ~= "." and name ~= ".." then
        names[#names + 1] = name
      end
    end
  end)
  if listed then
    win_links.note_names(census, names)
  end
  return listed
end

---How many directories below one that had to be listed on its own are listed
---ahead in batches, before the walk asks for them. Bounds the work spent on a
---subtree the caller never enters (`.git`, `node_modules`).
local MAX_PREFETCH = 1024

---How long a batch command may grow. `cmd.exe` takes 8191 characters.
local MAX_COMMAND = 7000

---A value that is new for every run, so that no file of the repository can
---print a batch mark (see `win_links.batch_mark`).
local batch_nonce = ("%x%x%s"):format(
  os.time(),
  math.floor(os.clock() * 1e6),
  (tostring({}):match("(%x+)$") or "")
)

---Directories a batch was asked to list and did not, by `census_key`: they
---are listed on their own when they are asked about, never batched again.
---@type table<string, true>
local batch_tried = {}

---Directories whose subdirectories have been listed ahead, by `census_key`.
---@type table<string, true>
local swept = {}

---Directories a caller has iterated (`vim.fs.dir`, `uv.fs_scandir`), by
---`census_key`. Only below these is anything listed ahead: having the census
---of a directory does not say that somebody walks it, a single `uv.fs_lstat`
---or `uv.fs_realpath` takes one of every ancestor it asks about.
---@type table<string, true>
local walked = {}

---Does `dir` hold anything? An empty directory is never asked about: the
---walk finds no entry of it to classify.
---@param dir string
---@return boolean
local function holds_entries(dir)
  local found = false
  pcall(function()
    for name in lfs.dir(dir) do
      if name ~= "." and name ~= ".." then
        found = true
        return
      end
    end
  end)
  return found
end

---The subdirectories of `path` that a batch can list: not a link by
---`census`, not answered yet, a directory that holds something, and a name a
---batch can carry.
---@param path string
---@param rel string `path` relative to the batch's start, `\`-separated; `""` for the start itself.
---@param census Standalone.WinLinks.Census
---@param into { path: string, rel: string }[]
local function batchable_subdirs(path, rel, census, into)
  local stem = (to_slashes(path):gsub("/+$", ""))
  pcall(function()
    for name in lfs.dir(path) do
      local child = stem .. "/" .. name
      if
        name ~= "."
        and name ~= ".."
        and win_links.batchable(name)
        and not win_links.find(census, name)
        and win_census[census_key(child)] == nil
        and not batch_tried[census_key(child)]
        and lfs.attributes(child, "mode") == "directory"
        and holds_entries(child)
      then
        into[#into + 1] = { path = child, rel = rel == "" and name or rel .. "\\" .. name }
      end
    end
  end)
end

---List ahead the directories below `dir`, level by level, in batches of one
---`cmd.exe` each (see `win_links.batch_command`), up to `MAX_PREFETCH` of
---them. Only good listings are kept; a directory a batch did not list is
---asked about on its own when the walk gets there, as before.
---
---Done once per directory: a second sweep would only meet what the first
---could not list, and would read the whole directory again to find it.
---
---Only ever for a directory that is walked (see `windows_census`).
---@param dir string A directory that has been listed.
---@param census Standalone.WinLinks.Census Its listing.
local function prefetch_below(dir, census)
  if swept[census_key(dir)] then
    return
  end
  swept[census_key(dir)] = true
  local level = {}
  batchable_subdirs(dir, "", census, level)
  local budget = MAX_PREFETCH
  while #level > 0 and budget > 0 do
    local next_level = {}
    local i = 1
    while i <= #level and budget > 0 do
      local batch, rels, length = {}, {}, 0
      while i <= #level and budget > 0 do
        local piece = #win_links.batch_piece(level[i].rel, batch_nonce, #rels + 1) + 3
        if length + piece > MAX_COMMAND and #rels > 0 then
          break
        end
        if piece <= MAX_COMMAND then
          batch[#batch + 1] = level[i]
          rels[#rels + 1] = level[i].rel
          length = length + piece
          budget = budget - 1
        end
        i = i + 1
      end
      local text = #rels > 0 and run_in(dir, win_links.batch_command(rels, batch_nonce))
      local listed = text and win_links.parse_batch(text, rels, batch_nonce) or {}
      for n, entry in ipairs(batch) do
        local found = listed[n]
        if found and with_names(found, entry.path) then
          win_census[census_key(entry.path)] = found
          batchable_subdirs(entry.path, entry.rel, found, next_level)
        else
          batch_tried[census_key(entry.path)] = true
        end
      end
    end
    level = next_level
  end
end

---The links directly inside `dir` on Windows, or `nil` and why.
---
---Listed from inside `dir` (see `run_in`). `DIRCMD` is cleared because it
---presets `dir`'s switches for the whole machine, and `/b` among them removes
---the very labels this reads. For a caller that iterates `dir` (`walking`), a
---good listing also lists the directories below ahead, in batches (see
---`prefetch_below`), so the walk that follows finds them answered instead of
---starting a process for each.
---
---A question about one entry (`uv.fs_lstat`, `uv.fs_readlink`, and
---`uv.fs_realpath`, which asks one per ancestor) lists `dir` and nothing else.
---Listing ahead there is up to `MAX_PREFETCH` directories of work for nothing,
---in folders the caller never named: `lstat` of `<vault>/.rules.json` listed the
---neighbours of the vault (5 to 10 s per `rules/*` route), `realpath` below
---`C:/Program Files (x86)` took over 60 s on a GitHub Windows runner.
---
---Pessimistic on failure: the caller treats an entry it cannot classify as a
---link, which is not followed.
---@param dir string
---@param walking boolean Whether the caller iterates `dir`.
---@return Standalone.WinLinks.Census? census
---@return string? err
local function windows_census(dir, walking)
  local key = census_key(dir)
  if walking then
    walked[key] = true
  end
  local cached = win_census[key]
  if cached ~= nil then
    if cached == false then
      return nil, "the listing of this directory failed earlier"
    end
    return cached
  end

  ---@param why string
  ---@return nil
  ---@return string
  local function fail(why)
    win_census[key] = false
    io.stderr:write(
      ("docmap: cannot tell which entries of %s are links (%s); none of them is followed\n"):format(
        dir,
        why
      )
    )
    return nil, why
  end

  if not win_links then
    return fail("standalone.win_links is not available")
  end
  -- Below a directory that is being walked, the directories beside this one
  -- are likely to be asked about next: list them all in one batch (and what
  -- lies below them) rather than this one alone. This is what keeps a walk
  -- cheap once a batch run has stopped at `MAX_PREFETCH`. A parent that was
  -- only listed says nothing of the kind: the root of a walk lies beside
  -- folders nobody asked about.
  local parent = split_parent(dir)
  local parent_key = census_key(parent)
  local parent_census = walking
    and parent_key ~= key
    and walked[parent_key]
    and cached_census(parent)
  if parent_census then
    prefetch_below(parent, parent_census)
    if win_census[key] then
      return win_census[key]
    end
  end
  local text, why = run_in(dir, 'set "DIRCMD=" & dir /a:l 2>nul & echo ' .. win_links.END_MARK)
  if not text then
    return fail(why)
  end

  local census = win_links.parse(text)
  if not census.complete then
    return fail("cmd.exe did not answer")
  end
  if not with_names(census, dir) then
    return fail("its entries cannot be listed")
  end
  win_census[key] = census
  if walking then
    prefetch_below(dir, census)
  end
  return census
end

---`lfs.attributes` that does not follow the entry itself, where `lfs` can do
---that. Not on Windows: there `symlinkattributes` is `attributes` renamed.
local entry_mode = (not IS_WINDOWS and lfs.symlinkattributes) or lfs.attributes

---The type of `dir/name` the way a directory listing reports it: `"link"` for
---a symlink or a junction, whatever it points at, and the entry's own type
---otherwise. Never opens a link.
---@param dir string
---@param name string
---@return string?
local function entry_type(dir, name)
  if IS_WINDOWS then
    local census = windows_census(dir, true)
    if not census or win_links.find(census, name) then
      return "link"
    end
    return lfs.attributes(dir .. "/" .. name, "mode")
  end
  return entry_mode(dir .. "/" .. name, "mode")
end

---`lfs.dir`, in the order libuv lists a directory. On a POSIX system libuv's
---`scandir` sorts the names byte-wise (`strcmp`), and `vim.fs.dir`, `fs_scandir`
---and everything built on them (`vim.fs.find` with a `limit`) answer in that
---order; `readdir` order is whatever the file system keeps. On Windows libuv
---does not sort and neither does this: both list in the file system's order.
---Found by the `fs.find` corpus on Linux CI, where the first two matches of a
---search came back different from the editor's.
---@param dir string
---@return function iter
---@return any state
local function ordered_dir(dir)
  local iter_fn, dir_obj = lfs.dir(dir)
  if IS_WINDOWS then
    return iter_fn, dir_obj
  end
  local names = {}
  for name in iter_fn, dir_obj do
    names[#names + 1] = name
  end
  table.sort(names)
  local i = 0
  return function()
    i = i + 1
    return names[i]
  end, nil
end

---Directory iterator shaped like `vim.fs.dir`: `for name, type in
---vim.fs.dir(dir) do ... end`, `type` one of the `uv` dirent strings this
---codebase actually branches on (`"directory"`/`"file"`/`"link"`; anything
---else is never distinguished by a real call site, checked).
---@param dir string
---@return fun(): string?, string?
function vim.fs.dir(dir)
  local ok, iter_fn, dir_obj = pcall(ordered_dir, dir)
  if not ok then
    return function()
      return nil
    end
  end
  return function()
    local name = iter_fn(dir_obj)
    while name == "." or name == ".." do
      name = iter_fn(dir_obj)
    end
    if not name then
      return nil
    end
    return name, entry_type(dir, name)
  end
end

---`vim.fs.find`, the downward search only: ported from Neovim 0.12's `runtime/lua/vim/fs.lua` (breadth first, in
---the order `vim.fs.dir` lists, `limit` default 1, `type`, `stop`, `follow`). `upward = true` raises rather than
---answering something else. Added because the real rulesets' predicates walk a project with it (`NEW-48`, `NEW-49`,
---`NEW-56`, `NEW-57` of the Lua ruleset) and reported `error` under this shim where the editor passed them.
---@param names string|string[]|fun(name: string, path: string): boolean
---@param opts table|nil
---@return string[]
function vim.fs.find(names, opts)
  opts = opts or {}
  if opts.upward then
    error("standalone vim_shim: vim.fs.find does not implement upward = true", 2)
  end
  if type(names) == "string" then
    names = { names }
  end
  local path = opts.path or lfs.currentdir()
  local stop = opts.stop
  local limit = opts.limit or 1
  local matches = {}
  local function add(match)
    matches[#matches + 1] = vim.fs.normalize(match)
    if #matches == limit then
      return true
    end
  end
  local function join(dir, name)
    return ((dir .. "/" .. name):gsub("//+", "/"))
  end
  local dirs = { path }
  while #dirs > 0 do
    local dir = table.remove(dirs, 1)
    if stop and dir == stop then
      break
    end
    for other, type_ in vim.fs.dir(dir) do
      local f = join(dir, other)
      if type(names) == "function" then
        if (not opts.type or opts.type == type_) and names(other, dir) then
          if add(f) then
            return matches
          end
        end
      else
        for _, name in ipairs(names) do
          if name == other and (not opts.type or opts.type == type_) then
            if add(f) then
              return matches
            end
          end
        end
      end
      if
        type_ == "directory"
        or (type_ == "link" and opts.follow and lfs.attributes(f, "mode") == "directory")
      then
        dirs[#dirs + 1] = f
      end
    end
  end
  return matches
end

-- ------------------------------------------------------------ uv / loop

local uv = {}

---The stat fields beside `type` that a caller here reads, asked for on first use and then kept: `ino` and
---`dev` (`lib.nvim.fs.read_bounded` compares them), `size` (the same module's limit) and `mtime` as `{ sec, nsec }`
---(`rules.contract`'s cache signature). `lfs` knows whole seconds only, so `nsec` is always 0. And `mode`, the way
---libuv answers it (the type bits and the permission bits, `rwxr-xr-x` from `lfs`): `lib.nvim.fs.write.atomic`
---reads the permissions of the file it replaces (`mode % 4096`).
---@param path string
---@param stat table
---@param key string
---@return any
local function lazy_stat_field(path, stat, key)
  local value
  if key == "ino" or key == "dev" or key == "size" then
    value = lfs.attributes(path, key)
  elseif key == "mtime" then
    local sec = lfs.attributes(path, "modification")
    value = sec and { sec = sec, nsec = 0 } or nil
  elseif key == "mode" then
    local perms = lfs.attributes(path, "permissions")
    if not perms then
      return nil
    end
    -- libuv on Windows derives the bits from the read-only attribute and never sets an execute bit (a folder is
    -- `0666`); `lfs` says `rwx` there. Measured against the editor on both systems.
    local bits = 0
    for i = 1, 9 do
      local set = perms:sub(i, i) ~= "-" and not (IS_WINDOWS and i % 3 == 0)
      bits = bits * 2 + (set and 1 or 0)
    end
    local type_bits = { file = 0x8000, directory = 0x4000, link = 0xA000 }
    value = (type_bits[stat.type] or 0) + bits
  else
    return nil
  end
  rawset(stat, key, value)
  return value
end

---`type`, and `ino` and `dev` where the platform has them: `core/safe_fs.lua` tells two spellings of a root apart by
---them (does the disk fold case?), and without the numbers two sibling roots that differ only in case would read as one.
---`size` and `mtime` come the same lazy way (`lazy_stat_field`).
---@param path string
---@return { type: string, ino: integer?, dev: integer?, size: integer?, mtime: { sec: integer, nsec: integer }? }|nil
function uv.fs_stat(path)
  local mode = lfs.attributes(path, "mode")
  if not mode then
    return nil
  end
  return setmetatable({ type = mode }, {
    __index = function(stat, key)
      return lazy_stat_field(path, stat, key)
    end,
  })
end

---The open flags `lib.nvim.fs.read_bounded` adds up: `O_RDONLY` only. `O_NONBLOCK` is left out on purpose, as
---libuv leaves it out on Windows; a caller adds `(c.O_NONBLOCK or 0)` and gets a plain read-only open, which is all
---`fs_open` below implements.
uv.constants = { O_RDONLY = 0 }

---Whether a file system has permission bits, asked of a path that exists on it. Windows has none, and the file system
---of a VM in a browser names none (its `lfs` has no `permissions`) and has no shell either, so a mode is left out
---there. Not a question to `os.execute()`: the VM says it has a shell when it runs under Node, and raises past `pcall`
---when it is given a command. Where there are bits and the shell is missing, setting them fails as any other failure.
---@param path string
---@return boolean
local function has_mode_bits(path)
  return not IS_WINDOWS and lfs.attributes(path, "permissions") ~= nil
end

---Run a POSIX shell line; its output is dropped.
---@param line string
---@return boolean ok
local function sh(line)
  -- true|nil since Lua 5.2, the exit status itself before
  local status = os.execute(line .. " 2>/dev/null")
  return status == true or status == 0
end

---One path of a POSIX shell line. Single quotes, in which nothing is special but the quote itself: unlike
---`standalone.shell_quote` this refuses no path, since a name with a `$` can be written like any other. A name that
---starts with `-` is no option of the command (`--` after a mode is a file name to the chmod of macOS).
---@param path string
---@return string
local function sh_path(path)
  if path:sub(1, 1) == "-" then
    path = "./" .. path
  end
  return "'" .. path:gsub("'", "'\\''") .. "'"
end

---The start of a shell line that creates something with `mode`: the umask, and with it every bit `mode` does not
---have. What the line then creates never exists with more rights than asked for, as with `open(2)` and `mkdir(2)`.
---@param mode integer
---@return string
local function sh_umask(mode)
  return ("umask $(printf %%o $(( $(umask) | 0%o ))) && "):format(511 - mode % 512)
end

---Create `path` empty with the permission bits `mode`, less the umask.
---@param path string
---@param mode integer
---@return boolean ok
local function create_file(path, mode)
  local arg = sh_path(path)
  local line = sh_umask(mode) .. ": > " .. arg
  -- a redirection never makes a file executable
  local x = mode % 2 + math.floor(mode / 8) % 2 * 8 + math.floor(mode / 64) % 2 * 64
  if x > 0 then
    line = line .. (" && chmod $(printf %%o $(( 0%o & ~$(umask) ))) "):format(mode % 512) .. arg
  end
  return sh(line)
end

---Open a file for writing (`"w"`: create or truncate; `"wx"`: create, refusing a name that exists), as a handle
---`fs_write`, `fs_fsync` and `fs_close` take. Added for `rules.nvim`'s writers (`lib.nvim.fs.write.atomic`, the lock
---of `lib.nvim.fs.with_lock`).
---
---**`wx` is not atomic here.** Plain Lua has no `O_EXCL`: the name is looked at (`fs_lstat`, so a link counts as
---there, as with `O_EXCL`) and then created. Two processes that create the same name within that gap both succeed.
---Its users here are a lock file and a temp name with a per-process number in it; the writers behind them re-read
---the file before writing (`rules.engine.verdicts.accept`) or hold an etag (`rules.waiver_ops`), so the gap can
---lose a race, not a write that was checked.
---
---`mode` holds for a file this creates, less the umask, as with `open(2)`; plain Lua cannot say it, so a shell creates
---the file (one process for each new file whose mode is not 0666). A mode without write permission for the owner
---fails here, where libuv still gives a handle.
---@param path string
---@param flags "w"|"wx"
---@param mode integer|nil
---@return table|nil fd
---@return string|nil err
---@return string|nil code
local function open_for_writing(path, flags, mode)
  if flags == "wx" and uv.fs_lstat(path) then
    return nil, "EEXIST: file already exists: " .. path, "EEXIST"
  end
  local dir = split_parent(path)
  if lfs.attributes(dir, "mode") ~= "directory" then
    return nil, "ENOENT: no such file or directory: " .. path, "ENOENT"
  end
  if lfs.attributes(path, "mode") == "directory" then
    return nil, "EISDIR: illegal operation on a directory: " .. path, "EISDIR"
  end
  -- `io.open` asks for 0666, less the umask
  local made = mode == nil
    or mode % 512 == 438
    or lfs.attributes(path, "mode") ~= nil
    or not has_mode_bits(dir)
    or create_file(path, mode --[[@as integer]])
  local fh = made and io.open(path, "wb")
  if not fh then
    return nil, "EACCES: permission denied: " .. path, "EACCES"
  end
  return { fh = fh, path = path, writable = true }
end

---Write `data` at `offset` (from the start when given) of a handle opened for writing.
---@param fd table
---@param data string
---@param offset integer|nil
---@return integer|nil written
---@return string|nil err
---@return string|nil code
function uv.fs_write(fd, data, offset)
  if type(fd) ~= "table" or not fd.fh or not fd.writable then
    return nil, "EBADF: bad file descriptor", "EBADF"
  end
  if offset and offset >= 0 then
    fd.fh:seek("set", offset)
  end
  local ok, err = fd.fh:write(data)
  if not ok then
    return nil, "EIO: " .. tostring(err), "EIO"
  end
  return #data
end

---Set the permission bits of an open file, by the path it was opened by. `lib.nvim.fs.write.atomic` gives the new file
---the mode of the one it replaces with this, so a private file stays private. Where there are no such bits (Windows,
---`has_mode_bits`) it changes nothing and says so.
---@param fd table
---@param mode integer
---@return boolean|nil
---@return string|nil err
---@return string|nil code
function uv.fs_fchmod(fd, mode)
  if type(fd) ~= "table" or not fd.fh then
    return nil, "EBADF: bad file descriptor", "EBADF"
  end
  if not has_mode_bits(fd.path) then
    return nil, "ENOTSUP: no permission bits here: " .. fd.path, "ENOTSUP"
  end
  if not sh(("chmod %o "):format(mode % 4096) .. sh_path(fd.path)) then
    return nil, "EPERM: operation not permitted: " .. fd.path, "EPERM"
  end
  return true
end

---Hand the bytes of a handle to the operating system. **Not an `fsync`**: plain Lua has `flush` only, so the bytes
---reach the OS's cache, not necessarily the disk. `lib.nvim.fs.write.atomic` calls it best-effort and still renames
---a complete temp file; what a crash of the machine (not of this process) between the two leaves is the OS's.
---@param fd table
---@return boolean|nil
function uv.fs_fsync(fd)
  if type(fd) ~= "table" or not fd.fh then
    return nil, "EBADF: bad file descriptor", "EBADF"
  end
  fd.fh:flush()
  return true
end

---Delete a file.
---@param path string
---@return boolean|nil ok
---@return string|nil err
---@return string|nil code
function uv.fs_unlink(path)
  if not uv.fs_lstat(path) then
    return nil, "ENOENT: no such file or directory: " .. path, "ENOENT"
  end
  local ok, err = os.remove(path)
  if not ok then
    return nil, "EPERM: " .. tostring(err), "EPERM"
  end
  return true
end

---Set the access and modification time of `path` (seconds since the epoch), as libuv does.
---@param path string
---@param atime number
---@param mtime number
---@return boolean|nil ok
---@return string|nil err
---@return string|nil code
function uv.fs_utime(path, atime, mtime)
  if not lfs.attributes(path, "mode") then
    return nil, "ENOENT: no such file or directory: " .. path, "ENOENT"
  end
  local ok, err = lfs.touch(path, atime, mtime)
  if not ok then
    return nil, "EPERM: " .. tostring(err), "EPERM"
  end
  return true
end

---Rename `src` to `dst`, replacing a file at `dst`, as libuv does. On POSIX `os.rename` is `rename(2)`: atomic. On
---Windows it is `MoveFile`, which refuses an existing target; there the old file is first renamed aside (a name with
---a per-process number), the new one takes its name, and the old one is deleted -- or put back when the second step
---fails. **Not atomic on Windows**: between the two renames the name does not exist (the bytes do, beside it), so a
---reader in that gap finds no file, and a crash in it leaves the old file under the aside name.
---@param src string
---@param dst string
---@return boolean|nil ok
---@return string|nil err
---@return string|nil code
function uv.fs_rename(src, dst)
  local ok, err = os.rename(src, dst)
  if ok then
    return true
  end
  if not (IS_WINDOWS and lfs.attributes(src, "mode") and lfs.attributes(dst, "mode") == "file") then
    return nil, "EPERM: " .. tostring(err), "EPERM"
  end
  local aside = ("%s.replaced.%d"):format(dst, uv.os_getpid())
  local moved, move_err = os.rename(dst, aside)
  if not moved then
    return nil, "EPERM: " .. tostring(move_err), "EPERM"
  end
  local placed, place_err = os.rename(src, dst)
  if not placed then
    os.rename(aside, dst)
    return nil, "EPERM: " .. tostring(place_err), "EPERM"
  end
  os.remove(aside)
  return true
end

---Open a file for reading, as a handle `fs_fstat`, `fs_read` and `fs_close` take. Read-only: any other flag raises
---instead of opening something the caller did not ask for. A directory is refused the way libuv refuses it
---(`EISDIR`), because `io.open` opens one on some platforms and the read then fails somewhere else.
---@param path string
---@param flags integer|string
---@param mode integer The permission bits of a file this creates (`open_for_writing`).
---@return table|nil fd
---@return string|nil err
---@return string|nil code
function uv.fs_open(path, flags, mode)
  if flags == "w" or flags == "wx" then
    return open_for_writing(path, flags, mode)
  end
  if flags ~= 0 and flags ~= "r" then
    error(
      "standalone vim_shim: vim.uv.fs_open opens read-only, w or wx, got " .. tostring(flags),
      2
    )
  end
  local kind = lfs.attributes(path, "mode")
  if not kind then
    return nil, "ENOENT: no such file or directory: " .. path, "ENOENT"
  end
  if kind == "directory" then
    return nil, "EISDIR: illegal operation on a directory: " .. path, "EISDIR"
  end
  local fh = io.open(path, "rb")
  if not fh then
    return nil, "EACCES: permission denied: " .. path, "EACCES"
  end
  return { fh = fh, path = path }
end

---The stat of an open handle. `lfs` has no `fstat`, so this stats the path the handle was opened by: the same
---answer unless the file was swapped in between, which is the one case `read_bounded`'s identity check exists for
---and which this cannot see (disclosed here rather than claimed).
---@param fd table
---@return table|nil
function uv.fs_fstat(fd)
  if type(fd) ~= "table" or not fd.fh then
    return nil, "EBADF: bad file descriptor", "EBADF"
  end
  return uv.fs_stat(fd.path)
end

---Read up to `size` bytes at `offset`; `""` at the end of the file, as libuv answers.
---@param fd table
---@param size integer
---@param offset integer|nil
---@return string|nil data
---@return string|nil err
function uv.fs_read(fd, size, offset)
  if type(fd) ~= "table" or not fd.fh then
    return nil, "EBADF: bad file descriptor", "EBADF"
  end
  if offset and offset >= 0 then
    fd.fh:seek("set", offset)
  end
  return fd.fh:read(size) or ""
end

---@param fd table
---@return boolean|nil
function uv.fs_close(fd)
  if type(fd) ~= "table" or not fd.fh then
    return nil, "EBADF: bad file descriptor", "EBADF"
  end
  fd.fh:close()
  fd.fh = nil
  return true
end

---@param dir string
---@return table|nil handle
function uv.fs_scandir(dir)
  -- Asked first rather than inferred from `lfs.dir` raising: LuaFileSystem
  -- 1.8 raises on a directory it cannot open, 1.9 hands back an iterator that
  -- fails on first use. A shim whose answer depends on which rock is
  -- installed is the failure class the differential exists for, and it was
  -- found by it.
  if lfs.attributes(dir, "mode") ~= "directory" then
    return nil
  end
  local ok, iter_fn, dir_obj = pcall(ordered_dir, dir)
  if not ok then
    return nil
  end
  return { iter = iter_fn, obj = dir_obj, dir = dir }
end

---@param handle table
---@return string|nil name
---@return string|nil type
function uv.fs_scandir_next(handle)
  local name = handle.iter(handle.obj)
  while name == "." or name == ".." do
    name = handle.iter(handle.obj)
  end
  if not name then
    return nil
  end
  return name, entry_type(handle.dir, name)
end

---`lstat`: the entry itself, and `"link"` for a symlink or a junction.
---
---The parent directory is followed, as it is by the real call -- a caller
---that has not checked it is not a link has not asked a safe question. `type`
---is filled in (all `core/safe_fs.lua` reads); for an entry that is not a link,
---`size`, `mtime`, `ino` and `dev` are read on first use, as by `fs_stat`.
---@param path string
---@return { type: string }|nil
---@return string? err
---@return string? code `"ENOENT"` when the entry is not there.
function uv.fs_lstat(path)
  local dir, name = split_parent(path)
  local missing = "ENOENT: no such file or directory: " .. path
  if IS_WINDOWS then
    -- A missing parent is a missing entry, and is settled before a process is
    -- started to list a directory that is not there. A directory that has
    -- been listed was there, and is not asked about again for every entry.
    if not cached_census(dir) and lfs.attributes(dir, "mode") ~= "directory" then
      return nil, missing, "ENOENT"
    end
    local census, err = windows_census(dir, false)
    if not census then
      return nil, "EIO: cannot tell whether " .. path .. " is a link: " .. tostring(err), "EIO"
    end
    if win_links.find(census, name) then
      return { type = "link" }
    end
  end
  local mode = entry_mode(path, "mode")
  if not mode then
    return nil, missing, "ENOENT"
  end
  if mode == "link" then
    return { type = "link" }
  end
  -- The entry is not a link here, so its own stat is the followed one: `size`, `mtime`, `ino` and `dev` the same
  -- lazy way as `fs_stat` (`read_bounded` with `follow_symlinks = false` reads `size` off this).
  return setmetatable({ type = mode }, {
    __index = function(stat, key)
      return lazy_stat_field(path, stat, key)
    end,
  })
end

---Where a link points, as the link says it -- not resolved, not checked.
---@param path string
---@return string? target
---@return string? err
---@return string? code
function uv.fs_readlink(path)
  local not_a_link = "EINVAL: invalid argument: " .. path
  if IS_WINDOWS then
    local dir, name = split_parent(path)
    local census, err = windows_census(dir, false)
    if not census then
      return nil, "EIO: cannot read " .. path .. ": " .. tostring(err), "EIO"
    end
    local hit = win_links.find(census, name)
    if not hit then
      return nil, not_a_link, "EINVAL"
    end
    if not hit.target or hit.target == "" then
      return nil, "EIO: the target of " .. path .. " is not readable", "EIO"
    end
    return hit.target
  end
  local target = lfs.symlinkattributes and lfs.symlinkattributes(path, "target")
  if not target then
    return nil, not_a_link, "EINVAL"
  end
  return target
end

---The name `dir` lists for `name`, compared without case: the spelling on disk, which is what the editor's
---`fs_realpath` reports on a file system that folds case (`e:/REPOS` comes back as `E:\repos`). `nil` when the
---listing has no such entry -- an 8.3 short name (`STEFAN~1`) is one: it opens, but no listing shows it.
---@param dir string
---@param name string
---@return string|nil
local function listed_spelling(dir, name)
  local ok, iter_fn, dir_obj = pcall(lfs.dir, dir)
  if not ok then
    return nil
  end
  local want = name:lower()
  for entry in iter_fn, dir_obj do
    if entry ~= "." and entry ~= ".." and entry:lower() == want then
      return entry
    end
  end
  return nil
end

---The long name `dir` holds under the Windows 8.3 alias `short` (`PROGRA~1` -> `Program Files`), spelt the way
---the listing spells it. `nil` off Windows, for a name that is no alias (no `~` and a digit), when `cmd.exe` cannot
---list `dir` (a share, see `run_in`), for an alias that does not open, and when the answer is not exactly one name
---the directory lists: then the alias is kept, as before.
---@param dir string
---@param short string
---@return string|nil
local function long_spelling(dir, short)
  if not (IS_WINDOWS and win_links and short:find("~%d")) then
    return nil
  end
  -- Windows opens an alias that exists; one that does not must stay ENOENT, even when some long name in the
  -- listing holds it as a word and a sibling happens to be called what follows it.
  if not lfs.attributes((dir:gsub("/+$", "")) .. "/" .. short, "mode") then
    return nil
  end
  local text = run_in(dir, 'set "DIRCMD=" & dir /x /a 2>nul')
  if not text then
    return nil
  end
  local found
  for _, long in ipairs(win_links.long_names(text, short)) do
    local listed = listed_spelling(dir, long)
    if listed then
      if found and found ~= listed then
        return nil
      end
      found = listed
    end
  end
  return found
end

---The path with every link along it resolved, `.` and `..` gone, absolute, in the editor's separators.
---
---`lfs` has no `realpath`, so this walks the path one segment at a time: a segment that `fs_lstat` calls a link is
---replaced by what `fs_readlink` says it points at (relative to the link's folder when the target is relative), and
---the walk goes on from there, at most 40 links deep (libuv's `ELOOP`). On a file system that folds case each
---segment takes the spelling its folder lists (`listed_spelling`).
---
---A Windows 8.3 short name (`C:/Users/STEFAN~1`) is not in any listing, so it is looked up with `dir /x` in its
---folder (`long_spelling`) and replaced by the long name before it is examined, as the editor answers it: two
---spellings of one folder then compare equal in `lib.nvim.fs.normkey`. Where that lookup has no answer (a share,
---an alias `dir` does not print) the short name stays, which errs toward not trusting.
---@param path string
---@return string|nil resolved
---@return string|nil err
---@return string|nil code
function uv.fs_realpath(path)
  if type(path) ~= "string" or path == "" then
    return nil, "ENOENT: no such file or directory: " .. tostring(path), "ENOENT"
  end
  local missing = "ENOENT: no such file or directory: " .. path
  local ok_abs, abs = pcall(absolute_path, path)
  if not ok_abs then
    return nil, missing, "ENOENT"
  end
  abs = to_slashes(abs)
  local root, rest = abs:match("^(//[^/]+/[^/]+)/?(.*)$")
  if not root then
    root, rest = abs:match("^(%a:)/?(.*)$")
    if root then
      root = root:upper()
    else
      root, rest = "", abs:match("^/*(.*)$")
    end
  end
  local pending = {}
  for seg in rest:gmatch("[^/]+") do
    pending[#pending + 1] = seg
  end
  local folds = folds_case()
  local done = {}
  local hops = 0
  local i = 1
  while i <= #pending do
    local seg = pending[i]
    i = i + 1
    if seg == ".." then
      done[#done] = nil
    elseif seg ~= "." then
      local parent = root .. "/" .. table.concat(done, "/")
      local listing_dir = parent == "" and "/" or parent
      if folds and IS_WINDOWS and seg:find("~%d") and not listed_spelling(listing_dir, seg) then
        -- Before `fs_lstat`: in a folder that lists a link, an alias is answered as one (`win_links.find`).
        seg = long_spelling(listing_dir, seg) or seg
      end
      local candidate = (parent:gsub("/+$", "")) .. "/" .. seg
      local st = uv.fs_lstat(candidate)
      if not st then
        return nil, missing, "ENOENT"
      end
      if st.type == "link" then
        hops = hops + 1
        if hops > 40 then
          return nil, "ELOOP: too many symbolic links encountered: " .. path, "ELOOP"
        end
        local target = uv.fs_readlink(candidate)
        if not target then
          return nil, "EIO: cannot read the link " .. candidate, "EIO"
        end
        target = to_slashes(target):gsub("^//%?/", ""):gsub("^/%?%?/", "")
        local t_root, t_rest = target:match("^(//[^/]+/[^/]+)/?(.*)$")
        if not t_root then
          t_root, t_rest = target:match("^(%a:)/?(.*)$")
          if t_root then
            t_root = t_root:upper()
          elseif target:sub(1, 1) == "/" then
            t_root, t_rest = "", target:match("^/*(.*)$")
          end
        end
        local tail = {}
        for k = i, #pending do
          tail[#tail + 1] = pending[k]
        end
        pending = {}
        for s in (t_rest or target):gmatch("[^/]+") do
          pending[#pending + 1] = s
        end
        for _, s in ipairs(tail) do
          pending[#pending + 1] = s
        end
        i = 1
        if t_root then
          root, done = t_root, {}
        end
      else
        done[#done + 1] = folds and listed_spelling(listing_dir, seg) or seg
      end
    end
  end
  local resolved = root .. "/" .. table.concat(done, "/")
  if #done > 0 then
    resolved = resolved:gsub("/+$", "")
  end
  if IS_WINDOWS then
    resolved = resolved:gsub("/", "\\")
  end
  return resolved
end

---@param path string
---@param mode integer
---@return boolean|nil ok `true`, or `nil` the way `uv` reports a failure.
function uv.fs_mkdir(path, mode)
  if mode and has_mode_bits((split_parent(path))) then
    -- `lfs.mkdir` has no mode parameter (it asks for 0775): a shell makes the directory, never with more rights than
    -- asked for.
    if lfs.attributes(path, "mode") then
      return nil
    end
    return sh(sh_umask(mode) .. "mkdir " .. sh_path(path)) or nil
  end
  -- `lib.nvim.fs.mkdirp` treats a
  -- falsy return the same as EEXIST would (checks fs_stat next), so the
  -- "already exists" case does not need distinguishing here either.
  --
  -- `nil` rather than `false` on failure: that is the shape `uv` returns,
  -- and the difference is invisible to every `if not ok` in this tree right
  -- up until someone writes `== false`.
  local made = lfs.mkdir(path)
  return made == true or nil
end

---@param name string
---@return string|nil
function uv.os_getenv(name)
  return os.getenv(name)
end

---libuv's own order: `USERPROFILE` on Windows, `HOME` elsewhere. libuv falls
---back to the password database when the variable is unset; this does not,
---and answers `nil` instead, which the callers here treat as "unknown".
---@return string|nil
function uv.os_homedir()
  local home = os.getenv(IS_WINDOWS and "USERPROFILE" or "HOME")
  if home == nil or home == "" then
    return nil
  end
  return home
end

---Approximated with `os.clock()` (process CPU time) — see this file's
---header for why that is an explicit, disclosed substitution rather than a
---silent one, and what it costs (cosmetic drift in scan-stage timing only).
---A whole number, as libuv's is: `lib.nvim.fs.write.atomic` formats it with `%d` into a temp name, which Lua 5.4
---refuses for a float with a fraction.
---@return integer nanoseconds
function uv.hrtime()
  return math.floor(os.clock() * 1e9)
end

---The number of this process, cached. Linux answers the real pid (`/proc/self/stat`); plain Lua has no other way to
---ask, so elsewhere (Windows) it is **a per-process number, not the pid**: drawn once from the clock and the address
---of a fresh table. Its users here put it into a temp name and a lock file (`lib.nvim.fs.write.atomic`,
---`lib.nvim.fs.with_lock`), where it only has to differ between two processes, and the lock file's own token decides
---who holds it.
---@return integer
local pid
function uv.os_getpid()
  if pid then
    return pid
  end
  local fh = io.open("/proc/self/stat", "r")
  local text = fh and fh:read("*l")
  if fh then
    fh:close()
  end
  pid = tonumber(text and text:match("^(%d+)"))
  if not pid then
    -- the hex digits at the end: `table: 0x55d0...` on Linux, `table: 000002AB...` (no `0x`) on Windows
    local address = tonumber(tostring({}):match("(%x+)$") or "0", 16) or 0
    pid = math.floor((os.time() * 1000 + os.clock() * 1e6 + address) % 2147483647)
  end
  return pid
end

---`sysname` only, the one field asked (`lib.nvim.contract.doc` tells macOS by it): `Windows_NT` on Windows, else
---`uname -s`, asked once. A host where that cannot run answers `Linux`, the only other system the engine is built for.
---@return { sysname: string }
local uname
function uv.os_uname()
  if not uname then
    local sysname = "Windows_NT"
    if not IS_WINDOWS then
      local pipe = io.popen("uname -s 2>/dev/null", "r")
      sysname = pipe and pipe:read("*l") or ""
      if pipe then
        pipe:close()
      end
      if sysname == "" then
        sysname = "Linux"
      end
    end
    uname = { sysname = sysname }
  end
  return uname
end

vim.uv = uv
vim.loop = uv

-- ------------------------------------------------------------ treesitter

-- See this file's header for why `query.parse` must succeed while
-- `get_string_parser` may safely fail: every real call site already
-- `pcall`s the latter, none guard the former.
local inert_query = {
  iter_captures = function()
    return function()
      return nil
    end
  end,
  iter_matches = function()
    return function()
      return nil
    end
  end,
}

local inert_treesitter = {
  query = {
    parse = function()
      return inert_query
    end,
  },
  get_string_parser = function()
    error("standalone build: no treesitter parser available (parser-less MVP)", 0)
  end,
  get_node_text = function()
    error("standalone build: no treesitter parser available (parser-less MVP)", 0)
  end,
  language = {
    add = function()
      return false
    end,
  },
}

-- A real parser when one is installed and a grammar is reachable, the inert
-- stub above otherwise. The fallback is the point: a machine without the
-- `lua-tree-sitter` rock still gets the parser-less MVP exactly as before,
-- rather than a build that refuses to start. See `standalone/treesitter.lua`
-- for the grammar-resolution rules and for why the API needs translating.
local ok_real, real = pcall(function()
  return require("standalone.treesitter").build()
end)
vim.treesitter = (ok_real and real) or inert_treesitter

-- LuaJIT's `bit`, which plain Lua has not: `runtime-analysis.telemetry.fingerprint` requires it, and without it the
-- whole telemetry tree fails to load here and `--api=telemetry` says "no data" for a store that is on disk
-- (`standalone/bit.lua`). Under LuaJIT the real library answers and nothing is installed.
if not pcall(require, "bit") then
  package.loaded["bit"] = require("standalone.bit")
end

-- What the engine reads of a source goes through this file and the parser beside it, so both are part of the key of
-- the scan cache (`core/scan_cache.lua`, `M.engine`). In the bundled binary neither is a file, and there is no cache.
do
  local here = debug.getinfo(1, "S").source:gsub("^@", "")
  local dir = here:match("^(.*[/\\])") or ""
  vim.standalone_files = { here, dir .. "treesitter.lua" }
end

_G.vim = vim

return vim
