-- TESTS/docmap_command_patterns_spec.lua -- `:DocMap` writes the design patterns layer when `patterns` is on. The
-- live rescans leave it out, so the command that writes the map has to add it: without it the layer a committed map
-- had was dropped. The detector is stood in for.

return function(H)
  local ok = H.ok
  local generate = require("docmap.bindings.usrcmds.generate")
  local registry = require("docmap.editor.registry")
  local root = (vim.fn.tempname():gsub("\\", "/"))
  H.write(root .. "/lua/x/a.lua", { "---@module 'x.a'", "--- A.", "return {}" })

  local name = "lib.nvim.patterns.detect"
  local real = package.loaded[name]
  package.loaded[name] = {
    scan = function()
      return { { path = "lua/x/a.lua", pattern = "debounce", confidence = 0.9, line = 3 } }
    end,
  }
  local cfg =
    require("docmap.config").build(root, { patterns = true, luals = false, scan_cache = false })
  local handle = registry.install(cfg, { lazy = true })
  local said = {}
  local function say(text)
    said[#said + 1] = text
  end
  local ran, err = pcall(generate.run, {
    cfg = cfg,
    handle = handle,
    notify = { info = say, warn = say, error = say },
  })
  registry.uninstall(handle)
  package.loaded[name] = real
  local json = H.slurp(root .. "/docs/map/module_map.json")
  vim.fn.delete(root, "rf")

  ok(ran, "the command runs: " .. tostring(err))
  ok(json and json:find('"debounce"', 1, true), "the map carries the pattern")
end
