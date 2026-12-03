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
        try handle.synchronize()
        try handle.close()
    } catch { try? handle.close(); throw error }
    do {
        // A hard link publishes a new output atomically without copying its contents.
        try FileManager.default.linkItem(at: temp, to: destination)
    } catch {
        // Existing outputs and filesystems without hard links use Foundation's atomic replacement.
        try Data(contentsOf: temp, options: .alwaysMapped).write(to: destination, options: .atomic)
    }
}
