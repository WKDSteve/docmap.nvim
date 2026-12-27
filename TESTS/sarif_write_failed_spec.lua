-- luacheck: ignore 122 (the specs stand in for io.open and the console)
-- TESTS/sarif_write_failed_spec.lua -- `--sarif=<file>` says "wrote" only for a report that is on the disk. The
-- full disk and the console are stood in for.

return function(H)
  local ok = H.ok
  local cli = require("docmap.core.cli")
  local root = (vim.fn.tempname():gsub("\\", "/"))
  H.write(root .. "/lua/x/a.lua", { "---@module 'x.a'", "--- A.", "return {}" })
  local report = root .. "/drift.sarif"

  local real_open, real_out, real_err = io.open, io.stdout, io.stderr
  for _, where in ipairs({ "write", "close" }) do
    local out, err = {}, {}
    io.stdout = {
      write = function(_, text)
        out[#out + 1] = text
      end,
    }
    io.stderr = {
      write = function(_, text)
        err[#err + 1] = text
      end,
    }
    io.open = function(path, mode)
      if path ~= report then
        return real_open(path, mode)
      end
      return {
        write = function(self)
          if where == "write" then
            return nil, "No space left on device"
          end
          return self
        end,
        close = function()
          if where == "close" then
            return nil, "No space left on device"
          end
          return true
        end,
      }
    end
    local ran, code = pcall(cli.run, { root = root, source = "lua", luals = false }, {
      "--sarif=" .. report,
      "--lenient",
    })
    io.open, io.stdout, io.stderr = real_open, real_out, real_err

    local said_out, said_err = table.concat(out), table.concat(err)
    ok(ran and code == 0, where .. ": the verdict of the run stays: " .. tostring(code))
    ok(
      not said_out:find("drift.sarif", 1, true),
      where .. ": not reported as written: " .. said_out
    )
    ok(
      said_err:find("No space left on device", 1, true),
      where .. ": the failure is said: " .. said_err
    )
  end
  vim.fn.delete(root, "rf")
end
