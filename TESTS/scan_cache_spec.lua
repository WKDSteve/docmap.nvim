-- TESTS/scan_cache_spec.lua — the per-file extraction cache (`core/scan_cache.lua`): a warm scan is the cold scan,
-- a changed file or setting is a miss, and an entry that is not ours is thrown away.
-- @cache-inputs lua/docmap/

return function(H)
  local ok, eq = H.ok, H.eq
  local scan = require("docmap.core.scan")
  local cache_mod = require("docmap.core.scan_cache")
  local json = require("docmap.core.json")

  local base = (vim.fn.tempname():gsub("\\", "/"))
  local root = base .. "/proj"
  local cdir = base .. "/cache"
  local own_env = vim.env.DOCMAP_SCAN_CACHE
  local own_max = cache_mod.MAX_ENTRIES

  local function write_module(name, body)
    H.write(root .. "/lua/proj/" .. name .. "/init.lua", body)
  end
  write_module("alpha", {
    "---@module 'proj.alpha'",
    "--- The first module.",
    "local M = {}",
    "-- TODO: tidy this",
    "---Adds one.",
    "---@param n integer",
    "---@return integer",
    "function M.inc(n)",
    "  return n + 1",
    "end",
    "return M",
  })
  write_module("beta", {
    "---@module 'proj.beta'",
    "--- The second module.",
    "local M = {}",
    "function M.twice(n)",
    "  return require('proj.alpha').inc(n) + 1",
    "end",
    "return M",
  })

  ---The entry files, found by walking the directory (no glob: its rules differ between systems).
  ---@return string[]
  local function entries()
    local out = {}
    for _, d in ipairs(vim.fn.readdir(cdir)) do
      if vim.fn.isdirectory(cdir .. "/" .. d) == 1 then
        for _, f in ipairs(vim.fn.readdir(cdir .. "/" .. d)) do
          out[#out + 1] = cdir .. "/" .. d .. "/" .. f
        end
      end
    end
    table.sort(out)
    return out
  end
  local function files()
    return #entries()
  end

  ---One scan of the project; returns the IR's JSON and what the cache did.
  local function run(extra)
    local cfg = require("docmap.config").build(root, extra or {})
    cfg.scan_cache = true
    local ir = scan.scan(cfg)
    return json.encode(ir), scan.last_cache, ir
  end

  local done, err = pcall(function()
    vim.env.DOCMAP_SCAN_CACHE = cdir

    -- cold, then warm: the same bytes, every file read from the cache the second time
    local cold, c1 = run()
    ok(c1 and c1.misses > 0 and c1.hits == 0, "cold: every file is read, none from the cache")
    eq(c1.stored, c1.misses, "cold: and every read result is stored")
    local n_cold = files()
    eq(n_cold, c1.stored, "cold: one entry file per stored result: " .. vim.inspect(entries()))
    local warm, c2 = run()
    eq(warm, cold, "warm: the serialised map is byte for byte the cold one")
    eq(c2.misses, 0, "warm: nothing is read again")
    eq(c2.hits, c1.misses, "warm: every result comes from the cache")
    eq(files(), n_cold, "warm: and nothing is added")

    -- `scan_file` and `markers` both key on the text of a file: it is hashed once
    local beta = table.concat(vim.fn.readfile(root .. "/lua/proj/beta/init.lua", "b"), "\n")
    local hashed, orig_sha = 0, vim.fn.sha256
    vim.fn.sha256 = function(s)
      hashed = hashed + (s == beta and 1 or 0)
      return orig_sha(s)
    end
    local ran, run_err = pcall(run)
    vim.fn.sha256 = orig_sha
    assert(ran, run_err)
    eq(hashed, 1, "warm: the text of a file is hashed once for both results")

    -- the clock is not the key: touching a file without changing it is a hit
    local alpha = root .. "/lua/proj/alpha/init.lua"
    vim.uv.fs_utime(alpha, os.time() + 3600, os.time() + 3600)
    local _, c3 = run()
    eq(c3.misses, 0, "touched, not changed: still a hit")

    -- one changed file is one set of misses, and the new content shows
    write_module("alpha", {
      "---@module 'proj.alpha'",
      "--- The first module.",
      "local M = {}",
      "---Adds one.",
      "function M.inc(n)",
      "  return n + 1",
      "end",
      "---Adds two.",
      "function M.inc2(n)",
      "  return n + 2",
      "end",
      "return M",
    })
    local changed, c4, ir4 = run()
    ok(c4.misses > 0 and c4.hits > 0, "changed file: it is read again, the other is not")
    local names = {}
    for _, f in ipairs(ir4.nodes["lua/proj/alpha"].functions) do
      names[#names + 1] = f.name
    end
    ok(
      vim.tbl_contains(names, "M.inc2"),
      "changed file: the new function is in the map: " .. vim.inspect(names)
    )
    ok(changed ~= cold, "changed file: the map changed")
    local _, c5 = run()
    eq(c5.misses, 0, "changed file: and the next scan is warm again")

    -- a setting the extractors read is part of the key
    local _, c6 = run({ snippet_max_lines = 3 })
    ok(c6.misses > 0, "snippet_max_lines: a different cap is a different entry")
    local _, c7 = run({ snippet_max_lines = 3 })
    eq(c7.misses, 0, "snippet_max_lines: and is warm on its own")

    -- an entry that is not ours is discarded and read as a miss
    -- (from a fresh directory, so that the entry picked is one the next scan reads, not a leftover of an older
    -- state of a file)
    vim.fn.delete(cdir, "rf")
    run()
    local entry = entries()[1]
    local good = H.slurp(entry)
    local function damaged(label, text)
      local fd = assert(io.open(entry, "wb"))
      fd:write(text)
      fd:close()
      local before = H.slurp(entry)
      local again, c = run()
      eq(again, run(), label .. ": the map is right")
      ok(c.misses >= 1, label .. ": the entry was a miss")
      ok(H.slurp(entry) ~= before, label .. ": and is replaced")
      fd = assert(io.open(entry, "wb"))
      fd:write(good)
      fd:close()
    end
    local head, body = good:match("^([^\n]*)\n(.*)$")
    damaged("truncated", good:sub(1, #good - 5))
    damaged("empty", "")
    damaged("body edited", head .. "\n" .. body .. " ")
    damaged("foreign header", "something else\n" .. body)
    damaged("other schema", (head:gsub(" 1 ", " 99 ", 1)) .. "\n" .. body)
    damaged("not json", head:gsub("%S+$", vim.fn.sha256("}{")) .. "\n}{")

    -- an entry that is ours by digest but not shaped like a result is a miss as well
    vim.fn.delete(cdir, "rf")
    local cold_again = run()
    local forged
    for _, f in ipairs(entries()) do
      local h, b = H.slurp(f):match("^([^\n]*)\n(.*)$")
      if b:find('"functions"', 1, true) then
        local nb = vim.json.encode({
          functions = 5,
          calls = {},
          requires = {},
          symbols = {},
          plugins = {},
          endpoints = {},
          bindings = {},
          loc = 1,
        })
        local fd = assert(io.open(f, "wb"))
        fd:write((h:gsub("%S+$", vim.fn.sha256(nb))), "\n", nb)
        fd:close()
        forged = true
        break
      end
    end
    ok(forged, "forged: an entry was found to forge")
    local again, cf = run()
    eq(again, cold_again, "forged: the map is right")
    ok(cf.misses >= 1, "forged: the ill-shaped entry was a miss")

    -- bounded: past the cap the oldest entries go
    cache_mod.MAX_ENTRIES = 2
    write_module("gamma", { "---@module 'proj.gamma'", "--- Third.", "local M = {}", "return M" })
    run()
    ok(files() <= 2, "cap: the directory is pruned to MAX_ENTRIES, " .. files() .. " left")
    cache_mod.MAX_ENTRIES = own_max

    -- prune by use: an entry a scan read is marked used, so an unread one that looks older goes first
    do
      local uv = vim.uv
      local function age(file, days)
        local t = os.time() - days * 24 * 60 * 60
        assert(uv.fs_utime(file, t, t))
      end
      local function mtime(file)
        return uv.fs_stat(file).mtime.sec
      end
      local plain = {
        name = "plain",
        scan_file = function()
          return {}, {}, {}, {}, {}, {}, 1, {}
        end,
      }
      local files_of = {}
      for _, name in ipairs({ "used", "unread" }) do
        files_of[name] = base .. "/" .. name .. ".lua"
        H.write(files_of[name], { "return '" .. name .. "'" })
      end

      vim.fn.delete(cdir, "rf")
      local first = assert(cache_mod.open({ scan_cache = true, root = root }))
      first:scan_file(plain, files_of.used)
      local used_entry = entries()[1]
      first:scan_file(plain, files_of.unread)
      local unread_entry
      for _, f in ipairs(entries()) do
        if f ~= used_entry then
          unread_entry = f
        end
      end
      -- the one that gets read is the older of the two
      age(used_entry, 20)
      age(unread_entry, 10)

      -- a warm scan stores nothing, and still marks what it read
      local marking = assert(cache_mod.open({ scan_cache = true, root = root }))
      marking:scan_file(plain, files_of.used)
      eq(marking.stored, 0, "used: the scan was warm")
      marking:prune()
      ok(os.time() - mtime(used_entry) < 3600, "used: a read entry gets a fresh mtime")
      ok(os.time() - mtime(unread_entry) > 3600, "used: an unread one keeps its age")

      -- at most once a day per project: the same project does not touch again right away
      age(used_entry, 20)
      local repeated = assert(cache_mod.open({ scan_cache = true, root = root }))
      repeated:scan_file(plain, files_of.used)
      repeated:prune()
      ok(os.time() - mtime(used_entry) > 3600, "used: not marked twice within the interval")

      -- with the stamp aged out it is marked again, and the eviction takes the unread entry
      for _, name in ipairs(vim.fn.readdir(cdir)) do
        if name:match("^used%-") then
          age(cdir .. "/" .. name, 2)
        end
      end
      age(used_entry, 20)
      cache_mod.MAX_ENTRIES = 2
      local third = base .. "/third.lua"
      H.write(third, { "return 3" })
      local next_scan = assert(cache_mod.open({ scan_cache = true, root = root }))
      next_scan:scan_file(plain, files_of.used)
      next_scan:scan_file(plain, third)
      next_scan:prune()
      cache_mod.MAX_ENTRIES = own_max
      ok(uv.fs_stat(used_entry) ~= nil, "used: the read entry is kept")
      eq(uv.fs_stat(unread_entry), nil, "used: the unread one is pruned first")
      vim.fn.delete(cdir, "rf")
    end

    -- off: no env and no option, or the env says so, and nothing is written
    vim.fn.delete(cdir, "rf")
    vim.env.DOCMAP_SCAN_CACHE = nil
    local cfg = require("docmap.config").build(root, {})
    cfg.scan_cache = nil
    scan.scan(cfg)
    eq(scan.last_cache, nil, "off: no option, no cache")
    vim.env.DOCMAP_SCAN_CACHE = "0"
    run()
    eq(scan.last_cache, nil, "off: DOCMAP_SCAN_CACHE=0 wins over the option")
    eq(vim.fn.isdirectory(cdir), 0, "off: nothing was created")
    vim.env.DOCMAP_SCAN_CACHE = cdir

    -- no grammar: a backend whose parser is missing is not cached either way
    local cache = assert(cache_mod.open({ scan_cache = true }))
    local calls = 0
    local ghost = {
      name = "ghost",
      grammar = "docmap_no_such_grammar",
      scan_file = function()
        calls = calls + 1
        return {}, {}, {}, {}, {}, {}, 0, {}
      end,
    }
    cache:scan_file(ghost, alpha)
    cache:scan_file(ghost, alpha)
    eq(calls, 2, "no grammar: read every time")
    eq(cache.stored + cache.hits, 0, "no grammar: nothing stored, nothing hit")

    -- a file with a NUL in it (a binary one) is read every time, and does not raise
    local binary = base .. "/binary.lua"
    local fd = assert(io.open(binary, "wb"))
    fd:write("local a = 1\0local b = 2\n")
    fd:close()
    local reads = 0
    local plain = {
      name = "plain",
      scan_file = function()
        reads = reads + 1
        return {}, {}, {}, {}, {}, {}, 1, {}
      end,
    }
    local cache3 = assert(cache_mod.open({ scan_cache = true }))
    local okb, errb = pcall(function()
      cache3:scan_file(plain, binary)
      cache3:scan_file(plain, binary)
    end)
    ok(okb, "NUL: no error (" .. tostring(errb) .. ")")
    eq(reads, 2, "NUL: read every time")
    eq(cache3.stored, 0, "NUL: nothing stored")

    -- a result JSON cannot hold unchanged is not stored
    local odd = {
      name = "odd",
      scan_file = function()
        return { [1] = { name = "a" }, [3] = { name = "c" } }, {}, {}, {}, {}, {}, 0, {}
      end,
    }
    local cache2 = assert(cache_mod.open({ scan_cache = true }))
    cache2:scan_file(odd, alpha)
    eq(cache2.stored, 0, "round trip: a result that would not come back equal is not stored")
  end)

  cache_mod.MAX_ENTRIES = own_max
  vim.env.DOCMAP_SCAN_CACHE = own_env
  vim.fn.delete(base, "rf")
  ok(done, "scan cache spec: " .. tostring(err))
end
