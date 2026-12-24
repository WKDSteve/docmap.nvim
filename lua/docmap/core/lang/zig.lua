---@module 'docmap.core.lang.zig'
--- Zig, registered as a language backend.
---
--- **The closest fit of any language added so far**, and that is why it went
--- first among the ones asked for. Zig's documentation convention is not a
--- comment format bolted onto comments — it is part of the language:
--- `//!` documents the file, `///` documents the declaration below it, and
--- `pub` is visibility rather than a naming convention. Each of those maps
--- onto something this tool already models, so this backend translates
--- rather than approximates.
---
--- Three consequences worth stating, because each is a decision that a
--- future backend for a less convenient language will not get for free:
---
--- * **`module_tag = false`.** A Zig file's identity *is* its path — imports
---   resolve by path — so there is no tag that could be missing and
---   `check.lua`'s `missing-module-tag` would report every file forever.
--- * **`module_file = nil`.** Zig has no directory-owns-a-module convention
---   the way Lua has `init.lua`; every file is its own module. A directory
---   is therefore a namespace and nothing else.
--- * **Visibility is real.** `pub fn` is exported, `fn` is not, and that is
---   a fact from the grammar rather than an inference from a leading
---   underscore.
---
--- `@import` is the require edge. Both forms appear: `@import("std")` names
--- a package and `@import("helper.zig")` names a file, and only the second
--- can resolve to a node in this tree — the first is external, which is
--- exactly the distinction `deps.lua` already draws.
---
--- **Call scope.** A scope is a container; every file is one. A bare name is a function of a container around the
--- call. `self.f()`, `Self.f()`, `@This().f()` and `T.f()` for a type of this file name a function of that one
--- container (`self` by the type its parameter declares); `other.f()` with `other = @import("other.zig")` names a
--- function of that file. A `const` holds where it is written, not in a sibling container or function. A method on a
--- value, a nested type of another file and `usingnamespace` are not followed; an import that is no `.zig` file is a
--- call out of the tree.

local M = {}

M.name = "zig"

---The tree-sitter grammar this backend parses with. Same name as the
---backend, unlike the three ECMA registrations — stated rather than derived
---for the reason `lang/lua.lua` gives: deriving it works here and is wrong
---there.
M.grammar = "zig"

M.emits_calls = true
M.call_family = "zig"

---Each file is its own struct; without this every node shares the empty package, and `std` would count as inside it.
---@param node Docmap.Node
---@return string
function M.call_package(node)
  return node.path
end

---Zig documents a declaration with a `///` block and has no per-parameter
---form — no `@param`, by design rather than by omission, the same way it has
---no block comment. So a Zig function is judged on its summary alone; before
---this field existed every one of them scored undocumented forever, however
---carefully written.
M.param_docs = false

---@type string[]
M.extensions = { "zig" }

---A Zig file's identity is its path, so nothing tag-shaped can be missing.
M.module_tag = false

---What opens a comment. Zig has no block comment at all — deliberately, per
---its own language reference — so there is nothing to declare in the second
---field, and `core/markers.lua` needs only the first.
M.line_comments = { "//" }

---@type { [1]: string, [2]: string }[]
M.block_comments = {}

---@param filename string
---@return boolean
function M.is_source(filename)
  return filename:match("%.zig$") ~= nil
end

---Where this backend's sources live under `root`, or `nil`.
---
---`build.zig` sits at the repository root by convention and is a Zig file
---itself, so its presence is the strongest single signal that a tree is a
---Zig project — but it says nothing about where the *sources* are, which is
---why the roots below are still checked in order.
---@param root string
---@return string?
function M.detect_source(root)
  local safe_fs = require("docmap.core.safe_fs")
  local function holds_zig(dir)
    for _, entry in ipairs(safe_fs.entries(root, dir)) do
      local name, kind = entry.name, entry.type
      if kind ~= "directory" and M.is_source(name) then
        return true
      end
    end
    return false
  end

  for _, candidate in ipairs({ "src", "lib", "source" }) do
    if holds_zig(root .. "/" .. candidate) then
      return candidate
    end
  end
  -- A single-file package with `build.zig` and its source beside it, which
  -- is the shape of most small Zig projects.
  if holds_zig(root) then
    return "."
  end
  return nil
end

---Comment text with its marker removed.
---@param line string
---@return string
local function strip(line)
  return (line:gsub("^%s*//[!/]?%s?", ""))
end

