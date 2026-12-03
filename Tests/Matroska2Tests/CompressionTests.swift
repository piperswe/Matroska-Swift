import XCTest
@testable import Matroska2

final class CompressionTests: XCTestCase {
    func testCommonBytePrefixAtEveryMismatchPosition() {
        let bytes = (0..<64).map { UInt8($0) }
        let sliced = Data([0xff] + bytes).dropFirst()
        for offset in 0...bytes.count {
            var other = bytes
            if offset < other.count { other[offset] ^= 0xff }
            let frame = Data([0xff, 0xff] + other).dropFirst(2)
            XCTAssertEqual(commonBytePrefixLength(bytes, at: 0, other, at: 0, limit: bytes.count), offset)
            XCTAssertEqual(
                commonBytePrefixLength(sliced, at: sliced.startIndex, frame, at: frame.startIndex, limit: 61),
                min(offset, 61)
            )
        }
    }

    func testAdler32AgainstScalarChecksum() {
        for size in [0, 1, 15, 16, 17, 31, 32, 255, 256, 257, 5551, 5552, 5553, 11_107, 65_537] {
            for bytes in [Array(repeating: UInt8.max, count: size), (0..<size).map({ UInt8(truncatingIfNeeded: $0 * 31) })] {
                var a: UInt32 = 1
                var b: UInt32 = 0
                for byte in bytes {
                    a = (a + UInt32(byte)) % 65_521
                    b = (b + a) % 65_521
                }
                XCTAssertEqual(Zlib.adler32(bytes), (b << 16) | a, "size \(size)")
            }
        }
    }

    func testZlibReferenceBytesAtEachLevel() throws {
        let phrase = "abracadabra banana bandana abracadabra banana "
        let input = Data((String(repeating: phrase, count: 6) + "different").utf8)
        // Reference bytes from zlib's compress2 one-shot API.
        let fast = "eF5LTCpKTE5MSQRSCkmJeUAIolJANEgMTQqL0DBUnZKZlpZalJpXAgBYv2iS"
        let standard = "eJxLTCpKTE5MSQRSCkmJeUAIolJAdCKmFBahYag6JTMtLbUoNa8EAFi/aJI="
        let aggressive = "eNpLTCpKTE5MSQRSCkmJeUAIolJAdCKmVOKIUJ2SmZaWWpSaVwIAWL9okg=="
        let vectors: [(Int32, String)] = [
            (-1, standard), (1, "eAFLTCpKTE5MSQRSCkmJeUAIolJANEgMTQqL0DBUnZKZlpZalJpXAgBYv2iS"),
            (2, fast), (3, fast), (4, fast), (5, "eF5LTCpKTE5MSQRSCkmJeUAIolJAdCKmFBahYag6JTMtLbUoNa8EAFi/aJI="),
            (6, standard), (7, aggressive), (8, aggressive), (9, aggressive),
        ]
        for (level, reference) in vectors {
            let expected = try XCTUnwrap(Data(base64Encoded: reference))
            XCTAssertEqual(try ContentCompression.deflate(input, level: level), expected, "level \(level)")
            XCTAssertEqual(try ContentCompression.zlib.decode(expected, limit: input.count), input)
        }
        let stored = Data([0x78, 0x01, 1, 0x1d, 1, 0xe2, 0xfe]) + input + Data([0x58, 0xbf, 0x68, 0x92])
        XCTAssertEqual(try ContentCompression.deflate(input, level: 0), stored)
        XCTAssertEqual(try ContentCompression.zlib.decode(stored), input)
        XCTAssertThrowsError(try ContentCompression.deflate(input, level: -2))
        XCTAssertThrowsError(try ContentCompression.deflate(input, level: 10))
    }

    func testZlibWindowAndBlockBoundaries() throws {
        let input = Data((0..<131_071).map { UInt8(truncatingIfNeeded: $0) })
        let stored = try ContentCompression.deflate(input, level: 0)
        XCTAssertEqual(stored.prefix(7), Data([0x78, 1, 0, 255, 255, 0, 0]))
        XCTAssertEqual(stored[(65542)..<(65542 + 5)], Data([0, 255, 255, 0, 0]))
        XCTAssertEqual(stored[(131082)..<(131082 + 5)], Data([1, 1, 0, 254, 255]))
        for level in [Int32(0), 1, 6, 9] {
            let encoded = try ContentCompression.deflate(input, level: level)
            let framed = Data([0xff]) + encoded
            XCTAssertEqual(try ContentCompression.zlib.decode(framed.dropFirst(), limit: input.count), input)
            XCTAssertThrowsError(try ContentCompression.zlib.decode(encoded, limit: input.count - 1)) {
                XCTAssertEqual($0 as? CoreError, .limitExceeded)
            }
            XCTAssertThrowsError(try ContentCompression.zlib.decode(encoded.dropLast())) {
                XCTAssertEqual($0 as? CoreError, .invalidData)
            }
            var corrupt = encoded
            corrupt[corrupt.count - 1] ^= 1
            XCTAssertThrowsError(try ContentCompression.zlib.decode(corrupt))
        }
        let empty = try ContentCompression.deflate(Data())
        XCTAssertEqual(try ContentCompression.zlib.decode(empty, limit: 0), Data())
        XCTAssertThrowsError(try ContentCompression.zlib.decode(Data([0x78, 0xda, 7])))
    }

    func testBZip2MultipleBlocksAndLegacyRandomization() throws {
        let randomized = "QlpoOTFBWSZTWRodHPOAAASeAH//////////sAD4A5gAJgACYAAAAAHMABMAATAAAAAAKVVAAAAAAAAAAB/EwCYJMImGTEJikxiY5MgmSTKJlkzCZpM4meTQJok0iaZNQmqTWJrk2CbJNom2TcJuk3ib5OAnCTiJxk5CcpOYnOToJ00YHUTrJ2E7SdxO8ngTxJ5E8yehPUnsT3J8E+SfRPsn4T9J/E/xdyRThQkBodHPMA=="
        let multiple = "QlpoMTFBWSZTWUa6XoQAYaNAAGAAIAAwgCkZQlBaoSguYoKyTKazBlRwhgAnGYAAwABAAEFIEGShUaKFRxdyRThQkA5ehUs="
        let vectors = [
            (randomized, Data((0..<1280).map { UInt8(32 + $0 % 64) })),
            (multiple, Data((0..<120_000).map { UInt8($0 & 1) })),
            ("QlpoORdyRThQkAAAAAA=", Data()),
        ]
        for (base64, expected) in vectors {
            let bytes = try XCTUnwrap(Data(base64Encoded: base64))
            let framed = Data([0xff]) + bytes
            XCTAssertEqual(try ContentCompression.bzip2.decode(framed.dropFirst(), limit: expected.count), expected)
            XCTAssertThrowsError(try ContentCompression.bzip2.decode(bytes.dropLast()))
            if !expected.isEmpty {
                XCTAssertThrowsError(try ContentCompression.bzip2.decode(bytes, limit: expected.count - 1)) {
                    XCTAssertEqual($0 as? CoreError, .limitExceeded)
                }
                var corrupt = bytes
                corrupt[10] ^= 1
                XCTAssertThrowsError(try ContentCompression.bzip2.decode(corrupt)) {
                    XCTAssertEqual($0 as? CoreError, .invalidData)
                }
            }
        }
    }
}
