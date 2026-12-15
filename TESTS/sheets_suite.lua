-- TESTS/sheets_suite.lua — the live checks of TESTS/sheets/*.sheet.lua (testing.sheet), split over the spec files
-- TESTS/sheets_spec.lua and TESTS/sheets_{2,3,4}_spec.lua. Busted style on purpose: each sheet is its own case named
-- `sheet:<id>`, the name `testing sheets report` finds the result by, whichever file ran it.
-- A browser sheet over a served page starts a host process, a chromium and a page load (served-runtime-detail came
-- within half a second of 10 s on an idle machine; under load single sheets took over 30 s). All 37 sheets in one file
-- took 427 s under load (2026-12-15), far over any file limit, so each spec file runs every fourth sheet (by the sorted
-- file name) and has a limit of its own: 330 s, more than its at most 10 sheets times the 30 s of a case, so under
-- load a sheet that runs out of time is a verdict of that sheet, never the file's limit cutting off the ones after it
-- (with 180 s one file still ran out in a quick ci commit queued behind others). The project's defaults hold for every
-- other spec.
---@diagnostic disable: undefined-global
-- luacheck: read globals describe it assert

local sheet = require("testing.sheet")
local this = vim.fs.normalize(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
local root = vim.fs.dirname(vim.fs.dirname(this))

-- The pages the browser sheets open are rendered here, each from a fixture tree (a sheet is data and starts no
-- program): TESTS/sheets/out/<name>.html, next to the screenshots (git-ignored). keyword-page carries tags,
-- maps-page a small layered tree with markers and uneven documentation (and its own .docmap.json), routes-page a
-- Next.js tree with an `app` and a `pages` directory (its routes need the tsx and typescript parsers; without
-- them the page is rendered all the same, with no route in it), lookup-page one function whose snippet holds
-- every kind of the lookup layer.
local PAGES = {
  { name = "keyword-page", fixture = "keyword_page", source = "lua" },
  { name = "maps-page", fixture = "maps_page", source = "lua/app" },
  { name = "routes-page", fixture = "routes_page", source = "src" },
  { name = "lookup-page", fixture = "lookup_page", source = "lua/look" },
}

-- Once per run: the fixtures do not change between two sheets, and scanning them again for each one is time
-- taken from the limit of this file.
local rendered = false
local function render_pages()
  if rendered then
    return
  end
  rendered = true
  local docmap = require("docmap")
  vim.fn.mkdir(root .. "/TESTS/sheets/out", "p")
  for _, page in ipairs(PAGES) do
    local fixture = root .. "/TESTS/fixtures/" .. page.fixture
    local opts = require("docmap.config").build(fixture, { source = page.source })
    local ir, findings = docmap.scan_full(opts)
    local html = docmap.render.html(ir, findings, opts)
    local f = assert(io.open(root .. "/TESTS/sheets/out/" .. page.name .. ".html", "wb"))
    f:write(html)
    f:close()
  end
end

-- The shape-diff sheets need what a file page does not have: a host that answers `/api/commits` and
-- `/api/shape/...`. Each of them names the app `shape-host` of .testing.lua (TESTS/shape_host.lua, the real
-- `:DocMap serve` with git stood in for), which testing.sheet starts for that sheet on a free port and stops after
-- it. The host is a process of its own: a server inside this editor does not answer while the editor waits for the
-- browser. It gets this editor's runtimepath, so it finds docmap and its dependencies where this run found them.
vim.env.DOCMAP_SHAPE_HOST_RTP = vim.o.runtimepath

---@param shard integer which part of the sheets this file runs (1-based)
---@param of integer into how many parts the sheets are split
return function(shard, of)
  local files = sheet.files(root .. "/TESTS/sheets")
  describe("test sheets", function()
    -- The file limit (330 s) holds 10 sheets of 30 s; a sheet more than that per file needs a fifth file.
    it("each sheet file holds at most 10 sheets", function()
      assert.is_true(
        #files <= 10 * of,
        ("%d sheets over %d files: more than 10 in one"):format(#files, of)
      )
    end)
    for i, path in ipairs(files) do
      if (i - 1) % of + 1 == shard then
        local s, err = sheet.load(path)
        it(s and sheet.spec_name(s) or path, function()
          -- the luassert chain, not a plain assert(): a plain one counts only from the spec file itself
          assert.is_truthy(s, err)
          if s.engine == "browser" then
            render_pages()
          end
          local ran, why = pcall(sheet.check, s, { root = root })
          if not ran then
            error(why, 0)
          end
        end)
      end
    end
  end)
end
