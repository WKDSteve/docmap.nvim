---@module 'docmap.core.route_names'
--- What the file and directory names of a file-based router mean, one framework at a time.
---
--- `core/endpoints.lua` (`file_routes`) builds the route trees; the names of Next.js are read there, those of the
--- other frameworks here. Everything in this module looks at a name only: no file is opened, nothing of the editor is
--- used. The rules are those of the frameworks' own documentation:
---
---   * SvelteKit: svelte.dev/docs/kit/routing and /advanced-routing
---   * Nuxt: nuxt.com/docs, the directories `app/pages` and `server`; the server files are read by Nitro
---   * Remix and React Router: v2.remix.run and reactrouter.com, "Route File Naming" / "File Route Conventions"

local M = {}

---The UTF-8 bytes of a code point.
---@param code integer
---@return string
local function utf8(code)
  if code < 0x80 then
    return string.char(code)
  end
  local tail, lead, limit = {}, 0xC0, 0x20
  repeat
    table.insert(tail, 1, string.char(0x80 + code % 0x40))
    code = math.floor(code / 0x40)
    if code >= limit then
      lead, limit = lead + limit, limit / 2
    end
  until code < limit
  return string.char(lead + code) .. table.concat(tail)
end

-- ── SvelteKit ─────────────────────────────────────────────────────────────

---The files that make or shape a route, by what follows the `+` (a `@name` taken out before).
local KIT_COMPONENTS = { page = "page", layout = "layout", error = "error" }
local KIT_MODULES = {
  ["page"] = "page load",
  ["page.server"] = "page server",
  ["layout"] = "layout load",
  ["layout.server"] = "layout server",
  ["server"] = "route",
}
---What a component may end in: `.svelte`, and what the usual preprocessors add to `extensions`.
local KIT_COMPONENT_EXT = { svelte = true, svx = true, md = true }

---What a file of a SvelteKit routes directory is to its segment, or nil when it is none of the router's.
---@param filename string
---@return string? role `page`, `page load`, `page server`, `layout`, `layout load`, `layout server`, `error` or `route`.
---@return string? reset The layout named behind `@` (`+page@(app).svelte`), `""` for the root layout; nil without one.
function M.kit_role(filename)
  local name, ext = filename:match("^%+(.+)%.(%w+)$")
  if not name then
    return nil
  end
  if KIT_COMPONENT_EXT[ext] then
    local base, reset = name:match("^(%l+)@(.*)$")
    if base and base ~= "error" then
      return KIT_COMPONENTS[base], reset
    end
    return KIT_COMPONENTS[name]
  end
  if ext == "js" or ext == "ts" then
    return KIT_MODULES[name]
  end
  return nil
end

---Where the routes directory of a `+` file is on its path: `src/routes`, the documented place, before a `routes`
---directory alone (the setting `kit.files.routes` can name another).
---@param parts string[] The directories of the file.
---@return integer? depth How many of the parts lead to the routes directory.
function M.kit_root(parts)
  for i = 2, #parts do
    if parts[i] == "routes" and parts[i - 1] == "src" then
      return i
    end
  end
  for i, part in ipairs(parts) do
    if part == "routes" then
      return i
    end
  end
  return nil
end

---What a directory of a SvelteKit routes tree is, and what it adds to the URL.
---@param name string
---@return Docmap.RouteKind kind
---@return string part
function M.kit_segment(name)
  -- `[x+3a]` and `[u+1f92a]` write a character a file name cannot hold; two halves of a surrogate pair are one.
  -- What is no character (half a pair, a number beyond Unicode) stays as written: its bytes are no valid UTF-8.
  local plain = name:gsub("%[[xu]%+%x+%]", "")
  local part = name
    :gsub("%[u%+([dD][89abAB]%x%x)%]%[u%+([dD][c-fC-F]%x%x)%]", function(high, low)
      return utf8(0x10000 + (tonumber(high, 16) - 0xD800) * 0x400 + tonumber(low, 16) - 0xDC00)
    end)
    :gsub("%[[xu]%+(%x+)%]", function(hex)
      local code = tonumber(hex, 16)
      if code <= 0x10FFFF and (code < 0xD800 or code > 0xDFFF) then
        return utf8(code)
      end
    end)
  if plain:match("^%(.+%)$") then
    return "group", part
  end
  if plain:match("^%[%.%.%..+%]$") then
    return "catchall", part
  end
  if plain:match("^%[%[.+%]%]$") then
    return "option", part
  end
  return plain:find("[", 1, true) and "dynamic" or "static", part
