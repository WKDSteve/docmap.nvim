-- TESTS/hierarchy_patterns_spec.lua — the pattern layer of the Modules view (`tint=patterns`)
--
-- The fifth value of the Tint switch colours the boxes by the design patterns `lib.nvim.patterns.detect` found
-- (`node.patterns`, schema 7): one colour per pattern; FILL = built by hand in the file, FRAME = uses the lib.nvim
-- module; findings below 0.6 are striped/dotted and marked `?`, never hidden.
--
-- Three halves:
--   * the wiring (the option, the link, the legend, the export) is pinned as text, like the other page specs;
--   * the reading of a box (`patternOf`) runs for real: the maps slice is evaluated in `node` (skipped without it);
--   * the palette is checked as numbers: ink on the filled box (text, 4.5:1), the frame on the panel (non-text,
--     3:1) and, for colour-blind readers, the distance between every two fills under three simulated deficiencies.
--     The letters on the box and the legend are the second carrier; the distance only has to keep the colours apart
--     well enough that the legend's swatches stay readable.

return function(H)
  local ok, eq = H.ok, H.eq

  local src = H.html_source()
  local function has(needle, msg)
    ok(src:find(needle, 1, true) ~= nil, "patterns: " .. msg)
  end

  -- ── The wiring ───────────────────────────────────────────────────────────
  has(
    '<option data-i18n="page.hier.tint.patterns" value="patterns">design patterns</option>',
    "a fifth choice of the switch"
  )
  has(
    'v === "debt" || v === "patterns") ? v : null;',
    "the link carries it, and an unknown value is still no tint"
  )
  has(
    'hstage.classList.toggle("tint-patterns", mode === "patterns");',
    "the stage knows the layer is on"
  )
  has("if(spec.patterns) return patternLegend();", "the legend of the layer replaces the steps")
  has('el.dataset.tint = "p";', "a box of the layer is marked for the export")
  has('if(tinted && el.dataset.tint === "p"){', "the export draws the layer")
  has("ptDefs[el.dataset.ptFill]", "the export stripes a low-confidence fill with a <pattern>")
  has('stroke-dasharray="1 3"', "the export dots a low-confidence frame")
  has(".pframe{outline:3px solid", "the frame is an outline: nothing is laid out again")

  -- ── The palette, as numbers ──────────────────────────────────────────────
  local names =
    { "registry", "debounce", "event_bus", "retry_backoff", "state_machine", "memoize", "strategy" }
  local function hex(h)
    h = h:gsub("^#", "")
    if #h == 3 then
      h = h:gsub(".", "%0%0")
    end
    return { tonumber(h:sub(1, 2), 16), tonumber(h:sub(3, 4), 16), tonumber(h:sub(5, 6), 16) }
  end
  local panels, inks = {}, {}
  for panel, ink in src:gmatch("%-%-panel:(#%x+); %-%-ink:(#%x+);") do
    panels[#panels + 1], inks[#inks + 1] = hex(panel), hex(ink)
  end
  -- order of the blocks: light, dark (media), light, dark (attribute), print
  local blocks = {}
  for body in src:gmatch("(%-%-pt%-registry:[^\n]-%-%-pa:[%d%.]+;)") do
    blocks[#blocks + 1] = body
  end
  eq(
    #blocks,
    5,
    "patterns: the colours are defined for light, dark (media and attribute) and print"
  )
  local function palette(block)
    local pal = {}
    for _, n in ipairs(names) do
      local r, g, b = block:match("%-%-pt%-" .. n .. ":(%d+),(%d+),(%d+);")
      ok(r ~= nil, "patterns: " .. n .. " has a colour")
      pal[n] = { tonumber(r), tonumber(g), tonumber(b) }
    end
    return pal, tonumber(block:match("%-%-pa:([%d%.]+);"))
  end
  local function lin(c)
    c = c / 255
    return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
  end
  local function lum(c)
    return 0.2126 * lin(c[1]) + 0.7152 * lin(c[2]) + 0.0722 * lin(c[3])
  end
  local function contrast(a, b)
    local x, y = lum(a), lum(b)
    return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05)
  end
  local function blend(f, p, a)
    return { f[1] * a + p[1] * (1 - a), f[2] * a + p[2] * (1 - a), f[3] * a + p[3] * (1 - a) }
  end
  local function lab(rgb)
    local r, g, b = lin(rgb[1]), lin(rgb[2]), lin(rgb[3])
    local x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047
    local y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    local z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883
    local function f(t)
      return t > 0.008856 and t ^ (1 / 3) or 7.787 * t + 16 / 116
    end
    return { 116 * f(y) - 16, 500 * (f(x) - f(y)), 200 * (f(y) - f(z)) }
  end
  local function gamma(v)
    v = math.max(0, math.min(1, v))
    return 255 * (v <= 0.0031308 and 12.92 * v or 1.055 * v ^ (1 / 2.4) - 0.055)
  end
  -- Machado, Oliveira and Fernandes 2009, severity 1.0, on linear RGB.
  local sims = {
    deuteranopia = {
      { 0.367322, 0.860646, -0.227968 },
      { 0.280085, 0.672501, 0.047413 },
      { -0.011820, 0.042940, 0.968881 },
    },
    protanopia = {
      { 0.152286, 1.052583, -0.204868 },
      { 0.114503, 0.786281, 0.099216 },
      { -0.003882, -0.048116, 1.051998 },
    },
    tritanopia = {
      { 1.255528, -0.076749, -0.178779 },
      { -0.078411, 0.930809, 0.147602 },
      { 0.004733, 0.691367, 0.303900 },
    },
  }
  local function simulate(rgb, m)
    local l = { lin(rgb[1]), lin(rgb[2]), lin(rgb[3]) }
    local out = {}
    for i = 1, 3 do
      out[i] = gamma(m[i][1] * l[1] + m[i][2] * l[2] + m[i][3] * l[3])
    end
    return out
  end
  local function dist(a, b)
    local la, lb = lab(a), lab(b)
    return math.sqrt((la[1] - lb[1]) ^ 2 + (la[2] - lb[2]) ^ 2 + (la[3] - lb[3]) ^ 2)
  end

  local worst = math.huge
  for bi, label in ipairs({ "light", "dark", "light (attribute)", "dark (attribute)", "print" }) do
    local pal, alpha = palette(blocks[bi])
    local panel, ink = panels[bi], inks[bi]
    if bi == 5 then
      panel, ink = { 255, 255, 255 }, { 17, 17, 17 }
    end
    ok(
      panel ~= nil and ink ~= nil,
      "patterns: " .. label .. ": the panel and ink colours are found"
    )
    local fills = {}
    for _, n in ipairs(names) do
      fills[n] = blend(pal[n], panel, alpha)
      local text = contrast(ink, fills[n])
      ok(
        text >= 4.5,
        ("patterns: %s: ink on the %s fill is %.2f:1 (text needs 4.5:1)"):format(label, n, text)
      )
      local frame = contrast(pal[n], panel)
      ok(
        frame >= 3,
        ("patterns: %s: the %s frame on the panel is %.2f:1 (a frame needs 3:1)"):format(
          label,
          n,
          frame
        )
      )
    end
    for kind, m in pairs(sims) do
      for i = 1, #names do
        for j = i + 1, #names do
          local d = dist(simulate(fills[names[i]], m), simulate(fills[names[j]], m))
          worst = math.min(worst, d)
          ok(
            d >= 6,
            ("patterns: %s, %s: %s and %s differ by only %.1f (needs 6)"):format(
              label,
              kind,
              names[i],
              names[j],
              d
            )
          )
        end
      end
    end
  end
  ok(worst < math.huge, "patterns: the palette was measured")

  -- ── Every name of the detector has its place in the layer ─────────────────
  -- "strategy" is listed here too, so the check holds with a lib.nvim that does not report it yet.
  local detected = { "strategy" }
  local has_detect, detect = pcall(require, "lib.nvim.patterns.detect")
  if has_detect and type(detect.patterns) == "function" then
    for _, p in ipairs(detect.patterns()) do
      detected[#detected + 1] = p.name
    end
  end
  local catalog = require("docmap.core.i18n")
  local en = catalog.for_page({ "page." }, { en = true })
  local texts = vim.json.encode(en)
  for _, n in ipairs(detected) do
    has('{ id: "' .. n .. '", code: "', n .. " is known to the layer")
    has("--pt-" .. n .. ":", n .. " has a colour variable")
    has(".pf-" .. n .. "{--pf:var(--pt-" .. n .. ")}", n .. " can fill a box")
    has(".pb-" .. n .. "{--pb:var(--pt-" .. n .. ")}", n .. " can frame a box")
    ok(
      texts:find('"page.tint.pattern.' .. n .. '"', 1, true) ~= nil,
      "patterns: " .. n .. " has a translated name"
    )
  end

  -- ── The reading of a box, in node ────────────────────────────────────────
  if vim.fn.executable("node") == 0 then
    return
  end
  local slice = require("docmap.core.render.html.js.10b_maps")
  local function run(nodes_js, extra)
    local program = table.concat({
      "var nodes = " .. nodes_js .. ";",
      "var byId = {}; nodes.forEach(function(n){ byId[n.id] = n; });",
      'var state = { tab: "hierarchy", view: "modules", tint: "patterns" };',
      "var hstage = { classList: { toggle: function(){} } }, hboxes = {};",
      "var haltBody = { addEventListener: function(){} }, haltBar = {};",
      "var document = { getElementById: function(){ return { addEventListener: function(){} }; } };",
      "function esc(s){ return s; } function navigate(){}",
      H.page_i18n_js(),
      slice,
      "var out = {};",
      extra,
      "console.log(JSON.stringify(out));",
    }, "\n")
    local tmp = vim.fn.tempname() .. ".js"
    H.write(tmp, vim.split(program, "\n", { plain = true }))
    local result = vim.system({ "node", tmp }, { text = true }):wait()
    pcall(os.remove, tmp)
    eq(result.code, 0, "patterns: the slice runs on its own — " .. vim.trim(result.stderr or ""))
    return vim.json.decode(result.stdout or "{}")
  end

  local tree = [=[[
    { id: "r", children: ["a", "b", "c"], patterns: [] },
    { id: "a", children: [], patterns: [
        { pattern: "debounce", confidence: 0.9, uses_lib: false, line: 40 },
        { pattern: "registry", confidence: 0.7, uses_lib: true, line: 12 },
        { pattern: "memoize", confidence: 0.4, uses_lib: false, line: 77 } ] },
    { id: "b", children: [], patterns: [
        { pattern: "event_bus", confidence: 0.5, uses_lib: true, line: 3 } ] },
    { id: "c", children: [], patterns: [] }
  ]]=]
  local got = run(
    tree,
    table.concat({
      'var a = patternOf("a"), b = patternOf("b"), c = patternOf("c"), r = patternOf("r");',
      "out.a = { fill: a.fill.pattern, frame: a.frame.pattern, text: a.text, tip: a.tip };",
      "out.b = { fill: String(b.fill), frame: b.frame.pattern, text: b.text, tip: b.tip };",
      "out.c = { text: c.text, tip: c.tip, scanned: c.scanned };",
      "out.r = { text: r.text, below: r.below, tip: r.tip, fill: String(r.fill) };",
      "out.legend = patternLegend().join('|'); out.line = tintLegendText();",
      'state.tint = "doc"; out.other = String(tintMode()); state.tint = "patterns"; out.mode = tintMode();',
    }, "\n")
  )
  -- the fill is the strongest own-code finding (0.9 beats 0.4), the frame the strongest lib.nvim one
  eq(
    got.a.fill,
    "debounce",
    "patterns: the fill is the strongest hand-built finding, not the first"
  )
  eq(got.a.frame, "registry", "patterns: the frame is the lib.nvim use")
  eq(got.a.text, "D [R] M?", "patterns: letters by confidence, brackets for lib.nvim, ? below 0.6")
  ok(
    got.a.tip:find("debounce: built here, confidence 0.90, line 40", 1, true),
    "patterns: the tooltip names pattern, source, confidence, line"
  )
  ok(
    got.a.tip:find("registry: uses lib.nvim, confidence 0.70, line 12", 1, true),
    "patterns: the tooltip tells a lib.nvim use"
  )
  ok(
    got.a.tip:find(
      "memoize: built here, confidence 0.40, line 77 · below 0.6, treat as uncertain",
      1,
      true
    ),
    "patterns: a finding below 0.6 is marked, not hidden"
  )
  eq(got.b.fill, "null", "patterns: a lib.nvim use alone paints no fill")
  eq(got.b.frame, "event_bus", "patterns: a lib.nvim use paints the frame")
  eq(got.b.text, "[E]?", "patterns: a low-confidence lib.nvim use keeps its ?")
  eq(got.c.text, "", "patterns: a scanned box without findings prints nothing")
  ok(
    got.c.scanned and got.c.tip:find("no pattern found", 1, true),
    "patterns: and says so in the tooltip"
  )
  eq(got.r.text, "↓4", "patterns: a box with findings only below counts them")
  eq(got.r.below, 4, "patterns: the count covers the whole subtree")
  eq(got.r.fill, "null", "patterns: a box with findings only below is not coloured")
  ok(
    got.legend:find('pf-registry"></span><b class="pk">R</b>registry', 1, true),
    "patterns: the legend names each letter"
  )
  ok(
    got.legend:find("filled = built by hand", 1, true)
      and got.legend:find("frame only = uses the lib.nvim module", 1, true),
    "patterns: the legend explains fill and frame"
  )
  ok(
    got.legend:find("below 0.6 (shown, not hidden)", 1, true),
    "patterns: the legend explains the marks below 0.6"
  )
  for _, n in ipairs({ "debounce", "event bus", "retry with backoff", "state machine", "memoize" }) do
    ok(got.legend:find(n, 1, true), "patterns: the legend has " .. n)
  end
  ok(
    got.line:find("R registry", 1, true) and got.line:find("filled: built here", 1, true),
    "patterns: the export line carries the legend"
  )
  eq(got.other, "doc", "patterns: the other readings still switch")
  eq(got.mode, "patterns", "patterns: the layer is a mode of the switch")

  local seventh = run(
    '[ { id: "r", children: ["a"], patterns: [] }, { id: "a", children: [], patterns: ['
      .. ' { pattern: "strategy", confidence: 0.85, uses_lib: false, line: 9 } ] } ]',
    'var a = patternOf("a"), r = patternOf("r"); out.fill = a.fill.pattern; out.text = a.text; out.tip = a.tip;'
      .. ' out.below = r.below; out.legend = patternLegend().join("|"); out.line = tintLegendText();'
  )
  eq(seventh.fill, "strategy", "patterns: a strategy finding fills its box")
  eq(seventh.text, "T", "patterns: a strategy finding prints its own letter")
  eq(seventh.below, 1, "patterns: a strategy finding counts for the folder above")
  ok(
    seventh.tip:find("strategy: built here, confidence 0.85, line 9", 1, true),
    "patterns: the tooltip names a strategy finding"
  )
  ok(
    seventh.legend:find('pf-strategy"></span><b class="pk">T</b>strategy', 1, true),
    "patterns: the legend names T"
  )
  ok(seventh.line:find("T strategy", 1, true), "patterns: the export line names T")

  -- a map made without the scan: no node has the field, which is "not scanned", never "no patterns"
  local plain = run(
    '[ { id: "r", children: ["a"] }, { id: "a", children: [] } ]',
    'var r = patternOf("a"); out.scanned = r.scanned; out.text = r.text; out.tip = r.tip; out.legend = patternLegend().join("|");'
  )
  eq(plain.scanned, false, "patterns: no field on any node means not scanned")
  eq(plain.text, "–", "patterns: such a box prints a dash, as a box with nothing to measure does")
  ok(
    plain.legend:find("not scanned", 1, true) and plain.legend:find("patterns = true", 1, true),
    "patterns: the legend says how to scan"
  )
end
