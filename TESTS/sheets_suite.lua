-- TESTS/sheets_suite.lua — the live checks of TESTS/sheets/*.sheet.lua (testing.sheet), split over the spec files
-- TESTS/sheets_spec.lua and TESTS/sheets_{2,3,4,5}_spec.lua.
-- Busted style on purpose: each sheet is its own case named `sheet:<id>`, the name `testing sheets report` finds the
-- result by, whichever file ran it.
-- A browser sheet over a served page starts a host process, a chromium and a page load (served-runtime-detail came
-- within half a second of 10 s on an idle machine; under load single sheets took over 30 s). All 37 sheets in one file
-- took 427 s under load (2026-12-15), far over any file limit, so each spec file runs every fifth sheet (by the sorted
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
-- Next.js tree with an `app` and a `pages` directory, lookup-page one function whose snippet holds every kind of the
-- lookup layer, types-page classes that use and extend each other
-- (`classes`: LuaLS finds them in a real run, here they are given, in the shape core/luals.lua stores), patterns-page
-- files with the design patterns lib.nvim's detector finds (its .docmap.json asks for the scan).
-- `parsers` names the grammars a page needs to be what its sheets expect. routes-page without tsx and typescript is
-- still rendered and still has its routes (they come from the paths), but no import of `next` is read, so its roots
-- are not Next.js (seen on a machine whose editor had the parsers in a directory this run does not put on the
-- runtimepath, 2026-12-15). A sheet that opens such a page is then a reported n/a, not an error of the page.
local PAGES = {
  { name = "keyword-page", fixture = "keyword_page", source = "lua" },
  { name = "maps-page", fixture = "maps_page", source = "lua/app" },
  {
    name = "routes-page",
    fixture = "routes_page",
    source = "src",
    parsers = { "tsx", "typescript" },
  },
  { name = "types-page", fixture = "types_page", source = "lua/shapes", classes = true },
  { name = "lookup-page", fixture = "lookup_page", source = "lua/look" },
  { name = "patterns-page", fixture = "patterns_page", source = "lua/pat" },
  {
    name = "tauri-page",
    fixture = "tauri_page",
    source = { "src", "src-tauri/src" },
    parsers = { "javascript", "rust" },
  },
}

---Three layers of classes on one node: a field that uses a class, and classes that extend one.
---@param ir table the scanned map, changed in place
local function add_classes(ir)
  local id = "lua/shapes"
  local extends = { Circle = "Shape", Square = "Shape" }
  local uses = {
    { "Shape", "origin", "Point" },
    { "Shape", "style", "Style" },
    { "Circle", "center", "Point" },
  }
  for _, node in pairs(ir.nodes) do
    if node.id == id then
      node.types_detail = {}
      for _, name in ipairs({ "Circle", "Point", "Shape", "Square", "Style" }) do
        table.insert(node.types_detail, {
          name = "shapes." .. name,
          kind = "class",
          desc = "",
          file = "lua/shapes/init.lua",
          fields = {},
          extends = { extends[name] and "shapes." .. extends[name] },
        })
      end
    end
  end
  ir.edges = ir.edges or {}
  for _, u in ipairs(uses) do
    local e = { kind = "type", from = id, to = id, via = u[2] }
    e.from_class, e.to_class = "shapes." .. u[1], "shapes." .. u[3]
    table.insert(ir.edges, e)
  end
  for _, child in ipairs({ "Circle", "Square" }) do
    local e = { kind = "extends", from = id, to = id }
    e.from_class, e.to_class = "shapes." .. child, "shapes.Shape"
    table.insert(ir.edges, e)
  end
end

---Whether a tree-sitter grammar loads in this editor. `language.add` returns nil and a message for a missing
---parser in Neovim 0.10 and later, and raised an error before.
---@param lang string
---@return boolean
local function parser_loads(lang)
  local ok, loaded = pcall(vim.treesitter.language.add, lang)
  return ok and loaded == true
end

---The grammars a sheet needs and this editor lacks: those of every page its `open` steps name.
---@param s table a loaded sheet
---@param loads? fun(lang: string): boolean whether a grammar loads (default: it does in this editor)
---@return string[] missing in the order of PAGES, empty when the sheet can run
local function missing_parsers(s, loads)
  loads = loads or parser_loads
  local opened = {}
  for _, step in ipairs(s.steps or {}) do
    if type(step.open) == "string" then
      opened[vim.fs.basename(step.open)] = true
    end
  end
  local missing = {}
  for _, page in ipairs(PAGES) do
    if opened[page.name .. ".html"] then
      for _, lang in ipairs(page.parsers or {}) do
        if not loads(lang) and not vim.tbl_contains(missing, lang) then
          missing[#missing + 1] = lang
        end
      end
    end
  end
  return missing
end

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
    if page.classes then
      add_classes(ir)
    end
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

---The sheet files one spec file runs: every fifth (by the sorted file name).
---@param files string[] every sheet file, sorted
---@param shard integer which part (1-based)
---@param of integer into how many parts the sheets are split
---@return string[]
local function pick(files, shard, of)
  local out = {}
  for n, path in ipairs(files) do
    if (n - 1) % of + 1 == shard then
      out[#out + 1] = path
    end
  end
  return out
end

---@param shard integer which part of the sheets this file runs (1-based)
---@param of integer into how many parts the sheets are split
local function run(shard, of)
  local files = sheet.files(root .. "/TESTS/sheets")
  local mine = pick(files, shard, of)
  describe("test sheets", function()
    -- The file limit (330 s) holds 10 sheets of 30 s; a sheet more than that per file needs a sixth part.
    it("each sheet file holds at most 10 sheets", function()
      assert.is_true(#mine <= 10, ("%d sheets in this file: more than 10"):format(#mine))
    end)
    for _, path in ipairs(mine) do
      local s, err = sheet.load(path)
      it(s and sheet.spec_name(s) or path, function()
        -- the luassert chain, not a plain assert(): a plain one counts only from the spec file itself
        assert.is_truthy(s, err)
        if s.engine == "browser" then
          local missing = missing_parsers(s)
          if #missing > 0 then
            print(
              ("n/a  %s needs the %s parser(s), which do not load in this editor"):format(
                s.id,
                table.concat(missing, ", ")
              )
            )
            return
          end
          render_pages()
        end
        local ran, why = pcall(sheet.check, s, { root = root })
        if not ran then
          error(why, 0)
        end
      end)
    end
  end)
end

-- Called as a function by each spec file; `missing_parsers` and `pick` are there for
-- TESTS/sheets_suite_spec.lua.
return setmetatable({ missing_parsers = missing_parsers, pick = pick }, {
  __call = function(_, shard, of)
    return run(shard, of)
  end,
})
