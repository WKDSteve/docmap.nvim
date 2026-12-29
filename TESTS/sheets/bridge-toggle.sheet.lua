-- TESTS/sheets/bridge-toggle.sheet.lua -- the bridges of a Tauri app in Deps and Calls, and their switch.
-- A browser sheet over the page TESTS/sheets_suite.lua renders from TESTS/fixtures/tauri_page: `src/api.js` invokes
-- two commands from two functions, `src/main.js` one more from the top level of the file, and both commands live in
-- `src-tauri/src/commands.rs`. Deps draws one line per pair of files, Calls one per call; the switch takes them away,
-- the address remembers it, and a map without bridges does not show the switch at all.
local EDGE = "#hsvg .hedge-bridge"

---@param view string
---@param center string
---@param rest string
---@return string
local function go(view, center, rest)
  return ("(location.hash = '#tab=hierarchy&view=%s&dir=both&depth=3&center=' + encodeURIComponent('%s') + '%s', true)"):format(
    view,
    center,
    rest
  )
end

---@param n integer
---@return string
local function bridges(n)
  return ("document.querySelectorAll('%s').length === %d"):format(EDGE, n)
end

return {
  id = "bridge-toggle",
  title = "Hierarchy: Deps and Calls draw the invokes of a Tauri app, and a switch takes them away",
  task = "docmap.nvim/cross-language-bridge-edges",
  engine = "browser",
  sizes = { { cols = 1300, rows = 900 } },
  steps = {
    { open = "TESTS/sheets/out/tauri-page.html" },
    {
      expect = go("deps", "src-tauri/src/commands.rs", ""),
      note = "the dependencies of the file with the commands",
    },
    {
      wait = bridges(2),
      timeout = 10000,
      note = "one line per frontend file, although api.js calls two commands",
    },
    {
      expect = "[...document.querySelectorAll('"
        .. EDGE
        .. "')].some(p => "
        .. "/invokes 2 commands: load_note, save_note/.test(p.outerHTML + p.parentNode.textContent))",
      note = "the line of api.js names both commands",
    },
    {
      expect = "document.querySelector('.hbridge-btn').getAttribute('aria-pressed') === 'true'",
      note = "the switch is there and on",
    },
    {
      expect = "!!document.querySelector('.hlegend .sw.bridge')",
      note = "the legend explains the line",
    },
    { click = ".hbridge-btn", note = "bridges off" },
    { wait = bridges(0), timeout = 5000, note = "no bridge is drawn" },
    {
      expect = "document.querySelector('.hbridge-btn').getAttribute('aria-pressed') === 'false' "
        .. "&& /bridge=0/.test(location.hash) && !document.querySelector('.hlegend .sw.bridge')",
      note = "switch, address and legend agree",
    },
    { click = ".hbridge-btn", note = "bridges on again" },
    { wait = bridges(2), timeout = 5000, note = "they are back" },
    {
      expect = "!/bridge=/.test(location.hash)",
      note = "the address says nothing about the normal state",
    },
    {
      expect = go("calls", "src-tauri/src/commands.rs", ""),
      note = "the calls around the commands",
    },
    {
      wait = bridges(3),
      timeout = 5000,
      note = "one line per call: save, load and the top level of main.js",
    },
    {
      expect = "[...document.querySelectorAll('.hnode')].some(b => /main\\.js/.test(b.textContent) "
        .. "&& /top level of the file/.test(b.textContent))",
      note = "the call outside every function has a box of its own",
    },
    {
      expect = "(window.__svg = null, URL.createObjectURL = function(b){ window.__svg = b; return 'blob:none'; }, true)",
      note = "catch the file the export button makes",
    },
    { click = "#hexport" },
    {
      wait = "window.__svg && window.__svg.text().then(t => t.indexOf('<marker id=\"x-bridge\"') !== -1"
        .. ' && (t.match(/marker-end="url\\(#x-bridge\\)"/g) || []).length === 3)',
      timeout = 5000,
      note = "the SVG file carries the three bridges and their arrowhead",
    },
    { expect = go("calls", "src/main.js", ""), note = "from the side of the caller" },
    {
      wait = "[...document.querySelectorAll('.hnode')].some(b => /load_note/.test(b.textContent))",
      timeout = 5000,
      note = "the top-level call is part of the calls of its file",
    },
    {
      expect = go("calls", "src-tauri/src/commands.rs", "&bridge=0"),
      note = "an address with the bridges off",
    },
    { wait = bridges(0), timeout = 5000, note = "opens without them" },
    { expect = go("modules", "src", ""), note = "a view that has no bridges" },
    {
      wait = "document.getElementById('hbridge').style.display === 'none'",
      timeout = 5000,
      note = "has no switch for them",
    },
    {
      expect = "(location.hash = '#tab=tree&id=' + encodeURIComponent('src-tauri/src/commands.rs'), true)",
      note = "the detail pane of the commands",
    },
    {
      wait = "document.querySelectorAll('[data-calls][data-dir=\"in\"]').length >= 2",
      timeout = 5000,
      note = "offers the callers of both commands, which only the frontend calls",
    },
    { expect = "!!document.querySelector('[data-goto=\"deps\"]')", note = "and its dependencies" },
    { open = "TESTS/sheets/out/maps-page.html" },
    {
      expect = "(location.hash = '#tab=hierarchy&view=deps&center=' + encodeURIComponent('lua/app'), true)",
      note = "a map without a Tauri command",
    },
    {
      wait = "document.querySelectorAll('.hnode').length > 0",
      timeout = 10000,
      note = "its Deps view is drawn",
    },
    {
      expect = "document.getElementById('hbridge').style.display === 'none'",
      note = "no switch where there is nothing to switch",
    },
  },
}
