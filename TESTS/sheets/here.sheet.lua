-- TESTS/sheets/here.sheet.lua -- `:DocMap here`: from the cursor, or a selection, to the place on the generated page.
-- What is opened is read from the stand-in opener (see open.sheet.lua). The page's half of the link, the marked block
-- and the selected row in the tree, is here-opens-function.sheet.lua. Lines of lua/app/util/text.lua: `M.trim` 8 to
-- 10, `M.words` 16 to 18.
local TEXT = "#tab=tree&id=lua%2Fapp%2Futil%2Ftext.lua"
local TRIM = TEXT .. "&fn=lua%2Fapp%2Futil%2Ftext.lua%23M.trim"
local WORDS = TEXT .. "&fn=lua%2Fapp%2Futil%2Ftext.lua%23M.words"

---The opener was called `n` times, the last time with the page of the project at `fragment`.
---@param n integer
---@param fragment string
---@return table step
local function opened(n, fragment, note)
  return {
    wait = ("#P.opened() == %d and (P.opened()[%d] == _G.page .. %q or error(P.opened()[%d]))"):format(
      n,
      n,
      fragment,
      n
    ),
    timeout = 10000,
    note = note,
  }
end

return {
  id = "docmap.here",
  task = "docmap.nvim/abnahme-runde-docmap-nvim-im-echten-editor",
  title = ":DocMap here opens the page at the function under the cursor, a selection or the module",
  fakes = { "xdg-open" },
  prompts = "real",
  steps = {
    {
      lua = [[dofile("TESTS/sheets/support/project.lua").make()
        _G.page = vim.uri_from_fname(_G.root .. "/docs/map/index.html")
        P.pretend_linux()]],
      timeout = 30000,
    },
    { keys = ":edit lua/app/util/text.lua<CR>", note = "a file of the project is open" },

    -- without a map
    { keys = "9G", note = "inside M.trim" },
    { input = ":DocMap here<CR>", note = "there is no map yet" },
    {
      wait = "P.shows('No map generated yet. Generate it now')",
      timeout = 10000,
      note = "making it is offered",
    },
    { input = "<Esc>", note = "not now" },
    { wait = "not P.shows('No map generated yet')", note = "the question is gone" },
    {
      expect = "vim.fn.isdirectory(_G.root .. '/docs/map') == 0 and #P.opened() == 0",
      note = "nothing was written, nothing opened",
    },
    { input = ":DocMap here<CR>" },
    { wait = "P.shows('No map generated yet. Generate it now')", timeout = 10000 },
    { input = "y", note = "yes" },
    opened(1, TRIM, "the map is made and opened at M.trim, where the cursor is"),
    {
      expect = "vim.fn.filereadable(_G.root .. '/docs/map/index.html') == 1",
      note = "the page is there",
    },
    { expect = "vim.fn.line('.') == 9", note = "the cursor has not moved" },

    -- with the map: function, selection, between two functions
    { keys = "17G:DocMap here<CR>", note = "inside M.words" },
    opened(2, WORDS, "at M.words"),
    { keys = "8GVjj:DocMap here<CR>", note = "the three lines of M.trim are selected" },
    opened(3, TRIM, "at M.trim, not at the line the cursor ended on"),
    { keys = "11GV7j:DocMap here<CR>", note = "a selection from the gap over the whole M.words" },
    opened(4, WORDS, "at the function it covers"),
    { keys = "11G:DocMap here<CR>", note = "the blank line between the two functions" },
    opened(5, TEXT, "the module, no function"),

    -- through the running server
    { keys = ":DocMap serve<CR>", note = "the server starts" },
    { wait = "P.said('Map server listening at')", timeout = 10000 },
    {
      lua = "_G.page = require('docmap.editor.serve').info().url",
      note = "the next address is the server's",
    },
    { expect = "_G.page:match('^http://127%.0%.0%.1:%d+/$') ~= nil or error(_G.page)" },
    { keys = "9G:DocMap here<CR>", note = "inside M.trim again" },
    opened(6, TRIM, "the server's URL, at the function"),
    { keys = ":DocMap serve stop<CR>" },
    { wait = "P.said('Map server stopped')", note = "the server is closed" },
    { lua = "P.real_platform()" },
  },
  manual = { "once with the real opener: the browser shows the function's block" },
}
