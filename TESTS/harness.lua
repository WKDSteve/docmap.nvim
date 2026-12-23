-- TESTS/harness.lua — tiny assertion helper shared by the spec files.
-- Handed to each spec by testing.nvim (dialect "h", see .testing.lua).

local H = {}

--- Assert equality; raises a descriptive error on mismatch (caught by the runner).
---@param a any # actual
---@param b any # expected
---@param msg string|nil
function H.eq(a, b, msg)
  if a ~= b then
    error(("FAIL %s: expected %s, got %s"):format(msg or "", vim.inspect(b), vim.inspect(a)), 2)
  end
end

--- Assert a truthy value.
---@param v any
---@param msg string|nil
function H.ok(v, msg)
  if not v then
    error(("FAIL %s: expected truthy, got %s"):format(msg or "", vim.inspect(v)), 2)
  end
end

--- A spec cannot check a language because its parser is missing: print the n/a line, or fail where CI has built the
--- parsers (`CI` and `DOCMAP_TS_PARSERS_DIR` are set, scripts/ci-setup.sh), so a grammar that got lost there is red.
---@param lang string The parser that is missing.
---@param what string What is not checked, the start of the n/a line.
---@param env (fun(name: string): string|nil)|nil Default `os.getenv`.
function H.no_parser(lang, what, env)
  env = env or os.getenv
  local ci, dir = env("CI") or "", env("DOCMAP_TS_PARSERS_DIR") or ""
  if ci ~= "" and ci ~= "false" and dir ~= "" then
    error(
      ("FAIL %s: the %s parser is missing, and CI builds it into %s (scripts/ci-setup.sh)"):format(
        what,
        lang,
        dir
      ),
      2
    )
  end
  print(("n/a  %s: %s parser not installed"):format(what, lang))
end

--- Create a fresh temp file path (not created on disk).
---@param suffix string|nil
---@return string
function H.tmpfile(suffix)
  return vim.fn.tempname() .. (suffix or ".tmp")
end

