---@module 'docmap.core.bridges'
--- Bridge edges: a call that crosses a process boundary by name.
---
--- A desktop app has two halves the map reads both of, and a seam neither call graph can cross: the page calls
--- `invoke("save_settings")`, the backend declares `#[tauri::command] fn save_settings`, and nothing but the string
--- connects them. This stage draws that connection as a `kind="bridge"` edge. Tauri is the one recogniser so far.
---
--- Two steps, like `core/calls.lua`: the language backends record what one file says (`read_invoke` for the
--- ECMAScript side, `command_name` and `read_handlers` for the Rust side), `build` joins the two once every file is
--- read.
---
--- ## Exact or nothing
---
--- A name in a string is weaker evidence than a resolved import, so nothing here is guessed:
---
---   * the name has to be a literal, or a conditional whose branches are literals (`on ? "stop" : "start"`);
---   * the callee has to be `invoke` itself, an import of it under another name, or `invoke` of Tauri's `core`
---     module, never the `invoke` of some object;
---   * the command's name is its function's, or the literal of `#[tauri::command(rename = "...")]` (`rename_all` is
---     about the arguments and changes no name);
---   * where the tree spells out its `generate_handler!` lists, a command has to be in one;
---   * two commands of one name (two apps in one workspace) give no edge, since the string does not say which.
---
--- What is not certain is left out. If that under-reports, the answer is to report less, not to compare more loosely.

local M = {}

---The first schema whose maps can hold bridge edges. Below it their absence means "not looked for", not "none".
M.SINCE_SCHEMA = 8

---The frontend languages whose calls are read, by backend name.
---@type table<string, true>
M.CALLER_LANGUAGES = { js = true, ts = true, tsx = true }

---Source files that hold JavaScript the map does not read. In a tree with one of these, a command without a caller
---may well have one there.
local UNREAD_FRONTENDS = { "vue", "svelte", "astro" }

---Could this map hold bridge edges at all?
---@param ir Docmap.IR
---@return boolean
function M.recorded(ir)
  return ((ir.meta or {}).schema or 1) >= M.SINCE_SCHEMA
end

-- The frontend side ----------------------------------------------------------------------------------------------

---Is this callee, as written, Tauri's `invoke`?
---@param callee string
---@param aliases table<string, true>? Local names an import binds to `invoke`.
---@return boolean
function M.is_invoke(callee, aliases)
  local text = callee:gsub("%s+", ""):gsub("%?%.", ".")
  if text == "invoke" or (aliases and aliases[text]) then
    return true
  end
  local head = text:match("^([%w_%.%$]+)%.invoke$")
  local owner = head and head:match("([%w_%$]+)$")
  return owner == "core"
    or owner == "tauri"
    or owner == "__TAURI__"
    or owner == "__TAURI_INTERNALS__"
end

---Does a function around `node` take a parameter called `name`?
---@param node TSNode
---@param name string
---@param src string
---@return boolean
local function is_parameter(node, name, src)
  local up = node:parent()
  while up do
    local single = up:field("parameter")[1]
    if single and vim.treesitter.get_node_text(single, src) == name then
      return true
    end
    local list = up:field("parameters")[1]
    if list then
      for param in list:iter_children() do
        -- TypeScript wraps the name (`cmd: string`), a default value does too (`cmd = "x"`).
        local inner = param:field("pattern")[1] or param:field("left")[1] or param
        if vim.treesitter.get_node_text(inner, src) == name then
          return true
        end
      end
    end
    up = up:parent()
  end
  return false
end

