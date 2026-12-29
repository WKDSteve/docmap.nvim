-- TESTS/bridges_spec.lua — bridge edges: a Tauri command and the `invoke` that names it
--
-- `core/bridges.lua` joins two languages by a string, so what these cases pin down most is what gives no edge: a
-- computed name, the `invoke` of some object, a function whose attribute is not Tauri's, a command no
-- `generate_handler!` lists, a name two commands share.

return function(H)
  local eq, ok = H.eq, H.ok
  local bridges = require("docmap.core.bridges")

  ---The bridge edges of an IR as sorted `from#fn -> to#fn (command)` lines.
  local function lines(ir)
    local out = {}
    for _, e in ipairs(ir.edges) do
      if e.kind == "bridge" then
        out[#out + 1] = ("%s#%s -> %s#%s (%s)"):format(
          e.from,
          e.from_fn or "",
          e.to,
          e.to_fn,
          e.command
        )
      end
    end
    table.sort(out)
    return table.concat(out, "\n")
  end

  -- Without a grammar: the join, on a hand-built IR ------------------------------------------------------------
  do
    local function ir_of(handlers, extra)
      local ir = {
        order = { "a.js", "b.rs", "c.rs" },
        nodes = {
          ["a.js"] = {
            functions = {},
            calls_raw = {
              { callee = "invoke", from_fn = "f", line = 1, bridge = { names = { "go" } } },
              { callee = "invoke", from_fn = "f", line = 2, bridge = { names = { "go" } } },
              { callee = "invoke", line = 3, bridge = { names = { "go", "twin" } } },
              { callee = "invoke", line = 4, bridge = { names = { "Go", "gone" } } },
            },
          },
          ["b.rs"] = {
            functions = {
              { name = "go", command = "go", line = 1 },
              { name = "twin", command = "twin", line = 2 },
            },
            calls_raw = { { callee = "generate_handler!", line = 9, handlers = handlers } },
          },
          ["c.rs"] = { functions = extra or {}, calls_raw = {} },
        },
        edges = { { kind = "require", from = "x", to = "y" } },
      }
      bridges.build(ir)
      return ir
    end

    local twice = { { name = "twin", command = "twin", line = 1 } }
    local ir = ir_of({ names = { "go", "twin" } }, twice)
    eq(ir.edges[1].kind, "require", "bridges: edges are appended, the others stay")
    eq(
      lines(ir),
      "a.js# -> b.rs#go (go)\na.js#f -> b.rs#go (go)",
      "bridges: one edge per caller, a name of two commands and a near miss give none"
    )
    eq(ir.edges[3].line, 1, "bridges: the first call site is the edge's line")
    eq(ir.edges[3].bridge, "tauri", "bridges: the edge says which boundary it crosses")

    eq(
      lines(ir_of({ names = { "twin" } })),
      "a.js# -> b.rs#twin (twin)",
      "bridges: a command no generate_handler! lists is not reachable"
    )
    eq(
      lines(ir_of({ names = { "twin" }, open = true })),
      "a.js# -> b.rs#go (go)\na.js# -> b.rs#twin (twin)\na.js#f -> b.rs#go (go)",
      "bridges: a list that does not spell everything out rules nothing out"
    )

    -- What only the frontend calls has a caller.
    local used = require("docmap.core.check").used_keys({
      order = { "b.rs" },
      nodes = { ["b.rs"] = { functions = { { name = "go" }, { name = "idle" } } } },
      edges = { { kind = "bridge", to = "b.rs", to_fn = "go" } },
    })
    eq(used["b.rs#go"], true, "bridges: an invoked command is a used function")
    eq(used["b.rs#idle"], nil, "bridges: ... and only the invoked one")
  end

  -- The callee ---------------------------------------------------------------------------------------------------
  for _, callee in ipairs({
    "invoke",
    "core.invoke",
    "tauri.invoke",
    "window.__TAURI__.invoke",
    "window.__TAURI__.core.invoke",
    "window.__TAURI__?.core.invoke",
    "window\n  .__TAURI__.core\n  .invoke",
  }) do
    ok(bridges.is_invoke(callee), "bridges: Tauri's invoke: " .. callee)
  end
  for _, callee in ipairs({ "b.invoke", "hardcore.invoke", "invoke.call", "reinvoke", "x().invoke" }) do
    ok(not bridges.is_invoke(callee), "bridges: not Tauri's invoke: " .. callee)
  end
  ok(bridges.is_invoke("call", { call = true }), "bridges: an import under another name")

  -- The attribute ------------------------------------------------------------------------------------------------
  local function bound(name)
    return ({ command = "tauri::command", other = "clap::command" })[name]
  end
  for attribute, want in pairs({
    ["#[tauri::command]"] = "f",
    ["#[::tauri::command]"] = "f",
    ["#[tauri::command(async)]"] = "f",
    ['#[tauri::command(rename_all = "snake_case")]'] = "f",
    ['#[tauri::command(rename = "g")]'] = "g",
    ['#[tauri::command(async, rename="g", rename_all = "camelCase")]'] = "g",
    ["#[command]"] = "f",
    ["#[other]"] = false,
    ["#[tauri::command(rename = NAME)]"] = false,
    ["#[derive(Debug)]"] = false,
    ["#[my::command]"] = false,
  }) do
    eq(
      bridges.command_name({ "#[inline]", attribute }, "f", bound) or false,
      want,
      "bridges: the name " .. attribute .. " gives"
    )
  end

  -- An older map -------------------------------------------------------------------------------------------------
  do
    local artifact = require("docmap.core.artifact")
    local old = artifact.decode('{"meta": {"schema": 7}, "nodes": [], "edges": []}')
    local new = artifact.decode('{"meta": {"schema": 8}, "nodes": [], "edges": []}')
    ok(old and new, "bridges: maps of both schemas decode")
    eq(bridges.recorded(old), false, "bridges: a schema 7 map was never looked through for bridges")
    eq(bridges.recorded(new), true, "bridges: a schema 8 map was, so none means none")
    eq(bridges.recorded({}), false, "bridges: a map without meta counts as old")
    ok(
      require("docmap.core.scan").SCHEMA >= bridges.SINCE_SCHEMA,
      "bridges: this build writes them"
    )
    eq(bridges.facts(old), nil, "bridges: a map read from disk has no raw calls to judge")
    eq(#bridges.build(new), 0, "bridges: joining one adds nothing")
  end

  -- Both languages read from source -----------------------------------------------------------------------------
  for _, lang in ipairs({ "javascript", "rust" }) do
    local loaded, added = pcall(vim.treesitter.language.add, lang)
    if not (loaded and added) then
      H.no_parser(lang, "bridges")
      return
    end
  end

  local root = (vim.fn.tempname():gsub("\\", "/"))
  local function write(rel, body)
    local path = root .. "/" .. rel
    vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
    local fd = assert(io.open(path, "wb"))
    fd:write(body)
    fd:close()
  end

  write(
    "src/main.js",
    [[
import { invoke as call } from "@tauri-apps/api/core";
const { invoke } = window.__TAURI__.core;
function save() { return invoke("save", { a: 1 }); }
function toggle(on) { return invoke(on ? "stop" : ("start")); }
function renamed() { return call(`shown`); }
function broken() {
  return window
    .__TAURI__.core
    .invoke(
      // the name comes after a comment
      "load");
}
function none(kind, bus) {
  invoke("save" + kind);
  invoke(NAMES[kind]);
  invoke(`sa${kind}`);
  invoke();
  bus.invoke("load");
  invoke("forgotten");
  invoke("not_tauri");
  invoke("twin");
  invoke("Save");
}
const wrap = (cmd, args) => invoke(cmd, args);
button.addEventListener("click", () => invoke("save"));
]]
  )
  write(
    "src-tauri/src/main.rs",
    [[
mod cmds;
mod twins;

#[tauri::command]
fn load() {}

fn main() {
    tauri::Builder::default()
        .invoke_handler(tauri::generate_handler![
            // the entries
            load,
            cmds::save,
            #[cfg(desktop)]
            cmds::start,
            crate::cmds::stop,
            cmds::hidden, twins::a::twin, twins::b::twin,
        ])
        .run(());
}
]]
  )
  write(
    "src-tauri/src/cmds.rs",
    [[
use clap::Parser;
use tauri::{command, State};

/// Save it.
#[tauri::command(async)]
#[allow(dead_code)]
// a comment between the attributes and the function
pub fn save() {}

#[command]
pub fn start() {}

#[command(rename_all = "snake_case")]
pub fn stop() {}

#[tauri::command(rename = "shown")]
pub fn hidden() {}

#[tauri::command]
pub fn forgotten() {}

#[inline]
pub fn not_tauri() {}
]]
  )
  write(
    "src-tauri/src/twins.rs",
    "mod a {\n#[tauri::command]\npub fn twin() {}\n}\n"
      .. "mod b {\n#[tauri::command]\npub fn twin() {}\n}\n"
  )

  local opts = require("docmap.config").build(root, { source = { "src", "src-tauri/src" } })
  local ir = require("docmap.core.scan").scan(opts)
  local js, cmds = "src/main.js", "src-tauri/src/cmds.rs"
  local want = {
    js .. "# -> " .. cmds .. "#save (save)",
    js .. "#broken -> src-tauri/src/main.rs#load (load)",
    js .. "#renamed -> " .. cmds .. "#hidden (shown)",
    js .. "#save -> " .. cmds .. "#save (save)",
    js .. "#toggle -> " .. cmds .. "#start (start)",
    js .. "#toggle -> " .. cmds .. "#stop (stop)",
  }
  table.sort(want)
  eq(lines(ir), table.concat(want, "\n"), "bridges: exactly the certain ones, from source")

  local facts = bridges.facts(ir)
  ok(facts and facts.open[js], "bridges: a computed name is remembered as one")
  ok(facts and facts.forwards[js], "bridges: ... and a wrapper as a wrapper")

  -- What a consumer of the file sees.
  local doc = require("docmap.core.artifact").decode(require("docmap").to_json(ir))
  ok(doc, "bridges: the artifact decodes")
  eq(lines(doc), table.concat(want, "\n"), "bridges: the edges are in module_map.json")
  local command
  for _, fn in ipairs(doc.nodes[cmds].functions) do
    command = fn.name == "hidden" and fn.command or command
  end
  eq(command, "shown", "bridges: the command's name is on its function")

  -- A second scan answers from the parse cache; the facts have to survive it.
  eq(
    lines(require("docmap.core.scan").scan(opts)),
    table.concat(want, "\n"),
    "bridges: a warm scan finds the same"
  )

  -- A function the parser gives no plain name (`fn $name`, a macro's body pasted into a file) is not recorded. Its
  -- attributes go with it, not to the function before it.
  write("nameless/lib.rs", "pub fn plain() {}\n\n#[tauri::command]\npub fn $name() {}\n")
  local fns = require("docmap.core.lang.rust").scan_file(root .. "/nameless/lib.rs")
  eq(#fns, 1, "bridges: a function without a plain name is not recorded")
  eq(fns[1].command, nil, "bridges: ... and its attribute is not its neighbour's")

  -- TypeScript wraps parameters and calls in types.
  local has_ts, ts = pcall(vim.treesitter.language.add, "typescript")
  if has_ts and ts then
    vim.fn.delete(root .. "/src", "rf")
    write(
      "src/main.ts",
      "const wrap = (cmd: string, args?: object) => invoke<string>(cmd, args);\n"
        .. "function save() { return invoke<void>('save'); }\n"
    )
    local typed = require("docmap.core.scan").scan(opts)
    eq(lines(typed), "src/main.ts#save -> " .. cmds .. "#save (save)", "bridges: TypeScript")
    local seen = bridges.facts(typed) or { open = {}, forwards = {} }
    ok(seen.forwards["src/main.ts"], "bridges: a typed parameter is still a parameter")
    ok(not seen.open["src/main.ts"], "bridges: ... and no computed name")

    -- `await` before a call with type arguments: the grammar takes `await invoke` for the callee.
    write(
      "src/main.ts",
      "async function save() { return await invoke<void>('save'); }\n"
        .. "async function start() { await window.__TAURI__.core.invoke<A[]>('start'); }\n"
        .. "async function both() { await save<string>(); }\n"
        .. "async function other() { await (await pick)<string>('stop'); }\n"
    )
    local awaited = require("docmap.core.scan").scan(opts)
    eq(
      lines(awaited),
      ("src/main.ts#save -> %s#save (save)\nsrc/main.ts#start -> %s#start (start)"):format(
        cmds,
        cmds
      ),
      "bridges: an awaited call with type arguments"
    )
    local plain = {}
    for _, e in ipairs(awaited.edges) do
      if e.kind == "call" and e.from == "src/main.ts" then
        plain[#plain + 1] = e.from_fn .. " -> " .. e.to_fn
      end
    end
    eq(table.concat(plain, ", "), "both -> save", "calls: ... and so is one without a bridge")
  else
    H.no_parser("typescript", "bridges")
  end

  vim.fn.delete(root, "rf")
end
