import Foundation
import CoreCString

extension MatroskaDocument {
    func validateSeekHeads(in segment: IndexedElement,
                           report: (Int, String, Diagnostic.Severity) throws -> Void) throws {
        let sections: [(id: UInt32, name: String, code: Int)] = [
            (0x1549A966, "SegmentInfo", 0x62), (0x1654AE6B, "TrackInfo", 0x64),
            (0x1C53BB6B, "Cues", 0x66), (0x1254C367, "Tags", 0x68),
            (0x1043A770, "Chapters", 0x6A), (0x1941A469, "Attachments", 0x6C)
        ]
        let heads = segment.children.filter { $0.id == 0x114D9B74 }
        let clusters = Set(segment.children.filter { $0.id == 0x1F43B675 }.map { $0.header.position })
        for (index, head) in heads.prefix(2).enumerated() {
            var referenced = Set<UInt32>()
            for seek in head.children where seek.id == 0x4DBB {
                let bytes = try seek[0x53AB].flatMap { entry in
                    entry.header.size.map { $0 <= 4 } == true ? try reader.payload(of: entry.header, limit: 4) : nil
                } ?? Data()
                let id = bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
                let label = bytes.isEmpty ? "[00]" : bytes.map { "[" + CoreString.hexadecimal(UInt64($0), minimumDigits: 2, uppercase: true) + "]" }.joined()
                let description = "The SeekPoint at \(seek.header.position)"
                guard let offset = try unsigned(seek[0x53AC]) else {
                    try report(0x60, "\(description) has an unknown position (ID \(label))", .error)
                    continue
                }
                let (position, overflow) = segment.header.dataPosition.addingReportingOverflow(offset)
                guard !overflow else {
                    try report(0x60, "\(description) has an unknown position (ID \(label))", .error)
                    continue
                }
                if id == 0 {
                    try report(0x61, "\(description) has no ID defined (position \(position))", .error)
                } else if let section = sections.first(where: { $0.id == id }) {
                    referenced.insert(id)
                    if let node = segment[id] {
                        if node.header.position != position {
                            try report(section.code + 1, "\(description) references a \(section.name) at wrong position \(position) (real \(node.header.position))", .error)
                        }
                    } else {
                        try report(section.code, "\(description) references an unknown \(section.name) at \(position)", .error)
                    }
                } else if id == head.id {
                    if position == head.header.position {
                        try report(0x6E, "\(description) references references its own SeekHead", .error)
                    } else if index == 0 {
                        referenced.insert(id)
                        if heads.count < 2 { try report(0x6F, "\(description) references an unknown secondary SeekHead at \(position)", .error) }
                    } else if position != heads[0].header.position {
                        try report(0x70, "\(description) references an unknown extra SeekHead at \(position)", .error)
                    }
                } else if id == 0x1F43B675 {
                    if !clusters.isEmpty, !clusters.contains(position) {
                        try report(0x71, "\(description) references a Cluster not found at \(position)", .error)
                    }
                } else {
                    try report(0x860, "\(description) references an element that is not a known level 1 ID \(label) at \(position))", .warning)
                }
            }
            if index == 0 {
                for section in sections where segment[section.id] != nil && !referenced.contains(section.id) {
                    try report(0x861, "The \(section.name) is not referenced in the main SeekHead", .warning)
                }
                if heads.count > 1 && !referenced.contains(head.id) {
                    try report(0x861, "The secondary SeekHead is not referenced in the main SeekHead", .warning)
                }
            }
        }
    }
}
