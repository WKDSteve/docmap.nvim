-- The rule of scripts/manifest_rules.lua: a manifest with `rules.settings` holds `rules.env`, and
-- scripts/bundle_manifest.lua fails on it (it runs under PUC Lua with lfs, so the release workflow
-- is where it runs for real; here the rule and its wiring).

---@param rel string path relative to the repository root
---@return string
local function read(rel)
  local f = assert(io.open(vim.fn.getcwd() .. "/" .. rel, "rb"), "missing file: " .. rel)
  local text = f:read("*a")
  f:close()
  return text
end

return function(H)
  local ok, eq = H.ok, H.eq
  local rules = dofile(vim.fn.getcwd() .. "/scripts/manifest_rules.lua")

  ok(
    #rules.missing({ ["rules.settings"] = true }) == 1,
    "rules.settings without rules.env is reported"
  )
  ok(
    rules.missing({ ["rules.settings"] = true })[1]:find("rules.env", 1, true),
    "the report names rules.env"
  )
  ok(
    #rules.missing({ ["rules.settings"] = true, ["rules.env"] = true }) == 0,
    "with rules.env nothing is missing"
  )
  ok(
    #rules.missing({ ["core.docmap"] = true }) == 0,
    "a bundle without the rules engine needs neither"
  )

  -- runtime-analysis.nvim is optional in a build; one that packs its telemetry packs what `--api=traffic` reads with
  local traffic_missing = rules.missing({ ["runtime-analysis.telemetry"] = true })
  eq(
    table.concat(traffic_missing, " "),
    "runtime-analysis.history (needed by runtime-analysis.telemetry)"
      .. " runtime-analysis.traffic (needed by runtime-analysis.telemetry)",
    "telemetry without the modules of the route traffic is reported"
  )
  ok(
    read("scripts/bundle_manifest.lua"):find('\n  "traffic",\n', 1, true) ~= nil,
    "and the build probes the route, so they are measured"
  )

  -- A route probe that ends before its module (shape/<sha> against a map that is not committed)
  -- must stop the build instead of shipping a binary without docmap.core.diff.
  local shape_missing = rules.missing({}, { "shape/abc1234" })
  eq(#shape_missing, 1, "a shape probe without docmap.core.diff is reported")
  ok(shape_missing[1]:find("docmap.core.diff", 1, true), "the report names docmap.core.diff")
  ok(shape_missing[1]:find("shape/abc1234", 1, true), "and the route whose probe missed it")
  eq(#rules.missing({ ["docmap.core.diff"] = true, ["docmap.core.history"] = true }, {
    "commit/abc1234",
    "shape/abc1234",
  }), 0, "with both route modules nothing is missing")
  ok(
    rules.missing({}, { "commit/abc1234" })[1]:find("docmap.core.history", 1, true),
    "commit needs history"
  )

  -- `--fleet` is a mode of the entry point, measured like a route: without docmap.core.fleet the binary would
  -- answer `docmap --fleet` with "module not found"
  local fleet_missing = rules.missing({}, { "--fleet" })
  eq(#fleet_missing, 1, "a --fleet probe without docmap.core.fleet is reported")
  ok(fleet_missing[1]:find("docmap.core.fleet", 1, true), "the report names docmap.core.fleet")
  ok(
    fleet_missing[1]:find("the probe of --fleet did", 1, true),
    "and the mode, not an --api= route"
  )
  eq(
    #rules.missing({ ["docmap.core.fleet"] = true }, { "--fleet" }),
    0,
    "with it nothing is missing"
  )

  -- The names in the sources: a module only a rare input asks for is missing in a measured list without a word.
  local named = rules.requires(table.concat({
    'local a = require("docmap.one") -- require("docmap.comment")',
    "local b = require 'docmap.two'",
    '--[==[ require("docmap.block")',
    ']] ]==] local ok, c = pcall(require, "docmap.three")',
    'local text = "require(\\"docmap.text\\")" .. [[require("docmap.long")]]',
    'local d = require("docmap.lang." .. name)',
    'local e = required("docmap.other")',
  }, "\n"))
  local seen = {}
  for _, req in ipairs(named) do
    seen[#seen + 1] = req.name .. ":" .. req.line
  end
  eq(
    table.concat(seen, " "),
    "docmap.one:1 docmap.two:2 docmap.three:4",
    "requires: calls by a fixed name, no comment, no string, no composed name"
  )

  -- The engine as the build packs it: the entry point and what it names, without what is left out on purpose.
  local function source_of(name)
    local rel = name:gsub("%.", "/")
    for _, path in ipairs({ rel .. ".lua", "lua/" .. rel .. ".lua", "lua/" .. rel .. "/init.lua" }) do
      if vim.fn.filereadable(vim.fn.getcwd() .. "/" .. path) == 1 then
        return read(path)
      end
    end
  end
  local sources, queue, asked = {}, { "standalone.docmap" }, {}
  for _, also in ipairs(rules.ALSO) do
    queue[#queue + 1] = also.module
  end
  for _, language in
    ipairs(vim.fn.glob(vim.fn.getcwd() .. "/lua/docmap/core/lang/*.lua", true, true))
  do
    queue[#queue + 1] = "docmap.core.lang." .. vim.fn.fnamemodify(language, ":t:r")
  end
  while #queue > 0 do
    local name = table.remove(queue)
    if not sources[name] and not rules.LEFT_OUT[name] then
      sources[name] = assert(source_of(name), "no source for " .. name)
      for _, req in ipairs(rules.requires(sources[name])) do
        if req.name:match("^docmap") or req.name:match("^standalone%.") then
          asked[req.name] = true
          queue[#queue + 1] = req.name
        end
      end
    end
  end
  eq(table.concat(rules.unpacked(sources), "\n"), "", "a complete engine lacks nothing")
  for _, name in ipairs({
    "docmap.core.type_calls",
    "docmap.core.find",
    "docmap.core.lang.line_header",
  }) do
    local source = sources[name]
    sources[name] = nil
    local lacks = rules.unpacked(sources)
    eq(#lacks, 1, "without " .. name .. " the build stops")
    ok(lacks[1]:find(name .. " (required by docmap.core.", 1, true), "and names it and who asks")
    sources[name] = source
  end
  for name, reason in pairs(rules.LEFT_OUT) do
    ok(asked[name] and reason ~= "", "left out, still asked for, with a reason: " .. name)
  end
  for _, also in ipairs(rules.ALSO) do
    ok(asked[also.module] and also.why ~= "", "loaded for the build and asked for: " .. also.module)
  end

  -- `docmap.core.start_argv` is left out, so the engine must never ask for it: without `vim.system`, which its `vim`
  -- does not have, `git_read` builds the command alone. It broke every engine release from 40c04e2 on.
  local start = "docmap.core.start_argv"
  ok(rules.LEFT_OUT[start], "the start of a program in the editor is left out of the engine")
  ok(not read("standalone/vim_shim.lua"):find("vim%.system%s*[=(]"), "the engine has no vim.system")
  local git_read = require("docmap.core.git_read")
  local start_loaded, start_preload, system =
    package.loaded[start], package.preload[start], vim.system
  package.loaded[start] = nil
  package.preload[start] = function()
    error("module '" .. start .. "' not found", 0)
  end
  vim.system = nil ---@diagnostic disable-line: assign-type-mismatch
  local built, cmd = pcall(git_read.cmd, { "log" })
  vim.system = system
  package.loaded[start], package.preload[start] = start_loaded, start_preload
  ok(built and cmd[1] == "git", "git_read does without it in the engine: " .. tostring(cmd))

  -- The manifest is measured: a module `docmap.testing` requires inside a function is only packed when the probe of
  -- testing/state happens to reach it, or ALSO names it. The closure above follows every require and cannot see that.
  local packed = { ["docmap.testing.status"] = true } -- reached by the probe
  for _, also in ipairs(rules.ALSO) do
    packed[also.module] = true
  end
  local testing_source = sources["docmap.testing"]
  for name in testing_source:gmatch('\nlocal [%w_]+ = require%("(docmap%.testing%.[%w_]+)"%)') do
    packed[name] = true
  end
  for _, req in ipairs(rules.requires(testing_source)) do
    if req.name:match("^docmap%.testing%.") then
      ok(packed[req.name], "required only inside a function, and not packed: " .. req.name)
    end
  end

  -- `--full` in the engine, which is packed without the LuaLS half: a finding, no crash
  local luals = "docmap.core.luals"
  local loaded, preload = package.loaded[luals], package.preload[luals]
  package.loaded[luals] = nil
  package.preload[luals] = function()
    error("module '" .. luals .. "' not found:\n\tno field", 0)
  end
  local opts = require("docmap.config").build(
    vim.fn.getcwd() .. "/TESTS/fixtures/asmcalls",
    { source = ".", luals = true }
  )
  local scanned, _, findings = pcall(require("docmap").scan_full, opts)
  package.loaded[luals], package.preload[luals] = loaded, preload
  ok(scanned, "a scan with luals = true goes on without the module")
  local said
  for _, finding in ipairs(type(findings) == "table" and findings or {}) do
    said = said or (finding.check == "luals-unavailable" and finding.message or nil)
  end
  ok(said and not said:find("\n"), "and says so in one line")
  ok(said and said:find(":DocMap full", 1, true), "with what gives the type details")
  ok(said and said:find("`luals` in .docmap.json", 1, true), "and how to do without them")

  local script = read("scripts/bundle_manifest.lua")
  ok(script:find("manifest_rules.unpacked(sources)", 1, true), "the build reads the sources")
  ok(script:find("ipairs(manifest_rules.ALSO)", 1, true), "the build loads what no probe reaches")
  ok(script:find('probe("--fleet", {', 1, true), "the build probes --fleet")
  ok(
    script:find('probed_routes[#probed_routes + 1] = "--fleet"', 1, true),
    "and asks the rule about it"
  )
  ok(
    script:find("manifest_rules.missing(staged, probed_routes)", 1, true),
    "the build asks for its route probes"
  )
  ok(
    not script:find('"--api=shape/" .. head_sha, "--out-dir=', 1, true),
    "the shape probe reads the committed map, not the throwaway out-dir"
  )
  ok(script:find('\n%s+require%("rules%.env"%)'), "the build measures rules.env explicitly")
  ok(script:find("manifest_rules.missing", 1, true), "the build asks the rule")
  ok(
    read(".github/workflows/release-engine.yml"):find("scripts/manifest_rules.lua", 1, true),
    "a change of the rule runs the release workflow"
  )
end
