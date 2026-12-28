-- scripts/manifest_rules.lua -- what a measured manifest must hold, whatever the probes reached.
-- Plain Lua, read by scripts/bundle_manifest.lua (PUC Lua, no Neovim) and by its spec.

local M = {}

-- A module no probe reaches that another one needs at run time: `rules.settings` requires
-- `rules.env` lazily, only with `$RULES_TRUST` set, so a build without it would not measure it.
M.COMPANIONS = {
  { module = "rules.settings", needs = "rules.env" },
  -- What `--api=traffic` reads with. Here and not a route rule: runtime-analysis.nvim is optional in a build, but one
  -- that packs its telemetry packs these too. With telemetry in the binary `standalone/docmap.lua` looks for no
  -- checkout, so without them the route found nothing on any machine.
  { module = "runtime-analysis.telemetry", needs = "runtime-analysis.history" },
  { module = "runtime-analysis.telemetry", needs = "runtime-analysis.traffic" },
}

-- The module a route probe exists to measure. A probe that ends before it (the route answers
-- `available = false`, say because the probe asked for a map that is not committed) leaves the
-- module out of the manifest without an error, and the binary then dies with "module not found"
-- on the first real request. Found that way for `shape/<sha>` and `docmap.core.diff`.
M.ROUTE_MODULES = {
  { route = "commit/", needs = "docmap.core.history" },
  { route = "shape/", needs = "docmap.core.diff" },
  { route = "testing/state", needs = "docmap.testing" },
  -- not a route but a mode of the entry point (`docmap --fleet <root>...`), probed the same way
  { route = "--fleet", needs = "docmap.core.fleet", probe = "--fleet" },
}

---The modules a manifest lacks.
---@param names table<string, boolean> the module names of the manifest
---@param routes? string[] the `--api=` routes the build probed (`shape/<sha>`, ...)
---@return string[] missing one line per module, saying which module or route asks for it
function M.missing(names, routes)
  local out = {}
  for _, rule in ipairs(M.COMPANIONS) do
    if names[rule.module] and not names[rule.needs] then
      out[#out + 1] = rule.needs .. " (needed by " .. rule.module .. ")"
    end
  end
  for _, route in ipairs(routes or {}) do
    for _, rule in ipairs(M.ROUTE_MODULES) do
      if route:sub(1, #rule.route) == rule.route and not names[rule.needs] then
        local probe = rule.probe or ("--api=" .. route)
        out[#out + 1] = rule.needs .. " (the probe of " .. probe .. " did not load it)"
      end
    end
  end
  return out
end

-- Modules no probe reaches and the engine needs all the same, each with what asks for it. The build loads them.
M.ALSO = {
  { module = "docmap.core.find", why = "--at=<file>:<line>, and @see tags that name a file" },
  { module = "docmap.core.render.sarif", why = "--sarif=<file>" },
  { module = "docmap.core.render.badge", why = "badge = true in .docmap.json" },
  { module = "docmap.core.consumers", why = "consumers = <folder> in .docmap.json" },
  { module = "docmap.core.lang.line_header", why = "a C or Rust file that opens with a // block" },
  {
    module = "docmap.testing.freshness",
    why = "named by docmap.testing, outside the route testing/state",
  },
  {
    module = "docmap.testing.checkouts",
    why = "consumers_dir= of testing/state, which the probe does not pass",
  },
}

-- Modules a packed module names that are left out of the engine on purpose, each with the reason.
---@type table<string, string>
M.LEFT_OUT = {
  ["docmap.bindings.usrcmds"] = "the commands of the plugin",
  ["docmap.build"] = "written by scripts/package.lua",
  ["docmap.core.i18n.bundled"] = "added by scripts/package.lua",
  ["docmap.core.luals"] = "needs Neovim's own processes; docmap.scan_full says so instead",
  ["docmap.core.render.dot"] = "only :DocMap dot renders it",
  ["docmap.core.render.mdview"] = "only the Markdown view of the editor renders it",
  ["docmap.core.start_argv"] = "asked for with vim.system only, which the engine has not",
  ["docmap.editor.registry"] = "the live map of the editor",
  ["docmap.hover"] = "the window of the editor",
}

---The modules a Lua source requires by a fixed name: `require("m")`, `require "m"`, `pcall(require, "m")`. Comments
---and the text of strings are passed over; a name that is only the start of one (`"m." .. x`) is none.
---@param source string
---@return { name: string, line: integer }[]
function M.requires(source)
  local out, i, line, armed = {}, 1, 1, false
  local function skip(to)
    local _, breaks = source:sub(i, to):gsub("\n", "")
    line, i = line + breaks, to + 1
  end
  ---@param from integer
  ---@return integer? last the end of the long bracket that opens at `from`
  local function long(from)
    local level = source:match("^%[(=*)%[", from)
    if not level then
      return nil
    end
    local _, last = source:find("]" .. level .. "]", from + #level + 2, true)
    return last or #source
  end
  while i <= #source do
    local c = source:sub(i, i)
    if c:match("%s") then
      skip(i)
    elseif source:sub(i, i + 1) == "--" then
      skip(long(i + 2) or (source:find("\n", i, true) or #source + 1) - 1)
    elseif c == '"' or c == "'" then
      local last = i + 1
      while last <= #source and source:sub(last, last) ~= c do
        last = last + (source:sub(last, last) == "\\" and 2 or 1)
      end
      if armed and not source:match("^%s*%.%.", last + 1) then
        out[#out + 1] = { name = source:sub(i + 1, last - 1), line = line }
      end
      armed = false
      skip(last)
    elseif c == "[" and long(i) then
      armed = false
      skip(long(i))
    elseif c:match("[%a_]") then
      local word = source:match("^[%w_]+", i)
      armed = word == "require"
      skip(i + #word - 1)
    else
      -- between `require` and its name stand only `(` and `,`
      armed = armed and (c == "(" or c == ",")
      skip(i)
    end
  end
  return out
end

---The modules of the engine that its own modules name and the manifest lacks. The manifest is measured, so it holds
---what the probes reached; a module only a rare input asks for is found here, by reading the sources.
---@param sources table<string, string> the source of every packed module, by module name
---@param left_out? table<string, string> `M.LEFT_OUT` when absent
---@return string[] missing one line per module, saying which module asks for it and where
function M.unpacked(sources, left_out)
  left_out = left_out or M.LEFT_OUT
  local callers, names = {}, {}
  for module, source in pairs(sources) do
    for _, req in ipairs(M.requires(source)) do
      local name = req.name
      local ours = name == "docmap" or name:match("^docmap%.") or name:match("^standalone%.")
      if ours and not sources[name] and not left_out[name] then
        if not callers[name] then
          callers[name] = {}
          names[#names + 1] = name
        end
        table.insert(callers[name], ("%s:%d"):format(module, req.line))
      end
    end
  end
  table.sort(names)
  local out = {}
  for _, name in ipairs(names) do
    table.sort(callers[name])
    out[#out + 1] = name .. " (required by " .. table.concat(callers[name], ", ") .. ")"
  end
  return out
end

return M
