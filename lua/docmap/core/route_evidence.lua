---@module 'docmap.core.route_evidence'
--- What the file-based routers need to know that no node of the map says.
---
--- Most route files of SvelteKit are `.svelte` files, which no language backend reads, so the scan makes no node for
--- them. Their names are all the Routes view needs. The scan hands every file it leaves out to `wants`; the ones a
--- router could mean are kept, by path, in `ir.route_evidence`, beside the map: they are no nodes, count nowhere and
--- are not written to `module_map.json`.

local M = {}

---@class Docmap.RouteEvidence
---@field unread string[] Paths of the files a router may mean and no language backend reads, sorted.

---Could a router mean this file, although the map has no node for it?
---@param rel string Path below the repository root.
---@return boolean
function M.wants(rel)
  local name = rel:match("[^/]+$") or rel
  return name:sub(1, 1) == "+"
end

---@param unread string[] What `wants` kept.
---@return Docmap.RouteEvidence
function M.gather(unread)
  table.sort(unread)
  return { unread = unread }
end

return M
