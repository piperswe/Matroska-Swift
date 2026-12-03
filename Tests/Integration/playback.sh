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
while IFS=$'\t' read -r mode file expected digest; do
    [[ $mode == mode ]] && continue
    flags=(--quiet)
    case $mode in
        normal) if [[ $file == test4.mkv ]]; then flags+=(--live); fi ;;
        live) flags+=(--live) ;;
        quick) flags+=(--quick) ;;
        quick-errors) flags+=(--quick --no-warn) ;;
        details) flags+=(--details) ;;
        divx) flags+=(--divx) ;;
        *) echo "Unknown validator mode $mode" >&2; exit 1 ;;
    esac
    status=0
    "$bin/mkvalidator" "${flags[@]}" "$cache/$file" > "$work/output" 2>&1 || status=$?
    if [[ $status != "$expected" ]] || ! echo "$digest  $work/output" | shasum -a 256 -c - >/dev/null; then
        cat "$work/output" >&2
        echo "$file ($mode) returned $status, expected exit $expected and SHA-256 $digest" >&2
        exit 1
    fi
done < "$root/Tests/Reference/validator.tsv"
echo "All playback validator transcripts and exit codes matched."
