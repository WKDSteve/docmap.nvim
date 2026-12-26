---@module 'docmap.core.classes'
--- The tables of a Lua file that are used as classes or objects, read from the source alone.
---
--- **What counts, and why only this.** Two signs were right in every sample taken over four plugins: a `---@class`
--- table with `:` methods, and `T.__index = T` (or `= function`). A function that builds a table with functions and
--- returns it is an object. A `---@class` table with only dot functions was a plain module in every sample, so it stays
--- one. An unannotated module table is not listed at all: the node already is the module.
---
--- A comment line `-- docmap: class` or `-- docmap: table` above the table or the factory overrides all of it.
---
--- Kinds: `class`, `object`, `type` (annotation with fields only), `module` (annotated, or forced by `table`).
--- Reasons: `annotation`, `index`, `factory`, `user`.

local M = {}

---@param node TSNode
---@param src string
---@return string
local function text(node, src)
  return vim.treesitter.get_node_text(node, src)
end

local statements
local function statements_query()
  statements = statements
    or vim.treesitter.query.parse(
      "lua",
      "(chunk [(variable_declaration) (assignment_statement)] @stmt)"
    )
  return statements
end

-- Queries, not a walk in Lua: visiting every node of every file costs more than the whole scan did before.
local query
local function functions_query()
  query = query
    or vim.treesitter.query.parse(
      "lua",
      [[
        (function_declaration name: (_) @name) @fn
        (assignment_statement
          (variable_list . name: (_) @name)
          (expression_list . value: (function_definition) @fn))
      ]]
    )
  return query
end

