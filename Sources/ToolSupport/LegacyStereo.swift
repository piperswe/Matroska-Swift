import Matroska2

/// Matroska v1/v2 used separate values for a left-eye track, a right-eye track and side-by-side video.
struct LegacyStereo {
    struct Combination {
        let original: IndexedElement
        let number, uid: UInt64
        let planes: [(uid: UInt64, type: UInt64)]
    }
    var modes: [UInt64: UInt64] = [:]
    var combinations: [Combination] = []

    init(document: MatroskaDocument, entries: [(Track, IndexedElement)], enabled: Bool) throws {
        guard enabled else { return }
        var numbers = Set(entries.map { $0.0.number }), identifiers = Set(entries.map { $0.0.uid })
        var unpaired: [(mode: UInt64, track: Track, entry: IndexedElement)] = []
        for (track, entry) in entries {
            guard let video = entry[0xE0], let mode = try document.unsigned(video[0x53B8] ?? video[0x53B9]),
                  (1...3).contains(mode) else { continue }
            modes[video.header.position] = mode == 3 ? 1 : 0
            guard mode != 3 else { continue }
            if let index = unpaired.firstIndex(where: { $0.mode != mode }) {
                let other = unpaired.remove(at: index)
                var number = other.track.number
                repeat {
                    guard number < .max else { throw CoreError.limitExceeded }
                    number += 1
                } while numbers.contains(number)
                var uid: UInt64 = 1
                while identifiers.contains(uid) { uid += 1 }
                numbers.insert(number)
                identifiers.insert(uid)
                combinations.append(Combination(original: other.entry, number: number, uid: uid, planes: [
                    (other.track.uid, other.mode == 2 ? 0 : 1), (track.uid, mode == 2 ? 0 : 1)
                ]))
            } else { unpaired.append((mode, track, entry)) }
        }
    }
}
