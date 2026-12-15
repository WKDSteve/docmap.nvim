-- TESTS/sheets_suite_spec.lua -- which browser sheets TESTS/sheets_suite.lua reports as n/a for a missing parser.
-- Without the tsx parser on the runtimepath of a run, routes-page loses its Next.js roots and routes-view ended
-- with ERROR in step 7 (2026-12-15); now it is a reported n/a there, and every other sheet still runs.
-- @cache-inputs TESTS/sheets_suite.lua TESTS/sheets/

return function(H)
  local root = vim.fn.getcwd()
  -- Loading the suite sets the runtimepath the shape host gets; that belongs to the sheet runs, not to this spec.
  local before = vim.env.DOCMAP_SHAPE_HOST_RTP
  local suite = dofile(root .. "/TESTS/sheets_suite.lua")
  vim.env.DOCMAP_SHAPE_HOST_RTP = before
  local sheet = require("testing.sheet")

  local function load(name)
    return assert(sheet.load(root .. "/TESTS/sheets/" .. name .. ".sheet.lua"))
  end
  local function same(got, want, msg)
    H.eq(vim.inspect(got), vim.inspect(want), msg)
  end
  local function none()
    return false
  end
  local function all()
    return true
  end
  local function only_tsx_missing(lang)
    return lang ~= "tsx"
  end

  same(
    suite.missing_parsers(load("routes-view"), none),
    { "tsx", "typescript" },
    "routes-view without parsers: both are named"
  )
  same(
    suite.missing_parsers(load("routes-view"), only_tsx_missing),
    { "tsx" },
    "routes-view without tsx: only it is named"
  )
  same(suite.missing_parsers(load("routes-view"), all), {}, "routes-view with the parsers runs")
  same(
    suite.missing_parsers(load("lookup-hovers"), none),
    {},
    "a sheet over a page that needs no parser runs"
  )

  -- The slow sheets run in TESTS/sheets_slow_spec.lua alone (60 s a case); every other sheet in exactly one part.
  local files = sheet.files(root .. "/TESTS/sheets")
  local seen = {}
  for shard = 1, 4 do
    for _, path in ipairs(suite.pick(files, shard, 4)) do
      local name = vim.fs.basename(path)
      H.ok(not suite.SLOW[name], "a slow sheet is in part " .. shard .. ": " .. name)
      H.ok(not seen[name], "a sheet is in two parts: " .. name)
      seen[name] = true
    end
  end
  local slow = vim.tbl_map(vim.fs.basename, suite.pick(files, "slow"))
  same(
    slow,
    { "check-self-and-lib.sheet.lua" },
    "the slow file runs check-self-and-lib and nothing else"
  )
  for _, path in ipairs(files) do
    local name = vim.fs.basename(path)
    H.ok(seen[name] or suite.SLOW[name], "a sheet runs in no file: " .. name)
  end
end
