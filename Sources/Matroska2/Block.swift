import Foundation

public enum Lacing: UInt8, Sendable, CaseIterable { case none, xiph, fixed, ebml }

/// Parses only the block header. A caller can seek straight to any frame without reading its data.
public struct BlockLayout: Equatable, Sendable {
    public let track: UInt64
    public let timestamp: Int16
    public let flags: UInt8
    public let lacing: Lacing
    public let headerSize: Int
    public let frameSizes: [Int]

    /// Reads a block header in bounded chunks, leaving its frame payloads in the source.
    public init(reading source: any ByteSource, in range: Range<UInt64>, allowTruncatedFixedLace: Bool = false) throws {
        guard range.upperBound <= source.length, let size = Int(exactly: range.upperBound - range.lowerBound) else {
            throw CoreError.invalidRange
        }
        var cursor = range.lowerBound
        var buffer = Data()
        var index = 0
        try self.init(payloadSize: size, allowTruncatedFixedLace: allowTruncatedFixedLace) {
            if index == buffer.count {
                buffer = try source.exactly(at: cursor, count: Int(min(1024, range.upperBound - cursor)))
                index = 0
            }
            defer { cursor += 1; index += 1 }
            return buffer[buffer.startIndex + index]
        }
    }

    /// The foundation C reader discards a trailing remainder on malformed fixed laces.
    /// Swift callers validate these laces by default.
    public init(payloadSize: Int, allowTruncatedFixedLace: Bool = false, nextByte: () throws -> UInt8) throws {
        var cursor = 0
        func byte() throws -> Int {
            guard cursor < payloadSize else { throw WireError("Truncated block header") }
            cursor += 1
            return Int(try nextByte())
        }
        func vint() throws -> VInt {
            let first = UInt8(try byte())
            guard first != 0 else { throw WireError("Invalid block VINT") }
            var bytes = Data([first])
            for _ in 0..<first.leadingZeroBitCount { bytes.append(UInt8(try byte())) }
            return try VInt(bytes)
        }
        track = try vint().value
        guard track > 0 else { throw WireError("Invalid track number") }
        timestamp = try Int16(bitPattern: UInt16(byte() << 8 | byte()))
        flags = UInt8(try byte())
        lacing = Lacing(rawValue: flags >> 1 & 3)!
        let count = lacing == .none ? 1 : try byte() + 1
        var sizes: [Int] = []
        var total = 0
        for index in 0..<(count - 1) {
            let size: Int
            switch lacing {
            case .fixed:
                guard allowTruncatedFixedLace || (payloadSize - cursor).isMultiple(of: count) else { throw WireError("Uneven fixed lace") }
                size = (payloadSize - cursor) / count
            case .xiph:
                var length = 0
                while true {
                    let part = try byte()
                    guard length <= payloadSize - part else { throw WireError("Xiph lace exceeds block") }
                    length += part
                    if part != 255 { break }
                }
                size = length
            case .ebml:
                let field = try vint()
                let previous = Int64(sizes.last ?? 0)
                let (sum, overflow) = previous.addingReportingOverflow(field.signedValue)
                guard !overflow, let length = Int(exactly: index == 0 ? Int64(field.value) : sum) else {
                    throw WireError("Invalid EBML lace length")
                }
                size = length
            case .none: throw WireError("Invalid lace count")
            }
            guard size >= 0, size <= payloadSize - cursor - total else { throw WireError("Lace exceeds block") }
            sizes.append(size)
            total += size
        }
        sizes.append(lacing == .fixed ? (payloadSize - cursor) / count : payloadSize - cursor - total)
        frameSizes = sizes
        headerSize = cursor
    }
}

public struct Block: Equatable, Sendable {
    public var track: UInt64
    public var timestamp: Int16
    public var flags: UInt8
    public var lacing: Lacing
    public var frames: [Data]
    public init(track: UInt64, timestamp: Int16, flags: UInt8 = 0, lacing: Lacing = .none, frames: [Data]) {
        self.track = track
        self.timestamp = timestamp
        self.flags = flags & ~6
        self.lacing = lacing
        self.frames = frames
    }
    public init(_ payload: Data) throws {
        var offset = payload.startIndex
        let header = try BlockLayout(payloadSize: payload.count) {
            defer { offset += 1 }
            return payload[offset]
        }
        self.init(track: header.track, timestamp: header.timestamp, flags: header.flags, lacing: header.lacing,
                  frames: header.frameSizes.map { size in
                      defer { offset += size }
                      return payload.subdata(in: offset..<(offset + size))
                  })
    }

    public func preferredLacing() throws -> Lacing {
        guard frames.count > 1 else { return .none }
        if frames.allSatisfy({ $0.count == frames[0].count }) { return .fixed }
        let sizes = frames.dropLast().map(\.count)
        let xiph = sizes.reduce(0) { $0 + $1 / 255 + 1 }
        var ebml = try VInt.encode(UInt64(sizes[0])).count
        var difference = sizes.last! % 255
        for size in sizes.dropFirst() {
            difference = size - difference
            ebml += (1...8).first { UInt64(difference.magnitude) <= VInt.mask($0) >> 1 } ?? 8
        }
        return xiph < ebml ? .xiph : .ebml
    }

    public func encoded() throws -> Data {
        guard track > 0, (1...256).contains(frames.count), lacing != .none || frames.count == 1 else {
            throw WireError("Invalid track or frame count")
        }
        var data = try VInt.encode(track, reserveUnknown: false)
        data.append(integerBytes(UInt64(UInt16(bitPattern: timestamp)), width: 2))
        data.append((flags & ~6) | lacing.rawValue << 1)
        if lacing != .none { data.append(UInt8(frames.count - 1)) }
        if lacing == .fixed, frames.contains(where: { $0.count != frames[0].count }) { throw WireError("Uneven fixed lace") }
        for (index, frame) in frames.dropLast().enumerated() {
            if lacing == .xiph {
                data.append(contentsOf: repeatElement(UInt8(255), count: frame.count / 255))
                data.append(UInt8(frame.count % 255))
            } else if lacing == .ebml {
                if index == 0 { data.append(try VInt.encode(UInt64(frame.count))) }
                else {
                    let delta = Int64(frame.count) - Int64(frames[index - 1].count)
                    guard let width = (1...8).first(where: {
                        let bias = Int64(VInt.mask($0) >> 1)
                        return (-bias...bias).contains(delta)
                    }) else { throw WireError("Lace size difference exceeds range") }
                    data.append(try VInt.encode(UInt64(delta + Int64(VInt.mask(width) >> 1)), width: width, reserveUnknown: false))
                }
            }
        }
        for frame in frames { data.append(frame) }
        return data
    }
}
