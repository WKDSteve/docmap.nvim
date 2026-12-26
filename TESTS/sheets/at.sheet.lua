-- TESTS/sheets/at.sheet.lua -- `:DocMap at <node>[#<function>]`: the page at a key another program links to.
-- What is opened is read from the stand-in opener (see open.sheet.lua); a key that does not resolve opens nothing and
-- the message names the half that is wrong.
local STORE = "#tab=tree&id=lua%2Fapp%2Fcore%2Fstore.lua"
local LOAD = STORE .. "&fn=lua%2Fapp%2Fcore%2Fstore.lua%23M.load"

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
  id = "docmap.at",
  task = "docmap.nvim/abnahme-runde-docmap-nvim-im-echten-editor",
  title = ":DocMap at opens the page at a node or function key and names the half that is stale",
  fakes = { "xdg-open" },
  steps = {
    {
      lua = [[dofile("TESTS/sheets/support/project.lua").make()
        _G.page = vim.uri_from_fname(_G.root .. "/docs/map/index.html")
        P.pretend_linux()]],
      timeout = 30000,
    },
    { input = ":DocMap<CR>", note = "the map is generated" },
    { wait = "vim.fn.filereadable(_G.root .. '/docs/map/index.html') == 1", timeout = 30000 },

    { keys = ":DocMap at lua/app/core/store.lua#M.load<CR>", note = "a node and its function" },
    opened(1, LOAD, "the page at the function"),
    { keys = ":DocMap at app.core.store#M.load<CR>", note = "the module's name for the node" },
    opened(2, LOAD, "the same place"),
    { keys = ":DocMap at lua/app/core/store.lua<CR>", note = "the node alone" },
    opened(3, STORE, "the module, no function"),

    { keys = ":DocMap at lua/app/core/gone.lua#M.load<CR>", note = "a node that is not there" },
    {
      wait = "P.said('The map has no node for lua/app/core/gone.lua#M.load')",
      note = "the node is named as the wrong half",
    },
    { expect = "not P.said('no function')" },
    { keys = ":DocMap at lua/app/core/store.lua#M.gone<CR>", note = "a function it has not" },
    {
      wait = "P.said('The map has no function for lua/app/core/store.lua#M.gone')",
      note = "the function is named as the wrong half",
    },
    { keys = ":DocMap at<CR>", note = "no key at all" },
    { wait = "P.said(':DocMap at <node>[#<function>]')", note = "the usage" },
    { expect = "#P.opened() == 3", note = "none of the three opened anything" },
    { lua = "P.real_platform()" },
  },
}
