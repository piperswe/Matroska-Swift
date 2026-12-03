#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
test_targets=$(swift package describe --type json | python3 -c '
import json
import pathlib
import re
import sys

package = json.load(sys.stdin)
if package["dependencies"] or any(t["module_type"] != "SwiftTarget" for t in package["targets"]):
    sys.exit("The root package must contain only Swift targets and have no external dependencies.")
override = re.compile(
    r"@(?:safe|unsafe|preconcurrency|_silgen_name|_cdecl)\b|@unchecked\s+Sendable|"
    r"\bnonisolated\(unsafe\)|\bunowned\(unsafe\)|@exclusivity\(unchecked\)|\bunsafeFlags\b|"
    r"(?<![-.\w])unsafe[ \t]+(?=[(\w.])"
)
for source in [pathlib.Path("Package.swift"), *pathlib.Path("Sources").rglob("*.swift"),
               *pathlib.Path("Tests").rglob("*.swift")]:
    for number, line in enumerate(source.read_text().splitlines(), 1):
        code = line.split("//", 1)[0]
        if override.search(code):
            sys.exit(f"{source}:{number}: explicit memory safety override")
for target in package["targets"]:
    if target["type"] == "test":
        print(target["name"])
')
flags=(-Xswiftc -strict-memory-safety -Xswiftc -Werror -Xswiftc StrictMemorySafety)
swift build "${flags[@]}"
# SwiftPM 6.2 emits a C open() call in its generated Linux test runner.
# Compile the package's test targets strictly before running the suites.
while IFS= read -r target; do
    swift build --target "$target" "${flags[@]}"
done <<< "$test_targets"
swift test
