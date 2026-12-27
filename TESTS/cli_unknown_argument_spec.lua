-- TESTS/cli_unknown_argument_spec.lua -- an argument the CLI does not know is refused before anything is written: the
-- default run writes the map, so `--chek` overwrote what it was meant to check.

-- luacheck: ignore 122 (the spec stands in for the console, `vim.cmd` and `vim.uv.cwd`)
return function(H)
  local ok, eq = H.ok, H.eq
  local cli = require("docmap.core.cli")

  eq(#cli.unknown_args({
    "--check",
    "--lenient",
    "--full",
    "--report",
    "--json",
    "--report=quicks",
    "--at=a.lua:1",
    "--locale=de",
    "--breaking=HEAD",
    "--sarif=x",
    "--exclude=a",
    "--languages=lua",
  }), 0, "every documented argument is known")
  for _, bad in ipairs({ "--chek", "check", "--breaking", "--sarif", "--json" }) do
    eq(cli.unknown_args({ bad })[1], bad, bad .. " is unknown")
  end

  local root = (vim.fn.tempname():gsub("\\", "/"))
  H.write(root .. "/lua/x/a.lua", { "---@module 'x.a'", "--- A.", "return {}" })
  H.write(root .. "/docs/map/module_map.json", { "committed" })
  local opts = require("docmap.config").build(root, { source = "lua", out_dir = "docs/map" })

  local real_out, real_err = io.stdout, io.stderr
  local err = {}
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
  io.stdout, io.stderr = sink({}), sink(err)
  local ran, code = pcall(cli.run, opts, { "--chek" })
  io.stdout, io.stderr = real_out, real_err
  ok(ran, "cli.run did not raise: " .. tostring(code))
  eq(code, 2, "a refusal")
  ok(table.concat(err):find("--chek", 1, true), "which names the argument")
  eq(
    H.slurp(root .. "/docs/map/module_map.json"):gsub("%s", ""),
    "committed",
    "the map is untouched"
  )

  -- this repository's own wrapper writes `docs/BINDINGS.md` before the CLI runs
  H.write(root .. "/docs/BINDINGS.md", { "old" })
  local script = vim.fn.getcwd():gsub("\\", "/") .. "/scripts/gen_map.lua"
  local real_cwd, real_cmd, real_arg, real_run = vim.uv.cwd, vim.cmd, _G.arg, cli.run
  local real_ui, real_docs =
    package.loaded["ui.contextmenu"], package.loaded["docmap.bindings.docs"]
  local rtp = vim.o.runtimepath
  package.loaded["ui.contextmenu"] = {}
  package.loaded["docmap.bindings.docs"] = {
    render = function()
      return "new"
    end,
  }
  vim.uv.cwd = function()
    return root
  end
  vim.cmd = function() end
  cli.run = function()
    return 2
  end
  _G.arg = { "--chek" }
  local loaded, why = pcall(dofile, script)
  vim.uv.cwd, vim.cmd, _G.arg, cli.run = real_cwd, real_cmd, real_arg, real_run
  package.loaded["ui.contextmenu"], package.loaded["docmap.bindings.docs"] = real_ui, real_docs
  vim.o.runtimepath = rtp
  ok(loaded, "gen_map.lua ran: " .. tostring(why))
  eq(H.slurp(root .. "/docs/BINDINGS.md"):gsub("%s", ""), "old", "BINDINGS.md is untouched")
  vim.fn.delete(root, "rf")
end
