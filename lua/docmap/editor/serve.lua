---@module 'docmap.editor.serve'
--- A minimal HTTP server for the generated map, so the History tab can load
--- commit data on demand instead of having it baked in.
---
--- ## Why this exists at all
---
--- docmap's whole self-image up to here was "produces files, has no runtime".
--- This breaks that deliberately, for a reason that is not a preference:
--- a page opened as `file://` gets an **opaque origin** in Chrome and Firefox,
--- and `fetch()` refuses the `file:` scheme for CORS requests outright
--- (Firefox additionally isolates file origins via `privacy.file_unique_origin`
--- since FF68). `:DocMap open` opens exactly that way. So "load it when the
--- user clicks" cannot mean "read a neighbouring file" — it has to mean a
--- server, where the origin is ordinary `http://127.0.0.1:PORT` and the other
--- end can call `git` directly.
---
--- What that buys is laziness. Analysing one historical commit costs ~0.3s
--- (two `git show` reads of the committed artifact plus the pure analysis);
--- precomputing all ~90 of this repo's commits would cost 25-50s and be stale
--- the moment anything is committed. On demand, it is 0.3s per commit the
--- reader actually opens, and never stale, because git is asked at request
--- time.
---
--- ## Security posture
---
--- Small surface, but a real one -- a socket and a subprocess. The transport (loopback bind, whitelist routes,
--- `Host` check against DNS rebinding, bounded input, teardown on `VimLeavePre`, handlers on the main loop where
--- `vim.system():wait()` is allowed) is `lib.nvim.net.server`; this file only declares the routes. What stays
--- here is what is docmap's own:
---
--- 1. **Validate every `<sha>` against `^[0-9a-f]{7,40}$` before it reaches git** (`core/api.lua`). Without that,
---    a request path is argument injection into a subprocess. The check is a whitelist, not an escape.
--- 2. **No path parameter can leave `out_dir`.** Static serving takes a bare filename, and anything containing a
---    separator or a dot-dot is rejected before it becomes a path.
--- 3. **No file is served through a link that leaves the project.** The served directory is the repository's to
---    name, so `out_dir` or a file in it can be a link to somebody else's file; the read goes through
---    `core/safe_fs.lua`, which follows only links that stay inside.

local exit_code = require("docmap.core.exit_code")
local git_read = require("docmap.core.git_read")

local M = {}

---Shared with `init.lua`'s `write_artifacts` (SEC-42) — see that module for
---the whitelist. Required once at module load, not per request: it is a pure
---function with no requires of its own, so there is no circularity risk in
---hoisting it above the lazy, handler-local requires (`core/api`) elsewhere
---in this file.
local safe_out_dir = require("docmap.core.safe_out_dir")
local safe_fs = require("docmap.core.safe_fs")

---The single running server, if any. Module-level state, which this file is the only owner of -- the
---alternative (a handle the caller stores) would put lifecycle management on every call site for a thing there
---is only ever one of per editor session.
---@type { handle: Lib.Net.Server.Handle, port: integer, cfg: table, token: table }|nil
local current = nil

---Two paths name the same repository when they normalise the same.
---
---Separator and trailing-slash only. Not `fs.canonicalize`: comparing a
---running server's root against the one just resolved must not touch the
---filesystem — the old root may have been renamed or unmounted since, and a
---comparison that can fail is worse than one that is merely textual.
---@param p string?
---@return string
local function normalize_root(p)
  return (tostring(p or ""):gsub("\\", "/"):gsub("/+$", ""))
end

---An error as a route handler answers it: status, content type, body.
---@param code integer
---@param message string
---@return integer code
---@return string content_type
---@return string body
local function error_answer(code, message)
  return code, "application/json", vim.json.encode({ error = message })
end

