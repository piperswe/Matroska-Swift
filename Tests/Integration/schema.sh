#!/usr/bin/env bash
set -euo pipefail
bin=$1
upstream=$2
root=$(cd "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
schema="$root/Tests/Reference/ebml_matroska.xml"
"$bin/spectool" swift "$schema" "$work/schema.swift"
cmp "$work/schema.swift" "$root/Sources/Matroska2/SchemaRows.swift"
"$bin/spectool" c "$schema" "$work/matroska_sem.c"
"$bin/spectool" header "$schema" "$work/matroska_sem.h"
for pair in "libmatroska2/matroska_sem.c" "libmatroska2/matroska2/matroska_sem.h"; do
  # The original checkout uses CRLF on some platforms.
  tr -d '\r' < "$upstream/$pair" > "$work/reference"
  tr -d '\r' < "$work/$(basename "$pair")" > "$work/generated"
  cmp "$work/reference" "$work/generated"
done
"$bin/spectool" docs "$schema" "$work/docs"
xsltproc --nonet -o "$work/reference" "$upstream/spectool/ebmlschema2drupaltable.xsl" "$schema"
cmp "$work/reference" "$work/docs"
cat > "$work/table.xml" <<'EOF'
<table>
  <element name="EBML" id="0x1A45DFA3" type="master" level="0" mandatory="1" minver="1">Top &amp; <b>some</b> words.</element>
  <element name="Void" id="0xEC" type="binary" level="-1" minver="2" maxver="3" webm="1">
    <p>Text</p>
    <!-- note -->
  </element>
  <element name="Extras" id="0xED" type="unknown" level="11" default="" recursive="1"/>
</table>
EOF
"$bin/spectool" docs "$work/table.xml" "$work/docs"
xsltproc --nonet -o "$work/reference" "$upstream/spectool/ebmlschema2drupaltable.xsl" "$work/table.xml"
cmp "$work/reference" "$work/docs"
