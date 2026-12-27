-- TESTS/literal_walk_spec.lua — the walk over sibling checkouts for consumer maps: a folder called `$NAME` while that
-- variable is set is walked itself, not the folder the variable leads to. With a lib.nvim that has no
-- `fs.literal.dir` the walk still works.

return function(H)
  local eq = H.eq

  local function put(path, lines)
    vim.fn.mkdir(vim.fs.dirname(path, { expand_env = false }), "p")
    vim.fn.writefile(lines, path)
  end

  local consumers = require("docmap.core.consumers")

  -- a map that does not decode counts as unreadable: one here, two in the decoy
  local function seed(folder, side)
    for i = 1, side == "decoy" and 2 or 1 do
      put(folder .. "/" .. side .. i .. "/docs/map/module_map.json", { "not json" })
    end
  end

  local function walk(folder)
    local _, unreadable = consumers.load(folder, folder .. "/self")
    return tostring(unreadable)
  end

  local expected = "1"
  local plain_expected = "1"

  local base = vim.fs.normalize(vim.fn.tempname(), { expand_env = false })
  local literal_dir, decoy, plain = base .. "/$LITWALK_SPEC", base .. "/decoy", base .. "/plain"
  local env, cwd = vim.env.LITWALK_SPEC, vim.uv.cwd()
  local MODULE = "lib.nvim.fs.literal"
  local loaded, preload = package.loaded[MODULE], package.preload[MODULE]
  vim.env.LITWALK_SPEC = "decoy"

  local ok, err = pcall(function()
    seed(literal_dir, "literal")
    seed(decoy, "decoy")
    seed(plain, "plain")
    eq(walk(literal_dir), expected, "a folder named $NAME is walked literally")

    -- a lib.nvim from before `dir`
    local older = vim.tbl_extend("force", {}, require(MODULE))
    older.dir = nil
    package.loaded[MODULE] = older
    eq(walk(plain), plain_expected, "an older lib.nvim: vim.fs.dir")

    -- no such module at all
    package.loaded[MODULE] = nil
    package.preload[MODULE] = function()
      error("module '" .. MODULE .. "' not found")
    end
    eq(walk(plain), plain_expected, "no lib.nvim.fs.literal: vim.fs.dir")
  end)

  package.loaded[MODULE], package.preload[MODULE] = loaded, preload
  vim.env.LITWALK_SPEC = env
  assert(vim.uv.chdir(cwd))
  vim.fn.delete(base, "rf")
  assert(ok, tostring(err))
end
