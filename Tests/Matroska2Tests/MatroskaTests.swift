import XCTest
import Matroska2
import ToolSupport
import VorbisTiming

final class MatroskaTests: XCTestCase {
    private var fixture: URL { Bundle.module.url(forResource: "pcm", withExtension: "mka", subdirectory: "Fixtures")! }

    func testBlockLayoutReadsOnlyHeaderForLargePartialInputs() throws {
        let bytes: [UInt8] = [0x81, 0xff, 0xfe, 0x84, 0x03]
        var cursor = 0
        let layout = try BlockLayout(payloadSize: 4_000_005) {
            guard cursor < bytes.count else { throw CoreError.endOfStream }
            defer { cursor += 1 }
            return bytes[cursor]
        }
        XCTAssertEqual(cursor, bytes.count)
        XCTAssertEqual(layout.timestamp, -2)
        XCTAssertEqual(layout.frameSizes, Array(repeating: 1_000_000, count: 4))
        XCTAssertThrowsError(try BlockLayout(payloadSize: 4) { 0 })
    }

    func testUnevenFixedLaceInFoundationReader() throws {
        let bytes = Data([0x81, 0, 0, 4, 2, 1, 2, 3, 4, 5, 6, 7])
        XCTAssertThrowsError(try Block(bytes))
        var cursor = bytes.startIndex
        let header = try BlockLayout(payloadSize: bytes.count, allowTruncatedFixedLace: true) {
            defer { cursor += 1 }
            return bytes[cursor]
        }
        XCTAssertEqual(header.frameSizes, [2, 2, 2])
        XCTAssertEqual(header.headerSize, 5)
    }

    func testFoundationLaceWidthsAtReservedValues() throws {
        let block = Block(track: 1, timestamp: 0, lacing: .ebml,
                          frames: [Data(count: 127), Data(count: 191), Data(count: 1)])
        let bytes = try block.encoded()
        XCTAssertEqual(Array(bytes[5..<9]), [0x40, 0x7F, 0x60, 0x3F])
        XCTAssertEqual(try Block(bytes), block)
    }

    func testLaces() throws {
        for mode in Lacing.allCases {
            let sizes = mode == .none ? [1] : (mode == .fixed ? [10,10,10] : [257,256,4,500,1,0])
            let frames = sizes.enumerated().map { Data(repeating: UInt8($0.offset), count: $0.element) }
            let block = Block(track: 128, timestamp: -32768, flags: 0x89, lacing: mode, frames: frames)
            XCTAssertEqual(try Block(block.encoded()), block)
        }
        for bytes: [UInt8] in [[],[0],[0x81,0,0,4,1,1],[0x81,0,0,2,1,255]] {
            XCTAssertThrowsError(try Block(Data(bytes)))
        }
    }

    func testCompression() throws {
        let bytes = Data((0..<16384).map { UInt8(truncatingIfNeeded: $0) })
        let compressed = try ContentCompression.deflate(bytes)
        XCTAssertEqual(try ContentCompression.zlib.decode(compressed), bytes)
        XCTAssertThrowsError(try ContentCompression.zlib.decode(compressed, limit: 10))
        let bz2 = try Data(contentsOf: Bundle.module.url(forResource: "frames", withExtension: "bz2", subdirectory: "Fixtures")!)
        XCTAssertEqual(try ContentCompression.bzip2.decode(bz2), bytes)
        XCTAssertThrowsError(try ContentCompression.bzip2.decode(bz2, limit: 5))
        XCTAssertEqual(try ContentCompression.headerStripping.decode(Data([3]), settings: Data([1,2])), Data([1,2,3]))
        let lzo = Data([21,1,2,3,4,0x4c,0,17,0,0])
        XCTAssertEqual(try ContentCompression.lzo1x.decode(lzo), Data([1,2,3,4,1,2,3]))
        XCTAssertThrowsError(try ContentCompression.lzo1x.decode(lzo.dropLast()))
    }

