-- TESTS/generate_one_config_spec.lua -- the subprocess of `:DocMapAll` (scripts/generate_one_headless.lua) writes
-- the map the repository's own `.docmap.json` asks for. The script runs in this editor: no process is started.

-- luacheck: ignore 122 (the spec stands in for the console)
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

  -- a source the file names and the disk has not: the run fails, which the parent reads from the exit
  local broken = base .. "/broken"
  H.write(broken .. "/.docmap.json", { '{ "source": "missing" }' })
  local failed_quits, said = {}, {}
  local real_err = io.stderr
  for name, value in pairs(set) do
    vim.env[name] = value
  end
  vim.env.DOCMAP_GEN_ROOT = broken
  vim.cmd = function(line)
    failed_quits[#failed_quits + 1] = line
  end
  io.stderr = {
    write = function(_, text)
      said[#said + 1] = text
    end,
  }
  pcall(dofile, repo .. "/scripts/generate_one_headless.lua")
  io.stderr = real_err
  vim.cmd = cmd
  vim.o.runtimepath = rtp
  for name in pairs(set) do
    vim.env[name] = before[name]
  end

  local json = H.slurp(base .. "/build/map/module_map.json")
  local hand = H.slurp(base .. "/docs/map/overview.md")
  vim.fn.delete(base, "rf")

  ok(failed_quits[1] == "cquit!", "a missing source fails the run: " .. vim.inspect(failed_quits))
  ok(table.concat(said):find("missing", 1, true), "and is named: " .. table.concat(said))
  ok(ran, "the script runs: " .. tostring(err))
  ok(quits[#quits] == "qa!", "and quits with success: " .. vim.inspect(quits))
  ok(json ~= nil, "the map is where .docmap.json puts it")
  ok(json and json:find("src/x", 1, true), "of the sources .docmap.json names")
  ok(hand and hand:find("written by hand", 1, true), "nothing is written to the default folder")
end
