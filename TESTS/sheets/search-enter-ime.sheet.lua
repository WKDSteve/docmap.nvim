-- TESTS/sheets/search-enter-ime.sheet.lua -- the Enter of the search box does not commit during an IME composition.
-- A browser sheet over the page TESTS/sheets_suite.lua renders from TESTS/fixtures/maps_page. In the Hierarchy tab
-- Enter commits the best match as a pushed history entry; the Enter that only confirms an IME composition
-- (`isComposing`, or keyCode 229 on engines that clear the flag first) must not.
local FIRE = "(opts => document.getElementById('q').dispatchEvent(new KeyboardEvent('keydown',"
  .. " Object.assign({ key: 'Enter', bubbles: true, cancelable: true }, opts))))"

return {
  id = "search-enter-ime",
  title = "Search box: Enter that confirms an IME composition does not commit the match",
  task = "docmap.nvim/karte-enter-ime-sicher",
  engine = "browser",
  steps = {
    { open = "TESTS/sheets/out/maps-page.html" },
    { click = 'button[data-tab="hierarchy"]', note = "the Hierarchy tab" },
    {
      expect = "(q => (q.value = 'store', q.dispatchEvent(new Event('input', { bubbles: true })), window.__h = history.length, true))"
        .. "(document.getElementById('q'))",
      note = "a query is typed; the history length is noted",
    },
    {
      expect = FIRE .. "({ isComposing: true }), history.length === window.__h",
      note = "Enter with isComposing adds no history entry",
    },
    {
      expect = FIRE .. "({ keyCode: 229 }), history.length === window.__h",
      note = "Enter with keyCode 229 adds none either",
    },
    {
      expect = FIRE .. "({}), history.length === window.__h + 1",
      note = "a plain Enter commits the match as a pushed entry",
    },
  },
}
