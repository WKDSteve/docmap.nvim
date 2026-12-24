---@module 'docmap.core.route_evidence'
--- What the file-based routers need to know that no node of the map says.
---
--- Most route files of SvelteKit and Nuxt are `.svelte` and `.vue` files, which no language backend reads, so the scan
--- makes no node for them. Their names are all the Routes view needs. The scan hands every file it leaves out to
--- `wants`; the ones a router could mean are kept, by path, in `ir.route_evidence`, beside the map: they are no nodes,
--- count nowhere and are not written to `module_map.json`.
---
--- A `pages` directory of `.vue` files says nothing about Nuxt: other tools have one too. `nuxt.config.*` beside it
--- does, and it is mostly outside of what is scanned, so `gather` looks for it. Only for its name; it is not read.

local names = require("docmap.core.route_names")

local M = {}

local NUXT_CONFIG = {
  ["nuxt.config.ts"] = true,
  ["nuxt.config.js"] = true,
  ["nuxt.config.mjs"] = true,
  ["nuxt.config.cjs"] = true,
  ["nuxt.config.mts"] = true,
  ["nuxt.config.cts"] = true,
}

---@param path string
---@return string[] parts Its directories.
local function dirs_of(path)
  local out = {}
  for part in path:gmatch("([^/]+)/") do
    out[#out + 1] = part
  end
  return out
end

---@class Docmap.RouteEvidence
---@field unread string[] Paths of the files a router may mean and no language backend reads, sorted.
---@field nuxt table<string, true> Directories with a `nuxt.config.*`, among those above a `pages` or `server` directory; `""` is the repository root.

---Could a router mean this file, although the map has no node for it?
---@param rel string Path below the repository root.
---@return boolean
function M.wants(rel)
  local name = rel:match("[^/]+$") or rel
  if name:sub(1, 1) == "+" then
    return true
  end
  local ext = name:match("%.(%w+)$")
  if ext == "md" or ext == "mdx" then -- a route module of Remix can be one
    return rel:find("/app/routes/", 1, true) ~= nil or rel:find("^%.?/?app/routes/") ~= nil
  end
  return (ext == "vue" or ext == "mjs" or ext == "cjs" or ext == "mts" or ext == "cts")
    and names.nuxt_places(dirs_of(rel))[1] ~= nil
end

---@param unread string[] What `wants` kept.
---@param nodes table<string, Docmap.Node> The nodes of the map.
---@param list fun(dir: string): { name: string }[] The entries of a directory below the repository root.
---@return Docmap.RouteEvidence
function M.gather(unread, nodes, list)
  table.sort(unread)
  local nuxt, asked = {}, {}
  local function look(path)
    for _, place in ipairs(names.nuxt_places(dirs_of(path))) do
      if not asked[place.project] then
        asked[place.project] = true
        for _, entry in ipairs(list(place.project)) do
          if NUXT_CONFIG[entry.name] then
            nuxt[place.project] = true
          end
        end
      end
    end
  end
  for _, path in ipairs(unread) do
    look(path)
  end
  for _, node in pairs(nodes) do
    if node.source then
      look((node.source:gsub("^%./", "")))
    end
  end
  return { unread = unread, nuxt = nuxt }
end

return M
