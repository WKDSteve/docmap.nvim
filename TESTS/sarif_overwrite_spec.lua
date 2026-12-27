-- luacheck: ignore 122 (the specs stand in for the console)
-- TESTS/sarif_overwrite_spec.lua -- `--sarif=<file>` replaces only a report docmap wrote itself; any other file
-- is left as it was and the run ends non-zero, unless `--force` is given.

return function(H)
  local ok = H.ok
  local cli = require("docmap.core.cli")
  local root = (vim.fn.tempname():gsub("\\", "/"))
  H.write(root .. "/lua/x/a.lua", { "---@module 'x.a'", "--- A.", "return {}" })

  local function write(path, text)
    local fd = assert(io.open(path, "wb"))
    fd:write(text)
    fd:close()
  end

  local function read(path)
    local fd = io.open(path, "rb")
    if not fd then
      return nil
    end
    local text = fd:read("*a")
    fd:close()
    return text
  end

  local function run(argv)
    local out, err = {}, {}
    local real_out, real_err = io.stdout, io.stderr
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
    local ran, code = pcall(cli.run, { root = root, source = "lua", luals = false }, argv)
    io.stdout, io.stderr = real_out, real_err
    return ran, code, table.concat(out), table.concat(err)
  end

  local report = root .. "/drift.sarif"
  local function sarif(driver)
    return vim.json.encode({
      version = "2.1.0",
      runs = { { tool = { driver = { name = driver } }, results = {} } },
    })
  end

  local foreign = {
    { "notes", "my notes, not a report\n" },
    { "another tool's report", sarif("eslint") },
    { "json that is no report", '{"runs":[]}' },
    { "a report cut short", '{"$schema":"x","runs":[{"tool":{"driver":{"name":"docmap.nvim"' },
  }
  for _, case in ipairs(foreign) do
    write(report, case[2])
    local ran, code, out, err = run({ "--sarif=" .. report, "--lenient" })
    ok(ran and code == 2, case[1] .. ": refused with exit 2: " .. tostring(code))
    ok(read(report) == case[2], case[1] .. ": the file is as it was")
    ok(err:find("--force", 1, true), case[1] .. ": --force is named: " .. err)
    ok(not out:find("drift.sarif", 1, true), case[1] .. ": not reported as written: " .. out)
  end

  local function replaced(label, before, argv)
    if before then
      write(report, before)
    else
      os.remove(report)
    end
    local ran, code, out, err = run(argv or { "--sarif=" .. report, "--lenient" })
    ok(ran and code == 0, label .. ": exit 0: " .. tostring(code) .. " " .. err)
    ok((read(report) or ""):find('"docmap.nvim"', 1, true), label .. ": the report is written")
    ok(out:find("drift.sarif", 1, true), label .. ": reported as written: " .. out)
  end

  replaced("no file", nil)
  replaced("its own report", read(report))
  replaced("a report from before the rename", sarif("documentation.nvim"))
  replaced("an empty file", "")
  replaced("--force", "my notes\n", { "--sarif=" .. report, "--lenient", "--force" })

  -- `--check` writes the report too, and refuses the same way.
  run({ "--lenient" })
  write(report, "my notes\n")
  local ran, code = run({ "--check", "--lenient", "--sarif=" .. report })
  ok(ran and code == 2, "--check: refused with exit 2: " .. tostring(code))
  ok(read(report) == "my notes\n", "--check: the file is as it was")

  vim.fn.delete(root, "rf")
end
