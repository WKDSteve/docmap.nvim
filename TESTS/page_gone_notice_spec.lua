-- TESTS/page_gone_notice_spec.lua — a deep link to a node or function the map no longer has is said out loud.
--
-- `syncGone` (the Tree slice of the page script) is cut out and evaluated in `node` against a stand-in for the
-- notice element, the node and function tables and `t` (skipped without `node`). `applyState` must call it, and
-- the page must carry the element it writes to. The same walk in a real window is
-- TESTS/sheets/deep-link-gone.sheet.lua.

return function(H)
  local ok, eq = H.ok, H.eq
  local tree = require("docmap.core.render.html.js.03_tree_findings_tabs_hierarchy")
  local state = require("docmap.core.render.html.js.02_explorer_and_state")

  local fn = tree:match("\n  function syncGone%(s%){\n.-\n  }\n")
  ok(fn ~= nil, "gone: syncGone is where this spec cuts it out")
  ok(
    state:find("\n    syncGone(s);\n", 1, true) ~= nil,
    "gone: applyState calls it on every state, so the notice also goes away again"
  )
  if not fn or vim.fn.executable("node") == 0 then
    return
  end

  local program = table.concat({
    "var el = { hidden: true, textContent: '' };",
    "var document = { getElementById: function(id){ return id === 'gone' ? el : null; } };",
    "var byId = { 'lua/a': {} };",
    "var fnByKey = { 'lua/a#M.f': {} };",
    "function t(key, p){ return key + ':' + JSON.stringify(p); }",
    fn,
    "var out = [];",
    "function run(s){ syncGone(s); out.push([el.hidden, el.textContent]); }",
    "run({ tab: 'tree', id: 'lua/a', fn: 'lua/a#M.f' });", -- resolves
    "run({ tab: 'tree', id: 'lua/a' });", -- a module alone
    "run({ tab: 'tree', id: 'lua/gone' });", -- node gone
    "run({ tab: 'tree', id: 'lua/a', fn: 'lua/a#M.old' });", -- function gone
    "run({ tab: 'hierarchy', id: 'lua/gone' });", -- not the tree: no notice
    "run({ tab: 'tree' });", -- no id: no notice
    "console.log(JSON.stringify(out));",
  }, "\n")
  local tmp = vim.fn.tempname() .. ".js"
  H.write(tmp, vim.split(program, "\n", { plain = true }))
  local result = vim.system({ "node", tmp }, { text = true }):wait()
  pcall(os.remove, tmp)
  eq(result.code, 0, "gone: the function runs on its own — " .. vim.trim(result.stderr or ""))
  local out = vim.json.decode(result.stdout or "[]")
  eq(out[1][1], true, "gone: a link that resolves shows no notice")
  eq(out[2][1], true, "gone: a module alone shows no notice")
  eq(out[3][1], false, "gone: an unknown node shows the notice")
  ok(
    out[3][2]:find("page.tree.gone.node", 1, true) and out[3][2]:find("lua/gone", 1, true),
    "gone: ...naming the id"
  )
  eq(out[4][1], false, "gone: an unknown function shows the notice")
  ok(
    out[4][2]:find("page.tree.gone.fn", 1, true) and out[4][2]:find("M.old", 1, true),
    "gone: ...naming the function"
  )
  eq(out[5][1], true, "gone: off the tree tab there is no notice")
  eq(out[6][1], true, "gone: no id, no notice")

  local page = H.slurp("lua/docmap/core/render/html.lua")
  ok(page:find('id="gone"', 1, true) ~= nil, "gone: the page carries the notice element")
end
