-- TESTS/legacy_scan_spec.lua — the modern-web-guidance `legacy-scan` really reads the generated page.
--
-- The scan once reported "0 findings" for the page while having read 0 files, which looks exactly like a clean page.
-- Two facts keep the number honest:
--
--   * the detector finds a known pattern (a positive control: an Enter handler without `isComposing` and a hand-rolled
--     grouping loop), so "0 findings" can mean something;
--   * the generated page, scanned the way that works, is read (`scannedFileCount` > 0). The way that works: hand the
--     scanner a DIRECTORY. It applies the `.gitignore` of the project to a file named on its own, and the pages of
--     `TESTS/sheets/out/` are ignored, so `legacy-scan TESTS/sheets/out/x.html` read nothing; a directory outside
--     the ignore rules reads them.
--   * it is handed over in parts, the page's scripts and styles as files of their own: the scanner skips a file of more
--     than 1,000,000 bytes without a word, and the page of even this small fixture passed that on 2026-12-23. Every
--     part has to be read.
--
-- The version is pinned (`VERSION`): a newer scanner may find more, and that is a change to adopt on purpose. The number
-- of findings in the page is printed, not asserted: measure first, gate later (CLAUDE.md, "Web platform").
-- Without npx, or when the package cannot be fetched (offline), the spec says `n/a` (CI-16) and ends.
-- @cache-inputs TESTS/fixtures/keyword_page/ lua/docmap/

---@param H table harness from TESTS/harness.lua
return function(H)
  local ok = H.ok
  local root = (vim.fn.getcwd():gsub("\\", "/"))
  local VERSION = "1.0.5"

  local npx = vim.fn.exepath("npx")
  if npx == "" then
    print("n/a  legacy-scan: no npx on PATH")
    return
  end

  ---Run `legacy-scan <dir> --json`.
  ---@param dir string
  ---@return table? report nil when the scanner could not run here
  local function scan(dir)
    local cmd = { npx, "-y", "modern-web-guidance@" .. VERSION, "legacy-scan", dir, "--json" }
    if vim.fn.has("win32") == 1 then
      -- npx is a .cmd file there, which a process cannot start on its own
      cmd = vim.list_extend({ "cmd", "/c" }, cmd)
    end
    local started, res = pcall(function()
      return vim
        .system(cmd, { text = true, timeout = 40000, env = { DISABLE_TELEMETRY = "1" } })
        :wait()
    end)
    if not started then
      return nil
    end
    local okj, report = pcall(vim.json.decode, res.stdout or "")
    if res.code ~= 0 or not okj or type(report) ~= "table" then
      return nil
    end
    return report
  end

  local base = (vim.fn.tempname():gsub("\\", "/"))

  -- ── Positive control ────────────────────────────────────────────────────
  local pos = base .. "/pos"
  vim.fn.mkdir(pos, "p")
  local f = assert(io.open(pos .. "/a.js", "wb"))
  f:write([[
const groups = {};
for (const item of items) {
  const key = item.kind;
  if (!groups[key]) groups[key] = [];
  groups[key].push(item);
}
input.addEventListener("keydown", (e) => { if (e.key === "Enter") submit(); });
]])
  f:close()
  local report = scan(pos)
  if not report then
    print("n/a  legacy-scan: modern-web-guidance@" .. VERSION .. " could not run (offline?)")
    return
  end
  ok((report.scannedFileCount or 0) > 0, "legacy-scan reads a file of the positive control")
  ok(
    (report.totalFindings or 0) > 0,
    "legacy-scan finds the known legacy patterns in the positive control"
  )

  -- ── The generated page ─────────────────────────────────────────────────
  local docmap = require("docmap")
  local fixture = root .. "/TESTS/fixtures/keyword_page"
  local opts = require("docmap.config").build(fixture, { source = "lua" })
  local ir, findings = docmap.scan_full(opts)
  local page = base .. "/page"
  vim.fn.mkdir(page, "p")
  local parts = 0
  local function write_part(ext, text)
    parts = parts + 1
    local pf = assert(io.open(("%s/part%d.%s"):format(page, parts, ext), "wb"))
    pf:write(text)
    pf:close()
  end
  local html = docmap.render.html(ir, findings, opts)
  html = html:gsub("<style>(.-)</style>", function(css)
    write_part("css", css)
    return ""
  end)
  -- A file with lines of more than 1,200 characters counts as minified and is skipped too: the data of the map is no
  -- code and goes, and the markup, which the page writes without line breaks, gets one between two tags.
  html =
    html:gsub('(<script type="application/json"[^>]*>).-(</script>)', "%1%2"):gsub("><", ">\n<")
  html = html:gsub("<script>(.-)</script>", function(js)
    write_part("js", js)
    return ""
  end)
  write_part("html", html)
  ok(parts >= 3, "the page has its style and its scripts inline")
  local page_report = scan(page)
  if not page_report then
    print("n/a  legacy-scan: the page scan could not run (offline?)")
    return
  end
  H.eq(
    page_report.scannedFileCount,
    parts,
    "legacy-scan reads every part of the generated page (a '0 findings' of 0 files is no evidence)"
  )
  print(
    ("legacy-scan of the generated page: %d finding(s) in %d file(s)"):format(
      page_report.totalFindings or 0,
      page_report.scannedFileCount or 0
    )
  )
end
