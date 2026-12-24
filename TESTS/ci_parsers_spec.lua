-- TESTS/ci_parsers_spec.lua -- a tree-sitter grammar that CI builds cannot get lost unnoticed: `H.no_parser` fails there
-- instead of printing "n/a", and every grammar a spec asks it for is one that scripts/ci-setup.sh builds.

return function(H)
  local eq, ok = H.eq, H.ok

  ---@param vars table<string, string>
  ---@return boolean passed
  ---@return string said What was printed, or the error.
  local function no_parser(vars)
    local real, said = print, {}
    ---@diagnostic disable-next-line: duplicate-set-field
    _G.print = function(s)
      said[#said + 1] = s
    end
    local passed, err = pcall(H.no_parser, "cpp", "lang.cpp", function(name)
      return vars[name]
    end)
    _G.print = real
    return passed, passed and table.concat(said, "\n") or tostring(err)
  end

  local note = "n/a  lang.cpp: cpp parser not installed"
  local dir = "/x/.deps/ts-parsers"
  for name, vars in pairs({
    ["a local run"] = {},
    ["a local run with its own parsers"] = { DOCMAP_TS_PARSERS_DIR = dir },
    ["a CI job that builds no parsers"] = { CI = "true" },
    ["CI=false"] = { CI = "false", DOCMAP_TS_PARSERS_DIR = dir },
  }) do
    local passed, said = no_parser(vars)
    ok(passed, name .. " skips: " .. said)
    eq(said, note, name .. " says what is not checked")
  end
  local passed, said = no_parser({ CI = "true", DOCMAP_TS_PARSERS_DIR = dir })
  eq(passed, false, "with the parsers CI built, a missing one is a failure")
  ok(said:find("the cpp parser is missing", 1, true), "the failure names the parser: " .. said)

  -- the list of ci-setup.sh: `"<name> <commit>"`, pinned by a whole commit
  local built = {}
  local list = H.slurp("scripts/ci-setup.sh"):match("\nGRAMMARS=(%b())")
  for name, commit in list:gmatch('"([%w_-]+) ([^"]*)"') do
    ok(#commit == 40 and commit:match("^%x+$"), name .. " is pinned by a whole commit: " .. commit)
    built[name] = true
  end
  built.c = true -- Neovim ships it
  built.tsx = built.typescript -- the entry `typescript` builds both
  built.ocaml_interface = built.ocaml -- as does `ocaml`
  local asked = 0
  for _, path in ipairs(vim.fn.glob("TESTS/*_spec.lua", true, true)) do
    if not path:find("ci_parsers_spec", 1, true) then
      for lang in H.slurp(path):gmatch('H%.no_parser%("([%w_]+)"') do
        asked = asked + 1
        ok(
          built[lang],
          ("%s asks for %s, which scripts/ci-setup.sh does not build"):format(path, lang)
        )
      end
    end
  end
  ok(asked > 0, "the language specs ask through H.no_parser")
end
