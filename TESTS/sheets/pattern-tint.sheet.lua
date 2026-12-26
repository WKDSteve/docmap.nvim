-- TESTS/sheets/pattern-tint.sheet.lua -- the design patterns as a tint of the Modules view, in a real window.
-- A browser sheet over the page TESTS/sheets_suite.lua renders from TESTS/fixtures/patterns_page, whose
-- `.docmap.json` says `"patterns": true`: the findings are those of lib.nvim's real detector. `own` builds each of the
-- six patterns by hand, `uses` takes each from lib.nvim (`both.lua` does one of each), `weak` holds two findings
-- below 0.6. How a box is read off made-up findings is TESTS/hierarchy_patterns_spec.lua, the contrast of the colours
-- too.

-- file, pattern, letter, colour in the light and in the dark theme
local ROWS = "["
  .. "['registry','registry','R','0, 70, 140','60, 120, 220'],"
  .. "['debounce','debounce','D','185, 135, 0','235, 190, 40'],"
  .. "['events','event_bus','E','0, 125, 90','30, 180, 130'],"
  .. "['retry','retry_backoff','B','175, 70, 140','225, 130, 190'],"
  .. "['machine','state_machine','S','150, 40, 10','245, 110, 70'],"
  .. "['memo','memoize','M','45, 135, 195','110, 200, 245']]"

-- `box(id)`, `txt(box)` (the letters on it), `fill(box)` and `frame(box)` for the expressions below, and
-- `each(rows, f)`: what is wrong is thrown, so a red step names the box.
local HELPERS = [=[(() => {
  window.box = id => document.querySelector('#hstage .hnode[data-key="lua/pat' + id + '"]');
  window.txt = b => { const v = b.querySelector('.htv'); return v ? v.textContent : ''; };
  window.fill = b => getComputedStyle(b).backgroundImage;
  window.frame = b => { const s = getComputedStyle(b); return s.outlineStyle + ' ' + s.outlineWidth + ' ' + s.outlineColor; };
  window.each = (rows, f) => rows.every(r => { const wrong = f(r); if(wrong) throw new Error(r[1] + ': ' + wrong); return true; });
  return true;
})()]=]

---The six patterns of `own` (filled) and of `uses` (framed) in one theme.
---@param theme integer the column of ROWS
---@return string
local function six(theme)
  return "each("
    .. ROWS
    .. ", r => { const o = box('/own/' + r[0] + '.lua'), u = box('/uses/' + r[0] + '.lua'), c = r["
    .. theme
    .. "];"
    .. " if(txt(o) !== r[2]) return 'own says ' + txt(o);"
    .. " if(!fill(o).startsWith('linear-gradient(rgba(' + c + ',')) return 'own is ' + fill(o);"
    .. " if(!frame(o).startsWith('none')) return 'own has the frame ' + frame(o);"
    .. " if(txt(u) !== '[' + r[2] + ']') return 'lib.nvim says ' + txt(u);"
    .. " if(fill(u) !== 'none') return 'lib.nvim is filled ' + fill(u);"
    .. " if(frame(u) !== 'solid 3px rgb(' + c + ')') return 'lib.nvim has the frame ' + frame(u); })"
end

