-- TESTS/blame_route_spec.lua — `/api/blame/<line>?select=<path>`: the commit that last touched one line of a source
-- file of the map, from a real git; and what is refused before git is asked.
-- @cache-inputs lua/docmap/core/api.lua lua/docmap/core/artifact.lua

return function(H)
  local ok, eq = H.ok, H.eq
  if vim.fn.executable("git") == 0 then
    print("n/a  git is not installed")
    return
  end
  local api = require("docmap.core.api")
  local scan = require("docmap.core.scan")

  local root = (vim.fn.tempname():gsub("\\", "/")) .. "-blame"
  local file = root .. "/lua/proj/alpha/init.lua"

  ---@param args string[]
  local function git(args)
    local cmd = {
      "git",
      "-c",
      "user.name=Ada",
      "-c",
      "user.email=ada@example.test",
      "-c",
      "commit.gpgsign=false",
      "-c",
      "core.hooksPath=" .. root .. "/.git/no-hooks",
    }
    vim.list_extend(cmd, args)
    local done = vim.system(cmd, { cwd = root, text = true }):wait(30000)
    eq(done.code, 0, "git " .. table.concat(args, " ") .. ": " .. vim.trim(done.stderr or ""))
    return vim.trim(done.stdout or "")
  end

  local calls = {}
  ---The host's git: the real one, recording what it was asked.
  local function real_git(o, args)
    calls[#calls + 1] = args
    local cmd = { "git" }
    vim.list_extend(cmd, args)
    local proc = vim.system(cmd, { cwd = o.root, text = true }):wait(30000)
    if proc.code ~= 0 then
      return nil, vim.trim(proc.stderr or "git failed")
    end
    return proc.stdout or ""
  end

  local done, err = pcall(function()
    H.write(file, {
      "---@module 'proj.alpha'",
      "--- The first module.",
      "local M = {}",
      "---Adds one.",
      "function M.inc(n)",
      "  return n + 1",
      "end",
      "return M",
    })
    vim.fn.mkdir(root .. "/.git/no-hooks", "p")
    git({ "init", "-q" })
    git({ "add", "." })
    git({ "commit", "-q", "-m", "first: the module" })
    local first = git({ "rev-parse", "HEAD" })
    H.write(file, {
      "---@module 'proj.alpha'",
      "--- The first module.",
      "local M = {}",
      "---Adds one.",
      "function M.inc(n)",
      "  return n + 2",
      "end",
      "return M",
    })
    git({ "commit", "-q", "-a", "-m", "second: it adds two" })
    local second = git({ "rev-parse", "HEAD" })

    -- the map on disk, as the host reads it
    local cfg = require("docmap.config").build(root, {})
    cfg.scan_cache = false
    vim.fn.mkdir(root .. "/docs/map", "p")
    local fd = assert(io.open(root .. "/docs/map/module_map.json", "wb"))
    fd:write(require("docmap").to_json(scan.scan(cfg)))
    fd:close()
    local opts = { root = root, out_dir = "docs/map", git = real_git }

    local function ask(name, path)
      calls = {}
      local res, why = api.answer(name, opts, path)
      return res, why
    end

    -- the line a commit changed, and one it did not
    local res = ask("blame/6", "lua/proj/alpha/init.lua")
    eq(res.available, true, "blame: a line of a source file answers: " .. (res.reason or "?"))
    eq(res.sha, second, "blame: the commit that last touched line 6")
    eq(res.subject, "second: it adds two", "blame: its subject")
    eq(res.author, "Ada", "blame: its author")
    ok(
      res.date:match("^%d%d%d%d%-%d%d%-%d%d$") ~= nil,
      "blame: its date, as a day: " .. tostring(res.date)
    )
    eq(res.short, second:sub(1, 8), "blame: and the short hash")
    eq(
      ask("blame/3", "lua/proj/alpha/init.lua").sha,
      first,
      "blame: a line the second commit left alone"
    )

    -- a line that is not committed
    H.write(file, {
      "---@module 'proj.alpha'",
      "--- The first module.",
      "local M = {}",
      "---Adds one.",
      "function M.inc(n)",
      "  return n + 3",
      "end",
      "return M",
    })
    local fresh = ask("blame/6", "lua/proj/alpha/init.lua")
    eq(fresh.available, false, "blame: an uncommitted line is no commit")
    ok(
      fresh.reason:find("not committed", 1, true) ~= nil,
      "blame: and says why: " .. tostring(fresh.reason)
    )

    -- nothing but a number and a file of the map reaches git
    for _, name in ipairs({
      "blame/0",
      "blame/-1",
      "blame/1.5",
      "blame/1e3",
      "blame/abc",
      "blame/",
      "blame/1/2",
      "blame/ 1",
      "blame/--contents=x",
      "blame/99999999999",
    }) do
      local r, why = ask(name, "lua/proj/alpha/init.lua")
      eq(r, nil, "refused: " .. name)
      ok(type(why) == "string" and why ~= "", "refused with a reason: " .. name)
      eq(#calls, 0, "refused: " .. name .. " did not reach git")
    end
    for _, path in ipairs({
      ".git/config",
      "../outside.lua",
      "lua/proj/alpha/../alpha/init.lua",
      "/etc/passwd",
      "lua/proj/alpha",
      "docs/map/module_map.json",
      "--version",
      "lua/proj/alpha/init.lua ",
    }) do
      local r = ask("blame/1", path)
      eq(r.available, false, "refused path: " .. path)
      eq(#calls, 0, "refused path: " .. path .. " did not reach git")
    end
    eq(ask("blame/1", nil).available, false, "no path is no answer")
    eq(#calls, 0, "no path: nothing reached git")
    eq(
      api.answer("blame/1", { root = root, out_dir = "docs/map" }, "lua/proj/alpha/init.lua").reason,
      "no git access configured",
      "a host without git says so"
    )
    local _, unknown = api.answer("no-such-route", opts, nil)
    ok(unknown:find("blame/<line>", 1, true) ~= nil, "the list of routes names it")

    -- the request git sees is the fixed shape
    ask("blame/3", "lua/proj/alpha/init.lua")
    ok(
      vim.deep_equal(calls[#calls], {
        "--literal-pathspecs",
        "blame",
        "--porcelain",
        "-L3,3",
        "--",
        "lua/proj/alpha/init.lua",
      }),
      "git: the one command"
    )
  end)

  vim.fn.delete(root, "rf")
  ok(done, "blame route spec: " .. tostring(err))
end
