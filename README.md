# Matroska for Swift

This Swift 6.1 package reads, validates and rewrites EBML, Matroska and WebM files. Its upstream reference is the Matroska Foundation’s C implementation at revision `d69761114b79c1dfcb2226ceca84452835e745c3`. The port is in progress. [Upstream source](https://github.com/Matroska-Org/foundation-source/tree/d69761114b79c1dfcb2226ceca84452835e745c3)

## Using the libraries

Add the package to your SwiftPM dependencies and select the product you need.

| Product | Contents |
| --- | --- |
| `CoreC` | Byte sources, node trees, string tables, character conversion, dates, formatting and ordered array lookup |
| `EBML2` | Variable-length integers, schema-aware element scanning, typed values, CRCs and writing |
| `Matroska2` | Matroska schema, segment and track indexing, block lacing, content decoding and validation |

```swift
import Foundation
import Matroska2

func inspect(_ url: URL) throws {
    let document = try MatroskaDocument(FileSource(url))
    for segment in document.roots where segment.id == 0x18538067 {
        for track in try document.tracks(in: segment) {
            print(track.number, track.codec)
        }
    }
    for issue in try document.validate() { print(issue) }
}
```

The document index keeps element headers and offsets in memory. Reading a frame, attachment or metadata value is a separate operation. For a sequential header walk, use `EBMLReader.scan`. Strict parsing throws on malformed element boundaries. With `recovering: true`, the document records the byte ranges it skipped while locating the next element.

The libraries build for macOS, Linux, iOS, tvOS, watchOS and visionOS. The command-line tools run on macOS and Linux. Linux builds use the system zlib development package. The package includes bzip2, a Swift LZO1X decoder and a Swift Vorbis setup reader for packet timing.

## Command-line tools

```sh
swift build -c release
swift run mkvalidator --quiet input.mkv
swift run mkvtree --pos input.mkv
swift run mkclean input.mkv output.mkv
swift run mkparts --split concatenated.mkv
```

`ebmltree` inspects generic EBML. `spectool` generates Swift schema rows, foundation C semantics, the public C header and the legacy documentation table. C, header and documentation generation require `xsltproc`. The checked-in XML reproduces the generated C and header at the pinned foundation revision. [Schema source](https://github.com/ietf-wg-cellar/matroska-specification/blob/f218145fd36a4a19715f139e941bf9bb1fa6c17f/ebml_matroska.xml)

The optional [Native package](Native/Package.swift) produces the `MatroskaNative` dynamic library. Its installed-style headers live in `Native/Sources/FoundationABI/include`. The [downstream C client](Tests/Integration/native-client.c) reads tracks from a Matroska file, writes and rereads EBML through caller-owned memory, checks element positions, and detects a changed CRC through the public C headers. The [frame client](Tests/Integration/native-frames.c) seeks to PCM samples using a partial read, links tracks, builds cue and seek entries, and round-trips laced frames with header stripping. The [array client](Tests/Integration/native-arrays.c) exercises ordinary and custom heaps, sorting and FIFO compaction. The [export audit](Tests/Integration/native-exports.py) compares the public C function declarations with symbols from the pinned reference archives. On macOS the native library exports 539 of 597 functions, including all 69 EBML and 322 Matroska functions. Core-C node registration and reflection, four parser functions, and some virtual methods remain incomplete. The count measures linkage. The integration tests exercise behavior.

## Testing

```sh
swift test
swift test -c release
swift build -c release --package-path Native
swift run -c release mkcleanreg Tests/Reference/pcm.mkc --quiet --corpus Tests/Matroska2Tests/Fixtures
```

CI also compiles the original three C test drivers against the native library, regenerates the schema files, compares validator transcripts for all eight public playback files, and cross-builds the libraries for four Apple simulator SDKs. The playback script accepts an existing media cache. Passing `--fetch` downloads missing files and verifies their SHA-256 digests. [Public playback suite](https://github.com/ietf-wg-cellar/matroska-test-files/tree/e6965e5ca666322ed93e2748a10a4f132309e005)

The historical `mkcleanreg` manifest contains 181 size and MD5 comparisons across 35 inputs. To run it, build the release tools and pass `--corpus /path/to/media` to `mkcleanreg`. The runner lists every unavailable input and exits unsuccessfully when any row is missing or fails. The 12 checked-in PCM comparisons use output sizes and hashes from the pinned C executable.

Both the C and Swift tools reproduce all six historical outputs for one publicly identified input. Run `Tests/Integration/historical.sh <release-bin> <cache> --fetch` to verify them. The 2010 GNU archive copy of *A Digital Media Primer for Geeks* has SHA-256 `37f8dbfa4a28ec9000c02bcbbe2e9e1e3e051d854ed85478ae177de9e14e0c17`. The 34 remaining original inputs are unverified. [GNU archive](https://ftp.gnu.org/pub/video/A_Digital_Media_Primer_For_Geeks-360p.webm)

The original cleaner’s byte layout, remux policies and validation rules are only partially reproduced. Passing library tests or opening a rewritten file does not establish full upstream compatibility. License notices for the foundation source, generated schema, bzip2, LZOkay, Tremor and regression driver are in [LICENSE](LICENSE) and [Licenses](Licenses).
