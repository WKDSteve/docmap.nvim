---@module 'docmap.core.scan_cache'
--- What reading one source file produced, kept on disk so the next scan does not read it again.
---
--- **What is cached.** The two per-file extractions of `core/scan.lua`: a backend's `scan_file` (functions,
--- calls, requires, symbols, plugins, endpoints, line count, bindings) and `markers.scan_file`. And, inside
--- `scan_full`, the facts of each spec file (`core/spec_scan`), which `coverage` and `check` read. Everything
--- built from them afterwards (the tree, the resolved calls, the findings) is computed fresh on every scan,
--- so a warm scan differs from a cold one in nothing but the time spent in the parsers.
---
--- **The key is the content, never the clock.** `sha256(engine, backend, parser, config, extension, text)`, plus
--- the backend's `cache_input(path)` where the extraction reads more than the text:
---
---   * `engine`  the hash of every `.lua` file under `lua/docmap/core` plus `M.SCHEMA`: an edit to an
---               extractor (or to anything it calls) is a different engine, so no entry of the old one is read.
---               Without Neovim also the files that stand in for it (`vim.standalone_files`): what a node answers
---               there is what they translate, and a wrong answer would outlive its fix in the entries.
---   * `parser`  whether the backend's tree-sitter grammar loads here, and which file it is (size and mtime of
---               the parser library, which is the one place a timestamp is the honest answer: the library is
---               not read). A file read while the grammar was missing gives a degraded, empty result; with no
---               grammar the backend is simply not cached, so that result is never stored under a key a
---               machine with the grammar would look up.
---   * `config`  the scan-scoped settings the extractors read from module state: the snippet line cap, the
---               binding and plugin wrappers, the marker keywords.
---   * `text`    the bytes of the file. Touching a file without changing it is still a hit; changing one byte is
---               a miss.
---
--- **Entries are untrusted.** The cache directory is user-writable state outside the repository. An entry is a
--- header line (`docmap-scan-cache <schema> <key> <sha256 of the body>`) and a JSON body; it is used only when
--- the header names this key and the body hashes to its stated digest and decodes to a table. Anything else
--- (a truncated write, another version, a hand-edit, a file that is not an entry) is deleted and read as a
--- miss. A result is stored only when it survives a JSON round trip unchanged (`vim.deep_equal`), so a warm
--- read can never differ from the cold one in a way the cold one did not already show.
---
--- **Bounded.** After a scan that wrote entries the directory is pruned to `MAX_ENTRIES` files and
--- `MAX_TOTAL_BYTES`, oldest mtime first. An entry this very scan read is the last to go, and never for its size:
--- a project larger than the whole limit would otherwise throw out on every scan what the next one needs. So that
--- an entry in use does not age out, the entries a scan hit get a fresh mtime at its end, at most once a day per
--- project (a `used-<project>` stamp file in the directory): one `stat` per scan, not one per hit.
--- `scan_full` reads entries after `scan` as well, so there both happen when its scope ends (`M.scoped`), also when
--- a stage raised.
---
--- **Where.** `stdpath("cache")/docmap/scan`, or the directory in `$DOCMAP_SCAN_CACHE`; the values `0`, `off`
--- and `false` there switch it off. A host without `vim.json`, `vim.fn.sha256` or a cache directory gets no
--- cache and no error.

local M = {}

---Bumped when the layout of an entry changes; part of both the key and the header.
M.SCHEMA = 1

---Most entries kept; the directory is pruned back to this after a scan that stored something.
M.MAX_ENTRIES = 20000

---Most space the entries take together (`disk_size`); the directory is pruned back to this at the same time.
M.MAX_TOTAL_BYTES = 200 * 1024 * 1024

---Entries larger than this (bytes of body) are not stored: one huge file must not fill the cache.
M.MAX_ENTRY_BYTES = 4 * 1024 * 1024

---How long (seconds) the entries of one project count as marked used before a scan marks them again.
M.TOUCH_INTERVAL = 24 * 60 * 60

local uv = vim.uv or vim.loop

---@type string|false|nil
local engine_memo = nil

---@param path string
---@return string?
local function read_file(path)
  local fd = io.open(path, "rb")
  if not fd then
    return nil
  end
  local s = fd:read("*a")
  fd:close()
  return s
end

---@return boolean
local function capable()
  return type(vim) == "table"
    and type(vim.json) == "table"
    and type(vim.json.encode) == "function"
    and type(vim.fn) == "table"
    and type(vim.fn.sha256) == "function"
    and uv ~= nil
end

---@param s string
---@return string
local function sha(s)
  return vim.fn.sha256(s)
