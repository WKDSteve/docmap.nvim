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

  local ir = {
    order = { "n/demo" },
    nodes = {
      ["n/demo"] = {
        id = "n/demo",
        module = "demo",
        source = "lua/demo/init.lua",
        functions = { { name = "M.json" } },
        symbols = { { name = "M.CHECK", kind = "constant" } },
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

  eq(
    reported("demo.gone"),
    "demo:gone",
    "docs-false-alarms: a name nothing declares is still reported"
  )
end
