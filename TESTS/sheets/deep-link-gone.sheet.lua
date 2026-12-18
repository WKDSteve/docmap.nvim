-- TESTS/sheets/deep-link-gone.sheet.lua -- a link to a node or function the map no longer has says so.
-- A browser sheet over the page TESTS/sheets_suite.lua renders from TESTS/fixtures/lookup_page: its module
-- `lua/look` holds `M.start`. Before, such a link showed the tree without a selection and without a word.
return {
  id = "deep-link-gone",
  title = "A deep link to an unknown node or function shows a notice instead of an empty tree",
  task = "docmap.nvim/stelle-knoten-funktion-oeffnen-und-unbekannte-id-melden",
  engine = "browser",
  steps = {
    { open = "TESTS/sheets/out/lookup-page.html" },
    { wait = "document.querySelector('#tree .row') !== null", note = "the page is up" },
    {
      expect = "(location.hash = '#tab=tree&id=lua%2Flook&fn=lua%2Flook%23M.start', true)",
      note = "a link that resolves",
    },
    {
      wait = "document.getElementById('gone').hidden === true",
      note = "no notice while the node and the function exist",
    },
    {
      expect = "(location.hash = '#tab=tree&id=lua%2Fgone', true)",
      note = "a link to a node the map does not have",
    },
    {
      wait = "!document.getElementById('gone').hidden && document.getElementById('gone').textContent.indexOf('lua/gone') >= 0",
      note = "the notice names the id",
    },
    { shot = "node-gone" },
    {
      expect = "(location.hash = '#tab=tree&id=lua%2Flook&fn=lua%2Flook%23M.vanished', true)",
      note = "a link to a function the node no longer declares",
    },
    {
      wait = "!document.getElementById('gone').hidden && document.getElementById('gone').textContent.indexOf('M.vanished') >= 0",
      note = "the notice names the function",
    },
    {
      expect = "(location.hash = '#tab=tree&id=lua%2Flook', true)",
      note = "back to a link that resolves",
    },
    {
      wait = "document.getElementById('gone').hidden === true",
      note = "the notice goes away again",
    },
  },
}
