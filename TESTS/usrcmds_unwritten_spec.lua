-- TESTS/usrcmds_unwritten_spec.lua — quitting while `:DocMap full` waits for lua-language-server writes nothing: the
-- exit leaves a note per project, and the next `:DocMap` there says it once.

return function(H)
  H.with_restore({ groups = { "docmap.revisions.", "docmap.unwritten" } }, function()
    local eq, ok = H.eq, H.ok
    local api = vim.api
    local docmap = require("docmap")

    local state = vim.fs.normalize(H.tmpfile("_unwritten_state"))
    local unwritten = require("docmap.bindings.unwritten")
    local generate = require("docmap.bindings.usrcmds.generate")

    ---@param suffix string
    ---@return string
    local function project(suffix)
      local root = vim.fs.normalize(H.tmpfile(suffix))
      vim.fn.mkdir(root .. "/lua/demo", "p")
      vim.fn.writefile(
        { "---@module 'demo.a'", "--- A.", "local M = {}", "return M" },
        root .. "/lua/demo/a.lua"
      )
      return root
    end
    local one, two = project("_one"), project("_two")

    local started = {} ---@type string[] the text each run began with
    local said = {} ---@type string[]
    local answers = {} ---@type table<string, fun(err: string?)>

    ---`:DocMap full` in a running editor, its answer held back.
    ---@param root string
    local function full(root)
      local function note(msg)
        said[#said + 1] = msg
      end
      generate.run({
        cfg = { root = root, title = vim.fs.basename(root), progress_style = "notify" },
        handle = {
          rescan_async = function(_, done)
            answers[root] = function(err)
              if err then
                done(nil, nil, err)
              else
                done({ meta = { counts = { module = 1 } }, edges = {} }, {}, nil)
              end
            end
            return true
          end,
        },
        notify = { info = note, warn = note, error = note },
      }, { luals = true })
    end

    local function noted(root)
      return vim.uv.fs_stat(unwritten.path(root)) ~= nil
    end

    ---What the exit runs: the hook the first run registered.
    local function quit()
      for _, au in ipairs(api.nvim_get_autocmds({ event = "VimLeavePre" })) do
        if au.desc and au.desc:find("unwritten", 1, true) and au.callback then
          au.callback({})
        end
      end
    end

    local real = {
      dir = unwritten.dir,
      uis = api.nvim_list_uis,
      write = docmap.write_artifacts,
      notify = vim.notify,
      progress = package.loaded["docmap.bindings.progress"],
    }
    unwritten.dir = function()
      return state
    end
    api.nvim_list_uis = function()
      return { {} }
    end
    docmap.write_artifacts = function()
      return {}
    end
    package.loaded["docmap.bindings.progress"] = {
      create = function(_, text)
        started[#started + 1] = text
        return { finish = function() end }
      end,
    }

    local passed, failure = pcall(function()
      full(one)
      ok(started[1]:find("writes nothing", 1, true), "start: says that quitting now loses the run")
      quit()
      ok(noted(one), "quit with a run open: a note for that project")
      ok(not noted(two), "... and none for another")

      answers[one](nil)
      ok(not noted(one), "a run that writes the map drops the note")
      quit()
      ok(not noted(one), "quit with no run open: nothing is written")

      full(one)
      answers[one]("boom")
      quit()
      ok(not noted(one), "a failed run is not open either")

      full(one)
      full(two)
      quit()
      ok(noted(one) and noted(two), "two projects open: a note each")

      -- the next `:DocMap` of a project, here `check`, which writes nothing itself
      vim.notify = function(msg)
        said[#said + 1] = tostring(msg)
      end
      require("docmap.bindings.usrcmds").setup({
        root = one,
        source = "lua/demo",
        lua_root = "lua",
        command_name = "DocMapUnwritten",
        telemetry = false,
      })
      local function reports()
        said = {}
        vim.cmd("DocMapUnwritten check")
        vim.wait(200)
        local n = 0
        for _, msg in ipairs(said) do
          if msg:find("was not written last time", 1, true) then
            n = n + 1
          end
        end
        return n
      end
      eq(reports(), 1, "the next :DocMap in the project says it")
      ok(not noted(one), "... drops the note")
      ok(noted(two), "... and leaves the other project's")
      eq(reports(), 0, "... once")

      -- a state folder that cannot be made: the exit stays quiet
      local blocked = state .. "_file"
      vim.fn.writefile({ "x" }, blocked)
      unwritten.dir = function()
        return blocked .. "/sub"
      end
      full(one)
      said = {}
      ok(pcall(quit), "a note that cannot be written raises nothing")
      eq(#said, 0, "... and says nothing")
    end)

    -- leave no run open behind: the real hook would write into the real state folder
    unwritten.dir = function()
      return state
    end
    for _, answer in pairs(answers) do
      pcall(answer, nil)
    end
    unwritten.dir = real.dir
    api.nvim_list_uis = real.uis
    docmap.write_artifacts = real.write
    vim.notify = real.notify
    package.loaded["docmap.bindings.progress"] = real.progress
    pcall(api.nvim_del_user_command, "DocMapUnwritten")
    if not passed then
      error(failure, 0)
    end
  end)
end
