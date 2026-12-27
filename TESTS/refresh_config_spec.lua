-- TESTS/refresh_config_spec.lua -- `refresh_maps` writes into the folder it judged: the `out_dir` of the
-- checkout's `.docmap.json`. git is stood in for, so no process is started.

return function(H)
  local ok = H.ok
  local refresh = require("docmap.testing.refresh")
  local gitq = require("docmap.testing.git")
  local dir = (vim.fn.tempname():gsub("\\", "/"))
  local root = dir .. "/repo"

  H.write(root .. "/.docmap.json", { '{ "out_dir": "build/map" }' })
  H.write(root .. "/lua/x/a.lua", { "---@module 'x.a'", "--- A.", "return {}" })
  -- a committed page at the default place
  H.write(root .. "/docs/map/overview.md", { "committed" })

  local real = gitq.run
  gitq.run = function(_, args)
    if args[1] == "ls-files" then
      -- nothing below build/map is tracked
      return args[3] == "build/map" and "" or "docs/map/overview.md"
    end
    if args[1] == "check-ignore" then
      return args[3] == "build/map/module_map.json" and args[3] or ""
    end
    return nil
  end
  local said = {}
  local sink = {
    write = function(_, text)
      said[#said + 1] = text
    end,
    flush = function() end,
  }
  local ran, code = pcall(refresh.main, { "--dir=" .. dir, "--create" }, sink, sink)
  gitq.run = real

  local json = H.slurp(root .. "/build/map/module_map.json")
  local page = H.slurp(root .. "/docs/map/overview.md")
  vim.fn.delete(dir, "rf")

  ok(ran and code == 0, "the run ends well: " .. tostring(code) .. " " .. table.concat(said))
  ok(json ~= nil, "the map is where it was judged: " .. table.concat(said))
  ok(
    page and page:find("committed", 1, true),
    "the folder git tracks is left alone: " .. tostring(page)
  )
end
