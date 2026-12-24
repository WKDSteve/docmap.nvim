-- TESTS/package_many_modules_spec.lua — scripts/package.lua hands every module to luastatic, however many there are.
--
-- cmd.exe takes a line of 8191 characters, and the names of the engine's modules are longer than that together. The
-- script runs here for real up to luastatic, with stand-ins for the toolchain: the manifest names many modules, and
-- the stand-in for luastatic writes down what it was given.

return function(H)
  local eq, ok = H.eq, H.ok
  local windows = vim.fn.has("win32") == 1
  local source = (vim.fn.getcwd():gsub("\\", "/"))
  local base = vim.fs.normalize(vim.fn.tempname()) .. "-package-many"
  local checkout, cwd = base .. "/checkout", base .. "/cwd"

  ---@param path string
  ---@param text string
  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local f = assert(io.open(path, "wb"))
    f:write(text)
    f:close()
  end
  ---@param path string
  ---@return string? text
  local function read(path)
    local f = io.open(path, "rb")
    local text = f and f:read("*a")
    if f then
      f:close()
    end
    return text
  end

  for _, file in ipairs({ "scripts/package.lua", "standalone/shell_quote.lua" }) do
    write(checkout .. "/" .. file, assert(read(source .. "/" .. file)))
  end
  write(checkout .. "/standalone/docmap.lua", "return 1\n")
  write(checkout .. "/lua/docmap/core/i18n/bundled.lua", "return {}\n")

  local want, manifest = { "standalone/docmap.lua" }, {}
  for i = 1, 400 do
    local rel = ("docmap/core/a_module_with_a_long_name_%03d.lua"):format(i)
    write(checkout .. "/lua/" .. rel, "return {}\n")
    want[#want + 1] = rel
    manifest[#manifest + 1] = ("io.stdout:write(%q, '\\n')"):format("lua/" .. rel)
  end
  ok(#table.concat(want, " ") > 8191, "package: the names do not fit a line of cmd.exe")
  write(checkout .. "/scripts/bundle_manifest.lua", table.concat(manifest, "\n") .. "\n")

  write(base .. "/libs/lfs.a", "")
  write(base .. "/libs/lua_tree_sitter.a", "")
  write(base .. "/inc/lua.h", "")
  write(base .. "/liblua.a", "")
  write(
    base .. "/luastatic.lua",
    ([[
local out = assert(io.open(%q, "wb"))
out:write(table.concat(arg, "\n"), "\n", select("#", ...))
out:close()
assert(io.open("docmap.luastatic.c", "wb")):close()
]]):format(base .. "/seen")
  )

  -- the interpreter package.lua starts its helpers with: Neovim, behind a script that adds its flags
  local interpreter = base .. (windows and "/interpreter.cmd" or "/interpreter")
  local nvim = '"' .. vim.v.progpath .. '" -n -i NONE --headless -u NONE -l '
  if windows then
    write(interpreter, "@" .. nvim:gsub("/", "\\") .. "%*\r\n")
  else
    write(interpreter, "#!/bin/sh\nexec " .. nvim .. '"$@"\n')
    vim.uv.fs_chmod(interpreter, 493)
  end

  write(
    base .. "/start.lua",
    ([[
package.preload["lfs"] = function()
  return {
    mkdir = function(p) return vim.uv.fs_mkdir(p, 493) end,
    chdir = function(p) return vim.uv.chdir(p) end,
    dir = function(p) return vim.fs.dir(p) end,
    attributes = function(p) return vim.uv.fs_stat(p) end,
    currentdir = function() return vim.uv.cwd() end,
  }
end
_G.arg = { [-1] = %q, "--out=out" }
dofile(%q)
]]):format(interpreter, checkout .. "/scripts/package.lua")
  )
  vim.fn.mkdir(cwd, "p")
  local done = vim
    .system(
      { vim.v.progpath, "-n", "-i", "NONE", "--headless", "-u", "NONE", "-l", base .. "/start.lua" },
      {
        cwd = cwd,
        text = true,
        timeout = 50000,
        env = {
          LUA_INCDIR = base .. "/inc",
          LUA_LIBA = base .. "/liblua.a",
          DOCMAP_STATIC_LIBS = base .. "/libs",
          LUASTATIC = base .. "/luastatic.lua",
          CC = "no-such-compiler", -- the run ends behind luastatic
        },
      }
    )
    :wait()

  local seen = read(base .. "/seen")
  ok(seen ~= nil, "package: luastatic started: " .. (done.stdout or "") .. (done.stderr or ""))
  local got = vim.split(seen or "", "\n", { plain = true })
  local passed = table.remove(got)
  eq(tonumber(passed), #got, "package: the arguments also arrive as the chunk's own")
  eq(got[#got], "-Iluainc", "package: the headers come last")
  local modules = vim.list_slice(got, 1, #want)
  eq(table.concat(modules, "\n"), table.concat(want, "\n"), "package: every module, in order")
  ok(vim.tbl_contains(got, "docmap/core/i18n/bundled.lua"), "package: the catalogs")
  ok(vim.tbl_contains(got, "lua_tree_sitter.a"), "package: the libraries")
  vim.fn.delete(base, "rf")
end
