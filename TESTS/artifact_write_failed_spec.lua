-- luacheck: ignore 122 (the specs stand in for io.open and the console)
-- TESTS/artifact_write_failed_spec.lua -- a map that could not be written in full (a full disk) is an error, not a
-- success, and the map that was there stays as it was. The disk is stood in for.

return function(H)
  local ok, eq = H.ok, H.eq
  local docmap = require("docmap")
  local root = (vim.fn.tempname():gsub("\\", "/"))
  H.write(root .. "/lua/x/a.lua", { "---@module 'x.a'", "--- A.", "return {}" })
  local opts = { root = root, source = "lua", luals = false }
  local ir, findings = docmap.scan_full(opts)
  docmap.write_artifacts(ir, findings, opts)
  local map = root .. "/docs/map/module_map.json"
  local old = H.slurp(map)

  ir.meta.title = "changed"
  local real = io.open

  -- the disk takes nothing: as a full one does, at the write or only at the flush of `close`
  for _, where in ipairs({ "write", "close" }) do
    io.open = function(path, mode)
      if not (mode or ""):find("w", 1, true) then
        return real(path, mode)
      end
      local fd = real(path, mode)
      if not fd then
        return nil
      end
      return {
        write = function(self)
          if where == "write" then
            return nil, "No space left on device"
          end
          return self
        end,
        close = function()
          fd:close()
          if where == "close" then
            return nil, "No space left on device"
          end
          return true
        end,
      }
    end
    local ran, err = pcall(docmap.write_artifacts, ir, findings, opts)
    io.open = real

    ok(not ran, where .. ": a failed write is an error")
    ok(
      tostring(err):find("No space left on device", 1, true),
      where .. ": which says why: " .. tostring(err)
    )
    ok(H.slurp(map) == old, where .. ": the map that was there is whole")
    eq(#vim.fn.glob(root .. "/docs/map/*.tmp", false, true), 0, where .. ": no leftover")
  end

  -- and a working disk takes the new one
  docmap.write_artifacts(ir, findings, opts)
  ok((H.slurp(map) or ""):find('"changed"', 1, true), "the new map is written")
  eq(#vim.fn.glob(root .. "/docs/map/*.tmp", false, true), 0, "no leftover")
  vim.fn.delete(root, "rf")
end
