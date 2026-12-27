-- TESTS/checklist_spelling_spec.lua -- a hand-written `@ref` or `@verified` that history is not spelled like must not
-- read as "current": `./` and backslashes, a line range, and a date without leading zeros or in another order.

return function(H)
  local eq = H.eq
  local checklist = require("docmap.core.checklist")

  local function status(ref, verified)
    local sections = checklist.parse(
      ("- [x] item\n  <!-- @ref %s -->\n  <!-- @verified %s -->"):format(ref, verified),
      "c.md"
    )
    local result = { files = { { sections = sections } } }
    local out = checklist.status(result, { ["lua/a.lua"] = { "2026-12-01" } })
    return out[1].state, out[1].item
  end

  for _, ref in ipairs({ "./lua/a.lua", "lua\\a.lua", "lua/a.lua:3-9", ".\\lua\\a.lua:3" }) do
    local state, item = status(ref, "2026-08-08")
    eq(item.ref, "lua/a.lua", ref .. ": spelled as history spells it")
    eq(state, "stale", ref .. ": the file moved on")
  end
  local _, ranged = status("lua/a.lua:3-9", "2026-08-08")
  eq(ranged.ref_line, 3, "a range keeps its first line")

  eq(status("lua/a.lua", "2026-8-8"), "stale", "no leading zeros")
  eq(status("lua/a.lua", "2026-12-2"), "current", "no leading zero in the day")
  eq(status("lua/a.lua", "2026-12-01 by me"), "current", "text after the date")
  eq(status("lua/a.lua", "08.08.2026"), "unverified", "not a date that can be compared")
  eq(status("lua/a.lua", "yesterday"), "unverified", "nor is a word")
end
