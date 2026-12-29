---@module 'docmap.core.calls'
--- Call-graph extraction: which function calls which, across the scanned tree.
--- The Caller/Callee half of the Doxygen-shaped picture, and the only stage
--- here that has to reason about names rather than just read them.
---
--- Two steps, deliberately split:
---
---   extract(root, src, defs)  syntax only — every call site, its raw callee
---                             text, and which top-level function encloses it.
---                             Runs inside `docmap.functions.scan_file`, on the
---                             treesitter tree that was parsed there anyway.
---   build(ir, opts)           resolution — turns that raw text into node ids
---                             and function names, using the require aliases
---                             `docmap.deps` collected.
---
--- The split exists because resolution is not a per-file question. `fs.read()`
--- only means something once you know that this file bound `fs` to
--- `lib.nvim.fs` and that some node in the map declares that module. A scanner
--- that tried to answer it file-by-file would either be wrong or would need
--- the whole IR passed into it, which is what `build` is.
---
--- ## What resolves, and what is thrown away
---
--- Four shapes resolve exactly, because each is a syntactic fact rather than
--- a guess:
---
---   fs.read(x)               `fs` is bound by `local fs = require("…fs")`
---   require("…fs").read(x)   the module path is in the call itself
---   M.helper(x)              `M` is a prefix this file's own functions use
---   helper(x)                a bare name matching a file-local `local function`
---
--- Everything else is dropped: `obj:method()` on an unknown receiver,
--- `vim.fs.dirname()` (outside the tree), `M[name]()` (not a name at all).
--- `opts.calls_heuristic` adds one guessed shape back — an unresolved bare
--- name matching exactly one function anywhere in the tree — and marks those
--- edges `confidence = "heuristic"` so the renderer can draw them as the
--- weaker claim they are. It is off by default, because a call graph that
--- confidently draws a wrong edge is worse than one that draws fewer.
---
--- Genuinely invisible to this: dynamic dispatch. `lib.nvim.require`'s lazy and
--- metatable strategies produce calls that appear nowhere in the source, and
--- callbacks handed to `vim.schedule` or stored in tables are calls whose
--- target is a value, not a name. Doxygen has the same blind spot in C++ for
--- the same reason. This is why no call-derived check is ever `error` severity.

local M = {}

---How far a call looks through `#include`s for the header that declares its callee: the file's own includes are depth
---1, the includes of those depth 2, and so on up to this depth. A real tree reaches what it needs in a few steps; the
---bound keeps one deep include chain from making every file read the whole tree.
M.MAX_INCLUDE_DEPTH = 8

---At most this many headers, own and reached, are searched for one file.
M.MAX_INCLUDED = 256

-- `name:` covers identifier, dot_index_expression and method_index_expression
-- in one capture; splitting them into three patterns would only move the
-- discrimination from `resolve_callee` (where it is one string match) into the
-- query (where it is three near-identical clauses).
local CALL_QUERY = vim.treesitter.query.parse("lua", "(function_call name: (_) @callee) @call")

