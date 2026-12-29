-- TESTS/bridge_orphan_spec.lua — the check `bridge-orphan`: a Tauri command without a caller, an `invoke` without one
--
-- Most cases pin down silence: each half of the check may speak only where the other side is known in full.

return function(H)
  local eq = H.eq
  local bridges = require("docmap.core.bridges")
  local check = require("docmap.core.check")

  ---@param spec { sites: table[]?, handlers: table?, text: string?, meta: table?, path: string?, js: table? }
  local function ir_of(spec)
    local calls = {}
    for i, bridge in ipairs(spec.sites or {}) do
      calls[i] = { callee = "invoke", from_fn = "f", line = i, bridge = bridge }
    end
    local path = spec.path or "src/a.js"
    local ir = {
      order = { path, "b.rs" },
      nodes = {
        [path] = { source = path, language = "js", functions = {}, calls_raw = calls },
        ["b.rs"] = {
          source = "b.rs",
          language = "rust",
          functions = {
            { name = "go", command = "go", line = 1 },
            { name = "idle", command = "idle", line = 2 },
            { name = "loose", command = "loose", line = 3 },
          },
          calls_raw = {
            {
              callee = "generate_handler!",
              line = 9,
              handlers = spec.handlers or { names = { "go", "idle", "elsewhere" } },
            },
          },
        },
      },
      edges = {},
      meta = spec.meta,
    }
    if spec.no_list then
      ir.nodes["b.rs"].calls_raw = {}
    end
    return ir
  end

  ---The orphans of a tree as `variant command@node:line` lines.
  local function orphans(spec)
    local out = {}
    for _, o in
      ipairs(bridges.orphans(ir_of(spec), check.is_test_path, function()
        return spec.text or ""
      end))
    do
      out[#out + 1] = ("%s %s@%s:%d"):format(o.variant, o.command, o.node, o.line)
    end
    return table.concat(out, "\n")
  end

  -- The cases hold with and without a JavaScript grammar here, so the registry's answer is stood in for.
  local registry = require("docmap.core.lang_registry")
  local report = registry.report
  local loaded = true
  registry.report = function()
    return { { name = "js", grammar = "javascript", grammar_loaded = loaded, calls = true } }
  end

  local ran, err = pcall(function()
    local go = { names = { "go" } }
    eq(
      orphans({ sites = { go, { names = { "gone", "loose" } }, { names = { "gone" } } } }),
      "no-command gone@src/a.js:2\nnot-listed loose@src/a.js:2\nno-caller idle@b.rs:2",
      "bridge-orphan: both directions, each name once per file"
    )
    eq(
      orphans({ sites = { go, { names = { "elsewhere" } } } }),
      "no-caller idle@b.rs:2\nno-caller loose@b.rs:3",
      "bridge-orphan: a listed command the map has no function for is no missing command"
    )
    eq(
      orphans({ sites = { go, { names = { "plugin:x|idle" } }, { names = { "loose" } } } }),
      "not-listed loose@src/a.js:3",
      "bridge-orphan: a plugin's command is called through its plugin"
    )

    -- The calling side is judged by complete lists only.
    eq(
      orphans({
        sites = { go, { names = { "gone", "idle", "loose" } } },
        handlers = { names = { "go" }, open = true },
      }),
      "",
      "bridge-orphan: a list with a macro in it judges no call"
    )
    eq(
      orphans({ sites = { go, { names = { "gone", "idle", "loose" } } }, no_list = true }),
      "",
      "bridge-orphan: neither does a tree without a list"
    )

    -- The commands are judged by a frontend that was read.
    local every = { go, { names = { "loose" } } }
    local wanted = "not-listed loose@src/a.js:2\nno-caller idle@b.rs:2"
    eq(orphans({ sites = every }), wanted, "bridge-orphan: the command nobody calls")
    eq(
      orphans({ sites = every, meta = { unclaimed = { css = 2 } } }),
      wanted,
      "bridge-orphan: a stylesheet hides no caller"
    )
    eq(
      orphans({ sites = every, meta = { unclaimed = { svelte = 1 } } }),
      "not-listed loose@src/a.js:2",
      "bridge-orphan: a component file may hide one"
    )
    eq(
      orphans({ sites = every, text = "const later = 'idle';" }),
      "not-listed loose@src/a.js:2",
      "bridge-orphan: so may a name in quotes, whatever takes it"
    )
    eq(
      orphans({ sites = every, text = "idle, 'idle_more'" }),
      wanted,
      "bridge-orphan: a longer name or a bare word is not that name"
    )
    eq(
      orphans({ sites = { go, { names = { "gone" }, open = true } } }),
      "",
      "bridge-orphan: a computed name silences both, its file and every command"
    )
    eq(
      orphans({ sites = { go, { names = { "gone" }, forwards = true } } }),
      "no-caller idle@b.rs:2\nno-caller loose@b.rs:3",
      "bridge-orphan: a file that wraps invoke may mean its own"
    )
    eq(
      orphans({ sites = { go, { names = { "gone" } } }, path = "src/a.test.js" }),
      "",
      "bridge-orphan: a test invokes what it likes, and is no frontend"
    )
    eq(orphans({}), "", "bridge-orphan: a tree that never invokes says nothing about callers")
    loaded = false
    eq(
      orphans({ sites = every }),
      "not-listed loose@src/a.js:2",
      "bridge-orphan: a missing grammar hides callers"
    )
    loaded = true

    -- As a finding.
    local root = (vim.fn.tempname():gsub("\\", "/"))
    vim.fn.mkdir(root .. "/src", "p")
    local fd = assert(io.open(root .. "/src/a.js", "wb"))
    fd:write("invoke('go')\n")
    fd:close()
    local ir = ir_of({ sites = { go, { names = { "gone", "loose" } } }, meta = {} })
    ir.root = "b.rs"
    for _, node in pairs(ir.nodes) do
      node.kind, node.name, node.path, node.summary, node.body =
        "file", node.source, node.source, "", ""
      node.children, node.requires, node.required_by, node.symbols = {}, {}, {}, {}
      node.requires_external, node.bindings, node.markers, node.types = {}, {}, {}, {}
      for _, fn in ipairs(node.functions) do
        fn.params, fn.returns, fn.signature, fn.summary = {}, {}, fn.name .. "()", ""
        fn.see, fn.overload = {}, {}
      end
    end
    local opts = require("docmap.config").build(root, { source = { "." } })
    local findings = require("docmap.core.findings")
    local said = {}
    for _, f in ipairs(check.run(ir, opts)) do
      if f.check == "bridge-orphan" then
        eq(f.severity, "info", "bridge-orphan: a hint, never more")
        said[#said + 1] = findings.format(f, "en")
      end
    end
    table.sort(said)
    eq(
      table.concat(said, "\n"),
      "b.rs:2 declares the Tauri command 'idle', and no frontend file in the map invokes it\n"
        .. "src/a.js:2 invokes 'gone', and no Tauri command of that name is in a generate_handler!\n"
        .. "src/a.js:2 invokes 'loose', a Tauri command that no generate_handler! lists, so the call fails",
      "bridge-orphan: the three sentences"
    )
    vim.fn.delete(root, "rf")
  end)
  registry.report = report
  if not ran then
    error(err, 0)
  end
end
