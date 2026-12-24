---@module 'pat.own.events'
--- An event bus of its own.
local M = {}

local handlers = {}

function M.on(topic, fn)
  handlers[topic] = handlers[topic] or {}
  table.insert(handlers[topic], fn)
end

function M.emit(topic, value)
  for _, fn in ipairs(handlers[topic] or {}) do
    fn(value)
  end
end

return M
