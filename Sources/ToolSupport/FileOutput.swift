import Foundation
import CoreC

func writeFile(_ destination: URL, _ write: (FileHandle) throws -> Void) throws {
    let directory = destination.deletingLastPathComponent()
    let temp = directory.appendingPathComponent(".matroska-\(UUID().uuidString)")
    guard FileManager.default.createFile(atPath: temp.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
    defer { try? FileManager.default.removeItem(at: temp) }
    let handle = try FileHandle(forWritingTo: temp)
    do {
        try write(handle)
        try handle.close()
    } catch { try? handle.close(); throw error }
    guard rename(temp.path, destination.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
