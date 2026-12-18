-- TESTS/trusted_types_spec.lua — the generated page runs under `require-trusted-types-for 'script'`.
--
-- docmap-desktop shows the map in a blob frame that inherits the CSP of its page, and a page that requires Trusted
-- Types must not assign a string to `innerHTML`, `outerHTML`, `insertAdjacentHTML` or `document.write` (nor use
-- `DOMParser`, `createContextualFragment`, `template.innerHTML`, which are sinks too). Two checks:
--
--   * the source of the page script has none of those assignments (the page builds its markup strings into nodes
--     with `markupNodes`, slice 01b_markup, and nowhere else);
--   * a real Chromium (Playwright) opens pages rendered from the fixtures, served with the CSP as a header, and
--     opens every tab, view, menu and popup it finds: a `securitypolicyviolation`, a console error or an uncaught
--     error is a failure (TESTS/browser/trusted_types_check.js). Without node, playwright or chromium that part
--     skips, as a browser sheet does.
-- @cache-inputs TESTS/browser/ TESTS/fixtures/keyword_page/ TESTS/fixtures/maps_page/ TESTS/fixtures/routes_page/ TESTS/fixtures/lookup_page/ lua/docmap/

---@param H table harness from TESTS/harness.lua
return function(H)
  local ok, eq = H.ok, H.eq
  local root = (vim.fn.getcwd():gsub("\\", "/"))
  local uv = vim.uv or vim.loop
  local started = uv.hrtime()
  -- testing.nvim gives a spec file 60 s (`timeouts.file_ms`); the browser sweep gets what is left of 40 s of it, so
  -- a loaded machine ends the sweep early (clean, `partial`) instead of the file running into a TIMEOUT that would
  -- hide a finding. The checker stops a page at its first violation, so a finding is reported early too.
  local FILE_SHARE_MS = 40000

  -- ── No string sink in the script ─────────────────────────────────────────
  local sinks = {
    "innerHTML",
    "outerHTML",
    "insertAdjacentHTML",
    "document.write",
    "DOMParser",
    "createContextualFragment",
  }
  local script = require("docmap.core.render.html.js")
  -- the comments of a slice may name the sinks (they explain why there are none): only code counts
  local code = script:gsub("//[^\n]*", "")
  for _, sink in ipairs(sinks) do
    ok(not code:find(sink, 1, true), "page script: no " .. sink)
  end
  eq(select(2, code:gsub("%.src%s*=", "")), 0, "page script: no assignment to a .src")

  -- ── The page carries its own policy (WSEC-04) ────────────────────────────
  -- Opened from disk the page has no header, so the policy is a `<meta>` directly after `<meta charset>` (one
  -- placed later does not apply to what precedes it), with `require-trusted-types-for 'script'` and none of the
  -- directives a `<meta>` ignores.
  do
    local fixture = root .. "/TESTS/fixtures/keyword_page"
    local opts = require("docmap.config").build(fixture, { source = "lua" })
    local ir, findings = require("docmap").scan_full(opts)
    local html = require("docmap").render.html(ir, findings, opts)
    local head = html:match("<head>(.-)</head>") or ""
    local csp = head:match('<meta http%-equiv="Content%-Security%-Policy" content="([^"]*)">')
    ok(csp ~= nil, "page: a Content-Security-Policy <meta> in the head")
    csp = csp or ""
    ok(
      head:match('^<meta charset="utf%-8"><meta http%-equiv="Content%-Security%-Policy"') ~= nil,
      "page: the policy <meta> is the first thing after <meta charset>"
    )
    ok(
      csp:find("require-trusted-types-for 'script'", 1, true) ~= nil,
      "page: policy requires trusted types"
    )
    for _, ignored in ipairs({ "frame-ancestors", "report-uri", "sandbox" }) do
      ok(
        not csp:find(ignored, 1, true),
        "page: " .. ignored .. " is ignored in a <meta>, so it is not there"
      )
    end
    eq(csp, require("docmap.core.render.html").CSP, "page: the policy is the one the module names")
  end

  -- ── The page under the policy ────────────────────────────────────────────
  if vim.fn.executable("node") == 0 then
    -- not applicable here, said out loud (the harness has no skip; CI-16)
    print("n/a  trusted types: no node on PATH")
    return
  end
  local docmap = require("docmap")
  local out = root .. "/TESTS/sheets/out"
  vim.fn.mkdir(out, "p")
  local pages = {
    { "tt-keyword", "keyword_page", "lua" },
    { "tt-maps", "maps_page", "lua/app" },
    { "tt-routes", "routes_page", "src" },
    { "tt-lookup", "lookup_page", "lua/look" },
  }
  local files = {}
  for _, p in ipairs(pages) do
    local fixture = root .. "/TESTS/fixtures/" .. p[2]
    local opts = require("docmap.config").build(fixture, { source = p[3] })
    local ir, findings = docmap.scan_full(opts)
    local path = out .. "/" .. p[1] .. ".html"
    local f = assert(io.open(path, "wb"))
    f:write(docmap.render.html(ir, findings, opts))
    f:close()
    files[#files + 1] = path
  end
  local checker = root .. "/TESTS/browser/trusted_types_check.js"

  -- The budget holds: with 1 ms the checker stops before the first page, clean and `partial`, at once.
  local quick = vim
    .system({ "node", checker, "--budget-ms=1", files[1] }, { text = true, timeout = 20000 })
    :wait()
  if quick.code == 77 then
    -- No node, playwright or chromium here: not applicable, said out loud (the harness has no skip).
    print("n/a  trusted types: " .. vim.trim(quick.stdout or ""))
    return
  end
  local okj, report = pcall(vim.json.decode, vim.trim(quick.stdout or ""))
  ok(
    quick.code == 0 and okj and report.partial == true and report.pages == 0,
    "trusted types: a spent budget ends the sweep clean and partial — "
      .. vim.trim(quick.stdout or "")
      .. vim.trim(quick.stderr or "")
  )

  -- A page that breaks while it draws never gets its tab bar: the checker reports the violation at once instead
  -- of waiting for the tab bar until its own limit (10 s).
  local broken = out .. "/tt-broken.html"
  local bf = assert(io.open(broken, "wb"))
  bf:write('<!doctype html><body><script>document.body.innerHTML = "<b>x</b>";</script></body>')
  bf:close()
  local t0 = uv.hrtime()
  local bad = vim
    .system({ "node", checker, "--budget-ms=20000", broken }, { text = true, timeout = 30000 })
    :wait()
  local bad_ms = (uv.hrtime() - t0) / 1e6
  local okb, bad_report = pcall(vim.json.decode, vim.trim(bad.stdout or ""))
  ok(
    bad.code == 1 and okb and bad_report.failures > 0,
    "trusted types: a page that breaks while it draws is a finding — "
      .. vim.trim(bad.stdout or "")
  )
  ok(
    bad_ms < 8000,
    ("trusted types: the finding ends the wait for the tab bar (took %d ms)"):format(bad_ms)
  )

  -- **A permanent negative case.** A rendered page (the whole tab bar and panels, not a stub) with one string
  -- assignment to an HTML sink added at the end of its body must fail the checker every run, with the browser's
  -- own words (`TrustedHTML`). Without it a checker that went quiet (a selector that stopped matching, a listener
  -- that was removed, a wrong exit code) would leave every other case here green while checking nothing.
  -- The sink name is built from two strings, so the source check above does not read this file's fixture as page code.
  do
    local src = assert(io.open(files[1], "rb")):read("*a")
    local at
    for i = #src - 6, 1, -1 do
      if src:sub(i, i + 6) == "</body>" then
        at = i
        break
      end
    end
    ok(at ~= nil, "trusted types: the rendered page has a body to inject into")
    if at then
      local inject = '<script>document.body["inner" + "HTML"] = "<b>x</b>";</script>'
      local negative = out .. "/tt-negative.html"
      local nf = assert(io.open(negative, "wb"))
      nf:write(src:sub(1, at - 1) .. inject .. src:sub(at))
      nf:close()
      local neg = vim
        .system({ "node", checker, "--budget-ms=20000", negative }, { text = true, timeout = 30000 })
        :wait()
      ok(
        neg.code == 1 and (neg.stdout or ""):find("TrustedHTML", 1, true) ~= nil,
        "trusted types: a rendered page with a string assigned to a sink fails the checker (exit 1, TrustedHTML) — "
          .. vim.trim(neg.stdout or "")
          .. " exit "
          .. tostring(neg.code)
      )
    end
  end

  local spent = (uv.hrtime() - started) / 1e6
  local budget = math.max(5000, math.floor(FILE_SHARE_MS - spent))
  local cmd = { "node", checker, "--budget-ms=" .. budget }
  vim.list_extend(cmd, files)
  -- the checker's own budget plus closing the browser; the file limit stays out of reach
  local result = vim.system(cmd, { text = true, timeout = budget + 10000 }):wait()
  ok(
    result.code == 0,
    "trusted types: the pages run clean under the policy — "
      .. vim.trim(result.stdout or "")
      .. vim.trim(result.stderr or "")
  )
  local okr, full = pcall(vim.json.decode, vim.trim(result.stdout or ""))
  if okr and type(full) == "table" and full.partial then
    print(
      ("note  trusted types: the sweep stopped at its budget (%s of %s pages)"):format(
        full.pages,
        full.of
      )
    )
  end
end
