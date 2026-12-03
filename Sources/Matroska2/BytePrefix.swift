@inlinable
@inline(__always)
package func byteVector<Bytes: RandomAccessCollection>(
    _ bytes: Bytes, at index: Int
) -> SIMD16<UInt8> where Bytes.Index == Int, Bytes.Element == UInt8 {
    let first = bytes[index]
    let last = bytes[index + 15]
    return SIMD16(first, bytes[index + 1], bytes[index + 2], bytes[index + 3],
                  bytes[index + 4], bytes[index + 5], bytes[index + 6], bytes[index + 7],
                  bytes[index + 8], bytes[index + 9], bytes[index + 10], bytes[index + 11],
                  bytes[index + 12], bytes[index + 13], bytes[index + 14], last)
}

/// Counts matching bytes within the two input ranges, which use consecutive integer indices.
@inlinable
@inline(__always)
package func commonBytePrefixLength<Bytes: RandomAccessCollection>(
    _ lhs: Bytes, at lhsStart: Int, _ rhs: Bytes, at rhsStart: Int, limit: Int
) -> Int where Bytes.Index == Int, Bytes.Element == UInt8 {
    var length = 0
    // Avoid packing a vector for the short matches common in compressed media.
    while length < min(4, limit) {
        guard lhs[lhsStart + length] == rhs[rhsStart + length] else { return length }
        length += 1
    }
    while limit - length >= 16 {
        let last = length + 15
        guard lhs[lhsStart + last] == rhs[rhsStart + last] else { break }
        let left = byteVector(lhs, at: lhsStart + length)
        let right = byteVector(rhs, at: rhsStart + length)
        guard (left ^ right).max() == 0 else { break }
        length += 16
    }
    while length < limit && lhs[lhsStart + length] == rhs[rhsStart + length] {
        length += 1
    }
    return length
}
