import Foundation
import Matroska2
import CoreC

func printTree(source: any ByteSource, matroska: Bool, positions: Bool, emit: (String) -> Void) throws {
    let reader = EBMLReader(source, schema: matroska ? Matroska.schema : Schema())
    let date = DateFormatter()
    date.locale = Locale(identifier: "en_US_POSIX")
    date.timeZone = TimeZone(secondsFromGMT: 0)
    date.dateFormat = "yyyy-MM-dd HH:mm:ss"
    emit(matroska ? "Matroska Stream: (master)\r\n" : "EBMLHead: (master) [-1 bytes]\r\n")
    var depth = 0
    try reader.scan(recovering: true) { event in
        let header: ElementHeader
        let text: String
        switch event {
        case .end: depth -= 1; return
        case .begin(let item):
            header = item
            text = item.size.map { "(master) [\($0) bytes]" } ?? "(master) [unknown size]"
        case .leaf(let item):
            header = item
            let size = item.size!
            if let kind = reader.schema.elements[item.id]?.kind {
                if item.id == 0xEC || item.id == 0xBF {
                    text = "[\(size) bytes]"
                } else if kind == .binary {
                    if [0xA1,0xA3].contains(item.id) || size > 1 << 20 { text = "[data too large] (\(size))" }
                    else if size == 0 { text = "" }
                    else {
                        let prefix = try source.exactly(at: item.dataPosition, count: Int(min(4, size)))
                        text = prefix.map { CoreString.hexadecimal(UInt64($0), minimumDigits: 2, uppercase: true) }.joined(separator: " ")
                            + (size > 4 ? ".. " : " ") + "(\(size))"
                    }
                } else {
                    switch try ElementValue(bytes: reader.payload(of: item), kind: kind) {
                    case .unsigned(let n): text = String(n)
                    case .signed(let n): text = String(n)
                    case .float32(let n): text = CoreString.floating(Double(n))
                    case .float64(let n): text = CoreString.floating(n)
                    case .date(let ns): text = date.string(from: EBMLDate(nanoseconds: ns).date) + (matroska ? " UTC" : "")
                    case .string(let s): text = matroska ? "'\(s)'" : s
                    case .binary: throw CoreError.invalidData
                    }
                }
            } else if matroska { text = "[\(String(item.id, radix: 16, uppercase: true))] [\(size) bytes]" }
            else {
                var value = item.id
                var parts = ""
                while value & 255 != 0 { parts += "[\(String(value & 255, radix: 16))]"; value >>= 8 }
                text = parts
            }
        }
        let name = reader.schema.elements[header.id]?.name ?? "DummyElement"
        emit(String(repeating: "+ ", count: matroska ? depth : max(0, depth - 1)) + name + ": " + text
            + (positions ? " at \(header.position)" : "") + "\r\n")
        if case .begin = event { depth += 1 }
    }
}
