---@module 'pat.weak.topics'
--- Handlers per topic that nothing in this file calls.
local M = { handlers = {} }

local handlers = M.handlers

function M.on(topic, fn)
  handlers[topic] = handlers[topic] or {}
  table.insert(handlers[topic], fn)
end

return M
