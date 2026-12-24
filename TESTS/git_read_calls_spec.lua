-- TESTS/git_read_calls_spec.lua -- every git call of the plugin and of the standalone build takes its command from
-- `core/git_read.lua`. A text search over the sources: a command that names git itself is one that goes past it.
-- @cache-inputs lua standalone

return function(H)
  local eq, ok = H.eq, H.ok
  local HOME = "lua/docmap/core/git_read.lua"

  ---The line numbers of `text` where a command starts with git: a list `{ "git"`, or a command line for a shell.
  ---@param text string
  ---@return integer[]
  local function starts(text)
    -- comments out, line breaks kept, so that a list written over several lines is found as well
    local code = ("\n" .. text):gsub("%-%-[^\n]*", ""):gsub("\r", "")
    local found = {}
    for _, pattern in ipairs({
      "{%s*[\"']git[\"']%s*[,}]",
      "{%s*[\"']git[\"']%s*\n",
      "system%s*%(?%s*[\"']git%s",
      "systemlist%s*%(?%s*[\"']git%s",
      "popen%s*%(?%s*[\"']git%s",
      "execute%s*%(?%s*[\"']git%s",
      "spawn%s*%(%s*[\"']git[\"']",
      "jobstart%s*%(%s*[\"']git%s",
      "=%s*[\"']git[\"']%s*\n",
    }) do
      local at = 1
      while true do
        local s, e = code:find(pattern, at)
        if not s then
          break
        end
        found[#found + 1] = select(2, code:sub(1, s):gsub("\n", ""))
        at = e
      end
    end
    return found
  end

  -- the search finds what it is for
  for _, line in ipairs({
    'vim.system({ "git", "log" }, {})',
    'local cmd = { "git" }',
    'local cmd = {\n  "git",\n  "log",\n}',
    "vim.fn.system('git log')",
    'io.popen("git log")',
    'vim.uv.spawn("git", {})',
    'local bin = "git"\n',
  }) do
    eq(#starts(line) > 0, true, "found: " .. line)
  end
  eq(#starts('-- { "git", "log" }\nlocal t = { git = "git log" }'), 0, "not a comment, not a text")

  local root = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h"))
  local seen, past = 0, {}
  for _, dir in ipairs({ "lua", "standalone" }) do
    for rel, kind in vim.fs.dir(root .. "/" .. dir, { depth = 30 }) do
      if kind == "file" and rel:sub(-4) == ".lua" then
        local path = dir .. "/" .. rel
        for _, line in ipairs(starts(H.slurp(root .. "/" .. path))) do
          seen = seen + 1
          if path ~= HOME then
            past[#past + 1] = ("%s:%d"):format(path, line)
          end
        end
      end
    end
  end
  ok(seen > 0, "the command in " .. HOME .. " itself is found")
  eq(table.concat(past, " "), "", "no git call goes past " .. HOME)
end
