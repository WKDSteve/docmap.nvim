-- TESTS/sheets/check-self.sheet.lua -- `:DocMap check` on this checkout (plugin roadmap testplan M17/M7c Z.399;
-- task ALL/blaetter-fuer-den-plugin-roadmap-testplan-7-bloecke): no `file-holds-many-modules`, every file here is one
-- module. `:DocMap check` prints counts and puts only errors and warnings into the quickfix list; the sheet keeps the
-- whole list of findings by recording what the command hands to `docmap.tally`. Nothing is written into the tree.
-- A sheet of its own, apart from check-lib: the two together took longer than one test may.
return {
  id = "docmap.check-self",
  title = ":DocMap check: no many-modules finding on this checkout",
  task = "ALL/blaetter-fuer-den-plugin-roadmap-testplan-7-bloecke",
  steps = {
    {
      lua = [[
        _G.notes = {}
        local notify = vim.notify
        vim.notify = function(msg, ...)
          _G.notes[#_G.notes + 1] = tostring(msg)
          return notify(msg, ...)
        end
        vim.o.cmdheight = 4
        local docmap = require("docmap")
        local tally = docmap.tally
        docmap.tally = function(findings)
          _G.findings = findings
          return tally(findings)
        end
        -- "<check> <node>" of every finding of the last check
        _G.found = function(check)
          local out = {}
          for _, f in ipairs(_G.findings or {}) do
            if not check or f.check == check then out[#out + 1] = f.check .. " " .. tostring(f.node) end
          end
          table.sort(out)
          return out
        end
        local root = vim.fs.normalize(vim.uv.fs_realpath(vim.fn.getcwd()) or vim.fn.getcwd())
        docmap.setup({ root = root, source = "lua/docmap", lua_root = "lua", title = "docmap" })
      ]],
      note = "docmap set up on this checkout; the findings of a check are recorded",
    },

    -- M7c
    { input = ":DocMap check<CR>" },
    { wait = "_G.findings ~= nil", timeout = 60000, note = "the checkout is scanned and checked" },
    {
      expect = "#_G.found() > 0 and #_G.found('file-holds-many-modules') == 0",
      note = "M7c: findings, and no file-holds-many-modules among them",
    },
  },
}
