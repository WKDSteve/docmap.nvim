-- Test code: when something here comes back nil -- a fixture write, the scanned IR -- this file must
-- crash and name it. The nil guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/watch_events_spec.lua -- the live watch also reacts to `User ReplacerDone` and
-- `User FileopsChanged` (sister plugins that change files without writing a buffer).
--
-- The events are fired by hand: the watch listens for a name, so neither replacer.nvim nor fileops.nvim
-- has to be installed -- the same is true for a user without them.

return function(H)
  H.with_restore({ wipe_only = true }, function(snap)
    local eq, ok = H.eq, H.ok

    local live_root = H.tmpfile("_watch_events")
    ---@param rel string
    ---@param lines string[]
    ---@return string
    local function lwrite(rel, lines)
      local abs = live_root .. "/" .. rel
      vim.fn.mkdir(vim.fn.fnamemodify(abs, ":h"), "p")
      local fd = assert(io.open(abs, "w"), "watch events spec: fixture must be writable")
      fd:write(table.concat(lines, "\n"))
      fd:close()
      return abs
    end

    local file = lwrite("lua/demo/a/init.lua", {
      "---@module 'demo.a'",
      "--- A.",
      "local M = {}",
      "---One.",
      "function M.one()",
      "  return 1",
      "end",
      "return M",
    })
    local outsider = lwrite("notes/scratch.lua", { "-- not part of the scanned tree" })

    local live = require("docmap").install({
      root = live_root,
      source = "lua/demo",
      lua_root = "lua",
      watch = true,
      watch_ms = 40,
    })
    local rescans = 0
    live.on_change(function()
      rescans = rescans + 1
    end)

    local names = { "one" }
    ---Add a function to the file on disk, the way a :Replace run or a file operation changes it: no buffer.
    local function grow(name)
      names[#names + 1] = name
      local lines = { "---@module 'demo.a'", "--- A.", "local M = {}" }
      for _, n in ipairs(names) do
        vim.list_extend(lines, { "---Doc.", "function M." .. n .. "()", "  return 0", "end" })
      end
      lines[#lines + 1] = "return M"
      local fd = assert(io.open(file, "w"))
      fd:write(table.concat(lines, "\n"))
      fd:close()
    end

    ---@param data table|nil
    local function replacer_done(data)
      vim.api.nvim_exec_autocmds("User", { pattern = "ReplacerDone", data = data })
    end
    ---@param data table|nil
    local function fileops_changed(data)
      vim.api.nvim_exec_autocmds("User", { pattern = "FileopsChanged", data = data })
    end
    ---@param ms integer
    local function quiet(ms)
      vim.wait(ms, function()
        return false
      end, 10)
    end

    -- ------------------------------------------------------------- ReplacerDone
    local base = rescans
    replacer_done({
      reason = "cancelled",
      applied = false,
      files = 0,
      spots = 0,
      old = "a",
      new = "b",
    })
    quiet(300)
    eq(rescans, base, "docmap.watch: a :Replace run that wrote nothing does not rescan")

    grow("two")
    replacer_done({ reason = "applied", applied = true, files = 1, spots = 1, old = "a", new = "b" })
    ok(
      vim.wait(5000, function()
        return rescans > base
      end, 10),
      "docmap.watch: an applied :Replace run triggers a rescan"
    )
    eq(
      #live.ir().nodes["lua/demo/a"].functions,
      2,
      "docmap.watch: the IR sees the file the run wrote"
    )

    -- A burst of runs is one scan.
    base = rescans
    for _ = 1, 25 do
      replacer_done({
        reason = "applied",
        applied = true,
        files = 1,
        spots = 1,
        old = "a",
        new = "b",
      })
    end
    quiet(400)
    eq(rescans, base + 1, "docmap.watch: many :Replace runs in a burst are one rescan")

    -- Nobody sends data: no error, no rescan.
    base = rescans
    eq(pcall(replacer_done, nil), true, "docmap.watch: ReplacerDone without data does not raise")
    quiet(200)
    eq(rescans, base, "docmap.watch: ReplacerDone without data does not rescan")

    -- ----------------------------------------------------------- FileopsChanged
    grow("three")
    base = rescans
    fileops_changed({ action = "touch", path = outsider })
    quiet(300)
    eq(rescans, base, "docmap.watch: a file operation outside the source root does not rescan")

    fileops_changed({ action = "rename", path = file })
    ok(
      vim.wait(5000, function()
        return rescans > base
      end, 10),
      "docmap.watch: a file operation on a file under the source root triggers a rescan"
    )
    eq(
      #live.ir().nodes["lua/demo/a"].functions,
      3,
      "docmap.watch: the IR sees the file operation's result"
    )

    base = rescans
    fileops_changed({ action = "delete", path = live_root .. "/lua" })
    ok(
      vim.wait(5000, function()
        return rescans > base
      end, 10),
      "docmap.watch: a folder that holds the source root being moved or deleted triggers a rescan"
    )

    base = rescans
    for _ = 1, 25 do
      fileops_changed({ action = "copy", path = file })
    end
    quiet(400)
    eq(rescans, base + 1, "docmap.watch: many file operations in a burst are one rescan")

    base = rescans
    eq(
      pcall(fileops_changed, { action = "touch" }),
      true,
      "docmap.watch: FileopsChanged without a path does not raise"
    )
    quiet(200)
    eq(rescans, base, "docmap.watch: FileopsChanged without a path does not rescan")

    -- Uninstall takes the listeners with the watch: nothing is left to react.
    live.uninstall()
    base = rescans
    replacer_done({ reason = "applied", applied = true, files = 1, spots = 1, old = "a", new = "b" })
    fileops_changed({ action = "rename", path = file })
    quiet(300)
    eq(rescans, base, "docmap.watch: after uninstall the events are not heard")

    H.wipe_new(snap)
    vim.fn.delete(live_root, "rf")
  end)
end