    func testCompressedTrackRewritesPreserveSamplesAndSeekableCues() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let expected = (0..<4).map { Data([0, 0] + Array(repeating: [UInt8($0), 0], count: 7).joined()) }
        func samples(_ document: MatroskaDocument) throws -> [Data] {
            let segment = try XCTUnwrap(document.roots.last)
            let track = try XCTUnwrap(document.tracks(in: segment).first)
            let blocks = segment.children.filter { $0.id == 0x1F43B675 }.flatMap(\.children).filter { $0.id == 0xA3 }
            return try blocks.flatMap { try document.block($0).frames }.map { try track.decode($0) }
        }
        for algorithm in ["zlib", "bzip2", "lzo1x", "header"] {
            let input = try XCTUnwrap(Bundle.module.url(forResource: "packed-" + algorithm, withExtension: "mka", subdirectory: "Fixtures"))
            XCTAssertEqual(try samples(MatroskaDocument(FileSource(input))), expected)
            let output = directory.appendingPathComponent(algorithm + ".mka")
            XCTAssertEqual(MatroskaCommand.run("mkclean", arguments: ["--remux", "--regression", input.path, output.path]), 0)
            let rewritten = try MatroskaDocument(FileSource(output))
            XCTAssertEqual(try samples(rewritten), expected)
            XCTAssertNotNil(rewritten.roots.last?[0x1C53BB6B])
            XCTAssertTrue(try rewritten.validate().filter { $0.severity == .error }.isEmpty)
        }
    }

    func testSchemaAndIndex() throws {
        XCTAssertGreaterThan(Matroska.schema.elements.count, 250)
        XCTAssertEqual(Matroska.schema.elements[0xA3]?.parent, 0x1F43B675)
        XCTAssertEqual(Matroska.schema.elements[0x2AD7B1]?.defaultValue, "1000000")
        let doc = try MatroskaDocument(FileSource(fixture))
        let segment = try XCTUnwrap(doc.roots.last)
        XCTAssertEqual(try doc.tracks(in: segment).first?.codec, "A_PCM/INT/LIT")
        XCTAssertEqual(try doc.block(XCTUnwrap(segment[0x1F43B675]?[0xA3])).frames, [Data(repeating: 0, count: 16)])
        XCTAssertTrue(try doc.validate().filter { $0.severity == .error }.isEmpty)
    }

    func testValidatorChecksSeekDestinationsAndClusterSizes() throws {
        let source = try Data(contentsOf: fixture)
        let original = try MatroskaDocument(MemorySource(source))
        let segment = try XCTUnwrap(original.roots.last)
        let seek = try EBMLWriter.element(0x4DBB, EBMLWriter.value(0x53AB, .binary(Data([0x15, 0x49, 0xA9, 0x66]))) +
            EBMLWriter.value(0x53AC, .unsigned(1)))
        let index = try EBMLWriter.element(0x114D9B74, seek)
        let badCluster = try EBMLWriter.element(0x1F43B675, EBMLWriter.value(0xE7, .unsigned(100)) +
            EBMLWriter.value(0xA7, .unsigned(1)) + EBMLWriter.value(0xAB, .unsigned(1)))
        let content = try original.reader.payload(of: segment.header) + index + badCluster
        let document = try MatroskaDocument(MemorySource(source.prefix(Int(segment.header.position)) +
            EBMLWriter.element(segment.id, content)))
        let issues = try document.validate()
        XCTAssertTrue(issues.contains { $0.code == 0x63 && $0.message.contains("SegmentInfo at wrong position") })
        XCTAssertTrue(issues.contains { $0.code == 0x861 && $0.message.contains("TrackInfo") })
        XCTAssertTrue(issues.contains { $0.code == 0xA1 })
        XCTAssertTrue(issues.contains { $0.code == 0xA2 })
    }

    func testSplitDiagnosticsAndExtensionlessNames() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let bytes = try Data(contentsOf: fixture)
        let document = try MatroskaDocument(MemorySource(bytes))
        let header = try XCTUnwrap(document.roots.first)
        let combined = directory.appendingPathComponent("recording")
        try (bytes.prefix(Int(header.end)) + bytes + bytes).write(to: combined)
        var diagnostic = ""
        func split() -> Int32 {
            diagnostic = ""
            return MatroskaCommand.run("mkparts", arguments: ["--quiet", "--split", combined.path],
                                       stderr: { diagnostic += $0 })
        }
        XCTAssertEqual(split(), -3)
        XCTAssertTrue(diagnostic.contains("Found a new EBML header at \(header.end) instead of a segment after EBML Header at 0"))
        for name in ["0.recording", "1.recording"] {
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent(name)), bytes)
        }
        let blocked = directory.appendingPathComponent("1.recording")
        try FileManager.default.removeItem(at: blocked)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: false)
        XCTAssertEqual(split(), -5)
        XCTAssertTrue(diagnostic.contains("ERR005: Could not open file \"\(blocked.path)\" for writing"))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains { $0.hasPrefix(".matroska-") })
    }

    func testCLI() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        var out = "", err = ""
        func run(_ name: String, _ args: [String]) -> Int32 {
            out = ""; err = ""
            return MatroskaCommand.run(name, arguments: args, stdout: { out += $0 }, stderr: { err += $0 })
        }
        XCTAssertEqual(run("mkvtree", ["--pos",fixture.path]), 0)
        XCTAssertTrue(out.contains("TrackNumber: 1 at "))
        XCTAssertEqual(run("mkvalidator", ["--details", fixture.path]), 0)
        XCTAssertTrue(err.contains("Track #1      A_PCM/INT/LIT 170666 bits/s"))
        XCTAssertTrue(err.contains("created with fixture / writer"))
        XCTAssertEqual(run("mkvalidator", ["--quiet", "--details", fixture.path]), 0)
        XCTAssertFalse(err.contains("bits/s"))
        XCTAssertEqual(run("mkvalidator", ["--quiet", "--quick", fixture.path]), -0x801)
        XCTAssertEqual(run("mkparts", ["--quiet", fixture.path]), -3)
        let original = try Data(contentsOf: fixture)
        let combined = directory.appendingPathComponent("both.mkv")
        try (original + original).write(to: combined)
        XCTAssertEqual(run("mkparts", [combined.path]), -3)
        XCTAssertEqual(err, "Only the --split option is supported for the moment\r\n")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["both.mkv"])
        XCTAssertEqual(run("mkparts", ["--SPLIT", "--QUIET", combined.path]), 0, err)
        XCTAssertEqual(err, "")
        for i in 0..<2 {
            XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("both.\(i).mkv")),original)
        }
        for flags in [[], ["--remux"], ["--live"], ["--compalgo","0"], ["--timecodescale","500000"], ["--optimize"]] {
            let result = directory.appendingPathComponent("output.mkv")
            XCTAssertEqual(run("mkclean", ["--regression"] + flags + [fixture.path,result.path]), 0, err)
            let bytes = try Data(contentsOf: result)
            XCTAssertEqual(run("mkclean", ["--regression"] + flags + [fixture.path,result.path]), 0, err)
            XCTAssertEqual(try Data(contentsOf: result), bytes)
            XCTAssertEqual(run("mkvalidator", ["--no-warn",result.path]), 0, err)
            let doc = try MatroskaDocument(MemorySource(bytes), recovering: flags.contains("--live")), segment = try XCTUnwrap(doc.roots.last)
            let track = try XCTUnwrap(doc.tracks(in: segment).first)
            let blocks = segment.children.filter { $0.id == 0x1F43B675 }.flatMap(\.children).filter { $0.id == 0xA3 }
            XCTAssertEqual(try blocks.map { try track.decode(doc.block($0).frames[0]) },
                           (0..<4).map { Data(Array(repeating: [UInt8($0),0], count: 8).joined()) })
        }
        let profileOutput = directory.appendingPathComponent("profile.mkv")
        XCTAssertEqual(run("mkclean", ["--doctype", "4", fixture.path, profileOutput.path]), -19)
        XCTAssertTrue(err.contains("No Tracks left to use!"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: profileOutput.path))
        XCTAssertEqual(run("mkclean", ["--doctype", "1", fixture.path, profileOutput.path]), -32)
        XCTAssertTrue(err.contains("Using SimpleBlock"))
        XCTAssertNotEqual(run("mkclean", [fixture.path, fixture.path]),0)
        XCTAssertEqual(try Data(contentsOf: fixture),original)
    }
}
