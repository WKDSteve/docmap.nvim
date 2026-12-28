-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/check_test_references_spec.lua — the `test-references-missing`
-- check in `core/check.lua`.
--
-- Its own file for the same reason `check_type_vs_class_spec.lua` has one:
-- this check reads real files from disk on both sides — the spec tree it
-- parses and the module source it reads a surface from — which the fake-IR
-- fixtures in `docmap_spec.lua` cannot exercise.
--
-- **Every negative case here is a false positive that was actually
-- measured**, not one imagined while writing the check. Run against three
-- real repositories, the first version of this check produced nine
-- findings and all nine were wrong: four re-exports, five runtime-assembled
-- surfaces, and one shadowing local. Those three shapes are the three
-- `must not fire` fixtures below, so a future simplification that looks
-- harmless fails here instead of on somebody's repository.

return function(H)
  local fmsg = require("docmap.core.findings").format
  local eq, ok = H.eq, H.ok
  local scan = require("docmap.core.scan")
  local check = require("docmap.core.check")

  local dr = (H.tmpfile("_test_refs"):gsub("\\", "/"))
  local function dwrite(rel, lines)
    local abs = dr .. "/" .. rel
    vim.fn.mkdir(vim.fn.fnamemodify(abs, ":h"), "p")
    local fd = assert(io.open(abs, "w"), "test-references spec: fixture must be writable")
    fd:write(table.concat(lines, "\n"))
    fd:close()
  end

  -- An ordinary module: a declared function, a module-scope constant, and
  -- a re-export by assignment. All three are real members.
  dwrite("lua/t/mod/init.lua", {
    "---@module 't.mod'",
    "--- An ordinary module.",
    "local M = {}",
    "M.CONST = 1",
    "local LAZY = {",
    '  renamed = "sub",',
    "}",
    "M.reexport = require('t.other').alive",
    "---A real export.",
    "function M.alive()",
    "  return true",
    "end",
    "return M",
  })

  -- A submodule of `t.mod`: a spec reaches it through the alias (`mod.sub`, like `kit.async` in lib.nvim).
  dwrite("lua/t/mod/sub.lua", {
    "---@module 't.mod.sub'",
    "--- A submodule.",
    "local M = {}",
    "---A real export.",
    "function M.go()",
    "  return true",
    "end",
    "return M",
  })

  dwrite("SPECS/submodule_spec.lua", {
    "local mod = require('t.mod')",
    "return function()",
    "  return mod.sub.go(), mod.renamed",
    "end",
  })

  dwrite("lua/t/other/init.lua", {
    "---@module 't.other'",
    "--- The re-export's source.",
    "local M = {}",
    "---A real export.",
    "function M.alive()",
    "  return true",
    "end",
    "return M",
  })

  -- A surface assembled at runtime: a lazy `__index` can answer for names
  -- that appear nowhere in the source.
  dwrite("lua/t/dyn/init.lua", {
    "---@module 't.dyn'",
    "--- A module with a lazy __index.",
    "local M = {}",
    "return setmetatable(M, {",
    "  __index = function(_, k)",
    "    return require('t.other')[k]",
    "  end,",
    "})",
  })

  -- The other runtime shape: the exported table is a call's result, so
  -- nothing static can enumerate it. This is `lib.nvim`'s `Path`, which
  -- gets its `new` from a class factory.
  dwrite("lua/t/factory/init.lua", {
    "---@module 't.factory'",
    "--- A module whose table comes from a factory.",
    "local P = require('t.other').build()",
    "return P",
  })

  dwrite("SPECS/good_spec.lua", {
    "local mod = require('t.mod')",
    "return function()",
    "  mod.alive()",
    "  return mod.CONST, mod.reexport",
    "end",
  })

  dwrite("SPECS/gone_spec.lua", {
    "local mod = require('t.mod')",
    "return function()",
    "  return mod.removed",
    "end",
  })

  -- The measured shadowing case: a local inside a function body reusing
  -- the name the file bound at chunk level.
  dwrite("SPECS/shadow_spec.lua", {
    "local mod = require('t.mod')",
    "return function()",
    "  local mod = { removed = 1 }",
    "  return mod.removed",
    "end",
  })

  dwrite("SPECS/dynamic_spec.lua", {
    "local dyn = require('t.dyn')",
    "local fac = require('t.factory')",
    "return function()",
    "  return dyn.anything, fac.new",
    "end",
  })

  -- The classes measured on the fleet on 2026-12-20, all four no defect of the spec:
  -- a field asserted to be gone, a seam the spec sets itself, `local a, b = require(…), require(…)`, and a
  -- table the module fills under computed keys.
  dwrite("lua/t/gen/init.lua", {
    "---@module 't.gen'",
    "--- A module that generates members.",
    "local M = {}",
    "for _, kind in ipairs({ 'a' }) do",
    "  M['x_' .. kind] = function() end",
    "end",
    "return M",
  })
  dwrite("SPECS/negative_spec.lua", {
    "local mod = require('t.mod')",
    "return function(eq, ok)",
    "  eq(mod.removed_a, nil, 'is gone')",
    "  ok(mod.removed_b == nil)",
    "  ok(not mod.removed_c)",
    "  assert.is_nil(mod.removed_d)",
    "end",
  })
  dwrite("SPECS/none_of_spec.lua", {
    "local mod = require('t.mod')",
    "return function(ok)",
    "  ok(not (mod.removed_e or mod.removed_f or mod.removed_g))",
    "end",
  })
  dwrite("SPECS/either_spec.lua", {
    "local mod = require('t.mod')",
    "return function(ok)",
    "  ok((mod.gone_either or mod.alive))",
    "end",
  })
  dwrite("SPECS/loop_spec.lua", {
    "local mod = require('t.mod')",
    "return function(list)",
    "  for _, mod in ipairs(list) do",
    "    list.last = mod.name",
    "  end",
    "end",
  })
  dwrite("SPECS/counter_spec.lua", {
    "local mod = require('t.mod')",
    "return function(list)",
    "  for mod = 1, 3 do",
    "    list[mod] = mod.name",
    "  end",
    "end",
  })
  dwrite("SPECS/seam_spec.lua", {
    "local mod = require('t.mod')",
    "return function()",
    "  local saved = mod.seam",
    "  mod.seam = function() end",
    "  return saved",
    "end",
  })
  dwrite("SPECS/multi_spec.lua", {
    "local mod, other = require('t.mod'), require('t.other')",
    "return function()",
    "  return mod.CONST, other.alive",
    "end",
  })
  -- `__` marks a metamethod or a test/debug hook and is not looked up; a single underscore is an ordinary field.
  dwrite("SPECS/dunder_spec.lua", {
    "local mod = require('t.mod')",
    "return function()",
    "  return mod.__debug_draw",
    "end",
  })
  dwrite("SPECS/underscore_spec.lua", {
    "local mod = require('t.mod')",
    "return function()",
    "  return mod._gone_private",
    "end",
  })
  dwrite("SPECS/computed_spec.lua", {
    "local gen = require('t.gen')",
    "return function()",
    "  return gen.x_a",
    "end",
  })

  -- `@see` of a declared class resolves; one of a name nothing declares does not.
  dwrite("lua/t/seeing/init.lua", {
    "---@module 't.seeing'",
    "--- A module that points at a class.",
    "---@class t.Klass",
    "local M = {}",
    "---@see t.Klass",
    "function M.f() end",
    "---@see t.NoSuchThing",
    "function M.g() end",
    "---@see other.tree.func",
    "function M.h() require('other.tree') end",
    "---@see nowhere.func",
    "function M.i() end",
    "return M",
  })

  local ir = scan.scan({ root = dr, source = "lua/t", lua_root = "lua" })
  local opts = {
    root = dr,
    source = "lua/t",
    lua_root = "lua",
    tests_dir = "SPECS",
    extra_checks = {},
  }
  local findings = check.run(ir, opts)

  local mine = {}
  for _, f in ipairs(findings) do
    if f.check == "test-references-missing" then
      mine[#mine + 1] = f
    end
  end

  local function in_file(name)
    for _, f in ipairs(mine) do
      if fmsg(f):find(name, 1, true) then
        return f
      end
    end
    return nil
  end

  -- The positive control. Without it the whole check is unproven: measured
  -- across three real repositories it fires zero times, which is the right
  -- answer for a healthy tree and no evidence at all that it works.
  local gone = in_file("gone_spec.lua")
  ok(gone ~= nil, "test-references-missing: fires on a spec naming a function that is gone")
  ---@cast gone -nil
  eq(
    gone.severity,
    "warn",
    "test-references-missing: warn, matching doc-references-missing's own class"
  )
  ok(
    fmsg(gone):find("removed", 1, true) ~= nil and fmsg(gone):find("t.mod", 1, true) ~= nil,
    "test-references-missing: names both the missing member and the module"
  )
  eq(gone.node, "lua/t/mod", "test-references-missing: attributed to the module, not the spec")

  eq(in_file("good_spec.lua"), nil, "test-references-missing: a declared function is a member")

  -- Each of the three below is a measured false positive, not a
  -- hypothetical one.
  ok(
    not (fmsg(gone):find("CONST", 1, true) or fmsg(gone):find("reexport", 1, true)),
    "test-references-missing: a constant and a re-export by assignment are members"
  )
  eq(
    in_file("shadow_spec.lua"),
    nil,
    "test-references-missing: a name bound twice in one file is not reasoned about — "
      .. "the shadowing local measured in runtime-analysis.nvim"
  )
  eq(
    in_file("dynamic_spec.lua"),
    nil,
    "test-references-missing: a module whose surface is built at runtime is left alone — "
      .. "the lazy __index and the class factory both measured in lib.nvim"
  )

  eq(
    in_file("submodule_spec.lua"),
    nil,
    "test-references-missing: a field that is a submodule of the aliased module is a member (kit.async)"
  )

  eq(
    in_file("negative_spec.lua"),
    nil,
    "test-references-missing: a field asserted to be absent (== nil, not, is_nil, an eq against nil) is no reference"
  )
  eq(
    in_file("none_of_spec.lua"),
    nil,
    "test-references-missing: `not (mod.a or mod.b)` asserts that both are absent"
  )
  ok(
    in_file("either_spec.lua") ~= nil,
    "test-references-missing: a part of an `or` without a `not` around it is a reference"
  )
  eq(
    in_file("loop_spec.lua") or in_file("counter_spec.lua"),
    nil,
    "test-references-missing: a loop variable of the same name is a second binding"
  )
  eq(
    in_file("seam_spec.lua"),
    nil,
    "test-references-missing: a field the spec assigns itself is a seam, read or written"
  )
  eq(
    in_file("multi_spec.lua"),
    nil,
    "test-references-missing: `local a, b = require(x), require(y)` pairs each name with its own module"
  )
  eq(
    in_file("computed_spec.lua"),
    nil,
    "test-references-missing: a table filled under computed keys has no enumerable surface"
  )

  eq(
    in_file("dunder_spec.lua"),
    nil,
    "test-references-missing: a field starting with `__` is not looked up"
  )
  ok(
    in_file("underscore_spec.lua") ~= nil,
    "test-references-missing: a field with one leading underscore is still looked up"
  )

  eq(#mine, 3, "test-references-missing: exactly three findings across the whole fixture")

  local dead = {}
  for _, f in ipairs(findings) do
    if f.check == "dead-see-target" then
      dead[#dead + 1] = fmsg(f)
    end
  end
  ok(
    #dead == 2
      and table.concat(dead, "\n"):find("t.NoSuchThing", 1, true) ~= nil
      and table.concat(dead, "\n"):find("nowhere.func", 1, true) ~= nil,
    "dead-see-target: a class and a name in a tree that is required from are targets, a name nothing declares is dead: "
      .. vim.inspect(dead)
  )

  -- Specs that name one missing member give findings that tie in `check.run`'s
  -- sort, so they come out in the order the tests directory was listed in --
  -- and that order is the host's. The map is compared byte for byte, so the
  -- same tree listed the other way round must give the same findings.
  for _, name in ipairs({ "a", "b", "c", "d" }) do
    dwrite("ORDER/" .. name .. "_spec.lua", {
      "local mod = require('t.mod')",
      "return function()",
      "  return mod.removed",
      "end",
    })
  end

  local safe_fs = require("docmap.core.safe_fs")

  ---Run `fn` with every directory handed out backwards, and put the host back
  ---whatever happens.
  local function listed_backwards(fn)
    local host = safe_fs.host
    local scandir, scandir_next = host.scandir, host.scandir_next
    host.scandir = function(path)
      local handle = scandir(path)
      if not handle then
        return nil
      end
      local names = {}
      local name = scandir_next(handle)
      while name do
        names[#names + 1] = name
        name = scandir_next(handle)
      end
      return names
    end
    host.scandir_next = function(names)
      return table.remove(names)
    end
    local ran, err = pcall(fn)
    host.scandir, host.scandir_next = scandir, scandir_next
    if not ran then
      error(err, 0)
    end
  end

  local function listing()
    local names = {}
    for _, e in ipairs(safe_fs.entries(dr, dr .. "/ORDER")) do
      names[#names + 1] = e.name
    end
    return table.concat(names, " ")
  end

  local order_opts = vim.tbl_extend("force", opts, { tests_dir = "ORDER" })
  local function stale_in_order()
    local seq = {}
    for _, f in ipairs(check.run(ir, order_opts)) do
      if f.check == "test-references-missing" then
        seq[#seq + 1] = fmsg(f)
      end
    end
    return seq
  end

  local forward_listing, forward = listing(), stale_in_order()
  eq(#forward, 4, "test-references-missing: one finding for each of the four specs")
  local backward_listing, backward
  listed_backwards(function()
    backward_listing, backward = listing(), stale_in_order()
  end)
  ok(
    backward_listing ~= forward_listing,
    "test-references-missing: the stand-in host does list the directory the other way round"
  )
  eq(
    table.concat(backward, "\n"),
    table.concat(forward, "\n"),
    "test-references-missing: the findings do not depend on the order the host lists the specs in"
  )
end
