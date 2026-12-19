-- TESTS/i18n_summary_spec.lua — a summary line that carries several counts is one catalog message per count,
-- joined with a fixed separator (`i18n.join`), so each count takes its own plural form in every locale.

return function(H)
  local eq = H.eq
  local i18n = require("docmap.core.i18n")
  local findings = require("docmap.core.findings")

  local function bindings(locale, k, c, a, f)
    return i18n.join({
      { "editor.bindings.summary.keymaps", k },
      { "editor.bindings.summary.commands", c },
      { "editor.bindings.summary.autocmds", a },
      { "editor.bindings.summary.files", f },
    }, locale)
  end

  eq(
    bindings("en", 1, 2, 1, 2),
    "1 keymap · 2 commands · 1 autocmd · in 2 files",
    "summary: each count takes its own English plural form"
  )
  eq(
    bindings("de", 1, 2, 1, 1),
    "1 Keymap · 2 Befehle · 1 Autocmd · in 1 Datei",
    "summary: and its own German form"
  )
  eq(i18n.PART_SEPARATOR, " · ", "summary: the separator is fixed")

  eq(
    i18n.join({
      { "editor.diff.summary.modules", 1 },
      { "editor.diff.summary.functions", 0 },
      { "editor.diff.summary.deps", 3 },
      { "editor.diff.summary.since", { ref = "HEAD" } },
    }, "en"),
    "1 module · 0 functions · 3 dependency changes · since HEAD",
    "summary: zero is plural, a part may carry its own parameters"
  )
  eq(
    i18n.join({
      { "editor.untested.summary.functions", 1 },
      { "editor.untested.summary.top", { ["function"] = "m.f", count = 1 } },
    }, "de"),
    "1 Funktion lief auf diesem Rechner, ohne dass eine Spec sie nennt · am häufigsten m.f (1 Aufruf)",
    "summary: a part with a parameter and a count"
  )

  eq(
    findings.format_not_applicable(
      { check = "missing-summary", count = 1, needs = "doc comments", languages = { "c" } },
      "en"
    ),
    "Not applicable: missing-summary on 1 node; no doc comments in c",
    "report: the not-applicable sentence has a singular"
  )
end
