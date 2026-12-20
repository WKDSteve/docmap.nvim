-- TESTS/fleet_ignore_spec.lua — the user's own list of what a fleet scan leaves out (`docmap.core.fleet_ignore`),
-- and `scripts/fleet_report.lua` reading it: whole repositories for `--dir`, folders inside a repository for every
-- scan, `--no-ignore` and a missing file leaving everything in.

return function(H)
  local ok, eq = H.ok, H.eq
  local ignore = require("docmap.core.fleet_ignore")

  -- parse: comments and blank lines are no entries; a lone `*` would drop every repository and is refused.
  do
    local rules, problems =
      ignore.parse({ "# a comment", "", "  notes  ", "dot*", "my-zsh/plugins", "*" })
    eq(#rules, 3, "parse: three entries")
    eq(#problems, 1, "parse: the lone * is a problem")
    ok(problems[1]:find("line 6", 1, true) ~= nil, "parse: the problem names its line")
    eq(ignore.repo_ignored(rules, "notes"), true, "a repository entry matches the folder name")
    eq(ignore.repo_ignored(rules, "Notes"), true, "... in either case")
    eq(ignore.repo_ignored(rules, "dotfiles"), true, "a * stands for any text")
    eq(ignore.repo_ignored(rules, "mynotes"), false, "the match is on the whole name")
    eq(
      ignore.repo_ignored(rules, "my-zsh"),
      false,
      "a folder entry does not leave out its repository"
    )
  end

  -- paths: the entry or any folder prefix of a path; the repository must match too.
  do
    local rules = ignore.parse({ "my-zsh/plugins", "vault/*/_archive", "x.y/a+b" })
    eq(
      ignore.path_ignored(rules, "my-zsh", "plugins/fzf-tab/a.c"),
      true,
      "a folder covers what is below it"
    )
    eq(ignore.path_ignored(rules, "my-zsh", "./plugins/a.c"), true, "... also with a leading ./")
    eq(
      ignore.path_ignored(rules, "my-zsh", "lib/plugins/a.c"),
      false,
      "... only from the root of the repository"
    )
    eq(
      ignore.path_ignored(rules, "other", "plugins/a.c"),
      false,
      "... only in the named repository"
    )
    eq(
      ignore.path_ignored(rules, "vault", "nvim-config/_archive/lsp/c.lua"),
      true,
      "a * crosses folders"
    )
    eq(
      ignore.path_ignored(rules, "E:/repos/my-zsh", "plugins/a.c"),
      true,
      "the last part of a fleet name counts"
    )
    eq(
      ignore.path_ignored(rules, "x.y", "a+b/f.lua"),
      true,
      "pattern characters in a name are literal"
    )
    eq(ignore.path_ignored(rules, "xzy", "a+b/f.lua"), false, "... a dot is no wildcard")
  end

  -- a missing file is an empty list
  do
    local rules, problems = ignore.load(vim.fn.tempname() .. "-nothing-here")
    eq(#rules + #problems, 0, "load: a missing file is an empty list")
  end

  -- the script
  local script = vim.fn.getcwd():gsub("\\", "/") .. "/scripts/fleet_report.lua"
  local base = (vim.fn.tempname():gsub("\\", "/")) .. "-fleet-ignore"

  ---@param name string
  local function fake_repo(name)
    local dir = ("%s/%s"):format(base, name)
    vim.fn.mkdir(dir .. "/.git", "p")
    vim.fn.mkdir(dir .. "/vendor-x", "p")
    -- a script without a header: one `missing-summary` finding inside `vendor-x`
    H.write(dir .. "/vendor-x/a.js", { "function f() { return 1; }", "export { f };" })
  end
  for _, name in ipairs({ "alpha", "beta", "zz-notes" }) do
    fake_repo(name)
  end
  local list = base .. "/ignore.txt"
  H.write(list, { "# mine", "zz-notes", "beta/vendor-x" })

  ---@param args string[]
  ---@return { code: integer, stdout: string, stderr: string }
  local function run(args)
    local cmd = { vim.v.progpath, "-n", "-i", "NONE", "--headless", "-u", "NONE", "-l", script }
    vim.list_extend(cmd, args)
    local r = vim.system(cmd, { text = true }):wait(120000)
    return { code = r.code, stdout = r.stdout or "", stderr = r.stderr or "" }
  end

  ---@param out string
  ---@return string[] repos, table data
  local function read(out)
    local okj, data = pcall(vim.json.decode, out)
    local names = {}
    for _, r in ipairs(okj and type(data) == "table" and data.repos or {}) do
      names[#names + 1] = r.repo
    end
    table.sort(names)
    return names, okj and data or {}
  end

  ---@param data table
  ---@param repo string
  ---@return integer
  local function findings_in(data, repo)
    local n = 0
    for _, f in ipairs(data.findings or {}) do
      if f.repo == repo then
        n = n + 1
      end
    end
    return n
  end

  do
    local r =
      run({ "--dir=" .. base, "--ignore-file=" .. list, "--findings=missing-summary", "--json" })
    eq(r.code, 0, "ignore list: exit 0\n" .. r.stderr)
    local names, data = read(r.stdout)
    eq(table.concat(names, ","), "alpha,beta", "ignore list: the repository on it is not read")
    ok(
      r.stderr:find("skipped zz-notes", 1, true) ~= nil,
      "ignore list: stderr names it\n" .. r.stderr
    )
    eq(findings_in(data, "beta"), 0, "ignore list: the folder on it has no finding left")
    ok(
      findings_in(data, "alpha") > 0,
      "ignore list: the same folder of another repository still has one"
    )
  end

  do
    local r = run({ "--dir=" .. base, "--no-ignore", "--findings=missing-summary", "--json" })
    eq(r.code, 0, "--no-ignore: exit 0\n" .. r.stderr)
    local names, data = read(r.stdout)
    eq(table.concat(names, ","), "alpha,beta,zz-notes", "--no-ignore: every repository is read")
    ok(findings_in(data, "beta") > 0, "--no-ignore: the folder is read")
  end

  -- a repository named on the command line is asked for: read although it is on the list
  do
    local r = run({ base .. "/zz-notes", "--ignore-file=" .. list, "--json" })
    eq(r.code, 0, "a named root: exit 0\n" .. r.stderr)
    eq(
      table.concat((read(r.stdout)), ","),
      "zz-notes",
      "a named root is read although it is on the list"
    )
  end

  vim.fn.delete(base, "rf")
end
