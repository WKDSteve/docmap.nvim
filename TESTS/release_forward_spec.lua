-- TESTS/release_forward_spec.lua — the rolling release of the engine only moves forward, and it does move.
--
-- scripts/release_forward.sh runs against a stand-in for `gh`; the lines of release-engine.yml that use it and that
-- let a run on main finish are read.

return function(H)
  local eq, ok = H.eq, H.ok
  local root = (vim.fn.getcwd():gsub("\\", "/"))
  local fd = assert(io.open(root .. "/.github/workflows/release-engine.yml", "rb"))
  local workflow = fd:read("*a"):gsub("\r\n", "\n")
  fd:close()

  ok(
    workflow:find("\n  cancel-in-progress: ${{ github.ref != 'refs/heads/main' }}\n", 1, true),
    "a push to main does not cancel the run that is about to publish"
  )
  local publish = workflow:sub((workflow:find("\n  publish:\n", 1, true)))
  local at = assert(publish:find("scripts/release_forward.sh", 1, true), "publish asks the script")
  ok(at < publish:find("gh release delete", 1, true), "before it touches the release")
  local _, guarded = publish:gsub("if: steps%.forward%.outputs%.publish == 'true'", "")
  local _, named = publish:sub(at):gsub("\n      %- ", "")
  eq(guarded, named, "every step behind the question depends on its answer")

  if vim.fn.has("win32") == 1 or vim.fn.executable("bash") ~= 1 then
    print("n/a  release_forward: the script runs on the hosted Linux runner only")
    return
  end

  local dir = H.tmpfile("_release_forward")
  vim.fn.mkdir(dir, "p")
  -- answers from files named after the question: <name>.out is printed, <name>.err fails with that text
  vim.fn.writefile({
    "#!/bin/sh",
    'case "$1 $2" in',
    '  "release view") f=release ;;',
    "  *...main) f=main ;;",
    "  *) f=commit ;;",
    "esac",
    'if [ -f "$GH_DIR/$f.out" ]; then cat "$GH_DIR/$f.out"; exit 0; fi',
    'cat "$GH_DIR/$f.err" >&2; exit 1',
  }, dir .. "/gh")
  vim.uv.fs_chmod(dir .. "/gh", 493)
  local old, new = ("a"):rep(40), ("b"):rep(40)
  local text = "Built from "
    .. old
    .. " by this repository's own release-engine.yml. SHA256SUMS ..."
  local case = 0

  ---@param answers table<string, string>
  ---@return string stdout, integer code, string stderr
  local function run(answers)
    case = case + 1
    local answers_dir = dir .. "/" .. case
    vim.fn.mkdir(answers_dir, "p")
    for name, answer in pairs(answers) do
      vim.fn.writefile({ answer }, answers_dir .. "/" .. name)
    end
    local done = vim
      .system({ "bash", root .. "/scripts/release_forward.sh", "o/r", new }, {
        text = true,
        env = {
          PATH = dir .. ":" .. vim.env.PATH,
          GH_DIR = answers_dir,
          RELEASE_FORWARD_WAIT = "0",
        },
      })
      :wait()
    return vim.trim(done.stdout), done.code, done.stderr
  end

  local gone = "gh: Not Found (HTTP 404)"
  for _, c in ipairs({
    { "a newer commit", "true", { ["release.out"] = text, ["commit.out"] = "ahead" } },
    { "the same commit again", "true", { ["release.out"] = text, ["commit.out"] = "identical" } },
    { "an older commit", "false", { ["release.out"] = text, ["commit.out"] = "behind" } },
    { "no release yet", "true", { ["release.err"] = "release not found" } },
    { "a release without a commit", "true", { ["release.out"] = "Some text" } },
    { "a commit that is gone", "true", { ["release.out"] = text, ["commit.err"] = gone } },
    {
      "a commit beside the released one",
      "false",
      { ["release.out"] = text, ["commit.out"] = "diverged", ["main.out"] = "ahead" },
    },
    {
      "main was rewritten",
      "true",
      { ["release.out"] = text, ["commit.out"] = "diverged", ["main.out"] = "diverged" },
    },
  }) do
    local out, code, err = run(c[3])
    eq(out, "publish=" .. c[2], "release_forward: " .. c[1])
    eq(code, 0, "release_forward: " .. c[1] .. " keeps the job green")
    eq(
      err:find("SKIPPED", 1, true) ~= nil,
      c[2] == "false",
      "release_forward: " .. c[1] .. " says so"
    )
  end

  local down = "error connecting to api.github.com"
  for _, answers in ipairs({
    { ["release.err"] = down },
    { ["release.out"] = text, ["commit.err"] = down },
    { ["release.out"] = text, ["commit.out"] = "diverged", ["main.err"] = down },
  }) do
    local out, code = run(answers)
    eq(out, "", "release_forward: no answer from GitHub decides nothing")
    eq(code, 1, "release_forward: and is an error")
  end
  vim.fn.delete(dir, "rf")
end
