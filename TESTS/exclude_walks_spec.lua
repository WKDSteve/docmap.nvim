---@diagnostic disable: need-check-nil
-- TESTS/exclude_walks_spec.lua -- `opts.exclude` holds for every walk over the
-- repository, not only the source scan: the test references check
-- (`core/check.lua`), test coverage (`core/coverage.lua`) and the staleness
-- check of `:DocBrowse` (`editor/browse/source.lua`) leave an excluded path
-- alone too (`scan.walk_included`). Each case puts a file under an excluded
-- directory that would change the result if it were read, and checks the
-- result once without and once with `exclude`.

return function(H)
  local eq, ok = H.eq, H.ok
  local scan = require("docmap.core.scan")
  local check = require("docmap.core.check")
  local coverage = require("docmap.core.coverage")
  local source = require("docmap.editor.browse.source")

  local root = H.canonical((H.tmpfile("_exclude_walks"):gsub("\\", "/")))
  local now = os.time()
  local function put(rel, lines)
    H.write(root .. "/" .. rel, lines)
  end
  local function touch(rel, at)
    vim.uv.fs_utime(root .. "/" .. rel, at, at)
  end

  put("lua/t/mod/init.lua", {
    "---@module 't.mod'",
    "--- A module with one export.",
    "local M = {}",
    "---Only mentioned by an excluded spec.",
    "function M.alive()",
    "  return true",
    "end",
    "return M",
  })
  touch("lua/t/mod/init.lua", now - 100)
  -- the specs: one ordinary, and one under an excluded directory that names
  -- a function the module does not have and calls the one it has
  put("SPECS/plain_spec.lua", { "return function() end" })
  put("SPECS/private/ghost_spec.lua", {
    "local mod = require('t.mod')",
    "return function()",
    "  return mod.alive(), mod.gone()",
    "end",
  })

  -- ------------------------------------------------ test-references-missing
  local function missing(exclude)
    local opts = {
      root = root,
      source = "lua/t",
      lua_root = "lua",
      tests_dir = "SPECS",
      extra_checks = {},
      exclude = exclude,
    }
    local ir = scan.scan(opts)
    local n = 0
    for _, f in ipairs(check.run(ir, opts)) do
      if f.check == "test-references-missing" then
        n = n + 1
      end
    end
    return n
  end
  eq(missing(nil), 1, "exclude walks: without exclude the ghost spec's mod.gone is reported")
  eq(missing({ "SPECS/private" }), 0, "exclude walks: an excluded spec is not read for references")

  -- ------------------------------------------------------------ coverage
  local function tested(exclude)
    local opts =
      { root = root, source = "lua/t", lua_root = "lua", tests_dir = "SPECS", exclude = exclude }
    local ir = scan.scan(opts)
    coverage.resolve(ir, opts)
    for _, id in ipairs(ir.order) do
      for _, fn in ipairs(ir.nodes[id].functions) do
        if fn.name == "M.alive" then
          return fn.tested
        end
      end
    end
  end
  eq(tested(nil), true, "exclude walks: without exclude the ghost spec marks M.alive tested")
  eq(
    tested({ "./SPECS/private/" }),
    false,
    "exclude walks: an excluded spec does not count as a test"
  )

  -- ------------------------------------------------- :DocBrowse staleness
  H.write(root .. "/docs/map/module_map.json", { vim.json.encode({ root = "lua/t", nodes = {} }) })
  touch("docs/map/module_map.json", now)
  put("lua/t/generated/new.lua", { "return {}" })
  touch("lua/t/generated/new.lua", now + 100)
  local function stale(exclude)
    return source.stale({ root = root, source = "lua/t", lua_root = "lua", exclude = exclude })
  end
  eq(stale(nil), true, "exclude walks: without exclude a newer generated file makes the map stale")
  eq(
    stale({ "lua/t/generated" }),
    false,
    "exclude walks: an excluded file does not make the map stale"
  )
  ok(stale({ "lua/t/gen" }) == true, "exclude walks: a prefix of a name is not the name")

  -- ------------------------------------------------------ walk_included
  local listed = scan.walk_included(root, root .. "/SPECS", { "SPECS/private/ghost_spec.lua" })
  local rel = {}
  for _, p in ipairs(listed) do
    rel[#rel + 1] = (p:gsub("\\", "/")):sub(#root + 2)
  end
  table.sort(rel)
  eq(
    table.concat(rel, ","),
    "SPECS/plain_spec.lua",
    "exclude walks: an excluded file is not listed"
  )
end
