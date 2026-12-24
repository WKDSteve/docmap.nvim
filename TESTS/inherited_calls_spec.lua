-- TESTS/inherited_calls_spec.lua — a bare call a base class (or a receiver) may answer.
--
-- In Kotlin a member, inherited ones included, wins over a top-level function, so `log()` in a class that extends
-- `Base` is not the top-level `log` when some class declares a `log`. The same holds for the receiver of an extension
-- function. A name no class declares still reaches the top-level function.

return function(H)
  local eq = H.eq

  -- `language.add` returns nil for a missing parser and does not raise; CI builds none for Kotlin.
  local ran, added = pcall(vim.treesitter.language.add, "kotlin")
  if not (ran and added) then
    print("n/a  inherited_calls: kotlin parser not installed")
    return
  end

  local root = vim.fn.tempname():gsub("\\", "/")
  vim.fn.mkdir(root, "p")
  local function write(name, lines)
    vim.fn.writefile(lines, root .. "/" .. name)
  end
  write("App.kt", {
    "package a",
    "",
    "class Service : Base() {",
    "  fun run() {",
    '    log("x")',
    "    helper()",
    "  }",
    "}",
    "",
    "fun Service.extra() {",
    "  stop()",
    "}",
    "",
    "fun plain() {",
    '  log("x")',
    "}",
    "",
    "class Host {",
    "  fun go() {}",
    "  fun Base.member() {",
    "    this.go()",
    "  }",
    "}",
  })
  write("Base.kt", {
    "package a",
    "",
    "open class Base {",
    "  fun log(m: String) {}",
    "  fun stop() {}",
    "}",
  })
  write("Util.kt", {
    "package a",
    "",
    "fun log(m: String) {}",
    "fun stop() {}",
    "fun helper() {}",
  })

  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)
  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      found[#found + 1] = ("%s -> %s#%s"):format(e.from_fn, e.to, e.to_fn)
    end
  end
  table.sort(found)
  vim.fn.delete(root, "rf")

  eq(
    table.concat(found, "\n"),
    "Service.run -> ./Util.kt#helper\nplain -> ./Util.kt#log",
    "inherited_calls: only the calls no member can answer"
  )
end
