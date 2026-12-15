-- TESTS/sheets_slow_spec.lua — the test sheets that need more than the 30 s of a case under load (SLOW in
-- TESTS/sheets_suite.lua); the four parts leave them out.
-- check-self-and-lib checks this checkout once and all of lib.nvim twice. Measured on STEVESPC at 100 % CPU
-- (2026-12-15, `testing sheets run --sheet docmap.check-self-and-lib --repeat 5`, no case limit): 5 of 5 pass, the
-- three checks together 31.0 s median and 35.4 s at most, the case 32.4 s on average; with 30 s, 3 of 3 runs ended in
-- TIMEOUT at step 12. The case limit is 60 s, about 1.7 times that maximum (decided by the bug orchestrator,
-- task docmap.nvim/sheet-check-self-and-lib-exceeds-the-30-s-case-limit-under). The file limit follows from it:
-- 90 s = 60 s for the case + 30 s for the start of the file (the project's default of 60 s for a file would leave the
-- case no room). A sheet comes in here only with a measurement of its own, written down above; each one more adds its
-- 60 s to the file limit.
-- @timeout case=60000 file=90000
-- @cache-inputs TESTS/sheets_suite.lua TESTS/sheets/ lua/docmap/

local this = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
dofile(this .. "/sheets_suite.lua")("slow")
