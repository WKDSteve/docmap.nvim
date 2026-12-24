-- TESTS/release_pins_spec.lua — what the release build takes from the network is pinned.
--
-- Static: reads scripts/build_engine_release.sh, release-engine.yml and ci.yml, runs nothing. Every repository the
-- script compiles comes through `clone_pinned` with a full commit sha, every download through `fetch` (sha256),
-- every npm package it installs has one version, and tree-sitter-cli is the same version in all three files. It
-- guards against a line written without a pin, not against somebody who sets out to get around it.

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

  -- The ways a line takes something from the network by itself.
  local TAKES = {
    "git%s.*clone%s",
    "git%s.*fetch%s",
    "git%s.*pull%f[%W]",
    "git%s.*submodule%s",
    "gh%s+repo%s+clone%s",
    "%f[%w]curl%s",
    "%f[%w]wget%s",
  }

  ---Lines of the release script that take something past `clone_pinned` / `fetch`, or a repository without a full
  ---sha.
  ---@param lines string[]
  ---@return string[] bad
  ---@return integer pinned
  local function unpinned(lines)
    local bad, pinned, inside = {}, 0, false
    for _, line in ipairs(lines) do
      if line:match("^clone_pinned%(%)") or line:match("^fetch%(%)") then
        inside = true
      elseif inside then
        inside = line ~= "}"
      elseif
        vim.iter(TAKES):any(function(pattern)
          return line:match(pattern) ~= nil
        end)
      then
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

  ---Lines that install an npm package without saying which version. `npm ci` takes the lockfile's.
  ---@param lines string[]
  ---@return string[] loose
  local function unversioned(lines)
    local loose = {}
    for _, line in ipairs(lines) do
      local installs = line:match("npm%s+install%f[%W]")
        or line:match("npm%s+i%f[%W]")
        or line:match("npm%s+add%f[%W]")
      local versioned = line:match("@%d+%.%d+%.%d+")
        or line:find("@$TREE_SITTER_CLI_VERSION", 1, true)
      if installs and not versioned then
        loose[#loose + 1] = line
      end
    end
    return loose
  end

  local script = code("scripts/build_engine_release.sh")
  local bad, pinned = unpinned(script)
  eq(table.concat(bad, "\n"), "", "every clone and download of the release build is pinned")
  eq(pinned >= 23, true, "the clones are there to be checked, found " .. pinned)

  -- the detectors see what they are for
  local probe = unpinned({
    'git clone --depth 1 https://example.invalid/a.git "$work/a"',
    'clone_pinned https://example.invalid/b.git main "$work/b"',
    'clone_pinned https://example.invalid/c.git abc123 "$work/c"',
    'git -C "$work/d" pull',
    'git -C "$work/e" submodule update --init',
    'curl -fsSL -o "$work/f" https://example.invalid/f',
    "wget https://example.invalid/g",
    'gh repo clone example/h "$work/h"',
  })
  eq(#probe, 8, "a clone or download without a pin is reported")
  eq(#unversioned({
    "npm install --ignore-scripts --no-audit",
    "npm install -g tree-sitter-cli",
    "npm i left-pad@latest",
    "npm ci --ignore-scripts",
    "npm install -g tree-sitter-cli@0.27.1",
  }), 3, "an npm install without a version is reported")

  local release = { "scripts/build_engine_release.sh", ".github/workflows/release-engine.yml" }
  local loose = {}
  for _, path in ipairs(release) do
    for _, line in ipairs(unversioned(code(path))) do
      loose[#loose + 1] = path .. ": " .. line
    end
  end
  eq(table.concat(loose, "\n"), "", "the release build installs npm packages in one version each")

  local versions = {}
  for _, path in ipairs({ release[1], release[2], ".github/workflows/ci.yml" }) do
    for _, line in ipairs(code(path)) do
      local version = line:match("tree%-sitter%-cli@(%d+%.%d+%.%d+)")
        or line:match("^TREE_SITTER_CLI_VERSION=(%d+%.%d+%.%d+)$")
      if version then
        versions[version] = true
      end
    end
  end
  eq(vim.tbl_count(versions), 1, "script, release workflow and ci name the same tree-sitter-cli")
end
