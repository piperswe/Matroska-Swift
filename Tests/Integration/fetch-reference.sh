#!/usr/bin/env bash
set -euo pipefail
destination=$1
revision=d69761114b79c1dfcb2226ceca84452835e745c3
archive=$(mktemp)
trap 'rm -f "$archive"' EXIT
curl -fsSL --retry 3 "https://codeload.github.com/Matroska-Org/foundation-source/tar.gz/$revision" -o "$archive"
echo "2c35102ed7b95db6429d168256465d6f15af10c9020138ae1d7f651d280923a9  $archive" | shasum -a 256 -c -
mkdir "$destination"
tar xzf "$archive" -C "$destination" --strip-components=1
