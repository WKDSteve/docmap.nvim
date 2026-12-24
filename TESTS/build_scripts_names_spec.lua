-- TESTS/build_scripts_names_spec.lua — the build scripts in a checkout whose folder has an unusual name.
--
-- `scripts/package.lua` and `scripts/bundle_manifest.lua` start their commands through a shell, and the path of the
-- checkout is part of the line. Each script runs here for real, from a copy in a temp folder, with stand-ins for what
-- it needs of the toolchain (`lfs`, the interpreter, the engine): the path has to arrive as it is.

return function(H)
  local eq = H.eq
  local windows = vim.fn.has("win32") == 1
  local here = vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
  local source = vim.fs.dirname(here)

  -- `%` and `"` are left out: cmd.exe reads the first, and no Windows name holds the second
  local names = { "plain", "with space ~ü", "a`touch ran`b", "a$(touch ran)b", "it's" }
  if not windows then
    names[#names + 1] = 'a"b'
    names[#names + 1] = "a\nb"
  end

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

  -- what the scripts ask of lfs up to the lines under test
  local LFS = [[
package.preload["lfs"] = function()
  return {
    mkdir = function(p) return vim.uv.fs_mkdir(p, 493) end,
    dir = function() return function() return nil end end,
    attributes = function() return nil end,
    currentdir = function() return vim.uv.cwd() end,
  }
end
]]

  ---Run `<checkout>/scripts/<script>` in a folder of its own, with `args` as its `arg`.
  ---@param base string
  ---@param checkout string
  ---@param script string
  ---@param args table
  ---@return string cwd The folder it ran in: a command read out of a name would leave its file here.
  local function run(base, checkout, script, args)
    local cwd = base .. "/cwd"
    vim.fn.mkdir(cwd, "p")
    local start = base .. "/start.lua"
    write(
      start,
      LFS
        .. ("_G.arg = %s\ndofile(%q)\n"):format(
          vim.inspect(args),
          checkout .. "/scripts/" .. script
        )
    )
    vim
      .system({ vim.v.progpath, "-n", "-i", "NONE", "--headless", "-u", "NONE", "-l", start }, {
        cwd = cwd,
        text = true,
        timeout = 60000,
        env = { LUA_INCDIR = "none", LUA_LIBA = "none", DOCMAP_STATIC_LIBS = "none" },
      })
      :wait()
    return cwd
  end

  for i, name in ipairs(names) do
    local shown = vim.inspect(name)

    -- package.lua hands its own path and the checkout to the interpreter that measures the manifest
    do
      local base = vim.fs.normalize(vim.fn.tempname()) .. "-package-" .. i
      local checkout = base .. "/" .. name
      for _, file in ipairs({ "scripts/package.lua", "standalone/shell_quote.lua" }) do
        write(checkout .. "/" .. file, assert(read(source .. "/" .. file)))
      end
      local interpreter = base .. "/interpreter"
      if not windows then
        write(interpreter, '#!/bin/sh\nprintf "%s|" "$@" >"$(dirname "$0")/seen"\n')
        vim.uv.fs_chmod(interpreter, 493)
      end
      local cwd = run(base, checkout, "package.lua", { [-1] = interpreter, "--out=out" })
      eq(vim.uv.fs_stat(cwd .. "/ran"), nil, "package.lua starts nothing out of the name " .. shown)
      if not windows then
        local repo = checkout .. "/scripts/.."
        eq(
          read(base .. "/seen"),
          repo .. "/scripts/bundle_manifest.lua|" .. repo .. "|",
          "package.lua hands on the checkout " .. shown
        )
      end
      vim.fn.delete(base, "rf")
    end

    -- bundle_manifest.lua asks git for the HEAD of the checkout, and probes the engine with that commit
    do
      local base = vim.fs.normalize(vim.fn.tempname()) .. "-manifest-" .. i
      local checkout = base .. "/" .. name
      for _, file in ipairs({
        "scripts/bundle_manifest.lua",
        "scripts/manifest_rules.lua",
        "standalone/shell_quote.lua",
      }) do
        write(checkout .. "/" .. file, assert(read(source .. "/" .. file)))
      end
      write(
        checkout .. "/standalone/docmap.lua",
        ('local f = io.open(%q, "ab")\nf:write(table.concat(arg, " ", 2), "\\n")\nf:close()\n'):format(
          base .. "/probes"
        )
      )
      vim.fn.mkdir(checkout .. "/.deps/bundle-manifest-write", "p")
      ---@param args string[]
      ---@return string stdout
      local function git(args)
        local done =
          vim.system(vim.list_extend({ "git" }, args), { cwd = checkout, text = true }):wait()
        return vim.trim(done.stdout or "")
      end
      git({ "init", "-q" })
      git({
        "-c",
        "user.name=t",
        "-c",
        "user.email=t@example.invalid",
        "-c",
        "commit.gpgsign=false",
        "commit",
        "-q",
        "--allow-empty",
        "-m",
        "one",
      })
      local sha = git({ "rev-parse", "HEAD" })
      eq(#sha, 40, "the checkout has a commit: " .. shown)
      local cwd = run(base, checkout, "bundle_manifest.lua", { checkout })
      eq(vim.uv.fs_stat(cwd .. "/ran"), nil, "bundle_manifest.lua starts nothing out of " .. shown)
      eq(
        (read(base .. "/probes") or ""):find("--api=commit/" .. sha, 1, true) ~= nil,
        true,
        "bundle_manifest.lua finds the HEAD of " .. shown
      )
      vim.fn.delete(base, "rf")
    end
  end
end
