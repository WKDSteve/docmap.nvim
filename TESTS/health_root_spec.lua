-- TESTS/health_root_spec.lua — `:checkhealth documentation` reports on the
-- project of the buffer the user came from, not on the working directory.

return function(H)
  H.with_restore(nil, function()
    local eq = H.eq

    local base = (vim.fn.tempname():gsub("\\", "/")) .. "_health_root"
    vim.fn.mkdir(base .. "/project/.git", "p")
    vim.fn.mkdir(base .. "/project/lua", "p")
    vim.fn.mkdir(base .. "/elsewhere", "p")
    vim.fn.writefile({ "return {}" }, base .. "/project/lua/a.lua")

    local saved = {
      health = rawget(vim, "health"),
      module = package.loaded["docmap.editor.health"],
      deps = package.loaded["lib.nvim.deps.health"],
      cwd = vim.fn.getcwd(),
      tab = vim.api.nvim_get_current_tabpage(),
    }
    local ran, failure = pcall(function()
      local report = {}
      local function sink(message)
        report[#report + 1] = tostring(message)
      end
      vim.health = { start = sink, ok = sink, warn = sink, error = sink, info = sink }
      package.loaded["docmap.editor.health"] = nil
      package.loaded["lib.nvim.deps.health"] = { report_for = function() end }

      vim.fn.chdir(base .. "/elsewhere")
      vim.cmd.tabedit(vim.fn.fnameescape(base .. "/project/lua/a.lua"))
      local file = vim.api.nvim_get_current_buf()
      -- What `:checkhealth` does before it calls a check.
      local scratch = vim.api.nvim_create_buf(true, true)
      vim.cmd("tab sbuffer " .. scratch)
      vim.cmd.file("health://")
      require("docmap.editor.health").check()
      vim.cmd.tabclose()
      vim.cmd.tabclose()
      vim.api.nvim_buf_delete(scratch, { force = true })
      vim.api.nvim_buf_delete(file, { force = true })

      local text = table.concat(report, "\n"):gsub("\\", "/")
      eq(
        text:find(base:match("[^/]+$") .. "/project", 1, true) ~= nil,
        true,
        "the project of the buffer"
      )
      eq(text:find("/elsewhere", 1, true), nil, "not the working directory")
    end)

    vim.fn.chdir(saved.cwd)
    vim.health = saved.health
    package.loaded["docmap.editor.health"] = saved.module
    package.loaded["lib.nvim.deps.health"] = saved.deps
    vim.fn.delete(base, "rf")
    if not ran then
      error(failure, 0)
    end
  end)
end
