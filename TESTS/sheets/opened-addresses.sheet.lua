-- TESTS/sheets/opened-addresses.sheet.lua -- the exact address each way to the page hands to the system's opener:
-- `:DocMap open` without and with a server, and `gO` in `:DocBrowse` at the module under the cursor.
-- The opener is a stand-in (see open.sheet.lua); nothing opens.

---@param n integer
---@param address string a Lua expression in the child
---@return table step
local function opened(n, address, note)
  return {
    wait = ("#P.opened() == %d and (vim.fs.normalize(P.opened()[%d]) == vim.fs.normalize(%s) or error(P.opened()[%d]))"):format(
      n,
      n,
      address,
      n
    ),
    timeout = 10000,
    note = note,
  }
end

return {
  id = "docmap.opened-addresses",
  task = "docmap.nvim/abnahme-runde-docmap-nvim-im-echten-editor",
  title = "The address :DocMap open and gO hand to the browser: the file, the server, the place in the fragment",
  fakes = { "xdg-open" },
  steps = {
    {
      lua = [[dofile("TESTS/sheets/support/project.lua").make()
        _G.file = _G.root .. "/docs/map/index.html"
        P.pretend_linux()]],
      timeout = 30000,
    },
    { input = ":DocMap<CR>", note = "the map is generated" },
    { wait = "vim.fn.filereadable(_G.file) == 1", timeout = 30000 },
    { keys = ":DocMap open<CR>", note = "no server runs" },
    opened(1, "_G.file", "docs/map/index.html of the project"),

    { keys = ":DocBrowse<CR>", note = "the browser opens on the root" },
    { wait = "P.shows('app.core')", timeout = 10000 },
    { keys = "gg", note = "the first row" },
    { wait = "vim.api.nvim_get_current_line():find('core', 1, true) ~= nil", note = "app.core" },
    { keys = "gO", note = "the page at the row, not at the root the list is centered on" },
    opened(
      2,
      "vim.uri_from_fname(_G.file) .. '#tab=hierarchy&center=lua%2fapp%2fcore&view=modules&dir=out&depth=2'",
      "the module under the cursor and the view are in the fragment"
    ),
    { keys = "<CR>", note = "into the module" },
    { wait = "P.shows('app.core.store')", note = "its own list" },
    { keys = "gO" },
    opened(
      3,
      "vim.uri_from_fname(_G.file) .. '#tab=hierarchy&center=lua%2fapp%2fcore%2fstore.lua&view=modules&dir=out&depth=2'",
      "the page at app.core.store, the row"
    ),
    { keys = "m3+", note = "no depth in this mode" },
    { keys = "m2h+gO", note = "the requires, incoming, one level deeper" },
    opened(
      4,
      "vim.uri_from_fname(_G.file) .. '#tab=hierarchy&center=lua%2fapp&view=deps&dir=in&depth=3'",
      "the module that requires it; view, direction and depth go along"
    ),
    { keys = "q", note = "the browser closes" },

    { keys = ":DocMap serve<CR>", note = "the server starts" },
    { wait = "P.said('Map server listening at')", timeout = 10000 },
    { lua = "_G.url = require('docmap.editor.serve').info().url" },
    {
      expect = "_G.url:match('^http://127%.0%.0%.1:%d+/$') ~= nil or error(_G.url)",
      note = "on this machine only",
    },
    { keys = ":DocMap open<CR>", note = "the page while the server runs" },
    opened(5, "_G.url", "the server's address, not the file"),
    { keys = ":DocBrowse<CR>", note = "the browser again" },
    { wait = "P.shows('app.core')", timeout = 10000 },
    { keys = "gg" },
    { wait = "vim.api.nvim_get_current_line():find('core', 1, true) ~= nil", note = "app.core" },
    { keys = "gO", note = "gO goes to the server as well" },
    opened(
      6,
      "_G.url .. '#tab=hierarchy&center=lua%2fapp%2fcore&view=modules&dir=out&depth=2'",
      "the server's address with the place"
    ),
    { keys = "q", note = "the browser closes" },
    { keys = ":DocMap serve stop<CR>" },
    { wait = "P.said('Map server stopped')", note = "the server is closed" },
    { keys = ":DocMap open<CR>", note = "and once more without it" },
    opened(7, "_G.file", "the file again"),
    { lua = "P.real_platform()" },
  },
}
