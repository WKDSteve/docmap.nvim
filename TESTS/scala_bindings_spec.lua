-- TESTS/scala_bindings_spec.lua — a name a Scala pattern or lambda binds is a value, not a top-level function.
--
-- Lambda parameters, `case` patterns, `for` enumerators and tuple `val`s shadow the functions of the same name.

return function(H)
  local eq = H.eq

  local ran_add, added = pcall(vim.treesitter.language.add, "scala")
  if not (ran_add and added) then
    H.no_parser("scala", "scala_bindings")
    return
  end

  local root = vim.fn.tempname():gsub("\\", "/")
  vim.fn.mkdir(root, "p")
  local function write(name, lines)
    vim.fn.writefile(lines, root .. "/" .. name)
  end
  write("App.scala", {
    "package a",
    "",
    "class App {",
    "  def run(xs: List[Int], o: Option[Int]): Unit = {",
    "    xs.foreach(f => f(1))",
    "    xs.foreach((g: Int) => g(1))",
    "    o match {",
    "      case Some(h) => h(2)",
    "      case y @ Some(_) => y()",
    "    }",
    "    for (k <- xs; j = k) { k(3); j(3) }",
    "    val (m, n) = pair",
    "    m(n(1))",
    "    plain()",
    "  }",
    "}",
  })
  write("Util.scala", {
    "package a",
    "",
    "def f(i: Int) = i",
    "def g(i: Int) = i",
    "def h(i: Int) = i",
    "def y() = 1",
    "def k(i: Int) = i",
    "def j(i: Int) = i",
    "def m(i: Int) = i",
    "def n(i: Int) = i",
    "def plain() = 1",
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
    "App.run -> ./Util.scala#plain",
    "scala_bindings: bound names draw no edge"
  )
end
