---@module 'docmap.core.type_calls'
--- Call sites of the class-based languages (Java, Kotlin, Scala, C#, Swift; PHP, Ruby and Dart with a lookup of
--- their own, `Docmap.TypeCallsLang.targets`).
---
--- What a name means in these languages depends on the lexical scope it is written in and on what the file imports,
--- both of which only the file's own tree knows, while *where* the named type lives depends on the whole tree. So
--- this module does the lexical half and writes down, per call, the places the callee can be: `RawCall.targets`, an
--- ordered list of tiers. `core/calls.lua` takes the first tier that finds anything, and draws no edge when one tier
--- finds two different functions.
---
--- A target is `{ name = "Type.method" }` (this file) or `{ package = "a.b", name = "Type.method" }` (any file of that
--- package or namespace). A bare `name` with a package is a top-level function or a constructor.
---
--- No types are inferred. A call on a variable, a field, a parameter or the result of another call has no targets and
--- is dropped, as are `super`/`base` calls and everything a supertype declares. Where a supertype could declare the
--- name of a bare call, the targets outside the type say so (`CallTarget.inherited`).

local M = {}

---@class Docmap.TypeCallsScope
---@field name string? The type's name, `nil` for an anonymous class.
---@field members table<string, boolean> Methods declared directly in it.
---@field supertypes boolean Whether it extends or implements something whose members are not visible here.
---@field partial boolean? Other files declare more of it (C# `partial`).

---@class Docmap.TypeCallsImports
---@field types table<string, string> Simple name to fully qualified name, from single imports and aliases.
---@field members table<string, string> Simple name to fully qualified member name (`import static a.b.C.m`).
---@field wildcards string[] Packages, namespaces or types whose names are all visible.

---@class Docmap.TypeCallsLang
---@field call fun(node: TSNode, src: string): (string|string[])?, boolean? The callee text(s) of the call(s) this node is, and whether it constructs.
---@field targets fun(parts: string[], constructs: boolean, env: Docmap.TypeCallsEnv, node: TSNode): Docmap.CallTarget[][]?, Docmap.CallExternal? Replaces the lookup below where the language's rules differ.
---@field scope fun(node: TSNode, src: string): Docmap.TypeCallsScope? A type declaration.
---@field is_function fun(node: TSNode): boolean A node with local names of its own.
---@field open (fun(node: TSNode): boolean)? Whether a function has an implicit receiver of its own.
---@field declared fun(node: TSNode, src: string): string[]? Names of variables and parameters this node declares.
---@field suffixed boolean? A method name may end in `?` or `!` (Ruby).
---@field values_callable boolean A variable can be called like a function (`block()`).
---@field top_level boolean The language calls a top-level function by its bare name.
---@field ctor_name fun(type_name: string): string The declared name of a type's constructor.

---@class Docmap.TypeCallsEnv
---@field file Docmap.TypeCallsFile
---@field frames Docmap.TypeCallsFrame[] The file's frame first, the innermost last.
---@field types table<string, boolean> Types the file declares.
---@field top table<string, boolean> Its top-level functions.

---@class Docmap.TypeCallsFile
---@field package string The file's package or namespace, `""` for none.
---@field enclosing string[] Outer packages whose names are visible too (C#), nearest first.
---@field imports Docmap.TypeCallsImports

---@param node TSNode
---@param src string
---@return string
local function text_of(node, src)
  local _, _, sbyte = node:start()
  local _, _, ebyte = node:end_()
  return src:sub(sbyte + 1, ebyte)
end

---`a.b.Type` as `a.b` and `Type`.
---@param fqn string
---@return string package
---@return string name
local function split(fqn)
  local package, name = fqn:match("^(.*)%.([^.]+)$")
  if package then
    return package, name
  end
  return "", fqn
end

---The callee as its dotted segments, or nil when it is not a plain chain of names.
---@param text string
---@param suffixed boolean?
---@return string[]?
local function segments(text, suffixed)
  -- A receiver with a call, a block or a string in it is no chain of names; said here, before a long fluent chain is
  -- rewritten once per link.
  if #text > 300 or text:find("[%(%{\"']") then
    return nil
  end
  text =
    text:gsub("%s+", ""):gsub("%b<>", ""):gsub("^global::", ""):gsub("%?%.", "."):gsub("!!", "")
  if
    not text:match(
      suffixed and "^[%a_\128-\255][%w_%.?!\128-\255]*$" or "^[%a_\128-\255][%w_%.\128-\255]*$"
    )
    or text:find("..", 1, true)
    or text:sub(-1) == "."
  then
    return nil
  end
  local out = {}
  for part in text:gmatch("[^.]+") do
    out[#out + 1] = part
  end
  return out
end

---The names `node` declares, not looking into nested types and functions. A nested function counts as a name of the
---function it is written in; a method is a member of its type, not a name here.
---@param lang Docmap.TypeCallsLang
---@param node TSNode
---@param src string
---@param in_function boolean
---@return table<string, boolean>
local function frame_names(lang, node, src, in_function)
  local names = {}
  local function visit(current)
    for _, name in ipairs(lang.declared(current, src) or {}) do
      names[name] = true
    end
    for child in current:iter_children() do
      if lang.is_function(child) then
        if in_function then
          local own = child:field("name")[1]
          if not own then
            for part in child:iter_children() do
              if part:type() == "simple_identifier" then
                own = part
                break
              end
            end
          end
          if own then
            names[text_of(own, src)] = true
          end
        end
      elseif not lang.scope(child, src) then
        visit(child)
      end
    end
  end
  visit(node)
  return names
end

---The type names a file declares, at any depth.
---@param lang Docmap.TypeCallsLang
---@param root TSNode
---@param src string
---@return table<string, boolean>
local function declared_types(lang, root, src)
  local out = {}
  local function visit(node)
    local scope = lang.scope(node, src)
    if scope and scope.name then
      out[scope.name] = true
    end
    for child in node:iter_children() do
      visit(child)
    end
  end
  visit(root)
  return out
end

---@class Docmap.TypeCallsFrame
---@field names table<string, boolean>
---@field scope Docmap.TypeCallsScope? Set for a type, nil for a function or the file.
---@field open boolean? A function with an implicit receiver (`fun T.f()`), whose members are not visible here.

---An inherited member (or one of a receiver) would win over everything outside the type: note the name, and
---`core/calls.lua` draws nothing to these when some type declares a method of it.
---@param tiers Docmap.CallTarget[][]
---@param from integer The first tier that is outside the type.
---@param name string
local function mark_inherited(tiers, from, name)
  for i = from, #tiers do
    for _, target in ipairs(tiers[i]) do
      target.inherited = name
    end
  end
end

---Where an unqualified `name(...)` can be.
---@param lang Docmap.TypeCallsLang
---@param file Docmap.TypeCallsFile
---@param frames Docmap.TypeCallsFrame[]
---@param top table<string, boolean> Top-level functions of this file.
---@param name string
---@return Docmap.CallTarget[][]? targets
---@return Docmap.CallExternal? external
local function unqualified(lang, file, frames, top, name)
  local types_closed = false
  local open = false
  local parts = {} ---@type Docmap.CallTarget[][]
  for i = #frames, 1, -1 do
    local frame = frames[i]
    local scope = frame.scope
    if scope then
      if not types_closed and scope.members[name] then
        if not scope.name then
          return nil
        end
        return { { { name = scope.name .. "." .. name } } }
      end
      if lang.values_callable and frame.names[name] then
        return nil
      end
      -- The other files of a partial type, before anything outside the type.
      if not types_closed and scope.partial and scope.name then
        parts[#parts + 1] = { { package = file.package, name = scope.name .. "." .. name } }
      end
      -- An inherited member wins over an outer type's, and it cannot be seen from here.
      types_closed = types_closed or scope.supertypes
      open = open or scope.supertypes
    else
      if i > 1 and lang.values_callable and frame.names[name] then
        return nil
      end
      open = open or frame.open == true
    end
  end

  local member = file.imports.members[name]
  if member then
    local owner, declared = split(member)
    local package, type_name = split(owner)
    local tiers = {
      {
        { package = owner, name = declared },
        { package = package, name = type_name .. "." .. declared },
      },
    }
    if open then
      mark_inherited(tiers, 1, name)
    end
    return tiers, { module = owner, member = declared }
  end

  local tiers = parts
  local outside = #parts + 1
  if lang.top_level then
    if top[name] then
      tiers[#tiers + 1] = { { name = name } }
    end
    tiers[#tiers + 1] = { { package = file.package, name = name } }
  end
  local wildcard = {}
  for _, path in ipairs(file.imports.wildcards) do
    if lang.top_level then
      wildcard[#wildcard + 1] = { package = path, name = name }
    end
    local package, type_name = split(path)
    wildcard[#wildcard + 1] = { package = package, name = type_name .. "." .. name }
  end
  if #wildcard > 0 then
    tiers[#tiers + 1] = wildcard
  end
  if open then
    mark_inherited(tiers, outside, name)
  end
  return tiers[1] and tiers or nil
end

---Where the type a simple name refers to can declare `declared`.
---@param file Docmap.TypeCallsFile
---@param types table<string, boolean> Types of this file.
---@param type_name string
---@param declared fun(type_name: string): string The function's declared name, given the type's real name.
---@return Docmap.CallTarget[][] targets
---@return Docmap.CallExternal? external
local function of_type(file, types, type_name, declared)
  if types[type_name] then
    return { { { name = declared(type_name) } } }
  end
  local imported = file.imports.types[type_name]
  if imported then
    local package, real = split(imported)
    return { { { package = package, name = declared(real) } } }, {
      module = imported,
      member = declared(real):match("([^.]+)$"),
    }
  end
  local tiers = { { { package = file.package, name = declared(type_name) } } }
  for _, package in ipairs(file.enclosing) do
    tiers[#tiers + 1] = { { package = package, name = declared(type_name) } }
  end
  local wildcard = {}
  for _, package in ipairs(file.imports.wildcards) do
    wildcard[#wildcard + 1] = { package = package, name = declared(type_name) }
  end
  if #wildcard > 0 then
    tiers[#tiers + 1] = wildcard
  end
  return tiers
end

---@param lang Docmap.TypeCallsLang
---@param file Docmap.TypeCallsFile
---@param frames Docmap.TypeCallsFrame[]
---@param types table<string, boolean>
---@param top table<string, boolean>
---@param parts string[]
---@param constructs boolean
---@return Docmap.CallTarget[][]? targets
---@return Docmap.CallExternal? external
local function targets_of(lang, file, frames, types, top, parts, constructs)
  local name = parts[#parts]
  if constructs then
    if #parts == 1 then
      return of_type(file, types, name, lang.ctor_name)
    end
    local package = table.concat(parts, ".", 1, #parts - 1)
    return { { { package = package, name = lang.ctor_name(name) } } }
  end
  if #parts == 1 then
    return unqualified(lang, file, frames, top, name)
  end

  local head = parts[1]
  if head == "super" or head == "base" then
    return nil
  end
  if head == "this" then
    if #parts ~= 2 then
      return nil
    end
    for i = #frames, 1, -1 do
      local scope = frames[i].scope
      -- In an extension function `this` is the receiver, not the type around it.
      if frames[i].open then
        return nil
      end
      if scope then
        if not scope.name then
          return nil
        end
        local declared = scope.name .. "." .. name
        local tiers = { { { name = declared } } }
        if scope.partial then
          tiers[2] = { { package = file.package, name = declared } }
        end
        return tiers
      end
    end
    return nil
  end
  -- A variable's type is not known.
  for _, frame in ipairs(frames) do
    if frame.names[head] then
      return nil
    end
  end

  if #parts == 2 then
    return of_type(file, types, head, function(type_name)
      return type_name .. "." .. name
    end)
  end

  local owner = parts[#parts - 1]
  if types[head] then
    return { { { name = owner .. "." .. name } } }
  end
  -- Fully qualified: `a.b.Type.method`, or a top-level `a.b.function`.
  return {
    {
      { package = table.concat(parts, ".", 1, #parts - 2), name = owner .. "." .. name },
      { package = table.concat(parts, ".", 1, #parts - 1), name = name },
    },
  }
end

---Every call site of one file, with the places its callee can be.
---@param lang Docmap.TypeCallsLang
---@param root TSNode
---@param src string
---@param fns Docmap.FunctionInfo[] The functions the backend recorded; a call outside all of them is dropped.
---@param file Docmap.TypeCallsFile
---@return Docmap.RawCall[]
function M.extract(lang, root, src, fns, file)
  local types = declared_types(lang, root, src)
  local top = {}
  for _, fn in ipairs(fns) do
    if not fn.owner then
      top[fn.name] = true
    end
  end

  ---The innermost recorded function around a 1-based line.
  ---@param line integer
  ---@return string?
  local function enclosing(line)
    local best
    for _, fn in ipairs(fns) do
      if line >= fn.line and line <= fn.line_end then
        if not best or fn.line_end - fn.line < best.line_end - best.line then
          best = fn
        end
      end
    end
    return best and best.name
  end

  local out = {}
  local frames = { { names = frame_names(lang, root, src, false) } }

  local env = { file = file, frames = frames, types = types, top = top }

  ---@param node TSNode
  ---@param callee string
  ---@param constructs boolean
  local function record(node, callee, constructs)
    local parts = segments(callee, lang.suffixed)
    if not parts then
      return
    end
    local line = node:start() + 1
    local from_fn = enclosing(line)
    if not from_fn then
      return
    end
    local targets, external
    if lang.targets then
      targets, external = lang.targets(parts, constructs, env, node)
    else
      targets, external = targets_of(lang, file, frames, types, top, parts, constructs)
    end
    if targets then
      out[#out + 1] = {
        callee = table.concat(parts, "."),
        from_fn = from_fn,
        line = line,
        targets = targets,
        external = external,
      }
    end
  end

  local function walk(node)
    local scope = lang.scope(node, src)
    local pushed = false
    if scope then
      frames[#frames + 1] = { names = frame_names(lang, node, src, false), scope = scope }
      pushed = true
    elseif lang.is_function(node) then
      frames[#frames + 1] = {
        names = frame_names(lang, node, src, true),
        open = lang.open and lang.open(node) or nil,
      }
      pushed = true
    end

    local callee, constructs = lang.call(node, src)
    if type(callee) == "table" then
      for _, one in ipairs(callee) do
        record(node, one, constructs == true)
      end
    elseif callee then
      record(node, callee, constructs == true)
    end

    for child in node:iter_children() do
      walk(child)
    end
    if pushed then
      frames[#frames] = nil
    end
  end
  walk(root)

  return out
end

return M
