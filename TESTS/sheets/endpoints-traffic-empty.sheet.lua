-- TESTS/sheets/endpoints-traffic-empty.sheet.lua -- Analysis -> Endpoints of a served page when nothing was recorded
-- (task docmap.nvim/endpoints-panel-abschnitt-verkehr-in-der-echten-seite-ansehe). Its app `traffic-host-empty`
-- (.testing.lua, TESTS/traffic_host.lua empty) serves the lookup-page fixture with an empty request history: a
-- sentence stands in place of the table, in English and in German.
local HOST = "${host}"
local BOX = "document.querySelector('.eptraffic')"

return {
  id = "docmap.endpoints-traffic-empty",
  title = "Analysis -> Endpoints of a served page says that nothing was recorded",
  task = "docmap.nvim/endpoints-panel-abschnitt-verkehr-in-der-echten-seite-ansehe",
  engine = "browser",
  app = "traffic-host-empty",
  sizes = { { cols = 1400, rows = 900 } },
  steps = {
    { scheme = "light" },
    { open = HOST .. "#tab=analysis&atool=endpoints&lang=en", note = "the served page, English" },
    {
      wait = BOX
        .. " !== null && "
        .. BOX
        .. ".textContent.includes('No recorded requests for this project')",
      timeout = 15000,
      note = "a sentence in place of the table",
    },
    { expect = BOX .. ".querySelector('table') === null", note = "no table" },
    { shot = "en" },
    { open = HOST .. "#tab=analysis&atool=endpoints&lang=de", note = "the served page, German" },
    {
      wait = BOX
        .. " !== null && "
        .. BOX
        .. ".textContent.includes('keine Anfragen aufgezeichnet')",
      timeout = 15000,
      note = "the sentence in German",
    },
    { shot = "de" },
  },
  judge = { "The sentence reads well in English and German" },
}
