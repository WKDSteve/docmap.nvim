---@module 'docmap.core.endpoints'
--- Routes, both halves of `docs/ecosystem.md` §3.1's split.
---
--- **Call-based** route registrations — Express/Fastify/Koa-shaped
--- `app.get(path, handler)` calls — are recognized in an already-parsed
--- JS/TS/TSX tree (`extract`, below) and listed by the Endpoints panel.
---
--- **File-based** routing is the other half and deliberately not a list: a
--- route's parent directory carries real structure there, and flattening it
--- would lose the fact worth showing. `file_routes`, at the end of this file,
--- reads the conventions of Next.js, SvelteKit, Nuxt and Remix off the paths of the
--- scanned files and returns route trees for the Routes view of the
--- Hierarchy; its recognition rule is stated there.
---
--- ## What is recognized, stated narrowly
---
--- `IDENTIFIER.METHOD("/path", ...handler)` where METHOD is a lowercase HTTP
--- verb (`get`/`post`/`put`/`delete`/`patch`/`options`/`head`) or `all`, and
--- the first argument is a string literal starting with `/`. Nothing checks
--- what IDENTIFIER is bound to — the same reasoning `core/plugins.lua`'s
--- `looks_like_repo` gives for a bare-string heuristic: a call shaped exactly
--- like a route registration, with a path-shaped first argument, is already
--- a narrow and specific signal, and requiring a verified `express()`/
--- `Router()` binding first would trade a real, cheap recognizer for a
--- variable-flow analysis this repository does not otherwise do anywhere.
--- The accepted risk, stated rather than hidden: an unrelated object whose
--- own `.get(path, handler)`-shaped method happens to match (a cache, a
--- router-like abstraction) would false-positive — not verified against a
--- real Express application; `docs/ecosystem.md`'s own stated limit ("every
--- framework-syntax claim above is unverified") still applies here.
---
--- `app.use(...)` is not recognized: `use` is not in the method set, since it
--- mounts middleware — optionally with no path at all — rather than
--- registering one route.
---
--- With more than two arguments (middleware chained before the final
--- handler, `app.post(path, authMiddleware, createUser)`), the *last*
--- argument is taken as the handler — the one that actually produces the
--- response, which is the one worth a reader's attention; the middleware
--- before it is real but not this recognizer's concern.
---
--- ## What "framework" means here
---
--- Not guessed from the call shape — Express, Fastify and Koa (via
--- `koa-router`) all accept the identical `app.get(path, handler)` shape, so
--- nothing about the call itself says which one it is. Read instead from
--- this file's own already-extracted `requires`: if the file required
--- `express`/`fastify`/`koa`/`koa-router`/`connect`/`restify`/`hapi`/
--- `@hapi/hapi`, every route in it is labelled with that package;
--- otherwise `framework` is `nil` — the call shape matched, but nothing
--- here claims to know whose convention it is.
---
--- ## What "documented" means
---
--- True only when the handler is a *named* reference (`getUser`, not an
--- inline `function(req, res) {...}` or arrow expression) that resolves to
--- one of this same file's own scanned functions with a non-empty summary.
--- An inline handler has no separate declaration to check, so it is
--- `false` — not "unknown" pretending to be "undocumented."

local M = {}

local HTTP_METHODS = {
  get = true,
  post = true,
  put = true,
  delete = true,
  patch = true,
  options = true,
  head = true,
  all = true,
}

local FRAMEWORK_BY_IMPORT = {
  express = "express",
  fastify = "fastify",
  koa = "koa",
  ["koa-router"] = "koa",
  connect = "connect",
  restify = "restify",
  hapi = "hapi",
  ["@hapi/hapi"] = "hapi",
}

