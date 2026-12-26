-- TESTS/classes_spec.lua — core/classes.lua: which tables of a Lua file are classes, objects, types or modules
--
-- Each shape is one seen in the flotilla: the two sure signs of a class, the factory, and the counterexamples that
-- must not become classes (an annotated module table, a plain module table, a setmetatable proxy, a factory with one
-- function). Plus the override comment, the artifact and the pattern mark.

return function(H)
  local eq, ok = H.eq, H.ok
  local classes = require("docmap.core.classes")
  ---`H.eq` compares tables by identity.
  local function same(got, want, msg)
    ok(vim.deep_equal(got, want), msg .. ": got " .. vim.inspect(got))
  end

  local function scan(lines, rel)
    local out = {}
    for _, c in ipairs(classes.scan_source(table.concat(lines, "\n") .. "\n", rel or "lua/p/x.lua")) do
      out[c.name] = c
    end
    return out
  end

  local function ids(list)
    local out = {}
    for _, m in ipairs(list) do
      out[#out + 1] = m.id
    end
    return out
  end

  -- 1. annotation with `:` methods and `__index`: a class with constructor, fields, parent and method ids
  local found = scan({
    "---@class P.Lru : P.Base, P.Other # an ordered cache",
    "---@field size integer how many it holds",
    "---@field private head? table",
    "local Lru = {}",
    "Lru.__index = Lru",
    "",
    "function Lru.new(size)",
    "  return setmetatable({ size = size }, Lru)",
    "end",
    "",
    "function Lru:get(key)",
    "  return key",
    "end",
    "",
    "return Lru",
  }, "lua/p/memo/lru.lua")
  local lru = found["P.Lru"]
  ok(lru ~= nil, "class: found by its annotation name")
  eq(lru.kind, "class", "class: kind")
  eq(lru.reason, "index", "class: __index is the reason")
  eq(lru.var, "Lru", "class: the table's name in the code")
  eq(lru.id, "p.memo.lru#P.Lru", "class: id")
  eq(lru.constructor, "p.memo.lru#Lru.new", "class: constructor")
  same(ids(lru.methods), { "p.memo.lru#Lru.new", "p.memo.lru#Lru:get" }, "class: method ids")
  eq(lru.methods[1].self, false, "class: the constructor is no method on an instance")
  eq(lru.methods[2].self, true, "class: a `:` function is")
  same(lru.extends, { "P.Base", "P.Other" }, "class: parents")
  eq(lru.fields[1].name, "size", "class: field")
  eq(lru.fields[2].name, "head?", "class: a private field loses the word, not the name")
  eq(vim.tbl_count(found), 1, "class: the constructor is not an object of its own")

  -- 2. each sign on its own
  found = scan({
    "local Tree = {}",
    "Tree.__index = Tree",
    "function Tree.walk(self) end",
    "return Tree",
  })
  eq(found.Tree.kind, "class", "index alone: class")
  eq(found.Tree.methods[1].self, true, "index alone: a first parameter `self` is a method")
  found = scan({ "---@class P.Acc", "local A = {}", "function A:add() end", "return A" })
  eq(found["P.Acc"].reason, "annotation", "annotation with `:` methods: class")
  eq(found["P.Acc"].kind, "class", "annotation with `:` methods: kind")
  found = scan({
    "local B = {}",
    "B.__index = function(self, key)",
    "  return rawget(B, key)",
    "end",
    "return B",
  })
  eq(found.B.kind, "class", "__index as a function: class")

  eq(
    classes.module_of("lua/lib/lua/x/init.lua"),
    "lib.lua.x",
    "a folder called lua inside the module path stays"
  )

  found = scan({
    "local D = {}",
    "function D.__index(self, key)",
    "  return rawget(D, key)",
    "end",
    "return D",
  })
  eq(found.D and found.D.kind, "class", "__index as a function declaration: class")

  -- 3. counterexamples
  found = scan({ "---@class P.Health", "local M = {}", "function M.check() end", "return M" })
  eq(found["P.Health"].kind, "module", "annotated module with dot functions stays a module")
  same(
    scan({ "local M = {}", "function M.a() end", "function M.b() end", "return M" }),
    {},
    "plain module: not listed"
  )
  same(
    scan({ "local M = {}", "return setmetatable(M, { __index = function() end })" }),
    {},
    "a setmetatable proxy is no class"
  )
  same(
    scan({
      "local M = {}",
      "function M.one()",
      "  return { close = function() end }",
      "end",
      "return M",
    }),
    {},
    "one function is no object"
  )
  same(
    scan({ "local M = {}", "function M.opts()", "  return { a = 1, b = 2 }", "end", "return M" }),
    {},
    "a table of values is no object"
  )

  -- 4. factories
  found = scan({
    "local M = {}",
    "---@return P.Collector",
    "function M.collector()",
    "  local c = {}",
    "  function c.push() end",
    "  function c:flush() end",
    "  return c",
    "end",
    "function M.pair()",
    "  return { open = function() end, close = function() end }",
    "end",
    "return M",
  })
  eq(found["P.Collector"].kind, "object", "factory with a local table: object, named after @return")
  eq(found["P.Collector"].constructor, "p.x#M.collector", "factory: constructor")
  eq(found["M.pair"].kind, "object", "factory with a literal table: object")
  eq(found["M.pair"].reason, "factory", "factory: reason")

  found = scan({
    "local M = {}",
    "function M.io() return { open = function() end, close = function() end } end",
  })
  ok(found["M.io"] ~= nil, "factory written on one line: object")

  -- the shape of lib.nvim's throttle.new: local functions of the factory, returned by name
  found = scan({
    "local M = {}",
    "---@return P.Handle",
    "function M.new(fn)",
    "  local start",
    "  start = function() end",
    "  local function call() start() end",
    "  local function cancel() end",
    "  return { call = call, stop = cancel }",
    "end",
    "function M.opts(name, fn)",
    "  return { name = name, fn = fn }",
    "end",
    "local function a() end",
    "local function b() end",
    "function M.outer()",
    "  return { a = a, b = b }",
    "end",
    "return { a = a, b = b }",
  })
  eq(found["P.Handle"].kind, "object", "named local functions: object")
  same(
    ids(found["P.Handle"].methods),
    { "p.x#P.Handle.call", "p.x#P.Handle.stop" },
    "named local functions: the methods, under the names of the table"
  )
  eq(found["M.opts"], nil, "parameters in a table are no methods")
  eq(found["M.outer"], nil, "functions of the module are not those of the factory")

  found = scan({
    "local M = {}",
    "function M.quoted(k)",
    "  local function a() end",
    "  local b = function() end",
    "  return { ['a'] = a, [\"x\"] = b, [k] = a }",
    "end",
    "function M.nested()",
    "  local function call()",
    "    local function stop() end",
    "  end",
    "  local function flush() end",
    "  return { call = call, stop = stop, flush = flush }",
    "end",
  })
  same(
    ids(found["M.quoted"].methods),
    { "p.x#M.quoted.a", "p.x#M.quoted.x" },
    "a key written as a string has no quotes, a computed one is left out"
  )
  same(
    ids(found["M.nested"].methods),
    { "p.x#M.nested.call", "p.x#M.nested.flush" },
    "a local of an inner function is no method"
  )

  -- 5. types: fields only, above a table or on their own
  found = scan({
    "---@class P.Opts",
    "---@field name string",
    "",
    "---@class P.Spec",
    "---@field id string",
    "local DEFAULTS = {}",
  })
  eq(found["P.Opts"].kind, "type", "an annotation on its own: type")
  eq(found["P.Spec"].kind, "type", "fields above a table without functions: type")
  eq(found["P.Spec"].var, "DEFAULTS", "type: variable")

  -- 6. the user's word wins
  found = scan({
    "---@class P.Kept",
    "-- docmap: table",
    "local K = {}",
    "K.__index = K",
    "function K:run() end",
    "",
    "-- docmap: class",
    "local M = {}",
    "function M.run() end",
    "",
    "local F = {}",
    "-- docmap: table",
    "function F.make()",
    "  return { a = function() end, b = function() end }",
    "end",
  })
  same(
    { found["P.Kept"].kind, found["P.Kept"].reason },
    { "module", "user" },
    "docmap: table beats __index"
  )
  same(
    { found.M.kind, found.M.reason },
    { "class", "user" },
    "docmap: class beats the module shape"
  )
  eq(found["F.make"], nil, "docmap: table hides a factory")

  -- 7. two tables of one name keep two ids; CRLF reads the same
  found = classes.scan_source(
    "---@class P.T\r\n---@field a string\r\n\r\n---@class P.T\r\n---@field b string\r\n",
    "lua/p/t.lua"
  )
  same({ found[1].id, found[2].id }, { "p.t#P.T", "p.t#P.T:4" }, "a second one gets its line")

  -- 8. the node, the artifact and the pattern mark
  local root = (vim.fn.tempname():gsub("\\", "/"))
  local function write(rel, lines)
    local path = root .. "/" .. rel
    vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
    local fd = assert(io.open(path, "wb"))
    fd:write(table.concat(lines, "\n") .. "\n")
    fd:close()
  end
  write("lua/p/init.lua", { "---@module 'p'", "--- A module.", "local M = {}", "return M" })
  write("lua/p/reg.lua", {
    "---@module 'p.reg'",
    "--- A registry.",
    "local R = {}",
    "R.__index = R",
    "function R:add(name, x)",
    "  self[name] = x",
    "end",
    "return R",
  })
  local docmap = require("docmap")
  local ir = require("docmap.core.scan").scan(require("docmap.config").build(root))
  local reg
  for _, id in ipairs(ir.order) do
    if ir.nodes[id].source == "lua/p/reg.lua" then
      reg = ir.nodes[id]
    end
  end
  eq(reg.classes[1].id, "p.reg#R", "node: the class is on the file's node")
  require("docmap.core.patterns").attach(ir, {
    { path = "lua/p/reg.lua", pattern = "registry", confidence = 0.9, line = 6 },
    { path = "lua/p/reg.lua", pattern = "memoize", confidence = 0.5, line = 8 },
  })
  eq(#reg.classes[1].patterns, 1, "mark: only the finding inside a method")
  eq(reg.classes[1].patterns[1].pattern, "registry", "mark: which one")
  eq(reg.classes[1].kind, "class", "mark: it decides nothing")
  local decoded = vim.json.decode(docmap.to_json(ir), { luanil = { object = true, array = true } })
  local seen, empty
  for _, n in ipairs(decoded.nodes) do
    if n.source == "lua/p/reg.lua" then
      seen = n.classes
    elseif n.source == "lua/p/init.lua" then
      empty = n.classes
    end
  end
  eq(seen[1].kind, "class", "artifact: the class is in module_map.json")
  same(empty, {}, "artifact: a Lua file without one says so with an empty list")

  -- 9. the page: the classes travel without their method lists, and the page adds them to its types
  write(
    "lua/p/sub.lua",
    { "---@class P.Sub : P.Base", "local S = {}", "S.__index = S", "function S:go() end" }
  )
  local page = require("docmap.core.render.html").render(
    require("docmap.core.scan").scan(require("docmap.config").build(root)),
    {},
    require("docmap.config").build(root)
  )
  ok(page:find('"name":"P.Sub"', 1, true) ~= nil, "page: the class is in the payload")
  ok(page:find("codeClasses", 1, true) ~= nil, "page: and the script reads it")

  -- 10. the extraction cache: two files with one content keep their own ids, cold and warm
  local had = vim.env.DOCMAP_SCAN_CACHE
  vim.env.DOCMAP_SCAN_CACHE = root .. "/.cache"
  local same_text = { "local T = {}", "T.__index = T", "function T:x() end", "return T" }
  write("lua/p/a.lua", same_text)
  write("lua/p/b.lua", same_text)
  for round = 1, 2 do
    local full = docmap.scan_full(require("docmap.config").build(root, { scan_cache = true }))
    local got = {}
    for _, id in ipairs(full.order) do
      local n = full.nodes[id]
      if n.source == "lua/p/a.lua" or n.source == "lua/p/b.lua" then
        got[#got + 1] = n.classes[1] and n.classes[1].id
      end
    end
    table.sort(got)
    same(got, { "p.a#T", "p.b#T" }, "cache: round " .. round)
  end
  vim.env.DOCMAP_SCAN_CACHE = had

  vim.fn.delete(root, "rf")
end
