-- TESTS/page_feature_tables_spec.lua — a GFM table in docs/FEATURES/ is a table in the Features tab, a link a safe one.
--
-- The tab renders the folder's README and the body of a promoted feature itself (`renderFeatureBody`), and a table came
-- out as one paragraph of pipes. This builds a page from real feature files and runs its whole script in `node`
-- (TESTS/browser/feature_tables_check.js, on the stand-in for the DOM), so the parser, the renderer and the page's
-- own markup reader are all in it. Skipped without `node`.
-- @cache-inputs TESTS/browser/ lua/docmap/

return function(H)
  local ok = H.ok
  if vim.fn.executable("node") == 0 then
    print("n/a  feature tables: no node on PATH")
    return
  end
  local root = (vim.fn.getcwd():gsub("\\", "/"))
  local docmap = require("docmap")

  local tree = (vim.fn.tempname():gsub("\\", "/"))
  vim.fn.mkdir(tree .. "/lua/app", "p")
  vim.fn.mkdir(tree .. "/docs/FEATURES", "p")
  H.write(tree .. "/lua/app/init.lua", { "---@module 'app'", "--- The entry.", "return {}" })
  -- One `## <case>` per expectation of the check script.
  H.write(tree .. "/docs/FEATURES/README.md", {
    "# Features",
    "",
    "## links, code and emphasis",
    "",
    "| Page | What it covers |",
    "|---|---|",
    "| [COMMAND.md](COMMAND.md) | The `:File` command, **one** verb |",
    "| plain | text |",
    "",
    "## alignment",
    "",
    "| a | b | c | d |",
    "| --- | :-- | :-: | --: |",
    "| 1 | 2 | 3 | 4 |",
    "",
    "## pipes in cells",
    "",
    "| a | b |",
    "|---|---|",
    "| x \\| y | `p\\|q` |",
    "| `r|s` | t |",
    "| a ` b | c |",
    "",
    "## no outer pipes",
    "",
    "a | b",
    "--- | ---",
    "1 | 2",
    "",
    "## uneven rows",
    "",
    "| a | b |",
    "|---|---|",
    "| 1 |",
    "| 1 | 2 | 3 |",
    "| | 2 |",
    "",
    "## header only",
    "",
    "| a | b |",
    "|---|---|",
    "",
    "## one column",
    "",
    "| a |",
    "|---|",
    "| 1 |",
    "",
    "## escaped",
    "",
    '| <b> | "q" |',
    "|---|---|",
    "| <script>x</script> | a & b |",
    "",
    "## between text",
    "",
    "before it",
    "| a | b |",
    "|---|---|",
    "| 1 | 2 |",
    "- item",
    "",
    "after",
    "",
    "## fenced",
    "",
    "```",
    "| a | b |",
    "|---|---|",
    "| 1 | 2 |",
    "```",
    "",
    "## pipes without a delimiter row",
    "",
    "a | b",
    "c | d",
    "",
    "## a delimiter row that does not fit",
    "",
    "| a | b |",
    "|---|",
    "| 1 | 2 |",
    "",
    "## a rule under a line with a pipe",
    "",
    "a | b",
    "---",
    "",
    "## other Markdown",
    "",
    "one",
    "two",
    "- x",
    "- `y`",
    "",
    "*z*",
    "",
    "## link targets",
    "",
    "[a](https://x.y/z) [b](//x.y) [c](../d.md#e) [f](#g) [h](mailto:i@j.k)",
    "",
    "[l](javascript:void) [m](JavaScript:void) [n](java\tscript:void) [o](data:text/html,p) [q](/r)",
  })
  H.write(tree .. "/docs/FEATURES/CORE.md", {
    "# Core",
    "",
    "Intro.",
    "",
    "| i | j |",
    "|---|---|",
    "| 1 | 2 |",
    "",
    "## Card",
    "",
    "In short:",
    "",
    "| m | n |",
    "|---|---|",
    "| 1 | 2 |",
    "",
    "## Promoted",
    "",
    "Summary.",
    "",
    "- **Tab:** true",
    "",
    "Text.",
    "",
    "| k | v |",
    "|---|---|",
    "| 1 | `2` |",
  })

  local opts = require("docmap.config").build(tree, { source = { "lua" } })
  local ir, findings = docmap.scan_full(opts)
  local page = vim.fn.tempname() .. ".html"
  local f = assert(io.open(page, "wb"))
  f:write(docmap.render.html(ir, findings, opts))
  f:close()

  local result = vim
    .system(
      { "node", root .. "/TESTS/browser/feature_tables_check.js", page },
      { text = true, timeout = 30000 }
    )
    :wait()
  pcall(os.remove, page)
  vim.fn.delete(tree, "rf")
  local decoded, checks = pcall(vim.json.decode, vim.trim(result.stdout or ""))
  ok(
    result.code == 0 and decoded and #checks > 0,
    "feature tables: the check runs — " .. vim.trim(result.stderr or "")
  )
  for _, c in ipairs(decoded and checks or {}) do
    ok(c[2], "feature tables: " .. c[1] .. (c[2] and "" or " — " .. c[3]))
  end
end
