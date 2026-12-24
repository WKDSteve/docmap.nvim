-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/scala_calls_spec.lua — Scala call edges over a whole tree.
--
-- The fixture's edges are counted by hand: object members, a renamed and a
-- wildcard import, top-level functions of the file and the package. No call on
-- a value, and no member of a companion object without the object's name.

return function(H)
  local eq, ok = H.eq, H.ok

  local explicit = os.getenv("DOCMAP_SCALA_PARSER")
  local ok_add, has_parser
  if explicit and explicit ~= "" then
    ok_add, has_parser = pcall(vim.treesitter.language.add, "scala", { path = explicit })
  else
    ok_add, has_parser = pcall(vim.treesitter.language.add, "scala")
  end

  local backend = require("docmap.core.lang_registry").get("scala")
  eq(backend.emits_calls, true, "scala: this backend returns call sites")
  eq(backend.call_family, "jvm")

  if not (ok_add and has_parser) then
    H.no_parser("scala", "scala_calls")
    return
  end

  local root = (vim.fn.getcwd():gsub("\\", "/")) .. "/TESTS/fixtures/scalacalls"
  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)

  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      eq(e.confidence, "exact", "scala_calls: none of these is a guess")
      found[#found + 1] = ("%s#%s -> %s#%s"):format(e.from, e.from_fn, e.to, e.to_fn)
    end
  end
  table.sort(found)

  local app = "./acme/app/App.scala"
  local main = app .. "#Main.main -> "
  local want = {
    main .. app .. "#Main.helper",
    main .. app .. "#App.build",
    main .. "./acme/app/Config.scala#Config.load",
    main .. "./acme/app/Shared.scala#shared",
    main .. "./acme/tools/Hammer.scala#Hammer.hit",
    main .. "./acme/util/Strings.scala#Strings.join",
    main .. "./acme/util/Strings.scala#Text.trim",
    app .. "#App.run -> " .. app .. "#App.step",
    app .. "#App.build -> " .. app .. "#App.setup",
    app .. "#top -> " .. app .. "#below",
  }
  table.sort(want)
  eq(table.concat(found, "\n"), table.concat(want, "\n"), "scala_calls: the hand-counted edges")
  ok(#found == 10, "scala_calls: ten edges")
end
