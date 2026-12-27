-- TESTS/analysis_absent_tabs_spec.lua -- the Analysis tabs that cannot have anything in a tree are not shown.
--
-- The decision is taken in the page from the map's own data: the function is cut out of the page's script and run
-- in `node` against small maps (skipped without `node`). The wiring around it is held as text.
-- @cache-inputs lua/docmap/

return function(H)
  local ok, eq = H.ok, H.eq
  local src = H.html_source()

  ok(
    src:find('b.style.display = analysisAbsent(b.dataset.atool) ? "none" : "";', 1, true),
    "the button is hidden"
  )
  ok(src:find("var absent = analysisAbsent(atool);", 1, true), "a link to a hidden tab is answered")

  local body = src:match("(var absentTools = null;.-)\n%s*function drawAnalysis%(%)")
  ok(body ~= nil, "analysisAbsent is in the page")
  if vim.fn.executable("node") == 0 then
    print("n/a  absent tabs: no node on PATH")
    return
  end

  local tools = {
    "plugins",
    "lazy",
    "rust",
    "decorators",
    "hooks",
    "endpoints",
    "bindings",
    "test",
    "docs",
    "deps",
    "complexity",
  }
  local function hidden(ir)
    local script = vim.fn.tempname() .. ".js"
    H.write(
      script,
      vim
        .iter({
          "var IR = " .. ir .. ";",
          vim.split(body, "\n"),
          "console.log(" .. vim.json.encode(tools) .. ".filter(analysisAbsent).join(','));",
        })
        :flatten()
        :totable()
    )
    local r = vim.system({ "node", script }, { text = true, timeout = 30000 }):wait()
    vim.fn.delete(script)
    assert(r.code == 0, r.stderr)
    return (r.stdout:gsub("%s+$", ""))
  end

  eq(
    hidden('{ nodes: [{ path: "lua/a.lua" }] }'),
    "plugins,lazy,rust,decorators,hooks",
    "a plain Lua plugin"
  )
  eq(
    hidden('{ nodes: [{ path: "lua/plugins/x.lua", plugins: [{ repo: "a/b" }] }] }'),
    "rust,decorators,hooks",
    "a configuration with plugin specs"
  )
  eq(
    hidden('{ nodes: [{ path: "src/a.py" }, { path: "src/b.rs" }] }'),
    "plugins,lazy,hooks,endpoints,bindings",
    "Python and Rust"
  )
  eq(hidden('{ nodes: [{ path: "web/a.tsx" }] }'), "plugins,lazy,rust,decorators", "TypeScript")
  eq(
    hidden('{ nodes: [{ path: "web/+page.svelte" }], routes: { routes: 1 } }'),
    "plugins,lazy,rust,decorators,hooks,bindings",
    "file routes alone keep Endpoints"
  )

  eq(
    hidden(
      '{ nodes: [{ path: "src", source: "src/index.js" }, { path: "lua/x", source: "lua/x/init.lua" }] }'
    ),
    "plugins,lazy,rust,decorators",
    "module folders are judged by their module file"
  )
  eq(
    hidden(
      '{ nodes: [{ path: "pkg", source: "pkg/__init__.py" }, { path: "src/m", source: "src/m/mod.rs" }] }'
    ),
    "plugins,lazy,hooks,endpoints,bindings",
    "Python and Rust module folders"
  )

  eq(
    hidden('{ nodes: [{ path: "lua/a.lua", functions: [{ name: "a" }] }] }'),
    "plugins,lazy,rust,decorators,hooks,complexity",
    "functions without a value"
  )
  eq(
    hidden(
      '{ nodes: [{ path: "lua/a.lua", functions: [{ name: "a" }, { name: "b", complexity: 1 }] }] }'
    ),
    "plugins,lazy,rust,decorators,hooks",
    "one measured function keeps Complexity"
  )

  local i18n = require("docmap.core.i18n")
  for _, key in ipairs({
    "complexity",
    "plugins",
    "rust",
    "decorators",
    "hooks",
    "endpoints",
    "bindings",
  }) do
    for _, locale in ipairs({ "en", "de" }) do
      local text = i18n.t("page.an.absent." .. key, nil, locale)
      ok(text ~= "page.an.absent." .. key and #text > 20, key .. " (" .. locale .. "): a sentence")
    end
  end
end
