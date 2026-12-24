-- TESTS/uri_names_spec.lua — file names and URIs go through lib.nvim.uri.
--
-- Neovim 0.13 calls `vim.uri_from_fname` and its siblings deprecated, and the old functions know no UNC path.

return function(H)
  local eq = H.eq

  local seen
  local saved = {}
  for name, stand_in in pairs({
    ["lib.nvim.cross.open_default"] = function(target)
      seen = target
    end,
    ["docmap.editor.serve"] = { info = function() end },
  }) do
    saved[name] = package.loaded[name] or false
    package.loaded[name] = stand_in
  end
  local root = "//server/share/a b"
  local ran, err = pcall(function()
    require("docmap.bindings.usrcmds.open").show(
      root,
      root .. "/docs/map/index.html",
      "#tab=functions"
    )
  end)
  for name, module in pairs(saved) do
    package.loaded[name] = module or nil
  end
  eq(ran, true, "uri_names: the page opens: " .. tostring(err))
  eq(
    seen,
    "file://server/share/a%20b/docs/map/index.html#tab=functions",
    "uri_names: a map on a network share keeps its server"
  )

  local old = {}
  for _, path in ipairs(vim.fn.globpath(vim.fn.getcwd() .. "/lua", "**/*.lua", true, true)) do
    for number, line in ipairs(vim.fn.readfile(path)) do
      if line:find("vim%.uri_%l") then
        old[#old + 1] = path .. ":" .. number
      end
    end
  end
  eq(table.concat(old, "\n"), "", "uri_names: no function that Neovim 0.13 calls deprecated")
end
