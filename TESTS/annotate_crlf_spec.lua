-- TESTS/annotate_crlf_spec.lua — `:DocMap annotate --write` writes the header with the file's own line ends.

return function(H)
  H.with_restore(nil, function()
    local eq = H.eq
    local scan = require("docmap.core.scan")
    local annotate = require("docmap.core.annotate")

    local root = H.tmpfile("_annotate_crlf")
    vim.fn.mkdir(root .. "/lua/t", "p")
    local fd = assert(io.open(root .. "/lua/t/win.lua", "wb"))
    fd:write("local M = {}\r\nfunction M.f() end\r\nreturn M\r\n")
    fd:close()
    fd = assert(io.open(root .. "/lua/t/plain.lua", "wb"))
    fd:write("return function() end\r\n")
    fd:close()

    local ir = scan.scan({ root = root, source = "lua/t", lua_root = "lua" })
    local done = 0
    for _, node in ipairs(annotate.candidates(ir)) do
      local plan = annotate.plan(node, root, "lua")
      if plan then
        eq(annotate.apply(plan, root, "inline"), true, "applied: " .. plan.path)
        done = done + 1
        local f = assert(io.open(root .. "/" .. plan.path, "rb"))
        local text = f:read("*a")
        f:close()
        local _, lf = text:gsub("\n", "")
        local _, crlf = text:gsub("\r\n", "")
        eq(crlf, lf, plan.path .. ": every line ends in CRLF")
      end
    end
    eq(done, 2, "both files were candidates")
  end)
end
