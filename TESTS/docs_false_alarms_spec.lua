-- TESTS/docs_false_alarms_spec.lua — three shapes `doc-references-missing` reported although the document was right.
--
-- Measured across the fleet (2026-11-29): a filename the plugin ships (`casedesk.html`), a member re-exported from
-- a require (`M.fences = require(...)`, `M.to_utf8 = require(...).to_utf8`) and a registry action id the source
-- spells as a string (`M.CHECK = "language.check"`). A name nothing declares must still be reported.

return function(H)
  local eq = H.eq
  local docs = require("docmap.core.docs")

  local root = H.tmpfile("_docs_false_alarms")
  local function write(rel, lines)
    local abs = root .. "/" .. rel
    vim.fn.mkdir(vim.fn.fnamemodify(abs, ":h"), "p")
    local fd = assert(io.open(abs, "w"), "docs-false-alarms spec: fixture must be writable")
    fd:write(table.concat(lines, "\n") .. "\n")
    fd:close()
  end

  write("lua/demo/init.lua", {
    "local M = {}",
    "M.fences = require('demo.api.fences')",
    'M.to_utf8 = require("demo.encoding").to_utf8',
    'M.CHECK = "demo.check"',
    "function M.json() end",
    "local function inner()",
    '  M.late = require("demo.late")',
    "end",
    "return M",
  })

  -- A returned table that is no literal, and autocmd groups.
  write("lua/demo/host.lua", {
    'local host = require("demo.factory").make({})',
    "function host.keep(root) end",
    "host.save = function() end",
    "function other.stray() end",
    "return host",
  })
  write("lua/demo/bindings.lua", {
    "local M = {}",
    'local g = augroup("kitty_enter")',
    "vim.api.nvim_create_augroup('kitty_leave', {})",
    '-- augroup("commented_out")',
    "return M",
  })

  local ir = {
    order = { "n/demo", "n/host", "n/bindings" },
    nodes = {
      ["n/demo"] = {
        id = "n/demo",
        module = "demo",
        source = "lua/demo/init.lua",
        functions = { { name = "M.json" } },
        symbols = { { name = "M.CHECK", kind = "constant" } },
      },
      ["n/host"] = {
        id = "n/host",
        module = "demo.host",
        source = "lua/demo/host.lua",
        functions = {},
      },
      ["n/bindings"] = {
        id = "n/bindings",
        module = "demo.bindings",
        source = "lua/demo/bindings.lua",
        functions = {},
      },
    },
  }

  local idx = docs.build_index(ir)
  docs.index_fields(idx, ir, root)

  local function reported(text)
    local mod, miss = docs.missing_member(idx, text)
    return mod and (mod .. ":" .. miss) or nil
  end

  -- A file named after the module.
  eq(reported("demo.html"), nil, "docs-false-alarms: `demo.html` is a filename, not a member")
  eq(reported("demo.wasm"), nil, "docs-false-alarms: `demo.wasm` too")
  eq(reported("demo.exe"), nil, "docs-false-alarms: the built-file names still pass")
  eq(
    reported("demo.json"),
    nil,
    "docs-false-alarms: a real member named like an extension resolves"
  )

  -- A member re-exported from a require.
  eq(reported("demo.fences"), nil, "docs-false-alarms: `M.x = require(...)` is a member")
  eq(reported("demo.to_utf8"), nil, "docs-false-alarms: `M.x = require(...).y` is a member")
  eq(
    reported("demo.late"),
    "demo:late",
    "docs-false-alarms: an assignment inside a function body is not module scope"
  )

  -- An id the source spells as a string.
  eq(
    reported("demo.check"),
    nil,
    "docs-false-alarms: a string constant of the source is not a member access"
  )

  -- Declared on the returned table although it is no literal.
  eq(reported("demo.host.keep"), nil, "docs-false-alarms: `function host.keep` is a member")
  eq(reported("demo.host.save"), nil, "docs-false-alarms: `host.save = function` is a member")
  eq(
    reported("demo.host.stray"),
    "demo.host:stray",
    "docs-false-alarms: a function of another table is not a member"
  )

  -- An autocmd group name.
  eq(reported("demo.kitty_enter"), nil, "docs-false-alarms: an augroup name under the plugin")
  eq(reported("demo.kitty_leave"), nil, "docs-false-alarms: `nvim_create_augroup` too")
  eq(reported("demo.bindings.kitty_enter"), nil, "docs-false-alarms: and under its module")
  eq(
    reported("demo.commented_out"),
    "demo:commented_out",
    "docs-false-alarms: a commented-out group names nothing"
  )
  eq(
    reported("demo.host.kitty_enter"),
    "demo.host:kitty_enter",
    "docs-false-alarms: a group of another module does not count"
  )

  eq(
    reported("demo.gone"),
    "demo:gone",
    "docs-false-alarms: a name nothing declares is still reported"
  )

  -- The id of a test sheet, `TESTS/sheets/demo-telescope.sheet.lua`; one without a file is still reported.
  write("TESTS/sheets/demo-telescope.sheet.lua", { "return {}" })
  write("README.md", { "# Demo", "", "The sheets `demo.telescope` and `demo.fzf`." })
  local names = {}
  for _, m in ipairs(docs.resolve_all(ir, { root = root, source = "lua/demo" }).missing) do
    names[#names + 1] = m.text
  end
  eq(
    table.concat(names, " "),
    "demo.fzf",
    "docs-false-alarms: the id of a sheet that is there is no member"
  )
end