return {
  id = "pattern-tint",
  task = "docmap.nvim/abnahme-runde-docmap-nvim-im-echten-editor",
  title = "Hierarchy: the design patterns of the files, own code filled, lib.nvim framed",
  engine = "browser",
  -- wide enough for all fifteen files side by side in the pictures
  sizes = { { cols = 2900, rows = 700 } },
  steps = {
    { open = "TESTS/sheets/out/patterns-page.html" },
    { expect = HELPERS },
    { click = 'button[data-tab="hierarchy"]', note = "the Hierarchy tab" },
    { wait = "box('/own') !== null", note = "the Modules view is drawn" },
    { focus = "#htint" },
    { press = "End", note = "the last choice of the tint switch" },
    {
      wait = "document.getElementById('htint').selectedOptions[0].textContent === 'design patterns'"
        .. " && /tint=patterns/.test(location.hash)",
      note = "design patterns, and the link carries it",
    },
    { press = "Escape", note = "the explanation card of the switch would cover the boxes" },
    { blur = true },
    { wait = "box('/own/registry.lua') !== null && box('/uses/registry.lua') !== null" },
    {
      expect = six(3),
      note = "six patterns: letter and colour, filled in own code, a frame for lib.nvim",
    },
    {
      expect = "(b => txt(b) === '[R] D' && fill(b).indexOf('185, 135, 0') !== -1"
        .. " && frame(b) === 'solid 3px rgb(0, 70, 140)')(box('/uses/both.lua'))",
      note = "a file with one of each: the fill of its debounce in the frame of its registry",
    },
    {
      expect = "each([['rows', 'state_machine', 'S?'], ['topics', 'event_bus', 'E?']], r => { const b = box('/weak/' + r[0] + '.lua');"
        .. " if(txt(b) !== r[2]) return txt(b);"
        .. " if(fill(b).indexOf('repeating-linear-gradient') !== 0) return fill(b);"
        .. " if(b.title.indexOf('below 0.6') === -1) return b.title; })",
      note = "below 0.6: a question mark and stripes",
    },
    {
      expect = "each([['/own', '↓6'], ['/uses', '↓8'], ['/weak', '↓2'], ['', '↓16']], r => {"
        .. " const b = box(r[0]); if(txt(b) !== r[1]) return r[0] + ' says ' + txt(b);"
        .. " if(fill(b) !== 'none' || !frame(b).startsWith('none')) return 'is coloured'; })",
      note = "a folder counts the findings below it and has no colour of its own",
    },
    {
      expect = "[...document.querySelectorAll('#hlegend .pk')].map(e => e.textContent).join(' ') === 'R D E B S M T'",
      note = "the legend names every letter, also T for strategy (no fixture file builds one)",
    },
    { shot = "patterns-light" },
    { scheme = "dark" },
    { expect = six(4), note = "the dark theme has its own six colours" },
    { shot = "patterns-dark" },

    {
      expect = "(window.__svg = null, URL.createObjectURL = function(b){ window.__svg = b; return 'blob:none'; }, true)",
      note = "catch the file the export button makes",
    },
    { click = "#hexport" },
    {
      wait = "window.__svg && window.__svg.text().then(t => {"
        .. " const texts = [...t.matchAll(/<text[^>]*>([^<]*)</g)].map(m => m[1]);"
        .. " return each("
        .. ROWS
        .. ", r => { const c = 'rgb(' + r[4].replace(/ /g, '') + ')';"
        .. " if(t.indexOf('fill=\"' + c + '\" fill-opacity=') === -1) return 'no fill ' + c;"
        .. " if(t.indexOf('fill=\"none\" stroke=\"' + c + '\" stroke-width=\"3\"') === -1) return 'no frame ' + c;"
        .. " if(!texts.includes(r[2]) || !texts.includes('[' + r[2] + ']')) return 'no letter'; })"
        .. " && each([['', '[R] D'], ['', 'S?'], ['', 'E?'], ['', '↓6'], ['', '↓8'], ['', '↓2'], ['', '↓16']],"
        .. " r => texts.includes(r[1]) ? '' : 'missing')"
        .. " && (t.match(/<pattern /g) || []).length === 2"
        .. " && texts.some(s => s.indexOf('B retry with backoff') !== -1); })",
      note = "the SVG has the colours of the screen, the letters, the counts, the stripes and the legend",
    },
    { scheme = "light" },

    -- `open` takes a file name, in which `#` is a character like any other: the link is set in the page and loaded anew
    {
      expect = "(history.replaceState(null, '', '#tab=hierarchy&view=modules&tint=patterns'),"
        .. " setTimeout(() => location.reload(), 0), true)",
    },
    { wait = "typeof window.box === 'undefined' && document.readyState === 'complete'" },
    { expect = HELPERS },
    { wait = "box('/own/registry.lua') !== null && txt(box('/own/registry.lua')) === 'R'" },
    { expect = six(3), note = "the link alone shows the same" },
    {
      expect = "txt(box('')) === '↓16' && document.getElementById('htint').value === 'patterns'",
    },
  },
  judge = {
    "the six colours can be told apart at a glance in the light and the dark theme (patterns-light, patterns-dark)",
    "a filled box and a framed box can be told apart at a glance, and the stripes from a plain fill",
    "the letters are readable on every fill",
  },
}
