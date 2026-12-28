-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/rules_api_spec.lua — `docmap.core.rules_api`, the `rules/catalog` and
-- `rules/run` routes of `core/api.lua` (step P2 of the desktop Rules tab).
--
-- Two halves. The first needs no `rules.nvim`: the selection syntax, and that a
-- host without the engine answers with a reason instead of an error. The second
-- runs the real engine over the fixture project (`TESTS/fixtures/rules_engine/
-- project`, whose `.rules.json` names `../ruleset`) when a `rules.nvim` checkout
-- is reachable -- `RULES_NVIM_DIR`, `.deps/rules.nvim` or a sibling, as
-- `scripts/ci.lua` finds it -- and reports it as n/a otherwise (a developer machine
-- without a checkout; under `CI` a missing checkout raises, since the `tests` job
-- checks it out). The same routes are
-- compared between Neovim and PUC Lua by the `standalone` gate of `scripts/ci.lua`.
--
-- `$RULES_VAULT` and `$RULES_TRUST` are emptied while the engine runs, and put
-- back: a developer's vault must not become the rulesets of a fixture that has
-- none, nor a trusted folder.

return function(H)
  local ok = H.ok
  ---`H.eq` compares with `==`; a list or a record needs the deep comparison.
  local function eq(got, want, msg)
    if not vim.deep_equal(got, want) then
      error(("FAIL %s: expected %s, got %s"):format(msg, vim.inspect(want), vim.inspect(got)), 2)
    end
  end
  local rules_api = require("docmap.core.rules_api")
  local api = require("docmap.core.api")

  local repo = (debug.getinfo(1, "S").source:sub(2):match("(.*)[/\\]TESTS[/\\]")) or "."
  repo = repo:gsub("\\", "/")
  local fixtures = repo .. "/TESTS/fixtures"

  -- ------------------------------------------------------------ selection
  do
    local sel = rules_api.parse_selection(" FIX , PRD-01,gate:release,, ")
    eq(sel.families, { "FIX" }, "selection: a bare prefix is a family")
    eq(sel.ids, { "PRD-01" }, "selection: a prefix with a dash is a rule id")
    eq(sel.gates, { "release" }, "selection: gate:<name> is a gate")
    local empty = rules_api.parse_selection(nil)
    eq(#empty.ids + #empty.families + #empty.gates, 0, "selection: nil selects nothing")
  end

  -- both routes are listed, so `--capabilities` advertises them
  ok(type(api.routes["rules/catalog"]) == "function", "routes: rules/catalog is a route")
  ok(type(api.routes["rules/run"]) == "function", "routes: rules/run is a route")

  -- ----------------------------------------------- an engine without rules.nvim
  do
    local saved = rules_api.engine
    ---@diagnostic disable-next-line: duplicate-set-field
    rules_api.engine = function()
      return nil
    end
    local ok_cat, cat = pcall(rules_api.catalog, { root = repo })
    local ok_run, run = pcall(rules_api.run, { root = repo }, "FIX")
    rules_api.engine = saved
    ok(ok_cat and ok_run, "no engine: neither route raises")
    eq(cat, { available = false, reason = rules_api.NO_ENGINE }, "no engine: catalog says why")
    eq(run, { available = false, reason = rules_api.NO_ENGINE }, "no engine: run says why")
  end

  -- ------------------------------------ an engine that raises (a module missing from the bundle)
  do
    local saved = rules_api.engine
    local boom = function()
      error("module 'rules.env' not found", 0)
    end
    ---@diagnostic disable-next-line: duplicate-set-field
    rules_api.engine = function()
      return { settings = { resolve = boom }, loader = {}, runner = {}, waivers = {} }
    end
    local ok_cat, cat = pcall(rules_api.catalog, { root = repo })
    local ok_run, run = pcall(rules_api.run, { root = repo }, "FIX")
    rules_api.engine = saved
    ok(ok_cat and ok_run, "engine raises: neither route raises")
    eq(cat.available, false, "engine raises: catalog is not available")
    ok(
      tostring(cat.reason):find("rules.env", 1, true) ~= nil,
      "engine raises: catalog names the error"
    )
    eq(run.available, false, "engine raises: run is not available")
    ok(tostring(run.reason):find("rules.env", 1, true) ~= nil, "engine raises: run names the error")
  end

  -- -------------------------------------------------- plan and validate, before the engine is asked
  ok(type(api.routes["rules/plan"]) == "function", "routes: rules/plan is a route")
  ok(type(api.routes["rules/validate"]) == "function", "routes: rules/validate is a route")
  do
    local saved_engine, saved_agent = rules_api.engine, rules_api.agent_engine
    local function stub(engine, agent)
      ---@diagnostic disable-next-line: duplicate-set-field
      rules_api.engine = function()
        return engine
      end
      ---@diagnostic disable-next-line: duplicate-set-field
      rules_api.agent_engine = function()
        return agent
      end
    end
    -- a `load` that is reached raises, so a refusal that comes later than it should is visible
    local reached = {
      settings = {
        resolve = function()
          error("load reached", 0)
        end,
      },
      loader = {},
      runner = {},
      waivers = {},
    }
    local results = {}
    local ok_all, err = pcall(function()
      stub(nil, nil)
      results.plan_no_engine = rules_api.plan({ root = repo }, "AGT")
      results.validate_no_engine =
        rules_api.validate({ root = repo, rules_answer = "{}" }, "AGT-01")
      stub(reached, nil)
      results.plan_no_agent = rules_api.plan({ root = repo }, "AGT")
      results.validate_no_agent = rules_api.validate({ root = repo, rules_answer = "{}" }, "AGT-01")
      stub(reached, {})
      results.plan_long =
        rules_api.plan({ root = repo }, ("A"):rep(rules_api.MAX_SELECTION_BYTES + 1))
      results.run_long =
        rules_api.run({ root = repo }, ("A"):rep(rules_api.MAX_SELECTION_BYTES + 1))
      local many = {}
      for i = 1, rules_api.MAX_SELECTION_ITEMS + 1 do
        many[i] = "F" .. i
      end
      results.plan_many = rules_api.plan({ root = repo }, table.concat(many, ","))
      results.plan_none = rules_api.plan({ root = repo }, nil)
      results.validate_two =
        rules_api.validate({ root = repo, rules_answer = "{}" }, "AGT-01,AGT-02")
      results.validate_no_id = rules_api.validate({ root = repo, rules_answer = "{}" }, nil)
      results.validate_no_answer = rules_api.validate({ root = repo }, "AGT-01")
      results.validate_big = rules_api.validate(
        { root = repo, rules_answer = ("x"):rep(rules_api.MAX_ANSWER_BYTES + 1) },
        "AGT-01"
      )
      local big_file = vim.fn.tempname()
      local fh = assert(io.open(big_file, "wb"))
      fh:write(("x"):rep(rules_api.MAX_ANSWER_BYTES + 1))
      fh:close()
      results.validate_big_file =
        rules_api.validate({ root = repo, rules_answer_file = big_file }, "AGT-01")
      os.remove(big_file)
      results.validate_missing_file = rules_api.validate(
        { root = repo, rules_answer_file = repo .. "/no/such/answer.json" },
        "AGT-01"
      )
      results.validate_reaches_load =
        rules_api.validate({ root = repo, rules_answer = "{}" }, "AGT-01")
    end)
    rules_api.engine, rules_api.agent_engine = saved_engine, saved_agent
    ok(ok_all, "plan/validate refusals: nothing raises (" .. tostring(err) .. ")")
    eq(
      results.plan_no_engine,
      { available = false, reason = rules_api.NO_ENGINE },
      "no engine: plan says why"
    )
    eq(
      results.validate_no_engine,
      { available = false, reason = rules_api.NO_ENGINE },
      "no engine: validate says why"
    )
    eq(
      results.plan_no_agent,
      { available = false, reason = rules_api.NO_AGENT },
      "no agent functions: plan says why"
    )
    eq(
      results.validate_no_agent,
      { available = false, reason = rules_api.NO_AGENT },
      "no agent functions: validate says why"
    )
    ok(
      tostring(results.plan_long.reason):match("^the selection is too long") ~= nil,
      "plan: a selection over the byte limit is refused before anything is loaded"
    )
    ok(
      tostring(results.run_long.reason):match("^the selection is too long") ~= nil,
      "run: the same bound"
    )
    ok(
      tostring(results.plan_many.reason):match("^the selection names %d+ items") ~= nil,
      "plan: a selection over the item limit is refused"
    )
    ok(
      tostring(results.plan_none.reason):match("^nothing selected") ~= nil,
      "plan: nothing selected is not a whole-catalog plan"
    )
    ok(
      tostring(results.validate_two.reason):match("^name exactly one rule id") ~= nil,
      "validate: two ids are refused"
    )
    ok(
      tostring(results.validate_no_id.reason):match("^name exactly one rule id") ~= nil,
      "validate: no id is refused"
    )
    ok(
      tostring(results.validate_no_answer.reason):match("^no answer given") ~= nil,
      "validate: no answer is a reason"
    )
    ok(
      tostring(results.validate_big.reason):match("^the answer is too large") ~= nil,
      "validate: an answer over the limit is refused"
    )
    ok(
      tostring(results.validate_big_file.reason):match("^the answer is too large") ~= nil,
      "validate: an answer file over the limit is refused"
    )
    ok(
      tostring(results.validate_missing_file.reason):match("^the answer file cannot be read") ~= nil,
      "validate: a missing answer file is a reason"
    )
    ok(
      tostring(results.validate_reaches_load.reason):find("load reached", 1, true) ~= nil,
      "validate: a well-formed request does reach the engine (the stubs above are not vacuous)"
    )
  end

  -- -------------------------------------------------------- the real engine
  ---Where the real-engine half finds `rules.nvim`, as `scripts/ci.lua` finds it: `RULES_NVIM_DIR`,
  ---`<repo>/.deps/rules.nvim`, then a sibling checkout. Without one it skips on a developer machine,
  ---but raises under `CI`: the `tests` job checks the engine out, so its absence is the job being
  ---wrong, and a quiet skip there would be the silent green the `standalone` gate refuses.
  ---@param root string the repo root the candidates are relative to
  ---@param env { RULES_NVIM_DIR: string?, CI: string? }
  ---@return string? dir
  local function locate_rules(root, env)
    for _, d in ipairs({
      env.RULES_NVIM_DIR or "",
      root .. "/.deps/rules.nvim",
      vim.fs.dirname(root) .. "/rules.nvim",
    }) do
      if d ~= "" and vim.fn.filereadable(d .. "/lua/rules/engine/runner.lua") == 1 then
        return d
      end
    end
    if env.CI and env.CI ~= "" then
      error("rules.nvim not found at .deps/rules.nvim; CI's tests job must check it out", 0)
    end
    return nil
  end

  do
    local empty = vim.fn.tempname()
    vim.fn.mkdir(empty .. "/repo", "p")
    local root = empty .. "/repo"
    eq(locate_rules(root, {}), nil, "locate_rules: no checkout and no CI is a skip")
    local raised, msg = pcall(locate_rules, root, { CI = "true" })
    eq(raised, false, "locate_rules: no checkout under CI raises instead of skipping")
    ok(
      tostring(msg):find(".deps/rules.nvim", 1, true) ~= nil,
      "locate_rules: the CI error names the path"
    )
    local fake = empty .. "/fake-rules"
    vim.fn.mkdir(fake .. "/lua/rules/engine", "p")
    H.write(fake .. "/lua/rules/engine/runner.lua", { "return {}" })
    eq(
      locate_rules(root, { RULES_NVIM_DIR = fake, CI = "true" }),
      fake,
      "locate_rules: RULES_NVIM_DIR wins"
    )
    vim.fn.delete(empty, "rf")
  end

  local rules_dir = locate_rules(repo, { RULES_NVIM_DIR = vim.env.RULES_NVIM_DIR, CI = vim.env.CI })
  if not rules_dir then
    -- Visible, unlike a bare return: the n/a convention of testing.nvim marks the half as not
    -- applicable here (counted and listed in the summary, red under --strict), where the runner's
    -- `ok` line alone would read the same as a run of the real engine.
    print("n/a  rules_api_spec: real-engine half (rules.nvim not found; set RULES_NVIM_DIR)")
    return
  end

  -- What this block changes, put back however it ends.
  local saved_path = package.path
  local saved_loaded = {}
  for name, mod in pairs(package.loaded) do
    if name:match("^rules%.") or name == "rules" then
      saved_loaded[name] = mod
    end
  end
  local saved_vault, saved_trust = vim.env.RULES_VAULT, vim.env.RULES_TRUST
  local function restore()
    package.path = saved_path
    for name in pairs(package.loaded) do
      if (name:match("^rules%.") or name == "rules") and saved_loaded[name] == nil then
        package.loaded[name] = nil
      end
    end
    for name, mod in pairs(saved_loaded) do
      package.loaded[name] = mod
    end
    vim.env.RULES_VAULT, vim.env.RULES_TRUST = saved_vault, saved_trust
  end

  local ok_all, err = pcall(function()
    package.path = rules_dir .. "/lua/?.lua;" .. rules_dir .. "/lua/?/init.lua;" .. package.path
    vim.env.RULES_VAULT, vim.env.RULES_TRUST = nil, nil
    ok(rules_api.engine() ~= nil, "engine: rules.nvim loads from " .. rules_dir)

    local project = fixtures .. "/rules_engine/project"
    local ruleset = fixtures .. "/rules_engine/ruleset"

    -- catalog
    local cat = api.answer("rules/catalog", { root = project })
    eq(cat.available, true, "catalog: available for a project whose .rules.json names a ruleset")
    eq(
      cat.counts,
      { rules = 12, automated = 10, manual = 2, predicates = 5 },
      "catalog: 12 rules, 10 with a check (5 predicates), 2 manual"
    )
    eq(#cat.errors, 3, "catalog: the fixture's three broken blocks are reported, not dropped")
    local by_id = {}
    for _, rule in ipairs(cat.rules) do
      by_id[rule.id] = rule
    end
    local fix01 = by_id["FIX-01"]
    eq(fix01.check, "grep", "catalog: the check type")
    eq(fix01.has_check, true, "catalog: has_check")
    eq(fix01.family, "FIX", "catalog: the family")
    eq(fix01.section, "Mechanical checks", "catalog: the section")
    eq(fix01.source_line, 11, "catalog: the source line")
    eq(fix01.source_file, ruleset .. "/RULES.md", "catalog: the source file, with `..` folded")
    eq(fix01.agent.question, "Is every flatten call guarded?", "catalog: the agent hint")
    eq(by_id["FIX-06"].has_check, false, "catalog: a rule without a check is manual")
    eq(by_id["FIX-06"].check, nil, "catalog: and names no check type")
    eq(cat.gates, {
      { name = "release", families = { "FIX", "PRD" } },
      { name = "typo", families = { "NOPE" } },
    }, "catalog: the gates of .rules.json, a list sorted by name")
    eq(cat.rulesets[1].trusted, false, "catalog: a ruleset the host did not name is not trusted")
    eq(cat.rulesets[1].origin, "project", "catalog: it came from the project .rules.json")

    -- run, predicates not trusted
    local run =
      api.answer("rules/run", { root = project, rules_today = "2026-01-01" }, "gate:release,ZZZ")
    eq(run.available, true, "run: available")
    local status = {}
    for _, r in ipairs(run.results) do
      status[r.id] = r.status
    end
    eq(status["FIX-04"], "waived", "run: the project's .rules-waivers.json waives FIX-04")
    eq(status["FIX-01"], "fail", "run: a grep with a hit fails")
    eq(status["FIX-06"], "manual", "run: a rule without a check is manual")
    for i = 1, 5 do
      local id = ("PRD-%02d"):format(i)
      eq(status[id], "error", "run: untrusted predicate " .. id .. " is an error")
    end
    local prd01
    for _, r in ipairs(run.results) do
      if r.id == "PRD-01" then
        prd01 = r
      end
    end
    eq(prd01.findings[1].text, rules_api.NOT_TRUSTED, "run: and says the predicate was not trusted")
    eq(run.unknown, { "ZZZ" }, "run: a selected family that has no rule is named")
    eq(run.counts.waived, 1, "run: counts per status")

    -- run, predicates trusted by the host, per rule
    local trusted =
      api.answer("rules/run", { root = project, rules_trust = { ruleset } }, "PRD-01,PRD-02")
    local t_status = {}
    for _, r in ipairs(trusted.results) do
      t_status[r.id] = r.status
    end
    eq(t_status, { ["PRD-01"] = "pass", ["PRD-02"] = "fail" }, "run: a trusted predicate runs")
    local trusted_elsewhere = api.answer(
      "rules/run",
      { root = project, rules_trust = { fixtures .. "/rules_api" } },
      "PRD-01"
    )
    eq(
      trusted_elsewhere.results[1].status,
      "error",
      "run: trusting another folder trusts nothing here"
    )

    -- the host names the rulesets: they replace the project's list, the gates stay, and nothing is trusted by it
    eq(cat.rulesets_named, false, "named: a catalog of the project's own list says so")
    local own = (vim.fn.tempname():gsub("\\", "/")) .. "-rules $HOME"
    vim.fn.mkdir(own, "p")
    vim.fn.writefile({
      "# Own",
      "",
      "#### `FIX-01` - the same id",
      "",
      "```rule",
      'id = "FIX-01",',
      'severity = "critical",',
      "```",
      "",
      "#### `OWN-01` - code",
      "",
      "```rule",
      'id = "OWN-01",',
      'severity = "critical",',
      'check = { type = "lua_predicate", fn = function() return true end },',
      "```",
    }, own .. "/RULES.md")
    ---@param list string[]
    ---@return table<string, string> file_of, table catalog
    local function named(list)
      local answer = api.answer("rules/catalog", { root = project, rules_rulesets = list })
      local file_of = {}
      for _, rule in ipairs(answer.rules or {}) do
        file_of[rule.id] = rule.source_file
      end
      return file_of, answer
    end
    local alone, alone_cat = named({ own })
    eq(alone_cat.available, true, "named: a folder with a `$` in its name is read as it is called")
    eq(alone_cat.rulesets_named, true, "named: the answer says the list came from the host")
    eq(vim.tbl_count(alone), 2, "named: only the rules of the named ruleset")
    eq(alone_cat.gates, cat.gates, "named: the gates of the project stay")
    local first, first_cat = named({ own, ruleset })
    eq(first["FIX-01"], own .. "/RULES.md", "named: of one id twice the first ruleset counts")
    ok(
      table.concat(first_cat.errors, "\n"):find("duplicate rule id FIX-01", 1, true) ~= nil,
      "named: and the other one is an error of the catalog"
    )
    local second = named({ ruleset, own })
    eq(second["FIX-01"], ruleset .. "/RULES.md", "named: the order decides")
    local untold = api.answer("rules/run", { root = project, rules_rulesets = { own } }, "OWN-01")
    eq(untold.results[1].status, "error", "named: a named ruleset is not a trusted one")
    vim.fn.delete(own, "rf")

    -- a project without gates: still a list, so it encodes as `[]` like a full one encodes as a list
    local nogates = api.answer("rules/catalog", { root = fixtures .. "/rules_api/nogates" })
    eq(nogates.available, true, "no gates: available")
    eq(nogates.gates, {}, "no gates: an empty list")
    ok(
      require("docmap.core.json").encode(cat):find('"gates":[{', 1, true) ~= nil,
      "gates: a project with gates encodes them as a JSON list"
    )

    -- empty states
    local bare = api.answer("rules/catalog", { root = fixtures .. "/rules_api/bare" })
    eq(bare.available, false, "no .rules.json: not available")
    ok(
      tostring(bare.reason):match("^no ruleset is configured") ~= nil,
      "no .rules.json: says nothing is configured"
    )
    local missing = api.answer("rules/catalog", { root = fixtures .. "/rules_api/missing" })
    eq(missing.available, false, "missing ruleset: not available")
    ok(
      tostring(missing.reason):find("no-such-ruleset", 1, true) ~= nil,
      "missing ruleset: names it"
    )
    local none = api.answer("rules/run", { root = project }, nil)
    eq(none.available, false, "run: nothing selected is not a whole-catalog sweep")
    local nothing = api.answer("rules/run", { root = project }, "gate:typo")
    eq(nothing.available, false, "run: a gate whose families have no rule matches nothing")
    eq(nothing.unknown, { "gate:typo/NOPE" }, "run: and names what matched nothing")

    -- plan: the agent fixture's `.rules.json` sets a family scope, a deny entry and a 600-byte limit
    ok(rules_api.agent_engine() ~= nil, "agent: rules.nvim's agent functions load")
    local agent_project = fixtures .. "/rules_api/agent/project"
    local answers = fixtures .. "/rules_api/agent/answers"
    local plan = api.answer("rules/plan", { root = agent_project }, "AGT,SCP,NOPE")
    eq(plan.available, true, "plan: available")
    eq(#plan.batches, 2, "plan: two requests")
    local b1 = plan.batches[1]
    eq(b1.files, { "lua/a.lua", "lua/b.lua" }, "plan: the files of the first request")
    eq(b1.rules[1].id, "AGT-01", "plan: a rule with its own scope")
    eq(b1.rules[1].source, "rule", "plan: whose scope is its own")
    eq(b1.rules[2].id, "SCP-01", "plan: shares the request with a rule of the same files")
    eq(b1.rules[2].source, "family", "plan: whose scope is its family's")
    eq(b1.bytes, 139, "plan: byte size of the request's files")
    eq(b1.tokens, math.ceil(b1.chars / 4), "plan: the token estimate")
    ok(b1.system:find("data to judge", 1, true) ~= nil, "plan: the system text of rules.nvim")
    ok(
      b1.prompt:find('4:   local mod = require("x")', 1, true) ~= nil,
      "plan: the files numbered in the prompt"
    )
    eq(
      plan.batches[2].rules[1].truncated,
      { total = 3, kept = 1 },
      "plan: max_files says what it cut"
    )
    eq(plan.denied, { ".env", "keys/server.pem" }, "plan: the deny list holds")
    for _, b in ipairs(plan.batches) do
      for _, f in ipairs(b.files) do
        ok(f ~= ".env" and not f:match("%.pem$"), "plan: no denied file is in a request: " .. f)
      end
    end
    local not_sent = {}
    for _, s in ipairs(plan.skipped) do
      not_sent[s.id] = s.status .. ": " .. s.reason
    end
    eq(not_sent, {
      ["AGT-02"] = "manual: scope matches no file that may be sent (2 denied)",
      ["AGT-03"] = "manual: no scope to look in",
      ["AGT-04"] = "unclear: context exceeds limit (931 bytes, limit 600)",
      ["AGT-05"] = "unclear: none of the files of the batch could be read",
    }, "plan: what is not sent, and why")
    eq(plan.with_check, {
      { id = "AGT-06", check = "grep" },
      { id = "AGT-07", check = "lua_predicate" },
    }, "plan: rules with a check are left to rules/run (the predicate does not run)")
    eq(plan.unknown, { "NOPE" }, "plan: a selected family without rules is named")
    eq(plan.totals.requests, 2, "plan: totals")
    eq(plan.limits, { batch_size = 8, max_context_bytes = 600 }, "plan: the limits in force")
    eq(
      plan.agent,
      { backends = { "ollama" }, models = { "qwen-test" } },
      "plan: the project's allow-list"
    )
    local only_checks = api.answer("rules/plan", { root = agent_project }, "AGT-06")
    eq(#only_checks.batches, 0, "plan: a selection of checked rules sends nothing")

    -- validate
    local function validate(id, file)
      return api.answer(
        "rules/validate",
        { root = agent_project, rules_answer_file = answers .. "/" .. file },
        id
      )
    end
    local v = validate("AGT-01", "violation.json")
    eq(v.available, true, "validate: available")
    eq(v.sent, { "lua/a.lua", "lua/b.lua" }, "validate: the files its request carries")
    eq(v.proposal.status, "violation", "validate: a violation that holds up")
    eq(v.proposal.proposed, true, "validate: a proposal")
    eq(v.proposal.verified, false, "validate: never a verdict")
    eq(#v.proposal.findings, 1, "validate: only the literal quote survives")
    eq(v.proposal.findings[1].line, 4, "validate: at its line")
    eq(#v.proposal.dropped, 3, "validate: the invented quote, the unsent file, the null line")
    eq(v.proposal.dropped[3].line, nil, "validate: a JSON null in a dropped finding is left out")
    local scp = validate("SCP-01", "violation.json")
    eq(scp.proposal.status, "compliant", "validate: the other rule of the same answer")
    eq(scp.proposal.unchecked, { "lua/b.lua" }, "validate: the sent file it did not name")
    local unsent = validate("AGT-01", "unsent.json")
    eq(unsent.proposal.status, "unclear", "validate: checked names a file that was not sent")
    local prose = validate("AGT-01", "prose.txt")
    eq(prose.proposal.status, "unclear", "validate: prose is unclear")
    eq(
      prose.proposal.raw,
      "Looks fine to me, nothing to report.\n",
      "validate: with the raw text attached"
    )
    local denied = validate("AGT-02", "violation.json")
    eq(denied.proposal.status, "unclear", "validate: a rule that is not sent")
    eq(denied.sent, {}, "validate: has no files to claim")
    local checked_rule = validate("AGT-06", "violation.json")
    eq(checked_rule.available, false, "validate: a rule with a check is refused")
    local unknown = validate("NOPE-01", "violation.json")
    eq(unknown.unknown, { "NOPE-01" }, "validate: an unknown id is named")

    -- attach: one file as a request carries it, decided by the same planner
    local function attach(path)
      return api.answer("rules/attach", { root = agent_project }, path)
    end
    local a = attach("lua/a.lua")
    eq(a.available, true, "attach: available")
    eq(a.sent, true, "attach: a file of the tree may go")
    eq(a.file, "lua/a.lua", "attach: named as the request names it")
    ok(a.text:find("^=== lua/a.lua ===\n1: ") ~= nil, "attach: the file block, numbered")
    ok(a.text:find('4:   local mod = require("x")', 1, true) ~= nil, "attach: with its lines")
    ok(a.text:find("ATTACH", 1, true) == nil, "attach: nothing of the stand-in rule")
    eq(a.bytes, 96, "attach: its size")
    eq(a.tokens, math.ceil(a.chars / 4), "attach: the token estimate")
    eq(attach("./lua\\a.lua").file, "lua/a.lua", "attach: a path is normalised")
    local env = attach(".env")
    eq(
      { env.sent, env.denied, env.text },
      { false, true, nil },
      "attach: the built-in deny list holds"
    )
    eq(attach("keys/server.pem").denied, true, "attach: agent.deny holds")
    eq(attach("KEYS/server.pem").sent, false, "attach: a deny entry in another case holds")
    local big = attach("lua/big.lua")
    eq(big.sent, false, "attach: a file over the context limit is not sent")
    ok(tostring(big.reason):find("^context exceeds limit") ~= nil, "attach: and says so")
    eq(attach("lua/blob.bin").sent, false, "attach: a binary file is not sent")
    eq(
      attach("lua/nope.lua").reason,
      "no such file in the tree a request may read from",
      "attach: a missing file"
    )
    for _, bad in ipairs({
      "",
      "../x.lua",
      "lua/../../x",
      "/etc/passwd",
      "C:/x",
      "lua/*.lua",
      "a\nb",
    }) do
      eq(attach(bad).available, false, "attach: refused: " .. vim.inspect(bad))
    end
    eq(api.NOT_SERVED["rules/attach"], true, "attach: not offered by :DocMap serve")

    -- accept and waive: they write, so into a copy of the agent fixture in a throwaway folder
    ok(rules_api.write_engine() ~= nil, "write: rules.nvim's writers load")
    local scratch = (vim.fn.tempname():gsub("\\", "/")) .. "-rules-write"
    vim.fn.mkdir(scratch, "p")
    for _, part in ipairs({ "project", "ruleset" }) do
      local from = fixtures .. "/rules_api/agent/" .. part
      for name, kind in vim.fs.dir(from, { depth = 10 }) do
        local src, dst = from .. "/" .. name, scratch .. "/" .. part .. "/" .. name
        if kind == "directory" then
          vim.fn.mkdir(dst, "p")
        else
          vim.fn.mkdir(vim.fs.dirname(dst), "p")
          vim.fn.writefile(vim.fn.readfile(src, "b"), dst, "b")
        end
      end
    end
    local wproject = scratch .. "/project"
    local verdicts_file = wproject .. "/.rules-verdicts.json"
    local waivers_file = wproject .. "/.rules-waivers.json"
    local function bytes(path)
      local fh = io.open(path, "rb")
      if not fh then
        return nil
      end
      local text = fh:read("*a")
      fh:close()
      return text
    end
    local function accept(id, proposal, extra)
      local o = vim.tbl_extend("force", { root = wproject, rules_proposal = proposal }, extra or {})
      return api.answer("rules/accept", o, id)
    end
    local proposal = vim.deepcopy(v.proposal)

    local written =
      accept("AGT-01", proposal, { rules_by = "Tester", rules_note = "checked a.lua" })
    eq(written.available, true, "accept: a violation that held up is written")
    eq(written.written, true, "accept: says it wrote")
    eq(written.file, ".rules-verdicts.json", "accept: names the file")
    eq(written.verdict.verdict, "violation", "accept: the verdict is what was proposed")
    eq(written.verdict.by, "Tester", "accept: by the person the host named")
    eq(written.verdict.note, "checked a.lua", "accept: with the note")
    eq(
      written.verdict.evidence,
      { { file = "lua/a.lua", line = 4 } },
      "accept: the finding is the evidence"
    )
    eq(written.verdict.scope.count, 2, "accept: the scope of the request, planned again")
    eq(written.verdict.date, os.date("%Y-%m-%d"), "accept: dated today, not by the host")
    local on_disk = vim.json.decode(bytes(verdicts_file))
    eq(on_disk["AGT-01"].by, "Tester", "accept: the file holds the verdict")

    -- the proposal as a file, the way the command line hands it over
    local proposal_file = scratch .. "/proposal.json"
    vim.fn.writefile({ vim.json.encode(proposal) }, proposal_file)
    local again = api.answer(
      "rules/accept",
      { root = wproject, rules_proposal_file = proposal_file, rules_by = "Other" },
      "AGT-01"
    )
    eq(
      again.verdict.by,
      "Other",
      "accept: a later acceptance of the same rule replaces the verdict"
    )

    -- the texts as UTF-8 JSON in a file (`--input=`): a name and a note outside any ANSI code page, a byte order mark
    local input_file = scratch .. "/input.json"
    local function input(doc)
      local fh = assert(io.open(input_file, "wb"))
      fh:write("\239\187\191" .. vim.json.encode(doc))
      fh:close()
    end
    input({ by = "Jürgen 测试", note = "geprüft: a.lua" })
    local from_file = api.answer(
      "rules/accept",
      { root = wproject, rules_proposal_file = proposal_file, rules_input_file = input_file },
      "AGT-01"
    )
    eq(from_file.available, true, "accept --input: written")
    eq(from_file.verdict.by, "Jürgen 测试", "accept --input: by, byte for byte")
    eq(from_file.verdict.note, "geprüft: a.lua", "accept --input: the note, byte for byte")
    eq(
      vim.json.decode(bytes(verdicts_file))["AGT-01"].by,
      "Jürgen 测试",
      "accept --input: the file holds it unchanged"
    )

    -- what a person decided, read back by the route that only reads
    local j = api.answer("rules/judged", { root = wproject })
    eq(j.available, true, "judged: answers")
    eq(#j.verdicts, 1, "judged: the one verdict")
    eq(
      { j.verdicts[1].id, j.verdicts[1].verdict, j.verdicts[1].by, j.verdicts[1].evidence },
      { "AGT-01", "violation", "Jürgen 测试", 1 },
      "judged: the verdict as the file holds it"
    )
    eq(j.stale_checked, false, "judged: without git nothing is said about staleness")
    eq(j.verdicts[1].stale, nil, "judged: ...and stale is left out")
    eq(j.waivers, {}, "judged: no waivers file is no waivers")
    eq(j.unreadable, {}, "judged: nothing unreadable")
    eq(j.today, os.date("%Y-%m-%d"), "judged: today is the engine's local day")
    local function git_says(text)
      return function(_, args)
        eq(args[1], "log", "judged: asks git log")
        return text
      end
    end
    local later = api.answer("rules/judged", {
      root = wproject,
      git = git_says(">2999-01-02\nlua/a.lua\nlua/b.lua\n>2999-01-01\nlua/a.lua\n"),
    })
    eq(later.stale_checked, true, "judged: with git it is checked")
    eq(later.verdicts[1].stale, true, "judged: evidence changed after the verdict")
    eq(
      later.verdicts[1].stale_reasons,
      { "file lua/a.lua changed 2999-01-02" },
      "judged: the last day the evidence changed, from the newest commit"
    )
    local earlier = api.answer("rules/judged", {
      root = wproject,
      git = git_says(">2000-01-01\nlua/a.lua\n"),
    })
    eq(earlier.verdicts[1].stale, false, "judged: a change before the verdict leaves it current")

    -- refusals: the file stays as it is
    local before = bytes(verdicts_file)
    local function refused(answer, pattern, msg)
      eq(answer.available, false, msg .. ": refused")
      ok(
        tostring(answer.reason):find(pattern) ~= nil,
        msg .. ": says why (" .. tostring(answer.reason) .. ")"
      )
      eq(bytes(verdicts_file), before, msg .. ": the verdicts file is unchanged")
    end
    refused(
      accept("AGT-01", unsent.proposal, { rules_by = "Tester" }),
      "unclear is not a verdict",
      "accept: an unclear proposal"
    )
    local verified = vim.deepcopy(proposal)
    verified.verified = true
    refused(
      accept("AGT-01", verified, { rules_by = "Tester" }),
      "verified is refused",
      "accept: a proposal that says it is verified"
    )
    refused(accept("AGT-01", proposal, {}), "^by is required", "accept: without a person")
    refused(
      accept("AGT-01", proposal, { rules_by = "  " }),
      "must name a person",
      "accept: with a blank person"
    )
    refused(
      accept("SCP-01", proposal, { rules_by = "Tester" }),
      "is about AGT%-01, not SCP%-01",
      "accept: a proposal about another rule"
    )
    -- the host cannot widen what was sent: its own `sent` is replaced by the plan's
    local forged = vim.deepcopy(proposal)
    forged.sent = { "lua/a.lua", "lua/b.lua", ".env" }
    forged.findings = { { file = ".env", line = 1, quote = "x" } }
    refused(
      accept("AGT-01", forged, { rules_by = "Tester" }),
      "was not sent",
      "accept: evidence in a file the request did not carry"
    )
    refused(
      accept(
        "AGT-06",
        vim.tbl_extend("force", proposal, { rule_id = "AGT-06" }),
        { rules_by = "T" }
      ),
      "has a check",
      "accept: a rule with a check"
    )
    refused(
      accept(
        "AGT-02",
        vim.tbl_extend("force", proposal, { rule_id = "AGT-02" }),
        { rules_by = "T" }
      ),
      "is not sent",
      "accept: a rule that is not sent"
    )
    refused(
      api.answer(
        "rules/accept",
        { root = wproject, rules_proposal = "[1, 2]", rules_by = "T" },
        "AGT-01"
      ),
      "not a JSON object",
      "accept: a proposal that is not an object"
    )
    refused(
      api.answer("rules/accept", { root = wproject, rules_by = "T" }, "AGT-01"),
      "no proposal given",
      "accept: no proposal"
    )
    refused(accept("AGT-01,SCP-01", proposal, { rules_by = "T" }), "exactly one", "accept: two ids")

    -- a verdicts file that exists and cannot be used is never overwritten
    vim.fn.writefile({ "{ not json" }, verdicts_file)
    before = bytes(verdicts_file)
    refused(
      accept("AGT-01", proposal, { rules_by = "Tester" }),
      "could not parse",
      "accept: a broken verdicts file"
    )

    -- waive. `rules.ops` shows the settings' warnings (the fixture's ruleset lies outside the project) as a toast
    -- of the editor, a window this suite would leave behind; the answer carries them in `warnings` anyway. Held
    -- back here: `restore()` drops this module again, it was not loaded before this block.
    require("rules.util.notify").warn = function() end
    local function waive(id, extra)
      return api.answer(
        "rules/waive",
        vim.tbl_extend("force", { root = wproject }, extra or {}),
        id
      )
    end
    local w = waive("AGT-02", {
      rules_reason = "out of scope here",
      rules_expires = "2099-01-31",
      rules_paths = "lua/a.lua, lua/b.lua",
    })
    eq(w.available, true, "waive: written")
    eq(w.outcome, "waived", "waive: the outcome of rules.ops")
    eq(w.written, true, "waive: says it wrote")
    eq(w.waiver, {
      reason = "out of scope here",
      expires = "2099-01-31",
      paths = { "lua/a.lua", "lua/b.lua" },
    }, "waive: the waiver as the file now holds it")
    local wbefore = bytes(waivers_file)
    eq(
      vim.json.decode(wbefore)["AGT-02"].reason,
      "out of scope here",
      "waive: the file holds the waiver"
    )
    local same = waive("AGT-02", {
      rules_reason = "out of scope here",
      rules_expires = "2099-01-31",
      rules_paths = "lua/a.lua,lua/b.lua",
    })
    eq(
      { same.available, same.outcome, same.written },
      { true, "unchanged", false },
      "waive: the same again changes nothing"
    )
    local function wrefused(answer, pattern, msg)
      eq(answer.available, false, msg .. ": refused")
      ok(
        tostring(answer.reason):find(pattern) ~= nil,
        msg .. ": says why (" .. tostring(answer.reason) .. ")"
      )
      eq(bytes(waivers_file), wbefore, msg .. ": the waivers file is unchanged")
    end
    wrefused(
      waive("AGT-02", { rules_reason = "other" }),
      "waived already",
      "waive: a waiver that is there"
    )
    wrefused(
      waive("NOPE-01", { rules_reason = "x" }),
      "no loaded rule",
      "waive: an id no ruleset has"
    )
    wrefused(waive("AGT-03", {}), "^reason is required", "waive: without a reason")
    wrefused(
      waive("AGT-03", { rules_reason = "x", rules_expires = "2027-13-01" }),
      "calendar date",
      "waive: an expiry that is no date"
    )
    wrefused(
      waive("AGT-03", { rules_reason = "x", rules_paths = "../outside" }),
      "",
      "waive: a path that leaves the project"
    )

    -- the texts of a waiver as UTF-8 JSON in a file
    input({ reason = "nur für 测试", paths = { "lua/a.lua" }, expires = "2099-02-01" })
    local wfile = waive("AGT-03", { rules_input_file = input_file })
    eq(wfile.available, true, "waive --input: written")
    eq(wfile.waiver, {
      reason = "nur für 测试",
      expires = "2099-02-01",
      paths = { "lua/a.lua" },
    }, "waive --input: the waiver, byte for byte")
    wbefore = bytes(waivers_file)
    input({ reason = "again" })
    wrefused(
      waive("AGT-04", { rules_input_file = input_file, rules_reason = "flag" }),
      "given twice",
      "waive --input: a text from the file and a flag"
    )
    input({ reason = "x", who = "y" })
    wrefused(
      waive("AGT-04", { rules_input_file = input_file }),
      'unknown key "who"',
      "waive --input: a key it does not know"
    )
    input({ "a list" })
    wrefused(
      waive("AGT-04", { rules_input_file = input_file }),
      "not a JSON object",
      "waive --input: not an object"
    )
    input({ reason = 5 })
    wrefused(
      waive("AGT-04", { rules_input_file = input_file }),
      "must be a text",
      "waive --input: a number for a text"
    )
    wrefused(
      waive("AGT-04", { rules_input_file = scratch .. "/missing.json" }),
      "cannot be read",
      "waive --input: a file that is not there"
    )

    -- judged: the waivers, one past its last day, and a file that cannot be used
    local jw = api.answer("rules/judged", { root = wproject })
    local ids = vim.tbl_map(function(x)
      return x.id
    end, jw.waivers)
    eq(ids, { "AGT-02", "AGT-03" }, "judged: the waivers, sorted by id")
    eq(
      { jw.waivers[1].expired, jw.waivers[1].partial, jw.waivers[1].expires },
      { false, true, "2099-01-31" },
      "judged: a waiver for some paths, not expired"
    )
    local wdoc = vim.json.decode(bytes(waivers_file))
    wdoc["OLD-01"] = { reason = "until then", expires = "2000-01-01" }
    wdoc["ALL-01"] = "everywhere"
    vim.fn.writefile({ vim.json.encode(wdoc) }, waivers_file)
    jw = api.answer("rules/judged", { root = wproject })
    local by = {}
    for _, entry in ipairs(jw.waivers) do
      by[entry.id] = entry
    end
    eq(by["OLD-01"].expired, true, "judged: past its last day")
    eq(
      { by["ALL-01"].reason, by["ALL-01"].partial },
      { "everywhere", false },
      "judged: the short form"
    )
    vim.fn.writefile({ "[1" }, waivers_file)
    jw = api.answer("rules/judged", { root = wproject })
    eq(jw.waivers, {}, "judged: a broken waivers file has no waivers to list")
    eq(jw.unreadable[1].file, ".rules-waivers.json", "judged: ...and says it cannot be used")
    wbefore = bytes(waivers_file)
    wrefused(
      waive("AGT-03", { rules_reason = "x" }),
      "cannot be used",
      "waive: a broken waivers file"
    )

    -- the flags of the command line, read the same way by both hosts
    eq({ rules_api.write_flag("--by=Stefan") }, { "rules_by", "Stefan" }, "write_flag: --by")
    eq({ rules_api.write_flag("--note=") }, { "rules_note", "" }, "write_flag: an empty value")
    eq({ rules_api.write_flag("--paths=a,b") }, { "rules_paths", "a,b" }, "write_flag: --paths")
    eq(
      { rules_api.write_flag("--input=C:/t/in.json") },
      { "rules_input_file", "C:/t/in.json" },
      "write_flag: --input"
    )
    eq({ rules_api.write_flag("--select=X") }, { nil, nil }, "write_flag: not one of its flags")
    eq(
      api.WRITES,
      { ["rules/accept"] = true, ["rules/waive"] = true },
      "routes: the two that write"
    )

    -- judged over a real history: the paths git answers have to be the paths of the evidence, for a project in a
    -- folder of its repository and for a name git quotes unless it is asked not to. Through both hosts' git runners.
    local UMLAUT = "lua/\195\164.lua" -- ä.lua
    local jrepo = scratch .. "/judged"
    local jroot = jrepo .. "/sub"
    local function git(...)
      local cmd = { "git", "-c", "user.name=docmap-spec", "-c", "user.email=docmap-spec@test" }
      return vim.system(vim.list_extend(cmd, { ... }), { cwd = jrepo, text = true }):wait()
    end
    local function put(path, line)
      vim.fn.mkdir(vim.fs.dirname(path), "p")
      vim.fn.writefile({ line }, path)
    end
    vim.fn.mkdir(jroot, "p")
    if git("init", "-q").code ~= 0 then
      print("n/a  rules_api_spec: judged over a real history: git unavailable")
    else
      local function verdict(file)
        return {
          verdict = "compliant",
          date = "2020-01-01",
          by = "Tester",
          evidence = { { file = file } },
        }
      end
      put(jroot .. "/lua/a.lua", "return 1")
      put(jroot .. "/" .. UMLAUT, "return 1")
      -- Beside the project, under the name of a file the project has: not its change.
      put(jrepo .. "/lua/still.lua", "return 1")
      eq(git("add", "-A").code, 0, "judged fixture: git add")
      local committed = git("commit", "-q", "-m", "c")
      eq(committed.code, 0, "judged fixture: git commit: " .. tostring(committed.stderr))
      put(jroot .. "/lua/still.lua", "return 1")
      put(
        jroot .. "/.rules-verdicts.json",
        vim.json.encode({
          ["JDG-01"] = verdict("lua/a.lua"),
          ["JDG-02"] = verdict(UMLAUT),
          ["JDG-03"] = verdict("lua/still.lua"),
        })
      )
      package.path = repo .. "/?.lua;" .. package.path
      for host, runner in pairs({
        editor = function(o, args)
          local out =
            vim.system(vim.list_extend({ "git" }, args), { cwd = o.root, text = true }):wait()
          return out.code == 0 and out.stdout or nil, out.stderr
        end,
        standalone = function(o, args)
          return require("standalone.git_run").run(o, args, vim.fn.has("win32") == 1)
        end,
      }) do
        local answer = api.answer("rules/judged", { root = jroot, git = runner })
        eq(answer.stale_checked, true, host .. ": judged: the history was read")
        local stale = {}
        for _, judged in ipairs(answer.verdicts) do
          stale[judged.id] = judged.stale
        end
        eq(
          stale,
          { ["JDG-01"] = true, ["JDG-02"] = true, ["JDG-03"] = false },
          host .. ": judged: stale is what changed in the project, whatever its name"
        )
      end
    end
    vim.fn.delete(scratch, "rf")
  end)
  restore()
  if not ok_all then
    error(err, 0)
  end
end
