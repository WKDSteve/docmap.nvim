-- TESTS/page_tree_rows_spec.lua — the function rows of the Tree are built when something first shows them.
--
-- They sit behind closed groups, and on a map of thousands of files they were three quarters of the elements the page
-- made at load. Everything that opens a group (its own click, the keyboard, an address with `&fn=`, "Expand all", the
-- filter) has to build them first, and a row built late must be the row built early. TESTS/browser/tree_rows_check.js
-- runs the whole script of a rendered page in `node`, on a stand-in for the DOM, and compares function by function
-- with the payload (skipped without `node`).
-- @cache-inputs TESTS/browser/ lua/docmap/

return function(H)
  local ok = H.ok
  if vim.fn.executable("node") == 0 then
    print("n/a  tree rows: no node on PATH")
    return
  end
  local root = (vim.fn.getcwd():gsub("\\", "/"))
  local docmap = require("docmap")

  -- Two Lua nodes with several functions: with and without a summary, with inline code, with characters that are
  -- markup. The JavaScript file is there for the language legend.
  local tree = (vim.fn.tempname():gsub("\\", "/"))
  vim.fn.mkdir(tree .. "/lua/app", "p")
  vim.fn.mkdir(tree .. "/src", "p")
  H.write(tree .. "/lua/app/init.lua", {
    "---@module 'app'",
    "--- The entry.",
    "local M = {}",
    "---Start with `opts` & go.",
    "---@param opts table",
    "function M.setup(opts) return opts end",
    "function M.bare() end",
    "---Stop.",
    "function M.stop(now, force) return now, force end",
    "return M",
  })
  H.write(tree .. "/lua/app/store.lua", {
    "---@module 'app.store'",
    "--- The store.",
    "local M = {}",
    '---Read <b>one</b> "value".',
    "---@param key string",
    "function M.get(key) return key end",
    "---Write one value.",
    "function M.put(key, value) return key, value end",
    "local function sweep() end",
    "sweep()",
    "return M",
  })
  H.write(tree .. "/src/util.js", { "// Helpers.", "export function pad(s) { return s; }" })
  local opts = require("docmap.config").build(tree, { source = { "lua", "src" } })
  local ir, findings = docmap.scan_full(opts)
  local page = vim.fn.tempname() .. ".html"
  local f = assert(io.open(page, "wb"))
  f:write(docmap.render.html(ir, findings, opts))
  f:close()

  local result = vim
    .system(
      { "node", root .. "/TESTS/browser/tree_rows_check.js", page },
      { text = true, timeout = 30000 }
    )
    :wait()
  pcall(os.remove, page)
  vim.fn.delete(tree, "rf")
  local decoded, checks = pcall(vim.json.decode, vim.trim(result.stdout or ""))
  ok(
    result.code == 0 and decoded and #checks > 0,
    "tree rows: the check runs — " .. vim.trim(result.stderr or "")
  )
  for _, c in ipairs(decoded and checks or {}) do
    ok(c[2], "tree rows: " .. c[1] .. (c[2] and "" or " — " .. c[3]))
  end
end
