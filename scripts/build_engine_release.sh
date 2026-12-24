#!/usr/bin/env bash
# Build the standalone engine (scripts/package.lua's output) plus the four
# tree-sitter grammars it needs for full fidelity, for whichever platform
# this script is running on, and stage both under $OUT_DIR ready to attach
# to a GitHub Release.
#
# This is not a new recipe -- it is the portability "Step 6" turned into a
# script, because that step proved every command by hand under WSL/Arch first.
# Comments here are the parts specific to
# running this unattended in CI rather than by hand.
#
#   TRIPLE=x86_64-unknown-linux-gnu EXE_EXT= scripts/build_engine_release.sh
#   TRIPLE=x86_64-pc-windows-msvc EXE_EXT=.exe scripts/build_engine_release.sh
#
# Requires on PATH: gcc, curl, git, tar, and a working `make`. Requires a
# PUC Lua on PATH to run scripts/package.lua and scripts/bundle_manifest.lua
# themselves (built from source below, and used for that too -- see "why a
# from-source Lua" further down).

set -euo pipefail

: "${TRIPLE:?set TRIPLE, e.g. x86_64-unknown-linux-gnu or x86_64-pc-windows-msvc}"
: "${EXE_EXT:=}"
: "${OUT_DIR:=release-out}"

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
mkdir -p "$repo/$OUT_DIR"
out="$(cd "$repo/$OUT_DIR" && pwd)"

# What this script takes from the network is fixed here: a file with another sha256 fails the build. lua.org
# resets connections and once handed over a cut tarball that `tar` read from a pipe ("gzip: unexpected end of file",
# five of six release runs red on 2026-11-12): a download is retried, written to a file and checked before use.
# Lua 5.4.8: the sha256 lua.org lists on its download page; dkjson and luastatic: a commit, not `master`.
LUA_SHA256=4f18ddae154e793e46eeab727c59ef1c0c0c2b744e7b94219710d76f530629ae
DKJSON_COMMIT=e72ba0c9f5d8b8746fc306f6189a819dbb5cd0be
DKJSON_SHA256=9d3e5c82dcd572a6a4b764d705f72b948094124b0e338cec0d6dfefea59693b7
LUASTATIC_COMMIT=c3e1b2ef8f998230fb4c47935e4bdcb1610abab5
LUASTATIC_SHA256=6fbd8a529a3e5ec2c8609d09f02dcf12ce2f54bae179a673ff555217343f3388
# the CLI that generates and compiles the grammars; the same version as ci.yml and release-engine.yml
TREE_SITTER_CLI_VERSION=0.27.1

# macOS ships `shasum`, not GNU `sha256sum`; HOST_OS also picks Lua's make target and how a dynamic module is linked.
if command -v sha256sum >/dev/null 2>&1; then SHA256_CHECK=(sha256sum -c -); else SHA256_CHECK=(shasum -a 256 -c -); fi
HOST_OS="$(uname -s)"

# fetch <url> <file> <sha256>
fetch() {
  curl -fsSL --retry 5 --retry-all-errors --retry-delay 3 -o "$2" "$1"
  echo "$3  $2" | "${SHA256_CHECK[@]}" >/dev/null || {
    echo "error: $1 does not have the pinned sha256 $3" >&2
    exit 1
  }
}

# clone_pinned <url> <full commit sha> <dir> [--submodules]: exactly that commit, nothing of the history; the build
# fails when what arrived is another one. Every repository this script compiles comes through here
# (TESTS/release_pins_spec.lua). Where scripts/ci-setup.sh pins the same grammar, the commit is the same. Bump on
# purpose, and check the new sha first: GitHub also serves a commit that exists only in a fork when asked by sha, so
# it must lie on the default branch (`gh api repos/<owner>/<repo>/compare/<branch>...<sha>` says `identical` or
# `behind`, never `diverged`) or be a tag of that repository (`git ls-remote <url>` lists it).
clone_pinned() {
  git init -q "$3"
  git -C "$3" remote add origin "$1"
  git -C "$3" fetch -q --depth 1 origin "$2"
  git -C "$3" checkout -q --detach FETCH_HEAD
  local head
  head="$(git -C "$3" rev-parse HEAD)"
  if [ "$head" != "$2" ]; then
    echo "error: $1 gave $head instead of the pinned $2" >&2
    exit 1
  fi
  if [ "${4:-}" = "--submodules" ]; then
    git -C "$3" submodule update --init --recursive --depth 1 --quiet
  fi
}

