#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for platform in iOS tvOS watchOS visionOS; do
    options=(-quiet -configuration Release -destination "generic/platform=$platform Simulator" CODE_SIGNING_ALLOWED=NO ARCHS=arm64)
    for scheme in CoreC EBML2 Matroska2; do
        xcodebuild "${options[@]}" -scheme "$scheme" -derivedDataPath "$work/root" build
    done
    (cd Native && xcodebuild "${options[@]}" -scheme MatroskaNative -derivedDataPath "$work/native" build)
    echo "Built Swift and native libraries for $platform Simulator"
done
