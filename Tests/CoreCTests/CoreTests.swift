import XCTest
import CoreC
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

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
        let floats: [(String, Double)] = [
            ("%g",100.25),("%f",100.25),("%f",0.25),("%.014g",100.25),("%14g",100.25),
            ("%15f",99.2500000000001),("%15g",10.2500000000001),("%14g",-0.25),("%14.4g",0.25),
            ("%14.4g",0.2512345),("%14.0g",0.25),("%015.5g",0.25),("%.014g",1000000000.25),
            ("%03.014g",10.25),("%.14f",10.250000000000005),("%.15f",10.250000000000005),
            ("%.1f",0.99),("%03.1f",10.25),("%03.1f",-10.25),("%03.1g",-10.25)]
        func reference(_ format: String, _ value: CVarArg) -> String {
            var buffer = [CChar](repeating: 0, count: 512)
            _ = withVaList([value]) { vsnprintf(&buffer, 512, format, $0) }
            return String(cString: buffer)
        }
        for (format, value) in floats { XCTAssertEqual(CoreString.format(format,value), reference(format,value), format) }
        for (format, value) in [("%6d",25),("%06d",25),("%06d",-25)] {
            XCTAssertEqual(CoreString.format(format,Int32(value)), reference(format,Int32(value)))
        }
        var storage = 0
        withUnsafePointer(to: &storage) { p in
            for (format, address) in [("%p", Int(bitPattern: p)), ("%p", 0xA1234), ("%10p", 0xA1234), ("%-10p", 0xA1234)] {
                XCTAssertEqual(CoreString.format(format,address), reference(format,address))
            }
        }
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
