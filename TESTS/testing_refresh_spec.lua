-- TESTS/testing_refresh_spec.lua -- `scripts/refresh_maps.lua`: which local maps are written again, and that nothing
-- git would see is ever written.

return function(H)
  local ok, eq = H.ok, H.eq
  local refresh = require("docmap.testing.refresh")
  local base = vim.fs.normalize(vim.fn.tempname())

  ---@return table sink
  ---@return fun(): string text
  local function sink()
    local parts = {}
    return {
      write = function(_, s)
        parts[#parts + 1] = s
      end,
      flush = function() end,
    }, function()
      return table.concat(parts)
    end
  end

  ---@param path string
  ---@param text string
  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fd = assert(io.open(path, "wb"))
    fd:write(text)
    fd:close()
  end

  ---@param repo string
  ---@param ... string
  ---@return string
  local function git(repo, ...)
    local argv = { "git", "-c", "user.name=t", "-c", "user.email=t@example.invalid" }
    vim.list_extend(argv, { "-c", "commit.gpgsign=false", "-c", "core.hooksPath=", ... })
    local res = vim.system(argv, { cwd = base .. "/" .. repo, text = true }):wait()
    assert(res.code == 0, res.stderr)
    return vim.trim(res.stdout)
  end

  local MAP = "/docs/map/module_map.json"

  ---A checkout of one module; `map` is the time of its local map relative to now.
  ---@param repo string
  ---@param ignore string
  ---@param map integer|nil
  local function checkout(repo, ignore, map)
    local root = base .. "/" .. repo
    write(root .. "/.gitignore", ignore)
    write(root .. "/lua/x/a.lua", "---@module 'x.a'\n--- A.\nreturn {}\n")
    write(root .. "/lua/y/b.lua", "---@module 'y.b'\n--- B.\nreturn {}\n")
    vim.fn.mkdir(root, "p")
    git(repo, "init", "-q")
    git(repo, "add", ".")
    git(repo, "commit", "-q", "-m", "one")
    if map then
      require("docmap").generate({ root = root, source = "lua/x", title = "My X", luals = false })
      local at = os.time() + map
      assert(vim.uv.fs_utime(root .. MAP, at, at))
    end
  end

  ---@param path string
  ---@return table
  local function meta(path)
    local fd = assert(io.open(path, "rb"))
    local doc = vim.json.decode(fd:read("*a"))
    fd:close()
    return doc.meta
  end

  ---@param ... string
  local function run(...)
    local out, text = sink()
    local err, err_text = sink()
    local code = refresh.main({ "--dir=" .. base, ... }, out, err)
    return code, text(), err_text()
  end

  local passed, problem = pcall(function()
    checkout("old", "docs/map/\n", -5000)
    checkout("current", "docs/map/\n", 5000)
    checkout("nomap", "docs/map/\n")
    checkout("seen", "", nil)
    checkout("committed", "", -5000)
    git("committed", "add", ".")
    git("committed", "commit", "-q", "-m", "map")
    write(base .. "/committed/lua/x/a.lua", "return 1\n")
    git("committed", "commit", "-q", "-a", "-m", "two")
    write(base .. "/nogit/lua/a.lua", "return 1\n")
    write(base .. "/notes/readme.md", "x\n")
    write(base .. "/escape/.docmap.json", '{ "out_dir": "../elsewhere" }')
    write(base .. "/escape/lua/a.lua", "return 1\n")
    git("escape", "init", "-q")

    local before = vim.uv.fs_stat(base .. "/old" .. MAP).mtime.sec
    local code, text = run("--dry-run")
    eq(code, 0, "a dry run ends with 0")
    ok(text:find("write    old: code under", 1, true), "it names the old map: " .. text)
    ok(text:find("1 to write, 1 current, 5 skipped, 0 failed", 1, true), "and counts: " .. text)
    eq(vim.uv.fs_stat(base .. "/old" .. MAP).mtime.sec, before, "and writes nothing")

    local err
    code, text = run()
    eq(code, 0, "a run ends with 0")
    ok(text:find("written  old:", 1, true), "the old map is written: " .. text)
    ok(text:find("current  current:", 1, true), "a current one is left alone")
    ok(text:find("skip     nomap: no map", 1, true), "none is created unasked")
    ok(text:find("skip     seen: git does not ignore", 1, true), "nor one that git would list")
    ok(text:find("skip     committed: its map is committed", 1, true), "nor a committed one")
    ok(text:find("skip     nogit: no git repository", 1, true), "nor one outside git")
    ok(not text:find("notes", 1, true), "a folder without lua/ is not listed")
    ok(vim.uv.fs_stat(base .. "/old" .. MAP).mtime.sec > before, "the file is new")
    eq(meta(base .. "/old" .. MAP).source, "lua/x", "it covers the directories of the old one")
    eq(meta(base .. "/old" .. MAP).title, "My X", "and keeps its title")
    for _, repo in ipairs({ "old", "seen", "nomap" }) do
      eq(git(repo, "status", "--porcelain"), "", repo .. ": git sees no change")
    end
    ok(run() == 0 and select(2, run()):find("0 written, 2 current", 1, true), "then all is current")

    code, text, err = run("--create", "--only=nomap,seen,gone")
    eq(code, 1, "a name that is not there: exit 1")
    ok(err:find("gone is no Lua checkout", 1, true), "...and is named: " .. err)
    ok(
      text:find("written  nomap: no map", 1, true),
      "--create writes where git ignores it: " .. text
    )
    ok(text:find("skip     seen: git does not ignore", 1, true), "...and only there")
    eq(vim.uv.fs_stat(base .. "/seen/docs"), nil, "nothing was made in the other")
    ok(not text:find("old", 1, true), "--only leaves the others out")

    ok(select(2, run("--all", "--only=current")):find("written  current: --all", 1, true), "--all")

    -- what a map says of itself is not trusted: a source outside the checkout is not scanned
    write(base .. "/old" .. MAP, '{"meta":{"source":"../current/lua","title":5},"nodes":[]}')
    assert(vim.uv.fs_utime(base .. "/old" .. MAP, before, before))
    eq(run("--only=old"), 0, "a map with a hostile source is replaced")
    ok(
      not tostring(vim.inspect(meta(base .. "/old" .. MAP).source)):find("..", 1, true),
      "...by one of the checkout itself"
    )

    -- a map that cannot be written is reported, the others are still done
    local docmap = require("docmap")
    local real = docmap.generate
    docmap.generate = function(opts)
      if opts.root:find("/current$") then
        error("disk full\ntraceback", 0)
      end
      return real(opts)
    end
    local called, first, second = pcall(run, "--all", "--only=current,old")
    docmap.generate = real
    ok(called, tostring(first))
    eq(first, 1, "a failure: exit 1")
    ok(second:find("FAILED   current: disk full\n", 1, true), "...with its first line: " .. second)
    ok(second:find("1 written, 0 current, 0 skipped, 1 failed", 1, true), "...and the rest is done")
  end)
  vim.fn.delete(base, "rf")
  if not passed then
    error(problem, 0)
  end

  -- arguments
  for _, case in ipairs({
    { {}, "--dir=<folder> is missing" },
    { { "--dir=" .. base .. "/none" }, "is not a folder" },
    { { "--dir=.", "--nope" }, "unknown argument --nope" },
  }) do
    local err, text = sink()
    eq(refresh.main(case[1], sink(), err), 2, "exit 2: " .. case[2])
    ok(text():find(case[2], 1, true) and text():find("usage:", 1, true), text())
  end
end
