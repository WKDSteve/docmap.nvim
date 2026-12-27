-- TESTS/sheets/german-browse.sheet.lua -- `:DocBrowse` with `setup({ locale = "de" })`: the hint on an old map, the
-- titles of the floats it opens and its messages. Saved trails go to the state folder of the child's sandbox.

---A float with this title is open.
---@param title string
---@return string
local function titled(title)
  return ("_G.titles():find(%q, 1, true) ~= nil"):format(title)
end

return {
  id = "docmap.german-browse",
  task = "docmap.nvim/abnahme-runde-docmap-nvim-im-echten-editor",
  title = "In German: :DocBrowse says the map is old, and its floats are titled in German",
  prompts = "real",
  sizes = { { rows = 30, cols = 140 } },
  steps = {
    {
      lua = [[dofile("TESTS/sheets/support/project.lua").make({ locale = "de" })
        _G.titles = function()
          local out = {}
          for _, win in ipairs(vim.api.nvim_list_wins()) do
            local title = vim.api.nvim_win_get_config(win).title
            for _, part in ipairs(type(title) == "table" and title or { { title or "" } }) do
              out[#out + 1] = part[1]
            end
          end
          return table.concat(out, "|")
        end]],
      timeout = 30000,
      note = "a German setup",
    },
    { input = ":DocMap<CR>", note = "the map is generated" },
    { wait = "vim.fn.filereadable(_G.root .. '/docs/map/module_map.json') == 1", timeout = 30000 },

    { keys = ":DocBrowse<CR>", note = "right after it" },
    { wait = "P.shows('app.core')", timeout = 10000 },
    { expect = "not P.shows('veraltet')", note = "the map is not old" },
    { keys = "q" },
    {
      lua = [[local later = os.time() + 60
        assert(vim.uv.fs_utime(_G.root .. "/lua/app/ui/window.lua", later, later))]],
      note = "a source is newer than the map",
    },
    { keys = ":DocBrowse<CR>" },
    {
      wait = "P.shows('⚠ Karte ist veraltet — :DocMap ausführen')",
      timeout = 10000,
      note = "the status line says so and what to do",
    },

    { input = "f", note = "narrow the list" },
    { wait = titled(" diese Liste filtern "), note = "the title of the filter" },
    { input = "core<CR>" },
    { wait = "P.shows('app.core') and not P.shows('app.util')", note = "it narrows" },
    { input = "p", note = "pin app.core" },
    { wait = "P.said('angeheftet — 1 angeheftet')" },
    { keys = "m6", note = "the pins" },
    { input = "S", note = "save them" },
    { wait = titled(" Spur speichern als "), note = "the title of the name" },
    { input = "kern<CR>" },
    { wait = "P.said('\"kern\" gespeichert — 1 Pins')" },
    { input = "L", note = "load one" },
    { wait = titled(" Spur laden "), note = "the title of the choice" },
    { input = "<CR>" },
    { wait = "P.said('\"kern\" — jeder Pin war bereits in der Spur')" },
    { input = "X", note = "forget one" },
    { wait = titled(" gespeicherte Spur löschen ") },
    { input = "<CR>" },
    { wait = "P.said('gespeicherte Spur \"kern\" gelöscht')" },
    { input = "?", note = "the keys" },
    { wait = titled(" Tasten in DocBrowse — trail "), note = "with a German title" },
    {
      expect = "P.shows('aktuelle Liste in die Quickfix-Liste (schließt)') and P.shows('(nicht in diesem Modus)')",
      note = "what a key does, and which ones this list ignores",
    },
    { input = "q" },
    { keys = "q", note = "the browser closes" },
  },
}
