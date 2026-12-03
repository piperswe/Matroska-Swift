import Foundation
@_exported import CoreCFile
@_exported import CoreCBare

public struct WireError: Error, CustomStringConvertible, Equatable {
    public let position: UInt64
    public let message: String
    public init(_ message: String, at position: UInt64 = 0) {
        self.message = message
        self.position = position
    }
    public var description: String { "\(message) at byte \(position)" }
}

/// EBML variable-width integer. For size fields only, an all-ones payload denotes unknown size.
public struct VInt: Equatable, Sendable {
    public let value: UInt64
    public let width: Int
    public var isUnknownSize: Bool { value == Self.mask(width) }
    public var signedValue: Int64 { Int64(value) - Int64(Self.mask(width) >> 1) }
    public static func mask(_ width: Int) -> UInt64 {
        (1...8).contains(width) ? (UInt64(1) << (7 * width)) - 1 : 0
    }
    @inlinable public init(_ bytes: some Collection<UInt8>) throws {
        var iterator = bytes.makeIterator()
        try self.init(reading: &iterator)
    }
    @inlinable init(reading iterator: inout some IteratorProtocol<UInt8>) throws {
        guard let first = iterator.next(), first != 0 else { throw WireError("Missing VINT marker") }
        width = first.leadingZeroBitCount + 1
        var value = UInt64(first & (UInt8.max >> width))
        for _ in 1..<width {
            guard let byte = iterator.next() else { throw WireError("Truncated VINT") }
            value = (value << 8) | UInt64(byte)
        }
        self.value = value
    }
    public static func encode(_ value: UInt64?, width: Int? = nil, reserveUnknown: Bool = true) throws -> Data {
        let minimum = value.flatMap { number in (1...8).first { fits(number, $0, reserveUnknown) } }
        let size = width ?? minimum ?? (value == nil ? 1 : 9)
        guard (1...8).contains(size), value.map({ fits($0, size, reserveUnknown) }) ?? true else {
            throw WireError("Value exceeds VINT width")
        }
        return integerBytes((value ?? mask(size)) | (1 << (7 * size)), width: size)
    }
    private static func fits(_ value: UInt64, _ size: Int, _ reserve: Bool) -> Bool {
        reserve ? value < mask(size) : value <= mask(size)
    }
}

public func integerBytes(_ integer: UInt64, width: Int) -> Data {
    guard (0...8).contains(width) else { return Data() }
    return Data((0..<width).reversed().map { UInt8(truncatingIfNeeded: integer >> ($0 * 8)) })
}

public struct CRC32: Sendable {
    private static let table: [UInt32] = (0..<256).map {
        var word = UInt32($0)
        for _ in 0..<8 { word = (word >> 1) ^ (word & 1 == 0 ? 0 : 0xEDB88320) }
        return word
    }
    private var state = UInt32.max
    public init() {}
    public mutating func update(_ bytes: some Sequence<UInt8>) {
        for byte in bytes { state = (state >> 8) ^ Self.table[Int(UInt8(truncatingIfNeeded: state) ^ byte)] }
    }
    public var value: UInt32 { ~state }
    public var littleEndianBytes: Data { Data(integerBytes(UInt64(value), width: 4).reversed()) }
}
