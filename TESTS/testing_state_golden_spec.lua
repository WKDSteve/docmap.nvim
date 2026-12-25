-- A spec builds its fixture and reads answers it expects to be tables; a nil there must crash and name the line.
---@diagnostic disable: need-check-nil
-- TESTS/testing_state_golden_spec.lua -- `testing/state` read from a document testing.nvim really writes.
--
-- `fixtures/testing_export/alpha.nvim.json` is a byte copy of testing.nvim's golden repository document
-- (`TESTS/golden/testing-export-1/repos/alpha.nvim-356bf237c7fc.json`, testing.nvim@88ccebdf). The documents of
-- testing_state_spec are invented; this one holds the writer's field names and time format to the reader's.

return function(H)
  local eq = H.eq
  local api = require("docmap.core.api")

  local golden = vim.fn.getcwd() .. "/TESTS/fixtures/testing_export/alpha.nvim.json"
  local root = (vim.fn.tempname():gsub("\\", "/")) .. "/p"

  local function write(rel, text)
    local path = root .. "/" .. rel
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fd = assert(io.open(path, "wb"))
    fd:write(text)
    fd:close()
  end

  -- The two spec files the golden document lists: `a_spec` passed, `b_spec` is stale.
  local files = {
    "lua/p/init.lua",
    "lua/p/a.lua",
    "lua/p/b.lua",
    "TESTS/a_spec.lua",
    "TESTS/b_spec.lua",
  }
  write(files[1], "---@module 'p'\n--- The fixture.\nreturn {}\n")
  write(files[2], "---@module 'p.a'\n--- Module a of the fixture.\nreturn {}\n")
  write(files[3], "---@module 'p.b'\n--- Module b of the fixture.\nreturn {}\n")
  write(files[4], "local m = require('p.a')\nreturn function() end\n")
  write(files[5], "local m = require('p.b')\nreturn function() end\n")
  require("docmap").generate({ root = root, source = "lua/p", title = "p", luals = false })

  -- The golden run has a fixed date: the sources have to be older than it.
  local before_the_run = os.time({ year = 2026, month = 1, day = 1, hour = 12 })
  for _, rel in ipairs(files) do
    assert(vim.uv.fs_utime(root .. "/" .. rel, before_the_run, before_the_run))
  end

  local res, err = api.answer(
    "testing/state",
    { root = root, out_dir = "docs/map", spec_export_file = golden },
    nil
  )
  eq(err, nil, "testing/state answers")
  eq(res.available, true, "the real document is usable")
  eq(res.result.per_spec, true, "its per-spec list is read")
  eq(res.result.ts, "2026-10-31T11:00:00Z", "the date of the run")
  eq(res.result.verdict, "green", "the verdict of the run")

  local ir = require("docmap.core.artifact").load({ root = root, out_dir = "docs/map" })
  local m = {}
  for id, node in pairs(res.nodes) do
    m[ir.nodes[id].module] = node
  end
  eq(m["p.a"].state, "green", "a module whose only spec passed is green")
  eq(m["p.a"].specs[1].file, "TESTS/a_spec.lua", "proven by the spec of the document")
  eq(m["p.b"].state, "unknown", "a stale spec file of the document proves nothing")
  eq(m["p.b"].specs[1].outdated, true, "it is outdated")

  vim.fn.delete(vim.fs.dirname(root), "rf")
end
