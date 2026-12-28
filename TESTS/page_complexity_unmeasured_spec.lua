-- TESTS/page_complexity_unmeasured_spec.lua — a function of a language without a complexity measure gets no value.
--
-- The Complexity tab showed 1 for it, which reads as "straight-line code". Pages are built from real files (Lua and
-- Python) and their whole script runs in `node` (TESTS/browser/complexity_check.js). Skipped without `node`
-- and without the Python parser: no function of the Python file reaches the page then.
-- @cache-inputs TESTS/browser/ lua/docmap/

return function(H)
  local ok = H.ok
  if vim.fn.executable("node") == 0 then
    print("n/a  complexity without a measure: no node on PATH")
    return
  end
  local ran, has_python = pcall(vim.treesitter.language.add, "python")
  if not (ran and has_python) then
    H.no_parser("python", "complexity without a measure")
    return
  end
  local root = (vim.fn.getcwd():gsub("\\", "/"))
  local docmap = require("docmap")

  ---@param with_lua boolean
  ---@return string page
  local function page_of(with_lua)
    local tree = (vim.fn.tempname():gsub("\\", "/"))
    vim.fn.mkdir(tree .. "/src", "p")
    H.write(tree .. "/src/tool.py", {
      "def branchy(x):",
      '    """Branches."""',
      "    if x:",
      "        for y in x:",
      "            if y:",
      "                return y",
      "    return None",
    })
    if with_lua then
      H.write(tree .. "/src/app.lua", {
        "local M = {}",
        "--- Branches.",
        "function M.branchy(x)",
        "  if x then",
        "    for _, y in ipairs(x) do",
        "      if y then return y end",
        "    end",
        "  end",
        "end",
        "--- Straight.",
        "function M.straight() return 1 end",
        "return M",
      })
    end
    local opts = require("docmap.config").build(tree, { source = { "src" } })
    local ir, findings = docmap.scan_full(opts)
    local page = vim.fn.tempname() .. ".html"
    local f = assert(io.open(page, "wb"))
    f:write(docmap.render.html(ir, findings, opts))
    f:close()
    vim.fn.delete(tree, "rf")
    return page
  end

  local mixed, python = page_of(true), page_of(false)
  local result = vim
    .system(
      { "node", root .. "/TESTS/browser/complexity_check.js", mixed, python },
      { text = true, timeout = 60000 }
    )
    :wait()
  pcall(os.remove, mixed)
  pcall(os.remove, python)
  local decoded, checks = pcall(vim.json.decode, vim.trim(result.stdout or ""))
  ok(
    result.code == 0 and decoded and #checks > 0,
    "complexity: the check runs — " .. vim.trim(result.stderr or ""):sub(1, 400)
  )
  for _, c in ipairs(decoded and checks or {}) do
    ok(c[2], "complexity: " .. c[1] .. (c[2] and "" or " — " .. c[3]))
  end
end
