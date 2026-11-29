-- Test code: when something here comes back nil -- a `pcall(require, ...)`,
-- a fixture read -- this file must crash and name it.
---@diagnostic disable: need-check-nil
-- TESTS/lang_js_line_header_spec.lua — a leading `//` comment is the file's summary
--
-- Most JS/TS repositories of this fleet open a file with a `//` block (never
-- `/** */`), so `missing-summary` fired for ~650 files that did have one.
-- A run of `//` lines counts as the file header when a blank line follows it;
-- one that touches the next statement documents that statement, and a pragma
-- or license banner says nothing about the file.

return function(H)
  local eq = H.eq

  local ok_js, has_js = pcall(vim.treesitter.language.add, "javascript")
  if not (ok_js and has_js) then
    print("n/a  lang.js line header: javascript parser not installed")
    return
  end

  local backend = require("docmap.core.lang_registry").get("js")

  ---@param lines string[]
  ---@return string summary
  local function summary_of(lines)
    local path = H.tmpfile(".js")
    local fd = assert(io.open(path, "w"))
    fd:write(table.concat(lines, "\n") .. "\n")
    fd:close()
    local header = backend.parse_header(path)
    os.remove(path)
    return header.summary
  end

  eq(
    summary_of({
      "// The acceptance view: one list of the open live checks.",
      "// A second line of detail.",
      "",
      "import { x } from './x';",
    }),
    "The acceptance view: one list of the open live checks.",
    "a `//` block followed by a blank line is the file summary"
  )

  eq(
    summary_of({
      "// Adds two numbers.",
      "export function add(a, b) { return a + b; }",
    }),
    "",
    "a `//` block touching the next statement documents that statement"
  )

  eq(
    summary_of({
      "// @ts-nocheck",
      "",
      "export const x = 1;",
    }),
    "",
    "a tool pragma is not a summary"
  )

  eq(
    summary_of({
      "// Copyright (c) 2026 Somebody.",
      "// Licensed under the MIT License.",
      "",
      "export const x = 1;",
    }),
    "",
    "a license banner is not a summary"
  )

  eq(
    summary_of({
      "/** The JSDoc wins. */",
      "",
      "// not this",
      "",
      "export const x = 1;",
    }),
    "The JSDoc wins.",
    "a JSDoc header is unchanged"
  )

  -- casedesk-web's `src/engine-check.js` and `src/app/main.js`: a header, then a file directive, then code.
  for _, directive in ipairs({
    "/* global PAGE */",
    "/* eslint no-console: off */",
    "/* jshint esversion: 11 */",
    "/* eslint-env browser */",
  }) do
    eq(
      summary_of({
        "// The engine check page: starts the Lua core in a worker.",
        directive,
        "const T0 = performance.now();",
      }),
      "The engine check page: starts the Lua core in a worker.",
      "a header followed by " .. directive .. " is the file summary"
    )
  end

  eq(
    summary_of({
      "// The reading copy of a case's logs.",
      "//",
      "// More about it.",
      "/* global PAGE */",
      "",
      "const SETTINGS_KEY = 'x';",
    }),
    "The reading copy of a case's logs.",
    "a header with paragraphs, a directive and a blank line is the file summary"
  )

  eq(
    summary_of({
      "// The view of one log.",
      "// @ts-check",
      "export const x = 1;",
    }),
    "The view of one log.",
    "a header closed by // @ts-check is the file summary"
  )

  eq(
    summary_of({
      "// Adds two numbers.",
      "// eslint-disable-next-line no-unused-vars",
      "export function add(a, b) { return a + b; }",
    }),
    "",
    "a comment above a statement-bound directive still documents the statement"
  )

  eq(
    summary_of({
      "// Adds two numbers.",
      "/* istanbul ignore next */",
      "export function add(a, b) { return a + b; }",
    }),
    "",
    "a block comment that is not a file directive does not separate the run from the code"
  )

  eq(
    summary_of({
      "// The cache of parsed logs.",
      "// global state, shared by every view",
      "const cache = new Map();",
    }),
    "",
    "a `//` sentence starting with global is prose, not a directive"
  )
end
