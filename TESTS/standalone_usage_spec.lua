-- TESTS/standalone_usage_spec.lua — the usage line of `standalone/docmap.lua` does not need the dependencies.
--
-- A flag in root position (`--help`, a typo) prints the usage and exits 2. The usage text comes out of this
-- repository's own catalog, so a `lib.nvim` that cannot be found must not turn it into "lib.nvim not found", exit 1.
-- The engine runs from a copy of `standalone/` and the catalog, so that no sibling or `.deps` checkout resolves.
--
-- Needs a PUC Lua with `lfs` and `dkjson` on PATH; without one it prints an n/a line (the gate `standalone` of
-- `scripts/ci.lua` has the same need).

return function(H)
  local eq, ok = H.eq, H.ok
  local root = (vim.fn.getcwd():gsub("\\", "/"))

  local lua = dofile(root .. "/scripts/puc_lua.lua").find()
  if not lua then
    print("n/a  no PUC Lua 5.3+ with lfs and dkjson on PATH")
    return
  end

  local copy = (vim.fn.tempname() .. "/repo"):gsub("\\", "/")
  for _, sub in ipairs({ "standalone", "lua/docmap/core/i18n" }) do
    vim.fn.mkdir(copy .. "/" .. sub, "p")
    for name, kind in vim.fs.dir(root .. "/" .. sub) do
      if kind == "file" then
        ok(vim.uv.fs_copyfile(root .. "/" .. sub .. "/" .. name, copy .. "/" .. sub .. "/" .. name))
      end
    end
  end

  local function run(...)
    return vim
      .system({ lua, copy .. "/standalone/docmap.lua", ... }, {
        text = true,
        cwd = copy,
        -- an empty value counts as unset for the search in `ensure`
        env = { LIB_NVIM_DIR = "", DOCMAP_LOCALE = "" },
      })
      :wait(30000)
  end

  for _, flag in ipairs({ "--help", "--check" }) do
    local ran = run(flag)
    eq(ran.code, 2, flag .. " in root position exits 2: " .. tostring(ran.stderr))
    ok((ran.stderr or ""):find("usage:", 1, true) ~= nil, flag .. " prints the usage")
  end

  local ran = run("--locale=de", "--help")
  eq(ran.code, 2, "--locale in root position exits 2")
  ok((ran.stderr or ""):find("Verwendung:", 1, true) ~= nil, "in German")

  -- the control: a real root does need lib.nvim, so the copy really resolves none
  ran = run(".")
  eq(ran.code, 1, "a run without lib.nvim still stops")
  ok((ran.stderr or ""):find("lib.nvim not found", 1, true) ~= nil, "and says why")

  vim.fn.delete(vim.fs.dirname(copy), "rf")
end
