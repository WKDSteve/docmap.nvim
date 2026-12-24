-- TESTS/check_cost_spec.lua — a line with nothing to find costs the checks no pattern
--
-- `dead-readme-link` and `test-references-missing` walk whole files line by
-- line. Nearly every line is prose or code without a link, a fence or the
-- exported name, and running each of the patterns over all of them was 40 % of
-- the time of all checks on a warm scan. They look for a plain substring first.
-- What they answer is pinned in `check_readme_links_spec.lua` and
-- `check_test_references_spec.lua`; this counts the work.

return function(H)
  local eq = H.eq
  local docmap = require("docmap")
  local check = require("docmap.core.check")

  local PROSE = "plain words without any mark"
  local CODE = "local filler = 1"
  local root = (H.tmpfile("_check_cost"):gsub("\\", "/"))

  local prose = { "# t", "[gone](gone.md)", "" }
  local code = { "---@module 't'", "--- Module.", "local EXPORTS = {}", "EXPORTS.alive = 1" }
  for _ = 1, 100 do
    prose[#prose + 1] = PROSE
    code[#code + 1] = CODE
  end
  code[#code + 1] = "return EXPORTS"
  H.write(root .. "/lua/t/init.lua", code)
  H.write(root .. "/lua/t/README.md", prose)
  H.write(root .. "/TESTS/t_spec.lua", { "local t = require('t')", "return t.alive, t.vanished" })

  local opts = require("docmap.config").build(root, { source = "lua/t", lua_root = "lua" })
  opts.scan_cache = nil
  local ir = docmap.scan_full(opts)

  local calls = { [PROSE] = 0, [CODE] = 0 }
  local own = { match = string.match, gsub = string.gsub }
  for name, fn in pairs(own) do
    ---@diagnostic disable-next-line: assign-type-mismatch
    string[name] = function(s, ...) -- luacheck: ignore 122 142
      if calls[s] then
        calls[s] = calls[s] + 1
      end
      return fn(s, ...)
    end
  end
  local ran, findings = pcall(check.run, ir, opts)
  for name, fn in pairs(own) do
    string[name] = fn -- luacheck: ignore 122 142
  end
  assert(ran, findings)

  local seen = {}
  for _, f in ipairs(findings) do
    seen[f.check] = (seen[f.check] or 0) + 1
  end
  eq(seen["dead-readme-link"], 1, "check cost: the README was read: its dead link is reported")
  eq(
    seen["test-references-missing"],
    1,
    "check cost: the module was read: the gone member is reported"
  )
  eq(calls[PROSE], 0, "check cost: no pattern runs over a plain line of a README")
  -- one look from the end of the file for its `return` meets the last of them
  H.ok(calls[CODE] <= 2, "check cost: nor over a line of code without the name: " .. calls[CODE])

  vim.fn.delete(root, "rf")
end
