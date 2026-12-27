-- TESTS/mcp_checklist_timeout_spec.lua -- the `git log` of the `docmap_checklist` tool has the ceiling the tool
-- waits for: without it git ran on after the tool had answered. git is stood in for.

return function(H)
  local ok, eq = H.ok, H.eq
  local tools = require("docmap.mcp.tools")

  local real = vim.system
  local asked
  vim.system = function(_, opts, on_exit)
    asked = opts
    on_exit({ code = 124, signal = 15, stdout = "", stderr = "" })
    return {}
  end
  local handle = {
    root = (vim.fn.getcwd():gsub("\\", "/")),
    cfg = { git_log_timeout_ms = 4000 },
    ir = function()
      return { checklist = { total = 0, files = {} } }
    end,
  }
  local ran, answer = pcall(tools.call, handle, "docmap_checklist", {})
  vim.system = real

  ok(ran, "the tool answers: " .. tostring(answer))
  eq(asked and asked.timeout, 4000, "git is ended after the configured time")
  local said = vim.json.decode(answer.content[1].text)
  eq(said.available, false, "a git that was ended is no answer")
  ok(said.reason:find("did not finish within 4s", 1, true), "and it says so: " .. said.reason)
end
