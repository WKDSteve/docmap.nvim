-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/swift_calls_spec.lua — Swift call edges over a whole tree.
--
-- The fixture's edges are counted by hand: a type's methods and extensions, the
-- target's top-level functions, an imported target and `@testable import`. No
-- call on a value, no shadowed name, no target that is not imported.

return function(H)
  local eq, ok = H.eq, H.ok

  local explicit = os.getenv("DOCMAP_SWIFT_PARSER")
  local ok_add, has_parser
  if explicit and explicit ~= "" then
    ok_add, has_parser = pcall(vim.treesitter.language.add, "swift", { path = explicit })
  else
    ok_add, has_parser = pcall(vim.treesitter.language.add, "swift")
  end

  local backend = require("docmap.core.lang_registry").get("swift")
  eq(backend.emits_calls, true, "swift: this backend returns call sites")

  if not (ok_add and has_parser) then
    print("n/a  swift_calls: swift parser not installed") -- CI does not build it
    return
  end

  local root = (vim.fn.getcwd():gsub("\\", "/")) .. "/TESTS/fixtures/swiftcalls"
  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)

  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      eq(e.confidence, "exact", "swift_calls: none of these is a guess")
      found[#found + 1] = ("%s#%s -> %s#%s"):format(e.from, e.from_fn, e.to, e.to_fn)
    end
  end
  table.sort(found)

  local app = "./Sources/App/App.swift"
  local run = app .. "#App.run -> "
  local config = "./Sources/App/Config.swift"
  local ext = "./Sources/App/App+Ext.swift"
  local lib = "./Sources/Lib/Lib.swift"
  local want = {
    run .. app .. "#App.step",
    run .. app .. "#App.make",
    run .. ext .. "#App.inExtension",
    run .. config .. "#Config.load",
    run .. app .. "#helper",
    run .. lib .. "#libFunc",
    run .. lib .. "#Tool.go",
    ext .. "#App.inExtension -> " .. app .. "#App.step",
    "./Tests/AppTests/AppTests.swift#testLoad -> " .. config .. "#Config.load",
  }
  table.sort(want)
  eq(table.concat(found, "\n"), table.concat(want, "\n"), "swift_calls: the hand-counted edges")
  ok(#found == 9, "swift_calls: the count")
end
