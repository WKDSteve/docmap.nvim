-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/java_calls_spec.lua — Java call edges over a whole tree.
--
-- The fixture's edges are counted by hand: every call that names a function of
-- the tree through this file, an import or the package, and none of the calls
-- on a variable, `super`, an inherited name or an ambiguous one.

return function(H)
  local eq, ok = H.eq, H.ok

  local explicit = os.getenv("DOCMAP_JAVA_PARSER")
  local ok_add, has_java
  if explicit and explicit ~= "" then
    ok_add, has_java = pcall(vim.treesitter.language.add, "java", { path = explicit })
  else
    ok_add, has_java = pcall(vim.treesitter.language.add, "java")
  end

  local java = require("docmap.core.lang_registry").get("java")
  eq(java.emits_calls, true, "java: this backend returns call sites")
  eq(java.call_family, "jvm")

  if not (ok_add and has_java) then
    H.no_parser("java", "java_calls")
    return
  end

  local root = (vim.fn.getcwd():gsub("\\", "/")) .. "/TESTS/fixtures/javacalls"
  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)

  local found, external = {}, {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      eq(e.confidence, "exact", "java_calls: none of these is a guess")
      found[#found + 1] = ("%s#%s -> %s#%s"):format(e.from, e.from_fn, e.to, e.to_fn)
    end
  end
  for _, id in ipairs(ir.order) do
    for _, c in ipairs(ir.nodes[id].calls_external or {}) do
      external[#external + 1] = c.module .. "." .. c.member
    end
  end
  table.sort(found)

  local app = "./main/acme/app/App.java"
  local config = "./main/acme/app/Config.java"
  local want = {
    app .. "#App.other -> " .. app .. "#App.helper",
    app .. "#App.run -> " .. app .. "#App.helper",
    app .. "#App.run -> " .. config .. "#Config",
    app .. "#App.run -> " .. config .. "#Config.load",
    app .. "#App.run -> ./main/acme/tools/Hammer.java#Hammer.hit",
    app .. "#App.run -> ./main/acme/util/MathUtil.java#MathUtil.twice",
    app .. "#App.run -> ./main/acme/util/Strings.java#Strings.join",
    app .. "#Inner.go -> " .. app .. "#App.helper",
    config .. "#Config.load -> " .. config .. "#Config.parse",
    "./test/acme/app/AppTest.java#AppTest.loads -> " .. config .. "#Config.load",
  }
  table.sort(want)
  eq(table.concat(found, "\n"), table.concat(want, "\n"), "java_calls: the hand-counted edges")
  ok(#found == 10, "java_calls: ten edges")
  eq(
    table.concat(external, ","),
    "java.util.Collections.emptyList",
    "java_calls: a static import from outside the tree is counted as external"
  )
end
