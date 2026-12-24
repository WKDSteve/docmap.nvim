#!/usr/bin/env bash
#
# Prepares a hosted CI leg for the pipeline (`ci.workflow.setup` of .testing.lua runs it before `scripts/ci.sh`):
#
#   scripts/ci-setup.sh parsers   every hosted leg: builds the tree-sitter grammars the call specs need into
#                                 .deps/ts-parsers and names the directory in $GITHUB_ENV (DOCMAP_TS_PARSERS_DIR,
#                                 which TESTS/minimal_init.lua appends to the runtimepath)
#   scripts/ci-setup.sh linux     the ubuntu leg with the whole profile: PUC Lua 5.4 with lfs and dkjson for the step
#                                 `standalone`, and ../lib.nvim beside the checkout for the step `map`
#
# Nothing here runs on a developer's machine: a local run finds its own parsers, Lua and sibling checkouts.

set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"

# The grammars, pinned by commit (third-party code that is compiled and loaded by the specs). All of them ship a
# generated parser.c, so `tree-sitter build` (compile) is enough, never `tree-sitter generate`. Bump on purpose.
#   javascript, typescript (+tsx): the ECMAScript backend; go: go_calls_spec.lua, the only gate on the package-scope
#   resolver; python: python_calls_spec.lua (methods_need_receiver, imports); rust: rust_calls_spec.lua (`::` paths);
#   cpp (v0.23.4): c_calls_spec.lua, lang_cfamily_spec.lua and the C++ part of lang_line_header_spec.lua. No entry for
#   c: Neovim ships that parser. A grammar named here that is missing under CI is red where a spec asks
#   `H.no_parser` (TESTS/harness.lua), not "n/a".
#   java, scala, c_sharp (v0.23.5), php, ruby: the *_calls_spec.lua and *_bindings_spec.lua of these languages.
#   haskell, ocaml (+ocaml_interface), zig: lang_*_spec.lua and *_calls_spec.lua; the revisions nvim-treesitter pins.
# Only grammars of the GitHub organisations tree-sitter and tree-sitter-grammars are built here. Not here: swift,
# kotlin, dart, elixir and erlang (the grammars used elsewhere are not from those two, and swift's ships no generated
# parser.c), so their specs print "n/a" themselves instead of asking `H.no_parser`.
GRAMMARS=(
  "javascript 58404d8cf191d69f2674a8fd507bd5776f46cb11"
  "typescript 75b3874edb2dc714fb1fd77a32013d0f8699989f"
  "go 2346a3ab1bb3857b48b29d779a1ef9799a248cd7"
  "python 26855eabccb19c6abf499fbc5b8dc7cc9ab8bc64"
  "rust 77a3747266f4d621d0757825e6b11edcbf991ca5"
  "cpp f41e1a044c8a84ea9fa8577fdd2eab92ec96de02"
  "java e10607b45ff745f5f876bfa3e94fbcc6b44bdc11"
  "scala c1e2b1adf4fd4a2db26ffe6956548864d66a282b"
  "c_sharp cac6d5fb595f5811a076336682d5d595ac1c9e85"
  "php 58d5643086ae60e93a3746cca648363ee97c8761"
  "ruby ad907a69da0c8a4f7a943a7fe012712208da6dee"
  "haskell 98aedbd2d6947a168ba3ba3755d70b0cb6b78395"
  "ocaml a1c562e73ab787dcc69fdc2e5510c53bbce5364f"
  "zig 6479aa13f32f701c383083d8b28360ebd682fb7d"
)

# repo_of <name>: the GitHub repository of a grammar, tree-sitter's own unless named here.
repo_of() {
  case "$1" in
    c_sharp) echo "tree-sitter/tree-sitter-c-sharp" ;;
    zig) echo "tree-sitter-grammars/tree-sitter-zig" ;;
    *) echo "tree-sitter/tree-sitter-$1" ;;
  esac
}

# fetch <owner/repo> <commit> <dir>: exactly that commit, nothing else of the history.
fetch() {
  git init -q "$3"
  git -C "$3" fetch -q --depth 1 "https://github.com/$1.git" "$2"
  git -C "$3" checkout -q FETCH_HEAD
}

parsers() {
  command -v tree-sitter >/dev/null 2>&1 || {
    echo "ci-setup: tree-sitter is not on PATH (ci.workflow.packages installs tree-sitter-cli)" >&2
    exit 1
  }
  local src="${RUNNER_TEMP:-$ROOT/.deps}/grammars"
  local out="$ROOT/.deps/ts-parsers/parser"
  mkdir -p "$src" "$out"
  local entry name sha
  for entry in "${GRAMMARS[@]}"; do
    name="${entry% *}"
    sha="${entry#* }"
    fetch "$(repo_of "$name")" "$sha" "$src/$name"
    if [[ "$name" == "typescript" ]]; then
      tree-sitter build --output "$out/typescript.so" "$src/typescript/typescript"
      tree-sitter build --output "$out/tsx.so" "$src/typescript/tsx"
    elif [[ "$name" == "php" ]]; then
      # The repository holds two grammars; `php` is the one with embedded HTML.
      tree-sitter build --output "$out/php.so" "$src/php/php"
    elif [[ "$name" == "ocaml" ]]; then
      tree-sitter build --output "$out/ocaml.so" "$src/ocaml/grammars/ocaml"
      tree-sitter build --output "$out/ocaml_interface.so" "$src/ocaml/grammars/interface"
    else
      tree-sitter build --output "$out/$name.so" "$src/$name"
    fi
  done
  echo "DOCMAP_TS_PARSERS_DIR=$ROOT/.deps/ts-parsers" >>"${GITHUB_ENV:-/dev/null}"
  ls -l "$out"
}

linux() {
  # The standalone build under a PUC Lua, not LuaJIT (scripts/ci.lua looks for lua5.4 first).
  sudo apt-get update -q
  sudo apt-get install -y lua5.4 liblua5.4-dev luarocks
  sudo luarocks --lua-version=5.4 install luafilesystem
  sudo luarocks --lua-version=5.4 install dkjson
  lua5.4 -e "require('lfs') require('dkjson') print('lua5.4 with lfs and dkjson')"
  # `.docmap.json` resolves lib.nvim at ../lib.nvim; without it the map is generated with other external links and
  # the step `map` calls the committed one stale. A symlink to the checkout below .deps/, not a second clone.
  if [[ ! -e ../lib.nvim ]]; then
    ln -s "$ROOT/.deps/lib.nvim" ../lib.nvim
  fi
}

case "${1:-}" in
  parsers) parsers ;;
  linux) linux ;;
  *)
    echo "usage: scripts/ci-setup.sh parsers|linux" >&2
    exit 2
    ;;
esac
