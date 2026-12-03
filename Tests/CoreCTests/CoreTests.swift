import XCTest
import CoreC
final class CoreTests: XCTestCase {
    func testStreamAndLocalPaths() {
        let base = CorePath("https://example.org/media/2020")
        XCTAssertEqual(CorePath("../film.mkv").absolute(relativeTo: base), "https://example.org/media/2020/../film.mkv")
        XCTAssertEqual(CorePath("/film.mkv").absolute(relativeTo: base), "https://example.org/film.mkv")
        XCTAssertEqual(CorePath("mem://frame").parts.stem, "frame")
        XCTAssertEqual(CorePath("http://server").parts.directory, "http://server")
        XCTAssertEqual(CorePath("file:///outer//disc/../movie.mkv").reduced, "file:///outer/movie.mkv")
        XCTAssertEqual(CorePath("https://example.org/media/2020/movie.mkv").relative(to: base), "movie.mkv")
        XCTAssertEqual(CorePath("/").removingDelimiter, "/")
        XCTAssertNil(CorePath("https://server").parent)
    }

    func testStringDriver() {
        let floats: [(Double, Bool, UInt16, UInt16, Bool, String)] = [
            (100.25, true, 6, 0, false, "100.25"),
            (100.25, false, 6, 0, false, "100.250000"),
            (0.25, false, 6, 0, false, "0.250000"),
            (100.25, true, 14, 0, false, "100.25"),
            (100.25, true, 6, 14, false, "        100.25"),
            (99.2500000000001, false, 6, 15, false, "      99.250000"),
            (10.2500000000001, true, 6, 15, false, "          10.25"),
            (-0.25, true, 6, 14, false, "         -0.25"),
            (0.25, true, 4, 14, false, "          0.25"),
            (0.2512345, true, 4, 14, false, "        0.2512"),
            (0.25, true, 0, 14, false, "           0.2"),
            (0.25, true, 5, 15, true, "000000000000.25"),
            (1000000000.25, true, 14, 0, false, "1000000000.25"),
            (10.25, true, 14, 3, true, "10.25"),
            (10.250000000000005, false, 14, 0, false, "10.25000000000001"),
            (10.250000000000005, false, 15, 0, false, "10.250000000000005"),
            (0.99, false, 1, 0, false, "1.0"),
            (10.25, false, 1, 3, true, "10.2"),
            (-10.25, false, 1, 3, true, "-10.2"),
            (-10.25, true, 1, 3, true, "-1e+01"),
        ]
        for (value, significant, precision, width, zeroes, expected) in floats {
            XCTAssertEqual(CoreString.floating(value, style: significant ? .significantDigits : .fixed,
                precision: precision, width: width, padding: zeroes ? .zeroes : .leadingSpaces), expected)
        }
        XCTAssertEqual(CoreString.floating(-0.0, precision: 1), "-0.0")
        XCTAssertEqual(CoreString.floating(2.5, precision: 0), "2")
        XCTAssertEqual(CoreString.floating(3.5, precision: 0), "4")
        XCTAssertEqual(CoreString.floating(0.00001, style: .significantDigits), "1e-05")
        XCTAssertEqual(CoreString.floating(.leastNonzeroMagnitude, style: .significantDigits), "4.94066e-324")
        XCTAssertEqual(CoreString.floating(999.5, style: .significantDigits, precision: 3), "1e+03")
        XCTAssertEqual(CoreString.floating(-.infinity, width: 8, padding: .zeroes), "    -inf")
        XCTAssertEqual(CoreString.decimal(25, width: 6), "    25")
        XCTAssertEqual(CoreString.decimal(25, width: 6, padding: .zeroes), "000025")
        XCTAssertEqual(CoreString.decimal(-25, width: 6, padding: .zeroes), "-00025")
        XCTAssertEqual(CoreString.decimal(.min), "-9223372036854775808")
        XCTAssertEqual(CoreString.hexadecimal(0xab, minimumDigits: 4, uppercase: true), "00AB")
        XCTAssertEqual(CoreString.address(0xA1234), "0xa1234")
        XCTAssertEqual(CoreString.address(0xA1234, width: 10), "   0xa1234")
        XCTAssertEqual(CoreString.address(0xA1234, width: 10, padding: .trailingSpaces), "0xa1234   ")
    }
    func testFileDriver() {
        weak var released: NodeContext?
        do { let context = NodeContext(); released = context; XCTAssertNotNil(released) }
        XCTAssertNil(released)
    }
    func testNodeDriver() {
        let context = NodeContext(), kind = FourCC("NODE")!
        var nodes = (0..<10_000).map { _ in context.make(kind) }
        weak var first = nodes.first
        for _ in 0..<1_000_000 { _ = context.make(kind) }
        XCTAssertEqual(nodes.count, 10_000)
        nodes.removeAll()
        XCTAssertNil(first)
    }
    func testNodesAndConversions() throws {
        let root = CoreNode(kind: FourCC(1)), child = CoreNode(kind: FourCC(2))
        try root.append(child)
        XCTAssertThrowsError(try child.append(root))
        child.detach()
        XCTAssertTrue(root.children.isEmpty)
        let data = Data("音楽".utf8)
        XCTAssertEqual(try CharacterConversion.convert(CharacterConversion.convert(data, from: .utf8, to: .utf16LittleEndian), from: .utf16LittleEndian, to: .utf8), data)
        XCTAssertEqual([1,3,3,5].lowerBound(of: 3, by: <), 1)
    }
}
