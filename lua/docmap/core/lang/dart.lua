---@module 'docmap.core.lang.dart'
--- Dart, registered as a language backend — the eighteenth.
---
--- **The one language where the leading underscore is a fact.** Lua, the
--- ECMA family and Python all use `_name` as a *convention* — a claim the
--- author makes that nothing enforces. In Dart the compiler enforces it: an
--- identifier beginning with `_` is private to its library and genuinely
--- unreachable from outside, no annotation involved. So Dart's visibility
--- costs nothing to read and cannot be wrong, which puts it beside Go's
--- capitalisation rather than beside Python's habit.
---
--- **`param_docs = false`, the fifth to declare it.** dartdoc is Markdown
--- prose; a parameter is referred to with `[x]` inside a sentence, not
--- documented in a slot. There is no `@param` and no `- Parameter x:`, so
--- judging Dart by per-parameter documentation would report every
--- well-documented package as documenting nothing — the wrongness this field
--- exists to prevent. Nothing is parsed here either, which puts Dart with
--- Zig, Go, Rust and assembly rather than with Ruby, where there was
--- something to show but not to judge.
---
--- **The grammar names doc comments outright.** `documentation_comment` is
--- its own node type, distinct from `comment` — so unlike every other
--- backend here, this one needs no pattern to tell documentation from a
--- note. The `///` and `//` distinction is the parser's, not ours.
---
--- **The top level is flat**, which is a shape nothing else here has: a
--- top-level function is a `function_signature` followed by a sibling
--- `function_body`, and a top-level constant is a `const_builtin`, a
--- `type_identifier` and a `static_final_declaration_list` in a row, ending
--- at a bare `;`. There is no node wrapping any of it. So the walk carries a
--- little state instead of descending — noted here because it looks like an
--- oversight and is not.
---
--- **A `.dart` file is a library**, and the path is the identity. Relative
--- imports name a file and resolve; `package:` and `dart:` name somebody
--- else's library and do not.