echo "== PUC Lua 5.4 from source"
# Not the distro package: Arch's own `lua54` ships no static `.a` at all
# (measured, PORTABILITY.md Step 6), and relying on whatever a given
# runner image happens to package would make this build's correctness
# depend on an image detail nobody here controls. Building from lua.org's
# own tarball is the same commands on every platform this script targets
# and gives full control over exactly what headers the rest of this
# script compiles against.
#
# `linux`/`mingw`, not `generic` — measured, not assumed: `generic` was
# tried first and produces a `lua` that cannot `require()` a C module at
# all ("dynamic libraries not enabled"), because that target defines
# neither `LUA_USE_DLOPEN` nor links `-ldl`/uses `LoadLibrary`. This
# script's own host interpreter needs exactly that: `scripts/package.lua`
# `require()`s `lfs` (dynamically) before it ever gets to producing the
# static bundle.
fetch https://www.lua.org/ftp/lua-5.4.8.tar.gz "$work/lua-5.4.8.tar.gz" "$LUA_SHA256"
tar xzf "$work/lua-5.4.8.tar.gz" -C "$work"
LUA_MAKE=linux
[ -n "$EXE_EXT" ] && LUA_MAKE=mingw
[ "$HOST_OS" = "Darwin" ] && LUA_MAKE=macosx
(
  cd "$work/lua-5.4.8"
  # `${MAKE:-make}` rather than a bare `make`: on Windows this repo's own
  # toolchain reaches a mingw `gcc` by prepending its own bin directory to
  # `PATH`, and doing the same for `/usr/bin` to reach that install's
  # `make.exe` also changes which `bash` a later `bash <script>` resolves
  # to if the caller is itself running under a *different* bash (Git
  # Bash) -- found losing an hour to a bash-vs-bash mismatch that looked
  # exactly like this script failing to see its own arguments. Passing an
  # absolute `MAKE=` avoids ever needing to widen `PATH` for this reason.
  "${MAKE:-make}" "$LUA_MAKE" CC="${CC:-gcc}"
)
LUAINC="$work/lua-5.4.8/src"
LUALIBA="$LUAINC/liblua.a"
LUABIN="$LUAINC/lua"
[ -n "$EXE_EXT" ] && LUABIN="$LUAINC/lua.exe"
test -f "$LUALIBA" || { echo "liblua.a missing after build" >&2; exit 1; }

echo "== lua-tree-sitter (its submodule pins the exact tree-sitter commit it was written against)"
clone_pinned https://github.com/xcb-xwii/lua-tree-sitter ac8c97ac542b7608f253b6ee9d4cff3cfad5a40f "$work/lua-tree-sitter" --submodules

# The published rock's two packaging defects (PORTABILITY.md, "Step 2"):
# vendored ICU headers only arrive with the submodules above, and the
# rockspec's own `incdirs` omits `tree-sitter/lib/src` -- added here as an
# extra -I rather than patching the rockspec, since this script never runs
# `luarocks make` at all (see below).
LTS_SRC=(
  src/init.c src/language.c src/node.c src/parser.c src/point.c
  src/query/init.c src/query/capture.c src/query/cursor.c src/query/match.c
  src/query/quantified_capture.c src/query/runner.c
  src/range/init.c src/range/array.c src/tree.c src/util.c
  tree-sitter/lib/src/lib.c
)
LTS_INC=(-Itree-sitter/lib/include -Iinclude -Itree-sitter/lib/src -I"$LUAINC")

