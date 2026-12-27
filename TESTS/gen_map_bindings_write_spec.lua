-- TESTS/gen_map_bindings_write_spec.lua -- a docs/BINDINGS.md that could not be written in full (a full disk) keeps
-- the old page, is reported, and the run is not a success. The disk is stood in for.

-- luacheck: ignore 122 (the spec stands in for io.open, the console, `vim.cmd` and `vim.uv.cwd`)
return function(H)
  local ok, eq = H.ok, H.eq
  local cli = require("docmap.core.cli")
  local root = (vim.fn.tempname():gsub("\\", "/"))
  H.write(root .. "/docs/BINDINGS.md", { "old" })
  local script = vim.fn.getcwd():gsub("\\", "/") .. "/scripts/gen_map.lua"

  local real_cwd, real_cmd, real_arg, real_run = vim.uv.cwd, vim.cmd, _G.arg, cli.run
  local real_ui, real_docs =
    package.loaded["ui.contextmenu"], package.loaded["docmap.bindings.docs"]
  local real_open, real_out, real_err = io.open, io.stdout, io.stderr
  local rtp = vim.o.runtimepath
  local out, err, command = {}, {}, nil
  local function sink(list)
    return {
      write = function(self, ...)
        for _, part in ipairs({ ... }) do
          list[#list + 1] = tostring(part)
        end
        return self
      end,
    }
  end

  package.loaded["ui.contextmenu"] = {}
  package.loaded["docmap.bindings.docs"] = {
    render = function()
      return "new"
    end,
  }
  vim.uv.cwd = function()
    return root
  end
  vim.cmd = function(line)
    command = line
  end
  cli.run = function()
    return 0
  end
  _G.arg = {}
  -- the disk takes nothing: the file opens, the write fails
  io.open = function(path, mode)
    local fd = real_open(path, mode)
    if not fd or not (mode or ""):find("w", 1, true) then
      return fd
    end
    return {
      write = function()
        return nil, "No space left on device"
      end,
      close = function()
        return fd:close()
      end,
    }
  end
  io.stdout, io.stderr = sink(out), sink(err)
  local loaded, why = pcall(dofile, script)
  io.open, io.stdout, io.stderr = real_open, real_out, real_err
  vim.uv.cwd, vim.cmd, _G.arg, cli.run = real_cwd, real_cmd, real_arg, real_run
  package.loaded["ui.contextmenu"], package.loaded["docmap.bindings.docs"] = real_ui, real_docs
  vim.o.runtimepath = rtp

  ok(loaded, "gen_map.lua ran: " .. tostring(why))
  eq(H.slurp(root .. "/docs/BINDINGS.md"):gsub("%s", ""), "old", "the old page is whole")
  ok(table.concat(err):find("No space left on device", 1, true), "which says why")
  ok(not table.concat(out):find("wrote docs/BINDINGS.md", 1, true), "and claims no write")
  eq(command, "cq 1", "the run is not a success")
  eq(#vim.fn.glob(root .. "/docs/*.tmp", false, true), 0, "no leftover")
  vim.fn.delete(root, "rf")
end
