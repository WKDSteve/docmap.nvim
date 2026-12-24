-- TESTS/health_lua_parser_spec.lua — `:checkhealth docmap` says so when the Lua parser is missing.
--
-- `vim.treesitter.language.add` answers nil then instead of raising, and the report said "ok".

return function(H)
  local i18n = require("docmap.core.i18n")

  ---The kinds of the reported lines that carry one of the two messages about the parser.
  ---@return string
  local function reported()
    local kinds = {}
    local function sink(kind)
      return function(message)
        if message == i18n.t("health.parser.ok") or message == i18n.t("health.parser.missing") then
          kinds[#kinds + 1] = kind
        end
      end
    end
    local saved_health, saved_module = rawget(vim, "health"), package.loaded["docmap.editor.health"]
    local saved_deps = package.loaded["lib.nvim.deps.health"]
    vim.health = {
      start = sink("start"),
      ok = sink("ok"),
      warn = sink("warn"),
      error = sink("error"),
      info = sink("info"),
    }
    package.loaded["docmap.editor.health"] = nil
    package.loaded["lib.nvim.deps.health"] = { report_for = function() end }
    local ran, failure = pcall(function()
      require("docmap.editor.health").check()
    end)
    vim.health = saved_health
    package.loaded["docmap.editor.health"] = saved_module
    package.loaded["lib.nvim.deps.health"] = saved_deps
    if not ran then
      error(failure, 0)
    end
    return table.concat(kinds, ",")
  end

  H.eq(reported(), "ok", "health_lua_parser: the bundled parser")

  -- What Neovim does without a parser: one function answers nil, the other raises.
  local add, get = vim.treesitter.language.add, vim.treesitter.get_string_parser
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.treesitter.language.add = function()
    return nil, "no parser"
  end
  ---@diagnostic disable-next-line: duplicate-set-field
  vim.treesitter.get_string_parser = function()
    error("no parser")
  end
  local ran, kinds = pcall(reported)
  vim.treesitter.language.add, vim.treesitter.get_string_parser = add, get
  H.eq(ran, true, "health_lua_parser: the report finishes: " .. tostring(kinds))
  H.eq(kinds, "error", "health_lua_parser: a missing parser")
end
