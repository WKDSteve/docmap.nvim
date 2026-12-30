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

  -- What stands in for Neovim (`standalone/`) is part of the engine too: an entry made with another shim is not read.
  do
    local host = base .. "/host.lua"
    local function engine()
      cache_mod.reset()
      return cache_mod.engine()
    end
    local editor = engine()
    ok(editor, "scan cache: an engine hash under the editor")
    H.write(host, { "return 1" })
    vim.standalone_files = { host }
    local one = engine()
    H.write(host, { "return 2" })
    local two = engine()
    vim.standalone_files = { base .. "/none.lua" }
    local unread = engine()
    vim.standalone_files = nil
    ok(one and one ~= editor, "scan cache: a standalone host has an engine hash of its own")
    ok(two and two ~= one, "scan cache: and another one once its shim changed")
    eq(unread, false, "scan cache: a shim that cannot be read is no cache")
    eq(engine(), editor, "scan cache: the hash under the editor is the same as before")
  end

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
    local ok_run, run_err = pcall(run)
    vim.fn.sha256 = orig_sha
    assert(ok_run, run_err)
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

    -- the facts of the spec files, which `coverage` and `check` read after `scan`: the whole pipeline
    do
      local docmap = require("docmap")
      local proj = root
      local spec = proj .. "/TESTS/alpha_spec.lua"
      H.write(spec, {
        'local alpha = require("proj.alpha")',
        "return function()",
        "  return alpha.inc(1), alpha.vanished",
        "end",
      })
      ---@return string answer, table? counts, integer parses Spec files parsed.
      local function full(on)
        local cfg = require("docmap.config").build(proj, {})
        cfg.scan_cache = on ~= false or nil
        local text, parses = H.slurp(spec), 0
        local orig = vim.treesitter.get_string_parser
        vim.treesitter.get_string_parser = function(src, ...)
          parses = parses + (src == text and 1 or 0)
          return orig(src, ...)
        end
        local ran, ir, findings = pcall(docmap.scan_full, cfg)
        vim.treesitter.get_string_parser = orig
        assert(ran, ir)
        return json.encode(ir) .. vim.inspect(findings), scan.last_cache, parses
      end
      local function facts_entry()
        for _, f in ipairs(entries()) do
          if H.slurp(f):find('"module_of"', 1, true) then
            return f
          end
        end
      end

      vim.fn.delete(cdir, "rf")
      vim.env.DOCMAP_SCAN_CACHE = nil
      local plain, no_cache, plain_parses = full(false)
      eq(no_cache, nil, "facts, off: no cache")
      eq(plain_parses, 1, "facts, off: the spec is parsed once per scan")
      eq(vim.fn.isdirectory(cdir), 0, "facts, off: nothing was created")
      vim.env.DOCMAP_SCAN_CACHE = cdir
      ok(plain:find("vanished", 1, true) ~= nil, "facts: check reports the member that is gone")

      local cold_full, cold_n, cold_parses = full()
      eq(cold_full, plain, "facts, cold: the map and the findings of a scan without a cache")
      eq(cold_parses, 1, "facts, cold: parsed once")
      eq(cold_n.stored, files(), "facts, cold: the counts include the entries stored after `scan`")
      local entry_file = assert(facts_entry(), "facts, cold: an entry holds them")
      local warm_full, warm_n, warm_parses = full()
      eq(warm_full, plain, "facts, warm: byte for byte the same")
      eq(warm_parses, 0, "facts, warm: the spec is not parsed")
      eq(warm_n.misses, 0, "facts, warm: nothing is read again")

      -- a damaged entry, and one that is ours by digest but of another shape, are misses
      local whole = H.slurp(entry_file)
      local h, b = whole:match("^([^\n]*)\n(.*)$")
      local function forged_body(change)
        local d = vim.json.decode(b)
        change(d)
        local nb = vim.json.encode(d)
        return (h:gsub("%S+$", vim.fn.sha256(nb))) .. "\n" .. nb
      end
      for label, bytes in pairs({
        truncated = whole:sub(1, #whole - 5),
        empty = "",
        ["no names"] = forged_body(function(d)
          d.names = nil
        end),
        ["members not a list"] = forged_body(function(d)
          d.members = { x = d.members[1] }
        end),
        ["a member without a row"] = forged_body(function(d)
          d.members[1].row = nil
        end),
        ["a module that is a number"] = forged_body(function(d)
          d.module_of.alpha = 5
        end),
      }) do
        local out = assert(io.open(entry_file, "wb"))
        out:write(bytes)
        out:close()
        local answer, n, parses = full()
        eq(answer, plain, "facts, " .. label .. ": the answer is right")
        eq(n.misses .. " " .. parses, "1 1", "facts, " .. label .. ": one miss, one parse")
        eq(H.slurp(entry_file), whole, "facts, " .. label .. ": and the entry is whole again")
      end

      -- entries read after `scan` are marked used, and the clean-up runs even when a stage raises
      local function clean_up(label, module, broken)
        for _, f in ipairs(entries()) do
          local t = os.time() - 20 * 24 * 60 * 60
          assert(vim.uv.fs_utime(f, t, t))
        end
        for _, name in ipairs(vim.fn.readdir(cdir)) do
          if name:match("^used%-") then
            vim.fn.delete(cdir .. "/" .. name)
          end
        end
        local cfg = require("docmap.config").build(proj, {})
        cfg.scan_cache = true
        local mod = module and require(module)
        local own = mod and mod[broken]
        if mod then
          mod[broken] = function(...)
            own(...)
            error("stage broke", 0)
          end
        end
        local ran, why = pcall(docmap.scan_full, cfg)
        if mod then
          mod[broken] = own
          eq(
            tostring(ran) .. " " .. tostring(why),
            "false stage broke",
            label .. ": the error comes through"
          )
        else
          assert(ran, why)
        end
        ok(
          os.time() - vim.uv.fs_stat(entry_file).mtime.sec < 3600,
          label .. ": the facts are marked used"
        )
        eq(cache_mod.current(), nil, label .. ": no cache stays open")
      end
      clean_up("facts, warm")
      clean_up("facts, coverage raises", "docmap.core.coverage", "resolve")
      clean_up("facts, check raises", "docmap", "check")

      -- a changed spec is read again, alone
      H.write(spec, { 'local alpha = require("proj.alpha")', "return alpha.inc" })
      local changed_full, changed_n, changed_parses = full()
      eq(changed_n.misses .. " " .. changed_parses, "1 1", "facts, changed spec: one miss")
      eq(changed_full:find("vanished", 1, true), nil, "facts, changed spec: the finding is gone")
      vim.fn.delete(proj .. "/TESTS", "rf")
    end

    -- the total size: past the limit the longest unused entries go, never one this scan read
    do
      local uv = vim.uv
      local own_total = cache_mod.MAX_TOTAL_BYTES
      local plain = {
        name = "plain",
        scan_file = function()
          return {}, {}, {}, {}, {}, {}, 1, {}
        end,
      }
      ---A fresh directory with one entry per name; the first is the oldest. Each takes one block of 4 KB.
      ---@return table<string, string> sources, table<string, string> entry_of
      local function fill(labels)
        vim.fn.delete(cdir, "rf")
        local sources, entry_of, known = {}, {}, {}
        local writer = assert(cache_mod.open({ scan_cache = true, root = root }))
        for i, name in ipairs(labels) do
          sources[name] = base .. "/size_" .. name .. ".lua"
          H.write(sources[name], { "return '" .. name .. "'" })
          writer:scan_file(plain, sources[name])
          for _, f in ipairs(entries()) do
            if not known[f] then
              known[f], entry_of[name] = true, f
            end
          end
          local t = os.time() - (30 - i) * 24 * 60 * 60
          assert(uv.fs_utime(entry_of[name], t, t))
        end
        return sources, entry_of
      end
      ---Which of the entries are left, in the order of `labels`.
      local function left(labels, entry_of)
        return table.concat(
          vim.tbl_filter(function(name)
            return uv.fs_stat(entry_of[name]) ~= nil
          end, labels),
          " "
        )
      end
      ---A scan that reads `reads` and stores one new entry, under a limit of `blocks` entries. The project was marked
      ---as used a moment ago, so the entries it reads keep their old mtime: only the scan itself knows it read them.
      local function scan_under(blocks, sources, reads, store)
        local fd =
          assert(io.open(("%s/used-%s"):format(cdir, vim.fn.sha256(root):sub(1, 16)), "wb"))
        fd:close()
        cache_mod.MAX_TOTAL_BYTES = blocks * 4096
        local c = assert(cache_mod.open({ scan_cache = true, root = root }))
        for _, name in ipairs(reads) do
          c:scan_file(plain, sources[name])
        end
        eq(c.hits, #reads, "size: what is read comes from the cache")
        if store then
          local new = base .. "/size_new.lua"
          H.write(new, { "return 'new'" })
          c:scan_file(plain, new)
        end
        c:prune()
        cache_mod.MAX_TOTAL_BYTES = own_total
      end

      local labels = { "a", "b", "c", "d" }
      local sources, entry_of = fill(labels)
      scan_under(3, sources, {}, true)
      eq(left(labels, entry_of), "c d", "size: the longest unused entries go first")
      eq(files(), 3, "size: and no more than needed: two old ones and the new one fill the limit")

      sources, entry_of = fill(labels)
      scan_under(3, sources, { "a" }, true)
      eq(
        left(labels, entry_of),
        "a d",
        "size: an entry this scan read stays, though it is the oldest"
      )

      sources, entry_of = fill(labels)
      scan_under(1, sources, { "a", "b", "c" }, true)
      eq(left(labels, entry_of), "a b c", "size: also when what it read is larger than the limit")

      sources, entry_of = fill(labels)
      scan_under(5, sources, {}, true)
      eq(left(labels, entry_of), "a b c d", "size: exactly at the limit nothing goes")

      sources, entry_of = fill(labels)
      scan_under(1, sources, { "a" }, false)
      eq(left(labels, entry_of), "a b c d", "size: a scan that stored nothing deletes nothing")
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
