-- TESTS/diagnostics_buffer_match_spec.lua — findings of a file are published on that file's buffer only, not on
-- another open buffer whose name merely starts the same.

return function(H)
  H.with_restore({ wipe_only = true }, function()
    local eq = H.eq
    local diagnostics = require("docmap.bindings.diagnostics")

    local root = (H.tmpfile("_diagnostics_match"):gsub("\\", "/"))
    H.write(root .. "/lua/a.lua", { "local M = {}", "return M" })
    H.write(root .. "/lua/a.lua.orig", { "local M = {}", "return M" })
    vim.cmd.edit(vim.fn.fnameescape(root .. "/lua/a.lua.orig"))
    local other = vim.api.nvim_get_current_buf()

    local handle = {
      findings = function()
        return { { node = "lua/a.lua", severity = "warn", check = "missing-summary" } }
      end,
      node = function()
        return { source = "lua/a.lua" }
      end,
    }
    local format = require("docmap.core.findings")
    local real_format = format.format
    format.format = function()
      return "finding"
    end

    local ok_run, err = pcall(function()
      diagnostics.publish(root, handle)
      eq(#vim.diagnostic.get(other), 0, "the other buffer gets nothing while the file is not open")

      vim.cmd.edit(vim.fn.fnameescape(root .. "/lua/a.lua"))
      local own = vim.api.nvim_get_current_buf()
      diagnostics.publish(root, handle)
      eq(#vim.diagnostic.get(own), 1, "the file's own buffer gets the finding")
      eq(#vim.diagnostic.get(other), 0, "...and still only that one")
      vim.diagnostic.reset(nil, own)
    end)
    format.format = real_format
    if not ok_run then
      error(err, 0)
    end
  end)
end