---Read a parsed file once and hand back its comment lines by row.
---
---Comments are the only thing this backend needs positionally: a doc block
---is *the run of `///` lines immediately above a declaration*, which cannot
---be answered from the declaration node alone.
---@param root TSNode
---@param src string
---@return table<integer, string> doc  # `///` text by 0-based row
---@return string[] module_doc          # `//!` lines, in order
local function comments(root, src)
  local doc, module_doc = {}, {}
  local function walk(node)
    if node:type() == "comment" then
      local srow, _, sbyte = node:start()
      local _, _, ebyte = node:end_()
      local text = src:sub(sbyte + 1, ebyte)
      if text:match("^%s*//!") then
        module_doc[#module_doc + 1] = strip(text)
      elseif text:match("^%s*///") then
        doc[srow] = strip(text)
      end
      return
    end
    for child in node:iter_children() do
      walk(child)
    end
  end
  walk(root)
  return doc, module_doc
end

---The `///` block directly above `row`, joined.
---@param doc table<integer, string>
---@param row integer
---@return string
local function doc_above(doc, row)
  local lines = {}
  local r = row - 1
  while doc[r] do
    table.insert(lines, 1, doc[r])
    r = r - 1
  end
  return table.concat(lines, "\n")
end

---@param path string
---@return string?
local function read(path)
  local fd = io.open(path, "rb")
  if not fd then
    return nil
  end
  local src = fd:read("*a")
  fd:close()
  return src
end

---@param src string
---@return TSNode?, string?
local function parse(src)
  local ok, parser = pcall(vim.treesitter.get_string_parser, src, M.grammar)
  if not ok or not parser then
    return nil
  end
  local ok_parse, trees = pcall(function()
    return parser:parse()
  end)
  if not ok_parse or not trees or not trees[1] then
    return nil
  end
  return trees[1]:root()
end

---@param path string
---@return Docmap.Header
function M.parse_header(path)
  local empty = { module = nil, summary = "", body = "", tags = {} }
  local src = read(path)
  if not src then
    return empty
  end
  local root = parse(src)
  if not root then
    return empty
  end
  local _, module_doc = comments(root, src)
  if #module_doc == 0 then
    return empty
  end
  local prose = table.concat(module_doc, "\n")
  local summary = require("docmap.core.scan").split_summary(prose)
  return {
    -- No module tag exists in Zig; the path is the identity.
    module = nil,
    summary = summary,
    body = prose,
    tags = {},
  }
end

---Whether a declaration node is exported.
---
---Read off the node's own leading token rather than from its text: `pub`
---inside a doc comment or a string would otherwise make a private function
---look public.
---@param node TSNode
---@param src string
---@return boolean
local function is_pub(node, src)
  local _, _, sbyte = node:start()
  return src:sub(sbyte + 1, sbyte + 4) == "pub "
end

---@type table<string, boolean>
local CONTAINERS = {
  source_file = true,
  struct_declaration = true,
  enum_declaration = true,
  union_declaration = true,
  opaque_declaration = true,
}

---Every call site of one file.
---@param root TSNode
---@param src string
---@return Docmap.RawCall[]
local function calls_of(root, src)
  local function text(node)
    local _, _, sbyte = node:start()
    local _, _, ebyte = node:end_()
    return src:sub(sbyte + 1, ebyte)
  end

  local function named(node, kind)
    for child in node:iter_children() do
      if child:type() == kind then
        return child
      end
    end
    return nil
  end

  -- What each container and block declares. A name is looked up from where it is written outwards, through these
  -- only: a `const` of a sibling container or of another function is not visible.
  local scopes = {}
  local function scope_of(node)
    local id = node:id()
    local held = scopes[id]
    if not held then
      held = { container = CONTAINERS[node:type()] == true, members = {}, decls = {} }
      scopes[id] = held
    end
    return held
  end

  local function declare(node, scope, container)
    local kind = node:type()
    if CONTAINERS[kind] then
      scope = scope_of(node)
      container = scope
    elseif kind == "block" then
      scope = scope_of(node)
    elseif kind == "function_declaration" then
      local name = named(node, "identifier")
      if name and container then
        container.members[text(name)] = true
      end
    elseif kind == "variable_declaration" and scope then
      local name = named(node, "identifier")
      local value = node:named_child(node:named_child_count() - 1)
      if name and value then
        local written = text(value)
        local target, rest = written:match('^@import%(%s*"([^"]+)"%s*%)(.*)$')
        local decl
        if target then
          decl = { kind = "import", module = target, member = rest ~= "" and rest or nil }
        elseif written:match("^@This%(%s*%)$") then
          decl = { kind = "this", scope = container }
        elseif CONTAINERS[value:type()] then
          decl = { kind = "type", id = value:id() }
        else
          -- Any other value: the name is taken, and it is nothing a call can be placed in.
          decl = { kind = "other" }
        end
        scope.decls[text(name)] = decl
      end
    end
    for child in node:iter_children() do
      declare(child, scope, container)
    end
  end
  declare(root, nil, nil)

  local function lookup(chain, name)
    while chain do
      local decl = chain.scope.decls[name]
      if decl then
        return decl
      end
      chain = chain.up
    end
    return nil
  end

  local function nearest_container(chain)
    while chain and not chain.scope.container do
      chain = chain.up
    end
    return chain and chain.scope
  end

  ---The nearest container around the call that declares `name`, as Zig looks a bare name up.
  local function visible(chain, name)
    while chain do
      if chain.scope.container and chain.scope.members[name] then
        return true
      end
      chain = chain.up
    end
    return false
  end

  ---The container a written type stands for, or nil for a type this file does not hold.
  local function type_scope(chain, written)
    if written:match("^@This%(%s*%)$") then
      return nearest_container(chain)
    end
    local decl = lookup(chain, written)
    if decl then
      if decl.kind == "this" then
        return decl.scope
      end
      return decl.kind == "type" and scopes[decl.id] or nil
    end
    return written == "Self" and nearest_container(chain) or nil
  end

  ---The container whose functions `of.f()` names: `self`, `Self`, `@This()` or a type of this file.
  ---@param receiver string? The written type of the enclosing function's `self` parameter.
  local function container_named(chain, of, receiver)
    if of ~= "self" then
      return type_scope(chain, of)
    end
    local decl = lookup(chain, of)
    if decl and decl.kind ~= "other" then
      return type_scope(chain, of)
    end
    -- A parameter says its type; a local called `self` (`var self = T{}`) stands for the container around it.
    if decl or not receiver then
      return nearest_container(chain)
    end
    -- `*const Self` and `?*Self` name the type behind the pointer.
    local written, changed = receiver, 1
    while changed > 0 do
      local marks, consts
      written, marks = written:gsub("^[%*%?%s]+", "")
      written, consts = written:gsub("^const%s+", "")
      changed = marks + consts
    end
    return type_scope(chain, written)
  end

  ---The written type of the parameter `self`, or nil without one.
  local function self_type(fn)
    local params = named(fn, "parameters")
    if not params then
      return nil
    end
    for param in params:iter_children() do
      local name = param:type() == "parameter" and param:field("name")[1]
      if name and text(name) == "self" then
        local written = param:field("type")[1]
        return written and text(written) or "anytype"
      end
    end
    return nil
  end

  local out = {}

  ---@param node TSNode A `call_expression`.
  ---@param from string
  local function record(node, from, chain, receiver)
    local head = node:field("function")[1]
    if not head then
      return
    end

    local callee, targets, external = text(head), nil, nil
    if head:type() == "identifier" then
      if visible(chain, callee) then
        targets = { { { name = callee } } }
      end
    elseif head:type() == "field_expression" then
      local object, member = head:field("object")[1], head:field("member")[1]
      if not object or not member then
        return
      end
      local name = text(member)
      local of = text(object)
      local into = container_named(chain, of, receiver)
      if into then
        -- Only that container: `self.f()` never reaches a function further out.
        if into.members[name] then
          targets = { { { name = name } } }
        end
      else
        -- `other.f()` or `std.debug.print()`: the root of the chain decides.
        local root_name = of:match("^([%a_][%w_]*)")
        local import = root_name and lookup(chain, root_name)
        if not import or import.kind ~= "import" then
          return
        end
        if import.module:match("%.zig$") then
          -- `const T = @import("t.zig").T;` is a nested type, whose methods have bare names here.
          if object:type() == "identifier" and not import.member then
            local file = import.module
            if file:sub(1, 3) ~= "../" then
              file = "./" .. file
            end
            targets = { { { file = file, name = name } } }
          end
        else
          local path = (import.member or "") .. of:sub(#root_name + 1)
          targets = {}
          external = {
            module = import.module,
            member = (path ~= "" and (path:sub(2) .. ".") or "") .. name,
          }
        end
      end
    end
    if targets then
      out[#out + 1] = {
        callee = (callee:gsub("%s+", "")),
        from_fn = from,
        line = node:start() + 1,
        targets = targets,
        external = external,
      }
    end
  end

  local function walk(node, from, chain, receiver)
    local kind = node:type()
    if CONTAINERS[kind] then
      chain, receiver = { scope = scope_of(node), up = chain }, nil
    elseif kind == "block" then
      chain = { scope = scope_of(node), up = chain }
    elseif kind == "function_declaration" then
      local name = named(node, "identifier")
      from = name and text(name) or from
      receiver = self_type(node)
    elseif kind == "call_expression" and from then
      record(node, from, chain, receiver)
    end
    for child in node:iter_children() do
      walk(child, from, chain, receiver)
    end
  end
  walk(root, nil, nil, nil)
  return out
end

---@param path string
---@return Docmap.FunctionInfo[], Docmap.RawCall[], Docmap.RawRequire[], Docmap.SymbolInfo[], table[], Docmap.EndpointSpec[], integer, Docmap.BindingSpec[]
function M.scan_file(path)
  local src = read(path)
  if not src then
    return {}, {}, {}, {}, {}, {}, 0, {}
  end
  local _, newlines = src:gsub("\n", "")
  local lines = #src == 0 and 0 or (newlines + (src:sub(-1) == "\n" and 0 or 1))

  local root = parse(src)
  if not root then
    return {}, {}, {}, {}, {}, {}, lines, {}
  end

  local doc = comments(root, src)
  local fns, requires, symbols = {}, {}, {}

  local function text(node)
    local _, _, sbyte = node:start()
    local _, _, ebyte = node:end_()
    return src:sub(sbyte + 1, ebyte)
  end

  local function named_child(node, kind)
    for child in node:iter_children() do
      if child:type() == kind then
        return child
      end
    end
    return nil
  end

  local function walk(node)
    local kind = node:type()

    if kind == "function_declaration" then
      local name_node = named_child(node, "identifier")
      if name_node then
        local srow = node:start()
        local params = named_child(node, "parameters")
        local sig = text(name_node) .. (params and text(params) or "()")
        local prose = doc_above(doc, srow)
        fns[#fns + 1] = {
          name = text(name_node),
          signature = sig,
          line = srow + 1,
          summary = require("docmap.core.scan").split_summary(prose),
          body = prose,
          params = {},
          returns = {},
          -- Visibility from the grammar, not from a naming convention.
          internal = not is_pub(node, src),
          see = {},
          overload = {},
          todo = {},
          bug = {},
          test = {},
        }
      end
    elseif
      kind == "variable_declaration"
      and node:parent()
      and node:parent():type() == "source_file"
    then
      -- **Module scope only**, anchored on the parent being the file rather
      -- than by walking ancestors: a `const seen = ...` inside a function
      -- body is an implementation detail, the same line `core/symbols.lua`
      -- draws for Lua by anchoring its query on `(chunk ...)`.
      local name_node = named_child(node, "identifier")
      local whole = text(node)
      -- `const other = @import("other.zig");` is a *dependency*, and the
      -- branch above already emits it as a require edge. Reporting it here
      -- as well would be the same fact in two places, which is the shape
      -- `core/symbols.lua` names as the reason it skips Lua's own
      -- `local fs = require(...)`.
      local is_import = whole:match("@import%s*%(") ~= nil
      if name_node and not is_import then
        local keyword = named_child(node, "const") and "constant" or "binding"
        local prose = doc_above(doc, node:start())
        symbols[#symbols + 1] = {
          name = text(name_node),
          kind = keyword,
          -- The declaration itself, whitespace-collapsed and bounded --
          -- the same 60-character detail every other backend's constants
          -- carry, so one column of the Index tab reads alike across
          -- languages.
          detail = (whole:gsub("%s+", " ")):gsub(";%s*$", ""):sub(1, 60),
          summary = require("docmap.core.scan").split_summary(prose),
          line = node:start() + 1,
        }
      end
    elseif kind == "builtin_function" then
      local raw = text(node)
      local target = raw:match('^@import%("([^"]+)"%)')
      if target then
        requires[#requires + 1] = { module = target, line = node:start() + 1 }
      end
    end

    for child in node:iter_children() do
      walk(child)
    end
  end
  walk(root)

  return fns, calls_of(root, src), requires, symbols, {}, {}, lines, {}
end

require("docmap.core.lang_registry").register(M.name, M)

return M
