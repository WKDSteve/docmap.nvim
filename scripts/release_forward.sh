#!/usr/bin/env bash
#
# May this commit replace the rolling release? Prints `publish=true` or `publish=false` for $GITHUB_OUTPUT, the
# reason goes to stderr:
#
#   scripts/release_forward.sh <owner/repo> <commit>
#
# The release only moves forward. An older run started again must not put its engine over a newer one: that is no
# failure, the release is just left alone. Which commit a release was built from stands in its text ("Built from
# <sha>"). A release that does not say so, or names a commit that is gone or no longer on main, cannot be compared:
# it is replaced, or nothing would ever be published again. No answer from GitHub is an error (exit 1): run the job
# again.

set -euo pipefail

if [ $# -ne 2 ]; then
  echo "usage: release_forward.sh <owner/repo> <commit>" >&2
  exit 2
fi
repo="$1"
new="$2"

# ask <text of an expected no> <gh arguments>: stdout of gh; 3 when GitHub answers with that no, 1 without an answer.
ask() {
  local no="$1" try err
  shift
  err="$(mktemp)"
  for try in 1 2 3; do
    if gh "$@" 2>"$err"; then
      rm -f "$err"
      return 0
    fi
    if grep -qF "$no" "$err"; then
      rm -f "$err"
      return 3
    fi
    sleep "${RELEASE_FORWARD_WAIT:-10}"
  done
  echo "error: no answer from GitHub: $(tr '\n' ' ' <"$err")" >&2
  rm -f "$err"
  return 1
}

# answer <true|false> <reason>
answer() {
  echo "$2" >&2
  echo "publish=$1"
  exit 0
}

# compare <base> <head>: ahead, identical, behind or diverged, how <head> stands to <base>.
compare() {
  ask "HTTP 404" api "repos/$repo/compare/$1...$2" --jq .status
}

rc=0
body="$(ask "release not found" release view standalone-latest --repo "$repo" --json body --jq .body)" || rc=$?
[ "$rc" -ne 1 ] || exit 1
[ "$rc" -ne 3 ] || answer true "there is no release yet: publishing $new"

old="$(printf '%s\n' "$body" | sed -nE 's/.*Built from ([0-9a-f]{40})([^0-9a-f].*)?$/\1/p' | head -n 1)"
[ -n "$old" ] || answer true "the release does not say which commit it was built from: publishing $new"

status="$(compare "$old" "$new")" || rc=$?
[ "$rc" -ne 1 ] || exit 1
[ "$rc" -ne 3 ] || answer true "the commit of the release ($old) cannot be read any more: publishing $new"
case "$status" in
  ahead | identical) answer true "$new follows $old: publishing it" ;;
  behind) answer false "SKIPPED: the release is newer ($old) than $new and stays" ;;
esac

# Side by side: main was rewritten. The commit that is still on it counts.
main="$(compare "$old" main)" || rc=$?
[ "$rc" -eq 0 ] || exit 1
case "$main" in
  ahead | identical) answer false "SKIPPED: $new does not follow the commit of the release ($old), which stays" ;;
esac
answer true "the commit of the release ($old) is no longer on main: publishing $new"
