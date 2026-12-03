import Foundation
import Matroska2
import ToolSupport
import XCTest

final class TrackRewriteTests: XCTestCase {
    private func writeVideo(_ url: URL) throws -> [Data] {
        func master(_ id: UInt32, _ children: [Data]) throws -> Data {
            try EBMLWriter.element(id, children.reduce(into: Data()) { $0.append($1) })
        }
        let header = try master(Schema.header, [EBMLWriter.value(0x4282, .string("matroska")),
            EBMLWriter.value(0x4287, .unsigned(3)), EBMLWriter.value(0x4285, .unsigned(3))])
        let info = try master(0x1549A966, [EBMLWriter.value(0x4D80, .string("fixture")),
                                         EBMLWriter.value(0x5741, .string("writer"))])
        let video = try master(0xE0, [EBMLWriter.value(0xB0, .unsigned(16)), EBMLWriter.value(0xBA, .unsigned(16))])
        let tracks = try master(0x1654AE6B, [master(0xAE, [EBMLWriter.value(0xD7, .unsigned(1)),
            EBMLWriter.value(0x73C5, .unsigned(1)), EBMLWriter.value(0x83, .unsigned(1)),
            EBMLWriter.value(0x86, .string("V_VP8")), video])])
        let frames = (0..<4).map { Data([0xA4, 0xAB, UInt8($0)]) }
        let blocks = try frames.enumerated().map { i, frame in
            let block = Block(track: 1, timestamp: Int16(i * 1000), flags: i.isMultiple(of: 2) ? 128 : 0, frames: [frame])
            return try EBMLWriter.element(0xA3, block.encoded())
        }
        let cluster = try master(0x1F43B675, [EBMLWriter.value(0xE7, .unsigned(0))] + blocks)
        try (header + master(0x18538067, [info, tracks, cluster])).write(to: url)
        return frames
    }

    func testCommonHeadersAndPairedEyesRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let input = dir.appendingPathComponent("input.mkv"), output = dir.appendingPathComponent("output.mkv")
        let original = try writeVideo(input)
        for flags in [["--optimize"], ["--optimize_nv"], ["--alt-3d", "1"], ["--alt-3d", "1", "--optimize"]] {
            XCTAssertEqual(MatroskaCommand.run("mkclean", arguments: flags + [input.path, output.path]), 0)
            let doc = try MatroskaDocument(FileSource(output)), segment = try XCTUnwrap(doc.roots.last)
            let track = try XCTUnwrap(doc.tracks(in: segment).first)
            if flags.contains("--optimize") {
                XCTAssertEqual(track.encodings.first?.compression, .headerStripping)
                XCTAssertEqual(track.encodings.first?.settings, Data([0xA4, 0xAB]))
            } else { XCTAssertTrue(track.encodings.isEmpty) }
            let clusters = segment.children.filter { $0.id == 0x1F43B675 }
            let blocks = try clusters.flatMap(\.children).filter { $0.id == 0xA3 }.map { try doc.block($0) }
            XCTAssertEqual(try blocks.flatMap(\.frames).map { try track.decode($0) }, original)
            if flags.contains("--alt-3d") {
                XCTAssertEqual(try doc.unsigned(segment[0x1654AE6B]?[0xAE]?[0xE0]?[0x53B8]), 13)
                XCTAssertEqual(blocks.map(\.lacing), [.fixed, .fixed])
            }
        }
    }
}
