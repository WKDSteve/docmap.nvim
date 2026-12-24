-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/haskell_calls_spec.lua — Haskell call edges over a whole tree.
--
-- The fixture's edges are counted by hand: the module's own names, imported and
-- qualified ones (only what a module exports), backticks and `$`, calls in a
-- `where` block and in every equation. Nothing for a name the definition binds.
return function(H)
  local eq = H.eq

  local backend = require("docmap.core.lang_registry").get("haskell")
  eq(backend.emits_calls, true, "haskell: this backend returns call sites")

  local ok_haskell, has_haskell = pcall(vim.treesitter.language.add, "haskell")
  if not (ok_haskell and has_haskell) then
    H.no_parser("haskell", "haskell_calls")
    return
  end

  local root = (vim.fn.getcwd():gsub("\\", "/")) .. "/TESTS/fixtures/hscalls"
  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)

  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      eq(e.confidence, "exact", "haskell_calls: none of these is a guess")
      found[#found + 1] = ("%s#%s -> %s#%s"):format(e.from, e.from_fn, e.to, e.to_fn)
    end
  end
  table.sort(found)

  local main, math_ = "./src/Acme/Main.hs", "./src/Acme/Math.hs"
  local util, text = "./src/Acme/Util.hs", "./src/Acme/Text.hs"
  local want = {
    main .. "#run -> " .. util .. "#shout",
    main .. "#run -> " .. text .. "#pad",
    main .. "#run -> " .. main .. "#helper",
    main .. "#run -> " .. math_ .. "#add",
    main .. "#run -> " .. math_ .. "#double",
    main .. "#helper -> " .. text .. "#pad",
    main .. "#helper -> " .. math_ .. "#double",
    util .. "#shout -> " .. util .. "#up",
    math_ .. "#double -> " .. math_ .. "#twice",
  }
  table.sort(want)
  eq(table.concat(found, "\n"), table.concat(want, "\n"), "haskell_calls: the hand-counted edges")
  eq(#found, 9, "haskell_calls: the count")

  local external = {}
  for _, call in ipairs(ir.nodes["./src/Acme/Main.hs"].calls_external) do
    external[#external + 1] = call.module .. " " .. tostring(call.member)
  end
  eq(table.concat(external, ", "), "Data.Map findWithDefault", "calls outside the tree")
end
