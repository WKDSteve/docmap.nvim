-- TESTS/docs_cost_spec.lua — a line with nothing to find costs the docs stage no pattern
--
-- `core/docs.lua` walks every Markdown file for code spans and every Lua file
-- for `---@field` names, dotted strings and augroups. Most lines hold none of
-- them; a plain search says so before any pattern runs. The first half pins the
-- lines that search must not skip, the second counts the work.

return function(H)
  local eq = H.eq
  local docs = require("docmap.core.docs")

  local root = (H.tmpfile("_docs_cost"):gsub("\\", "/"))

  ---@param lines string[]
  ---@return Docmap.Docs.Index idx The index after reading `lines` as the source of the module `t.m`.
  local function index(lines)
    H.write(root .. "/m.lua", lines)
    local idx = { modules = {}, members = {}, fields = {}, strings = {} }
    docs.index_fields(
      idx --[[@as Docmap.Docs.Index]],
      { order = { "m" }, nodes = { m = { source = "m.lua", module = "t.m" } } } --[[@as Docmap.IR]],
      root
    )
    return idx --[[@as Docmap.Docs.Index]]
  end
  ---@param set table<string, boolean>
  ---@return string
  local function names(set)
    local out = vim.tbl_keys(set)
    table.sort(out)
    return table.concat(out, " ")
  end

  local idx = index({
    "local M = {}",
    'M.a = "one.two"',
    "M.b = 'three.four'",
    'M.c = require("mod.path")',
    -- the module path is left out, the value beside it is not
    'M.d = require("mod.path")["five.six"]',
    'M.e = "no dot" .. "7.x" .. x.y',
    'vim.api.nvim_create_augroup("grp", {})',
    '-- augroup("commented")',
    "---@field plain string",
    "  ---@field private hidden? string",
    "-- @field prose string",
    "return M",
  })
  eq(
    names(idx.strings),
    "five.six one.two t.grp t.m.grp three.four",
    "docs: dotted strings in either quote and the augroups, no module path and no comment"
  )
  eq(names(idx.fields), "hidden plain", "docs: the ---@field names")

  local spans = {}
  for _, span in
    ipairs(docs.code_spans(table.concat({
      "no mark",
      "one `a.b` and ``c `d` e``",
      "~~~",
      "`in.fence`",
      "no mark",
      "```",
      "  ~~~~",
      "last `f.g`",
    }, "\n")))
  do
    spans[#spans + 1] = span.line .. ":" .. span.text
  end
  eq(
    table.concat(spans, " | "),
    "2:c `d` e | 2:a.b | 8:f.g",
    "docs: spans and their lines, none from a fence"
  )

  -- the work: how many patterns run over a line that holds nothing
  local PROSE, CODE = "plain words without any mark", "local filler = 1"
  local calls = { [PROSE] = 0, [CODE] = 0 }
  local prose, code = {}, { "local M = {}" }
  for _ = 1, 100 do
    prose[#prose + 1] = PROSE
    code[#code + 1] = CODE
  end
  code[#code + 1] = "return M"
  local own = { match = string.match, gmatch = string.gmatch, gsub = string.gsub }
  for name, fn in pairs(own) do
    ---@diagnostic disable-next-line: assign-type-mismatch
    string[name] = function(s, ...) -- luacheck: ignore 122 142
      if calls[s] then
        calls[s] = calls[s] + 1
      end
      return fn(s, ...)
    end
  end
  local ran, why = pcall(function()
    docs.code_spans(table.concat(prose, "\n"))
    index(code)
  end)
  for name, fn in pairs(own) do
    string[name] = fn -- luacheck: ignore 122 142
  end
  assert(ran, why)
  eq(calls[PROSE], 0, "docs cost: no pattern runs over a plain line of a document")
  -- `index_reexports` asks each line for its two shapes
  H.ok(calls[CODE] <= 200, "docs cost: two at most over a plain line of code: " .. calls[CODE])

  vim.fn.delete(root, "rf")
end
