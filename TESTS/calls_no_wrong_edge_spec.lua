-- TESTS/calls_no_wrong_edge_spec.lua — names that look like a function of the tree and are not.
--
-- Each case is a small tree with its edges counted by hand, mostly none. All cases are compared at once, so a
-- failure names every case that draws something else. Zig, OCaml, Elixir and Erlang need their grammar; assembly
-- needs none.

---@type { lang: string, name: string, files: table<string, string[]>, want: string[] }[]
local CASES = {
  {
    lang = "zig",
    name = "self reaches its own container only",
    files = {
      ["a.zig"] = {
        "fn reset() void {}",
        "const S = struct {",
        "  fn go(self: *S) void { self.reset(); self.stop(); }",
        "  fn stop(self: *S) void { _ = self; }",
        "};",
      },
    },
    want = { "a.zig#go>a.zig#stop" },
  },
  {
    lang = "zig",
    name = "self of another type",
    files = {
      ["a.zig"] = {
        'const O = @import("o.zig").O;',
        "fn reset() void {}",
        "fn go(self: *O) void { self.reset(); }",
      },
    },
    want = {},
  },
  {
    lang = "zig",
    name = "Self and a typed self",
    files = {
      ["a.zig"] = {
        "const Self = @This();",
        "fn reset() void {}",
        "const T = struct {",
        "  fn inner() void { Self.reset(); }",
        "  fn get() void {}",
        "};",
        "fn use(self: ?*const T) void { self.?.x(); self.get(); }",
      },
    },
    want = { "a.zig#inner>a.zig#reset", "a.zig#use>a.zig#get" },
  },
  {
    lang = "zig",
    name = "a local called self stands for the container around it",
    files = {
      ["a.zig"] = {
        "const T = struct {",
        "  fn reset() void {}",
        "  fn init() T { var self = T{}; self.reset(); return self; }",
        "};",
      },
    },
    want = { "a.zig#init>a.zig#reset" },
  },
  {
    lang = "zig",
    name = "an import of a sibling container",
    files = {
      ["a.zig"] = {
        "const A = struct {",
        '  const u = @import("u.zig");',
        "  fn a() void { u.up(); }",
        "};",
        "fn go(u: *Other) void { u.up(); }",
      },
      ["u.zig"] = { "pub fn up() void {}" },
    },
    want = { "a.zig#a>u.zig#up" },
  },
  {
    lang = "asm",
    name = "a branch target of the file wins over another file's label",
    files = {
      ["a.s"] = { "main:", "  call helper", "  call other", "  ret", "  helper:", "  ret" },
      ["b.s"] = { ".globl helper", ".globl other", "helper:", "  ret", "other:", "  ret" },
    },
    want = { "a.s#main>b.s#other" },
  },
  {
    lang = "asm",
    name = "a MASM macro with a repeat block",
    files = {
      ["a.asm"] = {
        "helper:",
        "  ret",
        "main:",
        "  ret",
        "foo MACRO x",
        "  REPT 2",
        "  ENDM",
        "  call helper",
        "ENDM",
      },
    },
    want = {},
  },
  {
    lang = "asm",
    name = "a nested macro",
    files = {
      ["a.s"] = {
        "helper:",
        "  ret",
        "main:",
        "  ret",
        ".macro a",
        ".macro b",
        ".endm",
        "  call helper",
        ".endm",
      },
    },
    want = {},
  },
  {
    lang = "asm",
    name = "a NASM %imacro",
    files = {
      ["a.asm"] = {
        "helper:",
        "  ret",
        "main:",
        "  ret",
        "%imacro a 0",
        "  call helper",
        "%endmacro",
      },
    },
    want = {},
  },
  {
    lang = "asm",
    name = "a macro closed by .endmacro",
    files = {
      ["a.s"] = { "helper:", "  ret", ".macro a", ".endmacro", "main:", "  call helper" },
    },
    want = { "a.s#main>a.s#helper" },
  },
  {
    lang = "asm",
    name = "jal to the zero register is a jump",
    files = {
      ["a.s"] = {
        "helper:",
        "  ret",
        "other:",
        "  ret",
        "main:",
        "  jal x0, helper",
        "  jal zero, helper",
        "  jal ra, other",
      },
    },
    want = { "a.s#main>a.s#other" },
  },
  {
    lang = "asm",
    name = "the body of a multi-line #define",
    files = {
      ["a.S"] = {
        "helper:",
        "  ret",
        "other:",
        "  ret",
        "main:",
        "#define CALL_IT \\",
        "  call helper",
        "  call other",
      },
    },
    want = { "a.S#main>a.S#other" },
  },
  {
    lang = "elixir",
    name = "a defp of another module in the same file",
    files = {
      ["a.ex"] = {
        "defmodule A do",
        "  def run do",
        "    B.secret()",
        "    B.open()",
        "  end",
        "end",
        "defmodule B do",
        "  defp secret, do: 1",
        "  def open, do: secret()",
        "end",
      },
    },
    want = { "a.ex#A.run>a.ex#B.open", "a.ex#B.open>a.ex#B.secret" },
  },
  {
    lang = "elixir",
    name = "alias __MODULE__.Foo",
    files = {
      ["a.ex"] = { "defmodule A do", "  alias __MODULE__.Foo", "  def run, do: Foo.x()", "end" },
      ["f.ex"] = { "defmodule Foo do", "  def x, do: 1", "end" },
      ["g.ex"] = { "defmodule A.Foo do", "  def x, do: 1", "end" },
    },
    want = { "a.ex#A.run>g.ex#A.Foo.x" },
  },
  {
    lang = "elixir",
    name = "require as:",
    files = {
      ["a.ex"] = { "defmodule A do", "  require B.Long, as: Foo", "  def run, do: Foo.x()", "end" },
      ["f.ex"] = { "defmodule Foo do", "  def x, do: 1", "end" },
      ["l.ex"] = { "defmodule B.Long do", "  def x, do: 1", "end" },
    },
    want = { "a.ex#A.run>l.ex#B.Long.x" },
  },
  {
    lang = "elixir",
    name = "an import inside quote",
    files = {
      ["a.ex"] = {
        "defmodule A do",
        "  def run do",
        "    quote do",
        "      import B",
        "    end",
        "    x()",
        "  end",
        "end",
      },
      ["b.ex"] = { "defmodule B do", "  def x, do: 1", "end" },
    },
    want = {},
  },
  {
    lang = "erlang",
    name = "another arity is another function",
    files = {
      ["a.erl"] = {
        "-module(a).",
        "run(L) -> length(L).",
        "two(L) -> length(L, L).",
        "length(A, B) -> A + B.",
      },
    },
    want = { "a.erl#two>a.erl#length" },
  },
  {
    lang = "erlang",
    name = "a call inside the module expression",
    files = {
      ["a.erl"] = { "-module(a).", "run() -> (m()):bar(1).", "m() -> lists.", "bar(X) -> X." },
    },
    want = { "a.erl#run>a.erl#m" },
  },
  {
    lang = "ocaml",
    name = "a punned record field is a local",
    files = { ["a.ml"] = { "let f x = x", "let go { f; _ } x = f x" } },
    want = {},
  },
  {
    lang = "ocaml",
    name = "a name of a let pattern is a local",
    files = { ["a.ml"] = { "let f x = x", "let go y = let (f, z) = y in f z" } },
    want = {},
  },
  {
    lang = "ocaml",
    name = "a module the definition names for itself",
    files = {
      ["a.ml"] = {
        "let go x = let module B = Map.Make (String) in B.f x",
        "let go2 (module B : S) x = B.f x",
      },
      ["b.ml"] = { "let f x = x" },
    },
    want = {},
  },
  {
    lang = "ocaml",
    name = "open of a submodule of the file",
    files = {
      ["a.ml"] = {
        "let f x = x",
        "let g x = x",
        "module B = struct let f x = x end",
        "open B",
        "let go x = f x",
        "let go2 x = let open B in f x",
        "let go3 x = g x",
      },
      ["b.ml"] = { "let f x = x" },
    },
    want = { "a.ml#go3>a.ml#g" },
  },
  {
    lang = "ocaml",
    name = "open of a functor application",
    files = {
      ["a.ml"] = { "let add x = x", "module M = Map.Make (String)", "open M", "let go x = add x" },
    },
    want = {},
  },
}

