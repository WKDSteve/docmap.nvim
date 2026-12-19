---@module 'docmap.core.endpoint_coverage'
--- The static x runtime join for routes, with `runtime-analysis.nvim`.
--- This tree.s own static analysis
--- (`core/endpoints.lua`) knows every route the source declares;
--- `runtime-analysis.history` knows which ones were actually sent, per
--- project. "Three of your eleven routes have never been exercised" is a
--- real answer neither side can give alone.
---
--- **Soft dependency, same discipline as `telemetry_join.lua`.**
--- `core.soft_require.probe("runtime-analysis.history")` — absent entirely, or
--- nothing was ever sent for this project, is "no data", never treated as
--- "every route is uncovered". Request history (see that module's own
--- doc-comment) is method + url + status + timestamp only — no headers, no
--- body — so this join can only ever say a route *was reached*, never with
--- what.
---
--- **Path matching, "record it, don't guess it".** A declared route path
--- (`/users/:id` — Express/Fastify/Koa/Connect/Restify — or `/users/{id}`
--- — Hapi) is converted to a Lua pattern matching one path segment per
--- param; a recorded URL's own path is extracted the same way regardless
--- of whether it is a real absolute URL, a bare path, or an unresolved
--- `{{var}}`-templated one (`runtime-analysis.env`'s own trap: history
--- records the template, never the resolved value, so `{{baseUrl}}` is a
--- real, expected prefix here — treated the same way a real scheme+host
--- would be, stripped rather than matched against). Optional params
--- (`:id?`), wildcards (`*`) and regex routes are outside what this
--- pattern can express — a route using one of those is simply never
--- matched, not matched wrong.

local M = {}

---Read `root`'s own request history, no live instance or plugin session
---required — the same "works from a fresh `:DocMap check`" shape
---`telemetry_join.load` already has.
---@param root string
---@return RA.History.Entry[]? entries `nil` when `runtime-analysis.nvim`
---is not installed, or nothing was ever sent for this project.
function M.load(root)
  local history = require("docmap.core.soft_require").probe("runtime-analysis.history")
  if not history then
    return nil
  end
  local ok_list, entries = pcall(history.list, { root = root })
  if not ok_list or not entries then
    return nil
  end
  return entries
end

---A URL's own path component — scheme+host, or an unresolved `{{var}}`
---prefix standing in for one, and any query/fragment stripped.
---@param url string
---@return string
function M.path_of(url)
  local rest = url:match("^%b{}(.*)$")
  if not rest then
    rest = url:match("^%a[%w+.%-]*://[^/]*(.*)$")
  end
  rest = rest or url
  rest = rest:match("^([^?#]*)") or rest
  if rest == "" then
    rest = "/"
  end
  return rest
end

---@param route_path string
---@return string lua_pattern
function M.route_pattern(route_path)
  local escaped = route_path:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%1")
  local pattern = escaped:gsub(":[%w_]+", "[^/]+")
  -- `{` and `}` are not Lua pattern metacharacters, so the escape above
  -- above already left them literal — this substitution runs on the
  -- already-escaped string, matching `{name}` verbatim.
  pattern = pattern:gsub("{[%w_]+}", "[^/]+")
  return "^" .. pattern .. "/?$"
end

