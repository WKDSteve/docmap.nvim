-- TESTS/engine_calls_spec.lua — the counts scripts/check_engine_calls.sh expects of the built engine.
--
-- The release build scans the call fixtures with the engine it is about to publish. Its counts are held to the
-- fixtures here, with Neovim's parsers, so that a changed fixture is noticed before a release build is red.

return function(H)
  local eq, ok = H.eq, H.ok
  local root = (vim.fn.getcwd():gsub("\\", "/"))
  local fd = assert(io.open(root .. "/scripts/check_engine_calls.sh", "rb"))
  local script = fd:read("*a")
  fd:close()

  local GRAMMAR = {
    javacalls = "java",
    kotlincalls = "kotlin",
    scalacalls = "scala",
    cscalls = "c_sharp",
    swiftcalls = "swift",
    phpcalls = "php",
    rubycalls = "ruby",
    dartcalls = "dart",
    hscalls = "haskell",
    mlcalls = "ocaml",
    excalls = "elixir",
    erlcalls = "erlang",
    zigcalls = "zig",
    asmcalls = false, -- read from the text
  }

  local listed = {}
  for name, want in script:gmatch('\n  "(%w+) (%d+)"') do
    listed[name] = true
    local grammar = GRAMMAR[name]
    ok(grammar ~= nil, "engine_calls: " .. name .. " has its grammar named here")
    local ran, added = true, true
    if grammar then
      ran, added = pcall(vim.treesitter.language.add, grammar)
    end
    if ran and added and grammar == "ocaml" then
      grammar = "ocaml_interface" -- the release build compiles both, and a .mli changes the edges
      ran, added = pcall(vim.treesitter.language.add, grammar)
    end
    if ran and added then
      local opts =
        require("docmap.config").build(root .. "/TESTS/fixtures/" .. name, { source = "." })
      local count = 0
      for _, edge in ipairs(require("docmap.core.scan").scan(opts).edges or {}) do
        count = count + (edge.kind == "call" and 1 or 0)
      end
      eq(count, tonumber(want), "engine_calls: the call edges of " .. name)
    else
      print(("n/a  engine_calls (%s): %s parser not installed"):format(name, grammar))
    end
  end
  for name in pairs(GRAMMAR) do
    ok(listed[name], "engine_calls: the release build scans " .. name)
  end

  local build = assert(io.open(root .. "/scripts/build_engine_release.sh", "rb"))
  local text = build:read("*a")
  build:close()
  ok(
    text:find('\nbash "$repo/scripts/check_engine_calls.sh" ', 1, true) ~= nil,
    "engine_calls: the release build runs the check"
  )
end
