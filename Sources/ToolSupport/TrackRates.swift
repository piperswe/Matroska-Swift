import Foundation
import Matroska2

func printTrackRates(document: MatroskaDocument, segment: IndexedElement, emit: (String) -> Void) throws {
    let tracks = try document.tracks(in: segment)
    let scale = try document.unsigned(segment[0x1549A966]?[0x2AD7B1], default: 1_000_000)!
    var byteCounts: [UInt64: UInt64] = [:]
    var minimum: Int64?
    var maximum: Int64?
    for cluster in segment.children where cluster.id == 0x1F43B675 {
        let timestamp = try document.unsigned(cluster[0xE7], default: 0)!
        guard let base = Int64(exactly: timestamp) else { throw CoreError.limitExceeded }
        for element in cluster.children {
            guard let item = element.id == 0xA3 ? element : element[0xA1] else { continue }
            let layout = try BlockLayout(reading: document.reader.source, in: item.header.dataPosition..<item.end,
                                         allowTruncatedFixedLace: true)
            let (time, overflow) = base.addingReportingOverflow(Int64(layout.timestamp))
            guard !overflow else { throw CoreError.limitExceeded }
            minimum = min(minimum ?? time, time)
            maximum = max(maximum ?? time, time)
            byteCounts[layout.track, default: 0] += UInt64(layout.frameSizes.reduce(0, +))
        }
    }
    let ticks = UInt64(bitPattern: maximum ?? 0) &- UInt64(bitPattern: minimum ?? 0)
    let nanoseconds = ticks.multipliedFullWidth(by: scale)
    guard nanoseconds.high < 1_000 else { throw CoreError.limitExceeded }
    let microseconds = UInt64(1_000).dividingFullWidth(nanoseconds).quotient
    for track in tracks {
        let numerator = byteCounts[track.number, default: 0].multipliedFullWidth(by: 8_000_000)
        guard microseconds == 0 || numerator.high < microseconds else { throw CoreError.limitExceeded }
        let rate = microseconds == 0 ? 0 : microseconds.dividingFullWidth(numerator).quotient
        let padding = String(repeating: " ", count: max(0, 18 - track.codec.utf8.count))
        emit("Track #\(track.number) \(padding)\(track.codec) \(rate) bits/s\r\n")
    }
}
