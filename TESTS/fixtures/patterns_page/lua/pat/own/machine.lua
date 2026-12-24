---@module 'pat.own.machine'
--- A state machine of its own.
local M = {}

M.transitions = {
  { from = "idle", event = "start", to = "running" },
  { from = "running", event = "stop", to = "idle" },
}

return M
