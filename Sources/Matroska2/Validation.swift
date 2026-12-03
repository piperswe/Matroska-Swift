import Foundation

public struct Diagnostic: Equatable, Sendable, CustomStringConvertible {
    public enum Severity: Sendable { case error, warning }
    public let severity: Severity
    public let code: Int
    public let message: String
    public var description: String { String(format: "%@%03X: %@", severity == .error ? "ERR" : "WRN", code, message) }
}
public struct ValidationOptions: Sendable {
    public var live = false
    public var warnings = true
    public var quick = false
    public var divX = false
    public init() {}
}
extension MatroskaDocument {
    public func validate(_ options: ValidationOptions = .init()) throws -> [Diagnostic] {
        var issues: [Diagnostic] = []
        enum Stop: Error { case first }
        func report(_ code: Int, _ text: String, _ severity: Diagnostic.Severity = .error) throws {
            if severity == .warning && !options.warnings { return }
            issues.append(.init(severity: severity, code: code, message: text))
            if options.quick { throw Stop.first }
        }
        do {
            guard let header = roots.first, header.id == Schema.header else {
                try report(3, "EBML head not found! Are you sure it's a matroska/webm file?")
                return issues
            }
            let type = try text(header[0x4282]) ?? "matroska"
            let version = try unsigned(header[0x4287], default: 1)!
            if try unsigned(header[0x42F7], default: 1) != 1 { try report(5, "Unsupported EBML read version") }
            if try unsigned(header[0x42F2], default: 4) != 4 { try report(6, "Unsupported EBML maximum ID length") }
            if try unsigned(header[0x42F3], default: 8)! > 8 { try report(7, "Unsupported EBML maximum size length") }
            if !["matroska", "webm"].contains(type) { try report(8, "The EBML doctype is not supported: \(type)") }
            let schema = reader.schema
            func inspect(_ node: IndexedElement, parent: IndexedElement?) throws {
                guard let definition = schema.elements[node.id] else {
                    try report(12, "Unknown element at \(node.header.position)", .warning)
                    return
                }
                if !schema.allows(node.id, under: parent?.id) { try report(0x20, "Unexpected \(definition.name) at \(node.header.position)") }
                if definition.kind == .master {
                    if node.header.size == nil && !definition.allowsUnknownSize { try report(0x20, "Unknown size on \(definition.name)") }
                    var counts: [UInt32: Int] = [:]
                    for child in node.children {
                        counts[child.id, default: 0] += 1
                        if child.id == 0xBF {
                            if try !reader.checksum(of: node.header, endingAt: node.end, excluding: child.header) {
                                try report(12, "\(definition.name) has an invalid CheckSum")
                            }
                        }
                        try inspect(child, parent: node)
                    }
                    for child in Matroska.childrenByParent[node.id] ?? [] {
                        let n = counts[child.id] ?? 0
                        let active = version >= child.minimumVersion && (child.maximumVersion.map { version <= $0 } ?? true)
                            && (type != "webm" || child.webM)
                        if n > 0 && !active && !(options.divX && child.divX) {
                            try report(0x201, "\(child.name) is outside document profile")
                        }
                        if active, n < child.minimumCount, child.defaultValue == nil {
                            try report(0x200, "Missing \(child.name) in \(definition.name)")
                        }
                        if let max = child.maximumCount, n > max { try report(0x202, "Too many \(child.name) elements") }
                    }
                } else if let expected = definition.fixedSize, node.header.size != UInt64(expected) {
                    try report(0x20, "Incorrect size for \(definition.name)")
                }
            }
            for node in roots { try inspect(node, parent: nil) }
            let segments = roots.filter { $0.id == 0x18538067 }
            if segments.isEmpty { try report(0x20, "No Segment found") }
            for segment in segments {
                let clusters = segment.children.filter { $0.id == 0x1F43B675 }
                let trackEntries = (segment[0x1654AE6B]?.children ?? []).filter { $0.id == 0xAE }
                var numbers: Set<UInt64> = []
                for entry in trackEntries {
                    if let n = try unsigned(entry[0xD7]) { numbers.insert(n) }
                    if try unsigned(entry[0x83]) == 1 && entry[0xE0] == nil { try report(0xE0, "Video track is missing a Video element") }
                    if try unsigned(entry[0x83]) == 2 && entry[0xE1] == nil { try report(0x309, "Audio track has no audio settings") }
                }
                for cluster in clusters {
                    if cluster[0xE7] == nil { try report(0xC1, "Cluster at \(cluster.header.position) has no timestamp") }
                    for child in cluster.children {
                        guard let item = child.id == 0xA3 ? child : child[0xA1] else { continue }
                        let prefix = try reader.source.exactly(at: item.header.dataPosition, count: Int(min(8, item.header.size ?? 0)))
                        let number = try VInt(prefix).value
                        if !numbers.contains(number) { try report(0xB2, "Block at \(item.header.position) is using an unknown track #\(number)") }
                    }
                }
                let destinations = Dictionary(uniqueKeysWithValues: segment.children.map { ($0.header.position - segment.header.dataPosition, $0.id) })
                for entry in segment.children.filter({ $0.id == 0x114D9B74 }).flatMap(\.children) where entry.id == 0x4DBB {
                    if let position = try unsigned(entry[0x53AC]), let target = entry[0x53AB] {
                        let id = try reader.payload(of: target.header, limit: 4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
                        if destinations[position] != id { try report(0x80, "Seek at \(entry.header.position) points to the wrong element") }
                    }
                }
                for cue in segment[0x1C53BB6B]?.children ?? [] {
                    for position in cue.children where position.id == 0xB7 {
                        if let offset = try unsigned(position[0xF1]), destinations[offset] != 0x1F43B675 {
                            try report(0x312, "Cue does not point to a Cluster")
                        }
                    }
                }
                if !options.live && segment[0x1C53BB6B] == nil { try report(0x800, "The Segment has no Cues", .warning) }
            }
        } catch Stop.first {}
        return issues
    }
}
extension Matroska {
    static let childrenByParent = Dictionary(grouping: schema.elements.values.compactMap { element in
        element.parent.map { ($0, element) }
    }, by: { $0.0 }).mapValues { $0.map(\.1).sorted { $0.id < $1.id } }
}
