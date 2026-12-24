#!/usr/bin/env bash
#
# Scans the call fixtures with a built engine and counts the call edges of each map:
#
#   scripts/check_engine_calls.sh <engine> <folder of the compiled grammars>
#
# The specs scan the same fixtures inside Neovim. Only this run has the engine's own tree-sitter binding under the
# language backends, where a node method Neovim has and the binding does not stops the scan. Every grammar comes from
# the release build itself; nothing is fetched here. TESTS/engine_calls_spec.lua holds the counts to the fixtures.

set -euo pipefail

if [ $# -ne 2 ]; then
  echo "usage: check_engine_calls.sh <engine> <grammars>" >&2
  exit 2
fi
engine="$(cd "$(dirname "$1")" && pwd)/$(basename "$1")"
export DOCMAP_TS_DIR="$2"
fixtures="$(cd "$(dirname "$0")/.." && pwd)/TESTS/fixtures"

# <fixture> <call edges>
CALLS=(
  "javacalls 10"
  "kotlincalls 10"
  "scalacalls 10"
  "cscalls 11"
  "swiftcalls 9"
  "phpcalls 16"
  "rubycalls 18"
  "dartcalls 15"
  "hscalls 9"
  "mlcalls 8"
  "excalls 10"
  "erlcalls 6"
  "zigcalls 8"
  "asmcalls 4"
)

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
failed=0
for entry in "${CALLS[@]}"; do
  name="${entry% *}"
  want="${entry#* }"
  # A copy: the engine writes docs/map below the project.
  cp -r "$fixtures/$name" "$work/$name"
  if ! (cd "$work/$name" && "$engine" . --source=. --sarif=out.sarif) >"$work/log" 2>&1; then
    echo "error: $name: the engine failed" >&2
    tail -n 20 "$work/log" >&2
    failed=1
    continue
  fi
  got="$(grep -o '"kind":"call"' "$work/$name/docs/map/module_map.json" | wc -l | tr -d ' ' || true)"
  if [ "$got" = "$want" ]; then
    echo "  ok: $name, $got call edges"
  else
    echo "error: $name: $got call edges, expected $want" >&2
    failed=1
  fi
done

# `--at` answers from the map of a project: 0 when a node holds the position.
if (cd "$work/zigcalls" && "$engine" . --source=. --at=src/main.zig:1) >"$work/log" 2>&1; then
  echo "  ok: --at"
else
  echo "error: --at failed" >&2
  tail -n 20 "$work/log" >&2
  failed=1
fi
exit "$failed"
