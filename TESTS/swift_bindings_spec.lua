-- TESTS/swift_bindings_spec.lua — Swift bindings, subscripts and extensions.
--
-- What `if let`, `guard let`, `for` and `case let` bind is a value; `items[0]` is no call; an extension may have a
-- superclass declared elsewhere, so a member of it wins over a top-level function of the same name.

return function(H)
  local eq = H.eq

  -- `language.add` returns nil for a missing parser and does not raise; CI builds none for Swift.
  local ran, added = pcall(vim.treesitter.language.add, "swift")
  if not (ran and added) then
    print("n/a  swift_bindings: swift parser not installed")
    return
  end

  local root = vim.fn.tempname():gsub("\\", "/")
  vim.fn.mkdir(root, "p")
  local function write(name, lines)
    vim.fn.writefile(lines, root .. "/" .. name)
  end
  write("App.swift", {
    "class App {",
    "  func run(maybe: (() -> Void)?, list: [() -> Void]) {",
    "    if let done = maybe { done() }",
    "    guard let other = maybe else { return }",
    "    other()",
    "    for job in list { job() }",
    "    switch maybe {",
    "    case .some(let act): act()",
    "    default: break",
    "    }",
    "    _ = items[0]",
    "    plain()",
    "  }",
    "}",
    "",
    "extension Screen {",
    "  func show() {",
    "    present()",
    "  }",
    "}",
  })
  write("Base.swift", { "class Base {", "  func present() {}", "}" })
  write("Util.swift", {
    "func done() {}",
    "func other() {}",
    "func job() {}",
    "func act() {}",
    "func items() {}",
    "func present() {}",
    "func plain() {}",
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
    "App.run -> ./Util.swift#plain",
    "swift_bindings: only the call of the top-level function"
  )
end
