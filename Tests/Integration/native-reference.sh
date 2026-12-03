#!/usr/bin/env bash
# Link independent C clients against both implementations using the pinned release archives.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
bin=$(cd "$1" && pwd)
ref=$(cd "$2" && pwd)
dest=$3
mkdir -p "$dest"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
archives=("$ref"/corec/corec/*.a "$ref"/corec/corec/helpers/*.a)
case $(uname -s) in
    Darwin) libraries=("${archives[@]}" -framework CoreFoundation) ;;
    Linux) libraries=(-Wl,--start-group "${archives[@]}" -Wl,--end-group -lm -lpthread) ;;
    *) echo "Unsupported reference platform" >&2; exit 1 ;;
esac
"${CC:-clang}" -std=gnu11 -include strings.h -I"$root/Native/Sources/FoundationABI/include" \
    "$root/Tests/Integration/native-nodes.c" "${libraries[@]}" -o "$work/reference-nodes"
"$work/reference-nodes"
"${CC:-clang}" "$ref/mkvalidator/CMakeFiles/mkvalidator.dir/mkvalidator.c.o" \
    -L"$bin" "-Wl,-rpath,$bin" -lMatroskaNative -o "$dest/mkvalidator"
fixture="$root/Tests/Matroska2Tests/Fixtures/pcm.mka"
# The stock Linux reference executable faults on this fixture. Check its macOS
# reference transcript on both platforms, and refresh the comparison on macOS.
printf '\rWRN801: The segment has no SeekHead section\r\n' > "$work/expected.log"
if [[ $(uname -s) == Darwin ]]; then
    "$ref/mkvalidator/pkg_bin/mkvalidator" --quiet "$fixture" > "$work/reference.log" 2>&1
    cmp "$work/expected.log" "$work/reference.log"
fi
"$dest/mkvalidator" --quiet "$fixture" > "$work/swift.log" 2>&1
cmp "$work/expected.log" "$work/swift.log"