echo "== static lua_tree_sitter.a + lfs.a (for the final bundle)"
mkdir -p "$work/objs"
(
  cd "$work/lua-tree-sitter"
  for f in "${LTS_SRC[@]}"; do
    gcc -O2 -fPIC -c "${LTS_INC[@]}" "$f" -o "$work/objs/$(echo "$f" | tr '/' '_').o"
  done
)
ar rcs "$work/lua_tree_sitter.a" "$work"/objs/*.o

clone_pinned https://github.com/lunarmodules/luafilesystem.git 146ab458e821cd7617892099fe8e6e399b46185c "$work/luafilesystem"
gcc -O2 -fPIC -c -I"$LUAINC" "$work/luafilesystem/src/lfs.c" -o "$work/lfs.o"
ar rcs "$work/lfs.a" "$work/lfs.o"

# `scripts/package.lua` and `scripts/bundle_manifest.lua` are themselves PUC
# Lua programs -- the interpreter that RUNS them needs `require("lfs")` and
# `require("dkjson")` to work *before* any bundling happens, independent of
# the static archives above (which are only for what luastatic links INTO
# the final binary). A dynamic .so/.dll and a plain .lua file cover that.
#
# Windows needs both dynamic builds linked against `$LUALIBA` explicitly:
# a DLL's imports resolve at link time, not load time, so without it this
# fails with "undefined reference to `lua_pushstring`" (found by the
# first real CI run). Linux does not need the link — the host `lua`
# binary was built with `-Wl,-E` (`SYSLIBS="-Wl,-E -ldl"` in its own build
# log) specifically so a lazily-`dlopen`ed module resolves those symbols
# against the *process* — and adding it anyway broke Linux a different
# way, also found by a real run rather than predicted: `make linux`'s
# `liblua.a` is not built with `-fPIC`, and a non-PIC static archive
# cannot be linked into a `-shared` output at all ("relocation ... can
# not be used when making a shared object"). Two real, independently
# discovered failures, one per platform, each ruling out the "just always
# link it" fix that looked simplest after finding the first one.
LTS_LINK_LIBS=()
[ -n "$EXE_EXT" ] && LTS_LINK_LIBS=("$LUALIBA")
# macOS: a dynamic module is `-dynamiclib`, and its Lua symbols resolve against the host `lua` at load time
# (`-undefined dynamic_lookup`), the counterpart of the Linux `-Wl,-E` behaviour described above. Unverified
# until the first real macOS run (release-engine.yml's `macos` job).
SHARED_FLAGS=(-fPIC -shared)
[ "$HOST_OS" = "Darwin" ] && SHARED_FLAGS=(-fPIC -dynamiclib -undefined dynamic_lookup)

echo "== dynamic lfs + dkjson (so the host interpreter running package.lua can require() them)"
# `${A[@]+"${A[@]}"}`: macOS' bash 3.2 treats an empty array as unset under `set -u` (found by the first macOS run).
gcc -O2 "${SHARED_FLAGS[@]}" -I"$LUAINC" "$work/luafilesystem/src/lfs.c" ${LTS_LINK_LIBS[@]+"${LTS_LINK_LIBS[@]}"} -o "$work/lfs.dyn.so"
fetch "https://raw.githubusercontent.com/LuaDist/dkjson/$DKJSON_COMMIT/dkjson.lua" "$work/dkjson.lua" "$DKJSON_SHA256"

echo "== dynamic lua_tree_sitter.so (so bundle_manifest.lua's probe run can see the real treesitter closure)"
(
  cd "$work/lua-tree-sitter"
  gcc -O2 "${SHARED_FLAGS[@]}" "${LTS_INC[@]}" "${LTS_SRC[@]}" ${LTS_LINK_LIBS[@]+"${LTS_LINK_LIBS[@]}"} -o "$work/lua_tree_sitter.dyn.so"
)

echo "== luastatic (a plain Lua script, not a build target)"
fetch "https://raw.githubusercontent.com/ers35/luastatic/$LUASTATIC_COMMIT/luastatic.lua" "$work/luastatic.lua" "$LUASTATIC_SHA256"

echo "== 23 grammars via the tree-sitter CLI"
# The same mechanism .github/workflows/ci.yml's own `tests` job already
# uses for JS/TS/TSX -- `tree-sitter build` needs no separate libtree-sitter
# at all, since a grammar's shared library depends only on the C ABI in
# tree_sitter/parser.h. Simpler than compiling each grammar by hand, and
# already CI-proven for three of the four languages.
TSC=tree-sitter
if ! command -v tree-sitter >/dev/null 2>&1; then
  # Not `npm install -g`: that install's own PATH visibility turned out to
  # be a moving target rather than a portable fact. It "just worked" on a
  # plain Linux runner (ubuntu-latest happens to put its global bin
  # directory on PATH by default), then needed `npm config get prefix` to
  # find inside an MSYS2/MinGW64 shell, and even that broke on the next
  # real run: this environment's own npm reports a `prefix`
  # (`C:\npm\prefix`) that the installed binary was not actually under --
  # apparently a default baked into the `mingw-w64-x86_64-nodejs`
  # package's own npmrc, not the real install location.
  #
  # A local, `--prefix`-pinned install sidesteps all three failures by
  # construction: the destination is a path this script chose and already
  # knows, not one to rediscover afterward by asking npm, reading `PATH`,
  # or guessing a per-platform layout.
  npm install --prefix "$work/npm-local" "tree-sitter-cli@$TREE_SITTER_CLI_VERSION"
  TSC="$work/npm-local/node_modules/.bin/tree-sitter"
  [ -n "$EXE_EXT" ] && TSC="$work/npm-local/node_modules/.bin/tree-sitter.cmd"
fi
mkdir -p "$work/grammars"
GSUF="so"
[ -n "$EXE_EXT" ] && GSUF="dll"
# On Windows `tree-sitter build` compiles with MSVC (cl.exe), whose default /MD links the C runtime from
# VCRUNTIME140.dll: part of the VC++ redistributable, not of Windows, so on a machine without it no grammar loads.
# cl appends `_CL_` after its own arguments, so -MT (written with a dash: MSYS turns a leading / into a path) wins
# over the /MD the CLI passes and links the runtime statically. scripts/check_dll_imports.sh checks the result below.
if [ -n "$EXE_EXT" ]; then
  export _CL_="${_CL_:+$_CL_ }-MT"
fi
clone_pinned https://github.com/tree-sitter-grammars/tree-sitter-lua.git 10fe0054734eec83049514ea2e718b2a56acd0c9 "$work/tree-sitter-lua"
clone_pinned https://github.com/tree-sitter/tree-sitter-javascript.git 58404d8cf191d69f2674a8fd507bd5776f46cb11 "$work/tree-sitter-javascript"
clone_pinned https://github.com/tree-sitter/tree-sitter-typescript.git 75b3874edb2dc714fb1fd77a32013d0f8699989f "$work/tree-sitter-typescript"
clone_pinned https://github.com/tree-sitter-grammars/tree-sitter-zig.git 6479aa13f32f701c383083d8b28360ebd682fb7d "$work/tree-sitter-zig"
clone_pinned https://github.com/tree-sitter/tree-sitter-java.git e10607b45ff745f5f876bfa3e94fbcc6b44bdc11 "$work/tree-sitter-java"
clone_pinned https://github.com/tree-sitter/tree-sitter-c.git d15369af3cb6031badc69eb02c809f5894bd6234 "$work/tree-sitter-c"
clone_pinned https://github.com/tree-sitter/tree-sitter-cpp.git f41e1a044c8a84ea9fa8577fdd2eab92ec96de02 "$work/tree-sitter-cpp"
clone_pinned https://github.com/tree-sitter/tree-sitter-python.git 26855eabccb19c6abf499fbc5b8dc7cc9ab8bc64 "$work/tree-sitter-python"
clone_pinned https://github.com/tree-sitter/tree-sitter-c-sharp.git cac6d5fb595f5811a076336682d5d595ac1c9e85 "$work/tree-sitter-c-sharp"
clone_pinned https://github.com/tree-sitter/tree-sitter-go.git 2346a3ab1bb3857b48b29d779a1ef9799a248cd7 "$work/tree-sitter-go"
clone_pinned https://github.com/tree-sitter/tree-sitter-rust.git 77a3747266f4d621d0757825e6b11edcbf991ca5 "$work/tree-sitter-rust"
clone_pinned https://github.com/tree-sitter/tree-sitter-php.git 58d5643086ae60e93a3746cca648363ee97c8761 "$work/tree-sitter-php"
clone_pinned https://github.com/tree-sitter/tree-sitter-ruby.git ad907a69da0c8a4f7a943a7fe012712208da6dee "$work/tree-sitter-ruby"
clone_pinned https://github.com/fwcd/tree-sitter-kotlin.git d6af96d2e23ef0a8ff5ab512864378cf08fba311 "$work/tree-sitter-kotlin"
clone_pinned https://github.com/UserNobody14/tree-sitter-dart.git 0038280b774b65c1b89ba7fec50624d8baed9fe1 "$work/tree-sitter-dart"
clone_pinned https://github.com/tree-sitter/tree-sitter-scala.git c1e2b1adf4fd4a2db26ffe6956548864d66a282b "$work/tree-sitter-scala"
clone_pinned https://github.com/tree-sitter/tree-sitter-haskell.git 97288e585b0bd44199720280d067fa35bacd81ff "$work/tree-sitter-haskell"
clone_pinned https://github.com/elixir-lang/tree-sitter-elixir.git 8361af680e6a25bd0cf2467f9134e452592fe841 "$work/tree-sitter-elixir"
clone_pinned https://github.com/WhatsApp/tree-sitter-erlang.git 4719fbf419c55d2487899c4f44e50b61a1b3989d "$work/tree-sitter-erlang"
clone_pinned https://github.com/tree-sitter/tree-sitter-ocaml.git a1c562e73ab787dcc69fdc2e5510c53bbce5364f "$work/tree-sitter-ocaml"
clone_pinned https://github.com/alex-pinkus/tree-sitter-swift.git 722a65a4e1d504534a7dde2053cf6d98e746d9b3 "$work/tree-sitter-swift"
# Swift ships no generated parser, unlike every other grammar here, so this
# one grammar needs `generate` before `build`.
#
# `npm ci`: exactly what the lockfile of the pinned commit names.
#
# Three things about this line, each of which cost a failed Windows run:
#
#   * **`"$TSC" generate`, not `npx tree-sitter generate`.** `npx` resolves
#     the CLI by its own rules, and *where npm puts a binary* has been a
#     moving target three times under MSYS2 already -- which is why `$TSC` is
#     pinned to a path this script chose.
#   * **`--ignore-scripts`.** The install exists so `grammar.js` can resolve
#     its own requires. It does *not* exist to compile this grammar's node
#     binding, which is what the postinstall does and what fails here: the
#     parser is generated by `$TSC` and built by `$TSC`, so a native node
#     module is work whose output nothing reads.
#   * **not `--silent`.** Two Windows runs failed on this exact command with
#     nothing whatsoever on stderr, which made "which step died" a guess and
#     cost a round trip each time. A quiet success is not worth a silent
#     failure.
echo "== swift: generate (the one grammar shipping no parser)"
(cd "$work/tree-sitter-swift"   && npm ci --ignore-scripts --no-audit --no-fund   && "$TSC" generate)
"$TSC" build --output "$work/grammars/lua.$GSUF" "$work/tree-sitter-lua"
"$TSC" build --output "$work/grammars/javascript.$GSUF" "$work/tree-sitter-javascript"
"$TSC" build --output "$work/grammars/typescript.$GSUF" "$work/tree-sitter-typescript/typescript"
"$TSC" build --output "$work/grammars/tsx.$GSUF" "$work/tree-sitter-typescript/tsx"
"$TSC" build --output "$work/grammars/zig.$GSUF" "$work/tree-sitter-zig"
"$TSC" build --output "$work/grammars/java.$GSUF" "$work/tree-sitter-java"
"$TSC" build --output "$work/grammars/c.$GSUF" "$work/tree-sitter-c"
"$TSC" build --output "$work/grammars/cpp.$GSUF" "$work/tree-sitter-cpp"
"$TSC" build --output "$work/grammars/python.$GSUF" "$work/tree-sitter-python"
"$TSC" build --output "$work/grammars/c_sharp.$GSUF" "$work/tree-sitter-c-sharp"
"$TSC" build --output "$work/grammars/go.$GSUF" "$work/tree-sitter-go"
"$TSC" build --output "$work/grammars/rust.$GSUF" "$work/tree-sitter-rust"
"$TSC" build --output "$work/grammars/php.$GSUF" "$work/tree-sitter-php/php"
"$TSC" build --output "$work/grammars/ruby.$GSUF" "$work/tree-sitter-ruby"
"$TSC" build --output "$work/grammars/kotlin.$GSUF" "$work/tree-sitter-kotlin"
"$TSC" build --output "$work/grammars/swift.$GSUF" "$work/tree-sitter-swift"
"$TSC" build --output "$work/grammars/dart.$GSUF" "$work/tree-sitter-dart"
"$TSC" build --output "$work/grammars/scala.$GSUF" "$work/tree-sitter-scala"
"$TSC" build --output "$work/grammars/haskell.$GSUF" "$work/tree-sitter-haskell"
"$TSC" build --output "$work/grammars/elixir.$GSUF" "$work/tree-sitter-elixir"
"$TSC" build --output "$work/grammars/erlang.$GSUF" "$work/tree-sitter-erlang"
# OCaml needs two: `.ml` and `.mli` are different languages to the parser.
"$TSC" build --output "$work/grammars/ocaml.$GSUF" "$work/tree-sitter-ocaml/grammars/ocaml"
"$TSC" build --output "$work/grammars/ocaml_interface.$GSUF" "$work/tree-sitter-ocaml/grammars/interface"

echo "== packaging the engine (scripts/package.lua)"
STATIC_LIBS="$work/static-libs"
mkdir -p "$STATIC_LIBS"
cp "$work/lua_tree_sitter.a" "$work/lfs.a" "$STATIC_LIBS/"

# `$work` (from `mktemp -d`) is an *MSYS2-internal* path on Windows --
# `/tmp/tmp.XXXXX`, rooted at wherever MSYS2's own virtual filesystem
# lives (`D:\a\_temp\msys64\tmp\...` on this runner). `bash` and the
# msys2-native tools this script has run so far (gcc, git, curl, cp,
# mkdir) all understand that transparently. `lua.exe` does not: it is a
# genuine Windows binary with no msys2 runtime linked in, and reads an
# environment variable's *value* as plain text -- there is no exec-time
# argv translation the way there is for a bash-invoked command line, so
# it sees the literal string `/tmp/tmp.XXXXX/...` and, on Windows,
# interprets a leading `/` as "root of the current drive": a completely
# different, nonexistent location. `cygpath -m` converts to the real
# Windows path with forward slashes (which Windows' own CRT accepts, so
# no further quoting change is needed downstream).
#
# Found the hard way: `LUA_CPATH`, unconverted, produced a `require('lfs')`
# failure whose own search-path dump showed exactly this split -- default,
# executable-relative entries resolved to real paths; the one entry built
# from `$work` did not.
topath() {
  if [ -n "$EXE_EXT" ]; then
    cygpath -m "$1"
  else
    printf '%s' "$1"
  fi
}
LUAINC_N="$(topath "$LUAINC")"
LUALIBA_N="$(topath "$LUALIBA")"
STATIC_LIBS_N="$(topath "$STATIC_LIBS")"
LUASTATIC_N="$(topath "$work/luastatic.lua")"
GRAMMARS_N="$(topath "$work/grammars")"
WORK_N="$(topath "$work")"

cd "$repo"
LUA_INCDIR="$LUAINC_N" \
LUA_LIBA="$LUALIBA_N" \
DOCMAP_STATIC_LIBS="$STATIC_LIBS_N" \
CC=gcc \
LUASTATIC="$LUASTATIC_N" \
DOCMAP_TS_DIR="$GRAMMARS_N" \
LUA_CPATH="$WORK_N/?.dyn.so;;" \
LUA_PATH="$WORK_N/?.lua;;" \
"$LUABIN" scripts/package.lua --out=build --keep
# --out must be relative -- scripts/package.lua computes several paths as
# `cwd .. "/" .. out_dir` unconditionally (PORTABILITY.md, Step 6); staying
# relative and cd-ing into $repo first sidesteps that rather than teaching
# the script a case nothing else needs.

# REQUIRE_CAPABILITIES (space-separated, e.g. "rules"): fail the build when
# the bundled binary's `--capabilities` does not list each of them. A soft
# dependency missing from the bundle degrades the binary quietly (rules.nvim
# absent -> no `rules`); the release must not publish such a binary as if it
# were complete. Only the `capabilities` array is searched, not the route list.
if [ -n "${REQUIRE_CAPABILITIES:-}" ]; then
  echo "== checking --capabilities for: $REQUIRE_CAPABILITIES"
  # Probe in isolation: the binary's soft-dependency lookup also tries
  # $RULES_NVIM_DIR and cwd-relative `../.deps/rules.nvim` / `../../rules.nvim`
  # (self_root is relative inside a luastatic binary), so a probe from $repo
  # or with that variable set could report `rules` for a bundle lacking it.
  # From an empty dir nested under $work, only compiled-in modules count.
  probe_cwd="$work/caps-probe/a/b"
  mkdir -p "$probe_cwd"
  caps_json="$(cd "$probe_cwd" && unset RULES_NVIM_DIR && "$repo/build/docmap$EXE_EXT" --capabilities)"
  caps_list="$(printf '%s' "$caps_json" | tr -d '\r\n' | sed -n 's/.*"capabilities":\[\([^]]*\)\].*/\1/p')"
  echo "capabilities: [$caps_list]"
  for cap in $REQUIRE_CAPABILITIES; do
    case ",$caps_list," in
      *",\"$cap\","*) ;;
      *)
        echo "error: the bundled engine does not report capability '$cap'" >&2
        exit 1
        ;;
    esac
  done
fi

if [ -n "$EXE_EXT" ]; then
  echo "== grammar imports (KERNEL32 and the Universal CRT only)"
  bash "$repo/scripts/check_dll_imports.sh" "$work/grammars"/*."$GSUF"
fi

echo "== call edges of the fixtures, scanned by the built engine"
bash "$repo/scripts/check_engine_calls.sh" "$repo/build/docmap$EXE_EXT" "$GRAMMARS_N"

echo "== staging release assets"
mkdir -p "$out"
cp "build/docmap$EXE_EXT" "$out/docmap-$TRIPLE$EXE_EXT"
tar czf "$out/grammars-$TRIPLE.tar.gz" -C "$work/grammars" .

echo "done:"
ls -la "$out"
