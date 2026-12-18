-- Test code: a nil from a fixture read must crash and name itself.
---@diagnostic disable: need-check-nil
-- TESTS/scan_tag_continuation_spec.lua — a wrapped `@tag` line belongs to the tag, not to the summary.
--
-- sandbox.nvim's WSL use cases had no header sentence but a two-line `---@param`; the indented second line
-- was read as the module's prose, so it became the summary and hid `missing-summary`. With a header sentence
-- the continuation was glued onto it. An empty `---@description` still introduces the prose below it.

return function(H)
  local eq, ok = H.eq, H.ok
  local scan = require("docmap.core.scan")

  local root = H.tmpfile("_tag_continuation")
  ---@param rel string
  ---@param lines string[]
  ---@return string abs
  local function write(rel, lines)
    local abs = root .. "/" .. rel
    vim.fn.mkdir(vim.fn.fnamemodify(abs, ":h"), "p")
    local fd = assert(io.open(abs, "w"), "fixture must be writable")
    fd:write(table.concat(lines, "\n") .. "\n")
    fd:close()
    return abs
  end

  ---@param head string[] Lines above the tags.
  ---@return string[]
  local function use_case(head)
    return vim.list_extend(head, {
      "---@param engine table",
      "---@param on_done? fun(...) Passed straight through: when given, the adapter",
      "---       runs asynchronously and delivers the same values to this callback.",
      "---@return boolean ok",
      "return function(engine, on_done) return engine, on_done end",
    })
  end

  local headed = write(
    "lua/tc/headed.lua",
    use_case({ "---@module 'tc.headed'", "---Use case: Start a WSL distro", "" })
  )
  local bare = write("lua/tc/bare.lua", use_case({ "---@module 'tc.bare'", "" }))

  eq(
    scan.parse_header(headed).summary,
    "Use case: Start a WSL distro",
    "a header sentence stays the whole summary"
  )
  eq(
    scan.parse_header(bare).summary,
    "",
    "a wrapped @param line is not the summary of a header-less file"
  )

  local brief = write("lua/tc/brief.lua", {
    "---@module 'tc.brief'",
    "---@brief Shuts down the WSL2 VM and all running distros,",
    "--- distinct from stopping a single named distro.",
    "",
    "local M = {}",
    "return M",
  })
  local parsed = scan.parse_header(brief)
  eq(
    parsed.summary,
    "Shuts down the WSL2 VM and all running distros, distinct from stopping a single named distro.",
    "a wrapped @brief is read whole, not from its second line"
  )
  eq(parsed.tags.param, nil, "no stray tag value from the brief fixture")

  local both = write("lua/tc/both.lua", {
    "---@module 'tc.both'",
    "---@brief A statusline component: the current case. Second brief sentence.",
    "--- count, and an SLA badge.",
    "---@description",
    "--- The prose under the description tag.",
    "",
    "local M = {}",
    "return M",
  })
  local both_parsed = scan.parse_header(both)
  eq(
    both_parsed.summary,
    "A statusline component: the current case.",
    "a @brief is the summary, not the prose"
  )
  ok(
    both_parsed.body:find("Second brief sentence.", 1, true),
    "the rest of the brief is in the body"
  )
  ok(
    both_parsed.body:find("The prose under the description tag.", 1, true),
    "the prose is in the body"
  )

  local described = write("lua/tc/described.lua", {
    "---@module 'tc.described'",
    "---@description",
    "--- The prose under an empty description tag. More.",
    "",
    "local M = {}",
    "return M",
  })
  eq(
    scan.parse_header(described).summary,
    "The prose under an empty description tag.",
    "an empty @description still introduces prose"
  )

  local opts = require("docmap.config").build(
    root,
    { out_dir = "docs/map" },
    { warn = function() end }
  )
  local _, findings = require("docmap").scan_full(opts)
  local files = {}
  for _, finding in ipairs(findings) do
    if finding.code == "missing-summary" or finding.check == "missing-summary" then
      files[#files + 1] = tostring((finding.data or finding).file or finding.node)
    end
  end
  table.sort(files)
  eq(#files, 1, "exactly one missing-summary (" .. table.concat(files, ",") .. ")")
  eq(
    files[1] ~= nil and files[1]:find("bare", 1, true) ~= nil,
    true,
    "the finding is for the header-less file"
  )
end
