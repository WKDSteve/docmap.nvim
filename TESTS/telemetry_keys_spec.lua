-- TESTS/telemetry_keys_spec.lua — `telemetry_join.resolve` and the route `telemetry/keys`: the place in the source
-- behind each telemetry key.
--
-- Under test is the bookkeeping: every stored key is in exactly one of three lists. A key that quietly went missing
-- would read as "never called", and a place picked out of several would send somebody to the wrong function.
--
-- All data is made up; no telemetry store of this machine is read.

return function(H)
  local ok = H.ok
  ---`H.eq` compares tables by identity; every comparison here is by content.
  local function eq(got, want, name)
    ok(
      vim.deep_equal(got, want),
      ("%s: expected %s, got %s"):format(name, vim.inspect(want), vim.inspect(got))
    )
  end
  local join = require("docmap.core.telemetry_join")
  local api = require("docmap.core.api")

  local function fn(name, line, line_end)
    return { name = name, line = line, line_end = line_end }
  end
  local function node(id, module, functions)
    return { id = id, module = module, source = id, functions = functions }
  end

  local ir = { order = {}, nodes = {} }
  for _, n in ipairs({
    node("lua/app/core.lua", "app.core", {
      fn("M.read", 10, 14),
      fn("helper", 20, 21),
      -- `open` as the end of two names, and no function of exactly that name
      fn("M.open", 30, 31),
      fn("Stream.open", 40, 41),
      -- a local function beside the exported one that calls it
      fn("close", 50, 51),
      fn("M.close", 60, 61),
      -- one name, defined twice (two branches of an `if`)
      fn("M.path", 70, 71),
      fn("M.path", 80, 81),
      fn("twice", 90, 91),
      fn("twice", 95, 96),
    }),
    -- two files that claim one module
    node("lua/app/a.lua", "app.same", { fn("M.run", 1, 2), fn("M.only_a", 5, 6) }),
    node("lua/app/b.lua", "app.same", { fn("M.run", 3, 4) }),
  }) do
    ir.nodes[n.id] = n
    ir.order[#ir.order + 1] = n.id
  end

  local modules = {
    ["core.read"] = "app.core",
    ["core.helper"] = "lua/app/core.lua", -- the other convention: a node id
    ["core.open"] = "app.core",
    ["core.close"] = "app.core",
    ["core.path"] = "app.core",
    ["core.twice"] = "app.core",
    ["core.gone"] = "app.core",
    ["old.read"] = "app.removed",
    ["same.run"] = "app.same",
    ["same.only_a"] = "app.same",
  }
  local data = {
    modules = modules,
    functions = {
      ["core.read"] = { calls = 7 },
      ["servers.attach"] = { calls = 3 },
      plain = { calls = 1 },
    },
    days = {},
  }

  local got = join.resolve(ir, data)

  local function by_key(list)
    local out = {}
    for _, e in ipairs(list) do
      eq(out[e.key], nil, "resolve: " .. e.key .. " is listed once")
      out[e.key] = e
    end
    return out
  end
  local resolved, unresolved, ambiguous =
    by_key(got.resolved), by_key(got.unresolved), by_key(got.ambiguous)

  -- ------------------------------------------------ nothing goes missing
  local total = 0
  for key in pairs(vim.tbl_extend("keep", data.functions, modules)) do
    total = total + 1
    local n = (resolved[key] and 1 or 0)
      + (unresolved[key] and 1 or 0)
      + (ambiguous[key] and 1 or 0)
    eq(n, 1, "resolve: " .. key .. " is in exactly one list")
  end
  eq(#got.resolved + #got.unresolved + #got.ambiguous, total, "resolve: the counts add up")

  -- ------------------------------------------------------------ resolved
  eq(resolved["core.read"], {
    key = "core.read",
    module = "app.core",
    calls = 7,
    id = "lua/app/core.lua",
    file = "lua/app/core.lua",
    fn = "M.read",
    line = 10,
    line_end = 14,
  }, "resolve: file, line and name of a key")
  eq(resolved["core.helper"].line, 20, "resolve: a module given as node id")
  eq(resolved["core.helper"].calls, 0, "resolve: wrapped and never called is a zero")
  eq(resolved["same.only_a"].file, "lua/app/a.lua", "resolve: one of two files has the function")

  -- ---------------------------------------------------------- unresolved
  eq(
    unresolved["servers.attach"],
    { key = "servers.attach", calls = 3, reason = "no-module" },
    "resolve: a key without a module is named, with its calls"
  )
  eq(unresolved.plain.reason, "no-module", "resolve: a key without a dot too")
  eq(unresolved["old.read"].reason, "module-not-in-map", "resolve: a module the map lacks")
  eq(unresolved["core.gone"].reason, "function-not-in-map", "resolve: a function the map lacks")

  -- ----------------------------------------------------------- ambiguous
  local function lines(key)
    return vim.tbl_map(function(c)
      return c.line
    end, (ambiguous[key] or {}).candidates or {})
  end
  eq(lines("core.open"), { 30, 40 }, "resolve: two tails of one name are both named")
  eq(lines("core.close"), { 50, 60 }, "resolve: a local function and the export of its name")
  eq(lines("core.path"), { 70, 80 }, "resolve: two definitions of one name, no line is picked")
  eq(lines("core.twice"), { 90, 95 }, "resolve: also when the name matches exactly")
  eq(lines("same.run"), { 1, 3 }, "resolve: two files of one module name are both named")
  eq(ambiguous["same.run"].candidates[2].file, "lua/app/b.lua", "resolve: with their files")

  for _, list in pairs(got) do
    local keys = vim.tbl_map(function(e)
      return e.key
    end, list)
    local sorted = vim.deepcopy(keys)
    table.sort(sorted)
    eq(keys, sorted, "resolve: sorted by key")
  end

  eq(
    join.resolve(ir, { modules = {}, functions = {}, days = {} }),
    { resolved = {}, unresolved = {}, ambiguous = {} },
    "resolve: no keys, three empty lists"
  )

  -- ------------------------------------------------ the rows stay as they were
  local rows = {}
  for _, r in ipairs(join.rows(ir, data)) do
    rows[#rows + 1] = r.ir_key
  end
  table.sort(rows)
  eq(rows, {
    "lua/app/b.lua#M.run",
    "lua/app/core.lua#M.read",
    "lua/app/core.lua#close",
    "lua/app/core.lua#helper",
    "lua/app/core.lua#twice",
  }, "rows: matches what it matched before")

  -- ----------------------------------------------------------- the route
  local MOD = "runtime-analysis.telemetry"
  local real = package.loaded[MOD]
  local asked = {}
  package.loaded[MOD] = {
    load = function(namespace)
      asked[#asked + 1] = namespace
      return namespace == "made-up" and data or nil
    end,
    load_snapshot = function(_, name)
      return name == "before" and { modules = {}, functions = {}, days = {} } or nil
    end,
  }
  local host = (vim.fn.tempname():gsub("\\", "/"))
  vim.fn.mkdir(host .. "/docs/map", "p")
  local map = assert(io.open(host .. "/docs/map/module_map.json", "wb"))
  local list = vim.tbl_map(function(id)
    return ir.nodes[id]
  end, ir.order)
  map:write(vim.json.encode({ nodes = list }))
  map:close()

  local opts = { root = host, telemetry_namespace = "made-up" }
  local called, err = pcall(function()
    local answer = api.answer("telemetry/keys", opts)
    eq(answer.available, true, "route: available")
    eq(answer.namespace, "made-up", "route: names the namespace")
    eq(answer.map, "docs/map/module_map.json", "route: names the map the lines come from")
    eq(answer.counts, {
      resolved = #got.resolved,
      unresolved = #got.unresolved,
      ambiguous = #got.ambiguous,
    }, "route: a count for each list")
    eq(answer.resolved, got.resolved, "route: the same places from the map on disk")
    eq(answer.unresolved, got.unresolved, "route: the unresolved keys by name")
    eq(answer.ambiguous, got.ambiguous, "route: the ambiguous keys by name")

    eq(api.answer("telemetry/keys", opts, "before").counts.resolved, 0, "route: a named snapshot")
    local missing = api.answer("telemetry/keys", opts, "nope")
    eq(missing.available, false, "route: an unknown snapshot")
    eq(missing.reason, "snapshot not found", "route: and says so")
    local none = api.answer("telemetry/keys", { root = host, telemetry_namespace = "other" })
    eq(none.reason, "no data", "route: nothing stored")
    eq(api.telemetry_keys({ root = host }).reason, "no namespace", "route: no namespace")
    eq(#api.telemetry(opts).rows, 5, "route: `telemetry` still answers its rows")
  end)
  package.loaded[MOD] = real
  ok(called, "route: does not throw (" .. tostring(err) .. ")")
end
