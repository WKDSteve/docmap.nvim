-- TESTS/history_git_config_spec.lua — the patch `:DocMap impact` and the History views read does not depend on the
-- reader's git configuration (`history.patch_args`). Real git, a disposable repository.

return function(H)
  H.with_restore(nil, function()
    local eq, ok = H.eq, H.ok
    local history = require("docmap.core.history")

    local gr = H.tmpfile("_history_git_config")
    vim.fn.mkdir(gr .. "/lua", "p")
    local function git(args)
      local cmd = { "git", "-c", "user.name=docmap-spec", "-c", "user.email=docmap-spec@test" }
      vim.list_extend(cmd, args)
      return vim.system(cmd, { cwd = gr, text = true }):wait()
    end
    if git({ "init", "-q" }).code ~= 0 then
      print("n/a  history git config: git unavailable on this machine")
      return
    end

    local file = "lua/ä.lua"
    H.write(gr .. "/" .. file, { "local M = {}", "return M" })
    eq(git({ "add", "-A" }).code, 0, "add")
    eq(git({ "commit", "-q", "-m", "c" }).code, 0, "commit")
    H.write(gr .. "/" .. file, { "local M = { 1 }", "return M" })

    for _, setting in ipairs({
      { "diff.noprefix", "true" },
      { "diff.mnemonicPrefix", "true" },
      { "color.ui", "always" },
      { "core.quotePath", "true" },
    }) do
      eq(git({ "config", setting[1], setting[2] }).code, 0, "config " .. setting[1])
      local out = git(history.patch_args("diff", { "HEAD", "--", "." }))
      eq(out.code, 0, "diff runs under " .. setting[1])
      local parsed = history.parse_diff(out.stdout or "")
      ok(#parsed == 1, "one file under " .. setting[1])
      eq(parsed[1] and parsed[1].new_path, file, "the path is readable under " .. setting[1])
      eq(git({ "config", "--unset", setting[1] }).code, 0, "unset " .. setting[1])
    end
  end)
end
