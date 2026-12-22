---@diagnostic disable: need-check-nil
-- TESTS/checklist_agent_spec.lua -- checklist items as an agent selection: `core/checklist_agent.lua` (ids and
-- stand-in rules, pure), the route `checklist/items`, and the items behind `rules/plan`, `rules/validate` and
-- `rules/accept`.
--
-- The first half needs no `rules.nvim`. The second runs its real planner, validator and verdict store over the fixture
-- `TESTS/fixtures/rules_api/checklist` (no ruleset at all, a deny entry, a family scope that must never apply) when
-- a checkout is reachable, and is n/a otherwise; under `CI` a missing checkout raises, as in `rules_api_spec.lua`.
-- No model is asked anywhere: an answer is a JSON text written here.

return function(H)
  local ok = H.ok
  local function eq(got, want, msg)
    if not vim.deep_equal(got, want) then
      error(("FAIL %s: expected %s, got %s"):format(msg, vim.inspect(want), vim.inspect(got)), 2)
    end
  end
  local agent = require("docmap.core.checklist_agent")
  local checklist = require("docmap.core.checklist")
  local rules_api = require("docmap.core.rules_api")
  local api = require("docmap.core.api")

  local repo = (debug.getinfo(1, "S").source:sub(2):match("(.*)[/\\]TESTS[/\\]")) or "."
  repo = (vim.fn.fnamemodify(repo, ":p"):gsub("\\", "/"):gsub("/+$", ""))
  local project = repo .. "/TESTS/fixtures/rules_api/checklist"

  local function ledger_of(text)
    return { files = { { path = "c.md", name = "c", sections = checklist.parse(text, "c.md") } } }
  end

  -- ------------------------------------------------------------ ids
  local before = agent.items(ledger_of(table.concat({
    "## A",
    "- [x] one",
    "      <!-- @ref lua/a.lua:4 -->",
    "- [x] twice",
    "- [x] twice",
  }, "\n")))
  eq(#before, 3, "ids: every item has one")
  for _, entry in ipairs(before) do
    ok(agent.is_id(entry.id), "ids: is_id knows its own ids: " .. entry.id)
  end
  ok(before[2].id ~= before[3].id, "ids: the same statement twice has two ids")
  local after = agent.items(ledger_of(table.concat({
    "## A",
    "- [x] a new one above",
    "- [x] one",
    "      <!-- @ref lua/a.lua:9 -->",
    "      <!-- @verified 2026-02-02 -->",
  }, "\n")))
  eq(after[2].id, before[1].id, "ids: a moved item, line and date keep the id")
  local other = agent.items(ledger_of("- [x] one\n      <!-- @ref lua/b.lua -->"))
  ok(other[1].id ~= before[1].id, "ids: another citation is another question")
  for _, no in ipairs({ "CHECKLIST-01", "CHECKLIST", "DEP-01", "CHECKLIST-0123456789abc", "" }) do
    eq(agent.is_id(no), false, "ids: not an item: " .. no)
  end
  eq(agent.is_id(nil), false, "ids: nil is no id")

  -- ------------------------------------------------------------ the stand-in rule
  local rule = agent.rule(before[1], rules_api.one_path)
  eq(rule.agent.include, { "lua/a.lua" }, "rule: the cited file is the only scope")
  eq(rule.check, nil, "rule: no check, so an agent may be asked")
  ok(rule.text:find("lua/a.lua, line 4", 1, true) ~= nil, "rule: names the cited line")
  for _, bad in ipairs({ "lua/*.lua", "../x.lua", "/etc/passwd", "C:/x", "lua/../../x" }) do
    local none, why = agent.rule({ id = "x", item = { ref = bad, text = "t" } }, rules_api.one_path)
    eq(none, nil, "rule: refused citation " .. bad)
    ok(tostring(why):find("cited path", 1, true) ~= nil, "rule: and says why: " .. tostring(why))
  end
  local long = { id = "x", item = { ref = "a", text = ("t"):rep(agent.MAX_TEXT_BYTES + 1) } }
  eq(agent.rule(long, rules_api.one_path), nil, "rule: a text too long is refused")

  -- ------------------------------------------------------------ checklist/items
  local function git_says(text)
    return function(_, args)
      eq(args[1], "log", "items: asks git log")
      return text
    end
  end
  local moved = git_says("\0302026-03-01\nlua/a.lua\nlua/big.lua\nkeys/server.pem\nlua/*.lua\n")
  local function items(git)
    return api.answer("checklist/items", { root = project, git = git })
  end
  local list = items(moved)
  eq(list.available, true, "items: available without a map and without a ruleset")
  eq(list.source, "docs/CHECKLIST.md", "items: where they come from")
  local by_text = {}
  for _, item in ipairs(list.items) do
    by_text[item.text] = item
  end
  local load_item = by_text["`M.load` never requires a module"]
  eq(
    { load_item.state, load_item.commits, load_item.last_commit, load_item.verified },
    { "stale", 1, "2026-03-01", "2026-01-10" },
    "items: a cited file with a later commit"
  )
  eq({ load_item.ref, load_item.ref_line }, { "lua/a.lua", 4 }, "items: the citation")
  eq(load_item.section, "Loading", "items: the section")
  local returned = by_text["The module table is returned as it is"]
  eq(returned.state, "current", "items: a file that did not move")
  eq(by_text["Nobody has read this one yet"].state, "unverified", "items: unverified")
  local wild = by_text["Every module is small"]
  eq({ wild.state, wild.askable }, { "stale", false }, "items: stale, but a pattern is not asked")
  ok(tostring(wild.reason):find("pattern", 1, true) ~= nil, "items: and says why")
  local offered = {}
  for _, id in ipairs(list.stale) do
    offered[id] = true
  end
  eq(offered[load_item.id], true, "items: the stale one is offered")
  eq(offered[returned.id], nil, "items: the current one is not")
  eq(offered[by_text["Nobody has read this one yet"].id], nil, "items: nor the unverified one")
  eq(offered[wild.id], nil, "items: nor one that cannot be asked")
  eq(items(nil).available, false, "items: without git nothing is called current")
  eq(
    api.answer("checklist/items", { root = repo .. "/TESTS/fixtures/rules_engine/project" }).reason,
    "this repository has no checklist",
    "items: a project without a checklist"
  )

  -- ------------------------------------------------------------ the real engine
  local rules_dir
  for _, dir in ipairs({
    vim.env.RULES_NVIM_DIR or "",
    repo .. "/.deps/rules.nvim",
    repo .. "/../rules.nvim",
  }) do
    if dir ~= "" and vim.fn.filereadable(dir .. "/lua/rules/engine/runner.lua") == 1 then
      rules_dir = dir
      break
    end
  end
  if not rules_dir then
    if vim.env.CI then
      error("rules.nvim is not reachable: the CI checks it out")
    end
    print("n/a  no rules.nvim checkout (RULES_NVIM_DIR)")
    return
  end

  local saved_path, saved_loaded = package.path, {}
  for name, mod in pairs(package.loaded) do
    if name:match("^rules%.") or name == "rules" then
      saved_loaded[name] = mod
    end
  end
  local saved_vault, saved_trust = vim.env.RULES_VAULT, vim.env.RULES_TRUST
  local scratch
  local ok_all, err = pcall(function()
    package.path = rules_dir .. "/lua/?.lua;" .. rules_dir .. "/lua/?/init.lua;" .. package.path
    vim.env.RULES_VAULT, vim.env.RULES_TRUST = nil, nil

    local ids = {}
    for _, item in ipairs(list.items) do
      ids[#ids + 1] = item.id
    end
    local plan =
      api.answer("rules/plan", { root = project }, table.concat(ids, ",") .. ",CHECKLIST")
    eq(plan.available, true, "plan: a project without any ruleset can ask about its checklist")
    eq(plan.unknown, {}, "plan: every id was found")
    local sent = {}
    for _, batch in ipairs(plan.batches) do
      for _, file in ipairs(batch.files) do
        sent[file] = true
      end
      for _, r in ipairs(batch.rules) do
        eq(r.source, "rule", "plan: the citation is the scope, never the family's: " .. r.id)
      end
    end
    eq(sent, { ["lua/a.lua"] = true, ["lua/b.lua"] = true }, "plan: only cited files, no more")
    eq(plan.denied, { "keys/server.pem" }, "plan: the deny list holds for a citation")
    eq(plan.agent.backends, { "ollama" }, "plan: with the project's allow-list")
    local why = {}
    for _, s in ipairs(plan.skipped) do
      why[s.id] = s.reason
    end
    local function why_of(text)
      return tostring(why[by_text[text].id])
    end
    ok(why_of("The key is only a stand-in"):find("1 denied", 1, true) ~= nil, "plan: denied")
    ok(why_of("Every module is small"):find("pattern", 1, true) ~= nil, "plan: a pattern")
    ok(
      why_of("The file outside is somebody else's"):find("inside the project", 1, true) ~= nil,
      "plan: a path that leaves the project"
    )
    ok(
      why_of("The big file is generated"):find("context exceeds limit", 1, true) ~= nil,
      "plan: size"
    )
    ok(
      why_of("A fact about the project, not about a file"):find("cites no file", 1, true) ~= nil,
      "plan: no citation"
    )
    local family = api.answer("rules/plan", { root = project }, "CHECKLIST")
    eq(
      family.available,
      false,
      "plan: the family alone is no selection: items are named one by one"
    )
    local gone = api.answer("rules/plan", { root = project }, "CHECKLIST-0123456789ab")
    eq(gone.unknown, { "CHECKLIST-0123456789ab" }, "plan: an item that is gone is named")

    -- the prompt
    local text
    for _, batch in ipairs(plan.batches) do
      if batch.files[1] == "lua/a.lua" then
        text = batch.prompt
      end
    end
    ok(text:find("### " .. load_item.id .. " (info)", 1, true) ~= nil, "prompt: the item's block")
    ok(text:find(load_item.text, 1, true) ~= nil, "prompt: the statement")
    ok(text:find('4:   local mod = require("x")', 1, true) ~= nil, "prompt: the numbered file")

    -- validate: the quotes are held against the tree
    local function answer(verdict, findings)
      return vim.json.encode({
        results = {
          {
            rule = load_item.id,
            verdict = verdict,
            checked = { "lua/a.lua" },
            findings = findings,
            verified = true,
          },
        },
      })
    end
    local function validate(root, body)
      return api.answer("rules/validate", { root = root, rules_answer = body }, load_item.id)
    end
    local real = { file = "lua/a.lua", line = 4, quote = 'local mod = require("x")' }
    local invented = { file = "lua/a.lua", line = 4, quote = "os.exit(1)" }
    local v = validate(project, answer("violation", { real, invented }))
    eq(v.available, true, "validate: answers for an item")
    eq(v.sent, { "lua/a.lua" }, "validate: the cited file is what was sent")
    eq(
      { v.proposal.status, v.proposal.proposed, v.proposal.verified },
      { "violation", true, false },
      "validate: a proposal, never verified, whatever the answer claims"
    )
    eq(
      { #v.proposal.findings, #v.proposal.dropped },
      { 1, 1 },
      "validate: the invented quote is dropped"
    )
    eq(
      validate(project, answer("violation", { invented })).proposal.status,
      "unclear",
      "validate: nothing that holds up is no answer"
    )
    local denied = api.answer(
      "rules/validate",
      { root = project, rules_answer = "{}" },
      by_text["Every module is small"].id
    )
    eq({ denied.proposal.status, denied.sent }, { "unclear", {} }, "validate: an item not sent")

    -- accept: into a copy, through the verdict store, and the checklist stays as it is
    scratch = (vim.fn.tempname():gsub("\\", "/")) .. "-checklist-accept"
    for name, kind in vim.fs.dir(project, { depth = 5 }) do
      if kind == "file" then
        vim.fn.mkdir(vim.fs.dirname(scratch .. "/" .. name), "p")
        vim.fn.writefile(vim.fn.readfile(project .. "/" .. name, "b"), scratch .. "/" .. name, "b")
      end
    end
    local md = scratch .. "/docs/CHECKLIST.md"
    local md_before = vim.fn.readfile(md, "b")
    local accepted = api.answer("rules/accept", {
      root = scratch,
      rules_proposal = v.proposal,
      rules_by = "Tester",
      rules_model = "stand-in-model",
    }, load_item.id)
    eq(accepted.available, true, "accept: written (" .. tostring(accepted.reason) .. ")")
    eq(accepted.file, ".rules-verdicts.json", "accept: into the verdict store")
    eq(
      accepted.verdict.from_proposal,
      { status = "violation", model = "stand-in-model" },
      "accept: with the model as its origin"
    )
    eq(vim.fn.readfile(md, "b"), md_before, "accept: the checklist file is not edited")

    local shown = api.answer("checklist/items", { root = scratch, git = moved })
    for _, item in ipairs(shown.items) do
      if item.id == load_item.id then
        eq(item.answer, {
          verdict = "violation",
          date = os.date("%Y-%m-%d"),
          by = "Tester",
          model = "stand-in-model",
        }, "items: the accepted answer names the model and the day")
        eq(
          { item.state, item.verified },
          { "stale", "2026-01-10" },
          "items: and the item is still stale, verified when a person did"
        )
      else
        eq(item.answer, nil, "items: no answer on another item")
      end
    end
    local judged = api.answer("rules/judged", { root = scratch })
    eq(
      { judged.verdicts[1].id, judged.verdicts[1].model },
      { load_item.id, "stand-in-model" },
      "judged: names the model"
    )

    -- a verdicts file that cannot be used is said, not taken for "no answers"
    vim.fn.writefile({ "{ not json" }, scratch .. "/.rules-verdicts.json")
    shown = api.answer("checklist/items", { root = scratch, git = moved })
    ok(
      tostring(shown.answers_unreadable):find("could not parse", 1, true) ~= nil,
      "items: an unusable verdicts file"
    )
    -- a `.rules.json` that cannot be used stops the plan: its deny list is not known
    vim.fn.writefile({ "{ not json" }, scratch .. "/.rules.json")
    eq(
      api.answer("rules/plan", { root = scratch }, load_item.id).available,
      false,
      "plan: no deny list, no plan"
    )
  end)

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
  if scratch then
    vim.fn.delete(scratch, "rf")
  end
  if not ok_all then
    error(err, 0)
  end
end
