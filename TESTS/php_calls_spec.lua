-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/php_calls_spec.lua — PHP call edges over a whole tree.
--
-- The fixture's edges are counted by hand: `$this`, `self`, `static`, `use`
-- aliases, `use function`, qualified names, `new`, the namespace and then the
-- global one for a function. No call on a value, no `parent`, no inherited
-- method, nothing from a package outside the tree.

return function(H)
  local eq, ok = H.eq, H.ok

  local explicit = os.getenv("DOCMAP_PHP_PARSER")
  local ok_add, has_parser
  if explicit and explicit ~= "" then
    ok_add, has_parser = pcall(vim.treesitter.language.add, "php", { path = explicit })
  else
    ok_add, has_parser = pcall(vim.treesitter.language.add, "php")
  end

  local backend = require("docmap.core.lang_registry").get("php")
  eq(backend.emits_calls, true, "php: this backend returns call sites")

  if not (ok_add and has_parser) then
    H.no_parser("php", "php_calls")
    return
  end

  local root = (vim.fn.getcwd():gsub("\\", "/")) .. "/TESTS/fixtures/phpcalls"
  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)

  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      eq(e.confidence, "exact", "php_calls: none of these is a guess")
      found[#found + 1] = ("%s#%s -> %s#%s"):format(e.from, e.from_fn, e.to, e.to_fn)
    end
  end
  table.sort(found)

  local main = "./src/App/Main.php"
  local run = main .. "#Main::run -> "
  local str = "./src/Util/Str.php"
  local want = {
    run .. main .. "#Main::step",
    run .. main .. "#Main::make",
    run .. main .. "#Main::build",
    run .. str .. "#Str::slug",
    run .. str .. "#Str::upper",
    run .. str .. "#Str::lower",
    run .. str .. "#Str::title",
    run .. str .. "#Str::__construct",
    run .. str .. "#pad",
    run .. main .. "#helper",
    run .. "./legacy.php#legacy",
    main .. "#Main::make -> " .. main .. "#Main::__construct",
    str .. "#Str::slug -> " .. str .. "#Str::upper",
    str .. "#Str::upper -> " .. str .. "#pad",
    "./legacy.php#boot_all -> ./legacy.php#legacy",
    "./legacy.php#boot_all -> " .. str .. "#pad",
  }
  table.sort(want)
  eq(table.concat(found, "\n"), table.concat(want, "\n"), "php_calls: the hand-counted edges")
  ok(#found == 16, "php_calls: the count")
end
