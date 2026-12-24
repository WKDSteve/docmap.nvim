---@diagnostic disable: missing-fields
-- TESTS/endpoint_shape_spec.lua — the recorded answer shape of a route held
-- against its handler's declared `@return` type (core/endpoint_coverage.lua
-- `drift`), the `returns` field core/endpoints.lua keeps, and the marker
-- `:DocBrowse Endpoints` shows. runtime-analysis.nvim itself is not needed:
-- a history entry is a plain table with a `shape` field, as its own reader
-- returns it, and the browse view is given a stand-in `history` module.

return function(H)
  local eq, ok = H.eq, H.ok
  local cov = require("docmap.core.endpoint_coverage")

  ---@param spec_returns string?
  ---@return Docmap.EndpointSpec
  local function spec(spec_returns)
    return {
      method = "get",
      path = "/users/:id",
      handler = "getUser",
      line = 1,
      documented = true,
      returns = spec_returns,
    }
  end

  ---@param shape table?
  ---@param status integer?
  ---@return RA.History.Entry
  local function sent(shape, status)
    return { method = "GET", url = "/users/7", status = status or 200, at = 1, shape = shape }
  end

  local function drift(declared, shape, status)
    return cov.drift(spec(declared), { sent(shape, status) })
  end

  -- What the type text says ----------------------------------------------
  do
    local k = cov.declared_kinds("string")
    ok(k and k.string and not k.object, "declared_kinds: a plain kind")
    k = cov.declared_kinds("User[]")
    ok(k and k.array, "declared_kinds: Name[] is an array")
    k = cov.declared_kinds("Promise<number | null>")
    ok(
      k and k.number and k.null,
      "declared_kinds: a Promise is read through, a union keeps every member"
    )
    k = cov.declared_kinds("'a' | 'b'")
    ok(k and k.string and not k.number, "declared_kinds: string literals are strings")
    ok(
      cov.declared_kinds("User") == nil,
      "declared_kinds: a named type cannot be resolved, no claim"
    )
    ok(
      cov.declared_kinds("string | User") == nil,
      "declared_kinds: one unreadable member is no claim at all"
    )
    ok(cov.declared_kinds("any") == nil, "declared_kinds: any says nothing")
    ok(
      cov.declared_kinds("") == nil and cov.declared_kinds(nil) == nil,
      "declared_kinds: nothing declared"
    )
    ok(cov.declared_kinds("void") == nil, "declared_kinds: void alone says nothing about a shape")
    local kinds, keys = cov.declared_kinds("{ id: number, name?: string, tags: string[] }")
    ok(kinds and kinds.object and keys, "declared_kinds: an inline object keeps its keys")
    ok(
      keys and keys.id and not keys.id.optional and keys.name.optional,
      "declared_kinds: required and optional keys"
    )
    ok(keys and keys.tags.kinds.array, "declared_kinds: the kind of a key's value")
    keys = select(2, cov.declared_kinds("{ a: { b: number }, c: string }"))
    ok(
      keys and keys.a and keys.c and keys.a.kinds.object,
      "declared_kinds: a nested object does not split at its own comma"
    )
    keys = select(2, cov.declared_kinds("{ [k: string]: number }"))
    ok(keys == nil, "declared_kinds: an index signature gives no key claim")
  end

  -- Agreement is no finding ----------------------------------------------
  do
    ok(
      drift(
        "{ id: number, name: string }",
        { type = "object", keys = { id = "number", name = "string" } }
      ) == nil,
      "drift: the same object"
    )
    ok(
      drift("User[]", { type = "array", items = "object" }) == nil,
      "drift: an array answers an array"
    )
    ok(drift("string", { type = "string" }) == nil, "drift: a JSON string")
    -- JSON leaves an `undefined` value out, so `x: T | undefined` is as optional as `x?: T`.
    ok(
      drift(
        "{ id: number, note: string | undefined }",
        { type = "object", keys = { id = "number" } }
      ) == nil,
      "drift: a key typed `| undefined` may be missing"
    )
    ok(
      drift("{ id: number, note: string }", { type = "object", keys = { id = "number" } }) ~= nil,
      "drift: a required key that is missing is still a drift"
    )
    ok(drift("string", { content_type = "text/html" }) == nil, "drift: a text answer for a string")
    ok(drift("number | null", { type = "null" }) == nil, "drift: null where null is allowed")
    ok(
      drift("{ id: number }", { type = "object", keys = { id = "number", extra = "string" } })
        == nil,
      "drift: an extra key beyond the declared ones is not a drift"
    )
    ok(
      drift("{ id: number, note?: string }", { type = "object", keys = { id = "number" } }) == nil,
      "drift: an optional key may be missing"
    )
    ok(
      drift("{ id: number }", { type = "object", keys = { id = "null" } }) == nil,
      "drift: a null value passes"
    )
    ok(
      drift("User", { type = "array" }) == nil,
      "drift: a type that cannot be resolved is no claim"
    )
    ok(
      drift("{ id: number, name: string }", { type = "object", keys = { id = "number" }, more = 3 })
        == nil,
      "drift: hidden keys (more) make a missing key unprovable"
    )
    ok(
      drift(
        "{ id: number, name: string }",
        { type = "object", keys = { id = "number" }, opaque = 1 }
      ) == nil,
      "drift: hidden keys (opaque) likewise"
    )
    ok(
      cov.drift(spec(nil), { sent({ type = "array" }) }) == nil,
      "drift: no declared return, no claim"
    )
    ok(
      cov.drift(spec("string"), nil) == nil and cov.drift(spec("string"), {}) == nil,
      "drift: never sent, no claim"
    )
    ok(drift("{ id: number }", nil) == nil, "drift: an answer without a shape, no claim")
  end

  -- Differences -----------------------------------------------------------
  do
    local d = drift("{ id: number }", { type = "array", items = "object" })
    ok(d and d.reasons[1]:find("array", 1, true), "drift: an array where an object is declared")
    eq(d and d.declared, "{ id: number }", "drift: the declared text is carried")
    eq(d and d.recorded, "array<object>", "drift: the recorded shape is carried")

    d = drift("User[]", { type = "object", keys = { id = "number" } })
    ok(d and d.reasons[1]:find("object", 1, true), "drift: an object where an array is declared")
    eq(d and d.recorded, "object{id}", "drift: the recorded keys are named")

    d = drift("{ id: number, name: string }", { type = "object", keys = { id = "number" } })
    ok(d and d.reasons[1]:find("`name`", 1, true), "drift: a declared key the answer lacks")

    d = drift("{ id: number }", { type = "object", keys = { id = "string" } })
    ok(d and d.reasons[1]:find("`id` is a string", 1, true), "drift: a key of another kind")

    d = drift("{ id: number }", { content_type = "text/html" })
    ok(d and d.reasons[1]:find("not JSON", 1, true), "drift: an object declared, text answered")

    d = drift("string", { type = "null" })
    ok(d and d.reasons[1]:find("null", 1, true), "drift: null where it is not declared")

    d = drift("number", { type = "string" })
    ok(d ~= nil, "drift: a string where a number is declared")
  end

  -- Which answer counts ---------------------------------------------------
  do
    local newest_error = sent({ type = "object", keys = { error = "string" } }, 500)
    local older_ok = sent({ type = "array", items = "object" }, 200)
    local newer_ok = sent({ type = "object", keys = { id = "number" } }, 200)
    local errored = { method = "GET", url = "/users/7", note = "cancelled", at = 1 }
    local s = spec("User[]")
    ok(
      cov.drift(s, { newest_error, older_ok }) == nil,
      "drift: an error answer is another shape by design, the newest 2xx counts"
    )
    ok(cov.drift(s, { errored, older_ok }) == nil, "drift: a request without a status is skipped")
    ok(cov.drift(s, { newest_error }) == nil, "drift: only an error answer, no claim")
    ok(
      cov.drift(s, { newer_ok, older_ok }) ~= nil,
      "drift: the newest 2xx wins over an older agreeing one"
    )
  end

  -- The handler's @return reaches the spec --------------------------------
  local ok_js, has_js = pcall(vim.treesitter.language.add, "javascript")
  if not (ok_js and has_js) then
    H.no_parser("javascript", "endpoint shape")
  else
    local js = require("docmap.core.lang.js")
    local file = H.tmpfile(".js")
    local f = assert(io.open(file, "w"))
    f:write(table.concat({
      'const express = require("express");',
      "const app = express();",
      "",
      "/**",
      " * One user.",
      " * @param {object} req the request",
      " * @returns {{ id: number, tags: string[] }} the user",
      " */",
      "function getUser(req, res) { res.json({}); }",
      "",
      "/**",
      " * All users.",
      " * @returns {User[]}",
      " */",
      "function listUsers(req, res) { res.json([]); }",
      "",
      "function bare(req, res) { res.send(1); }",
      "",
      'app.get("/users/:id", getUser);',
      'app.get("/users", listUsers);',
      'app.get("/bare", bare);',
      'app.get("/inline", function(req, res) { res.json({}); });',
    }, "\n"))
    f:close()
    local fns, _, _, _, _, endpoints = js.scan_file(file)
    local by_path = {}
    for _, e in ipairs(endpoints) do
      by_path[e.path] = e
    end
    eq(
      by_path["/users/:id"].returns,
      "{ id: number, tags: string[] }",
      "endpoints: an object type is read to its own closing brace"
    )
    eq(by_path["/users"].returns, "User[]", "endpoints: the return type of a named handler")
    ok(by_path["/bare"].returns == nil, "endpoints: a handler without @return has none")
    ok(by_path["/inline"].returns == nil, "endpoints: an inline handler has none")
    local get_user
    for _, fn in ipairs(fns) do
      if fn.name == "getUser" then
        get_user = fn
      end
    end
    ok(
      get_user
        and get_user.params[1]
        and get_user.params[1].name == "req"
        and get_user.params[1].type == "object",
      "ecma: @param with a plain type still reads"
    )
    os.remove(file)
  end

  -- The Endpoints view shows the marker -----------------------------------
  do
    local ir = {
      order = { "a" },
      nodes = {
        a = {
          id = "a",
          module = "app.routes",
          source = "app/routes.js",
          functions = {},
          endpoints = {
            {
              method = "get",
              path = "/users/:id",
              handler = "getUser",
              line = 10,
              documented = true,
              returns = "{ id: number }",
            },
            {
              method = "get",
              path = "/ok",
              handler = "okay",
              line = 12,
              documented = true,
              returns = "string",
            },
          },
        },
      },
    }
    local history = {
      list = function()
        return {
          {
            method = "GET",
            url = "{{baseUrl}}/users/7",
            status = 200,
            at = 5,
            shape = { type = "array", items = "object" },
          },
          {
            method = "GET",
            url = "/ok",
            status = 200,
            at = 4,
            shape = { content_type = "text/plain" },
          },
        }
      end,
    }
    local view = require("docmap.editor.browse.view")
    local old = package.loaded["runtime-analysis.history"]
    package.loaded["runtime-analysis.history"] = history
    local st = { mode = "endpoints", opts = { root = "/x" } }
    local built, list = pcall(view.entries, ir, st)
    package.loaded["runtime-analysis.history"] = old
    ok(built, "view: the entries are built with a history that carries shapes")
    local drifted, agreed
    for _, e in ipairs(list) do
      if e.spec and e.spec.path == "/users/:id" then
        drifted = e
      elseif e.spec and e.spec.path == "/ok" then
        agreed = e
      end
    end
    ok(drifted and drifted.shape_drift, "view: the route whose answer differs carries the drift")
    ok(drifted and drifted.label:find("≠", 1, true), "view: ... and the marker in its label")
    ok(
      drifted and drifted.detail:find("response shape differs", 1, true),
      "view: ... and the words in its detail"
    )
    ok(
      agreed and not agreed.shape_drift and not agreed.label:find("≠", 1, true),
      "view: a route whose answer agrees has no marker"
    )
    local lines = view.detail(ir, st, drifted)
    local text = table.concat(lines, "\n")
    ok(
      text:find("declared  { id: number }", 1, true)
        and text:find("answered  array<object>", 1, true),
      "view: the detail names both shapes"
    )
  end
end
