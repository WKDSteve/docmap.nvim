---@module 'pat.own.debounce'
--- A debounce of its own: the kept timer starts anew.
local M = {}

local timer = vim.uv.new_timer()

function M.later(fn)
  timer:stop()
  timer:start(100, 0, fn)
end

return M
