-- TESTS/map_offer_spec.lua — a command that needs the generated page and finds none offers to make it (instead of telling
-- the person to run `:DocMap` first), then opens what was asked for. No leaves everything as it was.

return function(H)
  local eq, ok = H.eq, H.ok

  local open = require("docmap.bindings.usrcmds.open")
  local ask = require("docmap.ask")

  ---@return table cfg
  ---@return string target
  local function fresh()
    local root = vim.fn.tempname()
    vim.fn.mkdir(root, "p")
    return { root = root, out_dir = "docs/map" }, root .. "/docs/map/index.html"
  end

  local warned, asked, opened, generated
  local real_open_default = package.loaded["lib.nvim.cross.open_default"]
  local notify = {
    warn = function(msg)
      warned[#warned + 1] = msg
    end,
  }

  ---@param target string
  ---@return fun()
  local function make_map(target)
    return function()
      generated = generated + 1
      vim.fn.mkdir(vim.fs.dirname(target), "p")
      H.write(target, { "<html></html>" })
    end
  end

  ---@param answer boolean
  local function answering(answer)
    warned, asked, opened, generated = {}, {}, {}, 0
    ask.confirm = function(question, yes_label, cb)
      asked[#asked + 1] = { question = question, yes = yes_label }
      cb(answer)
    end
    package.loaded["lib.nvim.cross.open_default"] = function(url)
      opened[#opened + 1] = url
    end
  end

  local function restore()
    ask.confirm = nil
    package.loaded["lib.nvim.cross.open_default"] = real_open_default
  end

  -- a running server is used for its own project only
  do
    local serve = require("docmap.editor.serve")
    local real_info = serve.info
    answering(true)
    local cfg, target = fresh()
    make_map(target)()
    local served = cfg.root
    serve.info = function()
      return { port = 1, url = "http://127.0.0.1:1/", root = served }
    end
    local opener = open.opener(cfg, notify, "DocMap")
    opener("#tab=deps")
    served = cfg.root .. "-other"
    opener()
    serve.info = real_info
    eq(opened[1], "http://127.0.0.1:1/#tab=deps", "the server of this project")
    eq(opened[2], target, "a server of another project shows another map: the file")
    restore()
  end

  -- Yes: the map is made, then opened
  do
    answering(true)
    local cfg, target = fresh()
    local opener = open.opener(cfg, notify, "DocMap", make_map(target))
    eq(
      opener(),
      false,
      "the call that found no map reports it did not open (the opening follows the answer)"
    )
    eq(#asked, 1, "the missing map is asked about, once")
    ok(
      asked[1].question:find("No map generated yet", 1, true) ~= nil,
      "the question says what is missing"
    )
    ok(asked[1].question:find(":DocMap", 1, true) ~= nil, "and names the command")
    eq(generated, 1, "Yes makes the map")
    eq(#opened, 1, "and opens what was asked for")
    eq(opened[1], target, "the page itself")
    eq(#warned, 0, "nothing is told as a warning")
    restore()
  end

  -- with a fragment: the same, opened with the fragment
  do
    answering(true)
    local cfg, target = fresh()
    local opener = open.opener(cfg, notify, "DocMap", make_map(target))
    opener("#tab=deps")
    eq(#opened, 1)
    ok(opened[1]:sub(-9) == "#tab=deps", "the fragment of the request survives the detour")
    restore()
  end

  -- No: nothing is made, nothing opened
  do
    answering(false)
    local cfg, target = fresh()
    local opener = open.opener(cfg, notify, "DocMap", make_map(target))
    opener()
    eq(#asked, 1)
    eq(generated, 0, "No makes nothing")
    eq(#opened, 0, "and opens nothing")
    ok(vim.uv.fs_stat(target) == nil, "the page is not there")
    restore()
  end

  -- answered later (the shared dialog answers on a later loop turn): nothing happens before, then as for the sync answer
  for _, late in ipairs({ true, false }) do
    answering(late)
    local pending
    ask.confirm = function(question, yes_label, cb)
      asked[#asked + 1] = { question = question, yes = yes_label }
      pending = cb
    end
    local cfg, target = fresh()
    local opener = open.opener(cfg, notify, "DocMap", make_map(target))
    eq(opener(), false, "late " .. tostring(late) .. ": the call reports it did not open")
    eq(#asked, 1, "late " .. tostring(late) .. ": asked once")
    eq(generated, 0, "late " .. tostring(late) .. ": nothing is made before the answer")
    eq(#opened, 0, "late " .. tostring(late) .. ": nothing is opened before the answer")
    pending(late)
    eq(
      generated,
      late and 1 or 0,
      "late " .. tostring(late) .. ": the answer decides whether the map is made"
    )
    eq(#opened, late and 1 or 0, "late " .. tostring(late) .. ": ...and whether it is opened")
    restore()
  end

  -- a generation that made no page: told once, not asked again
  do
    answering(true)
    local cfg = fresh()
    local opener = open.opener(cfg, notify, "DocMap", function()
      generated = generated + 1
    end)
    opener()
    eq(#asked, 1, "asked once")
    eq(#warned, 1, "and the old hint is what is left when the map still is not there")
    ok(warned[1]:find("run :DocMap first", 1, true) ~= nil)
    restore()
  end

  -- without a way to make it (no generate given), the old hint stands
  do
    answering(true)
    local cfg = fresh()
    local opener = open.opener(cfg, notify, "DocMap")
    opener()
    eq(#asked, 0)
    eq(#warned, 1)
    restore()
  end

  -- the map is there: nothing is asked
  do
    answering(true)
    local cfg, target = fresh()
    make_map(target)()
    generated = 0
    open.opener(cfg, notify, "DocMap", make_map(target))()
    eq(#asked, 0, "nothing is asked when the map exists")
    eq(#opened, 1)
    restore()
  end
end
