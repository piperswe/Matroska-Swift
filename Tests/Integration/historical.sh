#!/usr/bin/env bash
# Run the historical rows whose original media has been publicly identified.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
bin=$(cd "$1" && pwd)
mkdir -p "$2"
cache=$(cd "$2" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
name=A_Digital_Media_Primer_For_Geeks-360p.webm
if [[ ! -f "$cache/$name" && "${3:-}" == --fetch ]]; then
    curl -fsSL --retry 3 "https://ftp.gnu.org/pub/video/$name" -o "$work/$name"
    mv "$work/$name" "$cache/$name"
fi
echo "37f8dbfa4a28ec9000c02bcbbe2e9e1e3e051d854ed85478ae177de9e14e0c17  $cache/$name" | shasum -a 256 -c -
awk -F '"' -v name="$name" '$2 == name' "$root/Sources/mkcleanreg/Resources/regression.mkc" > "$work/public.mkc"
[[ $(wc -l < "$work/public.mkc") -eq 6 ]]
"$bin/mkcleanreg" "$work/public.mkc" --quiet --corpus "$cache"
