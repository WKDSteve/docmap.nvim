-- TESTS/sheets/support/traffic.lua -- the traffic digest of github_stats.nvim for the traffic sheets.
--
-- `find()` looks for a checkout of github_stats.nvim the way TESTS/minimal_init.lua does ($GITHUB_STATS_NVIM_DIR,
-- .deps/, a sibling, $REPOS_DIR/); the sheet's `requires` uses it, so without one the sheet is a reported skip.
-- `use()` puts only that checkout on the runtimepath: not ui.nvim (the dashboard's dependency), and nothing of it is
-- required -- the plugin is "installed, not loaded", as a lazy plugin manager leaves it.
-- `write(digest, opts)` writes a digest the way DIGEST.md describes it: the file under `<digest_dir>/digest/` and
-- `root.json` at the default place (`stdpath("data")/github_stats.nvim`), naming that digest_dir. Nothing of
-- github_stats.nvim runs for it, so the reader has to find the file on its own.

local M = {}

---@return string|nil
function M.find()
  local cwd = vim.fs.normalize(vim.uv.fs_realpath(vim.fn.getcwd()) or vim.fn.getcwd())
  local candidates = {
    vim.env.GITHUB_STATS_NVIM_DIR,
    cwd .. "/.deps/github_stats.nvim",
    vim.fs.dirname(cwd) .. "/github_stats.nvim",
    vim.env.REPOS_DIR and (vim.env.REPOS_DIR .. "/github_stats.nvim") or nil,
  }
  for i = 1, 4 do
    local dir = candidates[i]
    if
      type(dir) == "string"
      and dir ~= ""
      and vim.uv.fs_stat(dir .. "/lua/github_stats/digest.lua")
    then
      return vim.fs.normalize(dir)
    end
  end
  return nil
end

---Put github_stats.nvim on the runtimepath, nothing else, and load nothing of it. Call it while the working
---directory is still the repository (it also remembers this checkout of docmap.nvim for `no_ui`).
---@return string dir
function M.use()
  local dir = assert(M.find(), "github_stats.nvim not found")
  M.ghs = dir
  M.docmap = vim.fs.normalize(vim.uv.fs_realpath(vim.fn.getcwd()) or vim.fn.getcwd())
  vim.opt.runtimepath:append(dir)
  return dir
end

---Read `repo`'s digest in a Neovim of its own with lib.nvim, github_stats.nvim and docmap.nvim only: no ui.nvim
---(this editor has it, docmap's browser needs it). The same data folder, so the same root.json.
---@param repo string
---@return table result of TESTS/sheets/support/traffic_no_ui.lua
function M.no_ui(repo)
  local lib_init =
    assert(vim.api.nvim_get_runtime_file("lua/lib/nvim/init.lua", false)[1], "lib.nvim not found")
  local lib =
    vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fs.normalize(lib_init)))))
  local done = vim
    .system({
      vim.v.progpath,
      "--clean",
      "--headless",
      "-l",
      M.docmap .. "/TESTS/sheets/support/traffic_no_ui.lua",
      M.docmap,
      lib,
      M.ghs,
      repo,
    }, { text = true })
    :wait(30000)
  local ok, result = pcall(vim.json.decode, vim.trim(done.stdout or ""))
  assert(
    ok and type(result) == "table",
    "no_ui: " .. tostring(done.stdout) .. tostring(done.stderr)
  )
  return result
end

---The default place of github_stats.nvim's local files (where root.json always is).
---@return string
function M.default_dir()
  return vim.fs.normalize(vim.fn.stdpath("data")) .. "/github_stats.nvim"
end

---A small, valid digest of `repo` (schema 1), with `extra` fields merged over it.
---@param repo string
---@param extra table|nil
---@return table
function M.digest(repo, extra)
  local d = {
    schema = 1,
    repo = repo,
    generated = "2026-12-01T10:00:00Z",
    fetched = "2026-12-01T09:30:00Z",
    span = { from = "2026-09-01", to = "2026-11-30" },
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
    referrers = { { referrer = "sheet-referrer.example", count = 42, uniques = 30 } },
    paths = {
      { path = "/example/app/blob/main/README.md", title = "README.md", count = 120, uniques = 80 },
    },
  }
  return vim.tbl_extend("force", d, extra or {})
end

---Write `text` as the digest file of `repo` under `digest_dir`, and root.json at the default place naming it.
---@param repo string
---@param digest_dir string
---@param text string the file's bytes (a JSON digest, or anything else)
---@return string path of the digest file
function M.write_raw(repo, digest_dir, text)
  local stem = repo:gsub("/", "_")
  vim.fn.mkdir(digest_dir .. "/digest", "p")
  local path = digest_dir .. "/digest/" .. stem .. ".json"
  local file = assert(io.open(path, "wb"))
  file:write(text)
  file:close()
  vim.fn.mkdir(M.default_dir(), "p")
  local root = assert(io.open(M.default_dir() .. "/root.json", "wb"))
  root:write(vim.json.encode({ schema = 1, digest_dir = digest_dir, repos = { [repo] = stem } }))
  root:close()
  return path
end

---@param repo string
---@param digest_dir string
---@param digest table
---@return string path
function M.write(repo, digest_dir, digest)
  return M.write_raw(repo, digest_dir, vim.json.encode(digest))
end

return M
