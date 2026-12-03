#!/usr/bin/env bash
# Usage: playback.sh <release bin path> <fixture cache> [--fetch]
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
bin=$(cd "$1" && pwd)
mkdir -p "$2"
cache=$(cd "$2" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
rev=e6965e5ca666322ed93e2748a10a4f132309e005
for n in {1..8}; do
    name=test$n.mkv
    if [[ ! -f "$cache/$name" && "${3:-}" == --fetch ]]; then
        curl -fsSL --retry 3 "https://raw.githubusercontent.com/ietf-wg-cellar/matroska-test-files/$rev/test_files/$name" -o "$work/$name"
        mv "$work/$name" "$cache/$name"
    fi
done
(cd "$cache" && shasum -a 256 -c "$root/Tests/Reference/playback.sha256")
for n in {1..8}; do
    flags=(--quiet)
    if [[ $n == 4 ]]; then flags+=(--live); fi
    status=0
    "$bin/mkvalidator" "${flags[@]}" "$cache/test$n.mkv" > "$work/test$n.log" 2>&1 || status=$?
    # All eight originals contain track metadata outside their declared profile.
    [[ $status == 255 ]] || { echo "test$n returned $status" >&2; exit 1; }
done
(cd "$work" && shasum -a 256 -c "$root/Tests/Reference/validator.sha256")
