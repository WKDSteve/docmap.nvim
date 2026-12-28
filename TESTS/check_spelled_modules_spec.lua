-- TESTS/check_spelled_modules_spec.lua — `unreferenced-module` for modules that
-- are named without a literal `require`, and the JS/TS cases of
-- `undocumented-param` and `dead-function`.
--
-- Counted over 41 plugins before the rule: 907 modules reported, 847 of them
-- in use through a table of names, a computed name or another repository.
-- The other half of each case below is what must still be reported: a rule that
-- silences everything would pass the first half as well.

return function(H)
  local eq = H.eq
  local scan = require("docmap.core.scan")
  local check = require("docmap.core.check")

  ---@param root string
  ---@param rel string
  ---@param lines string[]
  local function write(root, rel, lines)
    local abs = root .. "/" .. rel
    vim.fn.mkdir(vim.fn.fnamemodify(abs, ":h"), "p")
    vim.fn.writefile(lines, abs)
  end

  ---@param root string
  ---@param rel string
  ---@param module_name string
  ---@param code string[]?
  local function module(root, rel, module_name, code)
    local lines = { "---@module '" .. module_name .. "'", "--- A fixture module." }
    vim.list_extend(lines, code or {})
    lines[#lines + 1] = "return {}"
    write(root, rel, lines)
  end

  ---@param root string
  ---@param source string
  ---@param code string
  ---@param key string Which of the finding's params to list.
  ---@param with_specs? boolean Read TESTS first, as `scan_full` does.
  ---@return string
  local function flagged(root, source, code, key, with_specs)
    local opts = { root = root, source = source, lua_root = "lua", extra_checks = {} }
    local out = {}
    local ir = scan.scan(opts)
    if with_specs then
      require("docmap.core.coverage").resolve(ir, opts)
    end
    for _, f in ipairs(check.run(ir, opts)) do
      if f.check == code then
        out[#out + 1] = f.params[key]
      end
    end
    table.sort(out)
    return table.concat(out, " ")
  end

  local a = H.tmpfile("_spelled_modules")
  module(a, "lua/p/init.lua", "p", {
    "local PICKERS = { all = { module = 'p.ui.listed' } }",
    'local lang = require("p.lang." .. name)',
    'local ok, view = pcall(require, "p.view." .. name)',
    'local engine = "p.adapters." .. name',
    'local config = ("p.conf.%s"):format(name)',
    "-- was: 'p.ui.commented'",
    'notify("see p.ui.prose for this")',
    'local key = "p." .. name',
    'local text = "p.ends." or name',
  })
  module(a, "lua/p/ui/listed.lua", "p.ui.listed")
  module(a, "lua/p/ui/commented.lua", "p.ui.commented")
  module(a, "lua/p/ui/prose.lua", "p.ui.prose")
  module(a, "lua/p/ui/selfnamed.lua", "p.ui.selfnamed", { "local SCOPE = 'p.ui.selfnamed'" })
  module(a, "lua/p/lang/de.lua", "p.lang.de")
  module(a, "lua/p/lang/deep/de.lua", "p.lang.deep.de")
  module(a, "lua/p/view/list.lua", "p.view.list")
  module(a, "lua/p/adapters/docker/ps.lua", "p.adapters.docker.ps")
  module(a, "lua/p/conf/one.lua", "p.conf.one")
  module(a, "lua/p/ends/one.lua", "p.ends.one")
  module(a, "lua/telescope/_extensions/p.lua", "telescope._extensions.p")
  module(a, "lua/telescope/_extensions/p/part.lua", "telescope._extensions.p.part")

  eq(
    flagged(a, "lua", "unreferenced-module", "module"),
    table.concat({
      "p", -- with `source = "lua"` the plugin itself is a node like any other
      "p.ends.one", -- a string that ends in a dot and is joined to nothing
      "p.lang.deep.de", -- `require("p.lang." .. name)` reaches one level
      "p.ui.commented",
      "p.ui.prose",
      "p.ui.selfnamed", -- its own name in its own file
      "telescope._extensions.p.part",
    }, " "),
    "spelled: a listed name, a computed one, a format and a telescope extension count as use; nothing else does"
  )

  -- ---------------------------------------------------------------------
  -- TypeScript: the types stand in the signature, `export` in front.
  -- ---------------------------------------------------------------------
  local function has_parser(lang)
    local ran, added = pcall(vim.treesitter.language.add, lang)
    return ran and added == true
  end
  if not has_parser("typescript") then
    H.no_parser("typescript", "undocumented-param and dead-function in JS/TS")
  elseif not has_parser("javascript") then
    H.no_parser("javascript", "undocumented-param and dead-function in JS/TS")
  else
    local b = H.tmpfile("_ts_checks")
    write(b, "src/a.ts", {
      "/** Sets both. */",
      "export function typed(a: string, b: number): void {}",
      "/**",
      " * Sets both.",
      " * @param a The first.",
      " */",
      "export function partial(a: string, b: number): void {}",
      "function priv(): void {}",
      "function listed(): void {}",
      "export const arrow = (): number => 1;",
      "export { listed as other };",
    })
    write(b, "src/b.js", {
      "/** Sets both. */",
      "export function plain(a, b) {}",
    })
    eq(
      flagged(b, "src", "undocumented-param", "fn"),
      "partial plain",
      "params: a typed signature without any @param is documented, a half documented one and plain JS are not"
    )
    eq(
      flagged(b, "src", "dead-function", "fn"),
      "priv",
      "dead: an exported function is not file-local, by keyword or by list; a private one nothing calls still is"
    )
  end

  -- `t["new"]` is an entry of a table, reached through its key.
  local c = H.tmpfile("_dead_entries")
  module(c, "lua/q/init.lua", "q", {
    "local commands = {}",
    'commands["new"] = function() end',
    "local function never() end",
  })
  eq(
    flagged(c, "lua/q", "dead-function", "fn"),
    "never",
    "dead: a table entry is no file-local function, an unused local still is"
  )

  -- ---------------------------------------------------------------------
  -- Hooks for the specs, and parameters named as unused.
  -- ---------------------------------------------------------------------
  local d = H.tmpfile("_hooks")
  write(d, "lua/h/init.lua", {
    "---@module 'h'",
    "--- A fixture module.",
    "local M = {}",
    "---@internal",
    "function M._reset() end",
    "---@internal",
    "function M._forgotten() end",
    "---@internal",
    "function M.collect() end",
    "---@param first string",
    "---@param prev string",
    "---@param last string",
    "---@param old string",
    "function M.continues(_, _prev, last, new) end",
    "return M",
  })
  write(d, "TESTS/h_spec.lua", { 'local h = require("h")', "h._reset()", "h.collect()" })
  eq(
    flagged(d, "lua", "dead-function", "fn", true),
    "M._forgotten M.collect",
    "dead: a hook that a spec calls is used; one that none names is not, nor is a plain name only specs call"
  )
  eq(
    flagged(d, "lua", "param-name-mismatch", "actual"),
    "new",
    "params: `_` and `_name` are the documented parameter, another name is not"
  )
end
