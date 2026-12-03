#!/usr/bin/env python3
"""Compare public function declarations with exports of the native Swift library."""

import argparse
import json
from pathlib import Path
import platform
import subprocess
import sys


HEADERS = {
    "Core-C arrays": ["corec/array/array.h", "corec/memheap.h"],
    "Core-C strings": ["corec/str/str.h"],
    "Core-C charsets": ["corec/helpers/charconvert/charconvert.h"],
    "Core-C dates": ["corec/helpers/date/date.h"],
    "Core-C files": ["corec/helpers/file/streams.h"],
    "Core-C nodes": ["corec/node/node.h", "corec/node/nodetree.h"],
    "Core-C parser": ["corec/helpers/parser/parser.h", "corec/helpers/parser/strtab.h", "corec/helpers/parser/strtypes.h"],
    "EBML": ["ebml2/ebml.h"],
    "Matroska": ["matroska2/matroska.h"],
}


def declarations(headers, include):
    source = "\n".join(f"#include <{header}>" for header in ["corec/corec.h", *headers])
    result = subprocess.run(
        ["clang", "-x", "c", "-std=gnu11", "-include", "strings.h", "-I", str(include),
         "-Xclang", "-ast-dump=json", "-fsyntax-only", "-"],
        input=source, text=True, stdout=subprocess.PIPE, check=True,
    )
    return {entry["name"] for entry in json.loads(result.stdout)["inner"]
            if entry["kind"] == "FunctionDecl" and entry.get("storageClass") != "static"}


def symbols(path):
    result = subprocess.check_output(["nm", "-gP", path], text=True)
    names = {fields[0] for line in result.splitlines()
             if len(fields := line.split()) >= 2 and fields[1] in {"T", "W"}}
    if platform.system() == "Darwin":
        return {name.removeprefix("_") for name in names}
    return names


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("library", type=Path)
    parser.add_argument("reference", type=Path, help="CMake build of the pinned C source")
    parser.add_argument("--strict", action="store_true", help="fail on any missing Core-C function too")
    options = parser.parse_args()
    archives = {p.stem: p for p in options.reference.rglob("*.a")}
    native = symbols(options.library)
    include = Path(__file__).resolve().parents[2] / "Native/Sources/FoundationABI/include"
    public = declarations([h for headers in HEADERS.values() for h in headers], include)
    accounted = set()
    complete = True
    targets = ["corec_array", "corec_str", "corec_charconvert", "corec_date", "corec_file",
               "corec_node", "corec_parser", "ebml2", "matroska2"]
    for name, target in zip(HEADERS, targets):
        path = archives.get("lib" + target)
        if path is None:
            parser.error(f"missing reference archive for {target}")
        expected = public & symbols(path)
        missing = expected - native
        accounted.update(expected)
        print(f"{name}: {len(expected) - len(missing)}/{len(expected)}")
        if missing:
            print("  " + " ".join(sorted(missing)))
        if (options.strict or name in {"EBML", "Matroska"}) and (not expected or missing):
            complete = False
    print(f"Total: {len(accounted & native)}/{len(accounted)}")
    return 0 if complete else 1


if __name__ == "__main__":
    sys.exit(main())
