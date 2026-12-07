---@module 'docmap.core.traffic_join'
--- Bridge to `github_stats.nvim`'s published digest for the `traffic`
--- browse mode -- the small per-repo summary ("digest") that plugin writes
--- to a local, per-machine directory after every fetch. See its own
--- `docs/FEATURES/DIGEST.md`, the stable cross-repo contract this module is
--- written against (it names this exact option: "`docmap.nvim`:
--- `opts.traffic.digest_dir`").
---
--- **Artifact-first, not live** -- like `telemetry_join`, not `rules_join`:
--- the digest is already on disk, written by github_stats.nvim's own
--- background cycle, so this reads a small JSON file rather than calling
--- into a running plugin's analytics. No live Neovim instance needed, and
--- no requirement that github_stats.nvim's own `setup()` has even run in
--- this process -- `digest_file()`/`file_stem()` both work before it has.
---
--- **Soft dependency throughout.** `github_stats.nvim` not being installed,
--- the resolved repository not being tracked, or nothing having been
--- fetched yet are all "no data", never an error -- see each function's own
--- `nil` case.
---
--- Probes `github_stats.digest`, never `require("github_stats")`: the
--- top-level module loads the dashboard and needs `ui.nvim`, so it would
--- falsely report "not installed" for someone who has the plugin but not
--- its UI dependency (DIGEST.md says so explicitly).

local M = {}

---The published schema this module understands. A higher `schema` on disk
---is a newer github_stats.nvim than this reads -- refused, not guessed at.
local SCHEMA = 1

---Digest files are small by contract (DIGEST.md measures ~4-5 KB in
---practice); a cap still guards against a hand-edited or corrupt file
---turning this read into an unbounded one.
local READ_CAP = 2 * 1024 * 1024

---"owner/repo" the `traffic` mode joins against: `opts.traffic.repo` if
---set, else derived from `root`'s git "origin" remote -- the same
---derivation `core/scan.lua` already does for `opts.repo_url` (GS-16),
---duplicated here rather than threaded through as a forwarded field: the
---auto-derived value is scan-time-only and is never written back onto the
---caller's own config table, so there is nothing to forward.
---@param opts Docmap.Browse.Opts|Docmap.Opts
---@return string?
function M.repo(opts)
  local override = opts.traffic and opts.traffic.repo
  if type(override) == "string" and override ~= "" then
    return override
  end
  if type(opts.root) ~= "string" then
    return nil
  end
  -- Read from `.git/config`, no `git` process (`lib.nvim.git.remote_url_fast`).
  local ok, repo = pcall(function()
    local url = require("lib.nvim.git").remote_url_fast("origin", { dir = opts.root })
    local remote = url and require("lib.nvim.git.remote").parse_remote(url)
    return remote and ("%s/%s"):format(remote.owner, remote.repo)
  end)
  if ok and repo then
    return repo
  end
  return nil
end

---Text from the file as one line of plain text: control characters (a line break would end a buffer line, an
---escape would reach the terminal) become spaces, and it is cut at 200 bytes, never inside a UTF-8 character. Not a
---string: nil.
---@param v any
---@return string?
local function one_line(v)
  if type(v) ~= "string" then
    return nil
  end
  local s = v:gsub("%c", " ")
  if #s > 200 then
    local cut = 200
    -- Back off over continuation bytes (10xxxxxx) to the lead byte, and cut before it.
    while cut > 0 and s:byte(cut + 1) and s:byte(cut + 1) >= 0x80 and s:byte(cut + 1) < 0xC0 do
      cut = cut - 1
    end
    s = s:sub(1, cut)
  end
  return s
end

-- The largest count shown: far above any real traffic, and still exact as a float and printable with `%d`.
local COUNT_MAX = 2 ^ 53

---A count from the file: a number >= 0 (saturating at COUNT_MAX, DIGEST.md "Rules for readers"), else 0.
---@param v any
---@return integer
local function count(v)
  if type(v) ~= "number" or v ~= v or v < 0 then
    return 0
  end
  return math.floor(math.min(v, COUNT_MAX))
end

---The digest as the views show it, whatever the file held: every text one line, every count a number, the windows
---d7/d30/d90 of views and clones always there, referrers and pages without the entries that have no name. The file
---is data written by another program (or by hand): the list and the detail must not break on a field of it.
---@param d table a decoded digest (schema and repo already checked)
---@return GHStats.Digest
function M.normalize(d)
  local out = {
    schema = d.schema,
    repo = d.repo,
    generated = one_line(d.generated),
    fetched = one_line(d.fetched),
    referrers = {},
    paths = {},
    daily = type(d.daily) == "table" and d.daily or {},
  }
  if type(d.span) == "table" then
    out.span = { from = one_line(d.span.from) or "?", to = one_line(d.span.to) or "?" }
  end
  for _, metric in ipairs({ "views", "clones" }) do
    local m = type(d[metric]) == "table" and d[metric] or {}
    local o = {}
    for _, window in ipairs({ "d7", "d30", "d90" }) do
      local w = type(m[window]) == "table" and m[window] or {}
      o[window] = { count = count(w.count), uniques = count(w.uniques) }
    end
    if type(m.trend) == "number" and m.trend == m.trend and math.abs(m.trend) ~= math.huge then
      o.trend = m.trend
    end
    out[metric] = o
  end
  for _, r in ipairs(type(d.referrers) == "table" and d.referrers or {}) do
    local name = type(r) == "table" and one_line(r.referrer)
    if name then
      out.referrers[#out.referrers + 1] =
        { referrer = name, count = count(r.count), uniques = count(r.uniques) }
    end
  end
  for _, p in ipairs(type(d.paths) == "table" and d.paths or {}) do
    local path = type(p) == "table" and one_line(p.path)
    if path then
      out.paths[#out.paths + 1] = {
        path = path,
        title = one_line(p.title),
        count = count(p.count),
        uniques = count(p.uniques),
      }
    end
  end
  return out
end

---@internal
---@param path string
---@param repo string
---@return GHStats.Digest? digest
---@return string? refused Why a digest file that is there was not read (too large, not JSON, an unknown schema);
---nil when there is simply none for `repo`.
local function read_digest_file(path, repo)
  local uv = vim.uv or vim.loop
  local stat = uv.fs_stat(path)
  if not stat then
    return nil
  end
  if stat.size > READ_CAP then
    return nil,
      ("the digest file is too large (%d bytes, the limit is %d)"):format(stat.size, READ_CAP)
  end

  local ok, decoded = pcall(function()
    return (require("lib.nvim.fs.json").read(path))
  end)
  if not ok or type(decoded) ~= "table" then
    return nil, "the digest file is not a JSON object"
  end

  if type(decoded.schema) ~= "number" or decoded.schema > SCHEMA then
    return nil,
      ("the digest has schema %s, this docmap.nvim reads schema %d (update docmap.nvim)"):format(
        tostring(decoded.schema),
        SCHEMA
      )
  end

  if decoded.repo ~= repo then
    -- The file-stem sanitizer is not injective (DIGEST.md): a filename
    -- collision between two differently-spelled repos reads as "not
    -- tracked" rather than silently showing the wrong repository's traffic.
    return nil
  end

  return M.normalize(decoded)
end

---The digest file `root.json` names for `repo` (DIGEST.md, "How a reader finds them", step 2), or nil: no
---`root.json`, an unreadable or oversized one, a newer schema (refused, the chain goes on), or `repo` not listed.
---@param digest_mod table the probed `github_stats.digest`
---@param repo string
---@return string?
local function from_root(digest_mod, repo)
  if type(digest_mod.root_path) ~= "function" then
    return nil
  end
  local ok_path, root_path = pcall(digest_mod.root_path)
  if not ok_path or type(root_path) ~= "string" then
    return nil
  end
  local stat = (vim.uv or vim.loop).fs_stat(root_path)
  if not stat or stat.size > READ_CAP then
    return nil
  end
  local ok, root = pcall(function()
    return (require("lib.nvim.fs.json").read(root_path))
  end)
  if not ok or type(root) ~= "table" or root.schema ~= SCHEMA then
    return nil
  end
  return M.listed_file(root, repo)
end

-- Names Windows treats as devices whatever the extension (`CON.json` is the console).
local DEVICE_NAMES = { con = true, prn = true, aux = true, nul = true }
for i = 1, 9 do
  DEVICE_NAMES["com" .. i] = true
  DEVICE_NAMES["lpt" .. i] = true
end

---@internal
---The digest file a decoded `root.json` names for `repo`, or nil when it names none that may be read. The same rule
---as docmap-desktop's reader: `digest_dir` must be absolute and local -- a relative one would resolve against the
---working directory (the open project, a place root.json has no claim on), and a `//host/share` or `\\host\share`
---one makes Windows open a network session to a host a data file named. The stem is a file name, never a path out
---of the digest folder and never a device name.
---@param root table decoded root.json (schema already checked)
---@param repo string
---@return string?
function M.listed_file(root, repo)
  local dir, stem = root.digest_dir, type(root.repos) == "table" and root.repos[repo]
  if type(dir) ~= "string" or dir == "" or type(stem) ~= "string" then
    return nil
  end
  local absolute = dir:match("^/") or dir:match("^%a:[/\\]")
  if not absolute or dir:match("^[/\\][/\\]") then
    return nil
  end
  if not stem:match("^[%w%._%%%-]+$") or stem == "." or stem == ".." then
    return nil
  end
  if DEVICE_NAMES[(stem:match("^[^.]*") or ""):lower()] then
    return nil
  end
  return (dir:gsub("[/\\]+$", "")) .. "/digest/" .. stem .. ".json"
end

---Read `repo`'s digest straight off disk through the installed
---`github_stats.nvim`, honoring `opts.traffic.digest_dir` the same way the
---plugin's own discovery chain's first step does ("an explicit setting of
---the reader").
---@param repo string "owner/repo"
---@param opts Docmap.Browse.Opts|Docmap.Opts
---@return GHStats.Digest? digest `nil` when `github_stats.nvim` is not
---installed, `repo` is not tracked (no digest file, or nothing was ever
---fetched for it), the file is unreadable or oversized, or its `schema` is
---newer than this module understands.
---@return string? refused With a `nil` digest: why a digest file that is there was refused (oversized, not JSON,
---a newer schema), so the caller can say so instead of "no data".
function M.load(repo, opts)
  local digest_mod = require("docmap.core.soft_require").probe("github_stats.digest")
  if not digest_mod then
    return nil
  end

  local override = opts.traffic and opts.traffic.digest_dir
  if type(override) == "string" and override ~= "" then
    -- `digest_dir()` on the probed module answers from *that module's own*
    -- `config.get()`, which this process's `setup()` (if any) controls, not
    -- this caller's -- so an explicit override here is honored by building
    -- the path the same way `digest.digest_file` does internally, reusing
    -- its own `file_stem` (the sanitizer) rather than duplicating it.
    local ok, stem = pcall(digest_mod.file_stem, repo)
    if not ok or type(stem) ~= "string" then
      return nil
    end
    local dir = (override:gsub("[/\\]+$", ""))
    return read_digest_file(dir .. "/digest/" .. stem .. ".json", repo)
  end

  -- Step 2 of the chain: `root.json` at the default place names where the digests really are, also when
  -- `digest_dir` is set in a setup() that has not run in this process (a lazy-loaded plugin).
  local listed = from_root(digest_mod, repo)
  if listed then
    return read_digest_file(listed, repo)
  end

  local ok, path = pcall(digest_mod.digest_file, repo)
  if not ok or type(path) ~= "string" then
    return nil
  end
  return read_digest_file(path, repo)
end

return M
