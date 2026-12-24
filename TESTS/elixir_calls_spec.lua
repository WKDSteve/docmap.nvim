-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/elixir_calls_spec.lua — Elixir call edges over a whole tree.
--
-- The fixture's edges are counted by hand: `alias` (plain, `as:` and `{}`),
-- `import` with `only:`, a nested module, `__MODULE__` and both pipe shapes. A
-- `defp` is reached from its own module only; `&f/1` and `f.()` are no edges.
return function(H)
  local eq = H.eq

  local backend = require("docmap.core.lang_registry").get("elixir")
  eq(backend.emits_calls, true, "elixir: this backend returns call sites")

  local ok_elixir, has_elixir = pcall(vim.treesitter.language.add, "elixir")
  if not (ok_elixir and has_elixir) then
    print("n/a  elixir_calls: elixir parser not installed")
    return
  end

  local root = (vim.fn.getcwd():gsub("\\", "/")) .. "/TESTS/fixtures/excalls"
  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)

  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      eq(e.confidence, "exact", "elixir_calls: none of these is a guess")
      found[#found + 1] = ("%s#%s -> %s#%s"):format(e.from, e.from_fn, e.to, e.to_fn)
    end
  end
  table.sort(found)

  local main = "./lib/main.ex#Acme.Main."
  local inner = "./lib/main.ex#Acme.Main.Inner."
  local want = {
    main .. "run -> " .. main .. "helper",
    main .. "run -> " .. main .. "finish",
    main .. "run -> " .. inner .. "go",
    main .. "run -> ./lib/util.ex#Acme.Util.up",
    main .. "run -> ./lib/text.ex#Acme.Text.pad",
    main .. "run -> ./lib/math.ex#Acme.Math.double",
    main .. "run -> ./lib/imports.ex#Acme.Imports.shout",
    main .. "helper -> ./lib/util.ex#Acme.Util.up",
    main .. "finish -> " .. inner .. "go",
    inner .. "go -> " .. inner .. "deep",
  }
  table.sort(want)
  eq(table.concat(found, "\n"), table.concat(want, "\n"), "elixir_calls: the hand-counted edges")
  eq(#found, 10, "elixir_calls: the count")

  local external = {}
  for _, call in ipairs(ir.nodes["./lib/main.ex"].calls_external) do
    external[#external + 1] = call.module .. " " .. tostring(call.member)
  end
  eq(table.concat(external, ", "), "IO puts", "calls outside the tree")
end
