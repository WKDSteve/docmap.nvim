-- TESTS/health_headless_spec.lua — `:checkhealth documentation` answers "would
-- a headless run find lib.nvim" from the places `scripts/test.sh` searches.
--
-- It used to look at three of them, so a worktree without a sibling checkout was
-- told its runs would fail while `scripts/test.sh` found lib.nvim.

return function(H)
  H.with_restore(nil, function()
    local eq = H.eq

    local base = (vim.fn.tempname():gsub("\\", "/")) .. "_health_headless"

    ---@param path string
    local function mkdir(path)
      vim.fn.mkdir(path, "p")
    end

    local saved_env = { lib = vim.env.LIB_NVIM_DIR, repos = vim.env.REPOS_DIR }
    local saved_stdpath = vim.fn.stdpath

    ---The "headless runs" line of the report for `root`, as { kind, message }.
    ---@param root string
    ---@return { kind: string, message: string }
    local function headless_line(root)
      local report = {}
      local function sink(kind)
        return function(message)
          report[#report + 1] = { kind = kind, message = message }
        end
      end
      local saved = {
        health = rawget(vim, "health"),
        module = package.loaded["docmap.editor.health"],
        deps = package.loaded["lib.nvim.deps.health"],
        cwd = vim.fn.getcwd(),
      }
      vim.health = {
        start = sink("start"),
        ok = sink("ok"),
        warn = sink("warn"),
        error = sink("error"),
        info = sink("info"),
      }
      package.loaded["docmap.editor.health"] = nil
      package.loaded["lib.nvim.deps.health"] = { report_for = function() end }
      local ran, failure = pcall(function()
        vim.fn.chdir(root)
        require("docmap.editor.health").check()
      end)
      vim.fn.chdir(saved.cwd)
      vim.health = saved.health
      package.loaded["docmap.editor.health"] = saved.module
      package.loaded["lib.nvim.deps.health"] = saved.deps
      if not ran then
        error(failure, 0)
      end
      for _, line in ipairs(report) do
        if line.message:find("headless runs", 1, true) then
          return line
        end
      end
      return { kind = "none", message = "" }
    end

    ---@param name string Directory name of the case.
    ---@return string root A project with no lib.nvim anywhere near it.
    local function project(name)
      local root = base .. "/" .. name .. "/repo"
      mkdir(root)
      return root
    end

    local ran, failure = pcall(function()
      -- No lazy.nvim install of this machine may answer for the fixtures.
      local data = base .. "/data"
      mkdir(data)
      ---@diagnostic disable-next-line: duplicate-set-field
      vim.fn.stdpath = function(what)
        if what == "data" then
          return data
        end
        return saved_stdpath(what)
      end
      vim.env.LIB_NVIM_DIR = nil
      vim.env.REPOS_DIR = nil

      local root = project("none")
      eq(headless_line(root).kind, "info", "nothing to be found is said as such")

      root = project("sibling")
      mkdir(vim.fs.dirname(root) .. "/lib.nvim/lua/lib/nvim")
      eq(headless_line(root).kind, "ok", "a sibling checkout")

      root = project("repos")
      mkdir(base .. "/all/lib.nvim/lua/lib/nvim")
      vim.env.REPOS_DIR = base .. "/all"
      local line = headless_line(root)
      eq(line.kind, "ok", "$REPOS_DIR, as scripts/test.sh searches it")
      eq(line.message:find("$REPOS_DIR/lib.nvim", 1, true) ~= nil, true, "…and names the place")
      vim.env.REPOS_DIR = nil

      root = project("lazy")
      mkdir(data .. "/lazy/lib.nvim/lua/lib/nvim")
      eq(headless_line(root).kind, "ok", "a lazy.nvim install")
      vim.fn.delete(data .. "/lazy", "rf")

      -- A git worktree under <main>/.claude/worktrees/<name> has no sibling; the main checkout has one.
      local main = base .. "/wt/main"
      root = main .. "/.claude/worktrees/x"
      mkdir(root)
      mkdir(base .. "/wt/lib.nvim/lua/lib/nvim")
      local f = assert(io.open(root .. "/.git", "w"))
      f:write("gitdir: " .. main .. "/.git/worktrees/x\n")
      f:close()
      line = headless_line(root)
      eq(line.kind, "ok", "the sibling of the main checkout of a worktree")
      -- a path shape, not words: the label goes into a translated sentence
      eq(
        line.message:find("<main checkout>/../lib.nvim", 1, true) ~= nil,
        true,
        "…named as a path"
      )

      -- An override that is set decides alone, as in the script.
      root = project("override")
      mkdir(vim.fs.dirname(root) .. "/lib.nvim/lua/lib/nvim")
      vim.env.LIB_NVIM_DIR = base .. "/nowhere"
      eq(headless_line(root).kind, "info", "a wrong $LIB_NVIM_DIR is not skipped for a sibling")
    end)

    vim.fn.stdpath = saved_stdpath
    vim.env.LIB_NVIM_DIR = saved_env.lib
    vim.env.REPOS_DIR = saved_env.repos
    vim.fn.delete(base, "rf")
    if not ran then
      error(failure, 0)
    end
  end)
end
