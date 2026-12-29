-- TESTS/sheets_3_spec.lua — part 3 of 5 of the test sheets (TESTS/sheets_suite.lua): every fifth sheet, a limit of its own.
-- @timeout case=30000 file=330000
-- @cache-inputs TESTS/sheets_suite.lua TESTS/sheets/ TESTS/shape_host.lua TESTS/serve_host.lua TESTS/telemetry_host.lua TESTS/fixtures/keyword_page/ TESTS/fixtures/maps_page/ TESTS/fixtures/routes_page/ TESTS/fixtures/lookup_page/ TESTS/fixtures/types_page/ TESTS/fixtures/patterns_page/ TESTS/fixtures/tauri_page/ lua/docmap/

local this = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h")
dofile(this .. "/sheets_suite.lua")(3, 5)
