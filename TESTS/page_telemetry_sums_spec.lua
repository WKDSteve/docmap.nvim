-- TESTS/page_telemetry_sums_spec.lua — telemetry per function on the served page, from the store to the table.
--
-- Two telemetry keys can mean one function. The route answers one row per key (`rows`) and one per function
-- (`functions`); the page reads the second wherever it looks a function up. Reading `rows` there showed the calls of
-- whichever key came last, and a comparison of two captures could subtract one key from the other.
-- TESTS/browser/telemetry_sums_check.js opens the rendered page with the route's own answers, on a stand-in for the
-- DOM and, where playwright and chromium are, in a browser (each skipped, and said so, without its program).
--
-- All data is made up; no telemetry store of this machine is read.
-- @cache-inputs TESTS/browser/ lua/docmap/

return function(H)
  local ok = H.ok
  local docmap = require("docmap")
  local api = require("docmap.core.api")

  local tree = (vim.fn.tempname():gsub("\\", "/"))
  vim.fn.mkdir(tree .. "/lua/app", "p")
  vim.fn.mkdir(tree .. "/docs/map", "p")
  H.write(tree .. "/lua/app/text.lua", {
    "---@module 'app.text'",
    "--- Text.",
    "local M = {}",
    "function M.trim(s) return s end",
    "function M.plain(s) return s end",
    "function M.gone(s) return s end",
    "function M.fresh(s) return s end",
    "return M",
  })
  local opts = require("docmap.config").build(tree, {
    source = "lua",
    out_dir = "docs/map",
    telemetry_namespace = "made-up",
  })
  local ir, findings = docmap.scan_full(opts)
  ---@param name string
  ---@param body string
  ---@return string path
  local function put(name, body)
    local path = tree .. "/docs/map/" .. name
    local f = assert(io.open(path, "wb"))
    f:write(body)
    f:close()
    return path
  end
  local page = put("index.html", docmap.render.html(ir, findings, opts))
  put("module_map.json", docmap.to_json(ir))

  ---A store: the calls of each key, and how many of them are of today.
  ---@param counts table<string, integer[]>
  local function store(counts)
    local today = os.date("%Y-%m-%d")
    local data = { modules = {}, functions = {}, days = { [today] = {} } }
    for key, n in pairs(counts) do
      data.modules[key] = "app.text"
      data.functions[key] = { calls = n[1] }
      data.days[today][key] = n[2]
    end
    return data
  end
  local before =
    store({ ["text.trim"] = { 10, 1 }, ["text.plain"] = { 5, 0 }, ["text.gone"] = { 4, 0 } })
  local latest = store({
    ["text.trim"] = { 12, 2 },
    trim = { 30, 7 },
    ["text.plain"] = { 7, 0 },
    ["text.fresh"] = { 3, 0 },
  })

  local MOD = "runtime-analysis.telemetry"
  local real = package.loaded[MOD]
  package.loaded[MOD] = {
    load = function()
      return latest
    end,
    load_snapshot = function()
      return before
    end,
    list_snapshots = function()
      return { { name = "a", saved_at = 0 } }
    end,
  }
  local called, answers = pcall(function()
    return {
      ["/api/telemetry"] = api.answer("telemetry", opts),
      ["/api/telemetry?snapshot=a"] = api.answer("telemetry", opts, "a"),
      ["/api/telemetry/snapshots"] = api.answer("telemetry/snapshots", opts),
    }
  end)
  package.loaded[MOD] = real
  ok(called, "telemetry sums: the route answers (" .. tostring(answers) .. ")")

  if called then
    local now = answers["/api/telemetry"]
    local got = {}
    for _, row in ipairs(now.functions or {}) do
      got[#got + 1] = row.fn .. "=" .. row.calls
    end
    H.eq(#now.rows, 4, "telemetry sums: `rows` has one row per key")
    H.eq(
      table.concat(got, " "),
      "M.fresh=3 M.plain=7 M.trim=42",
      "telemetry sums: `functions` has one per function, sorted by ir_key"
    )

    local file = put("answers.json", vim.json.encode(answers))
    local checker = (vim.fn.getcwd():gsub("\\", "/")) .. "/TESTS/browser/telemetry_sums_check.js"
    for _, where in ipairs({ "stand-in", "browser" }) do
      if vim.fn.executable("node") == 0 then
        print("n/a  telemetry sums (" .. where .. "): no node on PATH")
      else
        local cmd = { "node", checker, page, file }
        if where == "browser" then
          table.insert(cmd, 3, "--browser")
        end
        local result = vim.system(cmd, { text = true, timeout = 60000 }):wait()
        local out = vim.trim(result.stdout or "")
        if where == "browser" and result.code == 77 then
          print("n/a  telemetry sums (browser): " .. out)
        else
          local decoded, checks = pcall(vim.json.decode, out)
          decoded = decoded and type(checks) == "table"
          ok(
            result.code == 0 and decoded and #checks > 0,
            "telemetry sums (" .. where .. "): the check runs — " .. vim.trim(result.stderr or "")
          )
          for _, c in ipairs(decoded and checks or {}) do
            ok(
              c[2],
              ("telemetry sums (%s): %s%s"):format(where, c[1], c[2] and "" or " — " .. c[3])
            )
          end
        end
      end
    end
  end
  vim.fn.delete(tree, "rf")
end
