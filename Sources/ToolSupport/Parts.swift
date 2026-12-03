import Foundation
import Matroska2

func splitParts(file: FileSource, url: URL, path: String, quiet: Bool, emit: (String) -> Void) throws -> Int32 {
    let document = try MatroskaDocument(file, recovering: true)
    var parts: [(IndexedElement, IndexedElement)] = []
    var header: IndexedElement?
    var status: Int32 = 0
    func warn(_ message: String) {
        emit("\rWRN003: \(message)\r\n")
        status = -3
    }

    for element in document.roots {
        switch element.id {
        case Schema.header:
            if let header {
                warn("Found a new EBML header at \(element.header.position) instead of a segment after EBML Header at \(header.header.position) in \(path)")
            } else if !quiet { emit(".") }
            header = element
        case 0x18538067:
            if let header { parts.append((header, element)) }
            else { warn("Matroska Segment at \(element.header.position) in \(path) without an EBML header") }
            header = nil
        default:
            if header == nil { warn("Unknown element \(String(element.id, radix: 16)) at \(element.header.position) in \(path)") }
        }
    }
    if !quiet { emit("\r\n") }
    if parts.isEmpty { emit("\rERR003: No segment found in \(path)\r\n"); return -3 }
    if parts.count == 1 { warn("Only one segment found in \(path), do nothing"); return -3 }

    let ext = url.pathExtension, base = url.deletingPathExtension().lastPathComponent
    for (index, part) in parts.enumerated() {
        let name = ext.isEmpty ? "\(index).\(base)" : "\(base).\(index).\(ext)"
        let destination = url.deletingLastPathComponent().appendingPathComponent(name)
        if !quiet {
            let size = part.0.end - part.0.header.position + (part.1.end - part.1.header.position)
            emit("write segment \(index) from \(path) \(part.0.header.position) size \(size) in \(path)\r\n")
        }
        do {
            try writeFile(destination) { output in
                for element in [part.0, part.1] {
                    try file.chunks(in: element.range) { chunk in
                        try output.write(contentsOf: chunk)
                        if !quiet { emit(String(repeating: ".", count: (chunk.count + 8191) / 8192)) }
                    }
                    if !quiet { emit("\r\n") }
                }
            }
        } catch {
            let output = (path as NSString).deletingLastPathComponent as NSString
            emit("\rERR005: Could not open file \"\(output.appendingPathComponent(name))\" for writing\r\n")
            return -5
        }
    }
    return status
}