end

-- ── Nuxt ──────────────────────────────────────────────────────────────────

local NUXT_EXT = { vue = true, js = true, jsx = true, mjs = true, ts = true, tsx = true }
local NITRO_EXT =
  { js = true, jsx = true, mjs = true, cjs = true, ts = true, tsx = true, mts = true, cts = true }
local NITRO_METHODS = {
  connect = true,
  delete = true,
  get = true,
  head = true,
  options = true,
  patch = true,
  post = true,
  put = true,
  trace = true,
}
local NITRO_ENV = { dev = true, prod = true, prerender = true }

---Name and extension of a file Nuxt looks at; nil for what its default `ignore` leaves out.
---@param filename string
---@param extensions table<string, true>
---@return string? stem
local function nuxt_stem(filename, extensions)
  local stem, ext = filename:match("^(.+)%.(%w+)$")
  if not stem or not extensions[ext] or stem:sub(1, 1) == "-" then
    return nil
  end
  for _, suffix in ipairs({ "test", "spec", "stories", "d" }) do
    if stem:sub(-#suffix - 1) == "." .. suffix then
      return nil
    end
  end
  return stem
end

---What a file below `pages` adds to the tree, or nil when it is no page.
---@param filename string
---@return string? segment `index` is the page of its directory.
---@return string? view The named view it fills (`parent@side.vue`): no route of its own.
function M.nuxt_page(filename)
  local stem = nuxt_stem(filename, NUXT_EXT)
  if not stem then
    return nil
  end
  stem = stem:gsub("%.client$", ""):gsub("%.server$", "")
  local base, view = stem:match("^(.*[%w_%]])@([%w_-]+)$")
  return base or stem, view
end

---What a file below `server/api` or `server/routes` adds to the tree, or nil when it is no handler.
---@param filename string
---@return string? segment `index` is the handler of its directory.
---@return string? role The method in its name (`users.post.ts`), `route` without one; behind it the environment, if any.
function M.nitro_handler(filename)
  local stem = nuxt_stem(filename, NITRO_EXT)
  if not stem then
    return nil
  end
  local rest, env = stem:match("^(.+)%.(%l+)$")
  if rest and NITRO_ENV[env] then
    stem = rest
  else
    env = nil
  end
  local base, method = stem:match("^(.+)%.(%l+)$")
  if base and NITRO_METHODS[method] then
    stem = base
  else
    method = nil
  end
  return stem, (method or "route") .. (env and " " .. env or "")
end

---What a directory or a page of a Nuxt tree is.
---@param name string
---@return Docmap.RouteKind
function M.nuxt_segment(name)
  if name:match("^%(.+%)$") then
    return "group"
  end
  -- `[id]+` takes one segment or more
  if name:match("^%[%.%.%.[^%]]*%]$") or name:match("^%[.+%]%+$") then
    return "catchall"
  end
  if name:match("^%[%[[^%[%]]+%]%]$") then
    return "option"
  end
  return name:find("%[.+%]") and "dynamic" or "static"
end

---The projects a file may be a route of when they are Nuxt ones: a `pages` or a `server` directory on its path, and
---the directory it would sit in (`app` is the source directory of Nuxt 4, `src` a common setting before).
---@param parts string[] The directories of the file.
---@return { project: string, depth: integer, what: "pages"|"api"|"routes" }[] places Outermost first; `depth` parts lead to the route directory.
function M.nuxt_places(parts)
  local places = {}
  for i, part in ipairs(parts) do
    local what = part == "pages" and "pages" or nil
    if part == "server" and (parts[i + 1] == "api" or parts[i + 1] == "routes") then
      what = parts[i + 1]
    end
    if what then
      local depth = what == "pages" and i or i + 1
      for _, up in ipairs({ 1, 2 }) do
        if up == 1 or parts[i - 1] == "app" or parts[i - 1] == "src" then
          places[#places + 1] =
            { project = table.concat(parts, "/", 1, i - up), depth = depth, what = what }
        end
      end
    end
  end
  return places
end

-- ── Remix and React Router ────────────────────────────────────────────────

local REMIX_EXT = { js = true, jsx = true, ts = true, tsx = true, md = true, mdx = true }

---What a file's imports say about the framework, or nil when they say nothing.
---@param requires string[]?
---@return { react_router: boolean, config: boolean, flat: boolean }? uses `config`: it can be the `routes.ts` of an app; `flat`: with the file convention.
function M.remix_imports(requires)
  local uses
  for _, mod in ipairs(requires or {}) do
    local remix, router = mod:match("^@remix%-run/([%w-]+)"), mod:match("^@react%-router/([%w-]+)")
    local package = remix or router
    if package then
      uses = uses or { react_router = false, config = false, flat = false }
      uses.react_router = uses.react_router or router ~= nil
      uses.flat = uses.flat or package == "fs-routes"
      uses.config = uses.config
        or package == "fs-routes"
        or package == "route-config"
        or package == "routes-option-adapter"
        or router == "dev"
    end
  end
  return uses
end

---The route name a file below `app/routes` stands for: its own, or its folder's when it is the route module of one.
---@param filename string
---@param parts string[] The directories of the file.
---@param depth integer How many of them lead to `app/routes`.
---@return string? name nil for a file that is no route module.
function M.remix_route(filename, parts, depth)
  local stem, ext = filename:match("^([^.].*)%.(%w+)$")
  if not stem or not REMIX_EXT[ext] then
    return nil
  end
  if #parts == depth then
    return stem
  end
  return #parts == depth + 1 and (stem == "route" or stem == "index") and parts[#parts] or nil
end

---@class Docmap.RemixSegment
---@field raw string As written.
---@field text string Without the brackets that escape.
---@field first boolean The first character is escaped: no `$`, `_` or `(` of the convention.
---@field last boolean The last one is.

---The segments of a flat route name: dots separate them, except inside `[...]`, which takes what is in it literally.
---@param name string
---@return Docmap.RemixSegment[]
function M.remix_segments(name)
  local out, inside = {}, false
  local seg = { raw = "", text = "", first = false, last = false }
  for c in name:gmatch(".") do
    if c == "." and not inside then
      out[#out + 1] = seg
      seg = { raw = "", text = "", first = false, last = false }
    else
      seg.raw = seg.raw .. c
      if c == "[" and not inside then
        inside = true
      elseif c == "]" and inside then
        inside = false
      else
        seg.first = seg.first or (inside and seg.text == "")
        seg.last = inside
        seg.text = seg.text .. c
      end
    end
  end
  out[#out + 1] = seg
  return out
end

---What a segment of a flat route name is and what it adds to the URL.
---@param seg Docmap.RemixSegment
---@return Docmap.RouteKind kind
---@return string? part nil for a pathless one.
function M.remix_segment(seg)
  local text = seg.text
  if not seg.first and text:sub(1, 1) == "_" then
    return "group", nil
  end
  -- a trailing underscore only leaves the parent's layout, the URL is the same
  if not seg.last then
    text = text:gsub("_$", "")
  end
  if seg.first then
    return "static", text
  end
  if text:match("^%(.+%)$") then
    return "option", text
  end
  if text == "$" then
    return "catchall", text
  end
  return text:sub(1, 1) == "$" and "dynamic" or "static", text
end

return M
