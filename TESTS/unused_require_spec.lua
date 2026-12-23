-- TESTS/unused_require_spec.lua — check.lua's `unused-require`
--
-- The mirror of `require-not-declared`: that one finds a dependency used
-- without being declared, this one finds one declared without being used.
--
-- The last case below is the one worth having. The reference count is
-- deliberately coarse — a mention in a comment counts as a use — and that is
-- not an accident to be fixed later but the direction this check chooses to
-- be wrong in. It was written into the fixture by accident first: an earlier
-- version of this spec named its dead binding `dead` and described the module
-- as "one dead require", so the comment referenced the alias and the check
-- correctly stayed quiet.

return function(H)
  local fmsg = require("docmap.core.findings").format
  local eq = H.eq

  local root = (vim.fn.tempname():gsub("\\", "/"))
  local n = 0

  ---@param files table<string, string>
  ---@return string[] messages
  local function findings(files)
    n = n + 1
    local abs = ("%s/case%d"):format(root, n)
    for rel, body in pairs(files) do
      local path = abs .. "/" .. rel
      vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
      local fd = io.open(path, "w")
      if fd then
        fd:write(body)
        fd:close()
      end
    end
    local opts = require("docmap.config").build(abs)
    local ir = require("docmap.core.scan").scan(opts)
    local out = {}
    for _, f in ipairs(require("docmap.core.check").run(ir, opts)) do
      if f.check == "unused-require" then
        out[#out + 1] = fmsg(f)
      end
    end
    table.sort(out)
    return out
  end

  local HELPER = "---@module 'u.helper'\n--- Helper.\nreturn { value = function() return 1 end }\n"

  -- The case it exists for.
  do
    local found = findings({
      ["lua/u/init.lua"] = "---@module 'u'\n--- Root.\n"
        .. 'local kept = require("u.helper")\n'
        .. 'local leftover = require("u.helper")\n'
        .. "local M = {}\nfunction M.go() return kept.value() end\nreturn M\n",
      ["lua/u/helper.lua"] = HELPER,
    })
    eq(#found, 1, "unused-require: the binding that is never mentioned again is reported")
    eq(
      found[1]:find("leftover", 1, true) ~= nil,
      true,
      "unused-require: ... and it is the unused one, not the used one"
    )
  end

  -- A require with no binding is a load for its side effects — a real and
  -- deliberate pattern, and the one shape that cannot be wrong.
  do
    local found = findings({
      ["lua/u/init.lua"] = "---@module 'u'\n--- Root.\n"
        .. 'require("u.helper")\n'
        .. "return {}\n",
      ["lua/u/helper.lua"] = HELPER,
    })
    eq(#found, 0, "unused-require: a bare require has no alias and is never reported")
  end

  -- Used as a value rather than called. `local_refs` makes the same
  -- allowance for functions, for the same reason: passing something is using
  -- it, and a checker that only understands calls would say otherwise.
  do
    local found = findings({
      ["lua/u/init.lua"] = "---@module 'u'\n--- Root.\n"
        .. 'local helper = require("u.helper")\n'
        .. "local M = {}\nM.exported = helper\nreturn M\n",
      ["lua/u/helper.lua"] = HELPER,
    })
    eq(#found, 0, "unused-require: a binding used as a value, never called, is used")
  end

  -- The deliberate imprecision, locked in so nobody "fixes" it into a
  -- stricter check that starts reporting live code.
  do
    local found = findings({
      ["lua/u/init.lua"] = "---@module 'u'\n--- Root.\n"
        .. 'local helper = require("u.helper")\n'
        .. "-- helper is kept for a rewrite that is still in progress\n"
        .. "return {}\n",
      ["lua/u/helper.lua"] = HELPER,
    })
    eq(
      #found,
      0,
      "unused-require: a mention in a comment counts as a use, erring toward keeping the line"
    )
  end

  vim.fn.delete(root, "rf")

  -- `check.mentions` against the count it replaced: every word of every line, compared with the name.
  do
    local mentions = require("docmap.core.check").mentions
    local function counted(content, name, skip)
      local uses = 0
      for i, line in ipairs(vim.split(content, "\n", { plain = true })) do
        if i ~= skip then
          for word in line:gmatch("[%a_][%w_]*") do
            uses = uses + (word == name and 1 or 0)
          end
        end
      end
      return uses > 0
    end

    local bind = 'local ab = require("x.ab")\n'
    for _, case in ipairs({
      { "used on a later line", bind .. "return ab.run()", true },
      { "only on the line of the require", bind .. "return 1", false },
      { "twice on the line of the require", 'local ab = require("x") ab.run()\nreturn 1', false },
      { "used before the require", "ab()\n" .. bind, true, 2 },
      { "only in a comment", bind .. "-- ab", true },
      { "only in a string", bind .. 'print("ab")', true },
      { "a digit in front", bind .. "return 1ab", true },
      { "several digits in front", bind .. "return 0x12ab", false },
      { "digits at the start of the file", "12ab\n" .. bind, true, 2 },
      { "a letter in front", bind .. "return cab", false },
      { "a letter behind", bind .. "return abc", false },
      { "a digit behind", bind .. "return ab1", false },
      { "an underscore in front", bind .. "return _ab", false },
      { "an underscore behind", bind .. "return ab_", false },
      { "a letter and digits in front", bind .. "return c1ab", false },
      { "part of a word, then a word", bind .. "return cab, abc, ab", true },
      { "between dots", bind .. "return m.ab.x", true },
      { "a multi-byte letter in front", bind .. "-- \195\164ab", true },
      { "CRLF line ends", bind:gsub("\n", "\r\n") .. "return ab\r\n", true },
      { "an empty file", "", false },
    }) do
      local label, content, want, skip = case[1], case[2], case[3], case[4] or 1
      eq(mentions(content, "ab", skip), want, "mentions: " .. label)
      eq(counted(content, "ab", skip), want, "mentions: " .. label .. " (the old count)")
    end
    eq(mentions("a, b = 1", "a, b", nil), false, "mentions: a name that is no word is never found")
    eq(mentions("x\naXa", "a.a", nil), false, "mentions: and is not read as a pattern")

    -- and over many short texts of the characters that decide (a fixed generator: the same texts on every run)
    local parts = { "a", "a", "b", "_", "1", " ", ".", "\n", "-", "\r" }
    local seed = 7
    local function pick(max)
      seed = (seed * 16807) % 2147483647
      return seed % max + 1
    end
    local wrong, found, tried = nil, 0, 0
    for _ = 1, 20000 do
      local text = {}
      for i = 1, pick(14) do
        text[i] = parts[pick(#parts)]
      end
      local content = table.concat(text)
      local name = ({ "a", "aa", "ab", "_a", "a1", "a_" })[pick(6)]
      local skip = pick(4)
      local old = counted(content, name, skip)
      tried, found = tried + 1, found + (old and 1 or 0)
      if mentions(content, name, skip) ~= old then
        wrong = wrong or vim.inspect({ content, name, skip, old = old })
      end
    end
    eq(wrong, nil, "mentions: the old count and the new search agree on " .. tried .. " texts")
    H.ok(found > 1000 and found < tried - 1000, "mentions: with both answers among them: " .. found)
  end
end
