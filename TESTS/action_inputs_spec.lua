-- TESTS/action_inputs_spec.lua — the GitHub Action hands its inputs to the engine as they are.
--
-- GitHub writes the value of a `${{ }}` into the text of a `run:` step before the shell reads it, so an input there is
-- read as shell text. The step takes every input from its environment; here it runs with a stand-in for nvim that
-- writes down its arguments.

return function(H)
  local ok, eq = H.ok, H.eq
  local here = vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
  local f = assert(io.open(vim.fs.dirname(here) .. "/action.yml", "rb"))
  local text = f:read("*a"):gsub("\r", "")
  f:close()

  local env_text, body =
    text:match("%- name: Check the map\n.-\n      env:\n(.-)\n      run: |\n(.*)$")
  ok(body ~= nil, "the step that checks the map is found")
  body = body or ""

  local dir = vim.fs.normalize(vim.fn.tempname()) .. "-action"
  vim.fn.mkdir(dir .. "/bin", "p")
  local inputs = {
    check = "true",
    lenient = "false",
    sarif = "out/a$(touch ran)`touch ran` it's.sarif",
    exclude = "a b\n$(touch ran)",
    languages = "lua",
  }
  ---What GitHub puts in place of an expression.
  ---@param s string
  ---@return string
  local function filled(s)
    return (
      s:gsub("%${{%s*(.-)%s*}}", function(expr)
        return inputs[expr:match("^inputs%.(%w+)$")] or (expr == "runner.temp" and dir) or ""
      end)
    )
  end

  if vim.fn.has("win32") == 0 and vim.fn.executable("bash") == 1 then
    local nvim = dir .. "/bin/nvim"
    local fh = assert(io.open(nvim, "wb"))
    fh:write('#!/bin/sh\nprintf "%s|" "$@" >seen\n')
    fh:close()
    vim.uv.fs_chmod(nvim, 493)
    local env = { PATH = dir .. "/bin:" .. vim.env.PATH }
    for name, value in ((env_text or "") .. "\n"):gmatch("        ([%w_]+): ([^\n]*)\n") do
      env[name] = filled(value)
    end
    local script = filled((body:gsub("^        ", ""):gsub("\n        ", "\n")))
    local done = vim.system({ "bash", "-c", script }, { cwd = dir, env = env, text = true }):wait()
    eq(done.code, 0, "the step runs: " .. vim.trim(done.stderr or ""))
    eq(vim.uv.fs_stat(dir .. "/ran"), nil, "no input is read as shell text")
    local seen = io.open(dir .. "/seen", "rb")
    local args = seen and seen:read("*a") or ""
    if seen then
      seen:close()
    end
    eq(
      args,
      table.concat({
        "--headless",
        "-l",
        dir .. "/docmap-engine/docmap.nvim/scripts/action_run.lua",
        "--check",
        "--sarif=" .. inputs.sarif,
        "--exclude=a b",
        "--exclude=$(touch ran)",
        "--languages=lua",
        "",
      }, "|"),
      "the engine gets the inputs as they are"
    )
  end
  eq(body:find("${{ inputs", 1, true), nil, "the script of the step names no input")
  vim.fn.delete(dir, "rf")
end
