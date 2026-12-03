// Zlib and DEFLATE framing follow RFC 1950 and RFC 1951.
import CoreCBare

enum Zlib {
    static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
                             35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
                              3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193,
                               257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
                               8193, 12289, 16385, 24577]
    static let distanceExtra = (0..<30).map { max(0, ($0 - 2) / 2) }
    static let codeLengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
    static let fixedLiteralLengths = Array(repeating: 8, count: 144) + Array(repeating: 9, count: 112)
        + Array(repeating: 7, count: 24) + Array(repeating: 8, count: 8)
    static let fixedDistanceLengths = Array(repeating: 5, count: 32)
    private static let fixedTrees = Result {
        (try CompressionHuffman(fixedLiteralLengths, maxBits: 15),
         try CompressionHuffman(fixedDistanceLengths, maxBits: 15))
    }

    static func adler32(_ bytes: [UInt8]) -> UInt32 {
        var a: UInt32 = 1
        var b: UInt32 = 0
        let weights = SIMD16<UInt16>(16, 15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1)
        for start in stride(from: 0, to: bytes.count, by: 5552) {
            let end = start + min(5552, bytes.count - start)
            var offset = start
            while end - offset >= 16 {
                // At most 16 vectors keep the sums, prefixes and weighted lanes in UInt16.
                let batchBytes = min(16, (end - offset) / 16) * 16
                let next = offset + batchBytes
                var sums = SIMD16<UInt16>.zero
                var precedingSums = SIMD16<UInt16>.zero
                for index in stride(from: offset, to: next, by: 16) {
                    precedingSums &+= sums
                    sums &+= SIMD16<UInt16>(truncatingIfNeeded: byteVector(bytes, at: index))
                }
                // A byte contributes once per remaining position in the batch.
                let prefixes = SIMD16<UInt32>(truncatingIfNeeded: precedingSums).wrappedSum()
                let weighted = SIMD16<UInt32>(truncatingIfNeeded: sums &* weights).wrappedSum()
                b += UInt32(batchBytes) * a + 16 * prefixes + weighted
                a += SIMD16<UInt32>(truncatingIfNeeded: sums).wrappedSum()
                offset = next
            }
            for byte in bytes[offset..<end] {
                a += UInt32(byte)
                b += a
            }
            a %= 65521
            b %= 65521
        }
        return (b << 16) | a
    }

    static func decode(_ input: [UInt8], limit: Int) throws -> [UInt8] {
        var bits = CompressionBits(input, leastSignificantFirst: true)
        let cmf = try bits.read(8)
        let flags = try bits.read(8)
        guard cmf & 15 == 8, cmf >> 4 <= 7, (cmf * 256 + flags) % 31 == 0,
              flags & 32 == 0 else { throw CoreError.invalidData }
        let window = 1 << (8 + (cmf >> 4))
        var output: [UInt8] = []
        var final = false
        while !final {
            final = try bits.read(1) != 0
            switch try bits.read(2) {
            case 0:
                try bits.align()
                let length = try bits.read(16)
                guard try bits.read(16) == (length ^ 0xffff) else { throw CoreError.invalidData }
                guard length <= limit - output.count else { throw CoreError.limitExceeded }
                try bits.appendBytes(length, to: &output)
            case 1:
                let (literal, distance) = try fixedTrees.get()
                try decodeBlock(literal, distance, window: window, limit: limit, bits: &bits, output: &output)
            case 2:
                let (literal, distance) = try dynamicTrees(&bits)
                try decodeBlock(literal, distance, window: window, limit: limit, bits: &bits, output: &output)
            default: throw CoreError.invalidData
            }
        }
        try bits.align()
        var checksum: UInt32 = 0
        for _ in 0..<4 { checksum = try (checksum << 8) | UInt32(bits.read(8)) }
        guard checksum == adler32(output) else { throw CoreError.invalidData }
        return output
    }

    private static func dynamicTrees(_ bits: inout CompressionBits) throws -> (CompressionHuffman, CompressionHuffman) {
        let literalCount = try bits.read(5) + 257
        let distanceCount = try bits.read(5) + 1
        let codeCount = try bits.read(4) + 4
        guard literalCount <= 286, distanceCount <= 30 else { throw CoreError.invalidData }
        var codes = Array(repeating: 0, count: 19)
        for symbol in codeLengthOrder.prefix(codeCount) { codes[symbol] = try bits.read(3) }
        let tree = try CompressionHuffman(codes, maxBits: 7)
        guard tree.unusedCodes == 0 else { throw CoreError.invalidData }
        let total = literalCount + distanceCount
        var lengths: [Int] = []
        while lengths.count < total {
            let code = try tree.decode(from: &bits)
            let length: Int
            let count: Int
            switch code {
            case 16:
                guard let previous = lengths.last else { throw CoreError.invalidData }
                length = previous
                count = try bits.read(2) + 3
            case 17: length = 0; count = try bits.read(3) + 3
            case 18: length = 0; count = try bits.read(7) + 11
            default: length = code; count = 1
            }
            guard count <= total - lengths.count else { throw CoreError.invalidData }
            lengths.append(contentsOf: repeatElement(length, count: count))
        }
        guard lengths[256] != 0 else { throw CoreError.invalidData }
        let literal = try CompressionHuffman(Array(lengths.prefix(literalCount)), maxBits: 15)
        let distance = try CompressionHuffman(Array(lengths.dropFirst(literalCount)), maxBits: 15)
        guard literal.unusedCodes == 0 || literal.maximumLength == 1,
              distance.unusedCodes == 0 || distance.maximumLength <= 1 else { throw CoreError.invalidData }
        return (literal, distance)
    }

    private static func decodeBlock(_ literal: CompressionHuffman, _ distance: CompressionHuffman,
                                    window: Int, limit: Int, bits: inout CompressionBits,
                                    output: inout [UInt8]) throws {
        while true {
            let symbol = try literal.decode(from: &bits)
            if symbol == 256 { return }
            if symbol < 256 {
                guard output.count < limit else { throw CoreError.limitExceeded }
                output.append(UInt8(symbol))
            } else {
                let lengthIndex = symbol - 257
                guard lengthIndex < lengthBase.count else { throw CoreError.invalidData }
                let length = try lengthBase[lengthIndex] + bits.read(lengthExtra[lengthIndex])
                let distanceIndex = try distance.decode(from: &bits)
                guard distanceIndex < distanceBase.count else { throw CoreError.invalidData }
                let back = try distanceBase[distanceIndex] + bits.read(distanceExtra[distanceIndex])
                guard back <= min(window, output.count) else { throw CoreError.invalidData }
                guard length <= limit - output.count else { throw CoreError.limitExceeded }
                for _ in 0..<length { output.append(output[output.count - back]) }
            }
        }
    }
}