---Parsed queries are per-grammar, same reason `core/lang/ecma.lua` caches
---its own call/identifier queries this way (there, via `lib.lua.memo`).
---@param lang string
local route_query = require("lib.lua.memo").fn(function(lang)
  return vim.treesitter.query.parse(
    lang,
    [[
    (call_expression
      function: (member_expression
        property: (property_identifier) @method)
      arguments: (arguments) @args) @call
    ]]
  )
end, { size = 8 })

---@param requires Docmap.RawRequire[]
---@return string?
local function detect_framework(requires)
  for _, r in ipairs(requires or {}) do
    local known = FRAMEWORK_BY_IMPORT[r.module]
    if known then
      return known
    end
  end
  return nil
end

---@param fns Docmap.FunctionInfo[]
---@return table<string, Docmap.FunctionInfo>
local function index_by_name(fns)
  local by_name = {}
  for _, fn in ipairs(fns) do
    by_name[fn.name] = fn
  end
  return by_name
end

---Every call-based route registration in an already-parsed JS/TS/TSX tree.
---@param root TSNode
---@param src string
---@param lang string
---@param fns Docmap.FunctionInfo[] This file's own already-scanned functions, for the `documented` cross-reference.
---@param requires Docmap.RawRequire[] This file's own already-extracted imports, for `framework`.
---@return Docmap.EndpointSpec[]
function M.extract(root, src, lang, fns, requires)
  local framework = detect_framework(requires)
  local by_name = index_by_name(fns)
  local out = {}

  local query = route_query(lang)
  local id_by_name = {}
  for id, name in ipairs(query.captures) do
    id_by_name[name] = id
  end

  for _, match in query:iter_matches(root, src) do
    local method_nodes = match[id_by_name.method]
    local args_nodes = match[id_by_name.args]
    local call_nodes = match[id_by_name.call]
    local method_node = method_nodes and method_nodes[1]
    local args_node = args_nodes and args_nodes[1]
    local call_node = call_nodes and call_nodes[1]

    if method_node and args_node and call_node then
      local method = vim.treesitter.get_node_text(method_node, src)
      if HTTP_METHODS[method] then
        local path_node = args_node:named_child(0)
        if path_node and path_node:type() == "string" then
          local content = path_node:named_child(0)
          local path = content and vim.treesitter.get_node_text(content, src)
          if path and path:sub(1, 1) == "/" then
            local n = args_node:named_child_count()
            local handler_node = n >= 2 and args_node:named_child(n - 1) or nil
            local handler = handler_node
                and handler_node:type() == "identifier"
                and vim.treesitter.get_node_text(handler_node, src)
              or nil

            local srow = call_node:range()
            local declared = handler
              and by_name[handler]
              and by_name[handler].returns
              and by_name[handler].returns[1]
            out[#out + 1] = {
              returns = declared and declared.type ~= "" and declared.type or nil,
              method = method,
              path = path,
              handler = handler,
              line = srow + 1,
              framework = framework,
              documented = (
                handler ~= nil
                and by_name[handler] ~= nil
                and by_name[handler].summary ~= ""
              ),
            }
          end
        end
      end
    end
  end

  table.sort(out, function(a, b)
    return a.line < b.line
  end)
  return out
end

