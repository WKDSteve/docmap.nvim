-- TESTS/scan_cache_foreign_files_spec.lua — the clean-up of the scan cache deletes its own entries only:
-- `DOCMAP_SCAN_CACHE` names any folder.

return function(H)
  local ok, eq = H.ok, H.eq
  local cache_mod = require("docmap.core.scan_cache")
  local uv = vim.uv

  local base = (vim.fn.tempname():gsub("\\", "/"))
  local cdir = base .. "/cache"
  local own_env, own_max = vim.env.DOCMAP_SCAN_CACHE, cache_mod.MAX_ENTRIES

  local done, err = pcall(function()
    local foreign = {
      cdir .. "/photos/holiday.txt",
      cdir .. "/ab/notes.txt",
      cdir .. "/cd/" .. ("e"):rep(64) .. ".json",
    }
    for _, file in ipairs(foreign) do
      H.write(file, { "mine" })
      local old = os.time() - 30 * 24 * 60 * 60
      assert(uv.fs_utime(file, old, old))
    end
    H.write(base .. "/a.lua", { "return 1" })
    H.write(base .. "/b.lua", { "return 2" })

    vim.env.DOCMAP_SCAN_CACHE = cdir
    cache_mod.MAX_ENTRIES = 1
    local plain = {
      name = "plain",
      scan_file = function()
        return {}, {}, {}, {}, {}, {}, 1, {}
      end,
    }
    local cache = assert(cache_mod.open({ scan_cache = true, root = base }))
    cache:scan_file(plain, base .. "/a.lua")
    cache:scan_file(plain, base .. "/b.lua")
    eq(cache.stored, 2, "two entries written")
    cache:prune()

    for _, file in ipairs(foreign) do
      ok(uv.fs_stat(file) ~= nil, "not ours, so kept: " .. file)
    end
    -- not `glob`: it takes the `~` of a short Windows path (`RUNNER~1`) for a wildcard and finds nothing
    local left = 0
    for name, kind in vim.fs.dir(cdir, { depth = 2 }) do
      left = left + ((kind == "file" and name:sub(-5) == ".json") and 1 or 0)
    end
    eq(left, 2, "one of our two entries went")
  end)

  cache_mod.MAX_ENTRIES = own_max
  vim.env.DOCMAP_SCAN_CACHE = own_env
  vim.fn.delete(base, "rf")
  ok(done, "scan cache foreign files spec: " .. tostring(err))
end
