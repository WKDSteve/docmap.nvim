-- TESTS/sheets/telemetry-reason-code.sheet.lua -- the Telemetry panel names why runtime-analysis cannot be read.
-- A browser sheet over the served page of the app `telemetry-host` (.testing.lua). The host here has
-- runtime-analysis, so the answers a host without it gives (`reason_code` and `reason` of `--api=telemetry`) are
-- put in place of the page's `fetch`, one capture name per case: the panel takes each as its own capture, so no
-- cached answer is reused. What a spec cannot see is the panel on screen: the code's own text, the host's reason
-- shown as text (a hostile one included), an unknown code that still says something, and the old wording for an
-- answer without a code.
local HOST = "${host}"

---The panel's text as an expression.
local PANEL = "document.getElementById('anbody').textContent"

---One case: the answer for the capture `name`, then the panel at that capture.
---@param name string capture name (a snapshot of that name is asked for)
---@param answer string JavaScript object literal the stubbed host answers with
---@return table[]
local function ask(name, answer)
  return {
    {
      expect = "(window.__answers[" .. '"' .. name .. '"' .. "] = " .. answer .. ", true)",
      note = "the host answers for " .. name,
    },
    {
      expect = "(location.hash = '#tab=analysis&atool=telemetry&tsnap=" .. name .. "', true)",
      note = "the panel is opened at " .. name,
    },
  }
end

local steps = {
  { open = HOST, note = "the served page" },
  { wait = "document.querySelector('#tree .row') !== null", note = "the page is up" },
  {
    expect = "(window.__answers = {}, window.__fetch = window.fetch, window.fetch = function(url, o){"
      .. " var m = /\\/api\\/telemetry\\?snapshot=(\\w+)/.exec(String(url));"
      .. " if(!m) return window.__fetch(url, o);"
      .. " return Promise.resolve({ json: function(){ return Promise.resolve(window.__answers[m[1]]); } }); }, true)",
    note = "the page asks the stand-in for a named capture",
  },
}

local function add(list)
  for i = 1, #list do
    steps[#steps + 1] = list[i]
  end
end

add(
  ask(
    "nf",
    "{ available: false, namespace: 'x', reason_code: 'runtime-analysis-not-found', reason: 'HOSTWORD' }"
  )
)
add({
  {
    wait = "/was not found/.test(" .. PANEL .. ")",
    note = "not found: the page's own text",
  },
  {
    expect = "!/HOSTWORD/.test("
      .. PANEL
      .. ") && !/No telemetry data for namespace/.test("
      .. PANEL
      .. ")",
    note = 'it is not the host\'s word, and not "no data"',
  },
})

add(
  ask(
    "lf",
    "{ available: false, namespace: 'x', reason_code: 'runtime-analysis-load-failed', reason: 'boom <b>x</b>' }"
  )
)
add({
  {
    wait = "/does not load/.test(" .. PANEL .. ")",
    note = "load failed: the page's own text",
  },
  {
    expect = "/boom <b>x<\\/b>/.test("
      .. PANEL
      .. ") && document.querySelector('#anbody b') === null",
    note = "the host's reason is shown as text, the tag in it is no element",
  },
})

add(
  ask(
    "un",
    "{ available: false, namespace: 'x', reason_code: 'something-new', reason: 'a word of the host' }"
  )
)
add({
  {
    wait = "/a word of the host/.test(" .. PANEL .. ")",
    note = 'an unknown code: the host\'s reason, not "no data"',
  },
  {
    expect = "!/No telemetry data for namespace/.test(" .. PANEL .. ")",
    note = 'no "no data" there',
  },
})

add(ask("nc", "{ available: false, namespace: 'x' }"))
add({
  {
    wait = "/No telemetry data for namespace/.test(" .. PANEL .. ")",
    note = 'no code, no reason: the old "no data" stays',
  },
})

return {
  id = "telemetry-reason-code",
  title = "Telemetry panel: the reason code says why there is no data",
  task = "docmap.nvim/seite-telemetrie-panel-zeigt-den-reason-code-statt-no-data",
  engine = "browser",
  app = "telemetry-host",
  steps = steps,
}