---@param case { files: table<string, string[]> }
---@return string[]
local function edges_of(case)
  local root = vim.fn.tempname():gsub("\\", "/")
  vim.fn.mkdir(root, "p")
  for name, lines in pairs(case.files) do
    vim.fn.writefile(lines, root .. "/" .. name)
  end
  local opts = require("docmap.config").build(root, { source = "." })
  local ir = require("docmap.core.scan").scan(opts)
  vim.fn.delete(root, "rf")
  local found = {}
  for _, e in ipairs(ir.edges or {}) do
    if e.kind == "call" then
      found[#found + 1] = ("%s#%s>%s#%s"):format(e.from:sub(3), e.from_fn, e.to:sub(3), e.to_fn)
    end
  end
  table.sort(found)
  return found
end

return function(H)
  local eq = H.eq

  local function has(lang)
    local ok, added = pcall(vim.treesitter.language.add, lang)
    return ok and added == true
  end
  local parsers = { asm = true }
  if has("zig") then
    parsers.zig = true
  else
    H.no_parser("zig", "calls_no_wrong_edge (zig)")
  end
  if has("ocaml") then
    parsers.ocaml = true
  else
    H.no_parser("ocaml", "calls_no_wrong_edge (ocaml)")
  end
  -- CI builds no Elixir or Erlang grammar (scripts/ci-setup.sh).
  for _, lang in ipairs({ "elixir", "erlang" }) do
    if has(lang) then
      parsers[lang] = true
    else
      print(("n/a  calls_no_wrong_edge (%s): %s parser not installed"):format(lang, lang))
    end
  end

  local got, want = {}, {}
  for _, case in ipairs(CASES) do
    if parsers[case.lang] then
      local head = case.lang .. ", " .. case.name .. ": "
      local expected = vim.list_slice(case.want)
      table.sort(expected)
      got[#got + 1] = head .. table.concat(edges_of(case), " | ")
      want[#want + 1] = head .. table.concat(expected, " | ")
    end
  end
  eq(table.concat(got, "\n"), table.concat(want, "\n"), "calls_no_wrong_edge")
end
