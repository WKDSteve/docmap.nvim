-- TESTS/sheets/history-tab-served.sheet.lua -- the History tab of the page, served by the real `:DocMap serve` over a
-- real git repository.
-- A browser sheet. Its app `serve-host` (.testing.lua, TESTS/serve_host.lua) makes a temporary repository from the
-- maps-page fixture with two commits and serves it on a free port while this sheet runs; nothing is stood in for,
-- `/api/commits` answers from a real `git log`. (The shape-diff sheets use `shape-host`, which stands git in with
-- two invented commits; the rpc sheet `docmap.serve` checks the answer of the API without a page.)
-- the URL of the host this sheet's app (`serve-host`, .testing.lua) started; it ends in "/"
local HOST = "${host}"

---The subjects of the History tab's rows, newest first, joined.
local SUBJECTS =
  "[...document.querySelectorAll('#hist-list .crow .csub')].map(e => e.textContent).join('|')"

return {
  id = "history-tab-served",
  title = "History tab: a served page lists the commits of a real repository",
  task = "docmap.nvim/browser-sheet-history-tab-ueber-docmap-serve-mit-echtem-git",
  engine = "browser",
  app = "serve-host",
  steps = {
    { open = HOST .. "#tab=history" },
    {
      wait = "document.querySelectorAll('#hist-list .crow').length === 2",
      note = "both commits of the repository are listed",
    },
    {
      expect = SUBJECTS .. " === 'second: the generated map|first: the sources of the fixture'",
      note = "newest first, with the subjects git has",
    },
    {
      expect = "document.querySelector('#hist-list .crow .cmeta').textContent.indexOf('Ada') >= 0",
      note = "the author of a commit is shown",
    },
    { shot = "history-listed" },
  },
}
