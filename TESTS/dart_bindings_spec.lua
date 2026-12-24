-- TESTS/dart_bindings_spec.lua — Dart names that are values, and a prefixed import without `unpack`.
--
-- What `for`, `catch` and a pattern bind, and a local function, shadow the top-level functions of the same name.

return function(H)
  local eq = H.eq

  -- `language.add` returns nil for a missing parser and does not raise; CI builds none for Dart.
  local checked, added = pcall(vim.treesitter.language.add, "dart")
  if not (checked and added) then
    print("n/a  dart_bindings: dart parser not installed")
    return
  end

  local root = vim.fn.tempname():gsub("\\", "/")
  vim.fn.mkdir(root, "p")
  local function write(name, lines)
    vim.fn.writefile(lines, root .. "/" .. name)
  end
  write("app.dart", {
    "import 'util.dart';",
    "import 'util.dart' as u;",
    "",
    "void run(List<void Function()> list) {",
    "  for (final job in list) {",
    "    job();",
    "  }",
    "  try {",
    "  } catch (err, trace) {",
    "    err();",
    "    trace();",
    "  }",
    "  var (first, second) = pair;",
    "  first();",
    "  if (list case [final head]) {",
    "    head();",
    "  }",
    "  void local() {}",
    "  local();",
    "  u.plain();",
    "}",
  })
  write("util.dart", {
    "void job() {}",
    "void err() {}",
    "void trace() {}",
    "void first() {}",
    "void head() {}",
    "void local() {}",
    "void plain() {}",
  })

  -- The standalone build runs under a PUC Lua without the global `unpack`: the backend, loaded once more with an
  -- environment that lacks it, must still read a prefixed import.
  local registry = require("docmap.core.lang_registry")
  local original = registry.get("dart")
  local file = vim.api.nvim_get_runtime_file("lua/docmap/core/lang/dart.lua", false)[1]
  local chunk = setfenv(assert(loadfile(file)), setmetatable({ unpack = false }, { __index = _G }))
  local ran, calls = pcall(function()
    local _, raw = chunk().scan_file(root .. "/app.dart")
    return raw
  end)
  registry.register("dart", original)
  eq(ran, true, "dart_bindings: no global unpack is needed: " .. (ran and "" or tostring(calls)))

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
    "run -> ./util.dart#plain",
    "dart_bindings: only the call of the imported function"
  )
end
