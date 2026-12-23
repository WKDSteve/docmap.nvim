-- TESTS/sheets/hierarchy-keyboard.sheet.lua -- the diagrams of the Hierarchy without a pointer, in a real window.
-- No step clicks or hovers. The sheet walks into the diagram with Tab, checks in every diagram view
-- (the Routes view in routes-view.sheet.lua) that there is one tab stop and that the arrows reach every box from it, and drives what the pointer does: center
-- (Enter), hold (Space), the context menu (the menu key), and the calls behind an arrow.
local ACTIVE = "(document.activeElement.dataset.key || '')"

local function go(hash)
  return ("(location.hash = '#tab=hierarchy&%s', true)"):format(hash)
end

local function box(key)
  return ("document.querySelector('#hstage .hnode[data-key=\"%s\"]')"):format(key)
end

--- One tab stop, and every box is reached from it with the four arrows (the keys go through the page's own handler;
--- a box the arrows do not leave stays where it is). Leaves the focus on the tab stop.
local WALK = [=[(() => {
  const boxes = [...document.querySelectorAll('#hstage .hnode:not(.leaving)')];
  const stops = boxes.filter(b => b.tabIndex === 0);
  if(stops.length !== 1) throw new Error(stops.length + ' tab stops of ' + boxes.length);
  const seen = new Set([stops[0]]), queue = [stops[0]];
  while(queue.length){
    const from = queue.shift();
    for(const key of ['ArrowLeft', 'ArrowRight', 'ArrowUp', 'ArrowDown']){
      from.focus();
      from.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }));
      const to = document.activeElement;
      if(!seen.has(to)){ seen.add(to); queue.push(to); }
    }
  }
  stops[0].focus();
  const lost = boxes.filter(b => !seen.has(b)).map(b => b.dataset.key);
  if(lost.length) throw new Error('not reached with the arrows: ' + lost.join(', '));
  return boxes.length > 1;
})()]=]

local steps = {
  { open = "TESTS/sheets/out/maps-page.html" },
  { focus = 'button[data-tab="hierarchy"]' },
  { press = "Enter", note = "the Hierarchy tab" },
  { wait = box("lua/app/core") .. " !== null", note = "the Modules diagram is drawn" },
  {
    expect = "(g => g.getAttribute('role') === 'group' && /arrow keys/.test(g.getAttribute('aria-label')))"
      .. "(document.getElementById('hgraph'))"
      .. " && [...document.querySelectorAll('#hstage .hnode')].every(b => b.getAttribute('role') === 'button'"
      .. " && b.textContent.trim() !== '')",
    note = "a named group of named buttons",
  },
  { focus = "#hrootrange", note = "the control before the diagram" },
  { press = "Tab", note = "one Tab, maybe over the last button of the slider" },
  {
    expect = "(document.activeElement.classList.contains('hnode') || document.activeElement.id === 'hrootminus')",
  },
  { focus = "#hstage .hnode[tabindex='0']" },
  { press = "ArrowDown", note = "to the layer below" },
  {
    wait = ACTIVE
      .. ".split('/').length === 3 && document.activeElement.classList.contains('near')"
      .. " && document.getElementById('hgraph').classList.contains('focusing')",
    note = "a child of the root has the focus, its connections are lit",
  },
  { expect = "(window.__first = " .. ACTIVE .. ", true)" },
  { press = "ArrowRight" },
  {
    expect = ACTIVE .. " !== window.__first && " .. ACTIVE .. ".split('/').length === 3",
    note = "the next box of the same row",
  },
  { shot = "focus-light" },
  { scheme = "dark" },
  { wait = "new Promise(done => setTimeout(() => done(true), 450))" },
  { shot = "focus-dark" },
  { scheme = "light" },
  { press = "ArrowLeft" },
  { expect = ACTIVE .. " === window.__first" },
  { press = "ArrowUp" },
  { expect = ACTIVE .. " === 'lua/app'", note = "back to the root" },
  { press = "Tab", note = "Tab leaves the diagram, it does not walk the boxes" },
  {
    expect = "!document.activeElement.classList.contains('hnode')"
      .. " && !document.getElementById('hgraph').classList.contains('focusing')",
    note = "and nothing stays dimmed",
  },
  { press = "Shift+Tab" },
  { expect = ACTIVE .. " === 'lua/app'", note = "Shift+Tab comes back to the box it left" },

  { focus = "#hstage .hnode[data-key='lua/app/core']" },
  { press = "ArrowUp" },
  { press = "ArrowDown" },
  { focus = "#hstage .hnode[data-key='lua/app/core']" },
  { press = "Space", note = "Space holds the connections" },
  { wait = box("lua/app/core") .. ".classList.contains('pinned')" },
  { press = "ArrowUp", note = "the held box stays lit while the focus walks" },
  {
    expect = box("lua/app/core")
      .. ".classList.contains('pinned') && "
      .. ACTIVE
      .. " === 'lua/app'",
  },
  { press = "Escape" },
  { wait = "!document.querySelector('#hstage .hnode.pinned')", note = "Escape lets go" },

  { focus = "#hstage .hnode[data-key='lua/app/core']" },
  { press = "Shift+F10", note = "the menu key's other spelling" },
  {
    wait = "document.getElementById('ctx').classList.contains('open')"
      .. " && /core/.test(document.querySelector('#ctx .hdr').textContent)",
    note = "the context menu of the focused box",
  },
  { press = "ArrowDown" },
  {
    expect = "document.querySelector('#ctx .ci.hi') !== null && "
      .. ACTIVE
      .. " === 'lua/app/core'",
    note = "the arrows walk the menu now, not the boxes",
  },
  { shot = "menu" },
  { press = "Escape" },
  {
    expect = "!document.getElementById('ctx').classList.contains('open') && "
      .. ACTIVE
      .. " === 'lua/app/core'",
    note = "Escape closes it, the box still has the focus",
  },

  { press = "Enter", note = "Enter centers the box" },
  {
    wait = "/center=lua%2Fapp%2Fcore(&|$)/.test(location.hash) && "
      .. box("lua/app/core")
      .. ".classList.contains('center') && "
      .. ACTIVE
      .. " === 'lua/app/core'",
    note = "the diagram is about it, the focus stays on it",
  },
  {
    wait = "new Promise(done => setTimeout(() => done(true), 500))",
    note = "the boxes that left are gone",
  },
  { expect = WALK, note = "Modules, centered: one tab stop, every box reached" },
  { expect = go("view=modules&center=lua%2Fapp&hdir=lr") },
  { wait = box("lua/app/ui") .. " !== null" },
  { wait = "new Promise(done => setTimeout(() => done(true), 500))" },
  { expect = WALK, note = "Modules, sideways" },
}

