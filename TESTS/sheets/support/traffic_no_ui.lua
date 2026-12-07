-- TESTS/sheets/support/traffic_no_ui.lua -- run as `nvim --clean --headless -l traffic_no_ui.lua <docmap> <lib>
-- <github_stats> <repo>` by the traffic sheet: a Neovim with lib.nvim, github_stats.nvim and docmap.nvim on the
-- runtimepath and nothing else (no ui.nvim, which the dashboard of github_stats.nvim needs). docmap's reader of the
-- digest must still find it. Prints one line of JSON: whether ui.nvim is resolvable, whether the digest was read
-- (its repo), the refusal if any, and which github_stats modules ended up loaded.

local docmap, lib, ghs, repo = arg[1], arg[2], arg[3], arg[4]
for _, dir in ipairs({ docmap, lib, ghs }) do
  vim.opt.runtimepath:append(dir)
end

local ui_found = pcall(require, "ui.kit")
local ok, digest, refused = pcall(function()
  return require("docmap.core.traffic_join").load(repo, {})
end)
local loaded = {}
for name in pairs(package.loaded) do
  if
    name == "github_stats"
    or name:find("^github_stats%.")
    or name == "ui"
    or name:find("^ui%.")
  then
    loaded[#loaded + 1] = name
  end
end
table.sort(loaded)
io.stdout:write(vim.json.encode({
  ui_found = ui_found,
  ok = ok,
  err = not ok and tostring(digest) or vim.NIL,
  repo = ok and type(digest) == "table" and digest.repo or vim.NIL,
  refused = ok and refused or vim.NIL,
  loaded = loaded,
}) .. "\n")
