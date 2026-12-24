-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/kotlin_calls_spec.lua — Kotlin call edges over a whole tree.
--
-- The fixture's edges are counted by hand: companion and object members,
-- top-level functions of this file, the package and imports, and one call into
-- a Java file of the same package. No call on a value, no shadowed name.

return function(H)
  local eq, ok = H.eq, H.ok

  local explicit = os.getenv("DOCMAP_KOTLIN_PARSER")
  local ok_add, has_parser
  if explicit and explicit ~= "" then
    ok_add, has_parser = pcall(vim.treesitter.language.add, "kotlin", { path = explicit })
  else
    ok_add, has_parser = pcall(vim.treesitter.language.add, "kotlin")
  end

  local backend = require("docmap.core.lang_registry").get("kotlin")
  eq(backend.emits_calls, true, "kotlin: this backend returns call sites")
  eq(backend.call_family, "jvm")

  if not (ok_add and has_parser) then
    print("n/a  kotlin_calls: kotlin parser not installed") -- CI does not build it
    return
  end

  local root = (vim.fn.getcwd():gsub("\\", "/")) .. "/TESTS/fixtures/kotlincalls"
  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)

  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      eq(e.confidence, "exact", "kotlin_calls: none of these is a guess")
      found[#found + 1] = ("%s#%s -> %s#%s"):format(e.from, e.from_fn, e.to, e.to_fn)
    end
  end
  table.sort(found)

  local app = "./acme/app/App.kt"
  local run = app .. "#App.run -> "
  local want = {
    app .. "#main -> " .. app .. "#helper",
    app .. "#App.create -> " .. app .. "#App.setup",
    run .. app .. "#App.step",
    run .. "./acme/app/Config.kt#Config.load",
    run .. "./acme/app/JUtil.java#JUtil.ping",
    run .. "./acme/app/Shared.kt#shared",
    run .. "./acme/tools/Tools.kt#Factory.build",
    run .. "./acme/tools/Tools.kt#hammer",
    run .. "./acme/util/Strings.kt#Strings.join",
    run .. "./acme/util/Strings.kt#slug",
  }
  table.sort(want)
  eq(table.concat(found, "\n"), table.concat(want, "\n"), "kotlin_calls: the hand-counted edges")
  ok(#found == 10, "kotlin_calls: ten edges")
end
