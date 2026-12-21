-- TESTS/i18n_browse_spec.lua — the browser's key descriptions and detail strings come from the catalog and are
-- read when shown, so they follow the active locale; the generated key documentation stays English.

return function(H)
  local eq, ok = H.eq, H.ok
  local i18n = require("docmap.core.i18n")
  local browse = require("docmap.editor.browse")

  for _, spec in ipairs(browse.keyspecs()) do
    ok(
      i18n.has(spec.desc_key),
      "browse: every key has a catalog description: " .. tostring(spec.id)
    )
    eq(
      spec.desc,
      i18n.t(spec.desc_key, nil, "en"),
      "browse: keyspecs() carries the English text: " .. spec.id
    )
  end

  eq(i18n.t("editor.browse.calls", { count = 1 }, "en"), "1 call", "browse: singular call count")
  eq(
    i18n.t("editor.browse.calls", { count = 3 }, "de"),
    "3 Aufrufe",
    "browse: German plural call count"
  )
  eq(
    i18n.t("editor.browse.detail.findings", { count = 2 }, "en"),
    "2 findings",
    "browse: finding count plural"
  )

  local join = require("docmap.core.telemetry_join")
  eq(join.session_note(nil), "", "session note: no entry, no note")
  eq(join.session_note(0), "  · not called in your sessions", "session note: never called")
  eq(
    join.session_note(1, 0),
    "  · 1 call, none in the last week (yours)",
    "session note: quiet, singular"
  )
  i18n.configure({ locale = "de" })
  eq(
    join.session_note(5, 2),
    "  · 5 Aufrufe, 2 diese Woche (deine)",
    "session note: follows the active locale"
  )
  i18n.configure({ locale = "en" })
  -- The detail pane: every line comes from the catalog and follows the active locale.
  local view = require("docmap.editor.browse.view")
  local ir = {
    order = { "a" },
    nodes = {
      a = {
        id = "a",
        name = "a",
        module = "demo.a",
        kind = "module",
        path = "lua/demo/a.lua",
        requires = { "b" },
        required_by = {},
        requires_external = {},
        stats = { modules = 1, namespaces = 2, lines = 10, functions = 1, symbols = 0, types = 3 },
        symbols = { { name = "f", kind = "function" } },
      },
    },
    edges = {},
  }
  local function detail(entry, st)
    return table.concat(view.detail(ir, st or { mode = "tree", id = "a" }, entry), "\n")
  end

  local en = detail(nil)
  ok(
    en:find("1 module · 2 namespaces · 0 lua · 0 md", 1, true),
    "detail: counts with plural per counter (en)"
  )
  ok(
    en:find("10 lines · 1 function · 0 symbols · 3 types", 1, true),
    "detail: singular and plural side by side"
  )
  ok(en:find("requires 1 · required by 0 · external 0", 1, true), "detail: dependency counts")
  ok(en:find("impact   0 modules would be affected", 1, true), "detail: impact plural")
  ok(en:find("Symbols (1)", 1, true), "detail: symbols header")

  i18n.configure({ locale = "de" })
  local de = detail(nil)
  ok(de:find("1 Modul · 2 Namensräume · 0 Lua · 0 Md", 1, true), "detail: German counts")
  ok(
    de:find("10 Zeilen · 1 Funktion · 0 Symbole · 3 Typen", 1, true),
    "detail: German plural per counter"
  )
  ok(
    de:find("benötigt 1 · benötigt von 0 · extern 0", 1, true),
    "detail: German dependency counts"
  )
  ok(de:find("Wirkung  0 Module wären betroffen", 1, true), "detail: German impact")
  ok(not de:find("would be affected", 1, true), "detail: no English left in the node pane")

  local tele = detail({
    kind = "telemetry",
    id = "a",
    fn = "f",
    telemetry_row = { calls = 0, has_static_caller = true },
  })
  ok(tele:find("Aufrufe: 0", 1, true), "detail: German telemetry calls")
  ok(tele:find("Statischer Aufrufer: ja", 1, true), "detail: German yes/no word")
  ok(tele:find("Kalter Pfad", 1, true), "detail: German multi-sentence text")
  ok(not tele:find("Cold path", 1, true), "detail: no English telemetry text")

  local commit =
    detail({ kind = "commit", commit = { sha = "abc", author = "x", date = "d", subject = "s" } })
  ok(commit:find("Autor   x", 1, true), "detail: German commit rows")
  i18n.configure({ locale = "en" })
  ok(
    detail({ kind = "commit", commit = { sha = "abc", author = "x", date = "d", subject = "s" } }):find(
      "author  x",
      1,
      true
    ),
    "detail: English commit rows"
  )

  -- The `:DocMap untested` quickfix row: counts go through the plural of the session note.
  local untested = require("docmap.bindings.usrcmds.untested")
  local row = { module = "demo.a", id = "a", fn = "f", calls = 1, calls_recent = 0 }
  eq(
    untested.row_text(row),
    "demo.a.f · 1 call, 0 this week (yours) · no spec names it",
    "untested row: English, singular call"
  )
  i18n.configure({ locale = "de" })
  row.internal, row.calls = true, 5
  eq(
    untested.row_text(row),
    "demo.a.f [intern] · 5 Aufrufe, 0 diese Woche (deine) · kein Spec nennt sie",
    "untested row: German, plural"
  )
  i18n.configure({ locale = "en" })

  -- The message rows of the list column: an empty state, a row with a parameter and a `%q` one.
  local function first_row(st)
    return view.entries(ir, st)[1].label
  end
  local empty = { mode = "tree", id = "nope" }
  local loading = { mode = "history", id = "a" }
  local analysing = { mode = "history", id = "a", sha = "0123456789abcdef" }
  eq(first_row(empty), "no such node: nope", "list row: English, with a parameter")
  eq(first_row(loading), "(loading commits…)", "list row: English empty state")
  eq(first_row(analysing), "(analysing 01234567…)", "list row: English, short sha")
  i18n.configure({ locale = "de" })
  eq(first_row(empty), "kein solcher Knoten: nope", "list row: German, with a parameter")
  eq(first_row(loading), "(Commits werden geladen…)", "list row: German empty state")
  eq(first_row(analysing), "(01234567 wird analysiert…)", "list row: German, short sha")
  i18n.configure({ locale = "en" })
end
