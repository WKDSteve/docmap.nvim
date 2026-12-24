-- TESTS/git_run_spec.lua — `standalone/git_run.lua`, the git runner of the
-- standalone build's `--api=` routes.
--
-- On Windows every git format with a `%` used to be refused, because cmd.exe
-- expands `%NAME%` even inside quotes (`standalone/shell_quote.lua`). That
-- took `--api=commits` (the commit list of docmap-desktop's map comparison)
-- and the stale check of `rules/judged` with it. The runner now moves such a
-- format into a named pretty format in a temporary git configuration. This
-- spec pins the rewrite itself on every host, and runs real git through the
-- host's shell: on Windows that is cmd.exe, which is the case that was broken.

return function(H)
  local eq, ok = H.eq, H.ok
  local git_run = require("standalone.git_run")
  local windows = package.config:sub(1, 1) == "\\"

  -- Its hosts ----------------------------------------------------------------

  do
    -- rules_results.lua, rules_agent_smoke.lua and selfcheck_behavior.lua have only the repository root on
    -- `package.path`: the shim's `vim.fn.system` has to build its line there without a module of `lua/`.
    local names = { "standalone.git_run", "docmap.core.git_read" }
    local loaded, preload = {}, package.preload["docmap.core.git_read"]
    for _, name in ipairs(names) do
      loaded[name], package.loaded[name] = package.loaded[name], nil
    end
    package.preload["docmap.core.git_read"] = function()
      error("not on the path of this host")
    end
    local built, line = pcall(function()
      return (require("standalone.git_run").command_line({ "git", "--version" }, windows))
    end)
    package.preload["docmap.core.git_read"] = preload
    for _, name in ipairs(names) do
      package.loaded[name] = loaded[name]
    end
    ok(
      built and type(line) == "string",
      "git_run: a line needs no module of lua/ — " .. tostring(line)
    )
  end

  -- The rewrite --------------------------------------------------------------

  do
    local args, config = git_run.pretty_aliases({ "log", "-n", "5", "--format=%H\31%cs\30" })
    eq(args[4], "--pretty=docmap1", "git_run: a --format= value with a % becomes a named format")
    eq(args[1] .. args[2] .. args[3], "log-n5", "git_run: the other arguments stay as they were")
    ok(
      config and config:find('docmap1 = "tformat:%H%x1f%cs%x1e"', 1, true),
      "git_run: control bytes are spelled %xNN, kind tformat:"
    )
    for _, a in ipairs(args) do
      ok(not a:find("%", 1, true), "git_run: no argument keeps a % (" .. a .. ")")
    end
  end

  do
    local args, config = git_run.pretty_aliases({ "log", "--pretty=format:%h", "--format=>%cs" })
    eq(args[2], "--pretty=docmap1", "git_run: --pretty=format: is moved too")
    eq(args[3], "--pretty=docmap2", "git_run: each format gets its own name")
    ok(config and config:find('docmap1 = "format:%h"', 1, true), "git_run: format: keeps its kind")
    ok(
      config and config:find('docmap2 = "tformat:>%cs"', 1, true),
      "git_run: --format= is tformat:"
    )
  end

  do
    local args, config = git_run.pretty_aliases({ '--format=a"b\\%s' })
    ok(
      config and config:find('docmap1 = "tformat:a%x22b%x5c%s"', 1, true),
      "git_run: a quote and a backslash cannot end the quoted configuration value"
    )
    eq(args[1], "--pretty=docmap1", "git_run: and the argument is the name")
  end

  do
    local args, config = git_run.pretty_aliases({ "--pretty=%h" })
    eq(args[1], "--pretty=docmap1", "git_run: --pretty= with a placeholder is moved")
    ok(config and config:find('docmap1 = "tformat:%h"', 1, true), "git_run: as tformat:, like git")
    local named = git_run.pretty_aliases({ "--pretty=oneline" })
    eq(named[1], "--pretty=oneline", "git_run: a built-in format name stays")
  end

  do
    local args, config = git_run.pretty_aliases({ "diff", "--format=", "HEAD" })
    eq(config, nil, "git_run: nothing to move without a %")
    eq(args[2], "--format=", "git_run: an empty --format= stays")
  end

  do
    local out, err = git_run.run({ root = "." }, { "log", "--since=%PATH%" }, true)
    eq(out, nil, "git_run(windows): a % outside a format is still refused")
    ok(err and err:find("cmd.exe would expand", 1, true), "git_run(windows): with the reason")
  end

  -- The command line the vim shim's `vim.fn.system` builds as well ----------
  -- (`standalone/vim_shim.lua`). Before, the shim quoted its argument list
  -- itself and refused every git format with a `%` on Windows, the way
  -- `--api=commits` used to fail.

  do
    eq(git_run.is_git("git"), true, "git_run.is_git: git")
    eq(
      git_run.is_git("C:\\Program Files\\Git\\cmd\\GIT.EXE"),
      true,
      "git_run.is_git: a path to git.exe"
    )
    eq(git_run.is_git("/usr/bin/git"), true, "git_run.is_git: a POSIX path")
    eq(git_run.is_git("gitk"), false, "git_run.is_git: not gitk")
    eq(git_run.is_git(nil), false, "git_run.is_git: not nothing")

    local line, err = git_run.command_line({ "echo", "%PATH%" }, true)
    eq(line, nil, "command_line(windows): another program's % is still refused")
    ok(
      type(err) == "string" and err:find("cmd.exe would expand", 1, true),
      "command_line(windows): with the reason"
    )

    local posix = git_run.command_line({ "git", "log", "--format=%H" }, false)
    eq(posix, '"git" "log" "--format=%H"', "command_line(posix): a % is quoted as it is")

    if os.getenv("TEMP") or os.getenv("TMP") then
      local win, cleanup = git_run.command_line({ "git", "-C", "r", "log", "--format=%H" }, true)
      ok(
        win and not win:find("%", 1, true),
        "command_line(windows): no % reaches the line (" .. tostring(win) .. ")"
      )
      ok(
        win and win:find('"-c" "include.path=', 1, true),
        "command_line(windows): the format travels in a config"
      )
      ok(win and win:find('"--pretty=docmap1"$'), "command_line(windows): as a named format")
      local config = win and win:match('"include.path=([^"]+)"')
      local function exists(path)
        local fh = path and io.open(path, "rb")
        if fh then
          fh:close()
        end
        return fh ~= nil
      end
      ok(exists(config), "command_line(windows): the config exists until cleanup")
      if type(cleanup) == "function" then
        cleanup()
      end
      eq(exists(config), false, "command_line(windows): cleanup removes it")
    end
  end

  -- Which program runs: the folders of PATH, never the current directory -----

  do
    local there = {
      [".\\git.bat"] = true,
      ["bin\\git.exe"] = true,
      ["C:\\My Git\\cmd\\git.exe"] = true,
      ["C:\\My Git\\cmd\\git.cmd"] = true,
      ["\\\\srv\\tools\\hg.cmd"] = true,
    }
    local function find(name, path)
      return git_run.find_program(name, path, function(file)
        return there[file] == true
      end)
    end
    local path = '.;bin;;C:\\none;"C:\\My Git\\cmd\\";\\\\srv\\tools'
    eq(
      find("git", path),
      "C:\\My Git\\cmd\\git.exe",
      "find_program: an absolute folder, .exe first"
    )
    eq(find("git.exe", path), "C:\\My Git\\cmd\\git.exe", "find_program: a name with its ending")
    eq(find("hg", path), "\\\\srv\\tools\\hg.cmd", "find_program: a folder on a share")
    eq(find("git", ".;bin;;"), nil, "find_program: a relative entry is no place to look")
    eq(find("git", nil), nil, "find_program: no PATH")
  end

  -- Real git, through this host's shell --------------------------------------

  if vim.fn.executable("git") ~= 1 then
    H.skip("git_run: no git on PATH")
    return
  end
  local repo = vim.fn.tempname()
  vim.fn.mkdir(repo, "p")
  local function git(...)
    local out = vim
      .system(
        vim.list_extend({
          "git",
          "-C",
          repo,
          "-c",
          "user.name=t",
          "-c",
          "user.email=t@t",
          "-c",
          "commit.gpgsign=false",
        }, { ... }),
        { text = true }
      )
      :wait()
    return vim.trim(out.stdout or "")
  end
  git("init", "-q")
  vim.fn.writefile({ "x" }, repo .. "/a.txt")
  git("add", "a.txt")
  git("commit", "-q", "-m", "one")
  local sha = git("rev-parse", "HEAD")
  local date = git("log", "-1", "--format=%cs")

  local out, err = git_run.run(
    { root = repo },
    { "log", "-n", "1", "--format=%H\31%cs\30" },
    windows
  )
  eq(err, nil, "git_run: a format with a % runs on this host")
  eq(out, sha .. "\31" .. date .. "\30\n", "git_run: and git expanded it, separators included")

  local relative = git_run.run({ root = repo }, { "log", "--format=>%cs", "--name-only" }, windows)
  ok(
    relative and relative:find(">" .. date, 1, true),
    "git_run: the format rules/judged uses answers"
  )

  -- The shim's way: the line `git_run.command_line` builds, run as
  -- `vim.fn.system` runs it (one more pair of quotes on Windows, which
  -- `cmd /c` strips). The shim itself cannot run here: under LuaJIT it cannot
  -- see an exit status and refuses (`fn.system/*` in the corpus covers PUC).
  do
    local line, cleanup =
      git_run.command_line({ "git", "-C", repo, "log", "-1", "--format=%H\31%cs" }, windows)
    ok(
      line,
      "command_line: git with a format builds a line on this host (" .. tostring(cleanup) .. ")"
    )
    if line then
      local full = line .. " 2>&1"
      if windows then
        full = '"' .. full .. '"'
      end
      local fh = assert(io.popen(full, "r"))
      local got = fh:read("*a")
      fh:close()
      local done = cleanup --[[@as fun()]]
      done()
      eq(
        got,
        sha .. "\31" .. date .. "\n",
        "command_line: and git expanded the format, as vim.fn.system runs it"
      )
    end
  end

  -- A program called git in the project itself is not the one that runs. The variable switches the look into the
  -- current directory off for cmd.exe, so it must not be set here (some hosts of this suite set it).
  if windows then
    vim.fn.writefile({ "@echo from the project" }, repo .. "/git.bat")
    local variable = "NoDefaultCurrentDirectoryInExePath"
    local kept, cwd = vim.env[variable], vim.fn.getcwd()
    vim.env[variable] = nil
    vim.fn.chdir(repo)
    local ran, failure = pcall(function()
      local head = git_run.run({ root = repo }, { "log", "-1", "--format=%H" }, true)
      eq(head, sha .. "\n", "git_run: the git of PATH runs, not one in the project")
      local line, done = git_run.command_line({ "git", "-C", repo, "rev-parse", "HEAD" }, true)
      local fh = assert(io.popen('"' .. assert(line, done) .. ' 2>&1"', "r"))
      local got = fh:read("*a")
      fh:close()
      eq(got, sha .. "\n", "command_line: nor when the caller stands in the project")
      local none, why = git_run.command_line({ "docmap-no-such-program" }, true)
      eq(none, nil, "command_line: a program PATH does not have is no line")
      ok(
        tostring(why):find("not found in the folders of PATH", 1, true),
        "command_line: and says so"
      )
    end)
    vim.fn.chdir(cwd)
    vim.env[variable] = kept
    ok(ran, tostring(failure))
  else
    print("n/a  a program in the current directory: only cmd.exe looks there")
  end

  vim.fn.delete(repo, "rf")
end
