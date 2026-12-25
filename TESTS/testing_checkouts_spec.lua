-- TESTS/testing_checkouts_spec.lua -- which folders of a consumers directory are looked at.
--
-- A limit that counts what can be no checkout, or that is reached in silence, makes the cross-repository answer of
-- `affected_specs` look like "nobody is affected".

return function(H)
  local ok, eq = H.ok, H.eq
  local checkouts = require("docmap.testing.checkouts")
  local testing = require("docmap.testing")

  local base = vim.fs.normalize(vim.fn.tempname())
  local max = checkouts.MAX_FOLDERS

  ---@param path string
  ---@param text string
  local function write(path, text)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    local fd = assert(io.open(path, "wb"))
    fd:write(text)
    fd:close()
  end

  local passed, err = pcall(function()
    write(base .. "/lib/lua/l/x.lua", "---@module 'l.x'\n--- x.\nreturn {}\n")
    require("docmap").generate({
      root = base .. "/lib",
      source = "lua/l",
      title = "lib",
      luals = false,
    })
    write(base .. "/user1/lua/u/a.lua", "return require('l.x')\n")
    write(base .. "/user2/lua/u/a.lua", "return require('l.x')\n")
    for i = 1, 8 do
      write(("%s/.tmp-%d/x.txt"):format(base, i), "x")
      write(("%s/.tmp-%d.log"):format(base, i), "x")
      write(("%s/loose-%d.txt"):format(base, i), "x")
    end

    local folders, note = checkouts.list(base)
    eq(#folders, 3, "only the visible folders: lib, user1, user2")
    eq(folders[1].name, "lib", "sorted by name")
    eq(folders[1].root, base .. "/lib", "with their path")
    eq(note, nil, "nothing left out: no note")

    ---@return table
    local function ask()
      return assert(testing.affected_specs({
        root = base .. "/lib",
        changed = { "lua/l/x.lua" },
        consumers = base,
      }))
    end
    checkouts.MAX_FOLDERS = 3
    local whole = ask()
    eq(#whole.cross_repo, 2, "hidden folders and files do not use up the limit")
    eq(whole.graph.cross_repo_note, nil, "a directory exactly at the limit is whole")

    checkouts.MAX_FOLDERS = 2
    local cut = ask()
    eq(#cut.cross_repo, 1, "over the limit: the first folders by name are answered")
    eq(cut.cross_repo[1].repo, "user1", "...in a fixed order")
    local said = tostring(cut.graph.cross_repo_note)
    ok(
      said:find("3 folders", 1, true) and said:find("first 2 by name", 1, true),
      "...and the answer says that others were not looked at: " .. said
    )
  end)
  checkouts.MAX_FOLDERS = max
  vim.fn.delete(base, "rf")
  if not passed then
    error(err, 0)
  end
end
