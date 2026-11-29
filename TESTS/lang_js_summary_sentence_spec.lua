-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read -- this file must crash and name it.
---@diagnostic disable: need-check-nil
-- TESTS/lang_js_summary_sentence_spec.lua — a dot inside a name does not end the summary sentence
--
-- casedesk-web's `src/engine.js` opens with "The Lua core of casedesk.nvim in a Lua VM ..." and got the
-- summary "The Lua core of casedesk." — the JS reader ended the sentence at any dot. A sentence ends at a
-- dot followed by whitespace or by the end of the text, as `scan.split_summary` has it for the other readers.

return function(H)
  local eq = H.eq

  -- The Lua reader goes through `scan.split_summary`: the same rule, checked here so the two cannot drift.
  local scan = require("docmap.core.scan")
  eq(
    (scan.split_summary("The Lua core of casedesk.nvim runs here. More.")),
    "The Lua core of casedesk.nvim runs here.",
    "lua: a dot inside a name does not end the sentence"
  )

  local ok_js, has_js = pcall(vim.treesitter.language.add, "javascript")
  if not (ok_js and has_js) then
    print("n/a  lang.js summary sentence: javascript parser not installed")
    return
  end

  local backend = require("docmap.core.lang_registry").get("js")

  ---@param lines string[]
  ---@return string path
  local function write(lines)
    local path = H.tmpfile(".js")
    local fd = assert(io.open(path, "wb"))
    fd:write(table.concat(lines, "\n") .. "\n")
    fd:close()
    return path
  end

  ---@param lines string[]
  ---@return string summary
  local function summary_of(lines)
    local path = write(lines)
    local header = backend.parse_header(path)
    os.remove(path)
    return header.summary
  end

  eq(
    summary_of({
      "// The Lua core of casedesk.nvim in a Lua VM (wasmoon, Lua 5.4): the pages",
      "// call it through the worker. Second sentence.",
      "",
      "export const x = 1;",
    }),
    "The Lua core of casedesk.nvim in a Lua VM (wasmoon, Lua 5.4): the pages\ncall it through the worker.",
    "line header: a dot inside casedesk.nvim does not end the sentence"
  )

  eq(
    summary_of({
      "/**",
      " * The worker of the pages: the Lua core (engine.js) runs here, off the",
      " * main thread. More.",
      " */",
      "",
      "export const x = 1;",
    }),
    "The worker of the pages: the Lua core (engine.js) runs here, off the\nmain thread.",
    "jsdoc header: a dot inside engine.js does not end the sentence"
  )

  eq(
    summary_of({
      "// Starts the engine.js worker",
      "",
      "export const x = 1;",
    }),
    "Starts the engine.js worker",
    "a sentence without a final dot is read whole"
  )

  -- A CRLF file: the `\r` must not stay inside a summary that spans two lines.
  local crlf = H.tmpfile(".js")
  local cfd = assert(io.open(crlf, "wb"))
  cfd:write(
    "/**\r\n * The worker runs the core, off the\r\n * main thread. More.\r\n */\r\n\r\nexport const x = 1;\r\n"
  )
  cfd:close()
  local crlf_summary = backend.parse_header(crlf).summary
  os.remove(crlf)
  eq(
    crlf_summary,
    "The worker runs the core, off the\nmain thread.",
    "crlf: no carriage return in the summary"
  )

  local path = write({
    "/** Loads casedesk.nvim into the VM. Then waits. */",
    "export function load() {}",
  })
  local fns = backend.scan_file(path)
  os.remove(path)
  eq(fns[1] and fns[1].summary, "Loads casedesk.nvim into the VM.", "function jsdoc: the same rule")
end
