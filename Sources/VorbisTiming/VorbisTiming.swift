import Foundation

/// Reads only the Vorbis I setup information needed to timestamp Matroska packets.
public struct VorbisTiming: Sendable {
    public enum Failure: Error { case invalidHeader, truncated, invalidMode }
    public let sampleRate: UInt32
    public let blockSizes: [Int]
    private let modes: [Bool]

    public init(identification: Data, setup: Data) throws {
        let id = Array(identification)
        guard id.count >= 30, id.prefix(7).elementsEqual([1] + "vorbis".utf8), id[7...10].allSatisfy({ $0 == 0 }),
              id[11] > 0, id[29] & 1 != 0, setup.prefix(7).elementsEqual([5] + "vorbis".utf8) else { throw Failure.invalidHeader }
        sampleRate = id[12...15].reversed().reduce(0) { $0 << 8 | UInt32($1) }
        let small = Int(id[28] & 15), large = Int(id[28] >> 4)
        guard sampleRate > 0, small >= 6, large <= 13, large >= small else { throw Failure.invalidHeader }
        blockSizes = [1 << small, 1 << large]
        var bits = Bits(Data(setup.dropFirst(7)))
        for _ in 0..<(try bits.read(8) + 1) { try bits.codebook() }
        for _ in 0..<(try bits.read(6) + 1) { guard try bits.read(16) == 0 else { throw Failure.invalidHeader } }
        for _ in 0..<(try bits.read(6) + 1) { try bits.floor() }
        for _ in 0..<(try bits.read(6) + 1) { try bits.residue() }
        for _ in 0..<(try bits.read(6) + 1) { try bits.mapping(channels: Int(id[11])) }
        let count = try bits.read(6) + 1
        var modes: [Bool] = []
        for _ in 0..<count {
            modes.append(try bits.read(1) == 1)
            guard try bits.read(16) == 0, try bits.read(16) == 0 else { throw Failure.invalidHeader }
            try bits.skip(8)
        }
        guard try bits.read(1) == 1 else { throw Failure.invalidHeader }
        self.modes = modes
    }
    /// Historical mkclean uses the high mode bits when calculating lace split points.
    /// Keep that policy distinct from the standard Vorbis packet mode decoder.
    public func foundationBlockSize(for packet: Data) throws -> Int {
        guard let first = packet.first else { throw Failure.truncated }
        let mode = Int(first & 0x7F) >> (7 - bitWidth(modes.count - 1))
        guard modes.indices.contains(mode) else { throw Failure.invalidMode }
        return blockSizes[modes[mode] ? 1 : 0]
    }
    public func blockSize(for packet: Data) throws -> Int {
        var bits = Bits(Data(packet))
        guard try bits.read(1) == 0 else { throw Failure.invalidMode }
        let mode = try bits.read(bitWidth(modes.count - 1))
        guard modes.indices.contains(mode) else { throw Failure.invalidMode }
        return blockSizes[modes[mode] ? 1 : 0]
    }
}
private func bitWidth(_ n: Int) -> Int { Int.bitWidth - n.leadingZeroBitCount }
private struct Bits {
    let data: Data
    var position = 0
    init(_ data: Data) { self.data = data }
    mutating func skip(_ n: Int) throws {
        guard n >= 0, n <= data.count * 8 - position else { throw VorbisTiming.Failure.truncated }
        position += n
    }
    mutating func read(_ width: Int) throws -> Int {
        let start = position
        try skip(width)
        var result = 0
        for i in 0..<width { result |= Int((data[(start+i)/8] >> ((start+i)%8)) & 1) << i }
        return result
    }
    mutating func codebook() throws {
        guard try read(24) == 0x564342 else { throw VorbisTiming.Failure.invalidHeader }
        let dimensions = try read(16), entries = try read(24)
        guard dimensions > 0, entries > 0 else { throw VorbisTiming.Failure.invalidHeader }
        if try read(1) != 0 {
            var length = try read(5) + 1, left = entries
            while left > 0 {
                guard length <= 32 else { throw VorbisTiming.Failure.invalidHeader }
                let run = try read(bitWidth(left))
                guard run <= left else { throw VorbisTiming.Failure.invalidHeader }
                left -= run
                length += 1
            }
        } else if try read(1) == 0 { try skip(entries * 5) }
        else { for _ in 0..<entries where try read(1) != 0 { try skip(5) } }
        let lookup = try read(4)
        guard lookup <= 2 else { throw VorbisTiming.Failure.invalidHeader }
        if lookup == 0 { return }
        try skip(64)
        let width = try read(4) + 1
        try skip(1)
        let count: Int
        if lookup == 1 {
            var low = 1, high = entries
            while low < high {
                let candidate = low + (high - low + 1) / 2
                var product = 1
                for _ in 0..<dimensions {
                    if product > entries / candidate { product = entries + 1; break }
                    product *= candidate
                }
                if product <= entries { low = candidate } else { high = candidate - 1 }
            }
            count = low
        } else {
            let (product, overflow) = entries.multipliedReportingOverflow(by: dimensions)
            guard !overflow else { throw VorbisTiming.Failure.invalidHeader }
            count = product
        }
        let (size, overflow) = count.multipliedReportingOverflow(by: width)
        guard !overflow else { throw VorbisTiming.Failure.invalidHeader }
        try skip(size)
    }
    mutating func floor() throws {
        switch try read(16) {
        case 0:
            try skip(54)
            let books = try read(4) + 1
            try skip(books * 8)
        case 1:
            let count = try read(5)
            var classes: [Int] = []
            for _ in 0..<count { classes.append(try read(4)) }
            var dimensions: [Int] = []
            for _ in 0..<((classes.max() ?? -1) + 1) {
                dimensions.append(try read(3) + 1)
                let subclasses = try read(2)
                if subclasses != 0 { try skip(8) }
                try skip(8 << subclasses)
            }
            try skip(2)
            let width = try read(4)
            for index in classes { try skip(dimensions[index] * width) }
        default: throw VorbisTiming.Failure.invalidHeader
        }
    }
    mutating func residue() throws {
        guard try read(16) <= 2 else { throw VorbisTiming.Failure.invalidHeader }
        try skip(72)
        let classes = try read(6) + 1
        try skip(8)
        var books = 0
        for _ in 0..<classes {
            books += try read(3).nonzeroBitCount
            if try read(1) != 0 { books += try read(5).nonzeroBitCount }
        }
        try skip(books * 8)
    }
    mutating func mapping(channels: Int) throws {
        guard try read(16) == 0 else { throw VorbisTiming.Failure.invalidHeader }
        let submaps = try read(1) == 0 ? 1 : try read(4) + 1
        if try read(1) != 0 {
            let pairs = try read(8) + 1
            try skip(pairs * 2 * bitWidth(channels - 1))
        }
        guard try read(2) == 0 else { throw VorbisTiming.Failure.invalidHeader }
        if submaps > 1 { try skip(channels * 4) }
        try skip(submaps * 24)
    }
}
