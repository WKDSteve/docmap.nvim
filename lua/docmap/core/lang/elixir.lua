---@module 'docmap.core.lang.elixir'
--- Elixir, registered as a language backend — the twenty-first.
---
--- **The closest fit in wave 2, and the reason is that documentation is not a
--- comment here — it is a value the compiler keeps.** `@moduledoc "…"` and
--- `@doc "…"` are module attributes: real expressions, evaluated at compile
--- time, stored in the BEAM chunk and readable at runtime through
--- `Code.fetch_docs/1`. Python's docstrings were the first non-comment
--- documentation this tool met; Elixir's are the first the *compiler* takes
--- responsibility for.
---
--- One consequence worth naming: **`@doc false` is a real state**, and it is
--- not the same as absent. It means "this is public and deliberately
--- undocumented" — a hidden function, usually one that exists for another
--- module in the same library. Reading it as documentation prose would put
--- the word `false` in a summary; reading it as *no* documentation would lose
--- the author's statement. It is recorded as internal instead, which is what
--- the author meant.
---
--- **`def` and `defp` are visibility**, plainly, with nothing to infer.
--- `defp` is private to the module and unreachable from outside.
---
--- **Everything in this language is a call**, which makes the backend
--- unusually uniform. `defmodule`, `def`, `defp`, `alias`, `import`, `use`
--- and `@doc` all parse as `call` nodes distinguished only by the identifier
--- at their head — so this walks one node type and dispatches on a name,
--- where every other backend of the twenty-one matches a dozen node kinds.
--- That is Elixir being homoiconic rather than the grammar being lazy.
---
--- **Four import forms, and they mean different things.** `alias` renames,
--- `import` brings functions into scope, `require` makes macros available,
--- `use` invokes another module's `__using__` macro. All four are edges to
--- the same module and all four are recorded as such — the distinction
--- matters to a compiler and not to a dependency graph.
---
--- **Call scope.** A scope is a module (`defmodule`), of which one file may hold several. A call is `f(x)`,
--- `Mod.f(x)` or `x |> f`. A bare name is the module's own function, else one an `import` in scope brings (`only:` and
--- `except:` count). `Mod` is expanded through `alias` (plain, `as:`, `A.{B, C}`), `require ... as:`, a nested
--- `defmodule` declared above and `__MODULE__`. A `defp` is reached from its own module only. `&f/1`, `f.()`,
--- `apply/3`, calls into `:erlang` modules, `quote` blocks and macros from `use` are not followed.

local M = {}

M.name = "elixir"

M.grammar = "elixir"

M.emits_calls = true
M.call_family = "elixir"

---@type string[]
M.extensions = { "ex", "exs" }

---`defmodule` names the module, so `module` is filled from the language —
---but that is a declaration rather than a documentation tag.
M.module_tag = false

---@type string[]
M.line_comments = { "#" }

---Elixir has no block comment. A heredoc used as one is a string the
---compiler evaluates, which is exactly why `@moduledoc` works the way it
---does.
---@type { [1]: string, [2]: string }[]
M.block_comments = {}

---**ExDoc has no per-parameter form.** A function's arguments are described
---in the prose of its `@doc`, and the convention for a contract is
---`@spec add(integer, integer) :: integer` — which names *types*, not
---parameters, the same shape that made Haskell's signature unusable for
---this. Seventh language to declare it.
M.param_docs = false

---@param filename string
---@return boolean
function M.is_source(filename)
  return filename:match("%.ex$") ~= nil or filename:match("%.exs$") ~= nil
end

