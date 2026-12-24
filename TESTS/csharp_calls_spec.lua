-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/csharp_calls_spec.lua — C# call edges over a whole tree.
--
-- The fixture's edges are counted by hand: the type's own methods (the other
-- half of a partial class too), an alias, a `using static`, namespaces around
-- and `using`d, and the constructor. No call on a value or on `base`, nothing
-- two usings offer, no library.

return function(H)
  local eq, ok = H.eq, H.ok

  local explicit = os.getenv("DOCMAP_CSHARP_PARSER")
  local ok_add, has_parser
  if explicit and explicit ~= "" then
    ok_add, has_parser = pcall(vim.treesitter.language.add, "c_sharp", { path = explicit })
  else
    ok_add, has_parser = pcall(vim.treesitter.language.add, "c_sharp")
  end

  local backend = require("docmap.core.lang_registry").get("csharp")
  eq(backend.emits_calls, true, "csharp: this backend returns call sites")
  eq(backend.call_family, "dotnet")

  if not (ok_add and has_parser) then
    H.no_parser("c_sharp", "csharp_calls")
    return
  end

  local root = (vim.fn.getcwd():gsub("\\", "/")) .. "/TESTS/fixtures/cscalls"
  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)

  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      eq(e.confidence, "exact", "csharp_calls: none of these is a guess")
      found[#found + 1] = ("%s#%s -> %s#%s"):format(e.from, e.from_fn, e.to, e.to_fn)
    end
  end
  table.sort(found)

  local app = "./App/Program.cs"
  local config = "./App/Config.cs"
  local util = "./Util/Util.cs"
  local run = app .. "#Program.Run -> "
  local want = {
    app .. "#Program.Other -> " .. app .. "#Program.Helper",
    run .. app .. "#Program.Helper",
    run .. "./App/Program.Part.cs#Program.FromOtherPart",
    run .. config .. "#Config.Config",
    run .. config .. "#Config.Load",
    run .. "./Root.cs#Root.Ping",
    run .. "./Tools/Tools.cs#Hammer.Hit",
    run .. util .. "#MathUtil.Twice",
    run .. util .. "#Strings.Join",
    run .. util .. "#Text.Trim",
    config .. "#Config.Load -> " .. config .. "#Config.Parse",
  }
  table.sort(want)
  eq(table.concat(found, "\n"), table.concat(want, "\n"), "csharp_calls: the hand-counted edges")
  ok(#found == 11, "csharp_calls: eleven edges")
end
