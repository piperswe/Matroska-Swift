// Incremental RFC 1321 digest for the upstream cleaner regression manifest.
import Foundation

struct MD5 {
    private static let shifts = [
        [7, 12, 17, 22], [5, 9, 14, 20], [4, 11, 16, 23], [6, 10, 15, 21]
    ]
    private static let constants: [UInt32] = [
        0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
        0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
        0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
        0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
        0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
        0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
        0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
        0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391
    ]
    private var a: UInt32 = 0x67452301
    private var b: UInt32 = 0xefcdab89
    private var c: UInt32 = 0x98badcfe
    private var d: UInt32 = 0x10325476
    private var tail: [UInt8] = []
    private var count: UInt64 = 0
    private var words = Array(repeating: UInt32(0), count: 16)

    static func file(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var digest = MD5()
        while let chunk = try file.read(upToCount: 1 << 20), !chunk.isEmpty {
            digest.update(Array(chunk))
        }
        return digest.finalize()
    }

    mutating func update(_ bytes: [UInt8]) {
        count &+= UInt64(bytes.count)
        var offset = 0
        if !tail.isEmpty {
            offset = min(bytes.count, 64 - tail.count)
            tail.append(contentsOf: bytes.prefix(offset))
            if tail.count < 64 { return }
            let block = tail
            compress(block[...])
            tail.removeAll(keepingCapacity: true)
        }
        while bytes.count - offset >= 64 {
            compress(bytes[offset..<(offset + 64)])
            offset += 64
        }
        tail.append(contentsOf: bytes[offset...])
    }

    mutating func finalize() -> String {
        let length = count &* 8
        let zeros = (119 - tail.count) % 64
        let suffix = [UInt8(128)] + Array(repeating: 0, count: zeros)
            + stride(from: 0, to: 64, by: 8).map { UInt8(truncatingIfNeeded: length >> $0) }
        update(suffix)
        var output: [UInt8] = []
        let digits = Array("0123456789abcdef".utf8)
        for word in [a, b, c, d] {
            for shift in [0, 8, 16, 24] {
                let byte = Int((word >> shift) & 255)
                output.append(digits[byte >> 4])
                output.append(digits[byte & 15])
            }
        }
        return String(decoding: output, as: UTF8.self)
    }

    private mutating func compress(_ block: ArraySlice<UInt8>) {
        for index in words.indices {
            let i = block.startIndex + index * 4
            words[index] = UInt32(block[i]) | (UInt32(block[i + 1]) << 8)
                | (UInt32(block[i + 2]) << 16) | (UInt32(block[i + 3]) << 24)
        }
        var (a, b, c, d) = (self.a, self.b, self.c, self.d)
        for i in 0..<64 {
            let phase = i / 16
            let f: UInt32
            let g: Int
            switch phase {
            case 0: f = (b & c) | (~b & d); g = i
            case 1: f = (d & b) | (~d & c); g = (5 * i + 1) & 15
            case 2: f = b ^ c ^ d; g = (3 * i + 5) & 15
            default: f = c ^ (b | ~d); g = (7 * i) & 15
            }
            let bits = a &+ f &+ Self.constants[i] &+ words[g]
            let shift = Self.shifts[phase][i & 3]
            (a, b, c, d) = (d, b &+ ((bits << shift) | (bits >> (32 - shift))), b, c)
        }
        self.a &+= a
        self.b &+= b
        self.c &+= c
        self.d &+= d
    }
}