--- **Call scope** (`core/type_calls.lua` walks the file, the lookup is Dart's own). `name()` and `this.name()`
--- are a method of the class around them; otherwise `name` is a top-level function or a class of this file, of a
--- `part` of the library, or of a relative import (`show`, `hide` and `as` honoured; a `_private` name never crosses
--- an import). `C()`, `C.named()` and `C.method()` are looked up the same way. Not resolved: a call on a value
--- (`x.run()`, `list.map()`), `super`, cascades, inherited, mixed-in and extension members, anything behind a
--- `package:` import or an `export`. A constructor with a body is not recorded as a function, so neither it nor
--- what it calls has an edge.

local M = {}

M.name = "dart"

M.grammar = "dart"

---@type string[]
M.extensions = { "dart" }

---A Dart library is its file. Nothing tag-shaped can be missing.
M.module_tag = false

---@type string[]
M.line_comments = { "//" }

---@type { [1]: string, [2]: string }[]
M.block_comments = { { "/*", "*/" } }

---**dartdoc has no per-parameter form.** A parameter is referred to as `[x]`
---inside Markdown prose, which is a cross-reference rather than a slot —
---there is nothing to count and nothing to match against a signature.
M.param_docs = false

---@param filename string
---@return boolean
function M.is_source(filename)
  return filename:match("%.dart$") ~= nil
end

---Where this backend's sources live under `root`, or `nil`.
---
---`lib/` is the pub convention and is what every package publishes from —
---required by the tooling rather than merely preferred, since only `lib/` is
---importable by a dependent package.
---@param root string
---@return string?
function M.detect_source(root)
  local safe_fs = require("docmap.core.safe_fs")

  ---@param dir string
  ---@param depth integer
  ---@return boolean
  local function holds_dart(dir, depth)
    local subdirs = {}
    for _, entry in ipairs(safe_fs.entries(root, dir)) do
      local name, kind = entry.name, entry.type
      if kind ~= "directory" and M.is_source(name) then
        return true
      end
      -- Not into a link: see `Docmap.LangBackend.detect_source`.
      if kind == "directory" and not entry.link and name:sub(1, 1) ~= "." and name ~= "build" then
        subdirs[#subdirs + 1] = dir .. "/" .. name
      end
    end
    if depth > 0 then
      for _, sub in ipairs(subdirs) do
        if holds_dart(sub, depth - 1) then
          return true
        end
      end
    end
    return false
  end

  for _, candidate in ipairs({ "lib", "src", "bin" }) do
    if holds_dart(root .. "/" .. candidate, 1) then
      return candidate
    end
  end
  if holds_dart(root, 1) then
    return "."
  end
  return nil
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
---@return TSNode?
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

---@param node TSNode
---@param src string
---@return string
local function text_of(node, src)
  local _, _, sbyte = node:start()
  local _, _, ebyte = node:end_()
  return src:sub(sbyte + 1, ebyte)
end

---@param node TSNode
---@param kind string
---@return TSNode?
local function child_of(node, kind)
  for child in node:iter_children() do
    if child:type() == kind then
      return child
    end
  end
  return nil
end

---Every `///` run in the file, keyed by the row it ends on.
---
---**The grammar does the telling-apart.** `documentation_comment` is its own
---node type here, distinct from `comment`, so this needs no pattern to know
---which comments are documentation — the only backend of the eighteen where
---that is true.
---@param root TSNode
---@param src string
---@return table<integer, string[]>
local function doc_runs(root, src)
  local by_row = {}
  local function walk(node)
    if node:type() == "documentation_comment" then
      local srow = node:start()
      local body = text_of(node, src):match("^///%s?(.*)$") or ""
      local previous = by_row[srow - 1]
      if previous then
        by_row[srow - 1] = nil
        previous[#previous + 1] = body
        by_row[srow] = previous
      else
        by_row[srow] = { body }
      end
      return
    end
    for child in node:iter_children() do
      walk(child)
    end
  end
  walk(root)
  return by_row
end

---The `///` block above `row`, as prose.
---@param runs table<integer, string[]>
---@param row integer 0-based row of the documented declaration.
---@return string
local function doc_above(runs, row)
  local lines = runs[row - 1]
  if not lines then
    return ""
  end
  local kept = {}
  for _, line in ipairs(lines) do
    kept[#kept + 1] = (line:gsub("%s+$", ""))
  end
  while kept[#kept] == "" do
    table.remove(kept)
  end
  return table.concat(kept, "\n")
end

---Whether a Dart identifier is library-private.
---
---**The compiler enforces this**, which is what separates Dart from every
---other language here that uses a leading underscore. In Lua, JavaScript and
---Python `_name` is a request; in Dart it is unreachable from outside the
---library, full stop. So this is a fact read off the name, in the same class
---as Go's capitalisation rather than as a naming heuristic.
---@param name string
---@return boolean
local function is_internal(name)
  return name:sub(1, 1) == "_"
end

---@param node TSNode? `formal_parameter_list`
---@param src string
---@return string[]
local function param_names(node, src)
  local out = {}
  if not node then
    return out
  end
  local function collect(list)
    for child in list:iter_children() do
      local kind = child:type()
      if kind == "formal_parameter" then
        -- The declared name is the last identifier in the parameter: a
        -- `String s` has the type first, and `this.name` has the receiver.
        local last = nil
        for part in child:iter_children() do
          local pk = part:type()
          if pk == "identifier" then
            last = part
          end
        end
        if last then
          out[#out + 1] = text_of(last, src)
        else
          out[#out + 1] = (text_of(child, src):gsub("%s+", " "))
        end
      elseif
        kind == "optional_formal_parameters"
        or kind == "named_formal_parameters"
        or kind == "optional_positional_formal_parameters"
      then
        -- `{named}` and `[positional]` groups nest one level deeper. Dart
        -- uses both heavily, so missing them would drop most of Flutter's
        -- parameters.
        collect(child)
      end
    end
  end
  collect(node)
  return out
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

  -- **The file's summary is the first type's**, the answer C#, PHP, Kotlin
  -- and Swift all give. Dart's own `library` directive can carry a doc
  -- comment and almost nobody writes one, so this is the reading that finds
  -- something in a real package.
  --
  -- A license banner is a `//` comment, which the grammar already calls
  -- `comment` rather than `documentation_comment` — so it is skipped without
  -- a rule.
  local runs = doc_runs(root, src)
  local prose = ""
  for child in root:iter_children() do
    local kind = child:type()
    if
      kind == "class_definition"
      or kind == "mixin_declaration"
      or kind == "extension_declaration"
      or kind == "enum_declaration"
    then
      prose = doc_above(runs, child:start())
      break
    end
  end
  if prose == "" then
    return empty
  end
  return {
    module = nil,
    summary = require("docmap.core.scan").split_summary(prose),
    body = prose,
    tags = {},
  }
end

M.emits_calls = true

---@type table<string, boolean>
local SCOPES = {
  class_definition = true,
  mixin_declaration = true,
  extension_declaration = true,
  enum_declaration = true,
}

---@type table<string, boolean>
local FUNCTIONS = {
  function_body = true,
  function_expression = true,
  local_function_declaration = true,
}

---@type table<string, boolean>
local NAMED = {
  initialized_identifier = true,
  initialized_variable_definition = true,
  static_final_declaration = true,
  formal_parameter = true,
}

---Every identifier that names a parameter below `node`.
---@param node TSNode
---@param src string
---@param out string[]
local function parameters_of(node, src, out)
  if node:type() == "formal_parameter" then
    local name = node:field("name")[1] or child_of(node, "identifier")
    if name then
      out[#out + 1] = text_of(name, src)
    end
    return
  end
  for child in node:iter_children() do
    if child:type() ~= "function_body" then
      parameters_of(child, src, out)
    end
  end
end

---The chain of names a `selector` with arguments closes: `a`, `.b`, `()` are siblings in this grammar.
---@param node TSNode
---@param src string
---@return string?
local function callee_of(node, src)
  local names = {}
  local current = node:prev_named_sibling()
  while current do
    local kind = current:type()
    if kind == "identifier" or kind == "this" then
      table.insert(names, 1, text_of(current, src))
      return table.concat(names, ".")
    end
    -- Anything else ends the chain: a `super`, a call's own arguments, an index.
    local step = kind == "selector"
      and (
        child_of(current, "unconditional_assignable_selector")
        or child_of(current, "conditional_assignable_selector")
      )
    local name = step and child_of(step, "identifier")
    if not name then
      return nil
    end
    table.insert(names, 1, text_of(name, src))
    current = current:prev_named_sibling()
  end
  return nil
end

---@class Docmap.DartImport
---@field target string Relative specifier.
---@field prefix string?
---@field show table<string, boolean>?
---@field hide table<string, boolean>

---The files whose names this one sees: relative imports, and the parts of its library.
---@param root TSNode
---@param src string
---@return Docmap.DartImport[] imports
---@return string[] parts
local function library_of(root, src)
  local imports, parts = {}, {}

  ---@param text string
  ---@return string?
  local function relative(text)
    local target = text:match("'([^']+)'") or text:match('"([^"]+)"')
    if not target or target:match("^%a+:") then
      return nil
    end
    return target:match("^%.%.?/") and target or ("./" .. target)
  end

  for child in root:iter_children() do
    local kind = child:type()
    local text = text_of(child, src)
    if kind == "import_or_export" and text:match("^%s*import%f[%W]") then
      local target = relative(text)
      if target then
        local import = { target = target, hide = {} }
        -- What follows the URI: `as p`, `show a, b`, `hide c`.
        local clauses = text:gsub("^.-['\"].-['\"]", ""):gsub(";%s*$", "")
        local mode
        for word in clauses:gmatch("[%w_$]+") do
          if word == "as" or word == "show" or word == "hide" then
            mode = word
            if word == "show" then
              import.show = import.show or {}
            end
          elseif mode == "as" then
            import.prefix = word
          elseif mode == "show" then
            import.show[word] = true
          elseif mode == "hide" then
            import.hide[word] = true
          end
        end
        imports[#imports + 1] = import
      end
    elseif kind == "part_directive" or kind == "part_of_directive" then
      local target = relative(text)
      if target then
        parts[#parts + 1] = target
      end
    end
  end
  return imports, parts
end

---What the calls of a file are looked up with.
---@param root TSNode
---@param src string
---@return Docmap.TypeCallsLang
local function call_rules(root, src)
  local imports, parts_of_library = library_of(root, src)
  local prefixes = {}
  for _, import in ipairs(imports) do
    if import.prefix then
      prefixes[import.prefix] = true
    end
  end

  ---The tiers past this file: the library's parts, then the imports under `prefix`.
  ---@param names string[] Declared names to look for, all starting with what `show`/`hide` name.
  ---@param prefix string?
  ---@param tiers Docmap.CallTarget[][]
  local function outside(names, prefix, tiers)
    local head = names[1]:match("^[^.]+")
    local own, imported = {}, {}
    for _, name in ipairs(names) do
      if not prefix then
        for _, file in ipairs(parts_of_library) do
          own[#own + 1] = { file = file, name = name }
        end
      end
      for _, import in ipairs(imports) do
        local visible = import.prefix == prefix
          and not import.hide[head]
          and (not import.show or import.show[head])
          and head:sub(1, 1) ~= "_"
        if visible then
          imported[#imported + 1] = { file = import.target, name = name }
        end
      end
    end
    if #own > 0 then
      tiers[#tiers + 1] = own
    end
    if #imported > 0 then
      tiers[#tiers + 1] = imported
    end
  end

  return {
    values_callable = true,
    top_level = true,

    ctor_name = function(type_name)
      return type_name
    end,

    is_function = function(node)
      return FUNCTIONS[node:type()] == true
    end,

    declared = function(node)
      local kind = node:type()
      local out = {}
      if kind == "function_body" then
        -- The parameters are in the signature before the body, not inside it.
        local signature = node:prev_named_sibling()
        if signature then
          parameters_of(signature, src, out)
        end
      elseif kind == "function_expression" then
        parameters_of(node, src, out)
      elseif NAMED[kind] and kind ~= "formal_parameter" then
        local name = node:field("name")[1] or child_of(node, "identifier")
        if name then
          out[#out + 1] = text_of(name, src)
        end
      elseif kind == "for_loop_parts" then
        local name = node:field("name")[1]
        if name then
          out[#out + 1] = text_of(name, src)
        end
      elseif
        kind == "catch_parameters"
        or kind == "variable_pattern"
        or kind == "constant_pattern"
      then
        for child in node:iter_children() do
          if child:type() == "identifier" then
            out[#out + 1] = text_of(child, src)
          end
        end
      end
      -- A local function is a name of the body it is written in; the walk does not come here for it.
      for child in node:iter_children() do
        if child:type() == "local_function_declaration" then
          local lambda = child_of(child, "lambda_expression")
          local signature = lambda and child_of(lambda, "function_signature")
          local name = signature and child_of(signature, "identifier")
          if name then
            out[#out + 1] = text_of(name, src)
          end
        end
      end
      return out
    end,

    scope = function(node)
      if not SCOPES[node:type()] then
        return nil
      end
      local name = node:field("name")[1] or child_of(node, "identifier")
      local members = {}
      local body = child_of(node, "class_body")
        or child_of(node, "extension_body")
        or child_of(node, "enum_body")
      if body then
        for member in body:iter_children() do
          local signature = (member:type() == "method_signature" or member:type() == "declaration")
            and child_of(member, "function_signature")
          local member_name = signature and child_of(signature, "identifier")
          if member_name then
            members[text_of(member_name, src)] = true
          end
        end
      end
      return { name = name and text_of(name, src), members = members, supertypes = false }
    end,

    call = function(node)
      local kind = node:type()
      if kind == "selector" then
        if child_of(node, "argument_part") then
          return callee_of(node, src)
        end
      elseif kind == "new_expression" or kind == "const_object_expression" then
        local type_node = child_of(node, "type_identifier")
        local named = child_of(node, "identifier")
        if type_node then
          local text = text_of(type_node, src)
          return named and (text .. "." .. text_of(named, src)) or text, true
        end
      end
      return nil
    end,

    targets = function(parts, constructs, env)
      local head, last = parts[1], parts[#parts]
      local tiers = {} ---@type Docmap.CallTarget[][]

      ---`names` in this file, then past it.
      ---@param names string[]
      ---@param prefix string?
      local function anywhere(names, prefix)
        if not prefix then
          local own = {}
          for _, name in ipairs(names) do
            own[#own + 1] = { name = name }
          end
          tiers[#tiers + 1] = own
        end
        outside(names, prefix, tiers)
      end

      ---The class around the call.
      ---@return Docmap.TypeCallsScope?
      local function class_around()
        for i = #env.frames, 1, -1 do
          if env.frames[i].scope then
            return env.frames[i].scope
          end
        end
        return nil
      end

      if head == "this" then
        local scope = class_around()
        if #parts == 2 and scope and scope.members[last] then
          return { { { name = scope.name .. "." .. last } } }
        end
        return nil
      end
      -- A variable's type is not known, and a parameter may hold any function.
      for i = #env.frames, 1, -1 do
        local frame = env.frames[i]
        if frame.scope and #parts == 1 and frame.scope.members[head] then
          return { { { name = frame.scope.name .. "." .. head } } }
        end
        if frame.names[head] then
          return nil
        end
      end

      local prefix
      if prefixes[head] and #parts > 1 then
        prefix = head
        -- Not `unpack`, which the standalone build's PUC Lua does not have.
        parts = vim.list_slice(parts, 2)
      end
      if #parts == 1 then
        -- A function, or a class's unnamed constructor.
        local names = { last .. "." .. last }
        if not constructs then
          table.insert(names, 1, last)
        end
        anywhere(names, prefix)
      elseif #parts == 2 then
        anywhere({ parts[1] .. "." .. parts[2] }, prefix)
      else
        return nil
      end
      return tiers[1] and tiers or nil
    end,
  }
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

  local runs = doc_runs(root, src)
  local split = require("docmap.core.scan").split_summary
  local fns, requires, symbols = {}, {}, {}

  ---@param sig TSNode `function_signature`
  ---@param owner string?
  ---@param row integer 0-based row the declaration starts on.
  ---@param owner_kind Docmap.ScopeKind? Which declaration `owner` is, from `record_type`.
  local function record_function(sig, owner, row, owner_kind)
    local name_node = child_of(sig, "identifier")
    if not name_node then
      return
    end
    local bare = text_of(name_node, src)
    local qualified = owner and (owner .. "." .. bare) or bare
    local names = param_names(child_of(sig, "formal_parameter_list"), src)
    local prose = doc_above(runs, row)
    -- The body is a sibling of the signature (of the `method_signature` around it, in a class), so the function
    -- ends where the body does.
    local outer = sig
    if sig:parent() and sig:parent():type() == "method_signature" then
      outer = sig:parent()
    end
    local after = outer:next_named_sibling()
    local last = (after and after:type() == "function_body") and after or sig
    fns[#fns + 1] = {
      name = qualified,
      signature = qualified .. "(" .. table.concat(names, ", ") .. ")",
      line = row + 1,
      line_end = last:end_() + 1,
      summary = split(prose),
      body = prose,
      params = {},
      returns = {},
      -- The member's own name decides, not its class's: a public class
      -- routinely holds `_helper`.
      internal = is_internal(bare),
      owner = owner,
      owner_kind = owner and (owner_kind or "class") or nil,
      see = {},
      overload = {},
      todo = {},
      bug = {},
      test = {},
    }
  end

  ---@param node TSNode `class_definition` and friends.
  local function record_type(node)
    local name_node = child_of(node, "identifier")
    if not name_node then
      return
    end
    local bare = text_of(name_node, src)
    local prose = doc_above(runs, node:start())
    local head = text_of(node, src):sub(1, 60)
    symbols[#symbols + 1] = {
      name = bare,
      kind = "table",
      detail = node:type() == "class_definition"
          and (head:match("%f[%w](abstract)%f[%W]") and "abstract class" or "class")
        or (node:type():gsub("_declaration$", "")),
      summary = split(prose),
      line = node:start() + 1,
    }

    local body = child_of(node, "class_body") or child_of(node, "extension_body")
    if not body then
      return
    end
    -- A `mixin` is a class here: it groups members the same way, and what
    -- makes it a mixin is how it is *used*, which is not this field.
    ---@type Docmap.ScopeKind
    local owner_kind = node:type() == "extension_declaration" and "extension"
      or node:type() == "enum_declaration" and "enum"
      or "class"
    -- **The row a member starts on is not always the row its doc sits above.**
    -- A `method_signature` wraps the `function_signature`, and the doc run
    -- ends one row above the *outer* node — so the outer row is what is
    -- passed down.
    for member in body:iter_children() do
      local mk = member:type()
      if mk == "method_signature" then
        local sig = child_of(member, "function_signature")
        if sig then
          record_function(sig, bare, member:start(), owner_kind)
        end
      elseif mk == "declaration" then
        -- **A `declaration` is three different things**, and reading it as
        -- one costs whichever two are not that. An *abstract* method has no
        -- body, so it is a `declaration` wrapping a `function_signature`
        -- rather than a `method_signature` — and treating it as a field
        -- dropped every member of every abstract class, which is the one
        -- construct whose whole content is its members. The same node also
        -- wraps a `constructor_signature`.
        local inner_sig = child_of(member, "function_signature")
        local ctor = child_of(member, "constructor_signature")
        if inner_sig then
          record_function(inner_sig, bare, member:start(), owner_kind)
          goto continue_member
        elseif ctor then
          -- `C()` is recorded as `C.C`, `C.named()` as `C.named`: the last name is the constructor's own.
          local ids = ctor:field("name")
          local cname = ids[#ids] or child_of(ctor, "identifier")
          if cname then
            local names = param_names(child_of(ctor, "formal_parameter_list"), src)
            local cprose = doc_above(runs, member:start())
            fns[#fns + 1] = {
              name = bare .. "." .. text_of(cname, src),
              signature = bare
                .. "."
                .. text_of(cname, src)
                .. "("
                .. table.concat(names, ", ")
                .. ")",
              line = member:start() + 1,
              line_end = member:end_() + 1,
              summary = split(cprose),
              body = cprose,
              params = {},
              returns = {},
              internal = is_internal(text_of(cname, src)),
              owner = bare,
              owner_kind = owner_kind,
              see = {},
              overload = {},
              todo = {},
              bug = {},
              test = {},
            }
          end
          goto continue_member
        end
        local list = child_of(member, "initialized_identifier_list")
          or child_of(member, "static_final_declaration_list")
        local id = list
          and (child_of(list, "identifier") or child_of(list, "initialized_identifier"))
        if id and id:type() == "initialized_identifier" then
          id = child_of(id, "identifier")
        end
        if id then
          local mname = text_of(id, src)
          local text = text_of(member, src)
          local mprose = doc_above(runs, member:start())
          symbols[#symbols + 1] = {
            name = bare .. "." .. mname,
            kind = (text:match("%f[%w]final%f[%W]") or text:match("%f[%w]const%f[%W]"))
                and "constant"
              or "binding",
            detail = (text:gsub("%s+", " ")):sub(1, 60),
            summary = split(mprose),
            line = member:start() + 1,
          }
        end
      end
      ::continue_member::
    end
  end

  -- **The top level is flat.** A top-level function is a `function_signature`
  -- with a sibling `function_body`; a top-level constant is `const_builtin`,
  -- `type_identifier` and `static_final_declaration_list` in a row. Nothing
  -- wraps either, so the walk carries state rather than descending — which
  -- looks like an oversight and is the grammar's actual shape.
  local pending_const = false
  local pending_row = nil

  for child in root:iter_children() do
    local kind = child:type()

    if kind == "import_or_export" then
      local text = text_of(child, src)
      local target = text:match("'([^']+)'") or text:match('"([^"]+)"')
      if target then
        -- **Only a relative import names a file in this tree.** `package:`
        -- resolves through the pub cache and `dart:` is the SDK — both are
        -- somebody else's library, and rewriting either would be a guess.
        if
          not target:match("^package:")
          and not target:match("^dart:")
          and target:sub(1, 2) ~= "./"
          and target:sub(1, 3) ~= "../"
        then
          target = "./" .. target
        end
        requires[#requires + 1] = { module = target, line = child:start() + 1 }
      end
    elseif
      kind == "class_definition"
      or kind == "mixin_declaration"
      or kind == "extension_declaration"
      or kind == "enum_declaration"
    then
      record_type(child)
    elseif kind == "function_signature" then
      record_function(child, nil, child:start())
    elseif kind == "const_builtin" or kind == "final_builtin" then
      pending_const = true
      pending_row = child:start()
    elseif kind == "static_final_declaration_list" or kind == "initialized_identifier_list" then
      local decl = child_of(child, "static_final_declaration")
        or child_of(child, "initialized_identifier")
      local id = decl and child_of(decl, "identifier") or child_of(child, "identifier")
      if id then
        local row = pending_row or child:start()
        symbols[#symbols + 1] = {
          name = text_of(id, src),
          kind = pending_const and "constant" or "binding",
          detail = (text_of(child, src):gsub("%s+", " ")):sub(1, 60),
          summary = split(doc_above(runs, row)),
          line = row + 1,
        }
      end
    elseif kind == ";" then
      pending_const = false
      pending_row = nil
    end
  end

  local calls = require("docmap.core.type_calls").extract(
    call_rules(root, src),
    root,
    src,
    fns,
    { package = "", enclosing = {}, imports = { types = {}, members = {}, wildcards = {} } }
  )
  return fns, calls, requires, symbols, {}, {}, lines, {}
end

require("docmap.core.lang_registry").register(M.name, M)

return M
