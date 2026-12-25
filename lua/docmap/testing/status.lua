---@module 'docmap.testing.status'
--- The last run of a project's specs, read back from what testing.nvim wrote.
---
--- Three files are understood and nothing from them is ever executed:
---
---   * a Result-IR (`testing run --json <file>`, `schema_version = 1`): every
---     case carries its file and status, so each spec file gets the worst
---     status of its cases;
---   * the run history (`stdpath('state')/testing/<project>/runs.jsonl`, one
---     JSON object per line): it remembers only the case ids that FAILED, so a
---     spec file with a remembered failure is `fail` and every other file is
---     left unknown (silence there is "no failure recorded", not "passed");
---   * the repository document of the export contract (`testing-export/1`,
---     `kind = "repo"`), which a host names to the standalone engine
---     (`M.read_export`): the red cases, the time of the run and, when the
---     document carries it, one state per spec file.
---
--- All are UNTRUSTED input (SEC-33): they sit in a state directory any other
--- process can write to. The file is size-capped before it is read, decoded
--- under `pcall`, every field is type- and length-checked, and a value is only
--- ever used as a lookup key against the spec files this plugin discovered
--- itself, never as a path, a pattern or markup. A file that is not usable at
--- all is reported in `notes` and the map simply shows no status.
---
--- The location of the history is the one testing.nvim documents
--- (`<state>/testing/<basename>-<12 hex of sha256(project key)>/runs.jsonl`).
--- It is derived here, not asked of testing.nvim: this plugin never requires
--- it. The shapes read are the documented, versioned ones; a different version
--- is ignored with a note.

local M = {}

M.MAX_BYTES = 4 * 1024 * 1024
M.MAX_CASES = 200000
M.MAX_PATH_BYTES = 500

-- Worst first. Ranks decide which status represents a file with mixed cases.
local RANK = {
  crash = 1,
  timeout = 2,
  error = 3,
  fail = 4,
  xpass = 5,
  skip = 6,
  xfail = 7,
  pass = 8,
}
M.STATUSES = RANK

---The better of two statuses is the later in `RANK`; the worse wins.
---@param a string|nil
---@param b string
---@return string
local function worse(a, b)
  if not a or RANK[b] < RANK[a] then
    return b
  end
  return a
end
M.worse = worse

---Directory of one project's history, as testing.nvim derives it.
---@param root string
---@param state_dir string|nil Defaults to `stdpath('state')`.
---@return string|nil
function M.history_dir(root, state_dir)
  local ok, key = pcall(require("lib.nvim.fs.project_key"), root)
  if not ok or type(key) ~= "string" then
    return nil
  end
  local base = state_dir or vim.fn.stdpath("state")
  local name = (key:match("([^/]+)[/]*$") or "project"):gsub("[^%w_.%-]", "_")
  return ("%s/testing/%s-%s"):format(base, name, vim.fn.sha256(key):sub(1, 12))
end

M.EXPORT_SCHEMA = "testing-export/1"
---Largest export document read: the contract's own limit for one document.
M.MAX_EXPORT_BYTES = 8 * 1024 * 1024
---The capability that says a repository document carries `spec_files`. Without it no spec file is ever proven green.
M.PER_SPEC_CAPABILITY = "spec_files"

-- The statuses that make a spec file red.
local RED = { crash = true, timeout = true, error = true, fail = true, xpass = true }
M.RED = RED

---@param s any
---@return string|nil
local function clean_file(s)
  if type(s) ~= "string" or s == "" or #s > M.MAX_PATH_BYTES or s:find("[%z\1-\31]") then
    return nil
  end
  s = s:gsub("\\", "/"):gsub("^%./", "")
  return s
end

---@param decoded table
---@param notes string[]
---@return table<string, string> by_spec
local function from_result_ir(decoded, notes)
  local by_spec = {}
  local n = 0
  for _, case in ipairs(decoded.cases or {}) do
    n = n + 1
    if n > M.MAX_CASES then
      notes[#notes + 1] = ("result file has more than %d cases: the rest is ignored"):format(
        M.MAX_CASES
      )
      break
    end
    if type(case) == "table" then
      local file = clean_file(case.file)
      local status = type(case.status) == "string" and RANK[case.status] and case.status or nil
      if file and status then
        by_spec[file] = worse(by_spec[file], status)
      end
    end
  end
  return by_spec
end

