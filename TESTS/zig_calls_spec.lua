-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/zig_calls_spec.lua — Zig call edges over a whole tree.
--
-- The fixture's edges are counted by hand: a bare name looked up through the
-- containers around it, `self`, `@This()`, a type of the file and an imported
-- file. No method on a value, none of a nested type of another file.
return function(H)
  local eq = H.eq

  local backend = require("docmap.core.lang_registry").get("zig")
  eq(backend.emits_calls, true, "zig: this backend returns call sites")

  local ok_zig, has_zig = pcall(vim.treesitter.language.add, "zig")
  if not (ok_zig and has_zig) then
    H.no_parser("zig", "zig_calls")
    return
  end

  local root = (vim.fn.getcwd():gsub("\\", "/")) .. "/TESTS/fixtures/zigcalls"
  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)

  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      eq(e.confidence, "exact", "zig_calls: none of these is a guess")
      found[#found + 1] = ("%s#%s -> %s#%s"):format(e.from, e.from_fn, e.to, e.to_fn)
    end
  end
  table.sort(found)

  local main, util = "./src/main.zig", "./src/util.zig"
  local want = {
    main .. "#grow -> " .. main .. "#shrink",
    main .. "#grow -> " .. main .. "#reset",
    main .. "#grow -> " .. main .. "#helper",
    main .. "#run -> " .. main .. "#helper",
    main .. "#run -> " .. main .. "#reset",
    main .. "#run -> " .. util .. "#up",
    main .. "#helper -> " .. util .. "#up",
    util .. "#up -> " .. util .. "#down",
  }
  table.sort(want)
  eq(table.concat(found, "\n"), table.concat(want, "\n"), "zig_calls: the hand-counted edges")
  eq(#found, 8, "zig_calls: the count")

  local external = {}
  for _, call in ipairs(ir.nodes["./src/main.zig"].calls_external) do
    external[#external + 1] = call.module .. " " .. tostring(call.member)
  end
  eq(table.concat(external, ", "), "std debug.print", "calls outside the tree")
end
