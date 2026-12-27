-- TESTS/git_read_spec.lua -- reading a repository starts no program the repository names (`core/git_read.lua`).
--
-- A real repository whose own configuration names a program for the settings git starts one for; each program only
-- leaves a file named after itself in the temporary folder. Every place of docmap that starts git runs against it
-- three times: with the lib.nvim of this machine, with one that has no `lib.nvim.git.safe` (the fixed list), and as a
-- control with the switches taken away, where the place has to leave such a file: a place that starts nothing either
-- way would prove nothing.
-- @cache-inputs lua/docmap/core/git_read.lua standalone/git_run.lua

return function(H)
  local eq, ok = H.eq, H.ok
  local git_read = require("docmap.core.git_read")
  local SAFE = "lib.nvim.git.safe"

  ---Run `body` with `lib.nvim.git.safe` replaced: a module, or nil for a lib.nvim that has none.
  local function with_safe(module, body)
    local loaded, preload = package.loaded[SAFE], package.preload[SAFE]
    package.loaded[SAFE] = module
    package.preload[SAFE] = function()
      error("module '" .. SAFE .. "' not found", 0)
    end
    local done, err = pcall(body)
    package.loaded[SAFE], package.preload[SAFE] = loaded, preload
    if not done then
      error(err, 0)
    end
  end

  ---The argv as one line, the program by its name: lib.nvim resolves it to a full path.
  local function joined(argv)
    local name = vim.fs.basename((argv[1]:gsub("\\", "/"))):lower():gsub("%.exe$", "")
    return table.concat({ name, unpack(argv, 2) }, " ")
  end

  -- ── the arguments ───────────────────────────────────────────────────────
  local FIXED = "-c core.hooksPath=/dev/null -c core.fsmonitor=false -c log.showSignature=false "
    .. "-c protocol.ext.allow=never "
  with_safe(nil, function()
    local function line(...)
      return joined(git_read.cmd({ ... }, "."))
    end
    eq(line("status", "-z"), "git " .. FIXED .. "status -z", "status takes no diff options")
    eq(
      line("-c", "a.b=show", "-C", "log", "diff", "HEAD"),
      "git " .. FIXED .. "-c a.b=show -C log diff --no-ext-diff --no-textconv HEAD",
      "the options stand behind the verb, whatever is in front of it"
    )
    eq(
      line("--literal-pathspecs", "blame", "--", "show"),
      "git " .. FIXED .. "--literal-pathspecs blame --no-textconv -- show",
      "blame has no external diff, and a path is no verb"
    )
  end)
  local asked
  with_safe({
    args = function(purpose, args, call)
      asked = { purpose, args[1], call.dir }
      return { "from-lib", args[1] }
    end,
  }, function()
    eq(joined(git_read.cmd({ "log" }, "/x")), "git from-lib log", "lib.nvim's list wins")
    eq(table.concat(asked, " "), "read log /x", "...asked for a reading call in that folder")
  end)
  with_safe({
    args = function()
      error("broken")
    end,
  }, function()
    eq(git_read.cmd({ "log" }, "/x")[3], "core.hooksPath=/dev/null", "a list that raises is no gap")
  end)

  if vim.fn.executable("git") ~= 1 then
    print("n/a  git_read: git unavailable")
    return
  end

  H.with_restore({ groups = { "docmap.trail_store" } }, function()
    local docmap = require("docmap")
    local api = require("docmap.core.api")
    local windows = vim.fn.has("win32") == 1
    local box = (H.tmpfile("_git_read"):gsub("\\", "/"))
    local root, marks = box .. "/repo", box .. "/marks"
    vim.fn.mkdir(root, "p")
    vim.fn.mkdir(marks, "p")

    local function git(args, stdin)
      local cmd = { "git", "-c", "user.name=docmap-spec", "-c", "user.email=docmap-spec@test" }
      vim.list_extend(cmd, args)
      local done = vim.system(cmd, { cwd = root, text = true, stdin = stdin }):wait()
      eq(done.code, 0, "fixture: git " .. table.concat(args, " ") .. ": " .. tostring(done.stderr))
      return vim.trim(done.stdout or "")
    end

    -- ── the repository: two commits, a map, a checklist, the last commit signed ──
    local SOURCE = "lua/demo/a.lua"
    git({ "init", "-q" })
    H.write(root .. "/" .. SOURCE, { "---@module 'demo.a'", "return 1" })
    H.write(root .. "/docs/CHECKLIST.md", {
      "## S",
      "- [x] a fact",
      "      <!-- @ref " .. SOURCE .. " -->",
      "      <!-- @verified 2020-01-01 -->",
    })
    local handle = docmap.install({ root = root, source = "lua/demo", lua_root = "lua" })
    docmap.generate(handle.cfg)
    git({ "add", "-A" })
    git({ "commit", "-q", "-m", "one" })
    local parent = git({ "rev-parse", "HEAD" })
    H.write(root .. "/" .. SOURCE, { "---@module 'demo.a'", "return 2" })
    git({ "add", "-A" })
    local head = git(
      { "hash-object", "-t", "commit", "-w", "--stdin" },
      table.concat({
        "tree " .. git({ "write-tree" }),
        "parent " .. parent,
        "author t <t@e.invalid> 1700000000 +0000",
        "committer t <t@e.invalid> 1700000000 +0000",
        "gpgsig -----BEGIN PGP SIGNATURE-----",
        " ",
        " none",
        " -----END PGP SIGNATURE-----",
        "",
        "two",
        "",
      }, "\n")
    )
    git({ "reset", "-q", "--hard", head })

    -- ── the requests of a page: no value of theirs is an option or an expression ──
    local server = require("lib.nvim.net.server")
    local serve = require("docmap.editor.serve")
    local routes
    local real_start = server.start
    ---@diagnostic disable-next-line: duplicate-set-field
    server.start = function(opts)
      routes = opts.routes
      return { port = 4242, url = "http://127.0.0.1:4242/", stop = function() end }
    end
    local real_system = vim.system
    local running, started = 0, {}
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.system = function(cmd, o, on_exit)
      started[#started + 1] = cmd
      if not on_exit then
        return real_system(cmd, o)
      end
      running = running + 1
      return real_system(cmd, o, function(res)
        running = running - 1
        on_exit(res)
      end)
    end

    ---What `serve` answers a request, git included.
    local function request(name, query)
      local got
      routes[3].handler({ params = { name }, query = query or {} }, function(code, _, body)
        got = { code = code, body = vim.json.decode(body) }
      end)
      vim.wait(20000, function()
        return got ~= nil
      end, 5)
      ok(got ~= nil, "serve: " .. name .. " answered")
      return got or { body = {} }
    end

    local notes = 0
    local function count()
      notes = notes + 1
    end
    ---@type any
    local ctx = {
      cfg = handle.cfg,
      handle = handle,
      command_name = "DocMap",
      notify = { info = count, warn = count },
      find_node = function() end,
      open_map = function() end,
    }
    local function command(name)
      return function()
        local before = notes
        require("docmap.bindings.usrcmds." .. name).run(ctx, "")
        ok(
          vim.wait(20000, function()
            return notes > before
          end, 5),
          name .. ": answered"
        )
      end
    end
    local function press(key)
      vim.api.nvim_feedkeys(vim.keycode(key), "xt", false)
    end
    local testing_git = require("docmap.testing.git")
    local function standalone(name, param)
      return function()
        local opts = vim.tbl_extend("force", {}, handle.cfg, {
          git = function(o, args)
            return require("standalone.git_run").run(o, args, windows)
          end,
        })
        eq(api.answer(name, opts, param).available, true, "standalone: " .. name .. " answers")
      end
    end
    local function served(name, query)
      return function()
        eq(request(name, query).body.available, true, "serve: " .. name .. " answers")
      end
    end

    -- Every place that starts git, by the kind of call.
    local PLACES = {
      [":DocMap diff"] = command("diff"),
      [":DocMap impact"] = command("impact"),
      [":DocMap churn"] = command("churn"),
      [":DocMap checklist"] = command("checklist"),
      ["--breaking"] = function()
        eq(require("docmap.core.cli").run(handle.cfg, { "--breaking=HEAD" }), 0, "--breaking: 0")
      end,
      ["mcp docmap_checklist"] = function()
        local protocol = require("docmap.mcp.protocol")
        local srv = protocol.new(handle, { name = "x", out_dir = "docs/map" })
        local res = protocol.dispatch(
          srv,
          vim.json.encode({
            jsonrpc = "2.0",
            id = 1,
            method = "tools/call",
            params = { name = "docmap_checklist", arguments = vim.empty_dict() },
          })
        )
        ok(tostring(res):find("a fact", 1, true) ~= nil, "mcp: answers")
      end,
      ["testing status"] = function()
        eq((testing_git.status(root) or {}).head, head, "testing: status")
      end,
      ["testing last_commit"] = function()
        eq(testing_git.last_commit(root, { SOURCE }), head, "testing: last_commit")
      end,
      ["testing last_write"] = function()
        eq(testing_git.last_write(root, SOURCE), head, "testing: last_write")
      end,
      ["testing changed_since_time"] = function()
        eq(
          testing_git.changed_since_time(root, os.time() + 60, { SOURCE }),
          false,
          "testing: changed_since_time"
        )
      end,
      ["testing changed_since"] = function()
        ok(
          vim.tbl_contains(testing_git.changed_since(root, "HEAD~1", false) or {}, SOURCE),
          "testing: changed_since"
        )
      end,
      ["serve commits"] = served("commits"),
      ["serve commit"] = served("commit/" .. head),
      ["serve shape"] = served("shape/" .. head),
      ["serve blame"] = served("blame/2", { select = SOURCE }),
      ["serve checklist"] = served("checklist"),
      [":DocBrowse history"] = function()
        local browse = require("docmap.editor.browse")
        browse.open({ root = root, mode = "history" })
        for _, win in ipairs(vim.api.nvim_list_wins()) do
          if vim.bo[vim.api.nvim_win_get_buf(win)].filetype == "docmap-browse-list" then
            vim.api.nvim_set_current_win(win)
          end
        end
        local function settled(n)
          return vim.wait(20000, function()
            return #started >= n and running == 0
          end, 5)
        end
        ok(settled(1), "browse: the commits")
        vim.wait(50)
        press("<CR>")
        ok(settled(4), "browse: the patch and the two maps of a commit")
        vim.wait(50)
        browse.close()
      end,
      ["standalone commits"] = standalone("commits"),
      ["standalone commit"] = standalone("commit/" .. head),
      ["standalone blame"] = standalone("blame/2", SOURCE),
      ["standalone checklist"] = standalone("checklist"),
    }

    local saved_path = package.path
    local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
    package.path = here .. "/?.lua;" .. package.path
    local real_args = git_read.args
    local finished, err = pcall(function()
      serve.start(handle.cfg)

      started = {}
      for _, name in ipairs({
        "commit/--output=x",
        "commit/HEAD",
        "commit/" .. parent .. ".." .. head,
        "commit/" .. head .. "^",
        "commit/" .. head .. ":" .. SOURCE,
        "shape/" .. parent .. "/--all",
        "shape/-p",
        "blame/1,5",
        "blame/-1",
        "blame/0",
      }) do
        eq(request(name).code, 404, "serve: " .. name .. " is no request")
      end
      local BAD = {
        "--contents=/etc/hosts",
        "../repo/" .. SOURCE,
        root .. "/" .. SOURCE,
        "lua/../" .. SOURCE,
        SOURCE .. "\n",
      }
      local MAGIC = ":(top)" .. SOURCE
      for _, path in ipairs(vim.list_extend({ MAGIC }, BAD)) do
        eq(request("blame/1", { select = path }).body.available, false, "serve: blame of " .. path)
      end
      eq(#started, 0, "serve: ...and none of them started git")
      for n, want in pairs({
        ["3"] = "3",
        ["99999"] = "500",
        ["0"] = "1",
        ["nan"] = "50",
        ["1.5"] = "50",
        ["0x10"] = "50",
        ["--all"] = "50",
      }) do
        started = {}
        request("commits", { n = n })
        local at = vim.fn.index(started[1], "-n")
        eq(started[1][at + 2], want, "serve: n=" .. n)
      end
      -- a map the repository wrote itself lists such paths as its sources
      local map_file = root .. "/docs/map/module_map.json"
      local own_map = H.slurp(map_file)
      local forged = vim.json.decode(own_map, { luanil = { object = true, array = true } })
      local _, node = next(forged.nodes)
      node.types = vim.list_extend({ MAGIC }, BAD)
      H.write(map_file, { vim.json.encode(forged) })
      started = {}
      for i = 2, #BAD do
        local res = request("blame/1", { select = BAD[i] }).body
        eq(res.reason, "not a path inside this project", "serve: listed, still refused: " .. BAD[i])
      end
      eq(#started, 0, "serve: ...without git")
      for _, path in ipairs({ MAGIC, BAD[1] }) do
        started = {}
        eq(request("blame/1", { select = path }).body.available, false, "serve: " .. path)
        local cmd = started[1]
        ok(
          vim.fn.index(cmd, "--literal-pathspecs") >= 0
            and vim.fn.index(cmd, "--literal-pathspecs") < vim.fn.index(cmd, "blame"),
          "serve: blame takes its path literally"
        )
        eq(cmd[#cmd - 1] .. cmd[#cmd], "--" .. path, "serve: ...and as a path")
      end
      H.write(map_file, vim.split(own_map:gsub("\n$", ""), "\n", { plain = true }))

      -- ── an ordinary repository answers the same ───────────────────────────
      with_safe(nil, function()
        for _, args in ipairs({
          { "log", "-n", "5", "--format=%H%x1f%s", "--name-only" },
          { "log", "-p" },
          { "show", head },
          { "show", "HEAD:./" .. SOURCE },
          { "diff", "HEAD~1", "--", "." },
          { "blame", "--porcelain", "--", SOURCE },
          { "status", "--porcelain=v2", "--branch" },
          { "merge-base", "HEAD", "HEAD~1" },
        }) do
          local plain = real_system(vim.list_extend({ "git" }, args), { cwd = root }):wait()
          local ours = real_system(git_read.cmd(args, root), { cwd = root }):wait()
          eq(plain.code, 0, "plain: git " .. args[1])
          eq(ours.stdout, plain.stdout, "the same answer: git " .. table.concat(args, " "))
        end
      end)

      -- ── the programs ──────────────────────────────────────────────────────
      if windows then
        print("n/a  git_read: the programs of the fixture are shell scripts")
        return
      end
      local function program(name, body)
        local path = box .. "/" .. name
        H.write(path, { "#!/bin/sh", ('echo x > "%s/%s"'):format(marks, name), body })
        vim.uv.fs_chmod(path, 493) -- 0755
        return path
      end
      local function ran()
        local list = {}
        for name in vim.fs.dir(marks) do
          list[#list + 1] = name
        end
        for _, name in ipairs(list) do
          vim.uv.fs_unlink(marks .. "/" .. name)
        end
        table.sort(list)
        return table.concat(list, " ")
      end
      H.write(root .. "/.git/info/attributes", { "* diff=spec" })
      for key, value in pairs({
        ["core.fsmonitor"] = program("fsmonitor", "exit 1"),
        ["diff.spec.textconv"] = program("textconv", 'cat "$1"'),
        ["diff.spec.command"] = program("diff-driver", "exit 0"),
        ["gpg.program"] = program("gpg", "exit 1"),
        ["log.showSignature"] = "true",
      }) do
        git({ "config", key, value })
      end
      vim.fn.mkdir(root .. "/.git/hooks", "p")
      vim.uv.fs_symlink(
        program("post-index-change", "exit 0"),
        root .. "/.git/hooks/post-index-change"
      )

      local stamp = 1600000000
      local function run_all(mode, check)
        for name, place in vim.spairs(PLACES) do
          -- another time stamp, so that git looks at the file again
          stamp = stamp + 1000
          vim.uv.fs_utime(root .. "/" .. SOURCE, stamp, stamp)
          started = {}
          ran()
          local worked, why = pcall(place)
          check(name, mode .. ": " .. name, ran(), worked, why)
        end
      end
      local function quiet(_, what, programs, worked, why)
        ok(worked, what .. ": works: " .. tostring(why))
        eq(programs, "", what .. ": no program of the repository ran")
      end
      run_all("installed lib.nvim", quiet)
      with_safe(nil, function()
        run_all("fixed list", quiet)
      end)
      ---@diagnostic disable-next-line: duplicate-set-field
      git_read.args = function(args)
        return args
      end
      -- These only print a file of a commit, or the names of the files two commits differ in, which starts none of the
      -- programs of this fixture.
      local STARTS_NOTHING = {
        [":DocMap diff"] = true,
        ["--breaking"] = true,
        ["serve shape"] = true,
        ["testing changed_since_time"] = true,
      }
      run_all("control", function(name, what, programs)
        ok(STARTS_NOTHING[name] or programs ~= "", what .. ": without the switches a program runs")
      end)
    end)
    git_read.args = real_args
    package.path = saved_path
    pcall(serve.stop)
    server.start, vim.system = real_start, real_system
    if not finished then
      error(err, 0)
    end
  end)
end