-- A sheet is data: a numeric `for` is the loop it has.
local VIEWS = {
  { "deps", "view=deps&center=lua%2Fapp&dir=both&depth=0" },
  { "calls", "view=calls&center=lua%2Fapp&dir=both&depth=0" },
  { "rings", "view=rings&center=lua%2Fapp" },
  { "layers", "view=layers" },
  { "modulecalls", "view=modulecalls&center=lua%2Fapp&dir=both&depth=0" },
}
for i = 1, #VIEWS do
  local v = VIEWS[i]
  steps[#steps + 1] = { expect = go(v[2]) }
  steps[#steps + 1] = {
    wait = "new Promise(done => setTimeout(() => done(new RegExp('view="
      .. v[1]
      .. "').test(location.hash) && document.querySelectorAll('#hstage .hnode').length > 1), 500))",
    timeout = 5000,
    note = v[1] .. " is drawn",
  }
  steps[#steps + 1] =
    { expect = WALK, note = v[1] .. ": one tab stop, every box reached with the arrows" }
end

local READOUT = {
  { focus = "#hstage .hnode[data-key='lua/app']" },
  { press = "ArrowDown" },
  {
    wait = "(t => t && t.classList.contains('on') && /\\d+ calls? .+ → .+/.test(t.textContent)"
      .. " && document.activeElement.getAttribute('aria-describedby') === t.id)"
      .. "(document.querySelector('.hedge-tip'))",
    note = "the calls behind the arrows of the focused box, without a pointer, and announced with it",
  },
  { shot = "calls-readout" },
  { press = "Tab" },
  { wait = "!document.querySelector('.hedge-tip.on')", note = "it goes with the focus" },
  { press = "Shift+Tab" },
  { wait = "document.querySelector('.hedge-tip.on') !== null", note = "and comes back with it" },
  { expect = "(location.hash = '#tab=index', true)" },
  {
    wait = "document.getElementById('view-index').classList.contains('active')"
      .. " && !document.querySelector('.hedge-tip.on')",
    note = "another tab leaves no card behind",
  },
}
for i = 1, #READOUT do
  steps[#steps + 1] = READOUT[i]
end

local CLASSES = { "types", "inheritance" }
steps[#steps + 1] = { open = "TESTS/sheets/out/types-page.html" }
for i = 1, #CLASSES do
  steps[#steps + 1] = { expect = go("view=" .. CLASSES[i] .. "&center=lua%2Fshapes") }
  steps[#steps + 1] = {
    wait = "new Promise(done => setTimeout(() => done(document.querySelectorAll('#hstage .hnode').length > 2), 500))",
    timeout = 5000,
    note = CLASSES[i] .. " is drawn",
  }
  steps[#steps + 1] =
    { expect = WALK, note = CLASSES[i] .. ": one tab stop, every box reached with the arrows" }
end

return {
  id = "hierarchy-keyboard",
  title = "Hierarchy: the diagrams by keyboard alone",
  task = "docmap.nvim/hierarchy-boxes-keyboard-focus",
  engine = "browser",
  sizes = { { cols = 1300, rows = 900 } },
  steps = steps,
  judge = {
    "the focused box can be told from the lit ones in the light and the dark theme (focus-light, focus-dark)",
    "the card with the calls stands below its box, legible, and does not cover it (calls-readout)",
  },
}