---Every history entry whose method and path match `spec` — `entries`'
---own newest-first order is preserved.
---@param spec Docmap.EndpointSpec
---@param entries RA.History.Entry[]
---@return RA.History.Entry[]
function M.matches(spec, entries)
  local pattern = M.route_pattern(spec.path)
  local method = spec.method:lower()
  local out = {}
  for _, e in ipairs(entries) do
    if method == "all" or e.method:lower() == method then
      if M.path_of(e.url):match(pattern) then
        out[#out + 1] = e
      end
    end
  end
  return out
end

-- =====================================================================
-- The shape of the answer against the declared `@return`
-- =====================================================================
--
-- `runtime-analysis.history` records, next to the status, the *shape* of
-- each answer: the top-level JSON type and, for an object, the key names
-- with the type of each value (never a value). `core/endpoints.lua` keeps
-- the handler's `@return` type text. This holds the two against each other
-- and says "the answer differs" only when it can be sure.
--
-- **Not a schema validator, and never a stronger finding.** What it can
-- read out of the type text is the top-level kind (`string`, `number`,
-- `boolean`, `null`, array, object, as a union too) and, for an inline
-- object type (`{ id: number, name?: string }`), the key names and the kind
-- of each value. A named type (`User`, `Promise<Reply>`'s `Reply`), a
-- generic, `any` or anything else it cannot read means "no claim": a
-- declared type this module cannot resolve is never a drift. A key the
-- answer has beyond the declared ones is not a drift either (a declared
-- type may be a part); a declared key the answer lacks is, unless the
-- recorded shape hides keys (`more`/`opaque`). A null value always passes.
-- Only the newest successful (2xx) answer that carries a shape counts: an
-- error answer is another shape by design. The result is shown in
-- `:DocBrowse Endpoints` and never raises the severity of a check.

---Split `text` at `sep` where it is not inside `()`, `[]`, `{}`, `<>` or a
---string.
---@param text string
---@param seps table<string, true>
---@return string[]
local function split_top(text, seps)
  local out, depth, quote, from = {}, 0, nil, 1
  local i = 1
  while i <= #text do
    local c = text:sub(i, i)
    if quote then
      if c == "\\" then
        i = i + 1
      elseif c == quote then
        quote = nil
      end
    elseif c == "'" or c == '"' or c == "`" then
      quote = c
    elseif c == "(" or c == "[" or c == "{" or c == "<" then
      depth = depth + 1
    elseif c == ")" or c == "]" or c == "}" then
      depth = depth - 1
    elseif c == ">" and text:sub(i - 1, i - 1) ~= "=" then
      depth = depth - 1
    elseif depth == 0 and seps[c] then
      out[#out + 1] = vim.trim(text:sub(from, i - 1))
      from = i + 1
    end
    i = i + 1
  end
  out[#out + 1] = vim.trim(text:sub(from))
  return out
end

---The text inside one outer pair of `open`..`close` at the start and end of
---`text`, or nil.
---@param text string
---@param open string
---@param close string
---@return string?
local function unwrap(text, open, close)
  if text:sub(1, 1) ~= open or text:sub(-1) ~= close then
    return nil
  end
  local parts = split_top(text, { [","] = true })
  -- one pair spanning the whole text: the split sees no top-level comma and
  -- the inner text balances
  local inner = text:sub(2, -2)
  local depth = 0
  for ch in inner:gmatch(".") do
    if ch == open then
      depth = depth + 1
    elseif ch == close then
      depth = depth - 1
      if depth < 0 then
        return nil
      end
    end
  end
  if depth ~= 0 or #parts == 0 then
    return nil
  end
  return inner
end

---The kinds a declared type text allows, as a set of `string`, `number`,
---`boolean`, `null`, `array`, `object`; plus the declared keys of a single
---inline object type. `nil` when any member cannot be read.
---@param text string?
---@return table<string, true>? kinds
---@return table<string, { kinds: table<string, true>?, optional: boolean }>? keys
function M.declared_kinds(text)
  if type(text) ~= "string" then
    return nil
  end
  text = vim.trim(text)
  local inner = text:match("^Promise<(.*)>$")
  if inner then
    text = vim.trim(inner)
  end
  if text == "" then
    return nil
  end
  local kinds, members, keys = {}, split_top(text, { ["|"] = true }), nil
  for _, m in ipairs(members) do
    local low = m:lower()
    if m == "" then
      -- a leading `|` of a multi-line union
    elseif low == "null" then
      kinds.null = true
    elseif low == "undefined" or low == "void" then
      -- no body at all: says nothing about the shape of one
    elseif low == "string" or m:match("^['\"`]") then
      kinds.string = true
    elseif low == "number" or low == "bigint" or m:match("^%-?%d") then
      kinds.number = true
    elseif low == "boolean" or low == "true" or low == "false" then
      kinds.boolean = true
    elseif
      m:match("%[%]$")
      or m:match("^Array<")
      or m:match("^ReadonlyArray<")
      or m:sub(1, 1) == "["
    then
      kinds.array = true
    elseif m:sub(1, 1) == "{" then
      kinds.object = true
      local body = unwrap(m, "{", "}")
      if body and #members == 1 then
        keys = {}
        for _, field in ipairs(split_top(body, { [","] = true, [";"] = true })) do
          if field ~= "" then
            local name, opt, typ = field:match("^([%a_$][%w_$]*)(%??)%s*:%s*(.+)$")
            if not name then
              keys = nil
              break
            end
            -- `id: string | undefined` is as optional as `id?: string`: JSON leaves an undefined value out.
            local optional = opt == "?"
            for _, member in ipairs(split_top(typ, { ["|"] = true })) do
              optional = optional or member:lower() == "undefined"
            end
            keys[name] = { kinds = M.declared_kinds(typ), optional = optional }
          end
        end
      end
    elseif m == "object" or m:match("^Record<") then
      kinds.object = true
    else
      return nil
    end
  end
  if next(kinds) == nil then
    return nil
  end
  return kinds, keys
end

---A short text for a recorded shape: `object{id,name}`, `array<object>`,
---`text/html`.
---@param shape table
---@return string
function M.shape_text(shape)
  if shape.type == "object" then
    local names = vim.tbl_keys(shape.keys or {})
    table.sort(names)
    if shape.more then
      names[#names + 1] = "+" .. shape.more
    end
    if shape.opaque then
      names[#names + 1] = "+" .. shape.opaque .. " opaque"
    end
    return "object{" .. table.concat(names, ",") .. "}"
  elseif shape.type == "array" then
    return "array<" .. (shape.items or "empty") .. ">"
  end
  return shape.type or shape.content_type or "-"
end

---The newest successful answer with a shape among `sends` (newest first).
---@param sends RA.History.Entry[]
---@return table? shape
function M.latest_shape(sends)
  for _, e in ipairs(sends or {}) do
    if type(e.shape) == "table" and e.status and e.status >= 200 and e.status < 300 then
      return e.shape
    end
  end
  return nil
end

---Hold the recorded answer shape of a route against its handler's declared
---`@return` type.
---@param spec Docmap.EndpointSpec
---@param sends RA.History.Entry[]? The matches of `M.matches(spec, entries)`.
---@return { declared: string, recorded: string, reasons: string[] }? drift `nil` when the two agree, or when either side cannot say.
function M.drift(spec, sends)
  local shape = sends and M.latest_shape(sends)
  if not shape or not spec.returns then
    return nil
  end
  local kinds, keys = M.declared_kinds(spec.returns)
  if not kinds then
    return nil
  end
  local reasons = {}
  if shape.type then
    if not kinds[shape.type] and shape.type ~= "null" then
      reasons[#reasons + 1] = ("answered a%s %s"):format(
        shape.type == "array" and "n" or "",
        shape.type
      )
    elseif shape.type == "null" and not kinds.null then
      reasons[#reasons + 1] = "answered null"
    end
    if shape.type == "object" and keys and not shape.more and not shape.opaque then
      local names = vim.tbl_keys(keys)
      table.sort(names)
      for _, name in ipairs(names) do
        local declared, got = keys[name], (shape.keys or {})[name]
        if got == nil then
          if not declared.optional then
            reasons[#reasons + 1] = ("no key `%s`"):format(name)
          end
        elseif declared.kinds and not declared.kinds[got] and got ~= "null" then
          reasons[#reasons + 1] = ("`%s` is a %s"):format(name, got)
        end
      end
    end
  elseif (kinds.object or kinds.array) and not kinds.string and shape.content_type then
    reasons[#reasons + 1] = ("answered %s, not JSON"):format(shape.content_type)
  end
  if #reasons == 0 then
    return nil
  end
  return { declared = spec.returns, recorded = M.shape_text(shape), reasons = reasons }
end

return M
