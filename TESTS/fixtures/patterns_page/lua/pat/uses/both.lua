---@module 'pat.uses.both'
--- A registry of lib.nvim and a debounce of its own.
local registry = require("lib.nvim.registry")
local M = { registry = registry }

local timer = vim.uv.new_timer()

function M.later(fn)
  timer:stop()
  timer:start(100, 0, fn)
end

return M
