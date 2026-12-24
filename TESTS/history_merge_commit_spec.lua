-- TESTS/history_merge_commit_spec.lua — `/api/commit/<sha>` on a merge commit reports what the merge brought in
-- (the change against its first parent). Real git, a disposable repository.

return function(H)
  H.with_restore(nil, function()
    local eq = H.eq
    local api = require("docmap.core.api")

    local repo = H.tmpfile("_history_merge")
    vim.fn.mkdir(repo .. "/lua", "p")
    local function git(args)
      local cmd = { "git", "-c", "user.name=docmap-spec", "-c", "user.email=docmap-spec@test" }
      vim.list_extend(cmd, args)
      return vim.system(cmd, { cwd = repo, text = true }):wait()
    end
    if git({ "init", "-q" }).code ~= 0 then
      print("n/a  history of a merge commit: git unavailable on this machine")
      return
    end
    local function commit(file, lines)
      H.write(repo .. "/" .. file, lines)
      eq(git({ "add", "-A" }).code, 0, "add " .. file)
      eq(git({ "commit", "-q", "-m", file }).code, 0, "commit " .. file)
    end

    commit("lua/base.lua", { "return 1" })
    eq(git({ "checkout", "-q", "-b", "side" }).code, 0, "branch")
    commit("lua/side.lua", { "return 2" })
    eq(git({ "checkout", "-q", "-" }).code, 0, "back")
    commit("lua/main.lua", { "return 3" })
    eq(git({ "merge", "-q", "--no-ff", "-m", "merge", "side" }).code, 0, "merge")

    local opts = {
      root = repo,
      git = function(o, args)
        local cmd = { "git" }
        vim.list_extend(cmd, args)
        local proc = vim.system(cmd, { cwd = o.root, text = true }):wait()
        if proc.code ~= 0 then
          return nil, proc.stderr
        end
        return proc.stdout
      end,
    }
    local head = vim.trim(git({ "rev-parse", "HEAD" }).stdout)
    local res = api.answer("commit/" .. head, opts, nil)
    eq(res.available, true, "the merge commit answers")
    eq(#res.impact.files, 1, "one file came in with the merge")
    eq(res.impact.files[1], "lua/side.lua", "the file of the merged branch")
  end)
end
