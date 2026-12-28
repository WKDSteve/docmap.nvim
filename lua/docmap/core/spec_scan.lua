---@module 'docmap.core.spec_scan'
--- One read and one parse per spec file per scan, for both stages that ask.
---
--- `coverage.resolve` wants every identifier a spec mentions; `check`'s
--- test-reference pass wants the require bindings and `alias.field` accesses.
--- They used to read and parse each spec separately (lib.nvim: 276 files,
--- ~0.4 s twice). This reads a file once, runs both query sets over the one
--- tree, and keeps the *facts* (name sets, a few small tables), never the
--- tree, for the rest of the scan (`ts_parse.memo`), so the peak memory the
--- `ts_parse` header measured does not move. Outside a scan scope nothing is
--- kept and each call recomputes. Between scans the facts are kept on disk with
--- the other per-file results (`core/scan_cache`), so an unchanged spec is not
--- parsed again.

local M = {}

local IDENT_QUERY = vim.treesitter.query.parse("lua", "(identifier) @id")

--- What one spec file has to say; see `check.lua` for why these shapes.
--- `@bind` is only counted: a name bound twice in a file is not reasoned about.
local TEST_QUERY = vim.treesitter.query.parse(
  "lua",
  [[
  (variable_declaration (assignment_statement (variable_list (identifier) @bind)))
  (parameters (identifier) @bind)
  (for_generic_clause (variable_list (identifier) @bind))
  (for_numeric_clause name: (identifier) @bind)

  (variable_declaration (assignment_statement (variable_list) @vars (expression_list) @exprs))

  (dot_index_expression table: (identifier) @tbl field: (identifier) @field)
]]
)

---@class Docmap.SpecFacts
---@field names table<string, boolean> Every identifier mentioned.
---@field bound table<string, integer> Times each name is bound in the file.
---@field module_of table<string, string> `local alias = require("module")`.
---@field members { alias: string, field: string, row: integer, negative: boolean }[] `alias.field` accesses, 0-based row; `negative`: the access only asserts the field is absent (`x.f == nil`, `is_nil(x.f)`, `not x.f`).
---@field assigned table<string, boolean> `alias.field` that the file itself assigns (`alias.field = …`): a seam or a stub of the spec, not a reference.

---What `vim.treesitter.get_node_text` answers for a string source, without its per-call set-up: a tree of specs asks
---for a few hundred thousand names.
---@param node TSNode
---@param src string
---@return string
local function text_of(node, src)
  local _, _, from, _, _, to = node:range(true)
  return src:sub(from + 1, to)
end

---First node of a capture, across both `iter_matches` shapes.
---@param match table
---@param id integer?
---@return TSNode?
local function first(match, id)
  local v = id and match[id]
  if not v then
    return nil
  end
  return type(v) == "table" and v[1] or v
end

