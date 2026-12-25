-- TESTS/health_optional_spec.lua — `:checkhealth docmap` names hover.nvim and mdview.nvim, whose absence
-- switches a function off without a word.

return function(H)
  local i18n = require("docmap.core.i18n")
  local MODULES = { "hover.registry", "mdview.core.state" }

  ---@param present boolean
  ---@param unloaded? boolean lazy.nvim lists both plugins and has loaded neither
  ---@return table<string, string> kinds message -> report kind
  ---@return integer asked how often one of the modules was loaded
  local function reported(present, unloaded)
    local asked = 0
    local saved_lazy = package.loaded["lazy.core.config"]
    if unloaded then
      local dir = vim.uv.cwd()
      package.loaded["lazy.core.config"] =
        { plugins = { ["hover.nvim"] = { dir = dir }, ["mdview.nvim"] = { dir = dir } } }
    end
    local kinds = {}
    local function sink(kind)
      return function(message)
        kinds[message] = kind
      end
    end
    local saved_health, saved_module = rawget(vim, "health"), package.loaded["docmap.editor.health"]
    local saved_deps = package.loaded["lib.nvim.deps.health"]
    local saved = {}
    for _, mod in ipairs(MODULES) do
      saved[mod] = { package.loaded[mod], package.preload[mod] }
      package.loaded[mod] = nil
      package.preload[mod] = function()
        asked = asked + 1
        assert(present, mod .. " is not installed in this spec")
        return {}
      end
    end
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
    package.loaded["lazy.core.config"] = saved_lazy
    package.loaded["docmap.editor.health"] = saved_module
    package.loaded["lib.nvim.deps.health"] = saved_deps
    for mod, s in pairs(saved) do
      package.loaded[mod], package.preload[mod] = s[1], s[2]
    end
    if not ran then
      error(failure, 0)
    end
    return kinds, asked
  end

  ---The kind of the line that starts with `text` (an info line carries its advice below the message).
  ---@param kinds table<string, string>
  ---@param text string
  ---@return string|nil
  local function kind_of(kinds, text)
    for message, kind in pairs(kinds) do
      if message:sub(1, #text) == text then
        return kind
      end
    end
  end

  local absent, present = reported(false), reported(true)
  for _, name in ipairs({ "hover", "mdview" }) do
    H.eq(
      kind_of(absent, i18n.t("health." .. name .. ".missing")),
      "info",
      "health_optional: no " .. name
    )
    H.eq(
      kind_of(present, i18n.t("health." .. name .. ".ok")),
      "ok",
      "health_optional: with " .. name
    )
  end

  local lazy, asked = reported(true, true)
  H.eq(asked, 0, "health_optional: an unloaded plugin stays unloaded")
  for _, name in ipairs({ "hover", "mdview" }) do
    H.eq(
      kind_of(lazy, i18n.t("health." .. name .. ".ok")),
      "ok",
      "health_optional: and is not reported missing: " .. name
    )
  end
end
