-- TESTS/i18n_editor_texts_spec.lua — the editor texts that are not messages come out of the catalog: progress
-- titles and results, quickfix titles and rows, the questions of `ask.yesno`, the titles of the browser's floats.
-- `i18n_messages_spec.lua` keeps English out of the call sites; this holds what the catalog says: the English
-- text is the one the code printed before it moved there (so a host reading it sees no change), the German one
-- exists and differs, a count takes its plural form, and the rows the core builds follow the locale.

return function(H)
  local ok, eq = H.ok, H.eq
  local i18n = require("docmap.core.i18n")
  i18n._reset()

  -- Key, parameters, and the text the code produced before the move.
  local GOLDEN = {
    { "editor.progress.planning", nil, "planning annotations…" },
    { "editor.progress.annotated", { count = 3 }, "3 files annotated" },
    { "editor.progress.annotated", { count = 1 }, "1 file annotated" },
    { "editor.progress.missing-module", { count = 2 }, "2 files missing ---@module" },
    { "editor.progress.history", nil, "reading history" },
    { "editor.progress.history-range", { range = "main..HEAD" }, "reading history (main..HEAD)" },
    { "editor.progress.history-read", nil, "history read" },
    { "editor.progress.git-timeout", nil, "git log timed out" },
    { "editor.progress.git-failed", nil, "git log failed" },
    { "editor.progress.commits", { count = 12 }, "12 commits examined" },
    { "editor.progress.scanning", nil, "scanning" },
    { "editor.progress.scanning-luals", nil, "scanning + lua-language-server" },
    { "editor.progress.scan-failed", nil, "scan failed" },
    { "editor.progress.wrote", { count = 4 }, "wrote 4 artifacts" },
    { "editor.progress.generating", nil, "generating maps" },
    { "editor.progress.generated", { done = "2", total = "3" }, "2/3 generated" },
    { "editor.pick.title", { title = "app" }, "app › module or function" },
    { "editor.qf.drift", nil, "Module map drift" },
    { "editor.qf.annotate-line", nil, "annotated" },
    { "editor.qf.churn", { range = "v1..v2" }, "docmap churn: v1..v2" },
    { "editor.qf.churn-all", nil, "docmap churn: all history" },
    { "editor.qf.impact", { ref = "HEAD~3" }, "docmap impact: HEAD~3 → working tree" },
    { "editor.qf.impact-untraced", nil, "changed, nothing to trace (not a scanned function)" },
    {
      "editor.qf.checklist",
      { stale = "1", unverified = "2", total = "9" },
      "docmap checklist: 1 stale, 2 unverified, 9 total",
    },
    {
      "editor.qf.checklist-stale",
      { text = "t", count = 2, ref = "a.lua", verified = "abc" },
      "STALE  t — 2 commits to a.lua since abc",
    },
    {
      "editor.qf.checklist-unverified",
      { text = "t", ref = "a.lua" },
      "UNVERIFIED  t — cites a.lua, never verified",
    },
    {
      "editor.qf.checklist-uncited",
      { text = "t" },
      "UNCITED  t — no @ref, so it can never be flagged",
    },
    {
      "editor.qf.checklist-ok",
      { text = "t", ref = "a.lua", verified = "abc" },
      "ok  t — a.lua unchanged since abc",
    },
    { "editor.qf.untested", { namespace = "x" }, "docmap untested: x" },
    { "editor.qf.why", { from = "a", to = "b" }, "docmap why: a → b" },
    { "editor.qf.why-call", { mark = " ~", from = "a#f", to = "b#g" }, "calls: ~  a#f → b#g" },
    { "editor.qf.browse", { mode = "calls", where = "m#f" }, "DocMap calls: m#f" },
    {
      "editor.qf.browse-impact",
      { where = "m#f", count = "5", direct = "2" },
      "DocMap impact: m#f (5, 2 direct)",
    },
    {
      "editor.ask.no-map",
      { command = "DocMap" },
      "No map generated yet. Generate it now (:DocMap) and open it?",
    },
    { "editor.ask.no-page", nil, "No generated page yet. Generate it now and open it?" },
    { "editor.ask.generate-open", nil, "generate and open" },
    { "editor.browse.float.save-trail", nil, "save trail as" },
    { "editor.browse.float.load-trail", nil, "load trail" },
    { "editor.browse.float.delete-trail", nil, "delete saved trail" },
    { "editor.browse.float.filter", nil, "filter this list" },
    { "editor.browse.stale", nil, "map is stale — run :DocMap" },
  }

  for _, case in ipairs(GOLDEN) do
    local key, params, want = case[1], case[2], case[3]
    eq(i18n.t(key, params, "en"), want, "en: " .. key)
    local de = i18n.t(key, params, "de")
    ok(not de:find("‹missing", 1, true), "de: " .. key .. " is in the German catalog")
    -- A few texts are the same in both languages (a command's own name); every other differs.
    local same =
      { ["editor.qf.churn"] = true, ["editor.qf.untested"] = true, ["editor.qf.why"] = true }
    same["editor.qf.browse"] = true
    if not same[key] then
      ok(de ~= want, "de: " .. key .. " is translated, not copied")
    end
  end

  -- A count takes its plural form: one and many say different things in English.
  eq(i18n.t("editor.progress.commits", { count = 1 }, "en"), "1 commit examined", "en: one commit")
  eq(i18n.t("editor.progress.wrote", { count = 1 }, "en"), "wrote 1 artifact", "en: one artifact")

  -- The rows of the core follow the active locale (the editor sets it from `v:lang`).
  local churn = require("docmap.core.churn")
  local result = {
    entries = {
      {
        node = "a",
        module = "app.a",
        source = "lua/app/a.lua",
        commits = 1,
        complexity = 4,
        score = 4,
        hottest = "f",
      },
    },
  }
  local function first_row()
    return churn.quickfix_items(result, "/repo")[1].text
  end
  i18n.configure({ locale = "en" })
  local en_row = first_row()
  ok(
    en_row:find("1 commit × complexity 4 = 4", 1, true),
    "churn row, en: a single commit says commit: " .. en_row
  )
  ok(en_row:find("hottest: f", 1, true), "churn row, en: the hottest function is named: " .. en_row)
  i18n.configure({ locale = "de" })
  local de_row = first_row()
  ok(de_row:find("Komplexität", 1, true), "churn row, de: the row is German: " .. de_row)
  ok(
    de_row:find("am heißesten: f", 1, true),
    "churn row, de: the hottest function is named in German: " .. de_row
  )

  -- No message carries a `%%`: the catalog is not a format string, so a doubled percent sign prints as two
  -- (the `0%%` of the empty tests directory did, and still did after the move to the catalog).
  for _, locale in ipairs({ "en", "de" }) do
    local messages = assert(i18n.catalog(locale)).messages
    for key, value in pairs(messages) do
      local texts = type(value) == "table" and value or { value }
      for _, text in pairs(texts) do
        ok(not text:find("%%", 1, true), locale .. ": " .. key .. " has no doubled percent sign")
      end
    end
  end
  ok(
    i18n.t("health.tests-dir.empty.advice", nil, "en"):find("reports 0% test coverage", 1, true),
    "the advice of the empty tests directory says 0%"
  )

  -- The refusals `write_artifacts` raises are the catalog's, and `cli` recognises them by it, in any locale.
  local docmap = require("docmap")
  local cli = require("docmap.core.cli")
  local function raised(locale)
    i18n.configure({ locale = locale })
    local made, err = pcall(docmap.write_artifacts, { order = {}, nodes = {} }, {}, {
      root = "/nowhere",
      out_dir = "../elsewhere",
    })
    return made, err
  end
  local made_en, err_en = raised("en")
  ok(not made_en, "a map directory that leaves the project is refused")
  eq(
    err_en,
    "docmap: opts.out_dir is not a safe relative path: ../elsewhere",
    "en: the refusal is worded as it always was"
  )
  local made_de, err_de = raised("de")
  ok(not made_de, "de: refused too")
  ok(
    err_de ~= err_en and err_de:find("../elsewhere", 1, true),
    "de: the refusal is German: " .. tostring(err_de)
  )
  for _, locale in ipairs({ "en", "de" }) do
    i18n.configure({ locale = locale })
    eq(
      cli._write_refusal(err_de),
      err_de,
      "a German refusal is recognised while " .. locale .. " is active"
    )
    eq(
      cli._write_refusal(err_en),
      err_en,
      "an English refusal is recognised while " .. locale .. " is active"
    )
    eq(
      cli._write_refusal("module.lua:3: " .. err_de),
      err_de,
      "a refusal re-raised with a position in front is cut to the refusal"
    )
  end
  ok(cli._write_refusal("something else went wrong") == nil, "an unrelated error is no refusal")
  ok(cli._write_refusal(nil) == nil, "a non-string error is no refusal")

  -- safe_fs.describe, scopes.summary, diff.render_surface: the sentences other modules hand to the report.
  local safe_fs = require("docmap.core.safe_fs")
  i18n.configure({ locale = "en" })
  eq(safe_fs.describe("leaves"), "it leads outside the project", "describe, en")
  eq(
    safe_fs.describe("unreadable", "EACCES"),
    "a link on the way cannot be read (EACCES)",
    "describe, en: a detail in brackets"
  )
  eq(
    safe_fs.describe("name", "a:b"),
    "a path component is not a plain name (a:b)",
    "describe, en: a name with its detail"
  )
  ok(safe_fs.describe("many"):find("no further link is followed", 1, true), "describe, en: many")
  eq(safe_fs.describe("odd"), "odd", "describe: a reason it does not know is handed back")
  i18n.configure({ locale = "de" })
  ok(safe_fs.describe("leaves"):find("Projekt", 1, true), "describe, de: German")
  ok(safe_fs.describe("loop"):find("Link", 1, true), "describe, de: loop")

  local scopes = require("docmap.core.scopes")
  local function fn(name, owner)
    return { name = name, owner = owner, owner_kind = owner and "class" or nil }
  end
  local ir = {
    order = { "a" },
    nodes = { a = { functions = { fn("A:one", "A"), fn("A:two", "A"), fn("free") } } },
  }
  i18n.configure({ locale = "en" })
  eq(scopes.summary(ir), "1 scope owning 2 of 3 functions", "scopes.summary, en: one scope")
  i18n.configure({ locale = "de" })
  ok(scopes.summary(ir):find("Geltungsbereich besitzt 2 von 3", 1, true), "scopes.summary, de")

  local diff = require("docmap.core.diff")
  local surface = {
    breaking = { { key = "a#f", kind = "removed", detail = "removed" } },
    additive = {},
    unclassified = {},
    guessed_visibility = 2,
  }
  local view = { nodes = { a = { module = "app.a" } } }
  i18n.configure({ locale = "en" })
  local lines = diff.render_surface(surface, view, view)
  eq(lines[1], "Breaking changes (1)", "render_surface, en: the section title")
  eq(
    lines[#lines - 1],
    "Visibility of 2 functions was guessed from the name (the older map has no @internal field).",
    "render_surface, en: the guessed line takes its plural"
  )
  i18n.configure({ locale = "de" })
  lines = diff.render_surface(surface, view, view)
  eq(lines[1], "Inkompatible Änderungen (1)", "render_surface, de: the section title")
  i18n._reset()
end
