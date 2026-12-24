-- TESTS/release_pins_spec.lua — what the release build takes from the network is pinned.
--
-- Static: reads scripts/build_engine_release.sh and release-engine.yml, runs nothing. Every repository the script
-- compiles comes through `clone_pinned` with a full commit sha, and tree-sitter-cli is installed in one version.

return function(H)
  local eq = H.eq
  local here = vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
  local root = vim.fs.dirname(here)

  ---@param path string
  ---@return string[] lines Without comment lines.
  local function code(path)
    local out = {}
    for line in io.lines(root .. "/" .. path) do
      line = line:gsub("\r$", "")
      if not line:match("^%s*#") then
        out[#out + 1] = line
      end
    end
    return out
  end

  ---Lines of the release script that take a repository past `clone_pinned`, or without a full sha.
  ---@param lines string[]
  ---@return string[] bad
  ---@return integer pinned
  local function unpinned(lines)
    local bad, pinned, inside = {}, 0, false
    for _, line in ipairs(lines) do
      if line:match("^clone_pinned%(%)") then
        inside = true
      elseif inside then
        inside = line ~= "}"
      elseif line:match("git%s.*clone%s") or line:match("git%s.*fetch%s") then
        bad[#bad + 1] = line
      elseif line:match("clone_pinned%s") then
        local sha = line:match("^%s*clone_pinned%s+https://%S+%s+(%x+)%s")
        if sha and #sha == 40 then
          pinned = pinned + 1
        else
          bad[#bad + 1] = line
        end
      end
    end
    return bad, pinned
  end

  local script = code("scripts/build_engine_release.sh")
  local bad, pinned = unpinned(script)
  eq(table.concat(bad, "\n"), "", "every clone of the release build names a full commit sha")
  eq(pinned >= 23, true, "the clones are there to be checked, found " .. pinned)

  -- the detector sees what it is for
  local probe = unpinned({
    'git clone --depth 1 https://example.invalid/a.git "$work/a"',
    'clone_pinned https://example.invalid/b.git main "$work/b"',
    'clone_pinned https://example.invalid/c.git abc123 "$work/c"',
  })
  eq(#probe, 3, "a clone without a sha is reported")

  local versions, loose = {}, {}
  for _, path in ipairs({
    "scripts/build_engine_release.sh",
    ".github/workflows/release-engine.yml",
  }) do
    for _, line in ipairs(code(path)) do
      if line:match("npm%s+install.*tree%-sitter%-cli") then
        local version = line:match("tree%-sitter%-cli@([%d%.]+)")
          or (line:find("tree-sitter-cli@$TREE_SITTER_CLI_VERSION", 1, true) and "variable")
        if not version then
          loose[#loose + 1] = path .. ": " .. line
        elseif version ~= "variable" then
          versions[version] = true
        end
      end
      local assigned = line:match("^TREE_SITTER_CLI_VERSION=([%d%.]+)$")
      if assigned then
        versions[assigned] = true
      end
    end
  end
  eq(table.concat(loose, "\n"), "", "tree-sitter-cli is installed with a version")
  eq(vim.tbl_count(versions), 1, "script and workflow name the same tree-sitter-cli")
end
