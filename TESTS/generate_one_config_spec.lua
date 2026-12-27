-- TESTS/generate_one_config_spec.lua -- the subprocess of `:DocMapAll` (scripts/generate_one_headless.lua) writes
-- the map the repository's own `.docmap.json` asks for. The script runs in this editor: no process is started.

return function(H)
  local ok = H.ok
  local repo = (vim.fn.getcwd():gsub("\\", "/"))
  local base = (vim.fn.tempname():gsub("\\", "/"))

  H.write(base .. "/.docmap.json", { '{ "out_dir": "build/map", "source": "src" }' })
  H.write(base .. "/src/x/a.lua", { "---@module 'x.a'", "--- A.", "return {}" })
  H.write(base .. "/lua/y/b.lua", { "---@module 'y.b'", "--- B.", "return {}" })
  -- what is there before is not this run's to replace: the repository says its map lives elsewhere
  H.write(base .. "/docs/map/overview.md", { "written by hand" })

  local set = {
    DOCMAP_GEN_PLUGIN_ROOT = repo,
    DOCMAP_GEN_ROOT = base,
    DOCMAP_GEN_TITLE = "",
    DOCMAP_GEN_LUALS = "0",
  }
  local before = {}
  for name, value in pairs(set) do
    before[name] = vim.env[name]
    vim.env[name] = value
  end
  local rtp, cmd = vim.o.runtimepath, vim.cmd
  local quits = {}
  vim.cmd = function(line)
    quits[#quits + 1] = line
  end
  local ran, err = pcall(dofile, repo .. "/scripts/generate_one_headless.lua")
  vim.cmd = cmd
  vim.o.runtimepath = rtp
  for name in pairs(set) do
    vim.env[name] = before[name]
  end

  local json = H.slurp(base .. "/build/map/module_map.json")
  local hand = H.slurp(base .. "/docs/map/overview.md")
  vim.fn.delete(base, "rf")

  ok(ran, "the script runs: " .. tostring(err))
  ok(quits[#quits] == "qa!", "and quits with success: " .. vim.inspect(quits))
  ok(json ~= nil, "the map is where .docmap.json puts it")
  ok(json and json:find("src/x", 1, true), "of the sources .docmap.json names")
  ok(hand and hand:find("written by hand", 1, true), "nothing is written to the default folder")
end
