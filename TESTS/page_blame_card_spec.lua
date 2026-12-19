-- TESTS/page_blame_card_spec.lua — the "blame" kind of the lookup layer: the card for the commit that last touched a
-- line of a snippet, from what the host answers.
--
-- The kind (`lookupRegister("blame", …)` of the marks slice) is cut out and run in `node` against stand-ins for `t`,
-- `fetch` and the page's address (skipped without `node`): a page from a file says it needs a host; a host's
-- answer becomes the card; a host without the route (a published copy, a 404), a refusal and a failed request each say
-- so. The gestures (a click, the arrow keys and Enter) are TESTS/sheets/snippet-line-blame.sheet.lua.

return function(H)
  local ok, eq = H.ok, H.eq
  local marks = require("docmap.core.render.html.js.01_marks_and_dimming")
  local popups = require("docmap.core.render.html.js.10_search_menus_popups")

  local kind = marks:match('\n  lookupRegister%("blame", function%(key%){\n.-\n  }%);\n')
  ok(kind ~= nil, "blame: the kind is where this spec cuts it out")

  -- the wiring that the cut-out kind cannot show
  ok(popups:find("kwShow(", 1, true) ~= nil, "blame: a card is shown through kwShow")
  ok(
    popups:find('typeof card.later === "function"', 1, true) ~= nil,
    "blame: a card still being answered is replaced"
  )
  ok(
    popups:find("    snipPrepare(sigpop);\n", 1, true) ~= nil,
    "blame: the popup makes its snippets reachable"
  )
  ok(popups:find('lookup("blame"', 1, true) ~= nil, "blame: a line asks the kind")
  local _, guards = popups:gsub("if%(kwPinned%) return;", "")
  ok(
    guards >= 2,
    "blame: a card opened by a click is closed by neither the pointer leaving nor a scroll"
  )
  if not kind or vim.fn.executable("node") == 0 then
    return
  end

  local program = table.concat({
    "var LOOKUP = {}; function lookupRegister(k, f){ LOOKUP[k] = f; }",
    "function t(key, p){ return key + (p ? ':' + JSON.stringify(p) : ''); }",
    "var location = { protocol: 'http:' };",
    "function historyAvailable(){ return location.protocol === 'http:' || location.protocol === 'https:'; }",
    "var asked = [];",
    "var reply = null;",
    "function fetch(url){ asked.push(url); return reply(); }",
    kind,
    "var out = [];",
    "async function run(label, key){",
    "  var card = LOOKUP.blame(key);",
    "  var later = null;",
    "  if(card.later){ later = await new Promise(function(done){ card.later(done); }); }",
    "  out.push({ label: label, first: { word: card.word, unknown: card.unknown || null, summary: card.summary || null, has_later: !!card.later }, later: later });",
    "}",
    "(async function(){",
    "  location.protocol = 'file:';",
    "  await run('file', '7|lua/a/init.lua');",
    "  location.protocol = 'http:';",
    "  reply = function(){ return Promise.resolve({ ok: true, json: function(){ return Promise.resolve({ available: true, short: 'abcdef12', subject: 'fix: the thing', author: 'Ada', date: '2026-01-02' }); } }); };",
    "  await run('answer', '7|lua/a b/init.lua');",
    "  reply = function(){ return Promise.resolve({ ok: false, status: 404 }); };",
    "  await run('404', '7|lua/a/init.lua');",
    "  reply = function(){ return Promise.resolve({ ok: true, json: function(){ return Promise.resolve({ available: false, reason: 'the line is not committed yet' }); } }); };",
    "  await run('refused', '7|lua/a/init.lua');",
    "  reply = function(){ return Promise.reject(new Error('boom')); };",
    "  await run('network', '7|lua/a/init.lua');",
    "  console.log(JSON.stringify({ out: out, asked: asked }));",
    "})();",
  }, "\n")
  local tmp = vim.fn.tempname() .. ".js"
  H.write(tmp, vim.split(program, "\n", { plain = true }))
  local result = vim.system({ "node", tmp }, { text = true }):wait()
  pcall(os.remove, tmp)
  eq(result.code, 0, "blame: the kind runs on its own — " .. vim.trim(result.stderr or ""))
  local got = vim.json.decode(result.stdout or "{}")
  local by = {}
  for _, r in ipairs(got.out or {}) do
    by[r.label] = r
  end

  eq(by.file.first.word, "lua/a/init.lua:7", "blame: the card names the file and the line")
  ok(
    by.file.first.unknown:find("page.lookup.blame.needs-host", 1, true) ~= nil,
    "blame: a page from a file needs a host"
  )
  eq(by.file.first.has_later, false, "blame: and asks nothing")
  eq(#got.asked, 4, "blame: the file page asked nobody, each other case asked once")
  eq(
    got.asked[1],
    "/api/blame/7?select=lua%2Fa%20b%2Finit.lua",
    "blame: the request is the route, the path encoded"
  )

  eq(by.answer.first.has_later, true, "blame: a host's card is first a question")
  ok(
    by.answer.first.summary:find("page.lookup.blame.loading", 1, true) ~= nil,
    "blame: saying that it asks"
  )
  eq(by.answer.later.summary, "fix: the thing", "blame: the answer's subject")
  eq(by.answer.later.lines[1].text, "`abcdef12`", "blame: its short hash, as code")
  eq(by.answer.later.lines[2].text, "Ada · 2026-01-02", "blame: its author and day")
  ok(
    by["404"].later.unknown:find("needs-host", 1, true) ~= nil,
    "blame: a host without the route needs a host"
  )
  eq(by.refused.later.unknown, "the line is not committed yet", "blame: a refusal gives its reason")
  ok(
    by.network.later.unknown:find("page.lookup.blame.failed", 1, true)
      and by.network.later.unknown:find("boom", 1, true),
    "blame: a failed request says so"
  )
end
