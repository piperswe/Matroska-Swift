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

The libraries build for macOS, Linux, iOS, tvOS, watchOS and visionOS. The command-line tools run on macOS and Linux. The main package implements zlib encoding and decoding, bzip2 and LZO1X decoding, and Vorbis packet timing in Swift. It builds with the Swift standard library and host Foundation.

### Migrating from `CoreString.format`

Replace printf directives with typed calls and combine the results with ordinary Swift
interpolation. For example, use `CoreString.decimal(-25, width: 6, padding: .zeroes)`
for `%06d`, `CoreString.floating(value, precision: 2)` for `%.2f`, and
`CoreString.floating(value, style: .significantDigits, precision: 4)` for `%.4g`.
Use `CoreString.hexadecimal` for unsigned hexadecimal values and `CoreString.address`
for numeric addresses.

## Command-line tools

```sh
swift build -c release
swift run mkvalidator --quiet input.mkv
swift run mkvtree --pos input.mkv
swift run mkclean input.mkv output.mkv
swift run mkparts --split concatenated.mkv
```

`ebmltree` inspects generic EBML. `spectool` generates Swift schema rows, foundation C semantics, the public C header and the legacy documentation table in Swift. The checked-in XML reproduces the generated C and header at the pinned foundation revision. The integration tests use `xsltproc` for upstream comparison. [Schema source](https://github.com/ietf-wg-cellar/matroska-specification/blob/f218145fd36a4a19715f139e941bf9bb1fa6c17f/ebml_matroska.xml)

The optional [Native package](Native/Package.swift) builds the `MatroskaNative` dynamic library. C and C++ clients can include the public headers from `Native/Sources/FoundationABI/include`. The library exports all public functions identified in the pinned headers and reference archives. The audit counts 597 on macOS and 595 on Linux, including 69 EBML and 322 Matroska functions on each. CI compares those declarations and symbols on macOS and Linux. [Export audit](Tests/Integration/native-exports.py)

The C integration clients exercise stream I/O, partial frame reads, header stripping, cue and seek entries, CRC verification, custom heaps, text conversion and XML output. A separate client registers a node class, inspects its metadata, writes its properties, observes changes and checks object lifetimes against both implementations. [C integration tests](Tests/Integration)

## Testing

```sh
swift test
swift test -c release
swift build -c release --package-path Native
swift run -c release mkcleanreg Tests/Reference/pcm.mkc --quiet --corpus Tests/Matroska2Tests/Fixtures
```

CI enforces strict memory safety for root Swift targets and tests on macOS and Linux with Swift 6.2 or later. The optional Native package provides the C ABI and uses manual memory management. CI also compiles the original three C test drivers against the native library, regenerates the schema files, compares 48 validator transcripts and exit codes across eight public playback files using both the Swift executable and the original C validator linked to the Swift library, and cross-builds the libraries for four Apple simulator SDKs. The playback suite also checks 89 complete cleaner outputs against the sizes and MD5s produced by the C executable, covering remuxing, live streams, compression and document profile conversion. The original cleaner crashes when asked to retain the damaged sample’s cues, so that combination has no reference digest. The playback script accepts an existing media cache. Passing `--fetch` downloads missing files and verifies their SHA-256 digests. [Public playback suite](https://github.com/ietf-wg-cellar/matroska-test-files/tree/e6965e5ca666322ed93e2748a10a4f132309e005)

The historical `mkcleanreg` manifest contains 181 size and MD5 comparisons across 35 inputs. To run it, build the release tools and pass `--corpus /path/to/media` to `mkcleanreg`. The runner lists every unavailable input and exits unsuccessfully when any row is missing or fails. The offline tests cover 12 plain PCM and 17 compressed PCM rewrites using sizes and hashes from the pinned C executable. Four legacy stereo fixtures verify conversion to Matroska v3, including virtual tracks with left and right plane UIDs. Four further remux tests decode every sample and verify the cue targets for zlib, bzip2, LZO1X and header stripping. On three small compressed inputs the C cleaner writes a cue one byte before the cluster. The Swift cleaner points to the cluster header.

Both the C and Swift tools reproduce all six historical outputs for one publicly identified input. Run `Tests/Integration/historical.sh <release-bin> <cache> --fetch` to verify them. The 2010 GNU archive copy of *A Digital Media Primer for Geeks* has SHA-256 `37f8dbfa4a28ec9000c02bcbbe2e9e1e3e051d854ed85478ae177de9e14e0c17`. The 34 remaining original inputs are unverified. [GNU archive](https://ftp.gnu.org/pub/video/A_Digital_Media_Primer_For_Geeks-360p.webm)

The Swift cleaner accepts decimal nanoseconds and hexadecimal integers for `--timecodescale`. The pinned C parser reads this option as a hexadecimal high/low pair and silently ignores decimal overrides. The original cleaner’s byte layout, remux policies and validation rules are only partially reproduced. Passing library tests or opening a rewritten file does not establish full upstream compatibility. License notices for the foundation source, generated schema, zlib, bzip2, LZOkay, Tremor and regression driver are in [LICENSE](LICENSE) and [Licenses](Licenses).
