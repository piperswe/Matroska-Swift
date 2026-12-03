import Foundation
import Matroska2

struct ScheduledElement {
    let node: IndexedElement
    let clusterTime: Int64
    var presentation: Int64 = 0
    var decodeTime: Int64 = 0
    var track: UInt64 = 0
    var keyframe = false
    var laced = false
    var frameOffset: Int64 = 0
    var block: Block?
}

struct ClusterLayout {
    let timestamp: Int64
    var children: [ScheduledElement]
    var unknownSize = false
}

func inputClusters(_ doc: MatroskaDocument, _ segment: IndexedElement, live: Bool) throws -> [ClusterLayout] {
    try segment.children.filter { $0.id == 0x1F43B675 }.map { cluster in
        let raw = try doc.unsigned(cluster[0xE7], default: 0)!
        let (shifted, overflow) = raw.addingReportingOverflow(live ? 12345 : 0)
        guard !overflow, let time = Int64(exactly: shifted) else { throw CoreError.limitExceeded }
        return ClusterLayout(timestamp: time, children: cluster.children.map { ScheduledElement(node: $0, clusterTime: time) }, unknownSize: cluster.header.size == nil)
    }
}

/// Interleave secondary tracks up to the next decode time on the main track.
/// Non-media cluster headers are regenerated when the cluster boundaries move.
func remux(_ originals: [ClusterLayout], document: MatroskaDocument, tracks: [Track], scale: UInt64) throws -> [ClusterLayout] {
    guard let main = tracks.first(where: { $0.type == 1 }) ?? tracks.first(where: { $0.type == 2 }) else {
        throw WireError("No main audio or video track")
    }
    var streams: [UInt64: [ScheduledElement]] = [:]
    let enabled = Set(tracks.map(\.number))
    for cluster in originals {
        for var slot in cluster.children {
            guard let item = slot.node.id == 0xA3 ? slot.node : slot.node[0xA1] else { continue }
            let bytes = try document.reader.source.exactly(at: item.header.dataPosition, count: Int(min(11, item.header.size ?? 0)))
            let field = try VInt(bytes)
            guard bytes.count >= field.width + 3 else { throw WireError("Incomplete block header", at: item.header.position) }
            guard enabled.contains(field.value) else { continue }
            let relative = Int16(bitPattern: UInt16(bytes[field.width]) << 8 | UInt16(bytes[field.width + 1]))
            let (time, overflow) = cluster.timestamp.addingReportingOverflow(Int64(relative))
            guard !overflow else { throw CoreError.limitExceeded }
            slot.presentation = time
            slot.decodeTime = time
            slot.track = field.value
            slot.keyframe = item.id == 0xA3 ? bytes[field.width + 2] & 128 != 0 : slot.node[0xFB] == nil
            slot.laced = bytes[field.width + 2] & 6 != 0
            streams[field.value, default: []].append(slot)
        }
    }
    for number in Array(streams.keys) {
        var stream = streams.removeValue(forKey: number)!
        if stream.count > 2 {
            for i in 1..<(stream.count - 1) where stream[i].presentation > stream[i+1].presentation {
                let distance = stream[i].presentation.subtractingReportingOverflow(stream[i+1].presentation)
                guard !distance.overflow else { throw CoreError.limitExceeded }
                let (decode, overflow) = stream[i-1].decodeTime.addingReportingOverflow(distance.partialValue / 4)
                guard !overflow else { throw CoreError.limitExceeded }
                stream[i].decodeTime = decode
            }
        }
        streams[number] = stream
    }
    guard let primary = streams[main.number], !primary.isEmpty else { return [] }
    let keys = primary.filter(\.keyframe).map(\.decodeTime)
    var boundaries: [Int64] = []
    let second = Int64(1 + (1_000_000_000 - 1) / scale)
    let twoSeconds = Int64(1 + (2_000_000_000 - 1) / scale)
    for (i, time) in keys.enumerated() {
        if let last = boundaries.last, time - last < second, i + 1 < keys.count, keys[i+1] - last < twoSeconds { continue }
        boundaries.append(time)
    }
    guard !boundaries.isEmpty else { throw WireError("Main track has no keyframe") }
    let others = tracks.map(\.number).filter { $0 != main.number }
    var timings: [UInt64: AudioFrameTiming] = [:]
    for track in tracks where track.type == 2 { timings[track.number] = try? AudioFrameTiming(track: track) }
    var partials: [UInt64: (index: Int, nanoseconds: Int64)] = [:]
    var indexes: [UInt64: Int] = [:]
    var index = 0, result: [ClusterLayout] = []
    for (i, start) in boundaries.enumerated() {
        let end = i + 1 < boundaries.count ? boundaries[i+1] : Int64.max
        var output = ClusterLayout(timestamp: max(0, start), children: [])
        while index < primary.count {
            let next = index + 1 < primary.count ? primary[index+1].decodeTime : Int64.max
            for number in others {
                guard let stream = streams[number] else { continue }
                var j = indexes[number, default: 0]
                while j < stream.count && stream[j].decodeTime <= next {
                    let blockEnd = j + 1 < stream.count ? stream[j+1].decodeTime : Int64.max
                    let partial = partials[number]
                    if partial != nil || (stream[j].laced && next != .max && blockEnd > end) {
                        var slot = stream[j]
                        guard let item = slot.node.id == 0xA3 ? slot.node : slot.node[0xA1] else { throw CoreError.invalidData }
                        var block = try document.block(item)
                        var frame = partial?.index ?? 0
                        let startFrame = frame
                        var ns = partial?.nanoseconds ?? 0
                        let startNS = ns
                        let (distance, overflow) = end.subtractingReportingOverflow(slot.presentation)
                        let (limit, exceedsRange) = distance.multipliedReportingOverflow(by: Int64(clamping: scale))
                        while frame < block.frames.count {
                            if let duration = try timings[number]?.nanoseconds(for: block.frames[frame]) {
                                let (finish, overflows) = ns.addingReportingOverflow(duration)
                                guard !overflows else { throw CoreError.limitExceeded }
                                if end != .max && !overflow && !exceedsRange && finish >= limit { break }
                                ns = finish
                            }
                            frame += 1
                        }
                        // When a whole lace fits but the following timestamp crosses the boundary,
                        // the reference scheduler moves that lace intact into the next cluster.
                        if partial == nil && frame == block.frames.count { break }
                        if frame > startFrame {
                            let allFrames = frame == block.frames.count
                            block.frames = Array(block.frames[startFrame..<frame])
                            block.lacing = try block.preferredLacing()
                            slot.block = block
                            slot.frameOffset = startNS
                            output.children.append(slot)
                            if allFrames { partials.removeValue(forKey: number); j += 1; continue }
                        }
                        if frame != 0 { partials[number] = (frame, ns) }
                        break
                    }
                    output.children.append(stream[j])
                    j += 1
                }
                indexes[number] = j
            }
            output.children.append(primary[index])
            index += 1
            if next == end { break }
        }
        result.append(output)
    }
    return result
}

func pairStereoFields(_ layout: inout [ClusterLayout], tracks: Set<UInt64>, document: MatroskaDocument) throws {
    for index in layout.indices {
        var first: [UInt64: Int] = [:]
        var paired: [ScheduledElement] = []
        for slot in layout[index].children {
            guard tracks.contains(slot.track) else { paired.append(slot); continue }
            if let left = first.removeValue(forKey: slot.track) {
                let prior = paired[left]
                guard let leftNode = prior.node.id == 0xA3 ? prior.node : prior.node[0xA1],
                      let rightNode = slot.node.id == 0xA3 ? slot.node : slot.node[0xA1] else { throw CoreError.invalidData }
                var block = try prior.block ?? document.block(leftNode)
                let right = try slot.block ?? document.block(rightNode)
                if block.frames.count == 1 && right.frames.count == 1 {
                    block.frames.append(right.frames[0])
                    block.lacing = try block.preferredLacing()
                    paired[left].block = block
                    continue
                }
            }
            first[slot.track] = paired.count
            paired.append(slot)
        }
        layout[index].children = paired
    }
}
