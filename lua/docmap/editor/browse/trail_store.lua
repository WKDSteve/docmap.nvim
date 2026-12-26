---@module 'docmap.editor.browse.trail_store'
--- Persistence for [`trail.lua`](trail.lua): the working trail across Neovim
--- restarts, plus named trails saved and reloaded on demand.
---
--- Split out rather than folded in because `trail.lua` being pure is a
--- property worth keeping — the whole pin model is driven from a headless
--- spec with no filesystem in sight, and that stops being true the moment it
--- opens a file. So this module is the only one here that touches disk, and it
--- learns about changes by *listening* (`trail.on_change`) rather than by
--- being called at each mutation. A mutation added later cannot forget to
--- persist.
---
--- ## Where
---
---   stdpath("state")/docmap.nvim/trails.json
---
--- `state`, not `data` and emphatically not the repository. A trail is
--- navigation state — where one reader happened to look — with no more claim
--- on the project than a jumplist has. Committing it would put one person's
--- reading path into everyone else's checkout, and `--check` would then have
--- an opinion about it.
---
--- ## Shape
---
--- ```json
--- {
---   "E:/repos/lib.nvim": {
---     "current": [ …pins… ],
---     "saved":   { "notify-refactor": [ …pins… ] }
---   }
--- }
--- ```
---
--- One file for every repository rather than one per root, because the whole
--- thing is a few kilobytes and a single read at startup beats a directory
--- scan. Roots are absolute paths used verbatim as keys: two checkouts of the
--- same project are genuinely two places to have looked around in.
---
--- ## When
---
--- Writes are debounced — pinning six things in a row is one write, not six —
--- with a synchronous flush on `VimLeavePre`, because the debounce timer is
--- exactly the thing that does not survive quitting.

local i18n = require("docmap.core.i18n")
local debounce = require("lib.nvim.debounce")
local mkdirp = require("lib.nvim.fs.mkdirp")
local notify = require("lib.nvim.notify").create("[DocBrowse]")
local trail = require("docmap.editor.browse.trail")

local M = {}

local FILE = "trails.json"
---Debounce before the trail file is written, in ms.
---
---`browse.trail_write_ms`: the dial between "a crash loses less" and "the
---disk is touched less". 400 suits a local SSD; a network home directory
---wants more.
---@return integer
local function write_ms()
  local ok, config = pcall(require, "docmap.config")
  if not ok or type(config.get) ~= "function" then
    return 400
  end
  local n = ((config.get() or {}).browse or {}).trail_write_ms
  return (type(n) == "number" and n >= 0) and n or 400
end

---In-memory mirror of the file, or nil before the first read.
---@type table<string, { current: Docmap.Browse.Pin[], saved: table<string, Docmap.Browse.Pin[]> }>|nil
local db = nil

---Roots already seeded into `trail` this session. A root is hydrated once:
---re-reading on every `browse.open()` would throw away pins made since.
---@type table<string, true>
local hydrated = {}

---@type table<string, true>
local dirty = {}

---What this instance has had in a root's trail (pin keys): a pin on disk that is not among them was made by another
---instance and is kept, one that is among them and gone from the trail was removed here.
---@type table<string, table<string, true>>
local known = {}

---Named trails this instance saved or deleted since its last write, per root.
---@type table<string, table<string, true>>
local touched = {}

---`lib.nvim.debounce` hands back a plain `{ call, cancel }` table, not a
---callable — annotating it as a function is what made `flush_soon()` a
---"attempt to call a table value" that nothing reported (see `M.schedule`).
---@type Lib.Debounce.Handle|nil
local flush_soon = nil
local attached = false

---Why a background write failed, as already reported since the last one that worked.
---@type table<string, true>
local told = {}

---Where the store lives.
---
---A function on the module rather than a constant, and every caller here goes
---through `M.path()` rather than a local — which is what lets the spec point
---the whole module at a temp file instead of writing into the user's real
---state directory while the suite runs.
---@return string
function M.path()
  local dir = tostring(vim.fn.stdpath("state"))
  return ((dir .. "/docmap.nvim/" .. FILE):gsub("\\", "/"))
end

