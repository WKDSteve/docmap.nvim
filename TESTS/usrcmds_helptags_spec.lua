-- TESTS/usrcmds_helptags_spec.lua -- `:DocMap helptags` writes doc/tags of the folder the plugin lies in, whatever that
-- folder is called, and leaves the working directory as it was.

return function(H)
  local helptags = require("docmap.bindings.usrcmds.helptags")
  local NAME = "DOCMAP_HELPTAGS_SPEC"
  local names = { "plain", "a b", "$" .. NAME, "`mkdir marker`", "+x", "50%", "a#b", "a'b", "a[1]" }
  if vim.fn.has("win32") == 0 then
    vim.list_extend(names, { "a\nb", "a|b" }) -- no folder can have these names on Windows
  end

  local base = vim.fs.normalize(vim.fn.tempname())
  vim.fn.mkdir(base, "p")
  local before, real = vim.uv.cwd(), vim.api.nvim_get_runtime_file
  assert(vim.uv.chdir(base)) -- where a name that is run would leave its mark
  local cwd = vim.uv.cwd()
  vim.env[NAME] = "val"

  ---@param name string
  ---@return string doc
  local function make(name)
    local doc = base .. "/" .. name .. "/doc"
    vim.fn.mkdir(doc, "p")
    vim.fn.writefile({ "*docmap-helptags-spec*" }, doc .. "/docmap.txt")
    return doc
  end

  ---Run the command for the plugin in `doc`.
  ---@param doc string
  ---@return string level  "info" or "warn"
  local function run(doc)
    local level = "nothing"
    ---@diagnostic disable-next-line: duplicate-set-field
    vim.api.nvim_get_runtime_file = function()
      return { doc .. "/docmap.txt" }
    end
    local ok, err = pcall(helptags.run, {
      notify = {
        info = function()
          level = "info"
        end,
        warn = function()
          level = "warn"
        end,
      },
    })
    vim.api.nvim_get_runtime_file = real
    assert(ok, err)
    return level
  end

  local foreign = make("val") -- the folder `$NAME` points at: nothing is written there
  local results = {}
  for _, name in ipairs(names) do
    local doc = make(name)
    local level = run(doc)
    local st = vim.uv.fs_stat(doc .. "/tags")
    results[name] = { level = level, size = st and st.size or 0, cwd = vim.uv.cwd() }
  end
  local missing = run(base .. "/no-such-folder/doc")
  local after, other, marker =
    vim.uv.cwd(), vim.uv.fs_stat(foreign .. "/tags"), vim.uv.fs_stat(cwd .. "/marker")

  vim.env[NAME] = nil
  assert(vim.uv.chdir(before))
  vim.fn.delete(base, "rf")

  for _, name in ipairs(names) do
    H.eq(results[name].level, "info", "reported as written: " .. name)
    H.ok(results[name].size > 0, "the tags are there: " .. name)
    H.eq(results[name].cwd, cwd, "the working directory is the same: " .. name)
  end
  H.eq(missing, "warn", "a folder that is not there is reported")
  H.eq(after, cwd, "and the working directory is the same")
  H.eq(other, nil, "the folder of the variable is left alone")
  H.eq(marker, nil, "nothing of a name is run")
end
