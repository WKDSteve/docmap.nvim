-- TESTS/older_generator_spec.lua — core/generator.lua: an older docmap says so before it takes newer things out
--
-- The stamp of this checkout is replaced, so that "older" and "newer" are a number in the test and not a second clone.

return function(H)
  local eq, ok = H.eq, H.ok
  local docmap = require("docmap")
  local generator = require("docmap.core.generator")

  local root = (vim.fn.tempname():gsub("\\", "/"))
  local function write(rel, text)
    local path = root .. "/" .. rel
    vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
    local fd = assert(io.open(path, "wb"))
    fd:write(text)
    fd:close()
  end
  local function read(rel)
    local fd = assert(io.open(root .. "/" .. rel, "rb"))
    local text = fd:read("*a")
    fd:close()
    return text
  end
  write("lua/p/init.lua", "---@module 'p'\n--- A module.\nlocal M = {}\nreturn M\n")

  local real = generator.stamp
  local now = 2000
  generator.stamp = function()
    return now
  end
  local function generate()
    local _, _, _, notice = docmap.generate(require("docmap.config").build(root))
    return notice
  end

  -- 1. a new map carries the stamp
  eq(generate(), nil, "first map: nothing to say")
  eq(generator.read(read("docs/map/module_map.json")), 2000, "first map: stamped")

  -- 2. an engine that is only newer or older changes no byte and says nothing
  local before_json, before_page = read("docs/map/module_map.json"), read("docs/map/index.html")
  for _, other in ipairs({ 3000, 1000 }) do
    now = other
    eq(generate(), nil, "same output, engine " .. other .. ": nothing to say")
    ok(
      read("docs/map/module_map.json") == before_json,
      "same output, engine " .. other .. ": json untouched"
    )
    ok(
      read("docs/map/index.html") == before_page,
      "same output, engine " .. other .. ": page untouched"
    )
  end

  -- 3. the page alone differs (what happened: an old checkout wrote back an older page)
  write("docs/map/index.html", before_page .. "<!-- newer -->\n")
  now = 1000
  local notice = generate()
  ok(
    type(notice) == "string" and notice:find("newer docmap", 1, true) ~= nil,
    "older engine, page differs: warned"
  )
  eq(generator.read(read("docs/map/module_map.json")), 1000, "older engine: the stamp is its own")

  -- 4. a newer engine replaces an older map without a word
  now = 3000
  write("lua/p/more.lua", "---@module 'p.more'\n--- More.\nlocal M = {}\nreturn M\n")
  eq(generate(), nil, "newer engine, tree changed: nothing to say")
  eq(generator.read(read("docs/map/module_map.json")), 3000, "newer engine: stamped")

  -- 5. --check tells "newer map" from "stale"
  local said = {}
  local stderr, stdout = io.stderr, io.stdout
  local function check()
    said = {}
    local sink = {
      write = function(_, text)
        said[#said + 1] = text
      end,
    }
    io.stderr, io.stdout = sink, sink -- luacheck: ignore 122
    local done, code =
      pcall(require("docmap.core.cli").run, require("docmap.config").build(root), { "--check" })
    io.stderr, io.stdout = stderr, stdout -- luacheck: ignore 122
    assert(done, code)
    return code, table.concat(said)
  end
  now = 1000
  local _, text = check()
  ok(text:find("Module map is stale", 1, true) == nil, "check, only older: not stale")
  write("lua/p/third.lua", "---@module 'p.third'\n--- Third.\nlocal M = {}\nreturn M\n")
  local code
  code, text = check()
  eq(code, 1, "check, older and different: still fails")
  ok(
    text:find("made by a newer docmap than this one, and differs", 1, true) ~= nil,
    "check: says which way"
  )
  ok(text:find("Module map is stale", 1, true) == nil, "check: not called stale")
  now = 4000
  _, text = check()
  ok(text:find("Module map is stale", 1, true) ~= nil, "check, newer engine: stale as before")

  -- 6. the real stamp: this checkout has one, a folder without `.git` has none
  generator.stamp = real
  ok((real() or 0) > 1700000000, "stamp: the commit time of this checkout")
  eq(real(root), nil, "stamp: none without a checkout")

  vim.fn.delete(root, "rf")
end
