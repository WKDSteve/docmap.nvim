-- TESTS/patterns_layer_spec.lua — the design patterns of lib.nvim.patterns.detect reach the IR and module_map.json
--
-- docmap only passes the detector's findings on (pattern, confidence, uses_lib, line) to the node of the file they
-- sit in. It never detects and never re-weighs: a finding below 0.6 stays. The field is opt-in (`opts.patterns`).

return function(H)
  local eq, ok = H.eq, H.ok
  local docmap = require("docmap")
  local patterns = require("docmap.core.patterns")

  local has_detect = pcall(require, "lib.nvim.patterns.detect")

  local root = (vim.fn.tempname():gsub("\\", "/"))
  local function write(rel, body)
    local path = root .. "/" .. rel
    vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
    local fd = assert(io.open(path, "w"))
    fd:write(body)
    fd:close()
  end

  write("lua/p/init.lua", "---@module 'p'\n--- A module.\nlocal M = {}\nreturn M\n")
  write("lua/p/reg.lua", "---@module 'p.reg'\n--- A hand-built registry.\nlocal M = {}\nreturn M\n")

  local function build(extra)
    return require("docmap.config").build(root, extra)
  end

  -- 1. attach: pure hand-over, per node, sorted, nothing dropped or re-weighed
  local ir = require("docmap.core.scan").scan(build())
  local reg_node
  for _, id in ipairs(ir.order) do
    local n = ir.nodes[id]
    if n.source == "lua/p/reg.lua" then
      reg_node = n
    end
  end
  ok(reg_node ~= nil, "patterns layer: the fixture has the node of lua/p/reg.lua")
  eq(reg_node.patterns, nil, "patterns layer: a plain scan leaves the field absent")

  patterns.attach(ir, {
    { pattern = "debounce", path = "lua/p/reg.lua", line = 9, confidence = 0.5, uses_lib = false },
    { pattern = "registry", path = "lua/p/reg.lua", line = 3, confidence = 0.9, uses_lib = true },
    { pattern = "memoize", path = "lua/elsewhere.lua", line = 1, confidence = 1, uses_lib = false },
  })
  eq(
    #reg_node.patterns,
    2,
    "patterns layer: both findings of the file arrive, the low one included"
  )
  eq(reg_node.patterns[1].pattern, "registry", "patterns layer: sorted by line")
  eq(reg_node.patterns[1].confidence, 0.9, "patterns layer: confidence is the detector's own")
  eq(reg_node.patterns[1].uses_lib, true, "patterns layer: uses_lib is passed on")
  eq(reg_node.patterns[2].confidence, 0.5, "patterns layer: a finding below 0.6 is not hidden")

  -- 2. the artifact: a node with the field writes it, a node without writes null
  local doc = vim.json.decode(docmap.to_json(ir), { luanil = { object = true, array = true } })
  local found
  for _, n in ipairs(doc.nodes) do
    if n.path == "lua/p/reg.lua" then
      found = n
    end
  end
  ok(
    found ~= nil and found.patterns ~= nil,
    "patterns layer: module_map.json carries `patterns` on the node"
  )
  eq(found.patterns[2].pattern, "debounce", "patterns layer: ... with the findings in it")
  eq(
    doc.meta.schema,
    require("docmap.core.scan").SCHEMA,
    "patterns layer: the artifact reports the live schema"
  )
  ok(doc.meta.schema >= 7, "patterns layer: the field is schema 7 or later")

  -- 3. the config key: a boolean passes, the wrong type is refused, and the key is in the schema file
  local schema = vim.json.decode(table.concat(vim.fn.readfile("docs/docmap.schema.json"), "\n"))
  eq(
    schema.properties.patterns.type,
    "boolean",
    "patterns layer: docmap.schema.json declares `patterns` as boolean"
  )
  local file = require("docmap.config.file")
  ok(file.REPO_KEYS.patterns, "patterns layer: a repository may set `patterns` in .docmap.json")

  -- 4. scan_full only runs the detector when asked; with the real detector the hand-built registry is found
  if has_detect then
    write(
      "lua/p/reg.lua",
      "---@module 'p.reg'\n--- A hand-built registry.\nlocal M = {}\nlocal items = {}\n"
        .. "function M.register(name, fn)\n  items[name] = fn\nend\n"
        .. "function M.get(name)\n  return items[name]\nend\nreturn M\n"
    )
    local plain = docmap.scan_full(build())
    for _, id in ipairs(plain.order) do
      eq(
        plain.nodes[id].patterns,
        nil,
        "patterns layer: scan_full without the option sets no field"
      )
    end
    local full = docmap.scan_full(build({ patterns = true }))
    local got
    for _, id in ipairs(full.order) do
      if full.nodes[id].source == "lua/p/reg.lua" then
        got = full.nodes[id].patterns
      end
    end
    ok(
      got ~= nil and #got >= 1,
      "patterns layer: with `patterns` on, the registry of reg.lua is found"
    )
    eq(got[1].pattern, "registry", "patterns layer: ... as a registry")
    eq(got[1].uses_lib, false, "patterns layer: ... built by hand")
  end
end
