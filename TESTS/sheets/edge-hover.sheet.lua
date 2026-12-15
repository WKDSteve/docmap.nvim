-- TESTS/sheets/edge-hover.sheet.lua -- the card of a weighted edge, in a real window.
-- A browser sheet over the page TESTS/sheets_suite.lua renders from TESTS/fixtures/maps_page, whose `lua/app` calls
-- into `app.core` and `app.ui`. The module calls of the Hierarchy draw one weighted arrow per pair of modules, and the
-- number of calls is one hover away: the pointer on an arrow shows a card ("N calls a → b", and the calls back when
-- the pair calls both ways), leaving it hides the card. The hover target is a wide invisible stroke over the arrow
-- (`.hedge-hit`, pointer-events on its stroke); in 2026-08 the card never showed because no pointer reached it
-- (docmap.nvim@121ab06), so the sheet asks the page which element is under the middle of the arrow before it hovers.
local HIT = "#hsvg .hedge-hit"
local MIDDLE_IS_HIT = [[(() => {
  const hit = document.querySelector('#hsvg .hedge-hit');
  const len = hit.getTotalLength();
  const p = hit.getPointAtLength(len / 2);
  const m = hit.getScreenCTM();
  const x = m.a * p.x + m.c * p.y + m.e, y = m.b * p.x + m.d * p.y + m.f;
  return document.elementFromPoint(x, y) === hit;
})()]]

return {
  id = "edge-hover",
  title = "Hierarchy: the pointer on a weighted call arrow shows how many calls it stands for",
  task = "docmap-desktop/kanten-popup-des-aufrufgraphen-gibt-es-die-funktion-noch",
  engine = "browser",
  sizes = { { cols = 1300, rows = 900 } },
  steps = {
    { open = "TESTS/sheets/out/maps-page.html" },
    {
      expect = "(location.hash = '#tab=hierarchy&view=modulecalls&center=' + encodeURIComponent('lua/app'), true)",
      note = "the module calls of lua/app",
    },
    {
      wait = "document.querySelectorAll('" .. HIT .. "').length > 0",
      timeout = 10000,
      note = "the weighted arrows have their hover targets",
    },
    {
      expect = "!document.querySelector('.hedge-tip.on')",
      note = "no card before the pointer comes",
    },
    {
      expect = MIDDLE_IS_HIT,
      note = "the middle of an arrow reaches its hover target, nothing covers it",
    },
    { hover = HIT, note = "the pointer on the arrow" },
    {
      wait = "(t => t && t.classList.contains('on') && /^\\d+ calls? .+ → .+/.test(t.textContent))"
        .. "(document.querySelector('.hedge-tip'))",
      timeout = 5000,
      note = "the card names the number of calls and the pair",
    },
    { hover = 'button[data-tab="hierarchy"]', note = "the pointer leaves the arrow" },
    {
      wait = "!document.querySelector('.hedge-tip.on')",
      timeout = 5000,
      note = "the card goes",
    },
  },
}
