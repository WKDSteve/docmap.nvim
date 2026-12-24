-- TESTS/ruby_bindings_spec.lua — Ruby names that are values, not calls of a top-level method.
--
-- What a pattern or a multiple assignment binds, `it` in a block without parameters, and an `attr_reader` of the
-- class all answer a bare name before a top-level method does.

return function(H)
  local eq = H.eq

  local ran_add, added = pcall(vim.treesitter.language.add, "ruby")
  if not (ran_add and added) then
    H.no_parser("ruby", "ruby_bindings")
    return
  end

  local root = vim.fn.tempname():gsub("\\", "/")
  vim.fn.mkdir(root, "p")
  local function write(name, lines)
    vim.fn.writefile(lines, root .. "/" .. name)
  end
  write("app.rb", {
    'require_relative "util"',
    "",
    "class App",
    "  attr_reader :config",
    "",
    "  def run(x)",
    "    case x",
    "    in [first, *others]",
    "      first",
    "      others",
    "    in {name: String => who}",
    "      who",
    "    end",
    "    x => {key:}",
    "    key",
    "    a, *rest = x",
    "    rest",
    "    x.map { it }",
    "    config",
    "    plain",
    "  end",
    "end",
  })
  write("util.rb", {
    "def first; end",
    "def others; end",
    "def who; end",
    "def key; end",
    "def rest; end",
    "def it; end",
    "def config; end",
    "def plain; end",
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
    "App#run -> ./util.rb#plain",
    "ruby_bindings: only the call of the top-level method"
  )
end
