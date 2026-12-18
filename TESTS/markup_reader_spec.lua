-- TESTS/markup_reader_spec.lua — the markup reader of the page (`markupNodes`, slice 01b_markup) against the HTML parser.
--
-- The page never hands a string to `innerHTML` (Trusted Types): its fixed markup fragments go through a reader of
-- its own, which is an attack surface, because any difference from the browser's parser is a text read other than
-- the page meant it. TESTS/browser/markup_check.js tries the reader on the special cases of the task, on a seeded
-- fuzzer (TESTS/browser/markup_corpus.js) and, in a browser, on the fragments the page builds itself:
--
--   * safety, in node: nothing the reader builds is a `script`, `style`, `iframe`, ..., an `on...` or `srcdoc`
--     attribute or a `javascript:` URL, whatever the input (2100 texts); the reader never throws;
--   * structure, in node: the trees for the end tags the HTML parser implies (`<p>a<p>b`, `<li>` in a nested list,
--     `<table><tr>`), for two attributes of one name and for a name the DOM refuses;
--   * difference, in a real Chromium (playwright; n/a without it): the same texts parsed natively give the same
--     tree, and the page's own fragments (every tab of the four fixtures opened) do so without exception.
--
-- Each half has a negative case: the reader with one protection taken out must fail it, or the half checks nothing.
-- @timeout case=30000 file=150000
-- @cache-inputs TESTS/browser/ TESTS/fixtures/keyword_page/ TESTS/fixtures/maps_page/ TESTS/fixtures/routes_page/ TESTS/fixtures/lookup_page/ lua/docmap/

