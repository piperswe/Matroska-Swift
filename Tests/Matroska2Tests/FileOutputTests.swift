import XCTest
@testable import ToolSupport

final class FileOutputTests: XCTestCase {
    func testAtomicPublicationAndFailure() throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: directory) }
        let target = directory.appendingPathComponent("target")
        let link = directory.appendingPathComponent("link")

        try writeFile(target) { try $0.write(contentsOf: Data([1])) }
        try writeFile(target) { try $0.write(contentsOf: Data([2])) }
        XCTAssertEqual(try Data(contentsOf: target), Data([2]))
        XCTAssertThrowsError(try writeFile(target) {
            try $0.write(contentsOf: Data([3]))
            throw CocoaError(.fileWriteUnknown)
        })
        XCTAssertEqual(try Data(contentsOf: target), Data([2]))
        try manager.createSymbolicLink(at: link, withDestinationURL: target)
        try writeFile(link) { try $0.write(contentsOf: Data([4])) }
        XCTAssertEqual(try Data(contentsOf: link), Data([4]))
        XCTAssertEqual(try Data(contentsOf: target), Data([2]))
        XCTAssertEqual(Set(try manager.contentsOfDirectory(atPath: directory.path)), ["link", "target"])
    }
}