-- =====================================================================
-- File-based routing: the other half
-- =====================================================================
--
-- A call-based route is one line in one file; a file-based route is a
-- place in a directory tree, and what a reader wants from it is the tree:
-- which segment nests in which, what a layout wraps, where the dynamic
-- parts are. So this half is not found per file during the parse. It reads
-- the paths of the nodes the scan already has and returns route trees, which
-- the Routes view of the page's Hierarchy draws. No file is opened here.
--
-- ## What is recognized: the Next.js conventions, both routers
--
-- **App Router.** A directory named `app` is a route root when a file named
-- `page` or `route` (`.js`, `.jsx`, `.ts`, `.tsx`) lies in or below it. Of
-- several nested `app` directories the topmost is the root. Below it:
--
--   * a route exists where a `page` (a page) or a `route` (a request handler)
--     is; `layout`, `template`, `loading`, `error`, `global-error`,
--     `not-found`, `default`, `forbidden` and `unauthorized` are noted on
--     their segment; every other file is a colocated helper and ignored;
--   * `[id]` is a dynamic segment, `[...rest]` a catch-all, `[[...rest]]` an
--     optional catch-all;
--   * `(name)` is a route group: it organizes files and is no part of the
--     URL, so what is below it keeps the URL it would have without it;
--   * `@name` is a parallel-route slot and `(.)x`, `(..)x`, `(...)x`
--     intercept another route: both are drawn with what they hold, without a
--     URL of their own (a slot renders into the layout above it at that
--     route's URL, an interceptor answers at the URL of the route it
--     intercepts), so neither is counted as a route a second time;
--   * `_name` is a private folder: it and everything below it is no route.
--
-- **Pages Router.** A directory named `pages` is a route root only with
-- evidence, because many projects have a `pages` folder that routes nothing
-- (a Vite app with a router library): it must hold `_app` or `_document`,
-- or a file in or below it must import `next` or `next/...`. Then every
-- JS/TS file below it is a route: `about.tsx` is `/about`, `index` is its
-- directory, the bracket forms mean what they mean above, `api/` holds
-- request handlers, and `_app`, `_document`, `_error` are noted on the root.
--
-- Of an `app` and a `pages` segment on one path the first decides, so
-- `pages/app/x.tsx` is the route `/app/x` and not a second root.
--
-- ## SvelteKit
--
-- The `+` in front of a file's name is the convention and its evidence. The
-- root is the `src/routes` above a `+` file, or a `routes` directory
-- elsewhere; it needs a `+page` or a `+server`. What the names mean is in
-- `core/route_names.lua`. Pages and layouts are `.svelte` files, which no
-- backend reads: the scan hands their names over in `ir.route_evidence`
-- (`core/route_evidence.lua`), they are no nodes of the map, and the root
-- says that they are known by name only. Without that list (a map read back
-- from `module_map.json`) no tree is drawn: it would miss its pages.
--
-- ## Nuxt
--
-- A `pages` directory of `.vue` files is common without Nuxt, so the evidence
-- is a `nuxt.config.*` beside it (also around `app/pages`, the place of Nuxt
-- 4, and `src/pages`). The pages of a project are one tree; the handlers of
-- `server/api` and `server/routes` are read by Nitro and are a tree each, the
-- first below `/api`. A URL with a file per method (`users.get.ts`,
-- `users.post.ts`) is one route. Which layout a page uses is written inside
-- the `.vue` file, so layouts are not drawn. Not read: what the config
-- changes (`dir.pages`, `srcDir`, `serverDir`, `pages`), the routes a module
-- or a hook adds, and `server/middleware`, which answers every URL.
--
-- ## Remix and React Router
--
-- An `app` directory below which a file imports `@remix-run/...` or
-- `@react-router/...` (`react-router` alone is also what an app without file
-- routes imports). The routes are the files of `app/routes` and `route` or
-- `index` in a folder of it, their names read as v2 of Remix does; the nested
-- folders of v1 are not read. An `app/routes.ts` decides, always in React
-- Router: when it imports the `fs-routes` package the files are drawn, and
-- the root says that the config may add, rename or leave out some; when it
-- does not, the root says that the routes are written there and has none.
-- The same settings in `vite.config.*` or `remix.config.js` (`routes`,
-- `ignoredRouteFiles`) are not seen. Whether a route module is a page or a
-- resource without one is written in the file, so the page says "route
-- module".
--
-- ## What "framework" means here
--
-- `"next"` when a file in or below the root imports `next` or `next/...`
-- (read from the nodes' `requires_external`), or, for a `pages` root, when
-- `_app`/`_document` is there. An `app` root without such an import is still
-- drawn, because `page`/`route` files under `app` are a narrow shape, with
-- `framework` nil: the shape matched and nothing says whose convention it is.
--
-- ## What is not recognized
--
-- Beside what is said above: `pageExtensions` and `basePath` from
-- `next.config.*`, `kit.files.routes` and `kit.paths.base` from the config of
-- SvelteKit, `middleware`, and whether an `app` and a `pages` root claim the
-- same URL. A segment called like a directory the scan leaves out: `vendor`,
-- `target`, `build`, `dist` and `out` are read below a route directory
-- (`below_routes`), but do not make a directory one, so `app/build/page.tsx`
-- is missing where it is the only route; `node_modules`, `venv` and the like
-- are always missing.
--
-- Checked against two real trees (an App Router project of Next 14 with eight
-- routes, a Pages Router project of Next 13 with five): the routes found are
-- the ones the directories hold.
-- The segment kinds were counted against the file names of public projects
-- (empty files of the same names): the 770 test apps of Next.js itself with
-- 229 slots and 59 intercepting segments, and one or two projects each for
-- SvelteKit, Nuxt and Remix. The one difference was segments called `target` and
-- `vendor`, which the scan left out then.

local names = require("docmap.core.route_names")

local ROUTE_EXT = { js = true, jsx = true, ts = true, tsx = true }

---What a file of the App Router is to its segment, by its name without the
---extension.
local APP_FILES = {
  page = true,
  route = true,
  layout = true,
  template = true,
  loading = true,
  error = true,
  ["global-error"] = true,
  ["not-found"] = true,
  default = true,
  forbidden = true,
  unauthorized = true,
}

---The files of the Pages Router that are no route, noted on the root.
local PAGES_SPECIAL = { _app = "app", _document = "document", _error = "error" }

---@param path string
---@return string[]
local function split(path)
  local parts = {}
  for part in path:gmatch("[^/]+") do
    parts[#parts + 1] = part
  end
  return parts
end

---What kind of segment a directory or file name is.
---@param name string
---@return Docmap.RouteKind
local function segment_kind(name)
  if name:match("^%(%.+%)") then
    return "intercept"
  end
  if name:match("^%(.+%)$") then
    return "group"
  end
  if name:sub(1, 1) == "@" then
    return "slot"
  end
  if name:match("^%[%[%.%.%..+%]%]$") then
    return "optional"
  end
  if name:match("^%[%.%.%..+%]$") then
    return "catchall"
  end
  if name:match("^%[.+%]$") then
    return "dynamic"
  end
  return "static"
end

---@param requires string[]?
---@return boolean
local function imports_next(requires)
  for _, mod in ipairs(requires or {}) do
    if mod == "next" or mod:sub(1, 5) == "next/" then
      return true
    end
  end
  return false
end

---One segment of a route tree.
---@alias Docmap.RouteKind "root"|"static"|"dynamic"|"catchall"|"optional"|"option"|"group"|"slot"|"intercept"

---@class Docmap.RouteNode
---@field segment string The directory or file name as written (`[slug]`, `(shop)`); the root's own path for a root.
---@field kind Docmap.RouteKind
---@field dir string Path of the segment, relative to the scanned root's parent like a node path. For a file route of the Pages Router the path without the extension.
---@field node string? Id of the map's node for that directory, when there is one: what the Hierarchy re-centers on.
---@field url string? The URL pattern, when a page or a handler makes this segment a route.
---@field handler boolean? True when the route is a request handler (`route.*`, or below `pages/api`), not a page.
---@field files table<string, string> What the segment holds: role (`page`, `layout`, `route`, ...) to node id, or to the path of a file the map has no node for.
---@field resets table<string, string>? SvelteKit: `page` or `layout` to the layout named behind its `@` (`""`: the root layout), the last one it sits in.
---@field children Docmap.RouteNode[] Sorted: groups, static, dynamic, catch-all, optional, slots, intercepting.

---One route tree: an `app` or a `pages` directory.
---@class Docmap.RouteRoot : Docmap.RouteNode
---@field router "app"|"pages"|"remix"|"react-router"|"sveltekit"|"nuxt"|"nitro" `nuxt` is the `pages` directory of a Nuxt project, `nitro` its `server/api` or `server/routes`.
---@field framework string? `"next"`, `"remix"`, `"react-router"`, `"sveltekit"` or `"nuxt"` with evidence, nil when only the shape matched.
---@field config string? The `app/routes.ts` that decides on the routes: a node id. It is not read; without the file convention in it the tree has no routes.
---@field unread string[]? Extensions of its route files that no language backend reads: known by name only.
---@field routes integer How many routes the tree has.

---@class Docmap.Routes
---@field roots Docmap.RouteRoot[] Sorted by directory.
---@field routes integer All routes of all roots.

local KIND_RANK = {
  group = 1,
  static = 2,
  dynamic = 3,
  catchall = 4,
  option = 5,
  optional = 6,
  slot = 7,
  intercept = 8,
}

---The file-based route trees of a scanned tree, or nil when it has none.
---Reads node paths, `requires_external` and `route_evidence` only.
---@param ir Docmap.IR
---@return Docmap.Routes?
function M.file_routes(ir)
  -- Every JS/TS file the map has a node for, and every directory. A node's
  -- file is its `source`: for a directory module that is the index file
  -- inside it, which is exactly what makes `pages/blog/index.tsx` one node.
  local files, dir_node = {}, {}
  for _, id in ipairs(ir.order or {}) do
    local node = ir.nodes[id]
    local path = (node.path or id):gsub("^%./", "")
    if node.kind ~= "file" then
      dir_node[path] = id
    end
    local source = node.source and node.source:gsub("^%./", "")
      or (node.kind == "file" and path or nil)
    local stem, ext = (source or ""):match("([^/]+)%.([%w]+)$")
    if source and stem and ROUTE_EXT[ext] then
      files[#files + 1] = {
        id = id,
        parts = split(source:match("^(.*)/[^/]+$") or ""),
        name = stem .. "." .. ext,
        stem = stem,
        next = imports_next(node.requires_external),
        requires = node.requires_external,
      }
    end
  end
  -- The route files no backend reads. A map read back from its artifact does not have them; without them a tree of
  -- such a framework would be drawn with pages missing, so it is not drawn at all.
  local evidence = ir.route_evidence
  for _, path in ipairs(evidence and evidence.unread or {}) do
    local name = path:match("[^/]+$")
    files[#files + 1] = {
      id = path,
      parts = split(path:match("^(.*)/[^/]+$") or ""),
      name = name,
      stem = name:match("^(.*)%.[%w]+$") or name,
      unread = name:match("%.([%w]+)$") or name,
    }
  end
  if #files == 0 then
    return nil
  end

  -- Which root a file belongs to: the first `app` or `pages` on its path.
  local candidates = {} -- root dir -> { router, files, evidence... }
  local claimed = {} -- directories of another framework: nothing below them is looked at for Next.js
  local function leave_claimed()
    if not next(claimed) then
      return
    end
    -- a new list, not `table.remove`: that moves every file behind each one taken out
    local left = {}
    for _, file in ipairs(files) do
      local at, taken = "", false
      for _, part in ipairs(file.parts) do
        at = at == "" and part or at .. "/" .. part
        if claimed[at] then
          taken = true
          break
        end
      end
      if not taken then
        left[#left + 1] = file
      end
    end
    files = left
  end

  -- SvelteKit: the `+` in front of a route file's name says whose convention it is.
  if evidence then
    for _, file in ipairs(files) do
      local depth = names.kit_role(file.name) and names.kit_root(file.parts)
      if depth then
        local dir = table.concat(file.parts, "/", 1, depth)
        claimed[dir] = true
        candidates[dir] = candidates[dir]
          or { dir = dir, router = "sveltekit", depth = depth, files = {} }
        table.insert(candidates[dir].files, file)
      end
    end
    -- what else lies in such a directory is a helper, whatever its folder is called
    leave_claimed()
  end

  -- Nuxt: the `pages` and the `server` directory of a project with a `nuxt.config`.
  local nuxt = evidence and evidence.nuxt or {}
  if next(nuxt) then
    for _, file in ipairs(files) do
      for _, place in ipairs(names.nuxt_places(file.parts)) do
        if nuxt[place.project] then
          local dir = table.concat(file.parts, "/", 1, place.depth)
          local pages = place.what == "pages"
          if (pages and names.nuxt_page or names.nitro_handler)(file.name) then
            candidates[dir] = candidates[dir]
              or {
                dir = dir,
                router = pages and "nuxt" or "nitro",
                base = place.what == "api" and "/api" or "/",
                depth = place.depth,
                files = {},
              }
            table.insert(candidates[dir].files, file)
          end
          break
        end
      end
    end
    for project in pairs(nuxt) do
      for _, dir in ipairs({ "app", "pages", "server", "src" }) do
        claimed[project == "" and dir or project .. "/" .. dir] = true
      end
    end
    leave_claimed()
  end

  -- Remix and React Router: an `app` directory below which their packages are imported. The files of `app/routes` are
  -- the routes, unless an `app/routes.ts` says otherwise; that file is not read, only what it imports.
  local remix = {} ---@type table<string, { framework: string, flat: boolean, config: string? }> app dir -> what it is
  for _, file in ipairs(files) do
    local uses = names.remix_imports(file.requires)
    for i, part in ipairs(uses and file.parts or {}) do
      if part == "app" then
        local app = table.concat(file.parts, "/", 1, i)
        remix[app] = remix[app] or { framework = "remix", flat = true }
        if uses.react_router then
          remix[app].react_router = true
        end
        if i == #file.parts and file.stem == "routes" and uses.config then
          remix[app].config, remix[app].flat = file.id, uses.flat
        end
      end
    end
  end
  for app, found in pairs(remix) do
    if found.react_router then
      -- React Router has no routes without its `app/routes.ts`
      found.framework = "react-router"
      found.flat = found.flat and found.config ~= nil
    end
    if found.config and not found.flat then
      candidates[app] = {
        dir = app,
        router = found.framework,
        config = found.config,
        depth = #split(app),
        files = {},
      }
    end
  end
  for _, file in ipairs(files) do
    for i, part in ipairs(file.parts) do
      local app = part == "app" and remix[table.concat(file.parts, "/", 1, i)]
      if app and app.flat and file.parts[i + 1] == "routes" then
        if names.remix_route(file.name, file.parts, i + 1) then
          local dir = table.concat(file.parts, "/", 1, i + 1)
          candidates[dir] = candidates[dir]
            or { dir = dir, router = app.framework, config = app.config, depth = i + 1, files = {} }
          table.insert(candidates[dir].files, file)
        end
        break
      end
    end
  end
  for app in pairs(remix) do
    claimed[app] = true
  end
  leave_claimed()

  for _, file in ipairs(files) do
    for i, part in ipairs(file.unread and {} or file.parts) do
      if part == "app" or part == "pages" then
        local dir = table.concat(file.parts, "/", 1, i)
        local root = candidates[dir]
        if not root then
          root = { dir = dir, router = part, depth = i, files = {} }
          candidates[dir] = root
        end
        root.files[#root.files + 1] = file
        break
      end
    end
  end

  local roots = {}
  for _, cand in pairs(candidates) do
    local uses_next, is_route_tree = false, false
    for _, file in ipairs(cand.files) do
      uses_next = uses_next or file.next
      local direct = #file.parts == cand.depth
      if cand.router == "app" then
        is_route_tree = is_route_tree or file.stem == "page" or file.stem == "route"
      elseif direct and (file.stem == "_app" or file.stem == "_document") then
        is_route_tree = true
      end
    end
    if cand.router == "remix" or cand.router == "react-router" then
      cand.framework, is_route_tree = cand.router, true
    elseif cand.router == "nuxt" or cand.router == "nitro" then
      cand.framework, is_route_tree = "nuxt", true
    elseif cand.router == "sveltekit" then
      cand.framework = "sveltekit"
      for _, file in ipairs(cand.files) do
        local role = names.kit_role(file.name)
        is_route_tree = is_route_tree or role == "route" or role:sub(1, 4) == "page"
      end
    elseif cand.router == "pages" then
      cand.framework = (is_route_tree or uses_next) and "next" or nil
      is_route_tree = is_route_tree or uses_next
    else
      cand.framework = uses_next and "next" or nil
    end
    if is_route_tree then
      roots[#roots + 1] = cand
    end
  end
  if #roots == 0 then
    return nil
  end
  table.sort(roots, function(a, b)
    return a.dir < b.dir
  end)

  local total = 0
  local out = {}
  for _, cand in ipairs(roots) do
    ---@type Docmap.RouteRoot
    local root = {
      segment = cand.dir,
      kind = "root",
      dir = cand.dir,
      node = dir_node[cand.dir],
      files = {},
      children = {},
      router = cand.router,
      framework = cand.framework,
      config = cand.config,
      routes = 0,
    }
    local by_dir = { [cand.dir] = root }

    ---The node of a segment path below the root, made on the way down.
    ---@param below string[]
    ---@param read (fun(name: string): Docmap.RouteKind, string?)? What a name is and what it adds to the URL.
    ---@param from Docmap.RouteNode? Where the path starts, when not at the root.
    ---@return Docmap.RouteNode
    local function reach(below, read, from)
      local at = from or root
      local dir = at.dir
      for _, name in ipairs(below) do
        dir = dir .. "/" .. name
        local child = by_dir[dir]
        if not child then
          local kind, part = (read or segment_kind)(name)
          child = {
            segment = name,
            kind = kind,
            part = part,
            dir = dir,
            node = dir_node[dir],
            files = {},
            children = {},
          }
          by_dir[dir] = child
          at.children[#at.children + 1] = child
        end
        at = child
      end
      return at
    end

    local unread = {}
    for _, file in ipairs(cand.files) do
      if file.unread and not unread[file.unread] then
        unread[file.unread] = true
        root.unread = root.unread or {}
        table.insert(root.unread, file.unread)
        table.sort(root.unread)
      end
      local below = {}
      for i = cand.depth + 1, #file.parts do
        below[#below + 1] = file.parts[i]
      end
      if cand.router == "remix" or cand.router == "react-router" then
        local segments = names.remix_segments(names.remix_route(file.name, file.parts, cand.depth))
        local index = segments[#segments].raw == "_index"
        if index then
          table.remove(segments)
        end
        local at, last = root, "root"
        for _, seg in ipairs(segments) do
          at = reach({ seg.raw }, function()
            return names.remix_segment(seg)
          end, at)
          last = at.kind
        end
        local role = index and "index" or last == "group" and "layout" or "page"
        -- of `route` and `index` in one folder the first is the route
        if file.stem ~= "index" or #below == 0 or not at.files[role] then
          at.files[role] = file.id
        end
      elseif cand.router == "sveltekit" then
        local role, reset = names.kit_role(file.name)
        local at = reach(below, names.kit_segment)
        at.files[role] = file.id
        -- a load function or an action without a component beside it is a page to the router all the same
        at.is_page = at.is_page or role:sub(1, 4) == "page"
        if reset then
          at.resets = at.resets or {}
          at.resets[role] = reset
        end
      elseif cand.router == "nuxt" then
        local segment, view = names.nuxt_page(file.name)
        local index = segment == "index"
        if not index then
          below[#below + 1] = segment
        end
        -- `parent.vue` beside `parent/index.vue` is what the pages of `parent/` are shown in
        reach(below, names.nuxt_segment).files[view and "view " .. view or index and "index" or "page"] =
          file.id
      elseif cand.router == "nitro" then
        local segment, role = names.nitro_handler(file.name)
        if segment ~= "index" then
          below[#below + 1] = segment
        end
        local at = reach(below, names.nuxt_segment)
        at.files[role], at.is_handler = file.id, true
      elseif cand.router == "app" then
        local private = false
        for _, name in ipairs(below) do
          private = private or name:sub(1, 1) == "_"
        end
        if APP_FILES[file.stem] and not private then
          reach(below).files[file.stem] = file.id
        end
      elseif #below == 0 and PAGES_SPECIAL[file.stem] then
        root.files[PAGES_SPECIAL[file.stem]] = file.id
      else
        if file.stem ~= "index" then
          below[#below + 1] = file.stem
        end
        reach(below).files.page = file.id
      end
    end

    -- The URL of every segment that is a route, and the order of the children.
    ---@param node Docmap.RouteNode
    ---@param url string? nil in and below a slot or an intercepting segment
    ---@param api boolean
    local function finish(node, url, api)
      if node.kind == "intercept" or node.kind == "slot" then
        url = nil
      elseif url and node.kind ~= "root" and node.kind ~= "group" then
        url = (url == "/" and "" or url) .. "/" .. (node.part or node.segment)
      end
      -- Remix and Nuxt: beside an index the file of the same name is the layout around it
      if node.files.index then
        node.files.layout = node.files.page or node.files.layout
        node.files.page, node.files.index = node.files.index, nil
      end
      node.part = nil
      api = api or (cand.router == "pages" and node.dir == cand.dir .. "/api")
      local is_page = node.files.page ~= nil or node.is_page
      local is_handler = node.files.route ~= nil or node.is_handler
      node.is_page, node.is_handler = nil, nil
      if is_page or is_handler then
        node.url = url
        -- SvelteKit answers with either from one directory, by what the request asks for
        if api or (is_handler and not (is_page and cand.router == "sveltekit")) then
          node.handler = true
        end
        if url then
          root.routes = root.routes + 1
        end
      end
      table.sort(node.children, function(a, b)
        if KIND_RANK[a.kind] ~= KIND_RANK[b.kind] then
          return KIND_RANK[a.kind] < KIND_RANK[b.kind]
        end
        return a.segment < b.segment
      end)
      for _, child in ipairs(node.children) do
        finish(child, url, api)
      end
    end
    finish(root, cand.base or "/", false)

    total = total + root.routes
    out[#out + 1] = root
  end

  return { roots = out, routes = total }
end

---Whether a path is below the route directory of a file-based router, asked while the scan is still at work: the
---requires of the nodes are not resolved yet, their module names as written do for `file_routes`. Where the routes are
---written in an `app/routes.ts` it is `app/routes` all the same, not the whole `app`.
---@param nodes table<string, Docmap.Node>
---@param order string[]
---@param evidence Docmap.RouteEvidence
---@return fun(path: string): boolean
function M.below_routes(nodes, order, evidence)
  local view = {}
  for id, node in pairs(nodes) do
    local requires = {}
    for _, req in ipairs(node.requires_raw or {}) do
      requires[#requires + 1] = req.module
    end
    view[id] =
      { path = node.path, kind = node.kind, source = node.source, requires_external = requires }
  end
  ---@diagnostic disable-next-line: missing-fields
  local found = M.file_routes({ nodes = view, order = order, route_evidence = evidence })
  local dirs = {}
  for _, root in ipairs(found and found.roots or {}) do
    local remix = root.router == "remix" or root.router == "react-router"
    dirs[#dirs + 1] = (
      remix and not root.dir:find("/?routes$") and root.dir .. "/routes" or root.dir
    ) .. "/"
  end
  return function(path)
    path = path:gsub("^%./", "")
    for _, dir in ipairs(dirs) do
      if path:sub(1, #dir) == dir then
        return true
      end
    end
    return false
  end
end

return M
