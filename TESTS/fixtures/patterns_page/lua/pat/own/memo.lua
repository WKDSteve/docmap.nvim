---@module 'pat.own.memo'
--- A memo of its own.
local M = {}

local cache = {}

function M.length(text)
  if cache[text] then
    return cache[text]
  end
  local value = #text
  cache[text] = value
  return value
end

return M
