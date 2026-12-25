-- TESTS/standalone_testing_state_spec.lua -- `--api=testing/state` of the standalone engine under a PUC Lua answers
-- what the editor answers for the same document.
--
-- `TESTS/testing_state_spec.lua` holds the rules (what is red, green, unknown) in the editor. The engine runs the same
-- code on another base (`standalone/vim_shim.lua`: file times, listings, JSON), so here both are asked about a
-- document with a red, a green and an outdated spec file, a missing one and one of another schema, and compared. The
-- three engines run side by side: a start takes seconds next to other heavy runs.
--
-- Needs a PUC Lua with `lfs` and `dkjson` on PATH; without it it prints an n/a line, like
-- `TESTS/standalone_telemetry_spec.lua`.

return function(H)
  local eq, ok = H.eq, H.ok

  local repo = (vim.fn.getcwd():gsub("\\", "/"))
  local lua = dofile(repo .. "/scripts/puc_lua.lua").find()
  if not lua then
    print("n/a  no PUC Lua 5.3+ with lfs and dkjson on PATH")
    return
  end
  local lib = assert(vim.api.nvim_get_runtime_file("lua/lib/nvim/fs/read/init.lua", false)[1])
  lib = lib:gsub("\\", "/"):gsub("/lua/lib/nvim/fs/read/init%.lua$", "")

  local work = (vim.fn.tempname():gsub("\\", "/"))
  local root = work .. "/p"
  ---@param path string
  ---@param text string
  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fd = assert(io.open(path, "wb"))
    fd:write(text)
    fd:close()
  end
  -- a <- b; c and e alone; each of b, c, e with a spec; d without one
  write(root .. "/lua/p/a.lua", "---@module 'p.a'\n--- A.\nreturn {}\n")
  write(root .. "/lua/p/b.lua", "---@module 'p.b'\n--- B.\nlocal _ = require('p.a')\nreturn {}\n")
  write(root .. "/lua/p/sub/c.lua", "---@module 'p.sub.c'\n--- C.\nreturn {}\n")
  write(root .. "/lua/p/d.lua", "---@module 'p.d'\n--- D.\nreturn {}\n")
  write(root .. "/lua/p/e.lua", "---@module 'p.e'\n--- E.\nreturn {}\n")
  write(root .. "/TESTS/e_spec.lua", "local m = require('p.e')\nreturn function() end\n")
  write(root .. "/TESTS/b_spec.lua", "local m = require('p.b')\nreturn function() end\n")
  write(root .. "/TESTS/unit/c_spec.lua", "local m = require('p.sub.c')\nreturn function() end\n")
  require("docmap").generate({ root = root, source = "lua/p", title = "p", luals = false })

  local LATER = os.date("!%Y-%m-%dT%H:%M:%SZ", os.time() + 365 * 86400) --[[@as string]]
  ---@param schema string
  local function document(schema)
    local function ran(file, status, ts)
      return { file = file, status = status, stale = false, ts = ts }
    end
    return vim.json.encode({
      schema = schema,
      plugin = "testing.nvim",
      kind = "repo",
      form = "export",
      capabilities = { "repo", "spec_files" },
      local_read = true,
      repo = { ["local"] = { ts = LATER, verdict = "red", partial = false, stale = 0 } },
      cases = { { file = "TESTS/unit/c_spec.lua", status = "fail" } },
      cases_omitted = 0,
      spec_files = {
        ran("TESTS/b_spec.lua", "pass", LATER),
        ran("TESTS/unit/c_spec.lua", "fail", LATER),
        ran("TESTS/e_spec.lua", "pass", "2000-01-01T00:00:00Z"),
      },
    })
  end
  write(work .. "/result.json", document("testing-export/1"))
  write(work .. "/schema.json", document("testing-export/2"))

  local env = vim.tbl_extend("force", vim.fn.environ(), { LIB_NVIM_DIR = lib })
  local names = { "result", "schema", "missing" }
  local started = {}
  for _, name in ipairs(names) do
    started[name] = vim.system({
      lua,
      repo .. "/standalone/docmap.lua",
      root,
      "--api=testing/state",
      ("--spec-state-file=%s/%s.json"):format(work, name),
    }, { cwd = repo, env = env, text = true, timeout = 50000 })
  end

  local answers = {}
  for _, name in ipairs(names) do
    local done = started[name]:wait()
    eq(done.code, 0, name .. ": the engine answers (" .. tostring(done.stderr) .. ")")
    local decoded, engine = pcall(vim.json.decode, done.stdout or "")
    ok(decoded, name .. ": the answer is JSON (" .. tostring(done.stdout) .. ")")
    answers[name] = decoded and engine or {}
    local editor = require("docmap.core.api").answer("testing/state", {
      root = root,
      out_dir = "docs/map",
      spec_export_file = ("%s/%s.json"):format(work, name),
    }, nil)
    -- through the same writer, so that an empty list and an empty object read alike on both sides
    local want = vim.json.decode(require("docmap.core.json").encode(editor))
    ok(
      vim.deep_equal(want, answers[name]),
      ("%s: the engine answers as the editor does\n  editor: %s\n  engine: %s"):format(
        name,
        vim.inspect(want),
        vim.inspect(answers[name])
      )
    )
  end

  local result = answers.result
  local function state(id)
    return ((result.nodes or {})[id] or {}).state
  end
  eq(state("lua/p/sub/c.lua"), "red", "a red spec: its module is red")
  eq(state("lua/p/b.lua"), "green", "the passed one is green")
  eq(state("lua/p/e.lua"), "unknown", "a run older than the sources: not green")
  eq(state("lua/p/a.lua"), "unknown", "reached indirectly only")
  eq(state("lua/p/d.lua"), "unknown", "no spec")
  eq((result.totals or {}).modules, 5, "coverage: all modules")
  eq((result.totals or {}).with_specs, 3, "and those a spec requires")
  eq((result.result or {}).ts, LATER, "with the date of the result")
  eq(answers.missing.available, false, "a missing document")
  eq(answers.schema.available, false, "a document of another schema")

  vim.fn.delete(work, "rf")
end
