-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/ocaml_calls_spec.lua — OCaml call edges over a whole tree.
--
-- The fixture's edges are counted by hand: `open`, a module alias, a qualified
-- name, `|>` and `@@`, `let rec ... and`. A name the `.mli` leaves out is
-- private, a parameter shadows, a `let` cannot call a later one, and what sits
-- in a submodule is no function of the map.
return function(H)
  local eq = H.eq

  local backend = require("docmap.core.lang_registry").get("ocaml")
  eq(backend.emits_calls, true, "ocaml: this backend returns call sites")

  local ok_ocaml, has_ocaml = pcall(vim.treesitter.language.add, "ocaml")
  if not (ok_ocaml and has_ocaml) then
    H.no_parser("ocaml", "ocaml_calls")
    return
  end

  local ok_ocaml_interface, has_ocaml_interface =
    pcall(vim.treesitter.language.add, "ocaml_interface")
  if not (ok_ocaml_interface and has_ocaml_interface) then
    H.no_parser("ocaml_interface", "ocaml_calls")
    return
  end

  local root = (vim.fn.getcwd():gsub("\\", "/")) .. "/TESTS/fixtures/mlcalls"
  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)

  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      eq(e.confidence, "exact", "ocaml_calls: none of these is a guess")
      found[#found + 1] = ("%s#%s -> %s#%s"):format(e.from, e.from_fn, e.to, e.to_fn)
    end
  end
  table.sort(found)

  local main, util = "./lib/main.ml", "./lib/util.ml"
  local text = "./lib/text.ml"
  local want = {
    main .. "#helper -> " .. text .. "#pad",
    main .. "#run -> " .. util .. "#shout",
    main .. "#run -> " .. util .. "#up",
    main .. "#run -> " .. text .. "#pad",
    main .. "#run -> " .. main .. "#helper",
    main .. "#even -> " .. main .. "#odd",
    main .. "#odd -> " .. main .. "#even",
    util .. "#shout -> " .. util .. "#up",
  }
  table.sort(want)
  eq(table.concat(found, "\n"), table.concat(want, "\n"), "ocaml_calls: the hand-counted edges")
  eq(#found, 8, "ocaml_calls: the count")
end
