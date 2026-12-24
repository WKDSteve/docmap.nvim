-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/erlang_calls_spec.lua — Erlang call edges over a whole tree.
--
-- The fixture's edges are counted by hand: a local call, `-import`, `mod:fun`,
-- `?MODULE` and a function an included header defines. An unexported function
-- is not reached from outside; `fun f/1` and `Mod:f()` are no edges.
return function(H)
  local eq = H.eq

  local backend = require("docmap.core.lang_registry").get("erlang")
  eq(backend.emits_calls, true, "erlang: this backend returns call sites")

  local ok_erlang, has_erlang = pcall(vim.treesitter.language.add, "erlang")
  if not (ok_erlang and has_erlang) then
    print("n/a  erlang_calls: erlang parser not installed")
    return
  end

  local root = (vim.fn.getcwd():gsub("\\", "/")) .. "/TESTS/fixtures/erlcalls"
  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)

  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      eq(e.confidence, "exact", "erlang_calls: none of these is a guess")
      found[#found + 1] = ("%s#%s -> %s#%s"):format(e.from, e.from_fn, e.to, e.to_fn)
    end
  end
  table.sort(found)

  local main, util = "./src/main.erl", "./src/util.erl"
  local want = {
    main .. "#run -> " .. main .. "#helper",
    main .. "#run -> ./src/text.erl#pad",
    main .. "#run -> " .. util .. "#up",
    main .. "#run -> ./src/helpers.hrl#included",
    util .. "#up -> " .. util .. "#twice",
    util .. "#twice -> " .. util .. "#secret",
  }
  table.sort(want)
  eq(table.concat(found, "\n"), table.concat(want, "\n"), "erlang_calls: the hand-counted edges")
  eq(#found, 6, "erlang_calls: the count")

  local external = {}
  for _, call in ipairs(ir.nodes["./src/main.erl"].calls_external) do
    external[#external + 1] = call.module .. " " .. tostring(call.member)
  end
  eq(table.concat(external, ", "), "lists map", "calls outside the tree")

  -- A file whose `-module` line is not written yet: `?MODULE` still means this file, and the scan goes on.
  local half = vim.fn.tempname() .. ".erl"
  vim.fn.writefile({ "run() -> ?MODULE:helper().", "helper() -> ok." }, half)
  local ran, _, calls = pcall(backend.scan_file, half)
  vim.fn.delete(half)
  eq(ran, true, "erlang_calls: a file without -module is scanned")
  eq(
    ran and calls[1] and calls[1].targets[1][1].name,
    "helper",
    "erlang_calls: ?MODULE without -module"
  )
end