---Every named function below `node`, in file order.
---@param node TSNode
---@param src string
---@return { name: string, node: TSNode, stmt: TSNode }[]
local function named_functions(node, src)
  local out = {}
  local q = functions_query()
  for _, match in q:iter_matches(node, src, 0, -1, { all = true }) do
    local found = {}
    for id, nodes in pairs(match) do
      found[q.captures[id]] = type(nodes) == "table" and nodes[#nodes] or nodes
    end
    local stmt = found.fn
    if stmt:type() == "function_definition" then
      stmt = stmt:parent():parent()
    end
    out[#out + 1] = { name = text(found.name, src), node = found.fn, stmt = stmt }
  end
  return out
end

---The module name of a path below a `lua/` folder; the path itself, dotted, when there is none.
---@param rel string
---@return string
function M.module_of(rel)
  local tail = ("/" .. rel):match("/lua/(.*)$") or rel
  return (tail:gsub("%.lua$", ""):gsub("/init$", ""):gsub("/", "."))
end

---The comment block directly above line `row` (1-based), top line first.
---@param lines string[]
---@param row integer
---@return string[]
local function doc_above(lines, row)
  local out = {}
  local i = row - 1
  while i >= 1 and lines[i]:match("^%s*%-%-") do
    table.insert(out, 1, lines[i])
    i = i - 1
  end
  return out
end

---What a comment block says: the class it names, its parents and fields, and the override.
---@param block string[]
---@return { class?: string, extends: string[], fields: table[], user?: "class"|"table", returns?: string }
local function read_doc(block)
  local doc = { extends = {}, fields = {} }
  for _, line in ipairs(block) do
    local override = line:match("^%s*%-%-%-?%s*docmap:%s*(%a+)%s*$")
    if override == "class" or override == "table" then
      doc.user = override
    end
    local rest = line:match("^%s*%-%-%-@class%s+(.*)$")
    if rest then
      rest = rest:gsub("^%b()%s*", "")
      local name, tail = rest:match("^([%a_][%w_.%-]*)(.*)$")
      doc.class, doc.extends, doc.fields = name, {}, {}
      local parents = tail and tail:match("^%b<>%s*:%s*(.*)$")
        or tail and tail:match("^%s*:%s*(.*)$")
      if parents then
        for parent in (parents:gsub("%s#.*$", "") .. ","):gmatch("%s*([^,]-)%s*,") do
          local plain = parent:match("^[%a_][%w_.%-]*")
          if plain then
            doc.extends[#doc.extends + 1] = plain
          end
        end
      end
    end
    local field = line:match("^%s*%-%-%-@field%s+(.*)$")
    if field and doc.class then
      field = field
        :gsub("^private%s+", "")
        :gsub("^protected%s+", "")
        :gsub("^public%s+", "")
        :gsub("^package%s+", "")
      local name, view = field:match("^(%S+)%s*(.*)$")
      if name then
        local kind, desc = view:match("^(.-)%s+#%s*(.*)$")
        doc.fields[#doc.fields + 1] = { name = name, view = kind or view, desc = desc or "" }
      end
    end
    local ret = line:match("^%s*%-%-%-@return%s+([%a_][%w_.%-]*)%??%s*")
    if ret and not doc.returns and ret:find(".", 1, true) then
      doc.returns = ret
    end
  end
  return doc
end

---The parameter names of a function node.
---@param fn TSNode
---@param src string
---@return string[]
local function params(fn, src)
  local out = {}
  local list = fn:field("parameters")[1]
  if list then
    for child in list:iter_children() do
      if child:named() and child:type() ~= "comment" then
        out[#out + 1] = text(child, src)
      end
    end
  end
  return out
end

---@param node TSNode
---@return integer first, integer last  1-based
local function span(node)
  local first, _, last = node:range()
  return first + 1, last + 1
end

---The name a table field gives its value: `a =`, `["a"] =` or `['a'] =`. nil for a computed key (`[k] =`).
---@param field TSNode
---@param src string
---@return string|nil
local function key_of(field, src)
  local name = field:field("name")[1]
  if not name then
    return nil
  end
  if name:type() == "string" then
    local content = name:field("content")[1]
    return content and text(content, src) or nil
  end
  return not text(field, src):find("^%[") and text(name, src) or nil
end

---Whether a function stands among the statements of `body` itself. A local of a function or block further in has no
---name any more where the table is returned.
---@param node TSNode
---@param body TSNode
---@return boolean
local function on_top(node, body)
  local stmt = node
  if stmt:type() == "function_definition" then
    stmt = stmt:parent():parent()
  end
  local parent = stmt:parent()
  if parent:type() == "variable_declaration" then
    parent = parent:parent()
  end
  local _, _, at = parent:start()
  local _, _, top = body:start()
  return parent:type() == body:type() and at == top
end

---The functions the body of `all[i]` puts into a table that it returns: written in the table, defined on a local
---table, or a local function of that body named as a value (`return { call = call }`).
---@param all { name: string, node: TSNode, line: integer, line_end: integer }[]  every named function, in file order
---@param i integer
---@param src string
---@return { name: string, node: TSNode, line: integer, line_end: integer }[] members, string|nil var
local function built(all, i, src)
  local fn = all[i].node
  local body = fn:field("body")[1]
  if not body then
    return {}
  end
  local locals, members, inner = {}, {}, {}
  for stmt in body:iter_children() do
    if stmt:type() == "variable_declaration" then
      local var = text(stmt, src):match("^local%s+([%a_][%w_]*)[^=\n]-=%s*{")
      if var then
        locals[var] = true
      end
    end
  end
  -- the functions written inside this one follow it in the file's list
  local _, _, stop = fn:end_()
  for j = i + 1, #all do
    local f = all[j]
    local _, _, start = f.node:start()
    if start >= stop then
      break
    end
    local owner, name = f.name:match("^([%a_][%w_]*)[.:]([%a_][%w_]*)$")
    if owner and locals[owner] then
      members[owner] = members[owner] or {}
      table.insert(
        members[owner],
        { name = name, node = f.node, line = f.line, line_end = f.line_end }
      )
    elseif f.name:match("^[%a_][%w_]*$") and on_top(f.node, body) then
      inner[f.name] = f
    end
  end
  for stmt in body:iter_children() do
    if stmt:type() == "return_statement" then
      local list = stmt:named_child(0)
      local value = list and list:named_child_count() == 1 and list:named_child(0)
      if value and value:type() == "identifier" then
        local var = text(value, src)
        if members[var] then
          return members[var], var
        end
      elseif value and value:type() == "table_constructor" then
        local found = {}
        for field in value:iter_children() do
          local v = field:type() == "field" and field:field("value")[1]
          local key = v and key_of(field, src)
          if key and v:type() == "function_definition" then
            local first, last = span(v)
            found[#found + 1] = { name = key, node = v, line = first, line_end = last }
          elseif key and v:type() == "identifier" and inner[text(v, src)] then
            local f = inner[text(v, src)]
            found[#found + 1] = { name = key, node = f.node, line = f.line, line_end = f.line_end }
          end
        end
        return found
      end
    end
  end
  return {}
end

---@param src string  the file's content
---@param rel string  its path relative to the repository
---@return Docmap.ClassInfo[]
function M.scan_source(src, rel)
  -- The text is parsed as it is (the scan has just parsed the same string, `core/ts_parse.lua` hands that tree on);
  -- only the lines lose their `\r`. Most files hold nothing of what is looked for and are not parsed at all.
  local annotated = src:find("@class", 1, true)
    or src:find("__index", 1, true)
    or src:find("docmap:", 1, true)
  if
    not annotated
    and not src:find("local%s+[%a_][%w_]*%s*=%s*{")
    and not src:find("return%s*{")
  then
    return {}
  end
  local root = require("docmap.core.ts_parse").root(src, "lua")
  if not root then
    return {}
  end
  local lines = vim.split(src, "\n", { plain = true })
  for i, line in ipairs(lines) do
    if line:byte(-1) == 13 then
      lines[i] = line:sub(1, -2)
    end
  end
  local module = M.module_of(rel)

  local tables, order = {}, {} -- top-level tables by variable name
  local functions = {} -- every function with a name, in file order
  local index, instance_of = {}, {}

  if annotated then
    for _, stmt in statements_query():iter_captures(root, src) do
      local s = text(stmt, src)
      local var = s:match("^local%s+([%a_][%w_]*)%s*=%s*{")
        or s:match("^local%s+([%a_][%w_]*)%s*=%s*setmetatable%(")
        or s:match("^([%a_][%w_.]*)%s*=%s*{")
      if var and not tables[var] then
        local first, last = span(stmt)
        tables[var] =
          { var = var, line = first, line_end = last, doc = read_doc(doc_above(lines, first)) }
        order[#order + 1] = tables[var]
      end
      local owner, value = s:match("^([%a_][%w_.]*)%.__index%s*=%s*([%a_][%w_.]*)")
      if owner and (value == owner or value == "function") then
        index[owner] = true
      end
    end
  end

  for _, f in ipairs(named_functions(root, src)) do
    local first, last = span(f.stmt)
    functions[#functions + 1] = { name = f.name, node = f.node, line = first, line_end = last }
  end

  -- `function T.__index(t, k)` says the same as `T.__index = function`
  for _, f in ipairs(functions) do
    local owner = f.name:match("^([%a_][%w_.]*)%.__index$")
    if owner then
      index[owner] = true
    end
  end

  -- which function makes instances of which table
  for _, f in ipairs(src:find("setmetatable", 1, true) and functions or {}) do
    local body = text(f.node, src)
    for var in pairs(body:find("setmetatable", 1, true) and tables or {}) do
      local pattern = vim.pesc(var)
      if
        body:match("setmetatable%([^\n]-,%s*" .. pattern .. "%s*%)")
        or body:match("__index%s*=%s*" .. pattern .. "%f[^%w_.]")
      then
        if
          not instance_of[var]
          or (f.name:match("%.new$") and not instance_of[var].name:match("%.new$"))
        then
          instance_of[var] = f
        end
      end
    end
  end

  local out, seen = {}, {}
  local function add(entry)
    local id = module .. "#" .. entry.name
    if seen[id] then
      id = id .. ":" .. entry.line
    end
    seen[id] = true
    entry.id = id
    out[#out + 1] = entry
  end

  for _, t in ipairs(order) do
    local methods, colon, last = {}, 0, t.line_end
    local prefix = "^" .. vim.pesc(t.var) .. "([.:])([%a_][%w_]*)$"
    for _, f in ipairs(functions) do
      local sep = f.name:match(prefix)
      if sep then
        local args = params(f.node, src)
        local is_method = sep == ":" or args[1] == "self"
        if is_method then
          colon = colon + 1
        end
        methods[#methods + 1] = {
          id = module .. "#" .. f.name,
          name = f.name,
          line = f.line,
          line_end = f.line_end,
          params = args,
          self = is_method,
        }
        last = math.max(last, f.line_end)
      end
    end

    local doc = t.doc
    local kind, reason
    if doc.user then
      kind = doc.user == "class" and "class" or (#methods > 0 and "module" or "type")
      reason = "user"
    elseif index[t.var] then
      kind, reason = "class", "index"
    elseif doc.class then
      reason = "annotation"
      kind = colon > 0 and "class" or (#methods > 0 and "module" or "type")
    end
    if kind then
      local make = instance_of[t.var]
      add({
        name = doc.class or t.var,
        var = t.var,
        kind = kind,
        reason = reason,
        constructor = kind == "class" and make and (module .. "#" .. make.name) or nil,
        methods = methods,
        fields = doc.fields,
        extends = doc.extends,
        line = t.line,
        line_end = last,
      })
    end
  end

  local classes = {} -- variables that are classes: their constructors are not objects of their own
  for _, c in ipairs(out) do
    if c.kind == "class" then
      classes[c.var] = true
    end
  end
  local constructors = {}
  for var, f in pairs(instance_of) do
    if classes[var] then
      constructors[f] = true
    end
  end

  for i, f in ipairs(functions) do
    local doc = read_doc(doc_above(lines, f.line))
    -- an object needs a table and a `return`: most functions are ruled out without looking at their tree
    local members, var = {}, nil
    if text(f.node, src):find("{", 1, true) then
      members, var = built(functions, i, src)
    end
    local is_object = #members >= 2 and not constructors[f]
    if doc.user == "class" and not constructors[f] then
      is_object = true
    elseif doc.user == "table" then
      is_object = false
    end
    if is_object then
      local name, methods = doc.returns or f.name, {}
      for _, m in ipairs(members) do
        methods[#methods + 1] = {
          id = module .. "#" .. name .. "." .. m.name,
          name = m.name,
          line = m.line,
          line_end = m.line_end,
          params = params(m.node, src),
          self = params(m.node, src)[1] == "self",
        }
      end
      add({
        name = name,
        var = var,
        kind = "object",
        reason = doc.user and "user" or "factory",
        constructor = module .. "#" .. f.name,
        methods = methods,
        fields = {},
        extends = {},
        line = f.line,
        line_end = f.line_end,
      })
    end
  end

  -- an annotation with fields that no table follows: a data type declared in a source file
  for i, line in ipairs(annotated and lines or {}) do
    if
      line:match("^%s*%-%-%-@class%s") and not (lines[i + 1] or ""):match("^%s*%-%-%-@class%s")
    then
      local j = i
      while (lines[j + 1] or ""):match("^%s*%-%-") do
        j = j + 1
      end
      local claimed = false
      for _, t in ipairs(order) do
        if t.line == j + 1 then
          claimed = true
        end
      end
      if not claimed then
        local first = i
        while first > 1 and lines[first - 1]:match("^%s*%-%-") do
          first = first - 1
        end
        local block = {}
        for k = first, j do
          block[#block + 1] = lines[k]
        end
        local doc = read_doc(block)
        if doc.class and #doc.fields > 0 then
          add({
            name = doc.class,
            kind = "type",
            reason = "annotation",
            methods = {},
            fields = doc.fields,
            extends = doc.extends,
            line = i,
            line_end = j,
          })
        end
      end
    end
  end

  table.sort(out, function(a, b)
    if a.line ~= b.line then
      return a.line < b.line
    end
    return a.id < b.id
  end)
  return out
end

---@param path string
---@param rel string
---@return Docmap.ClassInfo[]
function M.scan_file(path, rel)
  local fd = io.open(path, "rb")
  if not fd then
    return {}
  end
  local src = fd:read("*a")
  fd:close()
  return M.scan_source(src, rel)
end

return M
