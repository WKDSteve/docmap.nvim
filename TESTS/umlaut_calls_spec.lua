-- TESTS/umlaut_calls_spec.lua — non-ASCII names in Java.
--
-- A package name is taken whole: `de.müller` and `de.münchen` are two packages, not two halves of `de.m`. A class
-- with an umlaut is found like any other.

return function(H)
  local eq = H.eq

  local ran_add, added = pcall(vim.treesitter.language.add, "java")
  if not (ran_add and added) then
    H.no_parser("java", "umlaut_calls")
    return
  end

  local root = vim.fn.tempname():gsub("\\", "/")
  vim.fn.mkdir(root, "p")
  local function write(name, lines)
    vim.fn.writefile(lines, root .. "/" .. name)
  end
  write("App.java", {
    "package de.müller;",
    "",
    "class App {",
    "  void run() { Über.tu(); Tool.use(); }",
    "}",
  })
  write("Über.java", { "package de.müller;", "", "class Über { static void tu() {} }" })
  write("Tool.java", { "package de.münchen;", "", "class Tool { static void use() {} }" })

  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)
  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      found[#found + 1] = ("%s -> %s#%s"):format(e.from_fn, e.to, e.to_fn)
    end
  end
  table.sort(found)
  local module = ir.nodes["./App.java"].module
  vim.fn.delete(root, "rf")

  eq(module, "de.müller.App", "umlaut_calls: the whole package name")
  eq(
    table.concat(found, "\n"),
    "App.run -> ./Über.java#Über.tu",
    "umlaut_calls: the class of the same package, none of another"
  )
end
