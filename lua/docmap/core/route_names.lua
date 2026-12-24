---@module 'docmap.core.route_names'
--- What the file and directory names of a file-based router mean, one framework at a time.
---
--- `core/endpoints.lua` (`file_routes`) builds the route trees; the names of Next.js are read there, those of the
--- other frameworks here. Everything in this module looks at a name only: no file is opened, nothing of the editor is
--- used. The rules are those of the frameworks' own documentation:
---
---   * SvelteKit: svelte.dev/docs/kit/routing and /advanced-routing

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
  -- `[x+3a]` and `[u+1f92a]` write a character a file name cannot hold; two halves of a surrogate pair are one
  local plain = name:gsub("%[[xu]%+%x+%]", "")
  local part = name
    :gsub("%[u%+(d[89ab]%x%x)%]%[u%+(d[c-f]%x%x)%]", function(high, low)
      return utf8(0x10000 + (tonumber(high, 16) - 0xD800) * 0x400 + tonumber(low, 16) - 0xDC00)
    end)
    :gsub("%[[xu]%+(%x+)%]", function(hex)
      return utf8(tonumber(hex, 16))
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

return M
