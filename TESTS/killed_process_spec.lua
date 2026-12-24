-- TESTS/killed_process_spec.lua — a git or Neovim that a signal ended is a failure, not a short answer.
--
-- libuv reports it as exit code 0 plus the signal, with whatever was written so far. A `vim.system` stand-in gives that
-- answer: the real one needs a process killed at the right moment.

return function(H)
  local eq, ok = H.eq, H.ok
  local real_system = vim.system

  local exit_code = require("docmap.core.exit_code")
  eq(exit_code({ code = 0, signal = 0 }), 0, "exit_code: a clean exit")
  eq(exit_code({ code = 0, signal = 9 }), 137, "exit_code: a signal is 128 + signal")
  eq(
    exit_code({ code = 124, signal = 15 }),
    124,
    "exit_code: a code of its own stays (vim.system's timeout)"
  )
  eq(exit_code({ code = 3 }), 3, "exit_code: no signal field")

  local function ctx_of()
    local said = { info = {}, warn = {} }
    return {
      cfg = { root = "/fixture/root", out_dir = "docs/map" },
      handle = {
        ir = function()
          error("a cut-off answer was read as a whole one")
        end,
      },
      command_name = "DocMap",
      notify = {
        info = function(msg)
          said.info[#said.info + 1] = msg
        end,
        warn = function(msg)
          said.warn[#said.warn + 1] = msg
        end,
      },
    },
      said
  end

  local ran, err = pcall(function()
    vim.system = function(_, _, on_exit) ---@diagnostic disable-line: duplicate-set-field
      vim.schedule(function()
        on_exit({ code = 0, signal = 9, stdout = "\30lua/a.lua\0", stderr = "" })
      end)
      return {}
    end

    for _, name in ipairs({ "churn", "diff" }) do
      local ctx, said = ctx_of()
      require("docmap.bindings.usrcmds." .. name).run(ctx, name == "diff" and "HEAD" or "")
      vim.wait(2000, function()
        return #said.info + #said.warn > 0
      end, 5)
      eq(#said.info, 0, name .. ": half an answer is no result")
      eq(#said.warn, 1, name .. ": it is a warning")
    end

    local results
    require("docmap.editor.generate_all").run({ { root = "/fixture/root" } }, {
      on_done = function(r)
        results = r
      end,
    })
    vim.wait(2000, function()
      return results ~= nil
    end, 5)
    ok(
      results and results[1] and results[1].ok == false,
      "generate_all: a killed Neovim wrote no map"
    )
    eq(
      results and results[1] and results[1].err,
      "exit code 137",
      "generate_all: naming the signal"
    )
  end)
  vim.system = real_system
  if not ran then
    error(err, 0)
  end
end
