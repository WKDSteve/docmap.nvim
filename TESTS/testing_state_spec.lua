-- A spec builds its fixture and reads answers it expects to be tables; a nil there must crash and name the line.
---@diagnostic disable: need-check-nil
-- TESTS/testing_state_spec.lua -- the route `testing/state`: the test state per module from a `testing-export/1`
-- repository document (`docmap.testing.export_state`).
--
-- Every document here is invented. The one property that matters most: a module is green only on proof, so each
-- way of lacking the proof is tried and has to answer `unknown`.

return function(H)
  local eq, ok = H.eq, H.ok
  local api = require("docmap.core.api")
  local status = require("docmap.testing.status")

  local made = {}
  local function tmpdir()
    local d = (vim.fn.tempname():gsub("\\", "/"))
    vim.fn.mkdir(d, "p")
    made[#made + 1] = d
    return d
  end

  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fd = assert(io.open(path, "wb"))
    fd:write(text)
    fd:close()
  end

  local function module_file(root, name, requires)
    local lines =
      { ("---@module 'p.%s'"):format(name), ("--- Module %s of the fixture."):format(name) }
    lines[#lines + 1] = "local M = {}"
    for _, r in ipairs(requires or {}) do
      lines[#lines + 1] = ("local _ = require('%s')"):format(r)
    end
    lines[#lines + 1] = "return M"
    write(root .. "/lua/p/" .. name .. ".lua", table.concat(lines, "\n") .. "\n")
  end

  -- a <- b <- c, d alone, e with two specs. Specs: b, c (red), e twice.
  local root = tmpdir() .. "/p"
  write(root .. "/lua/p/init.lua", "---@module 'p'\n--- The fixture.\nreturn {}\n")
  module_file(root, "a")
  module_file(root, "b", { "p.a" })
  module_file(root, "c", { "p.b" })
  module_file(root, "d")
  module_file(root, "e")
  for _, spec in ipairs({
    { "b_spec", "p.b" },
    { "c_spec", "p.c" },
    { "e_spec", "p.e" },
    { "e2_spec", "p.e" },
  }) do
    write(
      root .. "/TESTS/" .. spec[1] .. ".lua",
      ("local m = require('%s')\nreturn function() end\n"):format(spec[2])
    )
  end
  require("docmap").generate({ root = root, source = "lua/p", title = "p", luals = false })

  -- A run a year ahead of the fixture's files. Relative to now: libuv on Windows answers file times in 32 bits, so
  -- a fixed far year would not do for the case below that moves a source past the run.
  local YEAR = 365 * 86400
  local LATER = os.date("!%Y-%m-%dT%H:%M:%SZ", os.time() + YEAR) --[[@as string]]
  local EARLIER = "2000-01-01T00:00:00Z"

  local function passed(file, extra)
    return vim.tbl_extend(
      "force",
      { file = file, status = "pass", stale = false, ts = LATER },
      extra or {}
    )
  end

  -- A repository document as testing.nvim writes it, plus the per-spec-file list this engine already reads.
  local function document(change)
    local doc = {
      schema = "testing-export/1",
      plugin = "testing.nvim",
      kind = "repo",
      form = "export",
      capabilities = { "repo", "spec_files" },
      local_read = true,
      repo = {
        ["local"] = {
          ts = LATER,
          verdict = "red",
          partial = false,
          stale = 1,
          commit = vim.NIL,
        },
      },
      cases = {
        { file = "TESTS/c_spec.lua", status = "fail", message = "SECRET-MESSAGE" },
      },
      cases_omitted = 0,
      spec_files = {
        passed("TESTS/b_spec.lua"),
        passed("TESTS/c_spec.lua", { status = "fail" }),
        passed("TESTS/e_spec.lua"),
      },
    }
    if change then
      change(doc)
    end
    return doc
  end

  local exports = tmpdir()
  local count = 0
  local function put(value)
    count = count + 1
    local path = ("%s/%d.json"):format(exports, count)
    write(path, type(value) == "string" and value or vim.json.encode(value))
    return path
  end

  local function ask(path, at)
    local res, err = api.answer(
      "testing/state",
      { root = at or root, out_dir = "docs/map", spec_export_file = path },
      nil
    )
    eq(err, nil, "testing/state answers")
    return res
  end

  local function by_module(res)
    local ir = require("docmap.core.artifact").load({ root = root, out_dir = "docs/map" })
    local out = {}
    for id, node in pairs(res.nodes) do
      out[ir.nodes[id].module] = node
    end
    return out
  end

  -- ------------------------------------------------- red, green, unknown

  local res = ask(put(document()))
  eq(res.available, true, "a usable document: available")
  local m = by_module(res)
  eq(m["p.c"].state, "red", "a module whose spec has a red case is red")
  eq(m["p.b"].state, "green", "a module whose only spec passed is green")
  eq(
    m["p.e"].state,
    "unknown",
    "a spec that never ran beside a passed one: the module is not green"
  )
  eq(m["p.e"].spec_count, 2, "both specs of e are counted")
  eq(m["p.e"].specs[1].state, "unknown", "the unproven spec is listed before the green one")
  eq(m["p.a"].state, "unknown", "reached only indirectly: unknown")
  eq(m["p.a"].spec_count, 0, "a has no spec of its own")
  eq(m["p.a"].indirect_count, 2, "b_spec and c_spec reach a")
  eq(m["p.d"].state, "unknown", "no spec at all: unknown")
  eq(m["p.d"].indirect_count, 0, "nothing reaches d")
  eq(
    table.concat({
      res.totals.modules,
      res.totals.with_specs,
      res.totals.indirect_only,
      res.totals.without_specs,
    }, " "),
    "6 3 1 2",
    "coverage: modules, with specs, indirect only, without (p itself and d)"
  )
  eq(m["p.b"].source, "lua/p/b.lua", "the source file of a module")
  eq(m["p"].source, "lua/p/init.lua", "an init module names its init.lua, not its directory id")
  eq(res.result.ts, LATER, "the date of the result")
  eq(res.result.per_spec, true, "the document has the per-spec list")
  eq(res.result.stale, 1, "the stale count of the run")
  ok(
    not require("docmap.core.json").encode(res):find("SECRET", 1, true),
    "no text of the document is copied into the answer"
  )

  -- ------------------------------------------------- no proof, no green

  local function b_state(change)
    local r = ask(put(document(change)))
    eq(r.available, true, "available")
    return by_module(r)["p.b"], r
  end

  local b, r = b_state(function(d)
    d.capabilities = { "repo" }
  end)
  eq(b.state, "unknown", "without the capability the list is not read")
  eq(r.result.per_spec, false, "and the answer says so")
  ok(r.notes[1]:find("no module can be green", 1, true), "with a note")

  b = b_state(function(d)
    d.spec_files = nil
    d.capabilities = { "repo" }
    d.cases = {}
    d.repo["local"].verdict, d.repo["local"].stale = "green", 0
  end)
  eq(b.state, "unknown", "a green run with no red case is no proof for a spec file")

  b = b_state(function(d)
    d.spec_files[1].stale = true
  end)
  eq(b.state, "unknown", "a stale spec file is not green")
  eq(b.specs[1].outdated, true, "it is outdated")

  b = b_state(function(d)
    d.spec_files[1].stale = nil
  end)
  eq(b.state, "unknown", "`stale` that is not said to be false is not green")

  b = b_state(function(d)
    d.spec_files[1].ts = EARLIER
  end)
  eq(b.state, "unknown", "a run older than the sources is not green")
  eq(b.specs[1].outdated, true, "it is outdated")

  b = b_state(function(d)
    d.spec_files[1].ts = nil
  end)
  eq(b.state, "unknown", "a status without the time of its run is not green")

  b = b_state(function(d)
    d.spec_files[1].status = "skip"
  end)
  eq(b.state, "unknown", "skipped cases: not green")

  b = b_state(function(d)
    d.spec_files[1].status = "error"
  end)
  eq(b.state, "red", "a red status in the list is red, with or without a listed case")

  b, r = b_state(function(d)
    d.local_read = false
  end)
  eq(b.state, "unknown", "local_read = false: unknown")
  eq(by_module(r)["p.c"].state, "unknown", "and no red either")

  b, r = b_state(function(d)
    d.repo["local"] = vim.NIL
  end)
  eq(b.state, "unknown", "no result recorded: unknown")
  eq(r.result.ts, nil, "and no date")

  local _, cut = b_state(function(d)
    d.cases_omitted = 7
  end)
  ok(cut.notes[#cut.notes]:find("7 red cases", 1, true), "a cut red list is said")

  -- A source two requires away changes after the run: the proof of b_spec is gone.
  local a_lua = root .. "/lua/p/a.lua"
  assert((vim.uv or vim.loop).fs_utime(a_lua, os.time() + 2 * YEAR, os.time() + 2 * YEAR))
  b = b_state()
  eq(b.state, "unknown", "a module the spec reaches is newer than the run: not green")
  assert((vim.uv or vim.loop).fs_utime(a_lua, os.time(), os.time()))
  eq(b_state().state, "green", "and green again when it is not")

  -- A spec root that cannot be listed: a spec there could require any module, so nothing is proven.
  local partly = api.answer("testing/state", {
    root = root,
    out_dir = "docs/map",
    spec_roots = { "no-such-folder" },
    spec_export_file = put(document()),
  }, nil)
  eq(by_module(partly)["p.b"].state, "unknown", "not every spec found: no module is green")
  eq(by_module(partly)["p.c"].state, "red", "red stays red")
  ok(partly.notes[1]:find("no module is green", 1, true), "and the answer says so")

  -- File times are whole seconds: a change in the second of the run may have come after it.
  local second = os.time() + 100
  assert((vim.uv or vim.loop).fs_utime(a_lua, second, second))
  local function at_time(t)
    return b_state(function(d)
      d.spec_files[1].ts = os.date("!%Y-%m-%dT%H:%M:%SZ", t)
    end)
  end
  eq(at_time(second).state, "unknown", "a source changed in the second of the run: not green")
  eq(at_time(second + 1).state, "green", "a run a second later is")
  assert((vim.uv or vim.loop).fs_utime(a_lua, os.time(), os.time()))

  local _, huge = b_state(function(d)
    d.cases_omitted = 1e308
  end)
  eq(huge.available, true, "an absurd count does not take the answer away")
  ok(not table.concat(huge.notes):find("red cases", 1, true), "and is not written out")

  -- A spec with a computed require may require any module.
  local dynamic = root .. "/TESTS/z_spec.lua"
  write(dynamic, "local n = 'p.b'\nrequire(n)\n")
  local b_dyn, r_dyn = b_state()
  eq(b_dyn.state, "unknown", "an unproven spec with a computed require: no module is green")
  ok(r_dyn.notes[1]:find("computed module name", 1, true), "and the answer says so")
  eq(by_module(r_dyn)["p.c"].state, "red", "red stays red beside it")
  eq(
    b_state(function(d)
      d.spec_files[#d.spec_files + 1] = passed("TESTS/z_spec.lua")
    end).state,
    "green",
    "proven passed, it takes nothing away"
  )
  vim.fn.delete(dynamic)

  -- A link below the spec root that leads out of the project: what a spec there requires is not known.
  local outside = tmpdir()
  write(outside .. "/far_spec.lua", "require('p.b')\n")
  local link = root .. "/TESTS/linked"
  local linked = (vim.uv or vim.loop).fs_symlink(outside, link, { dir = true, junction = true })
  if linked then
    local b_link, r_link = b_state()
    eq(b_link.state, "unknown", "a link out of the project below TESTS: no module is green")
    ok(r_link.notes[1]:find("no module is green", 1, true), "and the answer says so")
    assert((vim.uv or vim.loop).fs_unlink(link) or (vim.uv or vim.loop).fs_rmdir(link))
    eq(b_state().state, "green", "green again without the link")
  else
    print("n/a  no link can be made here (the link below the spec root)")
  end

  -- ------------------------------------------------- a document testing.nvim wrote

  -- `fixtures/testing_export/repo.json` is the unchanged repository document of `testing export` (testing.nvim
  -- 3ad2dc32) for an invented repository with one module and one spec that passed. The invented documents above
  -- have only the shape this file says they have; this one is the proof of the shape.
  do
    local demo = tmpdir() .. "/demo"
    write(demo .. "/lua/demo/init.lua", "---@module 'demo'\n--- The demo.\nreturn {}\n")
    write(demo .. "/lua/demo/a.lua", "---@module 'demo.a'\n--- Module a.\nlocal M = {}\nreturn M\n")
    write(demo .. "/TESTS/a_spec.lua", "local a = require('demo.a')\nreturn a\n")
    require("docmap").generate({ root = demo, source = "lua/demo", title = "demo", luals = false })
    -- the sources are older than the run of the document
    local before = 946684800
    for _, rel in ipairs({ "lua/demo/init.lua", "lua/demo/a.lua", "TESTS/a_spec.lua" }) do
      assert((vim.uv or vim.loop).fs_utime(demo .. "/" .. rel, before, before))
    end
    local real = vim.fs.joinpath(
      vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h"),
      "fixtures",
      "testing_export",
      "repo.json"
    )
    local answer = ask((real:gsub("\\", "/")), demo)
    eq(answer.available, true, "the written document is usable")
    eq(answer.result.per_spec, true, "it has the per-spec list")
    eq(answer.result.verdict, "green", "its verdict is read")
    eq(answer.result.ts, "2026-12-25T22:31:25Z", "and the time of its run")
    local ir = require("docmap.core.artifact").load({ root = demo, out_dir = "docs/map" })
    local states = {}
    for id, node in pairs(answer.nodes) do
      states[ir.nodes[id].module] = node.state
    end
    eq(states["demo.a"], "green", "a module whose spec passed is green")
  end

  -- ------------------------------------------------- documents that are refused

  local function refused(path, needle, what)
    local answer = ask(path)
    eq(answer.available, false, what .. ": not available")
    eq(answer.nodes, nil, what .. ": no states")
    ok(
      answer.reason:find(needle, 1, true),
      what .. ": says why (" .. tostring(answer.reason) .. ")"
    )
  end

  refused(nil, "no export file named", "no flag")
  refused(exports .. "/none.json", "does not exist", "a missing document")
  refused(exports, "not a regular file", "a folder")
  refused("relative/repo.json", "absolute path", "a relative path")
  refused(
    put(document(function(d)
      d.schema = "testing-export/2"
    end)),
    "not a testing-export/1 document",
    "another schema"
  )
  refused(
    put(document(function(d)
      d.kind = "fleet"
    end)),
    "kind = repo",
    "the fleet document"
  )
  refused(put("{ not json"), "not a JSON document", "broken JSON")
  refused(put(string.rep("[", 1000000)), "not a JSON document", "a document nested a million deep")

  -- A network share is refused before anything asks about it: the call that would ask is replaced, so that this
  -- spec reaches no other machine even without that refusal.
  local uv = vim.uv or vim.loop
  local safe_fs = require("docmap.core.safe_fs")
  local real_stat, real_windows, asked = uv.fs_stat, safe_fs.windows, {}
  safe_fs.windows = true
  uv.fs_stat = function(path, ...)
    if path:match("^[/\\][/\\]") then
      asked[#asked + 1] = path
      return nil
    end
    return real_stat(path, ...)
  end
  for _, share in ipairs({
    "\\\\host\\share\\repo.json",
    "//host/share/repo.json",
    "\\\\?\\UNC\\host\\share\\repo.json",
    "\\\\.\\pipe\\x",
  }) do
    local read, why = status.read_export(share)
    eq(read, nil, share .. ": not read")
    ok(why:find("network share", 1, true), share .. ": says why (" .. tostring(why) .. ")")
  end
  uv.fs_stat, safe_fs.windows = real_stat, real_windows
  eq(#asked, 0, "no network path was asked about")
  refused(put('"text"'), "not a JSON document", "a JSON string")

  local cap = status.MAX_EXPORT_BYTES
  status.MAX_EXPORT_BYTES = 64
  refused(put(document()), "larger than 64 bytes", "an oversized document")
  status.MAX_EXPORT_BYTES = cap

  -- ------------------------------------------------- the repository cannot name the file

  local good = put(document())
  write(
    root .. "/.docmap.json",
    vim.json.encode({ spec_export_file = good, spec_state_file = good })
  )
  local opts = require("docmap.config").build(root, {})
  eq(opts.spec_export_file, nil, ".docmap.json cannot set the export file")
  local from_config = api.answer("testing/state", opts, good)
  eq(from_config.available, false, "neither a key of the repository nor the route's parameter")
  ok(from_config.reason:find("no export file named", 1, true), "the flag is the only way in")
  vim.fn.delete(root .. "/.docmap.json")

  -- ------------------------------------------------- a project without specs

  local bare = tmpdir() .. "/q"
  write(bare .. "/lua/q/init.lua", "---@module 'q'\n--- Bare.\nreturn {}\n")
  require("docmap").generate({ root = bare, source = "lua/q", title = "q", luals = false })
  local none = ask(good, bare)
  eq(none.available, false, "no spec files: not '0 percent covered'")
  ok(none.reason:find("no spec files", 1, true), "and says so")

  -- ------------------------------------------------- a map source that is no repository path

  local map_path = root .. "/docs/map/module_map.json"
  local handle = assert(io.open(map_path, "rb"))
  local map_text = handle:read("*a")
  handle:close()
  local function source_of_b(value)
    local map = vim.json.decode(map_text)
    for _, node in pairs(map.nodes) do
      if node.module == "p.b" then
        node.source = value
      end
    end
    write(map_path, vim.json.encode(map))
    local node = ask(good).nodes["lua/p/b.lua"]
    return node and node.source, node
  end
  eq(source_of_b("lua\\p\\b.lua"), "lua/p/b.lua", "forward slashes")
  for what, value in pairs({
    ["an absolute path"] = "/etc/lua/p/b.lua",
    ["a rooted path with backslashes"] = "\\etc\\b.lua",
    ["a drive path"] = "C:/x/lua/p/b.lua",
    ["a drive-relative path"] = "C:b.lua",
    ["a drive path behind a resolved `..`"] = "lua/../C:/x/b.lua",
    ["a network share"] = "\\\\host\\share\\b.lua",
    ["a path out of the repository"] = "../outside/b.lua",
    ["a late climb out"] = "lua\\..\\..\\b.lua",
    ["a control character"] = "lua/p/\nb.lua",
  }) do
    local source, node = source_of_b(value)
    ok(node, what .. ": the module stays in the answer")
    eq(source, nil, what .. " is not passed on")
  end
  local _, sourceless = source_of_b(5)
  eq(sourceless, nil, "a source that is no string: no Lua module, not in the answer")
  write(map_path, map_text)

  -- ------------------------------------------------- hosts

  -- The entry point of the standalone engine writes no Specs column into committed files. It runs under a PUC Lua
  -- only, so the line that keeps it so is read here.
  local entry = assert(io.open(vim.fn.getcwd() .. "/standalone/docmap.lua", "rb"))
  local entry_source = entry:read("*a")
  entry:close()
  ok(
    entry_source:find("\nopts.spec_state = false", 1, true),
    "the standalone engine turns spec_state off"
  )

  ok(type(api.routes["testing/state"]) == "function", "listed in routes, so in --capabilities")
  eq(api.WRITES["testing/state"], nil, "it does not write")

  for _, dir in ipairs(made) do
    vim.fn.delete(dir, "rf")
  end
end
