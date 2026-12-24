-- TESTS/annotate_file_start_spec.lua — `:DocMap annotate --write` keeps what is only valid at the start of a file (a
-- byte order mark, a `#!` line) at the start: the file still loads.

return function(H)
  H.with_restore(nil, function()
    local eq, ok = H.eq, H.ok
    local scan = require("docmap.core.scan")
    local annotate = require("docmap.core.annotate")

    local root = H.tmpfile("_annotate_start")
    local bom = "\239\187\191"
    local files = {
      ["lua/t/bom.lua"] = bom .. "local M = {}\nfunction M.f() end\nreturn M\n",
      ["lua/t/shebang.lua"] = "#!/usr/bin/env lua\nreturn function() end\n",
    }
    vim.fn.mkdir(root .. "/lua/t", "p")
    for rel, text in pairs(files) do
      local fd = assert(io.open(root .. "/" .. rel, "wb"))
      fd:write(text)
      fd:close()
    end

    local ir = scan.scan({ root = root, source = "lua/t", lua_root = "lua" })
    local done = 0
    for _, node in ipairs(annotate.candidates(ir)) do
      local plan = annotate.plan(node, root, "lua")
      if plan and files[plan.path] then
        eq(annotate.apply(plan, root, "inline"), true, "applied: " .. plan.path)
        done = done + 1

        local fd = assert(io.open(root .. "/" .. plan.path, "rb"))
        local text = fd:read("*a")
        fd:close()
        local chunk, err = loadfile(root .. "/" .. plan.path)
        ok(chunk ~= nil, plan.path .. " still loads: " .. tostring(err))
        ok(text:find("---@module 't.", 1, true) ~= nil, plan.path .. " got its header")
        if plan.path == "lua/t/bom.lua" then
          eq(text:sub(1, 3), bom, "the byte order mark stays first")
          ok(
            text:find("---@class t.bom", 1, true) ~= nil,
            "the module table is found behind the mark"
          )
        else
          eq(text:sub(1, 2), "#!", "the #! line stays first")
        end
      end
    end
    eq(done, 2, "both files were candidates")
  end)
end
