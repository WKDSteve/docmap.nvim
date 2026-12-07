-- TESTS/browse_traffic_spec.lua — `docmap.core.traffic_join` and the
-- Traffic mode in `docmap.editor.browse.view`.
--
-- Same shape `browse_rules_spec.lua` already established for a soft
-- dependency: the pure logic (repo resolution, disk read, entry shaping)
-- runs unconditionally against a hand-fabricated fake `github_stats.digest`
-- module; a real checkout (`$GITHUB_STATS_NVIM_DIR`, `.deps/github_stats.nvim`
-- or a sibling, put on the rtp by `TESTS/minimal_init.lua`; without one that
-- block prints an n/a line) only upgrades a couple of assertions from "the
-- soft dependency degrades correctly" to "the real plugin's own path/stem
-- helpers agree with what this module assumes".
--
-- Unlike `rules_join` (a live call into a running plugin), this reads a
-- JSON file straight off disk — the digest github_stats.nvim already wrote
-- — so the fake module here only has to answer `digest_file`/`file_stem`/
-- `digest_dir`, and the fixture itself is written with `lib.nvim.fs.json`.

return function(H)
  local eq, ok = H.eq, H.ok
  local fs_json = require("lib.nvim.fs.json")
  local traffic_join = require("docmap.core.traffic_join")
  local view = require("docmap.editor.browse.view")

  ---@return Docmap.IR
  local function fake_ir()
    return { order = {}, nodes = {}, edges = {} }
  end

  ---@param repo string
  ---@return string
  local function stem_of(repo)
    return (repo:gsub("[/_]", "_"))
  end

  ---Fabricate `github_stats.digest` at `package.loaded["github_stats.digest"]`
  ---and, unless `skip_write` is true, write `digest` to disk at the path the
  ---fake module's own `digest_file(repo)` reports — a real JSON round-trip
  ---through `lib.nvim.fs.json`, not an in-memory stub of the read itself.
  ---@param dir string
  ---@param digest table?
  ---@param skip_write boolean?
  ---@return fun() restore
  local function stub_digest_module(dir, digest, skip_write)
    local previous = package.loaded["github_stats.digest"]
    package.loaded["github_stats.digest"] = {
      digest_dir = function()
        return dir
      end,
      file_stem = function(repo)
        return stem_of(repo)
      end,
      digest_file = function(repo)
        return dir .. "/digest/" .. stem_of(repo) .. ".json"
      end,
    }
    if digest and not skip_write then
      vim.fn.mkdir(dir .. "/digest", "p")
      local ok_write, err =
        fs_json.write(dir .. "/digest/" .. stem_of(digest.repo) .. ".json", digest)
      assert(ok_write, err)
    end
    return function()
      package.loaded["github_stats.digest"] = previous
    end
  end

  ---@return table
  local function fake_digest(repo)
    return {
      schema = 1,
      repo = repo or "me/demo",
      generated = "2026-09-25T10:00:00Z",
      fetched = "2026-09-25T09:30:00Z",
      span = { from = "2026-07-01", to = "2026-09-24" },
      views = {
        d7 = { count = 12, uniques = 5 },
        d30 = { count = 40, uniques = 18 },
        d90 = { count = 120, uniques = 55 },
        trend = 12.5,
      },
      clones = {
        d7 = { count = 3, uniques = 2 },
        d30 = { count = 10, uniques = 6 },
        d90 = { count = 22, uniques = 14 },
      },
      daily = { views = {}, clones = {} },
      referrers = {
        { referrer = "google.com", count = 42, uniques = 30 },
      },
      paths = {
        { path = "/me/demo/blob/main/README.md", title = "README.md", count = 120, uniques = 80 },
      },
    }
  end

  -- traffic_join.repo: explicit override wins, no fallback guessing beyond
  -- the git remote (no root at all -> nil; a root with no derivable remote
  -- -> nil, never an error).
  do
    eq(
      traffic_join.repo({ traffic = { repo = "over/ridden" } }),
      "over/ridden",
      "repo: opts.traffic.repo, verbatim"
    )
    eq(traffic_join.repo({}), nil, "repo: nil with no root and no override")

    local non_repo_dir = vim.fn.tempname()
    vim.fn.mkdir(non_repo_dir, "p")
    eq(
      traffic_join.repo({ root = non_repo_dir }),
      nil,
      "repo: nil when root has no git remote -- never an error"
    )
  end

  -- traffic_join.load: nil, not an error, when github_stats.nvim is not on
  -- the rtp at all (the ordinary case for most projects most of the time).
  do
    local previous = package.loaded["github_stats.digest"]
    package.loaded["github_stats.digest"] = nil
    -- Make the require fail even when a real github_stats.nvim is on the rtp
    -- (TESTS/minimal_init.lua puts one there when it finds it).
    package.preload["github_stats.digest"] = function()
      error("synthetic: github_stats.nvim not installed", 0)
    end
    local loaded = traffic_join.load("me/demo", {})
    package.preload["github_stats.digest"] = nil
    package.loaded["github_stats.digest"] = previous
    eq(loaded, nil, "load: nil when github_stats.nvim is absent")
  end

  -- traffic_join.load: the fixture, read back whole, through the default
  -- (unoverridden) digest_dir path.
  do
    local dir = vim.fn.tempname()
    local digest = fake_digest("me/demo")
    local restore = stub_digest_module(dir, digest)
    local loaded = traffic_join.load("me/demo", {})
    restore()

    ok(loaded ~= nil, "load: the fixture round-trips through disk")
    if loaded then
      eq(loaded.repo, "me/demo", "load: repo carried through")
      eq(loaded.views.d7.count, 12, "load: a nested numeric field survives the JSON round-trip")
      eq(#loaded.referrers, 1, "load: referrers carried through")
      eq(#loaded.paths, 1, "load: paths carried through")
    end
  end

  -- traffic_join.load: a schema newer than this module understands is
  -- refused, not guessed at.
  do
    local dir = vim.fn.tempname()
    local digest = fake_digest("me/demo")
    digest.schema = 2
    local restore = stub_digest_module(dir, digest)
    local loaded = traffic_join.load("me/demo", {})
    restore()
    eq(loaded, nil, "load: a newer schema is refused")
  end

  -- traffic_join.load: a digest file whose own `repo` field names a
  -- different repository -- the sanitizer is not injective (DIGEST.md), so
  -- this is "not tracked", never the wrong repository's traffic shown as
  -- the one asked for.
  do
    local dir = vim.fn.tempname()
    local digest = fake_digest("someone/else")
    local restore = stub_digest_module(dir, digest)
    -- Written under "someone/else"'s stem; ask for "me/demo", whose stem the
    -- fake `digest_file` computes independently -- a real mismatch, not a
    -- missing file.
    vim.fn.mkdir(dir .. "/digest", "p")
    fs_json.write(dir .. "/digest/" .. stem_of("me/demo") .. ".json", digest)
    local loaded = traffic_join.load("me/demo", {})
    restore()
    eq(loaded, nil, "load: a repo field mismatch reads as not tracked")
  end

  -- traffic_join.load: opts.traffic.digest_dir overrides the probed
  -- module's own digest_dir(), honored by rebuilding the same digest/<stem>
  -- path under the override.
  do
    local default_dir = vim.fn.tempname()
    local override_dir = vim.fn.tempname()
    local digest = fake_digest("me/demo")
    -- The fake module's digest_dir() answers with `default_dir`; nothing is
    -- ever written there -- only `override_dir` holds the fixture, so a
    -- read that ignored the override would find nothing.
    local restore = stub_digest_module(default_dir, nil, true)
    vim.fn.mkdir(override_dir .. "/digest", "p")
    fs_json.write(override_dir .. "/digest/" .. stem_of("me/demo") .. ".json", digest)
    local loaded = traffic_join.load("me/demo", { traffic = { digest_dir = override_dir } })
    restore()
    ok(loaded ~= nil, "load: the override digest_dir is honored")
    if loaded then
      eq(loaded.repo, "me/demo", "load: repo read from the overridden location")
    end
  end

  -- traffic_join.load: a digest that is there but refused says why (a newer schema, an oversized file), and the
  -- Traffic list shows that reason instead of "install github_stats.nvim / run :GithubStats fetch".
  do
    local dir = vim.fn.tempname()
    local digest = fake_digest("me/demo")
    digest.schema = 99
    local restore = stub_digest_module(dir, digest)
    local loaded, refused = traffic_join.load("me/demo", {})
    local entries =
      view.entries(fake_ir(), { mode = "traffic", opts = { traffic = { repo = "me/demo" } } })
    restore()
    eq(loaded, nil, "load: schema 99 is refused")
    ok(
      type(refused) == "string" and refused:find("schema 99", 1, true) ~= nil,
      "load: the refusal names the schema: " .. tostring(refused)
    )
    eq(#entries, 1, "traffic mode: one message for a refused digest")
    ok(
      entries[1].label:find("refused", 1, true) ~= nil
        and entries[1].label:find(":GithubStats fetch", 1, true) == nil,
      "traffic mode: the message says refused, not 'run a fetch': " .. entries[1].label
    )
    local detail = table.concat(view.detail(fake_ir(), { mode = "traffic" }, entries[1]), " ")
    ok(detail:find("schema 99", 1, true) ~= nil, "traffic mode: the detail says why: " .. detail)

    local big_dir = vim.fn.tempname()
    local restore_big = stub_digest_module(big_dir, nil, true)
    vim.fn.mkdir(big_dir .. "/digest", "p")
    local file = assert(io.open(big_dir .. "/digest/" .. stem_of("me/demo") .. ".json", "wb"))
    file:write(string.rep(" ", 3 * 1024 * 1024))
    file:close()
    local big, big_refused = traffic_join.load("me/demo", {})
    restore_big()
    eq(big, nil, "load: a 3 MiB digest is refused")
    ok(
      type(big_refused) == "string" and big_refused:find("too large", 1, true) ~= nil,
      "load: the refusal says too large: " .. tostring(big_refused)
    )
  end

  -- traffic_join.load: a hostile digest is read as one the views can show -- a referrer with a line break or an
  -- escape becomes one line, a count that is no number becomes 0, a missing metric has its windows, an entry with
  -- no name is left out -- and the list and the detail of every row render without an error.
  do
    local dir = vim.fn.tempname()
    local digest = fake_digest("me/demo")
    digest.clones = nil
    digest.fetched, digest.generated = nil, nil
    digest.referrers = {
      { referrer = "two\nlines\27[31m", count = "7", uniques = -1 },
      { count = 3 },
      "not a table",
    }
    digest.paths = { { path = "../../etc/passwd", title = { "x" }, count = { 1 }, uniques = -5 } }
    local restore = stub_digest_module(dir, digest)
    local loaded = traffic_join.load("me/demo", {})
    local ir = fake_ir()
    local st = { mode = "traffic", opts = { traffic = { repo = "me/demo" } } }
    local entries = view.entries(ir, st)
    restore()
    ok(loaded ~= nil, "load: the hostile digest is read")
    if loaded then
      eq(#loaded.referrers, 1, "load: referrers without a name are left out")
      eq(
        loaded.referrers[1].referrer:find("[%c]"),
        nil,
        "load: no control character left in a referrer"
      )
      eq(loaded.referrers[1].count, 0, "load: a count that is a string is 0")
      eq(loaded.clones.d7.count, 0, "load: a missing metric has its windows")
      eq(loaded.paths[1].count, 0, "load: a count that is a table is 0")
      eq(loaded.paths[1].title, nil, "load: a title that is no string is dropped")
    end
    for _, e in ipairs(entries) do
      eq(e.label:find("\n", 1, true), nil, "traffic mode: no line break in a label")
      local okd, lines = pcall(view.detail, ir, st, e)
      ok(okd, "traffic mode: the detail renders: " .. tostring(lines))
    end
  end

  -- traffic_join.load: step 2 of DIGEST.md's chain -- `root.json` at the default place names a `digest_dir` that
  -- the probed module does not know (its setup() did not run here, so `digest_dir()` answers the default).
  do
    local default_dir = vim.fn.tempname()
    local moved_dir = vim.fn.tempname()
    local restore = stub_digest_module(default_dir, nil, true)
    package.loaded["github_stats.digest"].root_path = function()
      return default_dir .. "/root.json"
    end
    vim.fn.mkdir(default_dir, "p")
    fs_json.write(default_dir .. "/root.json", {
      schema = 1,
      digest_dir = moved_dir,
      repos = { ["me/demo"] = stem_of("me/demo") },
    })
    vim.fn.mkdir(moved_dir .. "/digest", "p")
    fs_json.write(moved_dir .. "/digest/" .. stem_of("me/demo") .. ".json", fake_digest("me/demo"))
    local loaded = traffic_join.load("me/demo", {})

    -- A stem that would leave the digest folder is not followed, even with a valid digest where it points.
    fs_json.write(moved_dir .. "/outside.json", fake_digest("me/demo"))
    fs_json.write(default_dir .. "/root.json", {
      schema = 1,
      digest_dir = moved_dir,
      repos = { ["me/demo"] = "../outside" },
    })
    os.remove(moved_dir .. "/digest/" .. stem_of("me/demo") .. ".json")
    local escaped = traffic_join.load("me/demo", {})
    restore()
    ok(loaded ~= nil and loaded.repo == "me/demo", "load: root.json's digest_dir is followed")
    eq(escaped, nil, "load: a stem with a path in root.json is not followed")
  end

  -- root.json names only an absolute, local digest_dir and a plain stem (docmap-desktop's rule): a relative one
  -- would resolve against the working directory, the open project.
  do
    local default_dir = vim.fn.tempname()
    local project = vim.fn.tempname()
    local restore = stub_digest_module(default_dir, nil, true)
    package.loaded["github_stats.digest"].root_path = function()
      return default_dir .. "/root.json"
    end
    vim.fn.mkdir(default_dir, "p")
    fs_json.write(default_dir .. "/root.json", {
      schema = 1,
      digest_dir = "planted",
      repos = { ["me/demo"] = stem_of("me/demo") },
    })
    vim.fn.mkdir(project .. "/planted/digest", "p")
    fs_json.write(
      project .. "/planted/digest/" .. stem_of("me/demo") .. ".json",
      fake_digest("me/demo")
    )
    local cwd = vim.fn.getcwd()
    vim.fn.chdir(project)
    local planted = traffic_join.load("me/demo", {})
    vim.fn.chdir(cwd)
    restore()
    eq(planted, nil, "load: a relative digest_dir in root.json is not followed into the project")

    local function listed(dir, stem)
      return traffic_join.listed_file(
        { digest_dir = dir, repos = { ["me/demo"] = stem } },
        "me/demo"
      )
    end
    eq(
      listed("C:/d", "me_demo"),
      "C:/d/digest/me_demo.json",
      "listed_file: a drive path is followed"
    )
    eq(
      listed("/home/me/d/", "me_demo"),
      "/home/me/d/digest/me_demo.json",
      "listed_file: a POSIX path is followed"
    )
    eq(listed("d", "me_demo"), nil, "listed_file: a relative digest_dir is not")
    eq(listed("//host/share", "me_demo"), nil, "listed_file: a //host path is not")
    eq(listed([[\\host\share]], "me_demo"), nil, "listed_file: a UNC path is not")
    eq(listed("C:/d", "CON"), nil, "listed_file: a device name as the stem is not")
    eq(
      listed("C:/d", "lpt1.x"),
      nil,
      "listed_file: ... with an extension and in lower case neither"
    )
    eq(listed("C:/d", "../x"), nil, "listed_file: a stem with a path is not")
  end

  -- normalize: a count beyond any real traffic saturates instead of wrapping when printed, and a long text is cut
  -- before a UTF-8 character, not inside it.
  do
    local d = traffic_join.normalize({
      schema = 1,
      repo = "me/demo",
      views = { d7 = { count = 1e300, uniques = 2 ^ 70 } },
      referrers = { { referrer = string.rep("a", 199) .. "ä" .. "tail", count = 1 } },
    })
    local label = ("%d %d"):format(d.views.d7.count, d.views.d7.uniques)
    ok(
      not label:find("-", 1, true),
      "normalize: a huge count prints as a large positive number: " .. label
    )
    local name = d.referrers[1].referrer
    eq(#name, 199, "normalize: the cut stops before the two-byte character")
    ok(
      vim.fn.strchars(name) == #name and name:find("[\128-\255]") == nil,
      "normalize: no half character left"
    )
  end

  -- Traffic mode, no repository resolved at all: an explicit message, not an
  -- empty list or an error -- the same posture Rules takes for no gate.
  do
    local ir = fake_ir()
    local entries = view.entries(ir, { mode = "traffic", opts = {} })
    eq(#entries, 1, "traffic mode: one message entry with no repository resolved")
    eq(entries[1].kind, "message", "traffic mode: ... and it says so")
  end

  -- Traffic mode, a repository resolved but github_stats.nvim absent: same
  -- "no data" message shape, never a fabricated empty digest.
  do
    local previous = package.loaded["github_stats.digest"]
    package.loaded["github_stats.digest"] = nil
    package.preload["github_stats.digest"] = function()
      error("synthetic: github_stats.nvim not installed", 0)
    end
    local ir = fake_ir()
    local entries =
      view.entries(ir, { mode = "traffic", opts = { traffic = { repo = "me/demo" } } })
    package.preload["github_stats.digest"] = nil
    package.loaded["github_stats.digest"] = previous
    eq(#entries, 1, "traffic mode: one message entry when github_stats.nvim is absent")
    eq(entries[1].kind, "message", "traffic mode: ... never a fabricated digest")
  end

  -- Traffic mode with fake data: two summary rows, one referrer row, one
  -- path row, plus detail and status.
  do
    local dir = vim.fn.tempname()
    local digest = fake_digest("me/demo")
    local restore = stub_digest_module(dir, digest)
    local ir = fake_ir()
    local entries =
      view.entries(ir, { mode = "traffic", opts = { traffic = { repo = "me/demo" } } })
    restore()

    eq(#entries, 4, "traffic mode: 2 summary + 1 referrer + 1 path")
    eq(entries[1].traffic_row.section, "summary", "traffic mode: views summary first")
    eq(entries[1].traffic_row.metric, "views", "traffic mode: ... and it is the views metric")
    eq(entries[2].traffic_row.metric, "clones", "traffic mode: clones summary second")
    eq(entries[3].traffic_row.section, "referrer", "traffic mode: referrer row third")
    eq(entries[4].traffic_row.section, "path", "traffic mode: path row fourth")

    ok(entries[1].label:find("d7 12", 1, true) ~= nil, "traffic mode: d7 count in the label")
    ok(
      entries[3].label:find("google.com", 1, true) ~= nil,
      "traffic mode: referrer name in the label"
    )
    ok(entries[4].label:find("README.md", 1, true) ~= nil, "traffic mode: page title in the label")

    local detail = view.detail(ir, { mode = "traffic" }, entries[1])
    ok(
      table.concat(detail, "\n"):find("trend", 1, true) ~= nil,
      "traffic mode detail: trend is shown for a summary row"
    )

    local path_detail = view.detail(ir, { mode = "traffic" }, entries[4])
    ok(
      table.concat(path_detail, "\n"):find("top 10", 1, true) ~= nil,
      "traffic mode detail: a path row is labeled GitHub's top 10, never a file view count"
    )

    local status = view.status(ir, { mode = "traffic", entries = entries, opts = {} })
    ok(status:find("me/demo", 1, true) ~= nil, "traffic mode status: repo shown")
    ok(status:find("views d7 12", 1, true) ~= nil, "traffic mode status: views d7 count shown")
  end

  -- The real end-to-end check: only when a real github_stats.nvim checkout
  -- is reachable. This exercises the actual plugin's own `file_stem`/
  -- `digest_file`/`digest_dir` -- the three functions `traffic_join` calls
  -- through the probe -- agreeing with what this module assumes, without
  -- needing a full fetch/history pipeline (already covered by that
  -- plugin's own TESTS/digest_spec.lua).
  local ok_digest = pcall(require, "github_stats.digest")
  if not ok_digest then
    print(
      "n/a  github_stats.nvim not on the runtimepath (set GITHUB_STATS_NVIM_DIR or clone .deps/github_stats.nvim)"
    )
  else
    local digest_mod = require("github_stats.digest")

    ok(type(digest_mod.digest_dir()) == "string", "digest_dir (real): answers before setup()")

    local stem = digest_mod.file_stem("me/demo")
    ok(type(stem) == "string" and stem ~= "", "file_stem (real): a non-empty stem")
    eq(
      digest_mod.digest_file("me/demo"),
      digest_mod.digest_dir() .. "/digest/" .. stem .. ".json",
      "digest_file (real): matches digest_dir()/digest/<stem>.json, the path traffic_join assumes"
    )
  end
end
