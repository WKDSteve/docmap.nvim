-- TESTS/sheets/snippet-line-blame.sheet.lua -- the commit that last touched a line of a snippet, asked of the host.
-- A browser sheet. Its app `serve-host` (.testing.lua, TESTS/serve_host.lua) serves a temporary git repository made
-- from the maps-page fixture (two commits; the first holds the sources, the second the generated map), so
-- `/api/blame/<line>` is answered by a real `git blame`. A page opened from a file has no host and says so
-- (TESTS/page_blame_card_spec.lua, first case).
-- The URL of the host this sheet's app started; it ends in "/"
local HOST = "${host}"
local POP = "document.getElementById('kwpop')"
local SIG = "document.getElementById('sigpop')"
local START = "lua/app#M.start"

---The blame card is open and says `text`.
---@param text string
---@return string
local function shown(text)
  return POP
    .. ".classList.contains('on') && "
    .. POP
    .. ".textContent.indexOf('"
    .. text
    .. "') !== -1"
end

return {
  id = "snippet-line-blame",
  title = "A line of a snippet: the commit that last touched it, from a real git",
  task = "docmap.nvim/lookup-snippet-line-last-commit",
  engine = "browser",
  app = "serve-host",
  steps = {
    { open = HOST .. "#tab=index" },
    { wait = "document.querySelector('[data-sig=\"" .. START .. "\"]') !== null" },
    {
      -- The link exists before the page has wired its click handler; click again until the popup is up.
      wait = "("
        .. SIG
        .. ".classList.contains('on') || document.querySelector('[data-sig=\""
        .. START
        .. "\"]').click() === 0) && "
        .. SIG
        .. ".classList.contains('on') && "
        .. SIG
        .. ".querySelector('.fn-snip[data-fnkey]') !== null",
      note = "its snippet is there",
    },
    {
      expect = "!" .. POP .. ".classList.contains('on')",
      note = "nothing is drawn for a line before it is asked for",
    },
    {
      expect = SIG .. ".querySelector('.fn-snip').getAttribute('tabindex') === '0'",
      note = "the snippet takes focus, so the lines are reachable without a pointer",
    },
    {
      -- A real click lands on a word, whose own card then covers the snippet (the pointer rests on a trigger), so the
      -- click is made at the caret of the second line: the selection a click leaves, and the click event itself.
      expect = "(function(){ var s = document.querySelector('#sigpop .fn-snip'), w = document.createTreeWalker(s, NodeFilter.SHOW_TEXT),"
        .. " n, seen = 0, want = s.textContent.indexOf('\\n') + 3, at = null;"
        .. " while((n = w.nextNode())){ if(want <= seen + n.length){ at = [n, want - seen]; break; } seen += n.length; }"
        .. " getSelection().collapse(at[0], at[1]);"
        .. " s.dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true, clientX: 60, clientY: 80 })); return true; })()",
      note = "click a line of the snippet",
    },
    { wait = POP .. ".classList.contains('on')", note = "the card opens" },
    { wait = shown("lua/app/init.lua:8"), note = "the card names the line it asked about" },
    -- a real git answers: on a busy machine that takes more than the 2 s a wait has
    {
      wait = "!" .. POP .. ".textContent.includes('Asking git')",
      timeout = 15000,
      note = "the host has answered",
    },
    {
      wait = shown("first: the sources of the fixture"),
      note = "the card names the commit that wrote the line",
    },
    { expect = POP .. ".textContent.indexOf('Ada') !== -1", note = "and its author" },
    {
      expect = "/Ada · \\d{4}-\\d\\d-\\d\\d/.test(" .. POP .. ".textContent)",
      note = "and the day it was written",
    },
    {
      expect = POP .. ".textContent.indexOf('lua/app/init.lua:') !== -1",
      note = "and the line it asked about",
    },
    { shot = "snippet-line-blame" },
    { press = "Escape", note = "Escape closes the card" },
    { wait = "!" .. POP .. ".classList.contains('on')" },
    -- Escape took the annotation popup down with the card: pin it again for the keyboard's turn.
    -- The link lies below the window. A click scrolls it into view first, but the page hears of that scroll one frame
    -- later, after the click, and a scroll of the page closes the popup. So scroll now and let the event pass: it is
    -- sent before the callbacks of its frame, hence the second one.
    {
      expect = "(function(){ document.querySelector('[data-sig=\""
        .. START
        .. "\"]').scrollIntoView({ block: 'center' });"
        .. " requestAnimationFrame(function(){ requestAnimationFrame(function(){ window.sheetScrolled = true; }); }); return true; })()",
      note = "bring the link into view",
    },
    { wait = "window.sheetScrolled === true", note = "the page has heard of the scroll" },
    { click = '[data-sig="' .. START .. '"]', note = "pin the card of M.start again" },
    {
      wait = SIG
        .. ".classList.contains('on') && "
        .. SIG
        .. ".querySelector('.fn-snip[data-fnkey]') !== null",
      note = "its snippet is back",
    },
    { focus = "#sigpop .fn-snip", note = "the snippet takes the keyboard" },
    { press = "ArrowDown" },
    { press = "ArrowDown" },
    { press = "Enter", note = "the keyboard asks the same question of the line the arrows picked" },
    {
      wait = shown("first: the sources of the fixture"),
      timeout = 15000,
      note = "and gets the same card",
    },
    { expect = shown("lua/app/init.lua:8"), note = "for the second line, where two arrows lead" },
    { press = "ArrowDown", note = "the snippet still has the keyboard" },
    { press = "Enter" },
    { wait = shown("lua/app/init.lua:9"), note = "one line further" },
    { press = "ArrowUp" },
    { press = "ArrowUp" },
    { press = "Enter" },
    { wait = shown("lua/app/init.lua:7"), note = "and back up to the first line" },
    {
      wait = shown("first: the sources of the fixture"),
      timeout = 15000,
      note = "with its commit",
    },
    { press = "Escape", note = "Escape closes the card the keyboard opened" },
    { wait = "!" .. POP .. ".classList.contains('on')" },
  },
}