end

---Directory of `lua/docmap/core`, found from this file's own location.
---@return string?
local function core_dir()
  local src = debug.getinfo(1, "S").source
  if type(src) ~= "string" or src:sub(1, 1) ~= "@" then
    return nil
  end
  local dir = src:sub(2):gsub("\\", "/"):match("^(.*)/[^/]+$")
  return dir
end

---Hash of the extraction code. Computed once per process; `false` when the sources cannot be read (a bundled or
---standalone build), which switches the cache off rather than keying it on nothing.
---@return string|false
function M.engine()
  if engine_memo ~= nil then
    return engine_memo
  end
  engine_memo = false
  local dir = core_dir()
  if not dir or not capable() then
    return engine_memo
  end
  local files = {}
  local function walk(d)
    local h = uv.fs_scandir(d)
    if not h then
      return
    end
    while true do
      local name, kind = uv.fs_scandir_next(h)
      if not name then
        break
      end
      local p = d .. "/" .. name
      if kind == "directory" then
        walk(p)
      elseif name:match("%.lua$") then
        files[#files + 1] = p
      end
    end
  end
  walk(dir)
  if #files == 0 then
    return engine_memo
  end
  table.sort(files)
  local parts = { "schema=" .. M.SCHEMA }
  for _, p in ipairs(files) do
    local text = read_file(p)
    if not text then
      return engine_memo
    end
    parts[#parts + 1] = p:sub(#dir + 1) .. ":" .. sha(text)
  end
  -- Neovim has no such field, so its keys do not change.
  for _, p in ipairs(vim.standalone_files or {}) do
    local text = read_file(p)
    if not text then
      return engine_memo
    end
    parts[#parts + 1] = "host:" .. sha(text)
  end
  engine_memo = sha(table.concat(parts, "\n"))
  return engine_memo
end

---Forget the memoised engine hash (a spec that edits an extractor in a copy asks for a fresh one).
function M.reset()
  engine_memo = nil
end

---@param v any
---@return string
local function canon(v)
  local t = type(v)
  if t ~= "table" then
    return t == "string" and ("%q"):format(v) or tostring(v)
  end
  local keys = {}
  for k in pairs(v) do
    keys[#keys + 1] = k
  end
  table.sort(keys, function(a, b)
    return tostring(a) < tostring(b)
  end)
  local out = {}
  for _, k in ipairs(keys) do
    out[#out + 1] = canon(k) .. "=" .. canon(v[k])
  end
  return "{" .. table.concat(out, ",") .. "}"
end

---The settings the extractors read from module state.
---@return string
local function config_fingerprint()
  local function mod(name)
    local ok, m = pcall(require, name)
    return ok and m or {}
  end
  return sha(canon({
    snippet = mod("docmap.core.snippet").MAX_LINES,
    bindings = mod("docmap.core.bindings").WRAPPERS,
    plugins = mod("docmap.core.plugins").WRAPPERS,
    markers = mod("docmap.core.markers").KEYWORDS,
  }))
end

---Where the cache lives, or nil when it is off.
---@param opts table
---@return string?
local function resolve_dir(opts)
  local process_env = vim.env
  local env = process_env and process_env.DOCMAP_SCAN_CACHE or nil
  if env ~= nil and env ~= "" then
    local low = env:lower()
    if low == "0" or low == "off" or low == "false" then
      return nil
    end
    return (env:gsub("\\", "/"):gsub("/+$", ""))
  end
  if opts.scan_cache ~= true then
    return nil
  end
  local ok, base = pcall(vim.fn.stdpath, "cache")
  if not ok or type(base) ~= "string" or base == "" then
    return nil
  end
  return (base:gsub("\\", "/")) .. "/docmap/scan"
end

---@class Docmap.ScanCache
---@field dir string
---@field engine string
---@field config string
---@field root string The scanned project, what the `used-` stamp is named after.
---@field used table<string, true> Entry files this scan read.
---@field stored integer Entries written by this scan.
---@field hits integer
---@field misses integer
---@field report { hits: integer, misses: integer, stored: integer }? `scan.last_cache` of this scan.
---@field parsers table<string, string|false>
---@field text_sha { text: string, sha: string }? The last text hashed: `scan_file` and `markers` ask in turn.
local Cache = {}
Cache.__index = Cache

---@param backend Docmap.LangBackend
---@return string|false fingerprint, false when the backend cannot be cached right now
function Cache:parser(backend)
  local name = backend.name
  local memo = self.parsers[name]
  if memo ~= nil then
    return memo
  end
  local fp = "-"
  if backend.grammar then
    local ok, added = pcall(function()
      return vim.treesitter.language.add(backend.grammar)
    end)
    if not ok or added ~= true then
      self.parsers[name] = false
      return false
    end
    fp = "loaded"
    local okf, found = pcall(function()
      return vim.api.nvim_get_runtime_file("parser/" .. backend.grammar .. ".*", false)[1]
    end)
    if okf and found then
      local st = uv.fs_stat(found)
      if st then
        fp = ("%s:%d:%d"):format(found, st.size, st.mtime and st.mtime.sec or 0)
      end
    end
  end
  self.parsers[name] = fp
  return fp
end

---@param kind string
---@param backend Docmap.LangBackend
---@param path string
---@return string? key
function Cache:key(kind, backend, path)
  local fp = self:parser(backend)
  if not fp then
    return nil
  end
  local text = read_file(path)
  if not text then
    return nil
  end
  -- `vim.fn.sha256` turns a string holding a NUL into a Blob on older editors and then errors: such a file
  -- (a binary one) is read every time.
  if text:find("\0", 1, true) then
    return nil
  end
  -- Read again and compared (cheap), hashed once (not): a file that changed in between has another text.
  local last = self.text_sha
  if not last or last.text ~= text then
    last = { text = text, sha = sha(text) }
    self.text_sha = last
  end
  local ext = (path:match("%.([%w_]+)$") or ""):lower()
  -- What the backend reads besides the text (its path, a sibling file): two equal texts are not one answer then.
  local input = backend.cache_input
  local parts = { self.engine, self.config, kind, backend.name, fp, ext, last.sha }
  if input then
    parts[#parts + 1] = sha((input(path):gsub("%z", " ")))
  end
  return sha(table.concat(parts, "\n"))
end

---@param key string
---@return string
function Cache:file(key)
  return ("%s/%s/%s.json"):format(self.dir, key:sub(1, 2), key)
end

---@param key string
---@return table?
function Cache:read(key)
  local file = self:file(key)
  local raw = read_file(file)
  if not raw then
    return nil
  end
  local head, body = raw:match("^([^\n]*)\n(.*)$")
  local good = false
  local data
  if head then
    local tag, schema, k, digest = head:match("^(%S+) (%S+) (%S+) (%S+)$")
    if
      tag == "docmap-scan-cache"
      and schema == tostring(M.SCHEMA)
      and k == key
      and digest == sha(body)
    then
      local ok, decoded = pcall(vim.json.decode, body)
      if ok and type(decoded) == "table" then
        good, data = true, decoded
      end
    end
  end
  if not good then
    pcall(uv.fs_unlink, file)
    return nil
  end
  self.used[file] = true
  return data
end

---Create `dir` and the missing directories above it (the shim has no `vim.fn.mkdir`).
---@param dir string
local function mkdirp(dir)
  if uv.fs_stat(dir) then
    return
  end
  local parent = dir:match("^(.*)/[^/]+$")
  if parent and parent ~= "" and parent ~= dir then
    mkdirp(parent)
  end
  uv.fs_mkdir(dir, 448)
end

---@param key string
---@param data table
function Cache:write(key, data)
  local ok, body = pcall(vim.json.encode, data)
  if not ok or #body > M.MAX_ENTRY_BYTES then
    return
  end
  local okd, back = pcall(vim.json.decode, body)
  if not okd or not vim.deep_equal(back, data) then
    return
  end
  local file = self:file(key)
  mkdirp(file:match("^(.*)/[^/]+$"))
  local tmp = ("%s.%d.tmp"):format(file, uv.os_getpid())
  local fd = io.open(tmp, "wb")
  if not fd then
    return
  end
  fd:write(("docmap-scan-cache %d %s %s\n"):format(M.SCHEMA, key, sha(body)), body)
  fd:close()
  if not uv.fs_rename(tmp, file) then
    pcall(uv.fs_unlink, tmp)
    return
  end
  self.stored = self.stored + 1
end

---Whether a decoded entry has the eight slots of `scan_file`, each of the type a caller indexes: an entry that
---passed its digest is still data from a writable directory.
---@param d table
---@return boolean
local function shaped(d)
  for _, k in ipairs({
    "functions",
    "calls",
    "requires",
    "symbols",
    "plugins",
    "endpoints",
    "bindings",
  }) do
    if type(d[k]) ~= "table" then
      return false
    end
  end
  return d.loc == nil or type(d.loc) == "number"
end

---A backend's `scan_file`, through the cache.
---@param backend Docmap.LangBackend
---@param path string
---@return Docmap.FunctionInfo[] fns, Docmap.RawCall[] calls, Docmap.RawRequire[] requires, Docmap.SymbolInfo[] syms, table[] plugins, Docmap.EndpointSpec[] endpoints, integer loc, Docmap.BindingSpec[] binds
function Cache:scan_file(backend, path)
  local key = self:key("scan", backend, path)
  if key then
    local d = self:read(key)
    if d and shaped(d) then
      self.hits = self.hits + 1
      return d.functions,
        d.calls,
        d.requires,
        d.symbols,
        d.plugins,
        d.endpoints,
        d.loc or 0,
        d.bindings
    end
  end
  local fns, calls, requires, syms, plugins, endpoints, loc, binds = backend.scan_file(path)
  if key then
    self.misses = self.misses + 1
    -- Encoded here, before the caller adds anything to these tables.
    self:write(key, {
      functions = fns,
      calls = calls,
      requires = requires,
      symbols = syms,
      plugins = plugins,
      endpoints = endpoints,
      loc = loc,
      bindings = binds,
    })
  end
  return fns, calls, requires, syms, plugins, endpoints, loc, binds
end

---`markers.scan_file`, through the cache.
---@param backend Docmap.LangBackend
---@param path string
---@return Docmap.MarkerNote[]
function Cache:markers(backend, path)
  local markers = require("docmap.core.markers")
  local key = self:key("markers", backend, path)
  if key then
    local d = self:read(key)
    if d and type(d.markers) == "table" then
      self.hits = self.hits + 1
      return d.markers
    end
  end
  local out = markers.scan_file(path, backend)
  if key then
    self.misses = self.misses + 1
    self:write(key, { markers = out })
  end
  return out
end

---`classes.scan_file`, through the cache. The ids hold the file's path, the key does not: it goes into the kind.
---@param backend Docmap.LangBackend
---@param path string
---@param rel string
---@return Docmap.ClassInfo[]
function Cache:classes(backend, path, rel)
  local classes = require("docmap.core.classes")
  local key = self:key("classes:" .. rel, backend, path)
  if key then
    local d = self:read(key)
    if d and type(d.classes) == "table" then
      self.hits = self.hits + 1
      return d.classes
    end
  end
  local out = classes.scan_file(path, rel)
  if key then
    self.misses = self.misses + 1
    self:write(key, { classes = out })
  end
  return out
end

---Whether a decoded entry has the shape of `Docmap.SpecFacts` down to the values `coverage` and `check` use.
---@param d table
---@return boolean
local function facts_shaped(d)
  ---@param name string
  ---@param value_type string
  local function map_of(name, value_type)
    if type(d[name]) ~= "table" then
      return false
    end
    for key, value in pairs(d[name]) do
      if type(key) ~= "string" or type(value) ~= value_type then
        return false
      end
    end
    return true
  end
  if
    not (
      map_of("names", "boolean")
      and map_of("bound", "number")
      and map_of("module_of", "string")
      and map_of("assigned", "boolean")
      and type(d.members) == "table"
    )
  then
    return false
  end
  local n = 0
  for _, m in pairs(d.members) do
    n = n + 1
    if
      type(m) ~= "table"
      or type(m.alias) ~= "string"
      or type(m.field) ~= "string"
      or type(m.row) ~= "number"
      or type(m.negative) ~= "boolean"
    then
      return false
    end
  end
  return n == #d.members
end

---What a spec file is read with. Not the registered Lua backend: `opts.languages` may leave that one out, and the
---specs are read all the same.
local SPEC = { name = "lua-spec", grammar = "lua" }

---The facts of one spec file (`core/spec_scan`), through the cache.
---@param path string
---@param compute fun(): Docmap.SpecFacts? Reads the file; nil when it cannot be read.
---@return Docmap.SpecFacts?
function Cache:spec_facts(path, compute)
  local key = self:key("facts", SPEC --[[@as Docmap.LangBackend]], path)
  if key then
    local d = self:read(key)
    if d and facts_shaped(d) then
      self.hits = self.hits + 1
      return d --[[@as Docmap.SpecFacts]]
    end
  end
  local facts = compute()
  if key and facts then
    self.misses = self.misses + 1
    self:write(key, facts)
  end
  return facts
end

---Give the entries this scan read a fresh mtime, so `prune()` sees them as used; skipped while the project's
---stamp is younger than `TOUCH_INTERVAL`.
function Cache:touch()
  if next(self.used) == nil then
    return
  end
  local stamp = ("%s/used-%s"):format(self.dir, sha(self.root):sub(1, 16))
  local now = os.time()
  local st = uv.fs_stat(stamp)
  if st and now - st.mtime.sec < M.TOUCH_INTERVAL then
    return
  end
  for file in pairs(self.used) do
    pcall(uv.fs_utime, file, now, now)
  end
  local fd = io.open(stamp, "wb")
  if fd then
    fd:close()
    pcall(uv.fs_utime, stamp, now, now)
  end
end

---What a file of `size` bytes takes on disk, in the 4 KB blocks of the usual file systems: a third of the entries hold
---a few bytes and still fill a block each.
---@param size integer
---@return integer
local function disk_size(size)
  return math.ceil(size / 4096) * 4096
end

---Mark what was read as used, then delete the oldest entries beyond `MAX_ENTRIES` and `MAX_TOTAL_BYTES`.
function Cache:prune()
  self:touch()
  if self.stored == 0 then
    return
  end
  local files, total = {}, 0
  local top = uv.fs_scandir(self.dir)
  if not top then
    return
  end
  while true do
    local name, kind = uv.fs_scandir_next(top)
    if not name then
      break
    end
    -- Only what `Cache:write` made: `<xx>/<key>.json` (or its `.tmp`), `xx` the first two digits of the key.
    -- `DOCMAP_SCAN_CACHE` names any folder, and what else lies in it is never deleted.
    if kind == "directory" and name:match("^%x%x$") then
      local sub = uv.fs_scandir(self.dir .. "/" .. name)
      while sub do
        local f = uv.fs_scandir_next(sub)
        if not f then
          break
        end
        local p = self.dir .. "/" .. name .. "/" .. f
        local key, rest = f:match("^(%x+)(%..*)$")
        local own = key
          and #key == 64
          and key:sub(1, 2) == name
          and (rest == ".json" or rest:match("^%.json%.%d+%.tmp$"))
        local st = own and uv.fs_stat(p)
        if st then
          local size = disk_size(st.size)
          total = total + size
          files[#files + 1] = {
            p = p,
            t = st.mtime.sec * 1e9 + (st.mtime.nsec or 0),
            size = size,
            -- looked up, not read off the mtime: `touch` renews that only once a day
            used = self.used[p] == true,
          }
        end
      end
    end
  end
  local over = #files - M.MAX_ENTRIES
  if over <= 0 and total <= M.MAX_TOTAL_BYTES then
    return
  end
  table.sort(files, function(a, b)
    if a.used ~= b.used then
      return b.used
    end
    return a.t < b.t
  end)
  for i, file in ipairs(files) do
    if i > over and (file.used or total <= M.MAX_TOTAL_BYTES) then
      break
    end
    pcall(uv.fs_unlink, file.p)
    total = total - file.size
  end
end

---The caches opened inside the running `scoped`, oldest first; nil outside one.
---@type Docmap.ScanCache[]?
local opened = nil

---Run `fn` with the caches it opens kept open: `finish` leaves the clean-up to the end of the outermost scope, which
---does it whether `fn` returned or raised. Errors pass through unchanged.
---@param fn fun()
function M.scoped(fn)
  if opened then
    return fn()
  end
  opened = {}
  local ok, err = pcall(fn)
  local caches = opened
  opened = nil
  for _, cache in ipairs(caches) do
    -- never in the way of the scan's own result or error
    pcall(cache.close, cache)
  end
  if not ok then
    error(err, 0)
  end
end

---The cache of the scan whose scope is open, for the stages after `scan`; nil outside a scope and without a cache.
---@return Docmap.ScanCache?
function M.current()
  return opened and opened[#opened]
end

---The end of `scan`: its counts, and the clean-up unless a scope still reads through the cache.
---@return { hits: integer, misses: integer, stored: integer } report Filled in again when the cache closes.
function Cache:finish()
  self.report = {}
  if opened then
    self:count()
  else
    self:close()
  end
  return self.report
end

function Cache:count()
  local report = self.report
  if report then
    report.hits, report.misses, report.stored = self.hits, self.misses, self.stored
  end
end

function Cache:close()
  self:count()
  self:prune()
end

---A cache for one scan, or nil when caching is off or impossible here.
---@param opts table
---@return Docmap.ScanCache?
function M.open(opts)
  if not capable() then
    return nil
  end
  local dir = resolve_dir(opts)
  if not dir then
    return nil
  end
  local engine = M.engine()
  if not engine then
    return nil
  end
  local cache = setmetatable({
    dir = dir,
    engine = engine,
    config = config_fingerprint(),
    root = tostring(opts.root or ""),
    used = {},
    stored = 0,
    hits = 0,
    misses = 0,
    parsers = {},
  }, Cache)
  if opened then
    opened[#opened + 1] = cache
  end
  return cache
end

return M