---`local a, b = require("x"), require("y")`: each name is paired with the expression in its own position (a name
---with no require beside it binds nothing).
---@param facts Docmap.SpecFacts
---@param vars TSNode
---@param exprs TSNode
---@param src string
local function bind_requires(facts, vars, exprs, src)
  local names, values = {}, {}
  for i = 0, vars:named_child_count() - 1 do
    names[#names + 1] = vars:named_child(i)
  end
  for i = 0, exprs:named_child_count() - 1 do
    values[#values + 1] = exprs:named_child(i)
  end
  for i, name_node in ipairs(names) do
    local call = values[i]
    if call and call:type() == "function_call" then
      local callee = call:field("name")[1]
      local args = call:field("arguments")[1]
      local first_arg = args and args:named_child(0)
      if
        callee
        and text_of(callee, src) == "require"
        and first_arg
        and first_arg:type() == "string"
      then
        local text = text_of(first_arg, src)
        facts.module_of[text_of(name_node, src)] = (text:gsub("^[\"']", ""):gsub("[\"']$", ""))
      end
    end
  end
end

---@param node TSNode
---@param src string
---@return boolean
local function is_or(node, src)
  if node:type() ~= "binary_expression" then
    return false
  end
  for child in node:iter_children() do
    if not child:named() and text_of(child, src) == "or" then
      return true
    end
  end
  return false
end

---What a `alias.field` access does where it stands: it is assigned to (a seam the spec sets), or it only asserts that
---the field is absent. Both are no reference to a member that has to exist.
---@param access TSNode The `dot_index_expression`.
---@param src string
---@return boolean assigned
---@return boolean negative
local function access_kind(access, src)
  local parent = access and access:parent()
  if not parent then
    return false, false
  end
  local kind = parent:type()
  -- `not (x.a or x.b)` asserts of each part that it is absent; a part of `x.a or x.b` alone asserts nothing.
  if kind == "binary_expression" or kind == "parenthesized_expression" then
    local up = parent ---@type TSNode?
    while up and (up:type() == "parenthesized_expression" or is_or(up, src)) do
      up = up:parent()
    end
    if up and up:type() == "unary_expression" and text_of(up, src):match("^not%f[^%w_]") then
      return false, true
    end
  end
  if kind == "variable_list" then
    local up = parent:parent()
    return up ~= nil and up:type() == "assignment_statement", false
  end
  if kind == "unary_expression" then
    return false, text_of(parent, src):match("^not%s") ~= nil
  end
  local function has_nil(node)
    for child in node:iter_children() do
      if child:type() == "nil" then
        return true
      end
    end
    return false
  end
  if kind == "binary_expression" then
    local text = text_of(parent, src)
    return false,
      has_nil(parent) and (text:find("==", 1, true) ~= nil or text:find("~=", 1, true) ~= nil)
  end
  if kind == "arguments" then
    local call = parent:parent()
    local callee = call and call:field("name")[1]
    local name = callee and text_of(callee, src) or ""
    return false, has_nil(parent) or name:match("is_nil$") ~= nil or name:match("falsy$") ~= nil
  end
  return false, false
end

---@param src string
---@return Docmap.SpecFacts
local function parse(src)
  local facts = { names = {}, bound = {}, module_of = {}, members = {}, assigned = {} }
  local root = require("docmap.core.ts_parse").root(src, "lua")
  if not root then
    return facts
  end

  for id, node in IDENT_QUERY:iter_captures(root, src) do
    if IDENT_QUERY.captures[id] == "id" then
      facts.names[text_of(node, src)] = true
    end
  end

  local cap = {}
  for id, name in ipairs(TEST_QUERY.captures) do
    cap[name] = id
  end
  for _, match in TEST_QUERY:iter_matches(root, src) do
    local bind_node = first(match, cap.bind)
    if bind_node then
      local name = text_of(bind_node, src)
      facts.bound[name] = (facts.bound[name] or 0) + 1
    end

    local vars_node = first(match, cap.vars)
    local exprs_node = first(match, cap.exprs)
    if vars_node and exprs_node then
      bind_requires(facts, vars_node, exprs_node, src)
    end

    local tbl_node = first(match, cap.tbl)
    local field_node = first(match, cap.field)
    if tbl_node and field_node then
      local alias = text_of(tbl_node, src)
      local field = text_of(field_node, src)
      local assigned, negative = access_kind(tbl_node:parent(), src)
      if assigned then
        facts.assigned[alias .. "." .. field] = true
      end
      facts.members[#facts.members + 1] = {
        alias = alias,
        field = field,
        row = select(1, tbl_node:range()),
        negative = negative,
      }
    end
  end
  return facts
end

---@param path string
---@return Docmap.SpecFacts?
local function read(path)
  local fd = io.open(path, "rb")
  if not fd then
    return nil
  end
  local src = fd:read("*a")
  fd:close()
  return parse(src)
end

---The facts of the spec file at `path`, or `nil` when it cannot be read.
---@param path string
---@return Docmap.SpecFacts?
function M.facts(path)
  local memo = require("docmap.core.ts_parse").memo("spec_scan")
  local hit = memo and memo[path]
  if hit then
    return hit
  end

  local cache = require("docmap.core.scan_cache").current()
  local facts
  if cache then
    facts = cache:spec_facts(path, function()
      return read(path)
    end)
  else
    facts = read(path)
  end
  if memo and facts then
    memo[path] = facts
  end
  return facts
end

return M