---@param text string
---@param notes string[]
---@return table<string, string>|nil by_spec
---@return integer|nil ts
local function from_history(text, notes)
  local last
  local dropped = 0
  for line in text:gmatch("[^\r\n]+") do
    local ok, rec = pcall(vim.json.decode, line, { luanil = { object = true, array = true } })
    if
      ok
      and type(rec) == "table"
      and rec.v == 1
      and type(rec.failed) == "table"
      and type(rec.ts) == "number"
    then
      last = rec
    else
      dropped = dropped + 1
    end
  end
  if dropped > 0 then
    notes[#notes + 1] = ("%d unusable line(s) in the run history ignored"):format(dropped)
  end
  if not last then
    return nil, nil
  end
  local by_spec = {}
  for i, id in ipairs(last.failed) do
    if i > M.MAX_CASES then
      break
    end
    if type(id) == "string" and #id <= 2000 then
      -- `<file>::<describe>::<case>`: the file is the part before the first `::`.
      local file = clean_file(id:match("^(.-)::") or id)
      if file then
        by_spec[file] = "fail"
      end
    end
  end
  return by_spec, last.ts
end

---Unix seconds of the contract's time form (`YYYY-MM-DDTHH:MM:SSZ`, UTC), by
---calendar arithmetic: `os.time` would read it in the local time zone.
---@param s any
---@return integer|nil
local function epoch(s)
  if type(s) ~= "string" then
    return nil
  end
  local y, mo, d, h, mi, sec = s:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)Z$")
  if not y then
    return nil
  end
  y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
  if mo < 1 or mo > 12 or d < 1 or d > 31 then
    return nil
  end
  if mo <= 2 then
    y = y - 1
  end
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local doy = math.floor((153 * ((mo + 9) % 12) + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  local days = era * 146097 + doe - 719468
  return days * 86400 + tonumber(h) * 3600 + tonumber(mi) * 60 + tonumber(sec)
end

---@class Docmap.Testing.ExportSpec
---@field status string
---@field stale boolean
---@field ts integer|nil Unix time of the run this status is from.

---@class Docmap.Testing.Export
---@field local_read boolean False: the exporting machine read no local result.
---@field ts string|nil Time of the last result, as the document writes it.
---@field ts_epoch integer|nil
---@field verdict string|nil
---@field partial boolean|nil
---@field stale integer|nil Spec files changed, gone or without a result since.
---@field commit string|nil
---@field red table<string, true> Spec files with a red case.
---@field files table<string, Docmap.Testing.ExportSpec>|nil Nil: the document has no per-spec-file list.
---@field cases_omitted integer Red cases the document leaves out.

---@param doc table A decoded repository document.
---@return Docmap.Testing.Export
local function from_export(doc)
  local out = { local_read = doc.local_read ~= false, red = {}, cases_omitted = 0 }
  if not out.local_read then
    return out
  end
  -- The last run sits under `repo` (the row of the repository); the lists of cases and spec files are top level.
  local row = type(doc.repo) == "table" and doc.repo or nil
  local last = row and type(row["local"]) == "table" and row["local"] or nil
  if not last then
    return out
  end

  -- Only values of the expected shape are handed on: nothing else of the document reaches an answer.
  out.ts_epoch = epoch(last.ts)
  out.ts = out.ts_epoch and last.ts or nil
  if last.verdict == "green" or last.verdict == "red" or last.verdict == "green-partial" then
    out.verdict = last.verdict
  end
  if type(last.partial) == "boolean" then
    out.partial = last.partial
  end
  if type(last.stale) == "number" and last.stale >= 0 and last.stale % 1 == 0 then
    out.stale = last.stale
  end
  if type(last.commit) == "string" and #last.commit <= 64 and last.commit:match("^%x+$") then
    out.commit = last.commit
  end
  -- Bounded: `%d` of the note cannot write 1e308.
  if
    type(doc.cases_omitted) == "number"
    and doc.cases_omitted > 0
    and doc.cases_omitted < 2 ^ 31
  then
    out.cases_omitted = math.floor(doc.cases_omitted)
  end

  local n = 0
  for _, case in ipairs(type(doc.cases) == "table" and doc.cases or {}) do
    n = n + 1
    if n > M.MAX_CASES then
      break
    end
    if type(case) == "table" and RED[case.status] then
      local file = clean_file(case.file)
      if file then
        out.red[file] = true
      end
    end
  end

  local listed = false
  for _, cap in ipairs(type(doc.capabilities) == "table" and doc.capabilities or {}) do
    listed = listed or cap == M.PER_SPEC_CAPABILITY
  end
  if not listed or type(doc.spec_files) ~= "table" then
    return out
  end
  out.files = {}
  for i, entry in ipairs(doc.spec_files) do
    if i > M.MAX_CASES then
      break
    end
    local file = type(entry) == "table" and clean_file(entry.file) or nil
    local status = file and type(entry.status) == "string" and RANK[entry.status] and entry.status
    if status then
      if RED[status] then
        out.red[file] = true
      end
      -- `stale` must say `false` in so many words; a file listed twice keeps the worse of both.
      local ts = epoch(entry.ts)
      local seen = out.files[file]
      if seen then
        seen.status = worse(seen.status, status)
        seen.stale = seen.stale or entry.stale ~= false
        seen.ts = seen.ts and ts and math.min(seen.ts, ts) or nil
      else
        out.files[file] = { status = status, stale = entry.stale ~= false, ts = ts }
      end
    end
  end
  return out
end

---Read the repository document of a testing export. The path is the host's (a flag of the standalone engine), never
---one the repository names. A reason never quotes anything out of the file.
---@param path any Absolute path of `repos/<key>.json`.
---@return Docmap.Testing.Export|nil export
---@return string|nil reason
function M.read_export(path)
  if type(path) ~= "string" or path == "" or path:find("[%z\1-\31]") then
    return nil, "the export file must be a path"
  end
  if not (path:match("^[/\\]") or path:match("^%a:[/\\]")) then
    return nil, "the export file must be an absolute path"
  end
  -- Before the first look at it: on Windows, asking about `\\host\share\x` already contacts that host.
  local safe_fs = require("docmap.core.safe_fs")
  if safe_fs.classify_target(path, safe_fs.windows) == "foreign" then
    return nil, "the export file is on a network share or a device path: not read"
  end
  local st = (vim.uv or vim.loop).fs_stat(path)
  if not st then
    return nil, "the export file does not exist"
  end
  if st.type ~= "file" then
    return nil, "the export file is not a regular file"
  end
  local too_big = ("the export file is larger than %d bytes"):format(M.MAX_EXPORT_BYTES)
  if st.size > M.MAX_EXPORT_BYTES then
    return nil, too_big
  end
  local fd = io.open(path, "rb")
  if not fd then
    return nil, "the export file cannot be read"
  end
  local text = fd:read(M.MAX_EXPORT_BYTES + 1) or ""
  fd:close()
  if #text > M.MAX_EXPORT_BYTES then
    return nil, too_big
  end
  local ok, doc = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  if not ok or type(doc) ~= "table" then
    return nil, "the export file is not a JSON document"
  end
  if doc.schema ~= M.EXPORT_SCHEMA then
    return nil, ("the export file is not a %s document"):format(M.EXPORT_SCHEMA)
  end
  if doc.kind ~= "repo" then
    return nil, "the export file is not the document of one repository (kind = repo)"
  end
  local converted, export = pcall(from_export, doc)
  if not converted then
    return nil, "the export file is malformed"
  end
  return export, nil
end

---@class Docmap.Testing.StatusRead
---@field by_spec table<string, string> Spec file (as the run wrote it) -> status.
---@field source string|nil Path read.
---@field kind "result-ir"|"history"|nil
---@field ts integer|nil Unix time of the run, history only.
---@field notes string[]

---Read the last known statuses.
---@param root string
---@param opts { status_file?: string, state_dir?: string }|nil
---@return Docmap.Testing.StatusRead
function M.read(root, opts)
  opts = opts or {}
  local uv = vim.uv or vim.loop
  local result = { by_spec = {}, notes = {} }

  local path = opts.status_file
  if path ~= nil and (type(path) ~= "string" or path == "") then
    result.notes[1] = "status_file must be a path string: ignored"
    return result
  end
  if not path then
    local dir = M.history_dir(root, opts.state_dir)
    path = dir and (dir .. "/runs.jsonl") or nil
    if not path or not uv.fs_stat(path) then
      return result -- no run recorded yet: the normal state, not a note
    end
  end

  local st = uv.fs_stat(path)
  if not st then
    result.notes[1] = "status file not found: " .. path
    return result
  end
  if st.type ~= "file" then
    result.notes[1] = "status file is not a regular file: ignored"
    return result
  end
  if st.size > M.MAX_BYTES then
    result.notes[1] = ("status file is larger than %d bytes: ignored"):format(M.MAX_BYTES)
    return result
  end
  local fd = io.open(path, "rb")
  if not fd then
    result.notes[1] = "status file cannot be read: " .. path
    return result
  end
  local text = fd:read("*a")
  fd:close()
  result.source = path

  -- A Result-IR is one JSON document; a history is one document per line. Try
  -- the whole text first: a history with a single line is also a valid whole.
  local ok, whole = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  if ok and type(whole) == "table" and whole.schema_version ~= nil then
    if whole.schema_version ~= 1 or type(whole.cases) ~= "table" then
      result.notes[#result.notes + 1] = "unknown result schema version: ignored"
      return result
    end
    result.kind = "result-ir"
    result.by_spec = from_result_ir(whole, result.notes)
    return result
  end

  local by_spec, ts = from_history(text, result.notes)
  if by_spec then
    result.kind = "history"
    result.by_spec = by_spec
    result.ts = ts
  else
    result.notes[#result.notes + 1] = "status file holds neither a result nor a run history"
  end
  return result
end

return M
