-- TESTS/testing_local_map_spec.lua -- the age of a map that is not committed (`docs/map/` in .gitignore).
--
-- Its only date is that of the file. A commit is dated when it is made, so one that arrives later by a pull can be
-- older than the map: the comparison of the two dates alone called such a map fresh.

return function(H)
  local eq = H.eq
  local freshness = require("docmap.testing.freshness")
  local root = vim.fs.normalize(vim.fn.tempname())
  local map = root .. "/docs/map/module_map.json"

  ---@param path string
  ---@param text string
  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fd = assert(io.open(path, "wb"))
    fd:write(text)
    fd:close()
  end

  ---@param when integer Date of the commit and of the reflog entry.
  ---@param ... string
  local function git_at(when, ...)
    local date = ("%d +0000"):format(when)
    local res = vim
      .system({
        "git",
        "-c",
        "user.name=t",
        "-c",
        "user.email=t@example.invalid",
        "-c",
        "commit.gpgsign=false",
        "-c",
        "core.hooksPath=",
        ...,
      }, {
        cwd = root,
        text = true,
        env = { GIT_AUTHOR_DATE = date, GIT_COMMITTER_DATE = date },
      })
      :wait()
    assert(res.code == 0, res.stderr)
    return vim.trim(res.stdout)
  end

  local function assess()
    return freshness.assess(root, "docs/map/module_map.json", map, { source = "lua/p" }, "lua")
  end

  local passed, err = pcall(function()
    local t = 1700000000
    write(root .. "/.gitignore", "docs/map/\n")
    write(root .. "/lua/p/a.lua", "return 1\n")
    git_at(t, "init", "-q")
    git_at(t, "add", ".")
    git_at(t, "commit", "-q", "-m", "one")
    write(map, "{}")
    assert(vim.uv.fs_utime(map, t + 1000, t + 1000))
    local fresh = assess()
    eq(fresh.stale, false, "a local map newer than the last commit is fresh")
    eq(fresh.stale_reason, nil, "...without a reason")

    write(root .. "/lua/p/a.lua", "return 2\n")
    eq(assess().stale, false, "an edit that is not committed does not make it stale")

    -- a commit made before the map was written, that comes in afterwards
    local first = git_at(t, "rev-parse", "HEAD")
    git_at(t + 500, "commit", "-q", "-a", "-m", "two, made elsewhere")
    local second = git_at(t, "rev-parse", "HEAD")
    git_at(t + 600, "reset", "-q", "--hard", first)
    eq(assess().stale, false, "the commit is not here yet")
    git_at(t + 2000, "merge", "-q", "--ff-only", second)
    local pulled = assess()
    eq(pulled.stale, true, "code pulled after the map was written makes it stale")
    eq(
      pulled.stale_reason,
      "code came in after the map was written (a pull or a checkout)",
      "...and says why"
    )

    assert(vim.uv.fs_utime(map, t + 3000, t + 3000))
    eq(assess().stale, false, "a map written after the pull is fresh")

    -- a pull that touches no source
    write(root .. "/README.md", "x\n")
    git_at(t + 3500, "add", "README.md")
    git_at(t + 3500, "commit", "-q", "-m", "docs")
    eq(assess().stale, false, "a commit outside the source does not matter")

    -- a map that was committed once, then taken out of git: the commits about it say nothing of the file on disk
    git_at(t + 4000, "add", "-f", "docs/map/module_map.json")
    git_at(t + 4000, "commit", "-q", "-m", "a committed map")
    local committed = assess()
    eq(committed.commit, git_at(t, "rev-parse", "HEAD"), "a committed map is dated by its commit")
    git_at(t + 4100, "rm", "-q", "--cached", "docs/map/module_map.json")
    git_at(t + 4100, "commit", "-q", "-m", "no longer")
    write(root .. "/lua/p/a.lua", "return 3\n")
    git_at(t + 5000, "commit", "-q", "-a", "-m", "three")
    local old = assess()
    eq(old.stale, true, "the local file is older than the code")
    eq(old.commit, nil, "...and has no commit")
    eq(
      old.stale_reason,
      ("code under lua, lua/p changed in %s after the map was written"):format(
        git_at(t, "rev-parse", "HEAD"):sub(1, 12)
      ),
      "...and the reason names the code"
    )
    assert(vim.uv.fs_utime(map, t + 6000, t + 6000))
    eq(assess().stale, false, "written again, it is fresh")

    vim.fn.delete(root .. "/.git/logs", "rf")
    local unknown = assess()
    eq(unknown.stale, true, "without a reflog the age is unknown, never fresh")
    eq(unknown.stale_reason, "git cannot say which commit the map was written at", "...and says so")
  end)
  vim.fn.delete(root, "rf")
  if not passed then
    error(err, 0)
  end
end
