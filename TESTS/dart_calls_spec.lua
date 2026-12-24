-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/dart_calls_spec.lua — Dart call edges over a whole tree.
--
-- The fixture's edges are counted by hand: the class's own methods, named and
-- unnamed constructors, relative imports with `show`, `hide` and `as`, and a
-- `part`. No call on a value, no parameter or local, no private or hidden name
-- across a file, nothing from a `package:` import.

return function(H)
  local eq, ok = H.eq, H.ok

  local explicit = os.getenv("DOCMAP_DART_PARSER")
  local ok_add, has_parser
  if explicit and explicit ~= "" then
    ok_add, has_parser = pcall(vim.treesitter.language.add, "dart", { path = explicit })
  else
    ok_add, has_parser = pcall(vim.treesitter.language.add, "dart")
  end

  local backend = require("docmap.core.lang_registry").get("dart")
  eq(backend.emits_calls, true, "dart: this backend returns call sites")

  if not (ok_add and has_parser) then
    print("n/a  dart_calls: dart parser not installed") -- CI does not build it
    return
  end

  local root = (vim.fn.getcwd():gsub("\\", "/")) .. "/TESTS/fixtures/dartcalls"
  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)

  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      eq(e.confidence, "exact", "dart_calls: none of these is a guess")
      found[#found + 1] = ("%s#%s -> %s#%s"):format(e.from, e.from_fn, e.to, e.to_fn)
    end
  end
  table.sort(found)

  local app = "./lib/app.dart"
  local run = app .. "#App.run -> "
  local util = "./lib/src/util.dart"
  local part = "./lib/app.part.dart"
  local want = {
    run .. app .. "#App.step",
    run .. app .. "#App.make",
    run .. app .. "#App.named",
    run .. util .. "#Store.Store",
    run .. util .. "#Store.empty",
    run .. util .. "#Store.load",
    run .. util .. "#helper",
    run .. "./lib/src/more.dart#extra",
    run .. "./lib/src/shown.dart#seen",
    run .. part .. "#inPart",
    run .. app .. "#top",
    app .. "#App.make -> " .. app .. "#App.named",
    app .. "#top -> " .. util .. "#helper",
    part .. "#inPart -> " .. app .. "#top",
    util .. "#Store.load -> " .. util .. "#helper",
  }
  table.sort(want)
  eq(table.concat(found, "\n"), table.concat(want, "\n"), "dart_calls: the hand-counted edges")
  ok(#found == 15, "dart_calls: the count")
end
