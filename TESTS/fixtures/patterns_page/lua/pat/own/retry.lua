---@module 'pat.own.retry'
--- A retry of its own whose delay grows.
local M = {}

function M.try(job)
  if job.run() or job.attempt >= 5 then
    return
  end
  job.attempt = job.attempt + 1
  job.delay = job.delay * 2
  vim.defer_fn(function()
    M.try(job)
  end, job.delay)
end

return M