---One pin, revalidated field by field, or nil.
---
---Container-shape checks alone (below) let a pin with the *wrong* field
---types through unchanged — a hand-edited or partially-truncated
---`current`/`saved` entry can decode as valid JSON while carrying, say, a
---table where `mode` belongs. That reaches `trail.lua`'s `M.key`, which
---`table.concat`s `pin.mode`/`.id`/`.fn`/`.sha` straight into a string and
---raises on anything that is not one — turning "load a corrupted trail"
---into "the next `p`/`d` on this root errors", exactly what this file's
---malformed-input posture exists to prevent. So every field is checked here,
---not only the containers around it, and a value of the wrong shape is
---dropped rather than trusted raw.
---
---`mode` and `label` are the two fields `trail.lua` always sets, so a pin
---missing either is not a pin this version ever wrote and is refused
---wholesale rather than patched with a placeholder.
---@param raw any
---@return Docmap.Browse.Pin|nil
local function sanitize_pin(raw)
  if type(raw) ~= "table" or type(raw.mode) ~= "string" or type(raw.label) ~= "string" then
    return nil
  end
  local function opt_string(v)
    return type(v) == "string" and v or nil
  end
  local function opt_int(v)
    return (type(v) == "number" and v == math.floor(v)) and v or nil
  end
  local dir = (raw.dir == "in" or raw.dir == "out") and raw.dir or nil
  return {
    mode = raw.mode,
    label = raw.label,
    id = opt_string(raw.id),
    fn = opt_string(raw.fn),
    sha = opt_string(raw.sha),
    dir = dir,
    depth = opt_int(raw.depth),
    detail = opt_string(raw.detail),
    source = opt_string(raw.source),
    line = opt_int(raw.line),
  }
end

---A cap on how many pins one list rehydrates.
---
---This is read once per session and the whole list is rendered every time
---Trail mode opens; a file that grew without bound (a stuck writer, a hand
---edit merging two exports) should degrade to "the newest kept" rather than
---to an unresponsive `:DocBrowse`. 500 is generous against the "about four
---places actually worth returning to" this module's own header describes as
---the normal case.
local MAX_PINS = 500

