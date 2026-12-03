import CoreCBare

struct CompressionBits {
    let bytes: [UInt8]
    let leastSignificantFirst: Bool
    private var offset = 0
    private var buffer: UInt64 = 0
    private var available = 0

    init(_ bytes: [UInt8], leastSignificantFirst: Bool) {
        self.bytes = bytes
        self.leastSignificantFirst = leastSignificantFirst
    }

    mutating func read(_ count: Int) throws -> Int {
        while available < count {
            guard offset < bytes.count else { throw CoreError.invalidData }
            let byte = UInt64(bytes[offset])
            offset += 1
            if leastSignificantFirst { buffer |= byte << available }
            else { buffer = (buffer << 8) | byte }
            available += 8
        }
        let mask = (UInt64(1) << count) - 1
        available -= count
        if leastSignificantFirst {
            let value = Int(buffer & mask)
            buffer >>= count
            return value
        }
        return Int((buffer >> available) & mask)
    }

    mutating func align() throws {
        _ = try read(available % 8)
    }

    // Stored DEFLATE blocks call this only at a byte boundary.
    mutating func appendBytes(_ count: Int, to output: inout [UInt8]) throws {
        guard available == 0, count <= bytes.count - offset else { throw CoreError.invalidData }
        output.append(contentsOf: bytes[offset..<(offset + count)])
        offset += count
    }
}

struct CompressionHuffman {
    private let counts: [Int]
    private let firstCodes: [Int]
    private let firstIndices: [Int]
    private let symbols: [Int]
    let unusedCodes: Int
    let maximumLength: Int

    init(_ lengths: [Int], maxBits: Int) throws {
        var counts = Array(repeating: 0, count: maxBits + 1)
        for length in lengths {
            guard (0...maxBits).contains(length) else { throw CoreError.invalidData }
            if length != 0 { counts[length] += 1 }
        }
        maximumLength = counts.lastIndex(where: { $0 != 0 }) ?? 0
        var codes = counts.map { _ in 0 }
        var indices = codes
        var available = 1
        for length in 1...maxBits {
            available = (available << 1) - counts[length]
            guard available >= 0 else { throw CoreError.invalidData }
            codes[length] = (codes[length - 1] + counts[length - 1]) << 1
            indices[length] = indices[length - 1] + counts[length - 1]
        }
        unusedCodes = available
        var positions = indices
        var symbols = Array(repeating: 0, count: lengths.count - lengths.filter { $0 == 0 }.count)
        for (symbol, length) in lengths.enumerated() where length != 0 {
            symbols[positions[length]] = symbol
            positions[length] += 1
        }
        self.counts = counts
        self.firstCodes = codes
        self.firstIndices = indices
        self.symbols = symbols
    }

    func decode(from bits: inout CompressionBits) throws -> Int {
        guard maximumLength > 0 else { throw CoreError.invalidData }
        var code = 0
        for length in 1...maximumLength {
            code = (code << 1) | (try bits.read(1))
            let index = code - firstCodes[length]
            if index >= 0 && index < counts[length] {
                return symbols[firstIndices[length] + index]
            }
        }
        throw CoreError.invalidData
    }
}
