-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/asm_calls_spec.lua — Assembly call edges over a whole tree.
--
-- The fixture's edges are counted by hand. A call is a call instruction with a
-- label: in this file, in an included one, or published by one file of the
-- tree. No jump, no register or address, nothing written inside a macro. No
-- grammar is involved, so this runs everywhere.
return function(H)
  local eq = H.eq

  local backend = require("docmap.core.lang_registry").get("asm")
  eq(backend.emits_calls, true, "asm: this backend returns call sites")

  local root = (vim.fn.getcwd():gsub("\\", "/")) .. "/TESTS/fixtures/asmcalls"
  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)

  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      eq(e.confidence, "exact", "asm_calls: none of these is a guess")
      found[#found + 1] = ("%s#%s -> %s#%s"):format(e.from, e.from_fn, e.to, e.to_fn)
    end
  end
  table.sort(found)

  local main, lib = "./src/main.s", "./src/lib.s"
  local want = {
    main .. "#_start -> " .. main .. "#setup",
    main .. "#_start -> " .. lib .. "#puts_line",
    main .. "#setup -> ./src/macros.inc#helper",
    lib .. "#puts_line -> " .. lib .. "#internal",
  }
  table.sort(want)
  eq(table.concat(found, "\n"), table.concat(want, "\n"), "asm_calls: the hand-counted edges")
  eq(#found, 4, "asm_calls: the count")
end