---Collect what the first argument of an `invoke` can be.
---@param node TSNode
---@param src string
---@param out Docmap.BridgeCall
local function read_name(node, src, out)
  local kind = node:type()
  if kind == "string" or kind == "template_string" then
    local text = vim.treesitter.get_node_text(node, src):sub(2, -2)
    if text:find("\\", 1, true) or (kind == "template_string" and text:find("${", 1, true)) then
      out.open = true
    else
      out.names[#out.names + 1] = text
    end
  elseif kind == "parenthesized_expression" then
    local inner
    for child in node:iter_children() do
      local t = child:type()
      if t ~= "(" and t ~= ")" and t ~= "comment" then
        inner = child
        break
      end
    end
    if inner then
      read_name(inner, src, out)
    end
  elseif kind == "ternary_expression" then
    for _, field in ipairs({ "consequence", "alternative" }) do
      local branch = node:field(field)[1]
      if branch then
        read_name(branch, src, out)
      else
        out.open = true
      end
    end
  elseif
    kind == "identifier" and is_parameter(node, vim.treesitter.get_node_text(node, src), src)
  then
    -- A wrapper (`(cmd, args) => core.invoke(cmd, args)`): it names no command, its callers do.
    out.forwards = true
  else
    out.open = true
  end
end

---Read one call site whose callee is Tauri's `invoke`.
---@param callee_node TSNode The callee of a call expression.
---@param src string
---@return Docmap.BridgeCall? call Nil for a call without an argument, which is not Tauri's.
function M.read_invoke(callee_node, src)
  local call = callee_node:parent()
  local arguments = call and call:field("arguments")[1]
  if not arguments then
    return nil
  end
  for child in arguments:iter_children() do
    local kind = child:type()
    if kind ~= "(" and kind ~= "comment" then
      if kind == ")" then
        return nil
      end
      ---@type Docmap.BridgeCall
      local out = { names = {} }
      read_name(child, src, out)
      return out
    end
  end
  return nil
end

-- The backend side -----------------------------------------------------------------------------------------------

---The name a Rust function is invoked by, when one of its attributes makes it a Tauri command.
---@param attributes string[] The attributes above the function, as written (`#[tauri::command(async)]`).
---@param fn_name string The function's own name, without a module path.
---@param bound_to fun(name: string): string? What a `use` binds a bare name to.
---@return string?
function M.command_name(attributes, fn_name, bound_to)
  for _, text in ipairs(attributes) do
    local path, rest = text:match("^#%s*%[%s*([%w_:]+)%s*(.-)%s*%]$")
    if path then
      path = path:gsub("^::", "")
      local bound = not path:find("::", 1, true) and bound_to(path) or path
      -- A bare `#[command]` is clap's as often as Tauri's: the `use` decides.
      if bound == "tauri::command" or bound:sub(-16) == "::tauri::command" then
        local args = rest:match("^%((.*)%)$")
        if args and (" " .. args):find("[^%w_]rename%s*=") then
          return (" " .. args):match('[^%w_]rename%s*=%s*"([^"\\]+)"')
        end
        return fn_name
      end
    end
  end
  return nil
end

---The paths one `generate_handler![...]` lists, by their last segment.
---@param tree TSNode The macro's token tree.
---@param src string
---@return Docmap.BridgeHandlers
local function read_handler_list(tree, src)
  ---@type Docmap.BridgeHandlers
  local out = { names = {} }
  local last, after_hash
  local function flush()
    if last then
      out.names[#out.names + 1] = last
    end
    last = nil
  end
  local first = true
  for child in tree:iter_children() do
    local kind = child:type()
    local text = vim.treesitter.get_node_text(child, src)
    if first then
      first = false -- the opening bracket
    elseif kind == "line_comment" or kind == "block_comment" or text == "::" then
      after_hash = false
    elseif text == "#" then
      after_hash = true
    elseif kind == "token_tree" and after_hash then
      after_hash = false -- `#[cfg(desktop)]` on an entry
    elseif text == "," or text == "]" or text == ")" or text == "}" then
      flush()
    elseif text:match("^[%a_][%w_]*$") then
      last = text
    else
      -- A nested macro, a `$name`: the list holds more than it spells out.
      out.open = true
    end
  end
  flush()
  return out
end

---Every `generate_handler![...]` of a Rust file.
---@param root TSNode
---@param src string
---@return { line: integer, handlers: Docmap.BridgeHandlers }[]
function M.read_handlers(root, src)
  local out = {}
  -- Most files have none, and the text says so before a query has to.
  if not src:find("generate_handler", 1, true) then
    return out
  end
  local ok, query =
    pcall(vim.treesitter.query.parse, "rust", "(macro_invocation macro: (_) @name) @call")
  if not ok then
    return out
  end
  for id, node in query:iter_captures(root, src) do
    if query.captures[id] == "call" then
      local name = node:field("macro")[1]
      local text = name and vim.treesitter.get_node_text(name, src) or ""
      if text == "generate_handler" or text:sub(-18) == "::generate_handler" then
        for child in node:iter_children() do
          if child:type() == "token_tree" then
            local srow = node:range()
            out[#out + 1] = { line = srow + 1, handlers = read_handler_list(child, src) }
          end
        end
      end
    end
  end
  return out
end

-- The join -------------------------------------------------------------------------------------------------------

---@class Docmap.BridgeCommand
---@field node string
---@field fn string
---@field line integer

---@class Docmap.BridgeSite
---@field node string
---@field from_fn string?
---@field line integer
---@field name string

---What the two sides of the tree say, gathered.
---@class Docmap.BridgeFacts
---@field commands table<string, Docmap.BridgeCommand[]> By invoked name, in tree order; one entry per function.
---@field registered table<string, true>? The invoked names of every `generate_handler!`; nil without a list that is spelled out in full.
---@field sites Docmap.BridgeSite[] Every literal name at an `invoke`, in tree order.
---@field open table<string, true> Node ids with an `invoke` whose name is computed.
---@field forwards table<string, true> Node ids with a wrapper around `invoke`.

---Gather the facts of both sides from a live scan.
---@param ir Docmap.IR
---@return Docmap.BridgeFacts? facts Nil on a map read back from disk, which has no raw calls.
function M.facts(ir)
  ---@type Docmap.BridgeFacts
  local facts = { commands = {}, sites = {}, open = {}, forwards = {} }
  local by_fn = {} ---@type table<string, string[]>
  local listed, lists, complete = {}, 0, true
  local live = false

  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    local seen = {}
    for _, fn in ipairs(node.functions or {}) do
      -- One function in two `#[cfg]` variants is one command.
      if fn.command and not seen[fn.name] then
        seen[fn.name] = true
        facts.commands[fn.command] = facts.commands[fn.command] or {}
        table.insert(facts.commands[fn.command], { node = id, fn = fn.name, line = fn.line })
        local bare = fn.name:match("([%w_]+)$")
        by_fn[bare] = by_fn[bare] or {}
        table.insert(by_fn[bare], fn.command)
      end
    end
    for _, call in ipairs(node.calls_raw or {}) do
      live = true
      if call.handlers then
        lists = lists + 1
        complete = complete and not call.handlers.open
        for _, name in ipairs(call.handlers.names) do
          listed[name] = true
        end
      elseif call.bridge then
        for _, name in ipairs(call.bridge.names) do
          facts.sites[#facts.sites + 1] =
            { node = id, from_fn = call.from_fn, line = call.line, name = name }
        end
        if call.bridge.open then
          facts.open[id] = true
        end
        if call.bridge.forwards then
          facts.forwards[id] = true
        end
      end
    end
  end
  if not live then
    return nil
  end

  if lists > 0 and complete then
    facts.registered = {}
    for name in pairs(listed) do
      -- A listed function the map has no command for (another crate's, a macro's) answers to its own name.
      for _, command in ipairs(by_fn[name] or { name }) do
        facts.registered[command] = true
      end
    end
  end
  return facts
end

---Join `invoke` calls and commands into `kind="bridge"` edges appended to `ir.edges`.
---@param ir Docmap.IR
---@return Docmap.Edge[] added
function M.build(ir)
  ir.edges = ir.edges or {}
  local edges = {} ---@type Docmap.Edge[]
  local facts = M.facts(ir)
  if not facts or next(facts.commands) == nil then
    return edges
  end

  local seen = {}
  for _, site in ipairs(facts.sites) do
    local targets = facts.commands[site.name]
    local listed = not facts.registered or facts.registered[site.name]
    if targets and #targets == 1 and listed then
      local key = table.concat({ site.node, site.from_fn or "", site.name }, "|")
      if not seen[key] then
        seen[key] = true
        edges[#edges + 1] = {
          kind = "bridge",
          from = site.node,
          to = targets[1].node,
          from_fn = site.from_fn,
          to_fn = targets[1].fn,
          command = site.name,
          bridge = "tauri",
          line = site.line,
        }
      end
    end
  end

  -- Same reasoning as `calls.build`: each producer sorts its own block and appends.
  table.sort(edges, function(a, b)
    if a.from ~= b.from then
      return a.from < b.from
    end
    if a.from_fn ~= b.from_fn then
      return (a.from_fn or "") < (b.from_fn or "")
    end
    return a.command < b.command
  end)
  for _, e in ipairs(edges) do
    ir.edges[#ir.edges + 1] = e
  end
  return edges
end

-- The two ends that do not meet --------------------------------------------------------------------------------

---Can every frontend file of this map that a call could be in be read?
---@param ir Docmap.IR
---@return boolean
local function frontend_is_read(ir)
  local unclaimed = (ir.meta or {}).unclaimed or {}
  for _, ext in ipairs(UNREAD_FRONTENDS) do
    if unclaimed[ext] then
      return false
    end
  end
  -- A language without its grammar yields no calls, and its files look like files that make none.
  local present = {}
  for _, id in ipairs(ir.order) do
    local language = ir.nodes[id].language
    if language and M.CALLER_LANGUAGES[language] then
      present[language] = true
    end
  end
  for _, entry in ipairs(require("docmap.core.lang_registry").report()) do
    if present[entry.name] and entry.grammar_loaded == false then
      return false
    end
  end
  return true
end

---One end of a bridge without the other.
---@class Docmap.BridgeOrphan
---@field variant "no-caller"|"no-command"|"not-listed"
---@field node string The node the finding belongs to: the command's, or the call's.
---@field line integer
---@field command string The invoked name.
---@field fn string? `no-caller`: the function's declared name.

---Commands nothing invokes, and calls that reach no command.
---
---Each half speaks only where the other side is known in full. A call is judged where the tree spells out its
---`generate_handler!` lists, which are the whole truth about what can be invoked. A command is judged where every
---frontend file could be read and no call computes its name; and a command whose name stands in quotes anywhere in the
---frontend counts as called, since a wrapper of any name could be the one that takes it.
---
---Tests are left out on the calling side: they invoke names that do not exist on purpose. So are files that wrap or
---compute `invoke`, whose `invoke` may be their own.
---@param ir Docmap.IR
---@param is_test fun(path: string): boolean
---@param read fun(path: string): string? Reads a repository-relative file.
---@return Docmap.BridgeOrphan[]
function M.orphans(ir, is_test, read)
  local out = {} ---@type Docmap.BridgeOrphan[]
  local facts = M.facts(ir)
  if not facts or next(facts.commands) == nil then
    return out
  end

  local function tested(id)
    local node = ir.nodes[id]
    return is_test(node.source or node.path or id)
  end

  local called, calls = {}, 0
  local reported = {}
  for _, site in ipairs(facts.sites) do
    -- `plugin:store|get` reaches the command `get` of a plugin, which may be one of this tree.
    called[site.name:match("^plugin:[^|]*|(.+)$") or site.name] = true
    if not tested(site.node) then
      calls = calls + 1
      local key = site.node .. "|" .. site.name
      if
        facts.registered
        and not facts.registered[site.name]
        and not site.name:find(":", 1, true)
        and not facts.open[site.node]
        and not facts.forwards[site.node]
        and not reported[key]
      then
        reported[key] = true
        out[#out + 1] = {
          variant = facts.commands[site.name] and "not-listed" or "no-command",
          node = site.node,
          line = site.line,
          command = site.name,
        }
      end
    end
  end

  if calls == 0 or not frontend_is_read(ir) then
    return out
  end
  for id in pairs(facts.open) do
    if not tested(id) then
      return out
    end
  end

  local idle = {} ---@type Docmap.BridgeOrphan[]
  for name, commands in pairs(facts.commands) do
    if not called[name] then
      for _, command in ipairs(commands) do
        idle[#idle + 1] = {
          variant = "no-caller",
          node = command.node,
          line = command.line,
          command = name,
          fn = command.fn,
        }
      end
    end
  end
  if #idle == 0 then
    return out
  end

  local quoted = {}
  for _, id in ipairs(ir.order) do
    local node = ir.nodes[id]
    if node.source and M.CALLER_LANGUAGES[node.language or ""] and not tested(id) then
      local text = read(node.source)
      if not text then
        return out
      end
      for _, item in ipairs(idle) do
        for _, quote in ipairs({ '"', "'", "`" }) do
          if text:find(quote .. item.command .. quote, 1, true) then
            quoted[item.command] = true
          end
        end
      end
    end
  end
  table.sort(idle, function(a, b)
    if a.node ~= b.node then
      return a.node < b.node
    end
    return a.line < b.line
  end)
  for _, item in ipairs(idle) do
    if not quoted[item.command] then
      out[#out + 1] = item
    end
  end
  return out
end

return M
