-- TESTS/nameless_method_calls_spec.lua — a half-written method without a name does not stop the scan.
--
-- `void () {}` records a method named `C.`; the call graph of the whole tree is built all the same.

return function(H)
  local eq = H.eq

  local ran_add, added = pcall(vim.treesitter.language.add, "java")
  if not (ran_add and added) then
    H.no_parser("java", "nameless_method_calls")
    return
  end

  local root = vim.fn.tempname():gsub("\\", "/")
  vim.fn.mkdir(root, "p")
  local function write(name, lines)
    vim.fn.writefile(lines, root .. "/" .. name)
  end
  write("C.java", { "class C {", "  void () {}", "}" })
  write("App.java", { "class App {", "  void run() { step(); }", "  void step() {}", "}" })

  local opts = require("docmap.config").build(root, { source = "." })
  local ran, ir = pcall(require("docmap.core.scan").scan, opts)
  vim.fn.delete(root, "rf")
  eq(ran, true, "nameless_method_calls: the scan finishes: " .. (ran and "" or tostring(ir)))
  if not ran then
    return
  end

  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      found[#found + 1] = ("%s -> %s#%s"):format(e.from_fn, e.to, e.to_fn)
    end
  end
  eq(
    table.concat(found, "\n"),
    "App.run -> ./App.java#App.step",
    "nameless_method_calls: the other file's edges"
  )
end
