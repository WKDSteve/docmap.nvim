-- TESTS/standalone_traffic_spec.lua -- `--api=traffic` of the standalone engine reads what `:RA send` recorded.
--
-- The released engine answered `no data` for every project (found 2026-12-25 with docmap-desktop): the build did not
-- pack `runtime-analysis.history` and `.traffic`, and with both on the path the history did not read either, because
-- `standalone/vim_shim.lua` had no `vim.fs.joinpath`. Here the sends are recorded by the real runtime-analysis in this
-- editor, and the engine is the real `standalone/docmap.lua` under a PUC Lua. `TESTS/manifest_rules_spec.lua` holds
-- the build's half.
--
-- Needs runtime-analysis.nvim on the runtimepath and a PUC Lua with `lfs` and `dkjson` on PATH; without either it
-- prints an n/a line, like `TESTS/standalone_telemetry_spec.lua`.

return function(H)
  H.with_restore({ groups = { "ra_telemetry_" } }, function()
    local eq, ok = H.eq, H.ok

    local found, history = pcall(require, "runtime-analysis.history")
    if not found then
      print("n/a  runtime-analysis.nvim not on the runtimepath (set RUNTIME_ANALYSIS_DIR)")
      return
    end
    local root = (vim.fn.getcwd():gsub("\\", "/"))
    local lua = dofile(root .. "/scripts/puc_lua.lua").find()
    if not lua then
      print("n/a  no PUC Lua 5.3+ with lfs and dkjson on PATH")
      return
    end

    ---The checkout that provides `rel` on the runtimepath.
    ---@param rel string a file below the checkout's `lua/`
    ---@return string
    local function checkout_of(rel)
      local file = assert(vim.api.nvim_get_runtime_file("lua/" .. rel, false)[1], rel)
      return (file:gsub("\\", "/"):sub(1, -(#"/lua/" + #rel + 1)))
    end

    local work = (vim.fn.tempname():gsub("\\", "/"))
    local sent, silent = work .. "/sent", work .. "/silent"
    vim.fn.mkdir(sent .. "/.git", "p")
    vim.fn.mkdir(sent .. "/lua/demo", "p")
    vim.fn.mkdir(silent, "p")
    -- where the engine looks: `stdpath("cache")/lib.nvim/cache` below XDG_CACHE_HOME
    local cache = work .. "/cache"
    local store = { dir = cache .. "/nvim/lib.nvim/cache" }

    -- recorded from a folder inside the project: the store belongs to the root that holds `.git`
    local before = vim.fn.getcwd()
    vim.fn.chdir(sent .. "/lua/demo")
    local recorded, err = pcall(function()
      history.record("GET", "https://api.example.test/users?token=s3cret", 200, nil, store, {
        duration_ms = 30,
        bytes = 120,
        shape = { type = "object", keys = { id = "number" } },
      })
      history.record("GET", "https://api.example.test/users", 500, nil, store, { duration_ms = 10 })
      history.record("POST", "https://api.example.test/users", nil, "refused", store)
    end)
    vim.fn.chdir(before)
    ok(recorded, "standalone traffic: the sends are recorded (" .. tostring(err) .. ")")

    local env = vim.tbl_extend("force", vim.fn.environ(), {
      XDG_CACHE_HOME = cache,
      NVIM_APPNAME = "nvim",
      LIB_NVIM_DIR = checkout_of("lib/nvim/fs/project_key/init.lua"),
      RUNTIME_ANALYSIS_NVIM_DIR = checkout_of("runtime-analysis/history.lua"),
    })
    ---@param project string
    ---@param ra_dir? string
    ---@return table answer
    ---@return string text
    local function ask(project, ra_dir)
      local done = vim
        .system({ lua, root .. "/standalone/docmap.lua", project, "--api=traffic" }, {
          cwd = root,
          env = ra_dir and vim.tbl_extend("force", env, { RUNTIME_ANALYSIS_NVIM_DIR = ra_dir })
            or env,
          text = true,
        })
        :wait(60000)
      eq(done.code, 0, "standalone traffic: the engine answers (" .. tostring(done.stderr) .. ")")
      local decoded, answer = pcall(vim.json.decode, done.stdout or "")
      ok(decoded, "standalone traffic: the answer is JSON (" .. tostring(done.stdout) .. ")")
      return decoded and answer or {}, done.stdout or ""
    end

    local answer, text = ask(sent)
    eq(answer.available, true, "standalone traffic: the recorded sends are read: " .. text)
    eq(#(answer.rows or {}), 2, "standalone traffic: one row per method and endpoint")
    local get = (answer.rows or {})[1] or {}
    eq(get.method, "GET")
    eq(get.endpoint, "https://api.example.test/users")
    eq(get.sends, 2)
    eq(get.errors, 1)
    eq(get.max_ms, 30)
    ok(not text:find("s3cret", 1, true), "standalone traffic: no query value leaves the store")

    local none = ask(silent)
    eq(none.available, false)
    eq(none.reason, "no recorded sends", "standalone traffic: a project that sent nothing says so")

    -- a checkout that is found and does not load names what failed, not "no data"
    local broken = work .. "/broken"
    vim.fn.mkdir(broken .. "/lua/runtime-analysis/telemetry", "p")
    vim.fn.writefile({ "return {}" }, broken .. "/lua/runtime-analysis/telemetry/init.lua")
    vim.fn.writefile({ "return {}" }, broken .. "/lua/runtime-analysis/traffic.lua")
    vim.fn.writefile(
      { "error(\"module 'bit' not found: nothing to load here\", 0)" },
      broken .. "/lua/runtime-analysis/history.lua"
    )
    local failed = ask(sent, broken)
    eq(failed.available, false)
    eq(failed.reason_code, "runtime-analysis-load-failed")
    ok(
      tostring(failed.reason):find("bit", 1, true) ~= nil,
      "standalone traffic: the reason carries the load error (" .. tostring(failed.reason) .. ")"
    )

    vim.fn.delete(work, "rf")
  end)
end
