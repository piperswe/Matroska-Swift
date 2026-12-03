#!/usr/bin/env bash
# Pass the native SwiftPM bin path and an extracted pinned foundation-source tree.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
bin=$1
upstream=$2
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
compiler=("${CC:-clang}" -std=gnu11 -include strings.h -I"$root/Native/Sources/FoundationABI/include" -L"$bin" "-Wl,-rpath,$bin")
for name in string_test file_test node_test; do
    "${compiler[@]}" "$upstream/corec/tests/$name.c" -lMatroskaNative -o "$work/$name"
    "$work/$name" > "$work/$name.log"
    if grep -q failed "$work/$name.log"; then cat "$work/$name.log"; exit 1; fi
done
"${compiler[@]}" "$root/Tests/Integration/native-client.c" -lMatroskaNative -o "$work/client"
"$work/client" "$root/Tests/Matroska2Tests/Fixtures/pcm.mka"
"${compiler[@]}" "$root/Tests/Integration/native-arrays.c" -lMatroskaNative -o "$work/arrays"
"$work/arrays"
"${compiler[@]}" "$root/Tests/Integration/native-frames.c" -lMatroskaNative -o "$work/frames"
"$work/frames" "$root/Tests/Matroska2Tests/Fixtures/pcm.mka"
"${compiler[@]}" "$root/Tests/Integration/native-text.c" -lMatroskaNative -o "$work/text"
"$work/text"
"${compiler[@]}" "$root/Tests/Integration/native-nodes.c" -lMatroskaNative -o "$work/nodes"
"$work/nodes"
echo "All three upstream C drivers and all five downstream clients passed."
