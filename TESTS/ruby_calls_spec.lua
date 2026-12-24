-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read, a uv handle -- this file must crash and name it. The nil
-- guards LuaLS asks for below would hide the very failure it exists to report.
---@diagnostic disable: need-check-nil
-- TESTS/ruby_calls_spec.lua — Ruby call edges over a whole tree.
--
-- The fixture's edges are counted by hand: bare and `self.` calls, constants
-- through the enclosing modules, `new`, a reopened class, a top-level method of
-- this file and of a `require_relative`'d one. No call on a value, no local or
-- parameter read as a call, no top-level method from a class with a superclass.

return function(H)
  local eq, ok = H.eq, H.ok

  local explicit = os.getenv("DOCMAP_RUBY_PARSER")
  local ok_add, has_parser
  if explicit and explicit ~= "" then
    ok_add, has_parser = pcall(vim.treesitter.language.add, "ruby", { path = explicit })
  else
    ok_add, has_parser = pcall(vim.treesitter.language.add, "ruby")
  end

  local backend = require("docmap.core.lang_registry").get("ruby")
  eq(backend.emits_calls, true, "ruby: this backend returns call sites")

  if not (ok_add and has_parser) then
    H.no_parser("ruby", "ruby_calls")
    return
  end

  local root = (vim.fn.getcwd():gsub("\\", "/")) .. "/TESTS/fixtures/rubycalls"
  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)

  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      eq(e.confidence, "exact", "ruby_calls: none of these is a guess")
      found[#found + 1] = ("%s#%s -> %s#%s"):format(e.from, e.from_fn, e.to, e.to_fn)
    end
  end
  table.sort(found)

  local app = "./lib/app.rb"
  local run = app .. "#Shop::App#run -> "
  local config = "./lib/config.rb"
  local want = {
    app .. "#Shop::App#initialize -> " .. app .. "#Shop::App#reset",
    run .. app .. "#Shop::App#step",
    run .. app .. "#Shop::App#ready",
    run .. app .. "#Shop::App#check?",
    run .. app .. "#Shop::App.build",
    run .. app .. "#Shop::App.boot",
    run .. config .. "#Shop::Config.load!",
    run .. config .. "#Shop::Config.fetch",
    run .. config .. "#Shop::Config#initialize",
    run .. app .. "#shared",
    run .. config .. "#Shop::App#reopened",
    run .. "./lib/helper.rb#from_helper",
    app .. "#Shop::App.build -> " .. app .. "#Shop::App#initialize",
    app .. "#Shop::App.boot -> " .. app .. "#Shop::App.build",
    config .. "#Shop::Config.load! -> " .. config .. "#Shop::Config.fetch",
    app .. "#script -> " .. app .. "#shared",
    app .. "#script -> " .. app .. "#Shop::App.boot",
    app .. "#script -> " .. app .. "#Shop::App#initialize",
  }
  table.sort(want)
  eq(table.concat(found, "\n"), table.concat(want, "\n"), "ruby_calls: the hand-counted edges")
  ok(#found == 18, "ruby_calls: the count")
end
