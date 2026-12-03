import XCTest
import EBML2

final class WireTests: XCTestCase {
    func testWidthsAndLimits() throws {
        for width in 1...8 {
            let limit = VInt.mask(width)
            let v = try VInt(VInt.encode(limit - 1, width: width))
            XCTAssertEqual(v.width, width)
            XCTAssertEqual(v.value, limit - 1)
            XCTAssertFalse(v.isUnknownSize)
            XCTAssertTrue(try VInt(VInt.encode(nil, width: width)).isUnknownSize)
            XCTAssertThrowsError(try VInt.encode(limit, width: width))
            XCTAssertThrowsError(try VInt(VInt.encode(0, width: width).dropLast()))
        }
        for value: Int64 in [.min,-32769,-32768,-129,-128,-1,0,127,128,32767,32768,.max] {
            XCTAssertEqual(try ElementValue(bytes: ElementValue.signed(value).bytes, kind: .integer), .signed(value))
        }
        XCTAssertThrowsError(try VInt([0]))
        XCTAssertThrowsError(try EBMLWriter.header(id: 0x101, size: 0))
    }
    func testCRCAndUnknownSizes() throws {
        let master = try EBMLWriter.header(id: 0xA0, size: nil)
        let leaf = try EBMLWriter.value(0x81, .unsigned(5))
        var crc = CRC32()
        crc.update(leaf)
        let bytes = try master + EBMLWriter.element(0xBF, crc.littleEndianBytes) + leaf + master
        let reader = EBMLReader(MemorySource(bytes), schema: Schema([.init(0xA0,"Root",.master),.init(0x81,"Value",.uinteger,parent:0xA0)]))
        var parent: ElementHeader?, checksum: ElementHeader?, ends: [UInt64] = []
        try reader.scan { event in
            switch event {
            case .begin(let h): parent = h
            case .leaf(let h): if h.id == 0xBF { checksum = h }
            case .end(_, let end):
                if ends.isEmpty { XCTAssertTrue(try reader.checksum(of: parent!, endingAt: end, excluding: checksum!)) }
                ends.append(end)
            }
        }
        XCTAssertEqual(ends, [UInt64(bytes.count-master.count), UInt64(bytes.count)])
        crc = CRC32()
        crc.update("123456789".utf8)
        XCTAssertEqual(crc.value, 0xcbf43926)
    }
    func testCRCBatchMatchesByteUpdates() {
        let bytes = Data((0..<513).map { UInt8(truncatingIfNeeded: $0 * 31) })
        var expected = CRC32()
        expected.update(bytes.lazy)
        for split in 0...17 {
            var crc = CRC32()
            crc.update(bytes.prefix(split))
            crc.update(bytes.dropFirst(split))
            XCTAssertEqual(crc.value, expected.value)
        }
        let large = Data(repeating: 0xAB, count: 64 * 1024 + 9).dropFirst()
        expected = CRC32()
        expected.update(large.lazy)
        var crc = CRC32()
        crc.update(large)
        XCTAssertEqual(crc.value, expected.value)
    }
    func testRecoveryStaysWithinParentAndReportsSkippedBytes() throws {
        let leaf = try EBMLWriter.value(0x81, .unsigned(7))
        let damaged = Data([0, 0x81, 0xFE, 0])
        let first = try EBMLWriter.element(0xA0, damaged + leaf + Data([0, 0]))
        let data = try first + EBMLWriter.element(0xA0, leaf)
        let schema = Schema([.init(0xA0, "Root", .master), .init(0x81, "Value", .uinteger, parent: 0xA0)])
        let reader = EBMLReader(MemorySource(data), schema: schema)
        XCTAssertThrowsError(try reader.scan { _ in })
        var skipped: [Range<UInt64>] = [], leaves: [UInt64] = [], ends: [UInt64] = []
        try reader.scan(recovering: true, onSkipped: { skipped.append($0) }) { event in
            switch event {
            case .leaf(let item): leaves.append(item.position)
            case .end(_, let end): ends.append(end)
            case .begin: break
            }
        }
        XCTAssertEqual(skipped, [2..<6, 9..<11])
        XCTAssertEqual(leaves, [6, 13])
        XCTAssertEqual(ends, [11, 16])
    }
    func testShortReadsAndLargeOffsets() throws {
        struct Sparse: ByteSource {
            let length: UInt64
            let head, tail: Data
            func read(at offset: UInt64, count: Int) throws -> Data {
                if offset < head.count { return Data([head[Int(offset)]]) }
                if offset >= length - UInt64(tail.count) { return Data([tail[Int(offset - (length - UInt64(tail.count)))]]) }
                return Data([0])
            }
        }
        let gap = UInt64(1) << 33
        let head = try EBMLWriter.header(id: 0xEC, size: gap), tail = try EBMLWriter.value(0x4286, .unsigned(1))
        let reader = EBMLReader(Sparse(length: gap + UInt64(head.count+tail.count), head: head, tail: tail))
        var positions: [UInt64] = []
        try reader.scan { if case .leaf(let h) = $0 { positions.append(h.position) } }
        XCTAssertEqual(positions,[0,gap + UInt64(head.count)])
        XCTAssertThrowsError(try EBMLReader(MemorySource(head)).scan { _ in })
    }
}