---Extract every call site from an already-parsed tree.
---
---`defs` comes from `docmap.functions`, which found the same file's top-level
---function definitions moments earlier; the row ranges are what attribute a
---call to a caller. A call outside any top-level function (module-level
---initialisation) gets `from_fn = nil` and is dropped by `build` — the
---interesting module-level call is `require`, and `docmap.deps` already
---models that as its own edge kind.
---@param root TSNode Root of the parsed Lua tree.
---@param src string Source text the tree was parsed from.
---@param defs { name: string, srow: integer, erow: integer }[] Top-level function ranges, 0-based rows.
---@return Docmap.RawCall[]
function M.extract(root, src, defs)
  local out = {}

  for id, node in CALL_QUERY:iter_captures(root, src) do
    if CALL_QUERY.captures[id] == "callee" then
      local srow = node:range()
      local callee = vim.treesitter.get_node_text(node, src)

      -- Multi-line callee expressions would carry a newline into the text and
      -- never match any name pattern; skipping them here keeps `resolve_callee`
      -- free of whitespace handling.
      if not callee:find("\n") then
        local from_fn
        for _, def in ipairs(defs) do
          -- Innermost wins: definitions are scanned top-level only, so ranges
          -- never nest, and the first containing one is the only one.
          if srow >= def.srow and srow <= def.erow then
            from_fn = def.name
            break
          end
        end
        out[#out + 1] = { callee = callee, from_fn = from_fn, line = srow + 1 }
      end
    end
  end

  return out
end

local IDENT_QUERY = vim.treesitter.query.parse("lua", "(identifier) @id")

---How often each identifier appears in the file, by name.
---
---Exists for one question the call graph cannot answer: a function passed as
---a *value* — `vim.system(cmd, on_exit)`, `table.sort(t, by_line)` — is used,
---but there is no call site naming it, so `extract` above sees nothing. A
---dead-code report built on call edges alone would flag every callback in the
---tree, which is precisely the kind of confident wrong answer that gets a
---check switched off.
---
---Counting occurrences is deliberately coarser than resolving them: a
---file-local `read` and an unrelated `x.read` both count, so the number can
---be too *high*. That errs toward calling something used, which is the safe
---direction for this question.
---@param root TSNode
---@param src string
---@return table<string, integer>
function M.identifier_counts(root, src)
  local counts = {}
  for id, node in IDENT_QUERY:iter_captures(root, src) do
    if IDENT_QUERY.captures[id] == "id" then
      local text = vim.treesitter.get_node_text(node, src)
      counts[text] = (counts[text] or 0) + 1
    end
  end
  return counts
end

---Last dot-separated segment of a declared function name: `M.scan_full` →
---`scan_full`. What a caller writing `docmap.scan_full(...)` actually names,
---since the callee's own `M` is a file-local convention the call site cannot
---see.
---@param name string
---@return string
local function bare(name)
  return name:match("([%w_]+)$") or name
end

---Build the lookup tables `resolve` needs for one node: its own functions by
---declared and bare name, and the prefixes its functions are declared on
---(`M` in `function M.foo()`), which is how a same-file `M.foo()` call is
---told apart from a call through a require alias that happens to be named M.
---@param node Docmap.Node
---@param methods_need_receiver boolean? The node's backend declares it.
---@return table<string, string> by_name
---@return table<string, boolean> self_prefixes
local function index_functions(node, methods_need_receiver)
  local by_name, prefixes = {}, {}
  for _, fn in ipairs(node.functions) do
    by_name[fn.name] = fn.name
    -- Declared name wins over bare name on collision: `M.read` and a
    -- file-local `read` in the same file are two functions, and the qualified
    -- call site is the unambiguous one.
    --
    -- A method stays out of the bare half where the language says a bare
    -- `go()` can never reach `Thing.go` (`methods_need_receiver`): indexing
    -- it there turns every unrelated bare call of that name into a wrong edge.
    if by_name[bare(fn.name)] == nil and not (methods_need_receiver and fn.owner) then
      by_name[bare(fn.name)] = fn.name
    end
    local prefix = fn.name:match("^([%w_]+)%.")
    if prefix then
      prefixes[prefix] = true
    end
  end
  return by_name, prefixes
end

---Last dot-separated segment stays in `member` whole, deliberately: the
---roadmap example this exists for (`plenary.job.new`) is itself two dotted
---segments past the module, and splitting further would just have to be
---rejoined by every renderer that wants to show "what was actually called".
---@param acc table<string, table<string, integer>> Per-node accumulator, `acc[module][member or ""]`.
---@param module string
---@param member string?
local function record_external_call(acc, module, member)
  local by_member = acc[module]
  if not by_member then
    by_member = {}
    acc[module] = by_member
  end
  local key = member or ""
  by_member[key] = (by_member[key] or 0) + 1
end

---The longest `::`-prefix of `path` that is a module of the map, and the rest.
---`crate::widget::Widget::new` with a module `crate::widget` gives that node
---and `Widget::new` — a method's declared name, which is why the search
---starts from the right rather than taking the first segment that matches.
---@param by_module table<string, string>
---@param path string
---@return string? id
---@return string? rest
local function module_prefix(by_module, path)
  local cut = #path
  while true do
    local pos = path:sub(1, cut):match("^.*()::")
    if not pos then
      return nil, nil
    end
    local head = path:sub(1, pos - 1)
    if by_module[head] then
      return by_module[head], path:sub(pos + 2)
    end
    cut = pos - 1
  end
end

---Which languages resolve an unqualified call in *package* scope.
---
---Asked of the registry rather than listed here, so a twenty-fourth backend
---that needs it is one field on that backend and nothing in this file. Cached
---per call to `build`, because the answer cannot change inside one scan and
---the lookup would otherwise run per node.
---@param pred fun(backend: Docmap.LangBackend): boolean
---@return table<string, boolean>
local function languages_where(pred)
  local out = {}
  local registry = require("docmap.core.lang_registry")
  for _, entry in ipairs(registry.report()) do
    local backend = registry.get(entry.name)
    if backend and pred(backend) then
      out[entry.name] = true
    end
  end
  return out
end

---@return table<string, boolean>
local function package_scoped_languages()
  return languages_where(function(backend)
    return backend.call_scope == "package"
  end)
end

---For every node whose language resolves calls in package scope, the names
---its *siblings* declare — the other nodes under the same parent namespace.
---
---**Why this exists at all.** A Go package is a directory, and every `.go`
---file in it shares one scope: `double(n)` written in `widget.go` may name a
---function declared in `helper.go` next to it, with nothing at the call site
---qualifying it. Go declares no `module_file`, so those two files are two IR
---nodes — which means a file-scoped resolver misses the *majority* of a Go
---call graph rather than a margin of it. Measured on a three-file fixture
---before this was written: two of three call sites were exactly that shape.
---
---**Siblings, not descendants.** A directory below is a different package in
---Go and a different scope, so including it would invent edges the language
---does not allow. The parent namespace is exactly the package.
---
---**A name two siblings both declare is dropped, not arbitrated.** Real Go
---would not compile, so the case means the directory is not one package —
---`foo` beside `foo_test`, or a build-tagged variant — and there is no
---accurate way to pick. Dropping matches what this module already does with
---every other ambiguity: fewer edges beats a confident wrong one.
---
---Only the *bare* name is indexed. A Go method is stored as `Widget.Go` and
---is never called that way — `w.Go(...)` names a variable, which nothing
---here can resolve without a receiver-type model — so indexing the
---qualified form would add a key no call site can produce.
---
---**A method of a `methods_need_receiver` language is not indexed at all.**
---Its bare name is no more reachable from a sibling file than from its own:
---a bare `Go()` never names `Widget.Go`. Indexing it would also turn a real
---package-level `func Go` in another sibling ambiguous and drop that edge.
---@param ir Docmap.IR
---@param receiver_only table<string, boolean> Languages whose methods need a receiver.
---@return table<string, table<string, { node: string, fn: string }>> by parent id
local function package_index(ir, receiver_only)
  local scoped = package_scoped_languages()
  if not next(scoped) then
    return {}
  end

  local out = {}
  local ambiguous = {}
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    if node.language and scoped[node.language] and node.parent then
      local bucket = out[node.parent]
      if not bucket then
        bucket = {}
        out[node.parent] = bucket
        ambiguous[node.parent] = {}
      end
      local skip_methods = receiver_only[node.language] == true
      for _, fn in ipairs(node.functions) do
        if not (skip_methods and fn.owner) then
          local b = bare(fn.name)
          if bucket[b] and bucket[b].node ~= id then
            ambiguous[node.parent][b] = true
          else
            bucket[b] = { node = id, fn = fn.name }
          end
        end
      end
    end
  end

  for parent, names in pairs(ambiguous) do
    for name in pairs(names) do
      out[parent][name] = nil
    end
  end
  return out
end

---The package of a node of a `call_family` language: its module name without the file's stem, `""` without one.
---The stem and not the last segment, since `Program.Part.cs` has a dot of its own.
---@param node Docmap.Node
---@return string
local function package_of(node)
  local backend = require("docmap.core.lang_registry").get(node.language)
  if backend and backend.call_package then
    return backend.call_package(node)
  end
  local stem = (node.path or ""):match("([^/]+)%.[^./]+$")
  -- PHP writes its namespaces with a backslash.
  local module = node.module and node.module:gsub("\\", ".")
  if not (module and stem) or module:sub(-#stem - 1) ~= "." .. stem then
    return ""
  end
  return module:sub(1, -#stem - 2)
end

---Every function of a `call_family` language under its family, package and declared name, for the targets
---`core/type_calls.lua` writes down. A name two files of one package declare is `false`: no edge is drawn to it.
---@param ir Docmap.IR
---@return table<string, string> family_of Node id to family.
---@return table<string, table<string, table<string, { node: string, fn: string }|false>>> by_family
---@return table<string, table<string, boolean>> methods By family, the bare names some type declares.
local function family_index(ir)
  local registry = require("docmap.core.lang_registry")
  local family_of, by_family, methods = {}, {}, {}
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    local backend = node.language and registry.get(node.language)
    local family = backend and backend.call_family
    if family then
      family_of[id] = family
      by_family[family] = by_family[family] or {}
      methods[family] = methods[family] or {}
      local package = package_of(node)
      for _, fn in ipairs(node.functions) do
        -- A backend that knows a function's namespace says so (PHP: the module of a file without one is its path).
        local bucket = by_family[family][fn.package or package] or {}
        by_family[family][fn.package or package] = bucket
        -- A half-written `void () {}` records `C.`: a method name without a last part.
        local method = fn.owner and fn.name:match("[^.]+$")
        if method then
          methods[family][method] = true
        end
        if not fn.file_private then
          local held = bucket[fn.name]
          if held == nil then
            bucket[fn.name] = { node = id, fn = fn.name }
          elseif held and held.node ~= id then
            bucket[fn.name] = false
          end
        end
      end
    end
  end
  return family_of, by_family, methods
end

---The first tier of `targets` that finds anything decides: one function is the edge, two are none.
---@param targets Docmap.CallTarget[][]
---@param id string The calling node.
---@param own table<string, string> Its functions by name.
---@param packages table<string, table<string, { node: string, fn: string }|false>> Those of its family.
---@param own_package string The calling node's.
---@param file_target fun(specifier: string, name: string): string? The node a relative import names, if it has `name`.
---@param methods table<string, boolean> The method names of its family.
---@return string? to_id
---@return string? to_fn
---@return boolean found Whether any tier named something, ambiguous or not.
local function resolve_targets(targets, id, own, packages, own_package, file_target, methods)
  for _, tier in ipairs(targets) do
    local to_id, to_fn, found, ambiguous = nil, nil, false, false
    for _, target in ipairs(tier) do
      local node, fn
      local package = target.package == "@own" and own_package or target.package
      if target.inherited and methods[target.inherited] then
        -- A base class may declare that name, and its method would be the one meant.
        node = nil
      elseif target.file then
        node = file_target(target.file, target.name)
        fn = node and target.name
      elseif not package then
        if own[target.name] == target.name then
          node, fn = id, target.name
        end
      else
        local held = packages[package] and packages[package][target.name]
        if held then
          node, fn = held.node, held.fn
        elseif held == false then
          found, ambiguous = true, true
        end
      end
      if node then
        ambiguous = ambiguous or (found and (node ~= to_id or fn ~= to_fn))
        to_id, to_fn, found = node, fn, true
      end
    end
    if found then
      if ambiguous then
        return nil, nil, true
      end
      return to_id, to_fn, true
    end
  end
  return nil, nil, false
end

---Resolve every node's `calls_raw` into `kind="call"` edges appended to
---`ir.edges`. Mutates `ir` in place; `deps.build` must have run first, since
---resolution reads the require aliases it collected.
---
---Also stamps `node.calls_external` — counted the same pass, over the same
---`aliases`/`inline_mod` shapes an internal call resolves through, just for
---the case `by_module` has no entry: not a second traversal, because an
---external call is exactly an internal one that failed the one lookup that
---makes it internal. See `core/deps.lua`'s own header for why the module
---string itself (not a node) is what represents "outside this map" — this
---is the same call, made about calls instead of requires.
---@param ir Docmap.IR
---@param opts Docmap.Opts?
---@return Docmap.Edge[] added
function M.build(ir, opts)
  opts = opts or {}
  local by_module = require("docmap.core.deps").module_index(ir)
  local by_path = require("docmap.core.deps").path_index(ir)
  ir.edges = ir.edges or {}

  local receiver_only = languages_where(function(backend)
    return backend.methods_need_receiver == true
  end)
  -- Empty for a tree with no package-scoped language in it, which is every
  -- Lua and JavaScript repository — so this costs one `next()` there.
  local packages = package_index(ir, receiver_only)

  local index = {} ---@type table<string, { by_name: table<string, string>, prefixes: table<string, boolean>, receiver_only: boolean }>
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    local receiver = node.language and receiver_only[node.language] or false
    local by_name, prefixes = index_functions(node, receiver)
    index[id] = { by_name = by_name, prefixes = prefixes, receiver_only = receiver }
  end

  -- C++: every function under the name a qualified call spells it, `ns::name` for one declared inside
  -- `namespace ns { }` (`fn.namespace`) and the declared name itself for an out-of-line `void ns::name() {}`. A member
  -- declared in its class body (`struct T { void go(); }`: name `go`, owner `T`) is `ns::T::go`, never `ns::go`,
  -- which would be a free function of the namespace.
  -- Per node, and per name the nodes that hold it, for the tree-wide fallback.
  local qualified = {} ---@type table<string, table<string, string>>
  local qualified_nodes = {} ---@type table<string, string[]>
  for _, id in ipairs(ir.order) do
    for _, fn in ipairs(ir.nodes[id].functions) do
      local name = (fn.owner and not fn.name:find("::", 1, true)) and (fn.owner .. "::" .. fn.name)
        or fn.name
      local key = fn.namespace and (fn.namespace .. "::" .. name) or name
      if key:find("::", 1, true) then
        qualified[id] = qualified[id] or {}
        if not qualified[id][key] then
          qualified[id][key] = fn.name
          local list = qualified_nodes[key] or {}
          list[#list + 1] = id
          qualified_nodes[key] = list
        end
      end
    end
  end

  -- Only built when the heuristic is on: a bare name is a usable hint exactly
  -- when the whole tree declares it once. Names owned by two modules are
  -- ambiguous, and an ambiguous guess is the failure mode this whole flag is
  -- opt-in to avoid, so a second declaration removes the entry rather than
  -- picking a winner.
  local unique_bare = {}
  if opts.calls_heuristic then
    local count = {}
    for _, id in ipairs(ir.order) do
      -- A method of a `methods_need_receiver` language is never reached by
      -- its bare name, so it is neither a guess for a bare call nor a second
      -- declaration that makes a real free function ambiguous.
      local skip_methods = index[id].receiver_only
      for _, fn in ipairs(ir.nodes[id].functions) do
        if not (skip_methods and fn.owner) then
          local b = bare(fn.name)
          count[b] = (count[b] or 0) + 1
          unique_bare[b] = { node = id, fn = fn.name }
        end
      end
    end
    for b, n in pairs(count) do
      if n > 1 then
        unique_bare[b] = nil
      end
    end
  end

  local via_includes = languages_where(function(backend)
    return backend.call_via_includes == true
  end)

  ---A header's source of the same stem (`a.h` -> `a.c`, `a.cpp`, ...) when this tree holds one that declares `name`:
  ---the definition behind a prototype.
  ---@param header_id string
  ---@param name string
  ---@return string? node
  local function definition_of(header_id, name)
    local path = ir.nodes[header_id].path
    local stem = path and path:match("^(.*)%.[%w+]+$")
    if not stem then
      return nil
    end
    for _, ext in ipairs({ "c", "cc", "cpp", "cxx", "c++" }) do
      local candidate = by_path[stem .. "." .. ext]
      if
        candidate
        and candidate ~= header_id
        and index[candidate]
        and index[candidate].by_name[name]
      then
        return candidate
      end
    end
    return nil
  end

  local SOURCE_EXTS = { "c", "cc", "cpp", "cxx", "c++" }
  local SOURCE_EXT = {}
  for _, ext in ipairs(SOURCE_EXTS) do
    SOURCE_EXT[ext] = true
  end

  ---Is this node a C/C++ source file rather than a header?
  ---@param node_id string
  ---@return boolean
  local function is_source_file(node_id)
    local ext = (ir.nodes[node_id].path or ""):match("%.([%w+]+)$")
    return ext ~= nil and SOURCE_EXT[ext:lower()] == true
  end

  ---A qualified C++ call `ns::f(...)`: the names it can mean, innermost first. Written inside `namespace a`, `b::f`
  ---is `a::b::f` before it is `b::f`; a leading `::` means the global one only.
  ---@param callee string
  ---@param namespace string?
  ---@return string[]
  local function qualified_keys(callee, namespace)
    if callee:sub(1, 2) == "::" then
      return { callee:sub(3) }
    end
    local keys = {}
    local ns = namespace
    while ns and ns ~= "" do
      keys[#keys + 1] = ns .. "::" .. callee
      ns = ns:match("^(.*)::[^:]+$")
    end
    keys[#keys + 1] = callee
    return keys
  end

  ---Resolve a qualified C++ call: this file first, then the headers it includes (to the definition in the header's own
  ---source when there is one, as for a bare name), then, with the heuristic on, the one source file in the tree that
  ---defines the name. Every key is tried exactly before any is guessed: a guess for the inner `a::b::f` must not win
  ---over the `b::f` this file itself declares.
  ---@param id string
  ---@param call Docmap.RawCall
  ---@param included string[]
  ---@return string? to_id
  ---@return string? to_fn
  ---@return Docmap.Confidence? confidence
  local function resolve_qualified(id, call, included)
    local keys = qualified_keys(call.callee, call.namespace)
    for _, key in ipairs(keys) do
      if qualified[id] and qualified[id][key] then
        return id, qualified[id][key], "exact"
      end
      for _, header in ipairs(included) do
        if qualified[header] and qualified[header][key] then
          local path = ir.nodes[header].path
          local stem = path and path:match("^(.*)%.[%w+]+$")
          for _, ext in ipairs(SOURCE_EXTS) do
            local body = stem and by_path[stem .. "." .. ext]
            if body and body ~= header and qualified[body] and qualified[body][key] then
              return body, qualified[body][key], "exact"
            end
          end
          return header, qualified[header][key], "exact"
        end
      end
    end
    for _, key in ipairs(opts.calls_heuristic and keys or {}) do
      if qualified_nodes[key] then
        local sources = {}
        for _, holder in ipairs(qualified_nodes[key]) do
          if is_source_file(holder) then
            sources[#sources + 1] = holder
          end
        end
        if #sources == 1 then
          return sources[1], qualified[sources[1]][key], "heuristic"
        end
      end
    end
    return nil, nil, nil
  end

  ---The nodes `id` itself `#include`s that sit in the tree, in source order. Memoized: a header is read once however
  ---many files reach it.
  ---@type table<string, string[]>
  local direct_includes = {}
  ---@param id string
  ---@return string[]
  local function includes_of(id)
    if direct_includes[id] then
      return direct_includes[id]
    end
    local out = {}
    local from = ir.nodes[id]
    for _, req in ipairs(from.requires_raw or {}) do
      local target = require("docmap.core.deps").resolve_require(
        by_module,
        by_path,
        from.source or from.path,
        req
      )
      if target then
        out[#out + 1] = target
      end
    end
    direct_includes[id] = out
    return out
  end

  ---The headers a file reaches through the headers it includes, nearest first: breadth first, so a header one include
  ---away is tried before one two away and the nearer declaration wins. Bounded in depth and in count, and a header
  ---is visited once, so an include cycle ends.
  ---@param included string[] The file's own direct includes, in source order.
  ---@param self_id string
  ---@return string[] included The direct includes, then the transitive ones, each once.
  local function with_transitive(included, self_id)
    local out, seen_header = {}, { [self_id] = true }
    for _, header in ipairs(included) do
      if not seen_header[header] then
        seen_header[header] = true
        out[#out + 1] = header
      end
    end
    local level, depth = vim.list_slice(out), 1
    while #level > 0 and depth < M.MAX_INCLUDE_DEPTH and #out < M.MAX_INCLUDED do
      local nextlevel = {}
      for _, header in ipairs(level) do
        local language = ir.nodes[header].language
        if language and via_includes[language] then
          for _, deeper in ipairs(includes_of(header)) do
            if not seen_header[deeper] and #out < M.MAX_INCLUDED then
              seen_header[deeper] = true
              out[#out + 1] = deeper
              nextlevel[#nextlevel + 1] = deeper
            end
          end
        end
      end
      level, depth = nextlevel, depth + 1
    end
    return out
  end

  local family_of, families, methods = family_index(ir)

  local edges = {}
  local seen = {}

  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    -- The nodes this file `#include`s that sit in the tree, for a language that resolves through them
    local included = {}
    local include_resolved = node.language and via_includes[node.language] or false

    local aliases = {}
    -- Bare names a named import bound into this file's scope, and the member
    -- each refers to. The shape `calls.lua` had no branch for: JS binds an
    -- imported function directly, so `helper()` looks exactly like a call to
    -- a file-local function and resolves to nothing without this.
    local imports = {}
    -- Every alias whose module `by_module` cannot place in this tree — the
    -- exact negative of `aliases` above, built from the same
    -- `node.requires_raw` pass. `deps.build` already decided these modules
    -- are external (they are what fills `node.requires_external`); this is
    -- the same decision, read again here because `deps.lua` keeps only the
    -- module string and throws the alias away once it has.
    local external_aliases = {}
    for _, req in ipairs(node.requires_raw or {}) do
      -- Same two-step resolution `deps.build` uses, and it must be the same
      -- or the call graph would disagree with the require graph about which
      -- module a specifier names.
      local target, reading = require("docmap.core.deps").resolve_require(
        by_module,
        by_path,
        node.source or node.path,
        req
      )

      if include_resolved and target then
        included[#included + 1] = target
      end

      if reading.alias then
        if target then
          aliases[reading.alias] = { node = target, member = req.member }
        else
          external_aliases[reading.alias] = req.module
        end
      end

      for localname, exported in pairs(reading.names or {}) do
        if target then
          imports[localname] = { node = target, member = exported }
        else
          -- An import from outside the tree still says which member is
          -- used, which is finer than the bare "this module is required"
          -- `requires_external` records.
          imports[localname] = { external = req.module, member = exported }
        end
      end
    end

    if include_resolved and #included > 0 then
      included = with_transitive(included, id)
    end

    ---@type table<string, table<string, integer>>
    local calls_external_acc = {}

    for _, call in ipairs(node.calls_raw or {}) do
      if call.from_fn and not call.handlers then
        local to_id, to_fn, confidence

        -- `require("mod").fn(...)` — an inline require rather than a binding.
        -- Checked first because the callee text starts with the identifier
        -- `require`, which the alias branch below would otherwise try to look
        -- up as a local name. This shape is everywhere in this tree (it is how
        -- a lazy dependency is called without a top-level binding), and it is
        -- exact: the module path is right there in the source.
        local inline_mod, inline_fn =
          call.callee:match("^require%s*%(?%s*['\"]([%w%._%-]+)['\"]%s*%)?%s*%.([%w_%.]+)$")

        local head, rest = call.callee:match("^([%w_]+)%.([%w_%.]+)$")
        if call.targets then
          -- Java, Kotlin, Scala, C#: the backend resolved the lexical scope and lists where the callee can be.
          local reachable = families[family_of[id]] or {}
          local found
          to_id, to_fn, found = resolve_targets(
            call.targets,
            id,
            index[id].by_name,
            reachable,
            family_of[id] and package_of(node) or "",
            function(specifier, name)
              local target = require("docmap.core.deps").resolve_require(
                by_module,
                by_path,
                node.source or node.path,
                { module = specifier, line = call.line }
              )
              return target and index[target].by_name[name] == name and target or nil
            end,
            methods[family_of[id]] or {}
          )
          confidence = "exact"
          local external = call.external
          if not found and external and not by_module[external.module] then
            local package = external.module:match("^(.*)%.[^.]*$") or ""
            if not reachable[package] and not reachable[external.module] then
              record_external_call(calls_external_acc, external.module, external.member)
            end
          end
        elseif inline_mod and by_module[inline_mod] then
          local target = by_module[inline_mod]
          to_fn = index[target].by_name[inline_fn] or index[target].by_name[bare(inline_fn)]
          to_id = to_fn and target or nil
          confidence = "exact"
        elseif inline_mod then
          record_external_call(calls_external_acc, inline_mod, inline_fn)
        elseif head and aliases[head] then
          local target = aliases[head].node
          to_fn = index[target].by_name[rest] or index[target].by_name[bare(rest)]
          to_id = to_fn and target or nil
          confidence = "exact"
        elseif head and external_aliases[head] then
          record_external_call(calls_external_acc, external_aliases[head], rest)
        elseif head and index[id].prefixes[head] then
          -- The bare fallback is for `M.foo` naming a file-local `foo`. Where
          -- a method needs a receiver, `Box.callback` (from `self.callback()`
          -- on an attribute holding a function) names no method, and falling
          -- back to a module-level `callback` would be a wrong exact edge.
          to_fn = index[id].by_name[call.callee]
            or (not index[id].receiver_only and index[id].by_name[bare(rest)] or nil)
          to_id = to_fn and id or nil
          confidence = "exact"
        elseif head and imports[head] and imports[head].node then
          -- `from .m import Cls; Cls.method()`: the head is a name a named
          -- import bound, not a module, so the callee is `<member>.<rest>`
          -- in the module it came from. Its declared name only, no bare
          -- fallback: `Cls.go` must not land on a module-level `go`. Checked
          -- after this file's own prefixes so a local class shadows it.
          local target = imports[head].node
          to_fn = index[target].by_name[imports[head].member .. "." .. rest]
          to_id = to_fn and target or nil
          confidence = "exact"
        elseif head and imports[head] and imports[head].external then
          record_external_call(
            calls_external_acc,
            imports[head].external,
            imports[head].member .. "." .. rest
          )
        elseif call.callee:find("::", 1, true) and not call.callee:find("[^%w_%-:]") then
          -- A `::` path (Rust): the longest prefix that is a module of the
          -- map, the rest being the function's declared name there. The
          -- backend anchors the path (`crate::`, `super::`, `use`) because
          -- only it knows its module. This node's own declared name is tried
          -- first only for a node with no module path, where nothing could
          -- be anchored: where one exists, an unanchored `String::from` is
          -- another crate's, even when this file has `impl From<E> for
          -- String` and so declares a `String::from` of its own.
          to_fn = not node.module and index[id].by_name[call.callee] or nil
          if to_fn then
            to_id, confidence = id, "exact"
          else
            local target, declared = module_prefix(by_module, call.callee)
            if target then
              to_fn = index[target].by_name[declared]
              to_id = to_fn and target or nil
              confidence = "exact"
            end
          end
          -- C++ (`ns::f`, `::f`, `Thing::go`): no module path to anchor it, but a namespace and the includes.
          if not to_id and include_resolved then
            to_id, to_fn, confidence = resolve_qualified(id, call, included)
          end
        elseif call.callee:match("^[%w_]+$") then
          -- A bare name is a file-local function first, then a named import,
          -- and only then the heuristic. That order is the point: a file that
          -- declares its own `helper` and also imports one means its own, and
          -- an import is an exact fact where the heuristic is a guess.
          to_fn = index[id].by_name[call.callee]
          local imported = imports[call.callee]
          -- Package scope sits between "this file" and "an import", and the
          -- order is the point. This file's own declaration still wins — a
          -- name declared here shadows nothing but is the nearer answer — and
          -- package scope is an *exact* fact where the heuristic below is a
          -- guess, so it must come before it. See `package_index`.
          local sibling = node.parent
            and packages[node.parent]
            and packages[node.parent][call.callee]
          if to_fn then
            to_id, confidence = id, "exact"
          elseif sibling then
            to_id, to_fn, confidence = sibling.node, sibling.fn, "exact"
          elseif imported and imported.node then
            local target = imported.node
            to_fn = index[target].by_name[imported.member]
              or index[target].by_name[bare(imported.member)]
            to_id = to_fn and target or nil
            confidence = "exact"
          elseif imported and imported.external then
            record_external_call(calls_external_acc, imported.external, imported.member)
          elseif include_resolved and #included > 0 then
            -- C and C++: the file's own names came first above; now the first included header that declares the
            -- name, and behind it the definition in the header's own source file when there is one.
            for _, header in ipairs(included) do
              if index[header].by_name[call.callee] then
                local body = definition_of(header, call.callee)
                to_id = body or header
                to_fn = index[to_id].by_name[call.callee]
                confidence = "exact"
                break
              end
            end
            if not to_id and unique_bare[call.callee] then
              to_id = unique_bare[call.callee].node
              to_fn = unique_bare[call.callee].fn
              confidence = "heuristic"
            end
          elseif unique_bare[call.callee] then
            to_id = unique_bare[call.callee].node
            to_fn = unique_bare[call.callee].fn
            confidence = "heuristic"
          end
        end

        -- Direct recursion is real but tells the reader nothing a self-loop
        -- on a diagram would not obscure.
        if to_id and to_fn and not (to_id == id and to_fn == call.from_fn) then
          local key = id .. "|" .. call.from_fn .. "|" .. to_id .. "|" .. to_fn
          if not seen[key] then
            seen[key] = true
            edges[#edges + 1] = {
              kind = "call",
              from = id,
              to = to_id,
              from_fn = call.from_fn,
              to_fn = to_fn,
              line = call.line,
              confidence = confidence,
            }
          end
        end
      end
    end

    -- Flattened and sorted here, once per node, rather than left as the
    -- nested accumulator table `record_external_call` built — a stable
    -- array is what every consumer (the Deps-view external box, `to_json`'s
    -- hand-picked node fields) actually wants, and table iteration order in
    -- Lua is unspecified, which `--check`'s byte-compare cannot tolerate.
    ---@type Docmap.ExternalCall[]
    local calls_external = {}
    for module, by_member in pairs(calls_external_acc) do
      for member, count in pairs(by_member) do
        calls_external[#calls_external + 1] =
          { module = module, member = member ~= "" and member or nil, count = count }
      end
    end
    table.sort(calls_external, function(a, b)
      if a.module ~= b.module then
        return a.module < b.module
      end
      return (a.member or "") < (b.member or "")
    end)
    node.calls_external = calls_external
  end

  -- Same reasoning as `deps.build`: each producer sorts its own block and
  -- appends, so `ir.edges` stays byte-deterministic without one comparator
  -- that has to understand every kind's optional fields.
  table.sort(edges, function(a, b)
    if a.from ~= b.from then
      return a.from < b.from
    end
    if a.from_fn ~= b.from_fn then
      return a.from_fn < b.from_fn
    end
    if a.to ~= b.to then
      return a.to < b.to
    end
    return a.to_fn < b.to_fn
  end)

  for _, e in ipairs(edges) do
    ir.edges[#ir.edges + 1] = e
  end

  return edges
end

---Shortest call chain from any function in one node to any function in
---another, as the chain of `kind="call"` edges that makes it.
---
---**The sibling of `deps.path`, and the reason both exist.** That one walks
---`require` edges and answers *what loads what*; this one walks `call` edges
---and answers *what calls what*. They are two different chains between the
---same two modules, and the second is usually the one a reader means when they
---ask why A and B are connected -- but until now only the first had a
---traversal, so the question was silently answered with the other one's answer.
---
---**Function-precise, because the edges are.** `deps.path` can only say "A
---reaches B"; a call edge carries `from_fn` and `to_fn`, so this says *through
---which functions*. The search therefore runs over `(node, fn)` pairs rather
---than over nodes: it starts from every function declared in `from_id` and
---stops at the first one it reaches inside `to_id`. Breadth-first, so the
---chain is the shortest by hop count, and the edges come back rather than the
---ids so the caller keeps `line` and `confidence` for every hop.
---
---**`confidence` is the caller's problem, deliberately not filtered here.**
---`build` marks a hop `"heuristic"` when the callee was matched by bare name
---rather than resolved exactly. Dropping those would hide real chains; keeping
---them silently would present a guess as a fact. So they are traversed and
---reported, and `M.chain_confidence` collapses a chain to the weakest hop in
---it -- one heuristic hop makes the whole chain heuristic, because a chain is
---only as certain as its least certain link.
---
---Direct recursion never enters the graph (`build` drops self-edges), so no
---cycle guard beyond the visited set is needed.
---@param ir Docmap.IR
---@param from_id string
---@param to_id string
---@return Docmap.Edge[]|nil chain Empty when `from_id == to_id`, nil when no call path exists.
function M.path(ir, from_id, to_id)
  local from_node, to_node = ir.nodes[from_id], ir.nodes[to_id]
  if not from_node or not to_node then
    return nil
  end
  if from_id == to_id then
    return {}
  end

  ---@type table<string, Docmap.Edge[]>
  local outgoing = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" and e.from_fn and e.to_fn then
      local key = e.from .. "#" .. e.from_fn
      local bucket = outgoing[key]
      if not bucket then
        bucket = {}
        outgoing[key] = bucket
      end
      bucket[#bucket + 1] = e
    end
  end

  local came_from, seen = {}, {}
  ---@type string[]
  local queue = {}

  -- Every function of the starting module is a starting point: the question
  -- is asked about modules, and "which of A's functions" is part of the
  -- answer rather than of the question.
  for _, fn in ipairs(from_node.functions or {}) do
    local key = from_id .. "#" .. fn.name
    if not seen[key] then
      seen[key] = true
      queue[#queue + 1] = key
    end
  end

  local qi = 1
  while qi <= #queue do
    local cur = queue[qi]
    qi = qi + 1
    for _, e in ipairs(outgoing[cur] or {}) do
      local next_key = e.to .. "#" .. e.to_fn
      if not seen[next_key] then
        seen[next_key] = true
        came_from[next_key] = e
        if e.to == to_id then
          local chain, node = {}, next_key
          while came_from[node] do
            local edge = came_from[node]
            table.insert(chain, 1, edge)
            node = edge.from .. "#" .. edge.from_fn
          end
          return chain
        end
        queue[#queue + 1] = next_key
      end
    end
  end

  return nil
end

---How certain a whole chain is: the weakest hop in it.
---
---A chain is only as certain as its least certain link, so one heuristic hop
---makes the whole chain heuristic. Reporting the majority, or the first hop,
---would let a chain that rests on a guess read as resolved -- which is the one
---way this answer could waste someone's afternoon.
---@param chain Docmap.Edge[]
---@return Docmap.Confidence
function M.chain_confidence(chain)
  for _, e in ipairs(chain) do
    if e.confidence == "heuristic" then
      return "heuristic"
    end
  end
  return "exact"
end

return M