---@param H table harness from TESTS/harness.lua
return function(H)
  local ok, eq = H.ok, H.eq
  if vim.fn.executable("node") == 0 then
    print("n/a  markup reader: no node on PATH")
    return
  end
  local root = (vim.fn.getcwd():gsub("\\", "/"))
  local out = root .. "/TESTS/sheets/out"
  vim.fn.mkdir(out, "p")
  local checker = root .. "/TESTS/browser/markup_check.js"

  local slice = require("docmap.core.render.html.js.01b_markup")
  ok(
    slice:find("function markupNodes(html, host){", 1, true) ~= nil,
    "reader: markupNodes is where this spec cuts it out"
  )

  ---Write a reader file: the slice (or a changed copy of it) as the body of a function of `document`.
  ---@param name string
  ---@param text string
  ---@return string path
  local function reader_file(name, text)
    local path = out .. "/" .. name
    local f = assert(io.open(path, "wb"))
    f:write(text .. "\nreturn { markupNodes: markupNodes };\n")
    f:close()
    return path
  end

  ---@param args string[]
  ---@param timeout? integer
  ---@return table result `{ code, stdout, stderr }`
  local function run(args, timeout)
    local cmd = { "node", checker }
    vim.list_extend(cmd, args)
    return vim.system(cmd, { text = true, timeout = timeout or 60000 }):wait()
  end

  ---The slice with one piece of it replaced; the piece must be there, or the negative case would test the original.
  ---@param old string
  ---@param new string
  ---@return string
  local function without(old, new)
    local at = slice:find(old, 1, true)
    ok(at ~= nil, "negative case: the reader still has `" .. old:sub(1, 40) .. "`")
    return at and (slice:sub(1, at - 1) .. new .. slice:sub(at + #old)) or slice
  end

  local reader = reader_file("markup-reader.js", slice)

  -- ── safety
  local safe = run({ "--reader=" .. reader })
  local okj, report = pcall(vim.json.decode, vim.trim(safe.stdout or ""))
  ok(
    okj and safe.code == 0,
    "reader safety: " .. vim.trim(safe.stdout or "") .. vim.trim(safe.stderr or "")
  )
  if okj then
    ok(
      report.cases >= 2000,
      "reader safety: the corpus is not empty (" .. tostring(report.cases) .. " texts)"
    )
    eq(#report.unsafe, 0, "reader safety: nothing unsafe is built")
    eq(report.throwing, 0, "reader safety: the reader throws on no text")
  end

  -- ── structure
  local structure = run({ "--reader=" .. reader, "--structure" })
  ok(
    structure.code == 0,
    "reader structure: " .. vim.trim(structure.stdout or "") .. vim.trim(structure.stderr or "")
  )

  -- ── the negative cases: a reader with one protection removed fails the half that guards it
  local function fails(name, text, flag, what)
    local args = { "--reader=" .. reader_file(name, text) }
    if flag then
      args[#args + 1] = flag
    end
    local res = run(args)
    ok(
      res.code == 1,
      what .. " (exit " .. tostring(res.code) .. ") " .. vim.trim(res.stdout or ""):sub(1, 200)
    )
  end
  fails(
    "markup-no-script.js",
    without("script: 1, ", ""),
    nil,
    "negative: a reader that builds `script` fails the safety check"
  )
  fails(
    "markup-no-on.js",
    without('n.slice(0, 2) === "on" || ', ""),
    nil,
    "negative: a reader that keeps `on...` attributes fails the safety check"
  )
  fails(
    "markup-stale-parent.js",
    without("var parent = top();\n      if(MK_UNSAFE", "if(MK_UNSAFE"):gsub(
      "var svg = top%(%)%.svg;",
      "var parent = top(); var svg = parent.svg;"
    ),
    "--structure",
    "negative: a new element put into the element an implied end tag closed fails the structure check"
  )
  fails(
    "markup-dup-attr.js",
    without("if(seenAttr[attrKey]) continue;", ""),
    "--structure",
    "negative: a reader where the last of two attributes wins fails the structure check"
  )
  fails(
    "markup-no-catch.js",
    without("catch(e) { return; }", "catch(e) { throw e; }"),
    "--structure",
    "negative: a reader that throws on a name the DOM refuses fails the structure check"
  )

  -- ── the browser half
  local docmap = require("docmap")
  local pages_arg = {}
  for _, p in ipairs({
    { "mk-keyword", "keyword_page", "lua" },
    { "mk-maps", "maps_page", "lua/app" },
    { "mk-routes", "routes_page", "src" },
    { "mk-lookup", "lookup_page", "lua/look" },
  }) do
    local opts =
      require("docmap.config").build(root .. "/TESTS/fixtures/" .. p[2], { source = p[3] })
    local ir, findings = docmap.scan_full(opts)
    local html = docmap.render.html(ir, findings, opts)
    -- the page records what it hands to `markupNodes` (host namespace and name with it)
    local needle = "function markupNodes(html, host){"
    local _, at = html:find(needle, 1, true)
    ok(at ~= nil, "reader: the rendered page has markupNodes")
    if at then
      html = html:sub(1, at)
        .. ' (window.__mk = window.__mk || []).push([String(html), host ? host.namespaceURI : "", host ? host.localName : ""]);'
        .. html:sub(at + 1)
      local path = out .. "/" .. p[1] .. ".html"
      local f = assert(io.open(path, "wb"))
      f:write(html)
      f:close()
      pages_arg[#pages_arg + 1] = path
    end
  end
  local browser =
    run({ "--reader=" .. reader, "--browser", "--pages=" .. table.concat(pages_arg, ",") }, 120000)
  if browser.code == 77 then
    -- no playwright or chromium here: not applicable, said out loud (the harness has no skip; CI-16)
    print(
      "n/a  markup reader against the HTML parser: " .. vim.trim(browser.stdout or ""):sub(1, 200)
    )
    return
  end
  local okb, full = pcall(vim.json.decode, vim.trim(browser.stdout or ""))
  ok(
    browser.code == 0 and okb,
    "reader difference: "
      .. vim.trim(browser.stdout or ""):sub(1, 1500)
      .. vim.trim(browser.stderr or "")
  )
  if okb then
    ok(
      full.pageCases > 20,
      "reader difference: the pages gave fragments (" .. tostring(full.pageCases) .. ")"
    )
    eq(
      #full.strict,
      0,
      "reader difference: no fragment of the page reads differently than natively"
    )
    print(
      ("note  markup reader: %d texts, %d page fragments, %d where the reader reads other than the HTML parser (for the review, TESTS/browser/markup_check.js)"):format(
        full.cases,
        full.pageCases,
        full.deviations
      )
    )
  end
end
