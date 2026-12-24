-- TESTS/history_subfolder_spec.lua — a project in a folder of its repository: the changed lines and the committed map
-- are both asked for by the project's own paths (`history.patch_args`, `history.map_spec`), through `:DocMap diff` and
-- the `/api/commit/<sha>` answer. Real git, a disposable repository.

return function(H)
  H.with_restore(nil, function()
    local eq, ok = H.eq, H.ok
    local history = require("docmap.core.history")

    local repo = H.tmpfile("_history_subfolder")
    local root = repo .. "/sub"
    vim.fn.mkdir(root .. "/lua", "p")
    local function git(cwd, args)
      local cmd = { "git", "-c", "user.name=docmap-spec", "-c", "user.email=docmap-spec@test" }
      vim.list_extend(cmd, args)
      return vim.system(cmd, { cwd = cwd, text = true }):wait()
    end
    if git(repo, { "init", "-q" }).code ~= 0 then
      print("n/a  history in a subfolder: git unavailable on this machine")
      return
    end

    H.write(root .. "/lua/a.lua", { "local M = {}", "return M" })
    H.write(root .. "/docs/map/module_map.json", { '{"nodes":[]}' })
    eq(git(repo, { "add", "-A" }).code, 0, "add")
    eq(git(repo, { "commit", "-q", "-m", "one" }).code, 0, "commit")
    H.write(root .. "/lua/a.lua", { "local M = { 1 }", "return M" })

    local patch = git(root, history.patch_args("diff", { "HEAD", "--", "." }))
    local parsed = history.parse_diff(patch.stdout or "")
    eq(parsed[1] and parsed[1].new_path, "lua/a.lua", "the patch names files from the project")

    local shown = git(root, { "show", history.map_spec("HEAD") })
    eq(shown.code, 0, "the committed map of the project is found: " .. tostring(shown.stderr))
    ok((shown.stdout or ""):find('"nodes"', 1, true) ~= nil, "...and it is that map")
  end)
end