---A pin list, revalidated and capped.
---@param raw any
---@return Docmap.Browse.Pin[]
local function sanitize_list(raw)
  local out = {}
  if type(raw) ~= "table" then
    return out
  end
  for _, item in ipairs(raw) do
    local pin = sanitize_pin(item)
    if pin then
      out[#out + 1] = pin
      if #out >= MAX_PINS then
        break
      end
    end
  end
  return out
end

---Coerce whatever was decoded into the shape the rest of this file assumes.
---
---Defensive on purpose: this file lives in the user's state directory, where
---it can be edited, truncated by a full disk, or written by an older version
---of this plugin. A malformed entry must cost that root its pins, never an
---error on `:DocBrowse`. What is dropped here is copied aside first (`read_disk`).
---@param raw any
---@return table
local function normalize(raw)
  local out = {}
  if type(raw) ~= "table" then
    return out
  end
  for root, entry in pairs(raw) do
    if type(root) == "string" and type(entry) == "table" then
      local current = sanitize_list(entry.current)
      -- `vim.json` decodes an empty JSON object as an empty Lua table, which
      -- is indistinguishable from an empty array — harmless here, since both
      -- iterate to nothing.
      local clean_saved = {}
      if type(entry.saved) == "table" then
        for name, list in pairs(entry.saved) do
          if type(name) == "string" then
            clean_saved[name] = sanitize_list(list)
          end
        end
      end
      out[root] = { current = current, saved = clean_saved }
    end
  end
  return out
end

local read_disk

---The whole store, read once per session.
---
---A decode failure on non-empty content is not the same situation as no file
---existing at all: `M.flush` overwrites the *whole* file, so falling straight
---through to an empty `db` here means the next pin made in *any* repository
---silently replaces the corrupt file with a fresh one — taking every other
---root's saved trails down with it, not just the one that happened to trigger
---the write. `read_disk` keeps the original bytes beside the file first, and
---`M.flush` writes nothing over a file whose bytes are not safe.
---@return table
local function load()
  if not db then
    db = read_disk()
  end
  return db
end

---Keep the bytes of a broken store beside it: `<path>.corrupt`, then `.corrupt.2`, …, one per broken version.
---@param path string
---@param raw string
---@return boolean ok
---@return string? err
local function keep_broken(path, raw)
  local found, quarantine = pcall(require, "lib.nvim.fs.quarantine")
  if not found then
    return false, "lib.nvim.fs.quarantine is missing, update lib.nvim"
  end
  local _, ok, err = quarantine(path, raw)
  return ok, err
end

---Whether everything `was` holds is still in `is`; what only `is` has (the defaults `normalize` adds) does not count.
---@param was any
---@param is any
---@return boolean
local function kept_all(was, is)
  if type(was) ~= "table" or type(is) ~= "table" then
    return was == is
  end
  for key, value in pairs(was) do
    if not kept_all(value, is[key]) then
      return false
    end
  end
  return true
end

---The file as it is now. One that loses something on the way through `normalize` (an entry or a value of the wrong
---shape, pins over the cap) is copied like a broken one, since the next write holds only what is left.
---@return table
---@return string? err Set when the file must not be replaced: it cannot be read, or it needs a copy and has none.
read_disk = function()
  local path = M.path()
  local raw, read_err = require("lib.nvim.fs.read")(path)
  if not raw then
    local _, _, code = (vim.uv or vim.loop).fs_lstat(path)
    return {}, code ~= "ENOENT" and tostring(read_err) or nil
  end
  if raw == "" then
    return {}
  end
  local ok, decoded = pcall(vim.json.decode, raw, { luanil = { object = true, array = true } })
  -- a number or a list decodes too, but is no store: writing one over it loses it just the same
  local store = {}
  if ok and type(decoded) == "table" and (next(decoded) == nil or not vim.islist(decoded)) then
    store = normalize(decoded)
    if kept_all(decoded, store) then
      return store
    end
  end
  local kept, keep_err = keep_broken(path, raw)
  return store, not kept and tostring(keep_err) or nil
end

---@param root string
---@return table
local function entry(root)
  local store = load()
  store[root] = store[root] or { current = {}, saved = {} }
  return store[root]
end

---@param pins Docmap.Browse.Pin[]
---@return table<string, true>
local function keys_of(pins)
  local out = {}
  for _, pin in ipairs(pins) do
    out[trail.key(pin)] = true
  end
  return out
end

---The store to write: the file as another instance may have left it, with this instance's changes on top. Changes
---nothing in memory: a write that fails must leave all of it for the next one.
---@return table store
---@return table<string, table<string, true>> now   # `known` of the written roots, once the write succeeded
---@return string? err   # set when the file must not be replaced (`read_disk`)
local function merged()
  local store, err = read_disk()
  local now = {}
  for root in pairs(dirty) do
    local mine = entry(root)
    local theirs = store[root] or { current = {}, saved = {} }
    local current = trail.snapshot(root)
    local here, before = keys_of(current), known[root] or {}
    now[root] = keys_of(current)
    for _, pin in ipairs(theirs.current) do
      local key = trail.key(pin)
      if not here[key] and not before[key] and #current < MAX_PINS then
        current[#current + 1] = pin
      end
    end
    local saved = theirs.saved
    for name in pairs(touched[root] or {}) do
      saved[name] = mine.saved[name]
    end
    store[root] = { current = current, saved = saved }
  end
  return store, now, err
end

---Write the store now.
---
---The file is read again first, so what another Neovim instance wrote in between stays (`merged`); the write goes to
---a temp file that is renamed over the old one, so a crash leaves the previous file. A file that cannot be read, or
---that is broken and could not be copied, stays as it is; the changes are kept for the next flush.
---@return boolean ok
---@return string? err
function M.flush()
  -- Only `dirty` decides. A nil `db` is not "nothing to write" — it is "the
  -- file has not been read yet", which is the state every session starts in;
  -- `entry()` below reads it. Guarding on it too meant a pin made before
  -- anything had hydrated was reported as written and silently dropped.
  if not next(dirty) then
    return true
  end

  local store, now, unsafe = merged()
  local path = M.path()
  if unsafe then
    return false, ("%s stays as it is: %s"):format(path, unsafe)
  end

  local ok_dir, derr = mkdirp(vim.fs.dirname(path))
  if not ok_dir then
    return false, derr
  end

  local ok_enc, encoded = pcall(vim.json.encode, store)
  if not ok_enc then
    return false, tostring(encoded)
  end

  local ok_write, werr = require("lib.nvim.fs.write.atomic")(path, encoded)
  if not ok_write then
    return false, werr
  end
  -- only now: until the file holds them, the changes stay marked as ours
  db, dirty, touched, told = store, {}, {}, {}
  for root, keys in pairs(now) do
    known[root] = keys
  end
  return true
end

---`M.flush` for the writes nobody waits for: a failure is reported, once per cause.
local function flush_or_tell()
  local ok, err = M.flush()
  if ok then
    return
  end
  -- the name of a temp file (pid, time) is another one with every attempt, the cause is not
  local cause = tostring(err):gsub("%d+", "#")
  if told[cause] then
    return
  end
  told[cause] = true
  notify.warn(i18n.t("editor.browse.trail.not-saved", { error = tostring(err) }))
end

---Mark `root` as needing a write, and schedule one.
---@param root string
function M.schedule(root)
  dirty[root] = true
  if not flush_soon then
    flush_soon = debounce.new(flush_or_tell, write_ms())
  end
  -- `.call`, not `flush_soon(...)`: the handle is a plain table. Calling it
  -- raised, `trail.on_change` fans out under `pcall`, and the debounced write
  -- was therefore dead without ever saying so — the pins still reached disk,
  -- but only via `VimLeavePre` and the explicit flushes in `save_named` /
  -- `delete_named`.
  flush_soon.call()
end

---Subscribe to `trail` and arrange the exit flush. Idempotent.
---
---Called from `browse.open` rather than at require time, so merely requiring
---`docmap` never installs an autocmd in the user's editor — the same
---rule `command.setup()` follows for its user commands.
function M.attach()
  if attached then
    return
  end
  attached = true

  trail.on_change(function(root)
    M.schedule(root)
  end)

  -- The debounce timer is precisely what quitting does not wait for, so the
  -- last few pins would be the ones lost — the newest and most likely to
  -- matter.
  require("lib.nvim.bindings.autocmd").create("VimLeavePre", flush_or_tell, {
    group = "docmap.trail_store",
    desc = "docmap.editor.browse: persist pinned trails before quitting",
  })
end

---Seed `root`'s trail from disk, once per session.
---@param root string
---@return integer loaded
function M.hydrate(root)
  if hydrated[root] then
    return 0
  end
  hydrated[root] = true

  local list = entry(root).current
  known[root] = keys_of(list)
  if #list == 0 then
    return 0
  end
  -- Straight in, not through `merge`: this is a restore, so the trail is
  -- empty and there is nothing to deduplicate against. `hydrate` is also the
  -- one mutation that must not announce itself — see `trail.hydrate`.
  trail.hydrate(root, list)
  return #list
end

-- ── Named trails ────────────────────────────────────────────────────────────

---Names saved for `root`, sorted.
---@param root string
---@return string[]
function M.names(root)
  local out = {}
  for name in pairs(entry(root).saved) do
    out[#out + 1] = name
  end
  table.sort(out)
  return out
end

---Save `root`'s current trail under `name`.
---
---An existing name is overwritten, deliberately without asking: the user
---typed a name they have used before, and "save over it" is the only thing
---that can mean. Refusing would leave them re-typing a variant.
---@param root string
---@param name string
---@return boolean ok
---@return string? err
function M.save_named(root, name)
  name = vim.trim(name or "")
  if name == "" then
    return false, i18n.t("editor.browse.trail.needs-name")
  end
  if trail.count(root) == 0 then
    return false, i18n.t("editor.browse.trail.nothing-to-save")
  end
  entry(root).saved[name] = trail.snapshot(root)
  touched[root] = touched[root] or {}
  touched[root][name] = true
  dirty[root] = true
  return M.flush()
end

---Load the saved trail `name` into `root`'s current trail, additively.
---@param root string
---@param name string
---@return string name
---@return integer added
---@return integer skipped Already in the trail, and left alone.
function M.load_named(root, name)
  local list = entry(root).saved[name]
  if not list then
    return name, 0, 0
  end
  -- Copied, not shared: merging the stored table itself would make every
  -- later unpin edit the saved trail too.
  local copy = {}
  for i, p in ipairs(list) do
    local c = {}
    for k, v in pairs(p) do
      c[k] = v
    end
    copy[i] = c
  end
  local added, skipped = trail.merge(root, copy)
  return name, added, skipped
end

---Forget the saved trail `name`.
---@param root string
---@param name string
---@return boolean ok `false` without an `err`: there is no such trail.
---@return string? err Set when the file could not be written: it still holds the trail, the next flush tries again.
function M.delete_named(root, name)
  local saved = entry(root).saved
  if saved[name] == nil then
    return false
  end
  saved[name] = nil
  touched[root] = touched[root] or {}
  touched[root][name] = true
  dirty[root] = true
  return M.flush()
end

---Drop the in-memory mirror, the hydration marks, the attach flag and the
---`VimLeavePre` hook `attach` made (else every re-attach adds another one).
---Test-support: lets a spec point at a fresh file, and re-attach after
---`trail.reset()` has dropped this module's subscription, without needing a
---new Neovim.
function M.reset()
  db, hydrated, dirty, known, touched, told = nil, {}, {}, {}, {}, {}
  attached = false
  pcall(vim.api.nvim_clear_autocmds, { group = "docmap.trail_store" })
  -- The hook was made through lib.nvim, which keeps a record of it: forget
  -- that too, else its registry describes a hook that is gone (one per cycle).
  require("lib.nvim.bindings.autocmd").forget_group("docmap.trail_store")
end

return M
