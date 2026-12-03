import Foundation
import CoreCString

public struct Diagnostic: Equatable, Sendable, CustomStringConvertible {
    public enum Severity: Sendable { case error, warning }
    public let severity: Severity
    public let code: Int
    public let message: String
    public var description: String { (severity == .error ? "ERR" : "WRN") + CoreString.hexadecimal(UInt64(UInt32(truncatingIfNeeded: code)), minimumDigits: 3, uppercase: true) + ": " + message }
}
public struct ValidationOptions: Sendable {
    public var live = false
    public var warnings = true
    public var quick = false
    public var divX = false
    public init() {}
}
extension MatroskaDocument {
    private static let singleSections: [UInt32: (Int, String)] = [
        0x1549A966: (0x110, "SegmentInfo"), 0x1654AE6B: (0x120, "TrackInfo"),
        0x1C53BB6B: (0x130, "Cues"), 0x1043A770: (0x140, "Chapters"),
        0x1254C367: (0x150, "Tags"), 0x1941A469: (0x160, "Attachments")
    ]
    package static func firstMetadataDiagnostic(in source: any ByteSource, options: ValidationOptions) throws -> Diagnostic? {
        let prefix = try Self(source, recovering: true, stopBeforeFirstCluster: true)
        // A Segment checksum can depend on bytes after the prefix.
        guard prefix.incompleteSegment?[0xBF] == nil else { return nil }
        return try prefix.validate(options).first
    }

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
            if let checksum = header[0xBF], try !reader.checksum(of: header.header, endingAt: header.end, excluding: checksum.header) {
                try report(12, "The EBML header is damaged (invalid CheckSum)")
                return issues
            }
            for (id, limit, code, label): (UInt32, UInt64, Int, String) in [
                (0x42F7, 1, 5, "read version"), (0x42F2, 4, 6, "max ID length"), (0x42F3, 8, 7, "max size length")
            ] {
                if let value = try unsigned(header[id]), value > limit {
                    try report(code, "The EBML \(label) is not supported: \(value)")
                }
            }
            if !["matroska", "webm"].contains(type) {
                try report(8, "The EBML doctype is not supported: \(type)")
                return issues
            }
            let readVersion = try unsigned(header[0x4285], default: 1)!
            if readVersion > version {
                try report(9, "The DocType version \(version) is higher than the read Doctype version \(readVersion)")
            }
            if type == "matroska", !options.divX, !(1...5).contains(version) {
                try report(10, "Unknown Matroska profile \(version)/\(readVersion)")
            }
            let profile = options.divX ? "matroska+DivX" : (type == "webm" ? type : "matroska v\(version)")
            var voidBytes: UInt64 = 0
            let schema = reader.schema
            func inspect(_ node: IndexedElement, parent: IndexedElement?) throws {
                if node.id == 0xEC { voidBytes += node.end - node.header.position }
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
                        if node.id == 0x18538067 {
                            let pos = child.header.position
                            if options.live {
                                switch child.id {
                                case 0x114D9B74: try report(0x170, "The live stream has a SeekHead at \(pos)", .warning); continue
                                case 0x1C53BB6B: try report(0x171, "The live stream has Cues at \(pos)", .warning); continue
                                case 0x1043A770: try report(0x172, "The live stream has Chapters at \(pos)"); continue
                                case 0x1941A469: try report(0x173, "The live stream has a Attachments at \(pos)"); continue
                                default: break
                                }
                            }
                            if let count = counts[child.id], count > 1 {
                                if child.id == 0x114D9B74 {
                                    if count == 2 { try report(0x103, "Unnecessary secondary SeekHead was found at \(pos)", .warning) }
                                    else { try report(0x101, "Extra SeekHead found at \(pos) (size \(child.header.size ?? 0))", .warning) }
                                } else if let (code, name) = Self.singleSections[child.id] {
                                    try report(code, "Extra \(name) found at \(pos) (size \(child.header.size ?? 0))", code >= 0x150 ? .error : .warning)
                                    continue
                                }
                            }
                        }
                        if let rule = schema.elements[child.id], rule.parent == node.id {
                            let allowed = version >= rule.minimumVersion && (rule.maximumVersion.map { version <= $0 } ?? true)
                                && (type != "webm" || rule.webM)
                            if !allowed && !(options.divX && rule.divX) {
                                try report(0x201, "Invalid '\(rule.name)' for profile '\(profile)' in \(definition.name) at \(node.header.position)")
                            }
                        }
                        if child.id == 0xBF && node.id != Schema.header {
                            if try !reader.checksum(of: node.header, endingAt: node.end, excluding: child.header) {
                                try report(0x203, "Invalid checksum for element '\(definition.name)' at \(node.header.position)")
                            }
                        }
                        try inspect(child, parent: node)
                    }
                    guard node !== incompleteSegment else { return }
                    for child in Matroska.childrenByParent[node.id] ?? [] {
                        let n = counts[child.id] ?? 0
                        let active = version >= child.minimumVersion && (child.maximumVersion.map { version <= $0 } ?? true)
                            && (type != "webm" || child.webM)
                        if active, n < child.minimumCount, child.defaultValue == nil {
                            try report(0x200, "Missing element '\(child.name)' in \(definition.name) at \(node.header.position)")
                        }
                        if node.id != 0x18538067, let max = child.maximumCount, n > max {
                            for extra in node.children.filter({ $0.id == child.id }).dropFirst(max) {
                                try report(0x202, "Unique element '\(child.name)' in \(definition.name) at \(node.header.position) found more than once at \(extra.header.position)")
                            }
                        }
                    }
                    if options.live, node.id == 0x1549A966, let duration = node[0x4489] {
                        try report(0x112, "The live Segment has a duration set at \(duration.header.position)", .warning)
                    }
                } else if let expected = definition.fixedSize, node.header.size != UInt64(expected) {
                    try report(0x20, "Incorrect size for \(definition.name)")
                }
            }
            for node in roots { try inspect(node, parent: nil) }
            if incompleteSegment != nil { return issues }
            let segments = roots.filter { $0.id == 0x18538067 }
            if segments.isEmpty { try report(0x20, "No Segment found") }
            for segment in segments {
                let clusters = segment.children.filter { $0.id == 0x1F43B675 }
                let trackEntries = (segment[0x1654AE6B]?.children ?? []).filter { $0.id == 0xAE }
                var numbers: Set<UInt64> = []
                var video: Set<UInt64> = []
                var unlaced: Set<UInt64> = []
                var seen: Set<UInt64> = []
                for entry in trackEntries {
                    if let n = try unsigned(entry[0xD7]) {
                        numbers.insert(n)
                        if try unsigned(entry[0x83]) == 1 {
                            video.insert(n)
                            try validateVideo(entry, number: n, webM: type == "webm", report: report)
                        }
                        if try unsigned(entry[0x9C], default: 1) == 0 { unlaced.insert(n) }
                    }
                }
                if segment[0x1549A966] == nil {
                    try report(0x40, "The segment is missing a SegmentInfo")
                    continue
                }
                if !options.live { try validateSeekHeads(in: segment, report: report) }
                if !options.live && segment[0x114D9B74] == nil { try report(0x801, "The segment has no SeekHead section", .warning) }
                struct CueTarget: Hashable {
                    let track, time: UInt64
                }
                var pending = Set<CueTarget>()
                let cueTable = options.live ? nil : segment[0x1C53BB6B]
                for point in cueTable?.children ?? [] where point.id == 0xBB {
                    if let time = try unsigned(point[0xB3]) {
                        for position in point.children where position.id == 0xB7 {
                            if let track = try unsigned(position[0xF7]) { pending.insert(CueTarget(track: track, time: time)) }
                        }
                    }
                }
                var unknownBlocks: [(UInt64, UInt64)] = []
                var previousTime: UInt64?
                for cluster in clusters {
                    var initialNonKeyframes = Set<UInt64>()
                    var keyframes = Set<UInt64>()
                    let clusterTime = try unsigned(cluster[0xE7])
                    if let time = clusterTime {
                        if let previousTime, previousTime >= time && !video.isEmpty {
                            try report(0xC2, "The timestamp of the Cluster at \(cluster.header.position) is not incrementing (may be intentional)", .warning)
                        }
                        previousTime = time
                    }
                    if cluster[0xE7] == nil { try report(0xC1, "Cluster at \(cluster.header.position) has no timestamp") }
                    for child in cluster.children {
                        guard let item = child.id == 0xA3 ? child : child[0xA1] else { continue }
                        let prefix = try blockPrefix(of: item)
                        guard let field = try? VInt(prefix), prefix.count >= field.width + 3 else {
                            try report(0xB2, "Invalid Block header at \(item.header.position)")
                            continue
                        }
                        let number = field.value, flags = prefix[field.width+2]
                        if let clusterTime {
                            let delta = Int16(bitPattern: UInt16(prefix[field.width]) << 8 | UInt16(prefix[field.width + 1]))
                            let (time, overflow) = delta >= 0 ? clusterTime.addingReportingOverflow(UInt64(delta))
                                : clusterTime.subtractingReportingOverflow(UInt64(delta.magnitude))
                            if !overflow { pending.remove(CueTarget(track: number, time: time)) }
                        }
                        seen.insert(number)
                        if !numbers.contains(number) {
                            let name = item.id == 0xA3 ? "SimpleBlock" : "Block"
                            try report(0xC3, "Unknown track #\(number) in Cluster at \(cluster.header.position) in \(name) at \(item.header.position)")
                            unknownBlocks.append((item.header.position, number))
                        }
                        if flags & 6 != 0 && unlaced.contains(number) {
                            try report(0xB0, "Block at \(item.header.position) track #\(number) is laced but the track is not")
                        }
                        if video.contains(number) {
                            let key = item.id == 0xA3 ? flags & 128 != 0 : child[0xFB] == nil
                            if key { keyframes.insert(number) }
                            else if !keyframes.contains(number) { initialNonKeyframes.insert(number) }
                        }
                    }
                    for n in initialNonKeyframes.intersection(keyframes).sorted() {
                        try report(0xC0, "First Block for video track #\(n) in Cluster at \(cluster.header.position) is not a keyframe", .warning)
                    }
                }
                for (position, number) in unknownBlocks {
                    try report(0xB2, "Block at \(position) is using an unknown track #\(number)")
                }
                for (index, cluster) in clusters.enumerated() {
                    if let entry = cluster[0xAB], let size = try unsigned(entry) {
                        if index == 0 {
                            try report(0xA0, "The PrevSize \(size) was set on the first Cluster at \(entry.header.position)")
                        } else {
                            let distance = cluster.header.position - clusters[index - 1].header.position
                            if distance != size { try report(0xA1, "The Cluster PrevSize \(size) at \(entry.header.position) should be \(distance)") }
                        }
                    }
                    if let entry = cluster[0xA7], let position = try unsigned(entry) {
                        let expected = cluster.header.position - segment.header.dataPosition
                        if position != expected { try report(0xA2, "The Cluster position \(position) at \(entry.header.position) should be \(expected)") }
                    }
                }
                let tick = try unsigned(segment[0x1549A966]?[0x2AD7B1], default: 1_000_000)!
                let destinations = Dictionary(uniqueKeysWithValues: segment.children.map { ($0.header.position - segment.header.dataPosition, $0.id) })
                for cue in cueTable?.children ?? [] {
                    for position in cue.children where position.id == 0xB7 {
                        if let time = try unsigned(cue[0xB3]), let track = try unsigned(position[0xF7]),
                           !clusters.isEmpty && pending.contains(CueTarget(track: track, time: time)) {
                            let product = time.multipliedFullWidth(by: tick)
                            guard product.high < 1_000_000 else { throw CoreError.limitExceeded }
                            let ms = UInt64(1_000_000).dividingFullWidth(product).quotient
                            try report(0x312, "CueEntry Track #\(track) and timestamp \(ms) ms not found")
                        }
                        if let offset = try unsigned(position[0xF1]), destinations[offset] != 0x1F43B675 {
                            try report(0x312, "Cue does not point to a Cluster")
                        }
                    }
                }
                if !options.live && clusters.count > 1 && segment[0x1C53BB6B] == nil {
                    try report(0x800, "The segment has Clusters but no Cues section (bad for seeking)", .warning)
                }
                let attachmentIDs = try segment[0x1941A469].map { section in
                    Set(try section.children.filter { $0.id == 0x61A7 }.compactMap { try unsigned($0[0x46AE]) })
                }
                for entry in trackEntries { try validateTrack(entry, webM: type == "webm", attachmentIDs: attachmentIDs, report: report) }
                for n in numbers.subtracting(seen).sorted() { try report(0xB8, "Track #\(n) is defined but has no frame", .warning) }
            }
            if voidBytes > 4096 { try report(0xD0, "There are \(voidBytes) bytes of void data\r\n", .warning) }
        } catch Stop.first {}
        return issues
    }
}
extension Matroska {
    static let childrenByParent = Dictionary(grouping: schema.elements.values.compactMap { element in
        element.parent.map { ($0, element) }
    }, by: { $0.0 }).mapValues { $0.map(\.1).sorted { $0.id < $1.id } }
}