---Run git in the repo and return stdout, or nil plus stderr.
---
---Inside a request's coroutine (`run_request`) it does not wait: it hands the driver a function that starts git with
---a callback and yields until that callback resumes it, so the editor keeps running while git does. `core/api.lua`
---stays synchronous code and never learns the difference. Anywhere it cannot yield (no coroutine, or one entered
---through a C call) it falls back to `:wait()`, which is only ever reached from a `vim.schedule`d handler -- `:wait()`
---is `vim.wait` underneath and would fail in the libuv callback the request arrives on.
---@param cfg table
---@param args string[]
---@return string|nil stdout
---@return string|nil err
local function git(cfg, args)
  local cmd = git_read.cmd(args, cfg.root)
  local sys_opts = { cwd = cfg.root, text = true }
  local co, is_main = coroutine.running()
  local yieldable = co ~= nil and not is_main
  -- LuaJIT 2.1 has it (a 5.3 extension); false inside a coroutine entered through a C call, where a yield throws.
  local isyieldable = rawget(coroutine, "isyieldable")
  if yieldable and isyieldable then
    yieldable = isyieldable()
  end
  local proc
  if yieldable then
    proc = coroutine.yield(function(resume)
      local started, err = pcall(vim.system, cmd, sys_opts, function(done)
        vim.schedule(function()
          resume(done)
        end)
      end)
      if not started then
        vim.schedule(function()
          resume({ code = -1, stderr = tostring(err) })
        end)
      end
    end)
  else
    proc = vim.system(cmd, sys_opts):wait()
  end
  if exit_code(proc) ~= 0 then
    return nil, vim.trim(proc.stderr or "git failed")
  end
  return proc.stdout or ""
end

