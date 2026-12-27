-- TESTS/planted_program_spec.lua — Windows looks for a bare program name in the current folder before $PATH: a
-- cloned project that holds a `git.exe` would have it started. Every git (and Neovim) docmap starts is resolved
-- through lib.nvim.cross.executable first; with a lib.nvim that does not have that, nothing changes.
--
-- Nothing is started: `vim.system` is a fake that records the argv, and the library that resolves it is a fake that
-- puts a marker folder in front (the real one only for a name that no folder of $PATH has).

return function(H)
  local eq = H.eq
  local LIB = "lib.nvim.cross.executable"
  local HELPER = "docmap.core.start_argv"
  -- another spec may stand a helper in that changes nothing: this one asks the real one
  local stood_in, stand_in = package.loaded[HELPER], package.preload[HELPER]
  package.loaded[HELPER], package.preload[HELPER] = nil, nil

  local had_lib, real_lib = pcall(require, LIB)
  local with_argv = setmetatable({
    argv = function(argv)
      local out = vim.list_slice(argv)
      out[1] = "X:/of-path/" .. out[1]
      return out
    end,
  }, { __index = had_lib and real_lib or {} })
  -- a lib.nvim from before the module could answer with an argv
  local without_argv = setmetatable({}, {
    __index = function(_, key)
      if key ~= "argv" and had_lib then
        return real_lib[key]
      end
    end,
  })

  local git_read = require("docmap.core.git_read")

  package.loaded[LIB] = with_argv
  eq(git_read.cmd({ "log" })[1], "X:/of-path/git", "git: the one of $PATH")

  local real_system = vim.system
  local first
  vim.system = function(argv) ---@diagnostic disable-line: duplicate-set-field
    first = argv[1]
    return {}
  end
  local generate_all = require("docmap.editor.generate_all")
  local project = { root = "/fixture/root", title = "x" }
  local ran, why = pcall(generate_all.run, { project }, { luals = false })
  eq(ran, true, "generate all runs: " .. tostring(why))
  eq(first, "X:/of-path/nvim", "generate all: the Neovim of $PATH")

  package.loaded[LIB] = without_argv
  eq(git_read.cmd({ "log" })[1], "git", "git: as before with an older lib.nvim")
  first = nil
  pcall(generate_all.run, { project }, { luals = false })
  eq(first, "nvim", "generate all: as before with an older lib.nvim")
  vim.system = real_system
  package.loaded[LIB] = had_lib and real_lib or nil

  -- ── no start past the helper ───────────────────────────────────────────────
  -- git takes its command from git_read (TESTS/git_read_calls_spec.lua); any other program named in a
  -- `vim.system` / `jobstart` call has to go through the helper itself
  local root = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h"))
  local past = {}
  for rel, kind in vim.fs.dir(root .. "/lua", { depth = 30 }) do
    if kind == "file" and rel:sub(-4) == ".lua" then
      local code = H.slurp(root .. "/lua/" .. rel):gsub("%-%-[^\n]*", "")
      for _, pattern in ipairs({
        "system%s*%(%s*{%s*[\"']",
        "jobstart%s*%(%s*{%s*[\"']",
        "spawn%s*%(%s*[\"']",
      }) do
        if code:find(pattern) then
          past[#past + 1] = rel
        end
      end
    end
  end
  eq(table.concat(past, " "), "", "no program is named in a start past " .. HELPER)

  package.loaded[HELPER], package.preload[HELPER] = stood_in, stand_in
end
