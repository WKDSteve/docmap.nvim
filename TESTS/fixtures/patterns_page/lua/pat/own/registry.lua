---@module 'pat.own.registry'
--- A registry of its own.
local M = {}

local entries = {}

function M.register(name, entry)
  entries[name] = entry
end

function M.get(name)
  return entries[name]
end

return M