--- Read all lines of a file into an array (empty array if missing).
---@param path string
---@return string[]
function H.read_lines(path)
  local out = {}
  local f = io.open(path, "r")
  if not f then
    return out
  end
  for line in f:lines() do
    out[#out + 1] = line
  end
  f:close()
  return out
end

--- Make `link` lead to the existing path `target`: a symlink, or on Windows a
--- directory junction (`mklink /J`), which needs no privilege.
---
--- A junction is the only kind of link a Windows account without developer mode
--- can make, and it is the kind a Windows repro uses -- so a directory link is
--- made as one there, with the backslash spelling `mklink` insists on. A *file*
--- link on Windows needs the symlink privilege and may not be possible; the
--- caller gets `false` and decides what that means for its case.
---@param target string Existing path the link should lead to.
---@param link string Path of the link to create; its parent must exist.
---@param is_dir boolean
---@return boolean made
---@return string? how `"symlink"` or `"junction"` when made, the error otherwise.
function H.link(target, link, is_dir)
  if vim.fn.has("win32") == 1 and is_dir then
    local out = vim.fn.system({
      "cmd",
      "/C",
      "mklink",
      "/J",
      (link:gsub("/", "\\")),
      (target:gsub("/", "\\")),
    })
    if vim.v.shell_error == 0 then
      return true, "junction"
    end
    return false, vim.trim(out)
  end
  local made, err = vim.uv.fs_symlink(target, link, { dir = is_dir })
  if made then
    return true, "symlink"
  end
  return false, tostring(err)
end

--- `path` spelled the way the engine spells a project root: resolved, so a
--- Windows 8.3 short name (`RUNNER~1`) is long and `/var` on macOS is
--- `/private/var`. `vim.fn.tempname()` gives the unresolved spelling, and the
--- engine resolves the root it is handed (`config.build`); a link whose
--- *absolute* target names the project the other way counts as leading
--- outside it. Use this for the target of a link that is meant to stay inside.
---@param path string An existing path.
---@return string
function H.canonical(path)
  local real = vim.uv.fs_realpath(path)
  return real and (real:gsub("\\", "/")) or path
end

--- Write `lines` to `path`, creating its directory.
---@param path string
---@param lines string[]
function H.write(path, lines)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(lines, path)
end

--- A file's content, or `nil`.
---@param path string
---@return string?
function H.slurp(path)
  local fd = io.open(path, "rb")
  if not fd then
    return nil
  end
  local content = fd:read("*a")
  fd:close()
  return content
end

--- The source text of the page renderer: `render/html.lua` followed by the files its stylesheet and its script
--- live in (`render/html/css.lua`, `render/html/js/*.lua`). The specs that pin what the page's own script says read
--- the text, not the generated page, and the script is no longer in `html.lua` alone.
---@return string
function H.html_source()
  local root = (vim.fn.getcwd():gsub("\\", "/")) .. "/lua/docmap/core/render"
  local parts = { assert(H.slurp(root .. "/html.lua"), "html.lua must be readable") }
  parts[#parts + 1] = assert(H.slurp(root .. "/html/css.lua"), "html/css.lua must be readable")
  local slices = vim.fn.glob(root .. "/html/js/*.lua", false, true)
  table.sort(slices)
  for _, file in ipairs(slices) do
    parts[#parts + 1] = assert(H.slurp(file), file .. " must be readable")
  end
  return table.concat(parts, "\n")
end

--- The catalog runtime of the page and the helpers its slices say texts with (`t`, `fmtNum`, `fmtDay`,
--- `fmtMoment`, `prose`, `bold`, `i18nSpan`), as JavaScript for a spec that evaluates one slice in `node`.
--- English, the way the page opens. `prose` and the rest are taken from the page's own script, so they cannot
--- drift from it; they call `esc`, which the spec defines with its other stubs.
---@return string
function H.page_i18n_js()
  local first = require("docmap.core.render.html.js.01_marks_and_dimming")
  local function fn(name)
    local a = assert(first:find("  function " .. name .. "(", 1, true), "01: function " .. name)
    local b = assert(first:find("\n  }\n", a, true), "01: the end of " .. name)
    return first:sub(a, b + 3)
  end
  return table.concat({
    require("docmap.core.render.html.i18n_js"),
    "var I18N = docmapI18n(" .. vim.json.encode(
      require("docmap.core.i18n").for_page(
        { "page.", "finding.", "report.", "check." },
        { en = true }
      )
    ) .. ");",
    "var appliedLocale = 'en';",
    "function t(key, params){ return I18N.t(key, params); }",
    "function fmtNum(n){ return I18N.number(n); }",
    "function fmtDay(day){ return I18N.date(day); }",
    "function fmtMoment(seconds){ return I18N.dateTime(seconds); }",
    fn("prose"),
    fn("bold"),
    fn("rich"),
    fn("i18nSpan"),
  }, "\n")
end

---@param list any[]
---@return table<any, true>
local function set_of(list)
  local s = {}
  for _, v in ipairs(list) do
    s[v] = true
  end
  return s
end

local MAP_MODES = { "n", "x", "s", "o", "i", "c", "t" }

---The buffer-local mappings of `buf`, as a set of `mode .. " " .. lhs`.
---@param buf integer
---@return table<string, true>
local function buf_keymaps(buf)
  local maps = {}
  for _, mode in ipairs(MAP_MODES) do
    for _, m in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
      maps[mode .. " " .. m.lhs] = true
    end
  end
  return maps
end

--- What a spec may leave behind, taken at its start; hand it to `H.restore`
--- at its end. The specs share one editor (`isolated = "none"`), and the
--- state guard of testing.nvim (`.testing.lua`, `guards.state = "error"`)
--- fails a spec that leaves buffers, windows, tabs, user commands or
--- autocmds behind. `opts.vars` names the `vim.g` keys whose values to take
--- now, so `H.restore` can put them back (the same `opts` it gets).
---@param opts? { vars?: string[] }
---@return table snapshot
function H.snapshot(opts)
  opts = opts or {}
  -- Values are taken key by key: `vim.deepcopy(vim.g)` copies the proxy's
  -- metatable, not its values, so reading the copy later reads the live variable.
  local g = {}
  for _, name in ipairs(opts.vars or {}) do
    g[name] = vim.deepcopy(vim.g[name])
  end
  local autocmds = {}
  for _, a in ipairs(vim.api.nvim_get_autocmds({})) do
    if a.id then
      autocmds[a.id] = true
    end
  end
  local bufs, bufmaps = {}, {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    bufs[buf] = vim.api.nvim_buf_get_name(buf)
    bufmaps[buf] = buf_keymaps(buf)
  end
  return {
    bufs = bufs,
    bufmaps = bufmaps,
    wins = set_of(vim.api.nvim_list_wins()),
    tabs = set_of(vim.api.nvim_list_tabpages()),
    cmds = vim.api.nvim_get_commands({ builtin = false }),
    autocmds = autocmds,
    g = g,
  }
end

--- Wipe every buffer that was not there when `snap` was taken. Unlike
--- `%bwipeout!` this keeps the buffers the spec found, so the editor does not
--- have to make a fresh `[No Name]` buffer (which would outlive the spec).
--- `:edit` reuses an empty `[No Name]` buffer for the file it opens; such a
--- buffer is emptied and loses its name again instead of being wiped.
---@param snap table from `H.snapshot()`
function H.wipe_new(snap)
  for buf, name in pairs(snap.bufs) do
    if vim.api.nvim_buf_is_valid(buf) and name == "" and vim.api.nvim_buf_get_name(buf) ~= "" then
      -- An LSP client attached to the reused buffer (a spec that `:edit`s a file
      -- while the first, empty buffer is current) stays attached and leaves the
      -- buffer-local `K` (hover) mapping Neovim sets on attach. Detaching does
      -- not take `K` back (Neovim 0.12 compares the mapping's callback with
      -- `vim.lsp.buf.hover` itself, but sets a wrapper), so every buffer-local
      -- mapping the buffer did not have at the snapshot is deleted as well.
      for _, client in ipairs(vim.lsp.get_clients({ bufnr = buf })) do
        pcall(vim.lsp.buf_detach_client, buf, client.id)
      end
      local before = snap.bufmaps and snap.bufmaps[buf] or {}
      for _, mode in ipairs(MAP_MODES) do
        for _, m in ipairs(vim.api.nvim_buf_get_keymap(buf, mode)) do
          if not before[mode .. " " .. m.lhs] then
            pcall(vim.api.nvim_buf_del_keymap, buf, mode, m.lhs)
          end
        end
      end
      vim.api.nvim_buf_call(buf, function()
        -- `:0file` keeps the old name as a new (alternate) buffer: wiped below.
        vim.cmd("silent! 0file")
      end)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, {})
      vim.bo[buf].modified = false
      vim.bo[buf].filetype = ""
    end
  end
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if not snap.bufs[buf] and vim.api.nvim_buf_is_valid(buf) then
      pcall(vim.api.nvim_buf_delete, buf, { force = true })
    end
  end
end

--- Put the editor back the way `snap` found it: close the tabs and windows
--- the spec opened, wipe its buffers, delete the user commands it (or a
--- `setup()` it called) defined, and delete its autocmds. Only autocmds in a
--- group whose name starts with one of `opts.groups`, or groupless ones on an
--- event in `opts.events`, are deleted: the editor's own runtime creates
--- autocmds lazily (LSP, filetypes) that must survive for later specs.
--- `opts.vars` names `vim.g` keys to put back; `H.snapshot(opts)` must have
--- taken them (an unset key is unset again).
---@param snap table from `H.snapshot()`
---@param opts? { groups?: string[], events?: string[], vars?: string[] }
function H.restore(snap, opts)
  opts = opts or {}
  for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
    if not snap.tabs[tab] and #vim.api.nvim_list_tabpages() > 1 then
      vim.cmd.tabclose({ args = { vim.api.nvim_tabpage_get_number(tab) }, bang = true })
    end
  end
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if not snap.wins[win] and vim.api.nvim_win_is_valid(win) and #vim.api.nvim_list_wins() > 1 then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end
  H.wipe_new(snap)
  for name in pairs(vim.api.nvim_get_commands({ builtin = false })) do
    if not snap.cmds[name] then
      pcall(vim.api.nvim_del_user_command, name)
    end
  end
  local groups, events = opts.groups or {}, set_of(opts.events or {})
  for _, a in ipairs(vim.api.nvim_get_autocmds({})) do
    if a.id and not snap.autocmds[a.id] then
      local mine = false
      if a.group_name then
        for _, prefix in ipairs(groups) do
          mine = mine or a.group_name:sub(1, #prefix) == prefix
        end
      else
        mine = events[a.event] == true
      end
      if mine then
        pcall(vim.api.nvim_del_autocmd, a.id)
      end
    end
  end
  for _, name in ipairs(opts.vars or {}) do
    vim.g[name] = snap.g[name]
  end
end

--- Point runtime-analysis.nvim's telemetry store at a fresh temp directory
--- until the returned function is called, which restores it and removes the
--- directory. A no-op when runtime-analysis.nvim is not on the rtp.
---
--- The store's default is `stdpath("state")/runtime-analysis.nvim`, which is
--- only a temp directory when the runner sets `XDG_STATE_HOME` to one
--- (`scripts/test.sh` does). Run any other way, a telemetry spec wrote into
--- the developer's real store and the fs guard failed it. `LEGACY_DIRS` is
--- emptied too: the first `paths.dir()` of a process moves data out of the
--- legacy cache folders, and must not move real data into a directory the
--- spec deletes afterwards.
---@return fun() undo
function H.telemetry_store()
  local ok, paths = pcall(require, "runtime-analysis.telemetry.paths")
  if not ok or type(paths) ~= "table" then
    return function() end
  end
  local dir, legacy = paths.DIR, paths.LEGACY_DIRS
  local tmp = (vim.fn.tempname():gsub("\\", "/")) .. "-telemetry-store"
  vim.fn.mkdir(tmp, "p")
  paths.DIR, paths.LEGACY_DIRS = tmp, {}
  return function()
    paths.DIR, paths.LEGACY_DIRS = dir, legacy
    vim.fn.delete(tmp, "rf")
  end
end

--- Run a spec body between `H.snapshot(opts)` and its cleanup, and clean up
--- even when the body raises: a failing spec must not leave its state to the
--- specs after it (they share one editor), where the state guard would blame
--- them. The body's error is raised again after the cleanup.
--- `opts.wipe_only` cleans up with `H.wipe_new` alone (for a spec whose
--- commands and autocmds are meant to outlive it); otherwise `H.restore`.
--- `opts.telemetry_store` points runtime-analysis.nvim's telemetry store at a
--- fresh temp directory for the body (see `H.telemetry_store`).
---@param opts? { groups?: string[], events?: string[], vars?: string[], wipe_only?: boolean, telemetry_store?: boolean }
---@param body fun(snap: table)
function H.with_restore(opts, body)
  opts = opts or {}
  local snap = H.snapshot(opts)
  local undo = opts.telemetry_store and H.telemetry_store() or function() end
  local ok, err = pcall(body, snap)
  undo()
  if opts.wipe_only then
    H.wipe_new(snap)
  else
    H.restore(snap, opts)
  end
  if not ok then
    error(err, 0)
  end
end

return H
