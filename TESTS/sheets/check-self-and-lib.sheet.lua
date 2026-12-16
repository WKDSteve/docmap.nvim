-- TESTS/sheets/check-self-and-lib.sheet.lua -- `:DocMap check` on real trees (plugin roadmap testplan M17/M7c Z.399 and
-- M17/M10 Z.406/410; task ALL/blaetter-fuer-den-plugin-roadmap-testplan-7-bloecke):
-- * on this checkout, no `file-holds-many-modules`: every file here is one module
-- * on a subtree (`lua/lib/nvim/fs`) of the lib.nvim checkout beside this one, a module no other module requires is an `unreferenced-module`; once
--   the session has loaded it and runtime-analysis took a snapshot of that subtree's modules, that finding is gone, and
--   no finding is new
-- `:DocMap check` prints counts and puts only errors and warnings into the quickfix list; the sheet keeps the whole
-- list of findings by recording what the command hands to `docmap.tally`. Nothing is written into either tree.
local LIB = "(function() for _, d in ipairs(vim.api.nvim_list_runtime_paths()) do d = vim.fs.normalize(d)"
  .. " if vim.fs.basename(d) == 'lib.nvim' and vim.uv.fs_stat(d .. '/lua/lib/nvim') then return d end end end)()"

return {
  id = "docmap.check-self-and-lib",
  title = ":DocMap check: no many-modules finding on this checkout, a loaded lib module is no longer unreferenced",
  task = "ALL/blaetter-fuer-den-plugin-roadmap-testplan-7-bloecke",
  requires = {
    { lua = LIB .. " ~= nil", reason = "no lib.nvim checkout on the runtimepath" },
    {
      lua = "pcall(require, 'runtime-analysis.loaded')",
      reason = "runtime-analysis.nvim is not on the runtimepath",
    },
  },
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
        _G.self_root = vim.fs.normalize(vim.uv.fs_realpath(vim.fn.getcwd()) or vim.fn.getcwd())
        docmap.setup({ root = _G.self_root, source = "lua/docmap", lua_root = "lua", title = "docmap" })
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

    -- M10
    {
      lua = "_G.lib = "
        .. LIB
        .. [[
        -- a subtree of lib.nvim, not all 757 files: the check takes 4 s instead of 12 s. docmap names the snapshot
        -- it reads by the dotted form of this source, so the snapshot below is taken under that same prefix.
        _G.lib_source = "lua/lib/nvim/fs"
        _G.lib_prefix = "lib.nvim.fs"
        _G.findings = nil
        vim.cmd.cd(vim.fn.fnameescape(_G.lib))
        require("docmap").setup({ root = _G.lib, source = _G.lib_source, lua_root = "lua", title = "lib.nvim" })
        _G.lib_status = vim.system({ "git", "status", "--porcelain" }, { cwd = _G.lib, text = true }):wait().stdout]],
      timeout = 30000,
      note = "docmap set up on the lib.nvim checkout",
    },
    { input = ":DocMap check<CR>" },
    {
      wait = "_G.findings ~= nil",
      timeout = 120000,
      note = "lib.nvim is checked, no snapshot yet",
    },
    {
      lua = [[
        _G.before = _G.found()
        _G.before_set = {}
        for _, f in ipairs(_G.before) do _G.before_set[f] = true end
        -- an unreferenced module this session has not loaded yet and that loads without an error (one that needs a
        -- tool or a plugin missing here is skipped: the point is the evidence, not that module)
        _G.target = nil
        for _, f in ipairs(_G.findings) do
          local m = f.check == "unreferenced-module" and f.params and f.params.module
          if m and not package.loaded[m] and not _G.target and pcall(require, m) then
            _G.target = { module = m, line = f.check .. " " .. tostring(f.node) }
          end
        end
      ]],
    },
    {
      expect = "_G.target ~= nil",
      note = "M10: without evidence, lib.nvim has an unreferenced module this session had not loaded; it is loaded now",
    },
    {
      lua = [[
        require("runtime-analysis.loaded").snapshot(_G.lib_prefix, "sheet")
        _G.findings = nil
      ]],
      note = "the session loads it, runtime-analysis takes a snapshot of the subtree modules",
    },
    { input = ":DocMap check<CR>" },
    {
      wait = "_G.findings ~= nil",
      timeout = 120000,
      note = "lib.nvim is checked again, with the snapshot",
    },
    {
      expect = "not vim.tbl_contains(_G.found(), _G.target.line)",
      note = "M10: the loaded module is no longer unreferenced",
    },
    {
      expect = "(function() for _, f in ipairs(_G.found()) do if not _G.before_set[f] then return false end end"
        .. " return #_G.found() < #_G.before end)()",
      note = "M10: fewer findings, and none new (evidence only ever removes one)",
    },
    {
      expect = "vim.system({ 'git', 'status', '--porcelain' }, { cwd = _G.lib, text = true }):wait().stdout"
        .. " == _G.lib_status",
      note = "nothing was written into the lib.nvim checkout",
    },
  },
}
