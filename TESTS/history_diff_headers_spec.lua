-- TESTS/history_diff_headers_spec.lua — `history.parse_diff` reads file paths from the header of a file diff only.
-- A removed Lua comment (`-- text`) is printed by git as `--- text`, an added line `++ x` as `+++ x`; inside a hunk
-- neither is a path.

return function(H)
  local eq = H.eq
  local history = require("docmap.core.history")

  local parsed = history.parse_diff(table.concat({
    "diff --git a/lua/a.lua b/lua/a.lua",
    "index 1111111..2222222 100644",
    "--- a/lua/a.lua",
    "+++ b/lua/a.lua",
    "@@ -1 +0,0 @@",
    "--- doc line",
    "@@ -9 +8 @@",
    "--- a/lua/other.lua",
    "+++ b/lua/other.lua",
  }, "\n"))

  eq(#parsed, 1, "one file")
  eq(parsed[1].old_path, "lua/a.lua", "a removed comment does not clobber the old path")
  eq(parsed[1].new_path, "lua/a.lua", "an added line does not clobber the new path")
  eq(#parsed[1].old, 2, "both hunks are still read")

  local spaced = history.parse_diff(table.concat({
    "diff --git a/lua/a b.lua b/lua/a b.lua",
    "--- a/lua/a b.lua\t",
    "+++ b/lua/a b.lua\t",
    "@@ -1 +1 @@",
  }, "\n"))
  eq(spaced[1].old_path, "lua/a b.lua", "the tab after a path with a space is not part of it (old)")
  eq(spaced[1].new_path, "lua/a b.lua", "the tab after a path with a space is not part of it (new)")
end
