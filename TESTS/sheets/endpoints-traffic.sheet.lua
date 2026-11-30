-- TESTS/sheets/endpoints-traffic.sheet.lua -- Analysis -> Endpoints of a served page shows the recorded request
-- traffic (task docmap.nvim/endpoints-panel-abschnitt-verkehr-in-der-echten-seite-ansehe, docmap.nvim@cbd2c4a).
-- A browser sheet. Its app `traffic-host` (.testing.lua, TESTS/traffic_host.lua) serves the lookup-page fixture with
-- three recorded sends to two endpoints. The page from a file shows nothing of it (it cannot ask); the served page
-- shows the table with its eleven columns, a row per method and endpoint, in English and in German, light and dark.
-- The sentence without recorded sends is endpoints-traffic-empty.sheet.lua.
local HOST = "${host}"
local BOX = "document.querySelector('.eptraffic')"
local HEADS =
  "[...document.querySelectorAll('.eptraffic thead th')].map((th) => th.textContent.trim())"

return {
  id = "docmap.endpoints-traffic",
  title = "Analysis -> Endpoints of a served page shows the recorded request traffic",
  task = "docmap.nvim/endpoints-panel-abschnitt-verkehr-in-der-echten-seite-ansehe",
  engine = "browser",
  app = "traffic-host",
  sizes = { { cols = 1400, rows = 900 } },
  steps = {
    -- From a file: the panel is there, the traffic part is not.
    { scheme = "light" },
    { open = "TESTS/sheets/out/lookup-page.html" },
    { wait = "document.querySelector('#tree .row') !== null", note = "the page is up" },
    { expect = "(location.hash = '#tab=analysis&atool=endpoints', true)" },
    {
      wait = "document.body.textContent.includes('core/endpoints.lua')",
      note = "the Endpoints panel is drawn (its route table part)",
    },
    { shot = "file" },
    { expect = BOX .. " === null", note = "a page from a file says nothing about traffic" },

    -- Served, English.
    { open = HOST .. "#tab=analysis&atool=endpoints&lang=en", note = "the served page, English" },
    {
      wait = BOX .. " !== null && " .. BOX .. ".querySelector('table') !== null",
      timeout = 15000,
      note = "the table of the recorded traffic is there",
    },
    {
      expect = HEADS
        .. ".join('|') === 'Method|Endpoint|Sends|OK|Err|Failed|Median|Max|Last|Size|Shape'",
      note = "its eleven columns, in English",
    },
    {
      expect = "document.querySelectorAll('.eptraffic tbody tr').length === 2",
      note = "one row per method and endpoint (the query of a URL dropped)",
    },
    {
      expect = "(r => r[0] === 'GET' && r[1] === 'https://api.example.com/users' && r[2] === '2' && r[3] === '1'"
        .. " && r[4] === '1' && r[7] === '30 ms')"
        .. "([...document.querySelectorAll('.eptraffic tbody tr')[0].children].map((td) => td.textContent.trim()))",
      note = "GET: two sends, one OK, one error, the longest 30 ms",
    },
    {
      expect = "(r => r[0] === 'POST' && r[5] === '1')"
        .. "([...document.querySelectorAll('.eptraffic tbody tr')[1].children].map((td) => td.textContent.trim()))",
      note = "POST: a send without an answer counts as failed",
    },
    {
      expect = "!/https:\\/\\/api\\.example\\.com\\/users\\?/.test(" .. BOX .. ".textContent)",
      note = "no query of a URL on the page: metadata only",
    },
    { shot = "en-light" },
    { scheme = "dark" },
    { shot = "en-dark" },

    -- Served, German.
    { open = HOST .. "#tab=analysis&atool=endpoints&lang=de", note = "the served page, German" },
    { wait = "document.documentElement.lang === 'de'", timeout = 15000 },
    { wait = BOX .. " !== null && " .. BOX .. ".querySelector('table') !== null", timeout = 15000 },
    {
      expect = HEADS
        .. ".join('|') === 'Methode|Endpunkt|Sendungen|OK|Fehler|Gescheitert|Median|Max|Zuletzt|Größe|Form' && "
        .. BOX
        .. ".querySelector('h3').textContent.trim()"
        .. " === 'Aufgezeichneter Anfrageverkehr'",
      note = "the heading and the columns in German",
    },
    { shot = "de-dark" },
    { scheme = "light" },
    { shot = "de-light" },
  },
  judge = {
    "The table reads well in English and German, light and dark: the columns line up, nothing is cut off",
  },
}
