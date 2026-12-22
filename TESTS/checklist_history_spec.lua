-- TESTS/checklist_history_spec.lua -- the paths `git log` answers have to be the paths a checklist cites.
--
-- `git log --name-only` names files from the root of the *repository* and quotes a name that is not ASCII, so an item
-- whose cited file had moved on read as current when the project is a folder of its repository, or when the file is
-- called `ä.lua`. A real repository, because the spelling is git's: a stub would answer whatever the reader expects.
-- Every way to the verdict is asked: `:DocMap checklist`, the routes `checklist` and `checklist/items` (through both
-- hosts' git runners) and the MCP tool.

return function(H)
  H.with_restore(nil, function()
    local eq, ok = H.eq, H.ok
    local docmap = require("docmap")
    local checklist = require("docmap.core.checklist")
    local windows = vim.fn.has("win32") == 1
    local UMLAUT = "lua/demo/\195\164.lua" -- ä.lua

    local repo = (H.tmpfile("_checklist_history"):gsub("\\", "/"))
    local root = repo .. "/sub"

    local function git(args, date)
      local cmd = { "git", "-c", "user.name=docmap-spec", "-c", "user.email=docmap-spec@test" }
      vim.list_extend(cmd, args)
      local env = date and { GIT_AUTHOR_DATE = date, GIT_COMMITTER_DATE = date } or nil
      return vim.system(cmd, { cwd = repo, text = true, env = env }):wait()
    end
    local function write(path, lines)
      vim.fn.mkdir(vim.fs.dirname(path), "p")
      vim.fn.writefile(lines, path)
    end
    local function commit(date)
      ok(git({ "add", "-A" }).code == 0, "fixture: git add")
      local c = git({ "commit", "-q", "-m", "c" }, date)
      ok(c.code == 0, "fixture: git commit: " .. tostring(c.stderr))
    end

    vim.fn.mkdir(root, "p")
    if git({ "init", "-q" }).code ~= 0 then
      print("n/a  checklist history: git unavailable")
      return
    end

    write(root .. "/lua/demo/a.lua", { "---@module 'demo.a'", "return 1" })
    write(root .. "/lua/demo/still.lua", { "---@module 'demo.still'", "return 1" })
    write(root .. "/" .. UMLAUT, { "return 1" })
    write(root .. "/docs/CHECKLIST.md", {
      "## S",
      "- [x] plain name",
      "      <!-- @ref lua/demo/a.lua -->",
      "      <!-- @verified 2020-01-01 -->",
      "- [x] name with an umlaut",
      "      <!-- @ref " .. UMLAUT .. " -->",
      "      <!-- @verified 2020-01-01 -->",
      "- [x] did not move",
      "      <!-- @ref lua/demo/still.lua -->",
      "      <!-- @verified 2020-01-01 -->",
    })
    commit("2019-06-01T00:00:00")
    write(root .. "/lua/demo/a.lua", { "---@module 'demo.a'", "return 2" })
    write(root .. "/" .. UMLAUT, { "return 2" })
    -- Beside the project, under the name the project has a file of: not its change.
    write(repo .. "/lua/demo/still.lua", { "return 2" })
    commit("2025-01-01T00:00:00")

    -- The map is generated after the commits and stays untracked, so `out_dir` has no history of its own.
    local handle = docmap.install({ root = root, source = "lua/demo", lua_root = "lua" })
    docmap.generate(handle.cfg)

    local WANT = {
      ["plain name"] = "stale",
      ["name with an umlaut"] = "stale",
      ["did not move"] = "current",
    }

    -- ---------------------------------------------------------- the routes, through both git runners
    local hosts = {
      editor = function(o, args)
        local cmd = vim.list_extend({ "git" }, args)
        local out = vim.system(cmd, { cwd = o.root, text = true }):wait()
        return out.code == 0 and out.stdout or nil, out.stderr
      end,
      standalone = function(o, args)
        return require("standalone.git_run").run(o, args, windows)
      end,
    }
    local saved_path = package.path
    local here = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
    package.path = here .. "/?.lua;" .. package.path
    local ran, err = pcall(function()
      local api = require("docmap.core.api")
      for host, runner in pairs(hosts) do
        local opts = vim.tbl_extend("force", {}, handle.cfg, { git = runner })
        local verdicts = api.answer("checklist", opts)
        eq(verdicts.available, true, host .. ": checklist: " .. tostring(verdicts.reason))
        eq(verdicts.counts.stale, 2, host .. ": checklist: both changed files are stale")
        eq(verdicts.counts.current, 1, host .. ": checklist: the unchanged one is current")

        local list = api.answer("checklist/items", opts)
        eq(list.available, true, host .. ": checklist/items: " .. tostring(list.reason))
        eq(#list.items, 3, host .. ": checklist/items: every item")
        for _, item in ipairs(list.items) do
          eq(item.state, WANT[item.text], host .. ": checklist/items: " .. item.text)
        end
      end
    end)
    package.path = saved_path
    if not ran then
      error(err, 0)
    end

    -- ---------------------------------------------------------- :DocMap checklist
    do
      local said = {}
      local function note(msg)
        said[#said + 1] = msg
      end
      vim.fn.setqflist({}, "r")
      require("docmap.bindings.usrcmds.checklist").run({
        cfg = handle.cfg,
        handle = handle,
        command_name = "DocMap",
        notify = { info = note, warn = note },
      }, "all")
      ok(
        vim.wait(15000, function()
          return #said > 0
        end, 20),
        "command: settles"
      )
      ok(said[1]:find("2 stale", 1, true) ~= nil, "command: both changed files: " .. said[1])
      local stale = 0
      for _, row in ipairs(vim.fn.getqflist()) do
        if row.text:find("^STALE") then
          stale = stale + 1
          ok(not row.text:find("did not move", 1, true), "command: not the unchanged one")
        end
      end
      eq(stale, 2, "command: a STALE row for each")
    end

    -- ---------------------------------------------------------- the MCP tool
    do
      local protocol = require("docmap.mcp.protocol")
      local server = protocol.new(handle, { name = "cl.nvim", out_dir = "docs/map" })
      local res = protocol.dispatch(
        server,
        vim.json.encode({
          jsonrpc = "2.0",
          id = 1,
          method = "tools/call",
          params = { name = "docmap_checklist", arguments = { state = "all" } },
        })
      )
      local view = vim.json.decode(vim.json.decode(assert(res)).result.content[1].text)
      eq(view.available, true, "mcp: available")
      for _, item in ipairs(view.items) do
        eq(item.state, WANT[item.text], "mcp: " .. item.text)
      end
    end

    -- ---------------------------------------------------------- the reader
    local dates = checklist.parse_history(
      "\0302025-01-01\0\nlua/a b.lua\0lua/c.lua\0\0302024-01-01\0\nlua/c.lua\0"
    )
    eq(#dates["lua/c.lua"], 2, "parse_history: NUL ends a path")
    eq(dates["lua/a b.lua"][1], "2025-01-01", "parse_history: a blank does not")

    docmap.uninstall(handle)
    vim.fn.delete(repo, "rf")
  end)
end
