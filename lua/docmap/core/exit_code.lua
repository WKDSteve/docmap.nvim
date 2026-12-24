---@module 'docmap.core.exit_code'
--- The exit code of a finished `vim.system` process.
---
--- libuv reports a process that a signal ended (the OOM killer, a crash) as code 0 plus the signal. Read by its code
--- alone it is a success whose output happens to be short: a churn ranking over half the history, a map that was never
--- written. That is 128 + signal here, as in a shell.

---@param proc { code: integer?, signal: integer? }
---@return integer
return function(proc)
  local code, signal = proc.code or -1, proc.signal or 0
  if code == 0 and signal ~= 0 then
    return 128 + signal
  end
  return code
end