---Where this backend's sources live under `root`, or `nil`.
---
---`lib/` is Mix's, and it is where every Elixir project puts its code —
---`test/` holds `.exs` and is deliberately not preferred over it.
---@param root string
---@return string?
function M.detect_source(root)
  local safe_fs = require("docmap.core.safe_fs")

  ---@param dir string
  ---@param depth integer
  ---@return boolean
  local function holds_ex(dir, depth)
    local subdirs = {}
    for _, entry in ipairs(safe_fs.entries(root, dir)) do
      local name, kind = entry.name, entry.type
      if kind ~= "directory" and M.is_source(name) then
        return true
      end
      -- Not into a link: see `Docmap.LangBackend.detect_source`.
      if kind == "directory" and not entry.link and name:sub(1, 1) ~= "." and name ~= "_build" then
        subdirs[#subdirs + 1] = dir .. "/" .. name
      end
    end
    if depth > 0 then
      for _, sub in ipairs(subdirs) do
        if holds_ex(sub, depth - 1) then
          return true
        end
      end
    end
    return false
  end

  for _, candidate in ipairs({ "lib", "src" }) do
    if holds_ex(root .. "/" .. candidate, 1) then
      return candidate
    end
  end
  if holds_ex(root, 1) then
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

---The head identifier of a `call`, or `nil`.
---@param node TSNode
---@param src string
---@return string?
local function call_name(node, src)
  if node:type() ~= "call" then
    return nil
  end
  local id = child_of(node, "identifier")
  return id and text_of(id, src) or nil
end

---An attribute's name and its argument text, for a `unary_operator` holding
---`@name value`.
---@param node TSNode
---@param src string
---@return string? name
---@return string? value
local function attribute(node, src)
  if node:type() ~= "unary_operator" then
    return nil, nil
  end
  local call = child_of(node, "call")
  if not call then
    -- `@moduledoc` with no argument parses as `@` plus a bare identifier.
    local id = child_of(node, "identifier")
    return id and text_of(id, src) or nil, nil
  end
  local name = call_name(call, src)
  local args = child_of(call, "arguments")
  return name, args and text_of(args, src) or nil
end

---The prose inside a `@doc`/`@moduledoc` argument.
---
---**`@doc false` is a state, not a string**, and it is returned as such:
---the author is saying "public and deliberately undocumented", usually for a
---function another module in the same library calls. Reading it as prose
---would put the word `false` in a summary; reading it as absent would lose
---what the author said.
---@param value string?
---@return string prose
---@return boolean hidden
local function doc_text(value)
  if not value then
    return "", false
  end
  local trimmed = value:gsub("^%s+", ""):gsub("%s+$", "")
  if trimmed == "false" then
    return "", true
  end

  -- A heredoc (`"""`) is the usual form; a plain string is legal too.
  local body = trimmed:match('^"""%s*\n(.-)%s*"""$') or trimmed:match('^"(.*)"$') or trimmed
  local lines = {}
  local indent = nil
  for line in (body .. "\n"):gmatch("([^\n]*)\n") do
    line = line:gsub("\r$", "")
    lines[#lines + 1] = line
    if line:match("%S") then
      local n = #(line:match("^(%s*)"))
      if not indent or n < indent then
        indent = n
      end
    end
  end
  if indent and indent > 0 then
    for i, line in ipairs(lines) do
      lines[i] = line:sub(indent + 1)
    end
  end
  while lines[1] == "" do
    table.remove(lines, 1)
  end
  while lines[#lines] == "" do
    table.remove(lines)
  end
  return table.concat(lines, "\n"), false
end

---The name a `def`/`defp` head declares, and its parameter names.
---@param call TSNode The `def`/`defp` call.
---@param src string
---@return string? name
---@return string[] params
local function head_of(call, src)
  local args = child_of(call, "arguments")
  if not args then
    return nil, {}
  end
  -- `def add(x, y), do: …` — the head is the first argument, itself a call.
  for child in args:iter_children() do
    local kind = child:type()
    if kind == "call" then
      local name = call_name(child, src)
      local names = {}
      local inner = child_of(child, "arguments")
      if inner then
        for p in inner:iter_children() do
          local pk = p:type()
          if pk == "identifier" then
            names[#names + 1] = text_of(p, src)
          elseif pk ~= "," and pk ~= "(" and pk ~= ")" then
            names[#names + 1] = (text_of(p, src):gsub("%s+", " "))
          end
        end
      end
      return name, names
    end
    if kind == "identifier" then
      -- `def hidden_from_docs, do: 1` — a head with no parameter list.
      return text_of(child, src), {}
    end
    if kind == "binary_operator" then
      -- `def add(x, y) when is_integer(x), do: …` — a guard wraps the head.
      local lhs = child_of(child, "call") or child_of(child, "identifier")
      if lhs then
        if lhs:type() == "identifier" then
          return text_of(lhs, src), {}
        end
        local name = call_name(lhs, src)
        local names = {}
        local inner = child_of(lhs, "arguments")
        if inner then
          for p in inner:iter_children() do
            if p:type() == "identifier" then
              names[#names + 1] = text_of(p, src)
            end
          end
        end
        return name, names
      end
    end
  end
  return nil, {}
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

  for child in root:iter_children() do
    if call_name(child, src) == "defmodule" then
      local args = child_of(child, "arguments")
      local alias = args and child_of(args, "alias")
      local module = alias and (text_of(alias, src):gsub("%s+", "")) or nil

      local body = child_of(child, "do_block")
      local prose = ""
      if body then
        for stmt in body:iter_children() do
          local name, value = attribute(stmt, src)
          if name == "moduledoc" then
            prose = (doc_text(value))
            break
          end
        end
      end
      if prose == "" and not module then
        return empty
      end
      return {
        module = module,
        summary = require("docmap.core.scan").split_summary(prose),
        body = prose,
        tags = {},
      }
    end
  end
  return empty
end

---@type table<string, boolean>
local DEFINITIONS = { def = true, defp = true, defmacro = true, defmacrop = true }

---The names an `only:` or `except:` list of an `import` holds, or nil without one.
---@param arguments TSNode
---@param src string
---@return table<string, boolean>? only
---@return table<string, boolean>? except
local function import_filter(arguments, src)
  local text = text_of(arguments, src)
  local function names(option)
    local list = text:match(option .. ":%s*(%b[])")
    if not list then
      return nil
    end
    local out = {}
    for name in list:gmatch("([%w_?!]+):") do
      out[name] = true
    end
    return out
  end
  return names("only"), names("except")
end

---The name of the function a `def` head declares.
---@param head TSNode
---@param src string
---@return string?
local function declared_name(head, src)
  if head:type() == "binary_operator" then
    head = head:named_child(0)
  end
  if not head then
    return nil
  end
  if head:type() == "identifier" then
    return text_of(head, src)
  end
  local target = head:type() == "call" and head:field("target")[1]
  return target and target:type() == "identifier" and text_of(target, src) or nil
end

---Every call site of one file.
---@param root TSNode
---@param src string
---@param fns Docmap.FunctionInfo[]
---@return Docmap.RawCall[]
local function calls_of(root, src, fns)
  local known = {}
  for _, fn in ipairs(fns) do
    known[fn.name] = fn
  end

  local out = {}

  ---An alias written short, expanded to the module it stands for.
  ---@param written string
  ---@param owner string
  ---@param aliases table<string, string>
  ---@return string
  local function expand(written, owner, aliases)
    written = written:gsub("%s+", "")
    local rest = written:match("^__MODULE__(.*)$")
    if rest then
      return owner .. rest
    end
    local first, tail = written:match("^([^.]+)(.*)$")
    return aliases[first] and (aliases[first] .. tail) or written
  end

  ---@param node TSNode
  ---@param target Docmap.CallTarget[][]?
  ---@param callee string
  ---@param env table
  ---@param external Docmap.CallExternal?
  local function record(node, target, callee, env, external)
    if target then
      out[#out + 1] = {
        callee = callee,
        from_fn = env.from,
        line = node:start() + 1,
        targets = target,
        external = external,
      }
    end
  end

  ---A call without a module: this module's function, else an imported one.
  local function local_call(node, name, env)
    local own = env.owner .. "." .. name
    if known[own] then
      return record(node, { { { name = own } } }, name, env)
    end
    local tier, external = {}, nil
    for _, import in ipairs(env.imports) do
      local listed = import.only and import.only[name]
      if (not import.only or listed) and not (import.except and import.except[name]) then
        tier[#tier + 1] = { package = import.module, name = import.module .. "." .. name }
        if listed then
          external = { module = import.module, member = name }
        end
      end
    end
    if tier[1] then
      record(node, { tier }, name, env, external)
    end
  end

  local function remote_call(node, written, name, env)
    local module = expand(written, env.owner, env.aliases)
    local declared = module .. "." .. name
    local targets = { { { package = module, name = declared } } }
    local here = known[declared]
    -- Another module of this file reaches only the public functions, as from anywhere else.
    if here and (module == env.owner or not here.file_private) then
      table.insert(targets, 1, { { name = declared } })
    end
    record(node, targets, declared, env, { module = module, member = name })
  end

  local function walk(node, env)
    local kind = node:type()
    if kind == "unary_operator" then
      local operator = node:field("operator")[1]
      local written = operator and text_of(operator, src)
      -- `@spec`/`@type` read like calls, and `&Mod.fun/1` names a function without calling it.
      if written == "@" or written == "&" then
        return
      end
    elseif kind == "call" then
      local target = node:field("target")[1]
      if target and target:type() == "identifier" then
        local name = text_of(target, src)
        if name == "quote" or name == "defmodule" or DEFINITIONS[name] then
          return
        end
        if name ~= "alias" and name ~= "import" and name ~= "require" and name ~= "use" then
          local_call(node, name, env)
        end
      elseif target and target:type() == "dot" then
        local left, right = target:field("left")[1], target:field("right")[1]
        local of = left and left:type()
        local module_like = of == "alias"
          or (left and text_of(left, src) == "__MODULE__")
          or (of == "dot" and text_of(left, src):match("^__MODULE__%."))
        if module_like and right and right:type() == "identifier" then
          remote_call(node, text_of(left, src), text_of(right, src), env)
        end
      end
    elseif kind == "binary_operator" then
      local operator = node:field("operator")[1]
      local right = node:field("right")[1]
      -- `x |> helper` without parentheses is a call too.
      if operator and text_of(operator, src) == "|>" and right and right:type() == "identifier" then
        local_call(right, text_of(right, src), env)
      end
    end
    for child in node:iter_children() do
      walk(child, env)
    end
  end

  ---@param body TSNode The `do_block` of a module.
  ---@param owner string
  ---@param outer_aliases table<string, string>
  ---@param outer_imports table[]
  local function walk_module(body, owner, outer_aliases, outer_imports)
    local aliases = setmetatable({}, { __index = outer_aliases })
    local imports = vim.list_slice(outer_imports)

    ---`alias`, `import` and a nested `defmodule` change what later names mean.
    local function directive(stmt)
      local name = call_name(stmt, src)
      local arguments = child_of(stmt, "arguments")
      if not arguments then
        return
      end
      local first = arguments:named_child(0)
      if not first then
        return
      end
      if name == "alias" or name == "require" then
        local as = text_of(arguments, src):match("as:%s*([%w_]+)")
        -- `require` names a module anew only with `as:`.
        if name == "require" and not as then
          return
        end
        local left, right = nil, nil
        if first:type() == "dot" then
          left, right = first:field("left")[1], first:field("right")[1]
        end
        if first:type() == "alias" or (right and right:type() == "alias") then
          -- `alias A.B`, and `alias __MODULE__.B`, which the grammar reads as a dot.
          local full = expand(text_of(first, src), owner, aliases)
          local short = as or full:match("([^.]+)$")
          if short then
            aliases[short] = full
          end
        elseif left and right then
          -- `alias A.B.{C, D}`
          local prefix = expand(text_of(left, src), owner, aliases)
          for part in right:iter_children() do
            if part:type() == "alias" then
              local written = text_of(part, src):gsub("%s+", "")
              local short = written:match("([^.]+)$")
              if short then
                aliases[short] = prefix .. "." .. written
              end
            end
          end
        end
      elseif name == "import" and first:type() == "alias" then
        local only, except = import_filter(arguments, src)
        imports[#imports + 1] =
          { module = expand(text_of(first, src), owner, aliases), only = only, except = except }
      end
    end

    for stmt in body:iter_children() do
      local name = stmt:named() and call_name(stmt, src) or nil
      if name == "alias" or name == "import" or name == "require" then
        directive(stmt)
      elseif name == "defmodule" then
        local arguments = child_of(stmt, "arguments")
        local alias = arguments and child_of(arguments, "alias")
        local inner = child_of(stmt, "do_block")
        if alias and inner then
          local written = text_of(alias, src):gsub("%s+", "")
          aliases[written] = owner .. "." .. written
          walk_module(inner, owner .. "." .. written, aliases, imports)
        end
      elseif name and DEFINITIONS[name] then
        local arguments = child_of(stmt, "arguments")
        local head = arguments and arguments:named_child(0)
        local fname = head and declared_name(head, src)
        if fname then
          local env = {
            owner = owner,
            from = owner .. "." .. fname,
            aliases = setmetatable({}, { __index = aliases }),
            imports = vim.list_slice(imports),
          }
          -- An `alias` or `import` inside the function holds for that function. One inside `quote` holds for the
          -- code the block writes elsewhere.
          local function inside(node)
            local word = node:type() == "call" and call_name(node, src)
            if word == "quote" then
              return
            elseif word == "alias" or word == "import" or word == "require" then
              local saved_aliases, saved_imports = aliases, imports
              aliases, imports = env.aliases, env.imports
              directive(node)
              aliases, imports = saved_aliases, saved_imports
            end
            for child in node:iter_children() do
              inside(child)
            end
          end
          inside(stmt)
          -- The guard of the head, never the head itself: it reads like a call of the function.
          if head:type() == "binary_operator" and head:named_child(1) then
            walk(head:named_child(1), env)
          end
          for part in stmt:iter_children() do
            if part:type() == "do_block" then
              walk(part, env)
            end
          end
          -- `def f(x), do: g(x)`
          for part in arguments:iter_children() do
            if part:type() == "keywords" then
              walk(part, env)
            end
          end
        end
      end
    end
  end

  for child in root:iter_children() do
    if call_name(child, src) == "defmodule" then
      local arguments = child_of(child, "arguments")
      local alias = arguments and child_of(arguments, "alias")
      local body = child_of(child, "do_block")
      if alias and body then
        walk_module(body, (text_of(alias, src):gsub("%s+", "")), {}, {})
      end
    end
  end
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

  local split = require("docmap.core.scan").split_summary
  local fns, requires, symbols = {}, {}, {}

  ---@param body TSNode `do_block`
  ---@param owner string
  local function walk_module(body, owner)
    -- **`@doc` applies to the next definition**, so it is carried forward
    -- rather than looked up backwards — the only backend here that reads its
    -- documentation *before* the thing it documents rather than above it.
    local pending, pending_hidden = "", false
    -- Elixir defines a function once per clause; the first clause is the
    -- declaration a reader looks for.
    local seen = {}

    for stmt in body:iter_children() do
      local attr, value = attribute(stmt, src)
      if attr == "doc" then
        pending, pending_hidden = doc_text(value)
      elseif attr and attr ~= "moduledoc" and attr ~= "spec" and attr ~= "impl" then
        -- Any other module attribute is a module-scope constant:
        -- `@max_count 10`.
        if value then
          symbols[#symbols + 1] = {
            name = owner .. "." .. attr,
            kind = "constant",
            detail = (value:gsub("%s+", " ")):sub(1, 60),
            summary = "",
            line = stmt:start() + 1,
          }
        end
      else
        local name = call_name(stmt, src)
        if name == "def" or name == "defp" or name == "defmacro" or name == "defmacrop" then
          local fname, params = head_of(stmt, src)
          if fname and not seen[fname] then
            seen[fname] = true
            fns[#fns + 1] = {
              name = owner .. "." .. fname,
              signature = owner .. "." .. fname .. "(" .. table.concat(params, ", ") .. ")",
              line = stmt:start() + 1,
              line_end = stmt:end_() + 1,
              summary = split(pending),
              body = pending,
              params = {},
              returns = {},
              -- `defp` is private, and `@doc false` is the author saying a
              -- public function is not part of the published surface.
              internal = name == "defp" or name == "defmacrop" or pending_hidden,
              -- **Every Elixir function has an owner**, and this is the one
              -- backend where that is the interesting fact rather than the
              -- exception: a `.ex` file routinely holds several `defmodule`s,
              -- so the owner is what separates them. The node is still the
              -- file — see `core/scopes.lua` on what a scope is not.
              owner = owner,
              owner_kind = "module",
              -- One file may hold several modules: a remote call looks up the module, not the file.
              package = owner,
              file_private = name == "defp" or name == "defmacrop",
              see = {},
              overload = {},
              todo = {},
              bug = {},
              test = {},
            }
          end
          pending, pending_hidden = "", false
        elseif name == "alias" or name == "import" or name == "require" or name == "use" then
          -- Four forms, one edge. `alias` renames, `import` brings functions
          -- into scope, `require` makes macros available, `use` invokes
          -- another module's `__using__` — a distinction the compiler needs
          -- and a dependency graph does not.
          local args = child_of(stmt, "arguments")
          local target = args and child_of(args, "alias")
          if target then
            requires[#requires + 1] = {
              module = (text_of(target, src):gsub("%s+", "")),
              line = stmt:start() + 1,
            }
          end
        elseif name == "defmodule" then
          -- A nested module, which Elixir writes often.
          local args = child_of(stmt, "arguments")
          local alias = args and child_of(args, "alias")
          local inner = child_of(stmt, "do_block")
          if alias and inner then
            local nested = owner .. "." .. text_of(alias, src):gsub("%s+", "")
            symbols[#symbols + 1] = {
              name = nested,
              kind = "table",
              detail = "module",
              summary = "",
              line = stmt:start() + 1,
            }
            walk_module(inner, nested)
          end
        elseif name == "defstruct" then
          symbols[#symbols + 1] = {
            name = owner .. ".__struct__",
            kind = "table",
            detail = "defstruct",
            summary = "",
            line = stmt:start() + 1,
          }
        end
      end
    end
  end

  for child in root:iter_children() do
    if call_name(child, src) == "defmodule" then
      local args = child_of(child, "arguments")
      local alias = args and child_of(args, "alias")
      local body = child_of(child, "do_block")
      if alias and body then
        walk_module(body, (text_of(alias, src):gsub("%s+", "")))
      end
    end
  end

  return fns, calls_of(root, src, fns), requires, symbols, {}, {}, lines, {}
end

require("docmap.core.lang_registry").register(M.name, M)

return M
