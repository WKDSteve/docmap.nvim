-- TESTS/checklist_open_comment_spec.lua -- a `<!--` that is never closed does not take the citation of the next item or
-- the next comment with it.

return function(H)
  local eq = H.eq
  local checklist = require("docmap.core.checklist")

  local sections = checklist.parse(
    table.concat({
      "- [x] first",
      "  <!-- @note never closed",
      "- [x] second",
      "  <!-- @ref lua/a.lua:3 -->",
      "  <!-- @verified 2026-01-02 -->",
      "- [x] third",
      "  <!-- forgotten",
      "  <!-- @ref lua/b.lua -->",
    }, "\n"),
    "docs/CHECKLIST.md"
  )
  local items = sections[1].items
  eq(items[2].ref, "lua/a.lua", "the citation of the next item is its own")
  eq(items[2].ref_line, 3, "with its line")
  eq(items[2].verified, "2026-01-02", "and its date")
  eq(items[3].ref, "lua/b.lua", "a new comment ends the open one")

  -- a comment that does wrap is still read as one
  local wrapped =
    checklist.parse("- [ ] x\n  <!-- @note one\n  two -->\n  <!-- @ref lua/c.lua -->", "c.md")
  eq(wrapped[1].items[1].meta[1].value, "one two", "a wrapped note")
  eq(wrapped[1].items[1].ref, "lua/c.lua", "and what follows it")
end
