-- TESTS/sheets/german-commands.sheet.lua -- `setup({ locale = "de" })`: the offer to make the map, `:DocMap annotate`,
-- `churn` and `impact` speak German, in the message and in the quickfix list. The numbers are those of the project of
-- support/project.lua. Which texts exist in both languages is TESTS/i18n_catalog_spec.lua.

---A line of the quickfix window on the screen contains `text`, and its title is `title`.
---@param title string
---@param text string
---@return string
local function qf(title, text)
  return ("(vim.fn.getqflist({ title = 0 }).title == %q or error(vim.fn.getqflist({ title = 0 }).title))"):format(
    title
  ) .. (" and vim.fn.getqflist({ winid = 0 }).winid ~= 0 and P.shows(%q)"):format(text)
end

return {
  id = "docmap.german-commands",
  task = "docmap.nvim/abnahme-runde-docmap-nvim-im-echten-editor",
  title = "In German: the offer to make the map, annotate, churn and impact with their quickfix lists",
  fakes = { "xdg-open" },
  prompts = "real",
  sizes = { { rows = 30, cols = 140 } },
  steps = {
    {
      lua = [[dofile("TESTS/sheets/support/project.lua").make({ locale = "de" })
        P.pretend_linux()
        P.write(_G.root .. "/lua/app/util/plain.lua", "local M = {}\n\nfunction M.one() end\n\nreturn M\n")]],
      timeout = 30000,
      note = "a German setup, and one file without a header",
    },
    { keys = ":edit lua/app/init.lua<CR>", note = "a file of the project is open" },

    { input = ":DocMap open<CR>", note = "there is no map yet" },
    {
      wait = "P.shows('Noch keine Karte erzeugt. Jetzt erzeugen (:DocMap) und öffnen?')",
      timeout = 10000,
      note = "the question is German",
    },
    { expect = "P.shows('erzeugen und öffnen')", note = "so is what yes does" },
    { input = "y" },
    { wait = "#P.opened() == 1", timeout = 30000, note = "made and opened" },
    { lua = "P.real_platform(); P.commit_map()", timeout = 30000 },

    { keys = ":DocMap annotate<CR>", note = "what annotate would write" },
    {
      wait = "P.said('1 Datei ohne ---@module — nur Vorschau. :DocMap annotate --write wendet es an')",
      timeout = 10000,
      note = "the message says it is a preview and how to go on",
    },
    {
      expect = "P.shows(\"---@module 'app.util.plain'\")",
      note = "the preview is on the screen",
    },
    { keys = ":DocMap annotate --nope<CR>" },
    { wait = "P.said('Unbekanntes Flag: --nope')", note = "a wrong flag is refused in German" },
    { keys = ":DocMap annotate --write<CR>", note = "now for real" },
    {
      wait = "P.said('1 Datei annotiert (an Ort und Stelle geschrieben).')",
      timeout = 10000,
      note = "the outcome",
    },
    {
      expect = qf("docmap annotate", "plain.lua|1| annotiert"),
      note = "the file is in the quickfix list",
    },
    { keys = ":cclose<CR>" },

    { keys = ":DocMap churn<CR>", note = "the history is read" },
    {
      wait = "P.said('2 Commits') and P.said('am heißesten app.')",
      timeout = 15000,
      note = "the summary",
    },
    {
      expect = qf("docmap churn: gesamter Verlauf", "Commits × Komplexität"),
      note = "the title and the rows of the list",
    },
    { keys = ":cclose<CR>" },

    {
      lua = [[P.edit(_G.root .. "/lua/app/util/text.lua",
        'return vim.split(s, " ")', 'return vim.split(s, " ", { trimempty = true })')
        P.edit(_G.root .. "/lua/app/util/text.lua", '"%s+$", ""', '"%s*$", ""')]],
      note = "two function bodies are changed, not committed",
    },
    { keys = ":DocMap impact<CR>", note = "the change is weighed" },
    { wait = "P.said('2 Funktionen berührt')", timeout = 15000, note = "the summary" },
    { expect = "P.said('Aufrufer-Module')" },
    {
      expect = qf("docmap impact: HEAD → Arbeitsbaum", "geändert: ")
        .. " and P.shows('ruft es auf')",
      note = "the title, the changed functions and their callers",
    },
  },
}
