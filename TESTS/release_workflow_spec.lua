-- TESTS/release_workflow_spec.lua — the release workflow replaces `standalone-latest` only from a run that ran to the end.
--
-- `publish` waits for the macOS job without requiring it, which once read `always() && ...`: a run cancelled while the
-- macOS job was still building (up to 40 minutes) still replaced the release, and without a concurrency group an older
-- run could delete and recreate `standalone-latest` after a newer one, leaving an older engine in it.

return function(H)
  local ok = H.ok
  local here = vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
  local f = assert(io.open(vim.fs.dirname(here) .. "/.github/workflows/release-engine.yml", "rb"))
  local text = f:read("*a")
  f:close()

  local publish = text:match("\n  publish:\n(.-)\n  [%w_-]+:\n")
    or text:match("\n  publish:\n(.*)$")
  ok(publish ~= nil, "the workflow has its publish job")
  local cond = publish and publish:match("\n    if: ([^\n]+)") or ""
  ok(cond:find("!cancelled()", 1, true) ~= nil, "publish runs only in a run that was not cancelled")
  ok(
    cond:find("always()", 1, true) == nil,
    "publish does not run with always() (that includes a cancelled run)"
  )
  ok(
    cond:find("needs.linux.result == 'success'", 1, true) ~= nil,
    "publish requires the linux build"
  )
  ok(
    cond:find("needs.windows.result == 'success'", 1, true) ~= nil,
    "publish requires the windows build"
  )
  -- macOS is a gate since 11 green runs in a row (2026-11-29): a red macOS job holds the release back, so that the
  -- release never loses its macOS asset unseen (docmap-desktop's engine-sidecar needs it for aarch64-apple-darwin).
  ok(
    cond:find("needs.macos.result == 'success'", 1, true) ~= nil,
    "publish requires the macos build"
  )

  -- SHA256SUMS: computed from the downloaded artifacts in `release-out`, before the release is created from that
  -- directory, so the file goes out with the assets it describes. Never from what is already on the release.
  publish = publish or ""
  local download = publish:find("actions/download-artifact@", 1, true)
  local sums = publish:find("sha256sum -- *", 1, true)
  local create = publish:find("gh release create standalone-latest release-out/SHA256SUMS", 1, true)
  ok(sums ~= nil, "publish computes the sums with sha256sum over every downloaded asset")
  ok(
    download ~= nil and sums ~= nil and create ~= nil and download < sums and sums < create,
    "the sums are computed after the artifacts are downloaded and before the release is created"
  )
  -- The order of appkit's release-kit: the release starts with the sums, then the files follow; the sums are taken
  -- out of the directory first, so the glob of the upload does not send them a second time (an error for gh).
  local removed = publish:find("rm release-out/SHA256SUMS", 1, true)
  local upload = publish:find("gh release upload standalone-latest release-out/*", 1, true)
  ok(
    create ~= nil and removed ~= nil and upload ~= nil and create < removed and removed < upload,
    "the release is created with SHA256SUMS first, then the other files are uploaded"
  )
  ok(
    publish:find("sha256sum -c SHA256SUMS", 1, true) ~= nil,
    "publish checks the written SHA256SUMS against the files before uploading"
  )
  ok(
    publish:find("gh release download", 1, true) == nil,
    "the sums never come from the existing release"
  )

  -- main publishes: a newer push must not stop a run that waits for its last system; a check branch may
  local group = text:match("[\r\n]concurrency:%s+group: ([^\r\n]+)%s+cancel%-in%-progress: ")
  ok(
    group ~= nil and group:find("github.ref", 1, true) ~= nil,
    "the workflow has a concurrency group for each ref"
  )
  ok(
    text:find("cancel-in-progress: ${{ github.ref != 'refs/heads/main' }}", 1, true) ~= nil,
    "a run on main is left to finish, an older one on another branch is cancelled"
  )
end