---Drive one asynchronous request: `fn` runs in a coroutine, every `git` call in it yields a starter, and the answer
---(`fn`'s three return values, or a 500 for a throw) goes to `respond`. Once `alive()` is false -- the server was
---stopped or replaced while git ran -- a late git result is dropped and nothing further is started for this request.
---@param fn fun(): integer, string, string
---@param respond fun(code: integer, ctype: string?, body: string?)
---@param alive fun(): boolean
local function run_request(fn, respond, alive)
  local co = coroutine.create(fn)
  local function step(...)
    if not alive() then
      return
    end
    local ok, a, b, c = coroutine.resume(co, ...)
    if not ok then
      return respond(error_answer(500, tostring(a)))
    end
    if coroutine.status(co) == "dead" then
      return respond(a, b, c)
    end
    if type(a) ~= "function" then
      return respond(error_answer(500, "request yielded no git starter"))
    end
    a(step)
  end
  step()
end

-- Moved to `core/api.lua`, which now owns every git-backed route and needs
-- the same validation the standalone build's own `--api=commit/<sha>`
-- parsing does. Re-exported under its old name: `TESTS/docmap_spec.lua`
-- calls `serve.safe_sha` directly, and there is no reason to make that
-- test reach into a different module for a property this one still
-- enforces before any request reaches `core.api.answer`.
M.safe_sha = require("docmap.core.api").safe_sha

---The one optional parameter of an `/api/` request, decoded, out of its raw
---query string: `snapshot=` (telemetry/loaded), `n=` (commits) or `select=`
---(`rules/run`, the name the standalone build's `--select=` uses). No route
---reads more than one of them, so whichever is present is the parameter and
---no per-route branch is needed; each route's own doc comment says what it
---reads `param` as. Exported for the reason `safe_sha` is: a query parsed
---only behind a socket does not get tested.
---@param query string|nil Raw query string, `?`-prefixed.
---@return string|nil
function M.api_param(query)
  local raw = query
    and (
      query:match("[?&]snapshot=([^&]+)")
      or query:match("[?&]n=([^&]+)")
      or query:match("[?&]select=([^&]+)")
    )
  return require("docmap.core.api").decode_param(raw)
end

---Answer one `core.api` route as JSON.
---
---Every data route is thin on purpose: their bodies moved to `core/api.lua` so the standalone build can answer
---the identical questions for `docmap-desktop`'s own host, and two hosts computing the same join separately is
---exactly how they would come to disagree. What stays here is what is genuinely this transport's: the status
---code, the encoding, and the one thing only Neovim can supply -- `git` via `vim.system`.
---@param name string A `core.api` route name, or `commit/<sha>`.
---@param cfg table
---@param param string|nil The decoded optional parameter (`snapshot`, `n` or `select`).
---@return integer code
---@return string content_type
---@return string body
local function api_answer(name, cfg, param)
  local api = require("docmap.core.api")
  -- The routes that write into the project are not offered here, by any method: this server answers whatever can
  -- reach loopback, a page in the browser included, and the editor has `:Rules` for the same two writes. Answered
  -- like a route that does not exist, so a caller learns nothing it could act on.
  -- `rules/attach` (`api.NOT_SERVED`) the same way: it reads any file a request may carry.
  if api.WRITES[name] or api.NOT_SERVED[name] then
    return error_answer(404, "no such endpoint")
  end
  cfg.git = cfg.git or git
  local result, err = api.answer(name, cfg, param)
  if not result then
    return error_answer(404, err or "no such endpoint")
  end
  return 200, "application/json", vim.json.encode(result)
end

---The optional parameter of an `/api/` request out of the server's already decoded query table: whichever of the
---three keys is present (no route reads more than one).
---@param query table<string, string>
---@return string|nil
local function query_param(query)
  local v = query.snapshot or query.n or query.select
  return (v ~= nil and v ~= "") and v or nil
end

---Accept a request path only if it is a bare filename inside `out_dir`.
---
---An empty path means `index.html`; anything containing a separator or a `..`
---segment is refused, so this route cannot be walked out of the served
---directory. The caller has already applied its own contract — this is checked
---again here rather than trusted, because it is the whole security property of
---the route.
---
---Exported for the same reason `safe_sha` is: a security property that cannot
---be tested without opening a socket does not get tested.
---@param name string Path segment from the request line, without the leading "/".
---@return string|nil filename Safe bare filename, or nil if refused.
function M.safe_static_name(name)
  if type(name) ~= "string" then
    return nil
  end
  if name == "" then
    return "index.html"
  end
  if name:find("[/\\]") or name:find("%.%.") then
    return nil
  end
  return name
end

---What the static route answers for one request path: a file out of `out_dir`.
---
---`cfg.out_dir` is the same repository-controlled value `init.lua`'s
---`write_artifacts` guards against (SEC-42) — `config/file.lua`'s
---`REPO_KEYS.out_dir` lets a cloned tree's own `.docmap.json` set it. Left
---unchecked, a value like `"../../../.."` would make this route answer
---requests out of a directory outside `cfg.root` instead of the generated
---map, the read-side twin of the write-side bug `safe_out_dir` closes.
---
---Trusts `cfg.out_dir` rather than re-validating it per request: `M.start`
---already ran it through the same whitelist once and normalized it in place
---before this route could ever be reached, so re-checking it here on every
---static request would only repeat a settled answer at the cost of a regex
---pass per request.
---
---The string is only half of it: `out_dir`, or a file in it, can also be a
---link, and a plain `io.open` would hand out whatever the link leads to --
---`docs/map/key` pointing at a private key, say, read by the page the same
---directory ships. The read goes through `core/safe_fs.lua`, which follows a
---link only while it stays inside the project. A refused one is answered like
---a missing file (404), with the reason and without the link's target.
---
---Separate from the socket for the reason `safe_sha` is exported: a rule that
---cannot be tested without opening a socket does not get tested.
---@param cfg table
---@param name string
---@return integer code
---@return string content_type
---@return string body
function M.static_answer(cfg, name)
  local safe = M.safe_static_name(name)
  if not safe then
    return error_answer(400, "bad path")
  end

  local root = normalize_root(cfg.root)
  local body, kind, why = safe_fs.read(root, ("%s/%s/%s"):format(root, cfg.out_dir, safe))
  if kind == "refused" then
    return error_answer(404, ("not served: %s, %s"):format(safe, tostring(why)))
  end
  if not body then
    return error_answer(404, "not found: " .. safe)
  end

  local ext = safe:match("%.(%w+)$") or ""
  local ctype = ({
    html = "text/html; charset=utf-8",
    json = "application/json",
    svg = "image/svg+xml",
    md = "text/plain; charset=utf-8",
    css = "text/css",
    js = "text/javascript",
  })[ext] or "application/octet-stream"

  return 200, ctype, body
end

---@return boolean
function M.is_running()
  return current ~= nil
end

---@return { port: integer, url: string, root: string }|nil
function M.info()
  if not current then
    return nil
  end
  return {
    port = current.port,
    url = ("http://127.0.0.1:%d/"):format(current.port),
    -- Which tree it answers for. Callers need this to say so, and `start`
    -- needs it to notice that the answer has gone stale.
    root = current.cfg and current.cfg.root or "",
  }
end

---Start the server. Idempotent: an already-running server is returned as is
---rather than replaced, so a second `:DocMap serve` does not silently orphan
---the first socket.
---@param cfg table A resolved `Docmap.Opts`.
---@return string|nil url
---@return string|nil err
function M.start(cfg)
  -- A running server answers for the tree it was started with, and for no
  -- other. Returning its URL for a *different* repository is the same defect
  -- `bindings/usrcmds/init.lua`'s `buffer_root` documents for `:DocMap`
  -- itself: "which project am I looking at" answered once, then silently
  -- wrong from the second invocation on.
  --
  -- Here it was worse than silent, because it looked like a bug in the map.
  -- Start the server in repository A, run `:DocMap serve` again from
  -- repository B, and the notification says "already running at
  -- http://127.0.0.1:PORT" — an URL that serves A. If A has no `docs/map`
  -- yet, opening it answers `{"error":"not found: index.html"}`, which reads
  -- as "the map is broken" rather than "you are looking at the wrong tree".
  --
  -- So: same root, same server; different root, restart on the new one. The
  -- caller is told which of the two happened so the message can name the
  -- repository, the way every other report in this plugin does.
  if current then
    local same = normalize_root(current.cfg and current.cfg.root) == normalize_root(cfg.root)
    if same then
      return M.info().url
    end
    M.stop()
  end

  -- Validated once here, not per request: `cfg.out_dir` cannot change for the
  -- life of a running server, so re-running the whitelist on every single
  -- static request only pays its cost again for the same answer. Failing
  -- fast here also beats the alternative — a server that "starts" fine and
  -- then answers every request with a 500, which reads as broken rather than
  -- as the misconfigured `out_dir` it actually is. Normalizes `cfg.out_dir`
  -- in place so `route_static` can read it directly: `respond_api` below
  -- already caches `cfg.git` onto this same table for the same reason, this
  -- is this server's own config, not caller-owned state read again elsewhere.
  local out_dir = safe_out_dir(cfg.out_dir)
  if not out_dir then
    return nil, ("out_dir is not a safe relative path: %s"):format(tostring(cfg.out_dir))
  end
  cfg.out_dir = out_dir

  -- `opts.serve_port` overrides the OS-assigned port for the one case the default cannot serve: a URL that has
  -- to survive a restart, because it is bookmarked or written into another tool's configuration. A fixed port can
  -- be taken, and then the bind fails and says so -- which is the correct outcome, and better than silently landing
  -- somewhere else than the URL the reader already saved.
  local port_wanted = tonumber(cfg and cfg.serve_port) or 0
  if port_wanted < 0 or port_wanted > 65535 or port_wanted % 1 ~= 0 then
    return nil, ("serve_port is not a port number: %s"):format(tostring(cfg.serve_port))
  end

  local function plain(v)
    return type(v) == "string" and #v <= 512 and not v:find("%c")
  end
  local query = { snapshot = plain, n = plain, select = plain }

  -- This start's own identity: a request still running git when the server is stopped or replaced drops its late
  -- answer instead of resuming against a config that is no longer served.
  local token = {}
  local function alive()
    return current ~= nil and current.token == token
  end

  local handle, serr = require("lib.nvim.net.server").start({
    name = "docmap",
    port = port_wanted ~= 0 and port_wanted or nil,
    routes = {
      -- "Is a docmap server behind this origin?" -- the one question the page could not answer, and the reason
      -- a *published* copy of the map showed the wrong error. Deliberately trivial: this server binds 127.0.0.1
      -- only, so answering "yes, I am a docmap server" tells a caller nothing it could not already tell by
      -- fetching any other endpoint.
      {
        path = "/api/ping",
        handler = function()
          return 200, "application/json", vim.json.encode({ docmap = true })
        end,
      },
      -- `rules/validate` takes the model's answer as the request body. A GET query is no place for a whole answer, so
      -- this is the one POST route; it comes before the general api route (which answers GET only). It only checks the
      -- answer against the tree and answers a proposal: nothing is written, nothing runs. The body is bounded by the
      -- server (1 MiB, the same limit `rules_api` applies to an answer file) and is required.
      {
        path = "/api/rules/validate",
        method = "POST",
        query = { select = plain },
        body = true,
        body_required = true,
        async = true,
        handler = function(req, respond)
          local with_answer = vim.tbl_extend("force", {}, cfg, { rules_answer = req.body })
          run_request(function()
            return api_answer("rules/validate", with_answer, query_param(req.query))
          end, respond, alive)
        end,
      },
      -- Every route `core/api.lua` owns, dispatched by name: the set is data on that module, so a route added
      -- there reaches this host and the standalone one without either being told. `commit/<sha>` is not a fixed
      -- key there -- `core.api` itself recognises and validates that shape, so anything under `/api/` is handed
      -- to it and `core.api` says no rather than this re-deciding the shape.
      --
      -- Asynchronous, like the validate route: `/api/commits` (`git log`), `/api/commit/<sha>` (three `git show`)
      -- and the rest of the git-backed routes run their git without the editor waiting for it (`run_request`).
      {
        pattern = "^/api/(.+)$",
        captures = { plain },
        query = query,
        async = true,
        handler = function(req, respond)
          run_request(function()
            return api_answer(req.params[1], cfg, query_param(req.query))
          end, respond, alive)
        end,
      },
      -- Everything else is a bare filename in `out_dir` (the empty one is `index.html`).
      --
      -- `?theme=` is the page's own way to be told its theme from outside (the script in `<head>` of
      -- `render/html.lua`), so the route has to let it through: the server refuses every query key a route does not
      -- declare, and `/?theme=light` was a 400. The page only reads `light` and `dark`; `system` is its third
      -- state (follow the OS) and is accepted for that reason.
      --
      -- `?lang=` and `?i18n=debug` are the page's other two (`docs/i18n.md`, "The generated page"): the
      -- interface language a host asks for, and the marks on texts that fell back to English. `lang` is let
      -- through as anything shaped like a language tag; which tags mean a shipped locale is the page's to say,
      -- and one that means none reads English there. Nothing else is accepted.
      {
        pattern = "^/([^/]*)$",
        captures = {
          function(v)
            return M.safe_static_name(v) ~= nil
          end,
        },
        query = {
          theme = function(v)
            return v == "light" or v == "dark" or v == "system"
          end,
          lang = function(v)
            return #v <= 35 and v:match("^%a[%w_.@-]*$") ~= nil
          end,
          i18n = function(v)
            return v == "debug"
          end,
        },
        handler = function(req)
          return M.static_answer(cfg, req.params[1])
        end,
      },
    },
  })
  if not handle then
    return nil,
      ("bind failed%s: %s"):format(
        port_wanted ~= 0 and (" on port " .. port_wanted) or "",
        tostring(serr)
      )
  end

  current = { handle = handle, port = handle.port, cfg = cfg, token = token }
  return M.info().url
end

---Stop the server. Idempotent -- stopping twice, or when none ever ran, is a no-op rather than an error. The
---`VimLeavePre` teardown is `lib.nvim.net.server`'s.
---@return boolean stopped True when a server was actually running.
function M.stop()
  if not current then
    return false
  end
  local c = current
  current = nil
  c.handle.stop()
  return true
end

return M
