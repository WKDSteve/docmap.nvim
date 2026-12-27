-- TESTS/scan_cache_path_input_spec.lua -- a backend that reads more than the text (the path, a sibling file) must not be
-- answered from the entry of another file, or of the same file before that input changed. The extraction is stood in
-- for, so no grammar is needed: what is pinned is each backend's own `cache_input` and the cache key.

return function(H)
  local eq = H.eq
  local cache_mod = require("docmap.core.scan_cache")
  local base = (vim.fn.tempname():gsub("\\", "/"))
  local own_env = vim.env.DOCMAP_SCAN_CACHE

  local done, err = pcall(function()
    vim.env.DOCMAP_SCAN_CACHE = base .. "/cache"
    local cache = assert(cache_mod.open({ scan_cache = true, root = base }))

    ---Whether scanning `file` with the backend of `lang` extracts anew.
    local function extracts(lang, file)
      local real = require("docmap.core.lang." .. lang)
      local ran = false
      cache:scan_file({
        name = real.name,
        cache_input = real.cache_input,
        scan_file = function()
          ran = true
          return {}, {}, {}, {}, {}, {}, 1, {}
        end,
      }, base .. "/" .. file)
      return ran
    end

    for _, file in ipairs({ "one/src/a.rs", "two/src/a.rs", "one/src/b.rs" }) do
      H.write(base .. "/" .. file, { "fn f() {}" })
      eq(extracts("rust", file), true, file .. ": a module of its own")
    end
    eq(extracts("rust", "one/src/a.rs"), false, "the same file again is a hit")

    H.write(base .. "/go/a.go", { "package p" })
    H.write(base .. "/go/a_test.go", { "package p" })
    eq(extracts("go", "go/a.go"), true, "a source file")
    eq(extracts("go", "go/a_test.go"), true, "the same text as a test file")

    H.write(base .. "/ml/a.ml", { "let f x = x" })
    eq(extracts("ocaml", "ml/a.ml"), true, "a module without an interface")
    H.write(base .. "/ml/a.mli", { "val f : 'a -> 'a" })
    eq(extracts("ocaml", "ml/a.ml"), true, "an interface appeared")
    eq(extracts("ocaml", "ml/a.ml"), false, "unchanged: a hit")
    H.write(base .. "/ml/a.mli", { "val g : int" })
    eq(extracts("ocaml", "ml/a.ml"), true, "the interface changed")
  end)

  vim.env.DOCMAP_SCAN_CACHE = own_env
  vim.fn.delete(base, "rf")
  if not done then
    error(err, 0)
  end
end
