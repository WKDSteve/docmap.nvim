-- TESTS/sheets/browse-traffic-digest.sheet.lua -- `:DocBrowse traffic` with the real github_stats.nvim installed but
-- not loaded, without ui.nvim, and its digest in a moved `digest_dir` that only root.json names (DIGEST.md, "How a
-- reader finds them"). Task github_stats.nvim/traffic-digest-e2e-check, the boxes "ui.nvim absent", "lazy-loaded
-- plugin", "overridden digest_dir" and "hostile digest" (the nvim side; the app's side is docmap-desktop's):
-- * the list shows the digest from the moved folder, with no `opts.traffic.digest_dir` and no setup() of the plugin
-- * reading it loads `github_stats.digest` only: not `github_stats` (the dashboard) and not ui.nvim
-- * a hostile digest (markup as a referrer, a referrer with a line break, paths out of the project and to Windows)
--   is shown as text, `<CR>` on such a page row opens nothing
-- * a digest with `schema: 99` and one of 3 MiB are refused with the reason, not shown as "run a fetch"
-- Without a checkout of github_stats.nvim the sheet is a reported skip, so it is not a feature sheet.
local FIND = [[dofile("TESTS/sheets/support/traffic.lua").find() ~= nil]]

return {
  id = "docmap.browse-traffic-digest",
  title = ":DocBrowse traffic reads github_stats.nvim's digest through root.json, lazily, and refuses hostile ones",
  task = "github_stats.nvim/traffic-digest-e2e-check",
  sizes = { { rows = 30, cols = 140 } },
  requires = {
    {
      lua = FIND,
      reason = "github_stats.nvim not found ($GITHUB_STATS_NVIM_DIR, .deps/, ../, $REPOS_DIR/)",
    },
  },
  steps = {
    {
      lua = [[_G.T = dofile("TESTS/sheets/support/traffic.lua")
      _G.T.use()
      dofile("TESTS/sheets/support/project.lua").make()
      _G.moved = vim.fs.normalize(vim.fn.tempname()) .. "-moved-digests"
      _G.T.write("example/app", _G.moved, _G.T.digest("example/app"))
      -- Open the Traffic list again (`:DocBrowse` closes a browser that is open, so the digest is read anew).
      _G.reopen = function()
        vim.cmd("DocBrowse traffic")
      end]],
      timeout = 30000,
      note = "the project, github_stats.nvim on the runtimepath only, its digest in a moved folder named by root.json",
    },
    {
      expect = [[package.loaded["github_stats"] == nil and package.loaded["github_stats.digest"] == nil]],
      note = "nothing of github_stats.nvim is loaded yet",
    },
    {
      lua = [[_G.no_ui = _G.T.no_ui("example/app")]],
      timeout = 30000,
      note = "a Neovim with lib.nvim, github_stats.nvim and docmap.nvim only reads the digest",
    },
    {
      expect = [[_G.no_ui.ui_found == false and _G.no_ui.ok and _G.no_ui.repo == "example/app"
        and not vim.tbl_contains(_G.no_ui.loaded, "github_stats")]],
      note = "without ui.nvim the digest is found, through github_stats.digest alone",
    },
    { keys = ":edit lua/app/init.lua<CR>", note = "a file of the project is open" },
    { input = ":DocMap<CR>", note = "the map is generated" },
    { wait = "vim.fn.filereadable(_G.root .. '/docs/map/module_map.json') == 1", timeout = 30000 },
    { keys = ":DocBrowse traffic<CR>" },
    {
      wait = "P.shows('sheet-referrer.example') and P.shows('README.md')",
      timeout = 10000,
      note = "the digest from the moved folder: root.json was followed, no option set",
    },
    {
      expect = [[package.loaded["github_stats.digest"] ~= nil and package.loaded["github_stats"] == nil
        and package.loaded["ui"] == nil]],
      note = "reading it loaded github_stats.digest only, not the dashboard and not ui.nvim",
    },
    { shot = "digest" },

    -- a hostile digest
    {
      lua = [[_G.T.write("example/app", _G.moved, _G.T.digest("example/app", {
        referrers = {
          { referrer = "<img src=x onerror=alert(1)>", count = 7, uniques = 1 },
          { referrer = "two\nlines", count = 1, uniques = 1 },
        },
        paths = {
          { path = "../../etc/passwd", count = 5, uniques = 1 },
          { path = "C:\\Windows\\System32\\drivers\\etc\\hosts", count = 4, uniques = 1 },
        },
      }))
      _G.errmsg = vim.v.errmsg
      _G.reopen()]],
      timeout = 10000,
    },
    {
      wait = "P.shows('<img src=x onerror=alert(1)>') and P.shows('../../etc/passwd') and P.shows('System32')",
      timeout = 10000,
      note = "markup and paths are shown as text",
    },
    {
      expect = "vim.v.errmsg == _G.errmsg",
      note = "the referrer with a line break did not break the list",
    },
    {
      lua = [[for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)
        for i = 1, #lines do
          if lines[i]:find("../../etc/passwd", 1, true) then
            vim.api.nvim_set_current_win(win)
            vim.api.nvim_win_set_cursor(win, { i, 0 })
            _G.list_buf = vim.api.nvim_win_get_buf(win)
          end
        end
      end
      _G.bufs = #vim.api.nvim_list_bufs()]],
      note = "the cursor on the page row ../../etc/passwd",
    },
    { keys = "<CR>" },
    {
      expect = [[vim.api.nvim_get_current_buf() == _G.list_buf and #vim.api.nvim_list_bufs() == _G.bufs
        and vim.fn.bufnr("passwd") == -1 and vim.fn.bufnr("hosts") == -1]],
      note = "<CR> on it opens nothing: no file outside the project",
    },

    -- refused digests
    {
      lua = [[local d = _G.T.digest("example/app", { schema = 99 })
      _G.T.write("example/app", _G.moved, d)
      _G.reopen()]],
      timeout = 10000,
    },
    {
      wait = "P.shows('refused') and P.shows('schema 99')",
      timeout = 10000,
      note = "schema 99 is refused, with the reason",
    },
    {
      lua = [[_G.T.write_raw("example/app", _G.moved, string.rep(" ", 3 * 1024 * 1024))
      _G.reopen()]],
      timeout = 10000,
    },
    {
      wait = "P.shows('refused') and P.shows('too large')",
      timeout = 10000,
      note = "a 3 MiB digest is refused, with the reason",
    },
    { expect = "not P.shows(':GithubStats fetch')", note = "not taken for a missing digest" },
  },
}
