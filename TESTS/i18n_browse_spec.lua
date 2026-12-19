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
end
