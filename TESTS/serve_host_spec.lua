-- TESTS/serve_host_spec.lua — the host of TESTS/sheets/history-tab-served.sheet.lua answers from a real git.
-- @cache-inputs TESTS/serve_host.lua TESTS/fixtures/maps_page/ lua/docmap/
--
-- The sheet itself needs a browser (node and playwright-core: n/a without them). Its host does not: TESTS/serve_host.lua
-- is started here as the app `serve-host` is (`nvim --headless -u NONE -l TESTS/serve_host.lua <dir> 0`), its first
-- stdout line is the URL, and `/api/commits` of it must list the two commits that the host's own `git log` has, with
-- no git stood in for. The request is a plain HTTP/1.0 GET over libuv on the loopback: no process, so no guard to
-- open for one.

return function(H)
  local ok, eq = H.ok, H.eq
  if vim.fn.executable("git") == 0 then
    return
  end

  ---GET `url` (an `http://host:port/path` on the loopback) and return the body, or nil plus the reason.
  ---@param url string
  ---@return string? body
  ---@return string? err
  local function get(url)
    local host, port, path = url:match("^http://([^:/]+):(%d+)(/.*)$")
    if not host then
      return nil, "not a URL: " .. url
    end
    local tcp = assert(vim.uv.new_tcp())
    local chunks, failed, done = {}, nil, false
    tcp:connect(host, tonumber(port), function(err)
      if err then
        failed, done = err, true
        return
      end
      tcp:write(("GET %s HTTP/1.0\r\nHost: %s:%s\r\n\r\n"):format(path, host, port))
      tcp:read_start(function(rerr, data)
        if rerr then
          failed, done = rerr, true
        elseif data then
          chunks[#chunks + 1] = data
        else
          done = true
        end
      end)
    end)
    vim.wait(20000, function()
      return done
    end, 20)
    tcp:close()
    if failed or not done then
      return nil, failed or "timeout"
    end
    local raw = table.concat(chunks)
    return raw:match("\r\n\r\n(.*)$") or "", nil
  end

  local root = vim.fs.normalize(vim.fn.getcwd())
  local dir = vim.fs.normalize(vim.fn.tempname()) .. "-serve-host"
  vim.fn.mkdir(dir, "p")

  local env = {
    DOCMAP_SHAPE_HOST_RTP = vim.o.runtimepath,
  }
  local out = {}
  local proc = vim.system(
    { vim.v.progpath, "--headless", "-u", "NONE", "-l", root .. "/TESTS/serve_host.lua", dir, "0" },
    {
      cwd = root,
      env = env,
      text = true,
      stdout = function(_, data)
        if data then
          out[#out + 1] = data
        end
      end,
    }
  )

  local started = vim.wait(30000, function()
    return table.concat(out):find("\n", 1, true) ~= nil
  end, 100)
  local url = vim.trim(table.concat(out):match("^[^\n]*") or "")
  ok(
    started and url:find("^http://") ~= nil,
    "serve host: the first stdout line is the URL (got " .. url .. ")"
  )

  if url:find("^http://") then
    local body, err = get(url .. "api/commits?n=10")
    ok(body ~= nil, "serve host: /api/commits answers (" .. tostring(err) .. ")")
    local ok_json, doc = pcall(vim.json.decode, body or "")
    ok(ok_json and doc.available == true, "serve host: git is available to the host")
    local subjects = {}
    for _, c in ipairs(ok_json and doc.commits or {}) do
      subjects[#subjects + 1] = c.subject
    end
    eq(
      table.concat(subjects, "|"),
      "second: the generated map|first: the sources of the fixture",
      "serve host: the commits are those of the repository, newest first"
    )

    local real = vim.system({ "git", "-C", dir, "log", "--format=%s" }, { text = true }):wait(10000)
    eq(
      table.concat(vim.split(vim.trim(real.stdout or ""), "\n", { plain = true }), "|"),
      table.concat(subjects, "|"),
      "serve host: ...which is what a real `git log` in the host dir says"
    )
  end

  proc:kill(15)
  pcall(proc.wait, proc, 5000)
  vim.fn.delete(dir, "rf")
end
