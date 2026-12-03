import Foundation

public enum Lacing: UInt8, Sendable, CaseIterable { case none, xiph, fixed, ebml }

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
        let data = Data(payload)
        var cursor = 0
        func byte() throws -> Int {
            guard cursor < data.count else { throw WireError("Truncated block header") }
            defer { cursor += 1 }
            return Int(data[cursor])
        }
        func vint() throws -> VInt {
            let value = try VInt(data[cursor...])
            cursor += value.width
            return value
        }
        let track = try vint().value
        guard track > 0 else { throw WireError("Invalid track number") }
        let timestamp = try Int16(bitPattern: UInt16(byte() << 8 | byte()))
        let flags = UInt8(try byte())
        let lacing = Lacing(rawValue: flags >> 1 & 3)!
        let count = lacing == .none ? 1 : try byte() + 1
        var sizes: [Int] = []
        var total = 0
        for index in 0..<(count - 1) {
            let size: Int
            switch lacing {
            case .fixed:
                guard (data.count - cursor).isMultiple(of: count) else { throw WireError("Uneven fixed lace") }
                size = (data.count - cursor) / count
            case .xiph:
                var length = 0
                while true {
                    let part = try byte()
                    guard length <= data.count - part else { throw WireError("Xiph lace exceeds block") }
                    length += part
                    if part != 255 { break }
                }
                size = length
            case .ebml:
                let field = try vint()
                let previous = Int64(sizes.last ?? 0)
                guard let length = Int(exactly: index == 0 ? Int64(field.value) : previous + field.signedValue) else {
                    throw WireError("Invalid EBML lace length")
                }
                size = length
            case .none: throw WireError("Invalid lace count")
            }
            guard size >= 0, size <= data.count - cursor - total else { throw WireError("Lace exceeds block") }
            sizes.append(size)
            total += size
        }
        sizes.append(data.count - cursor - total)
        self.init(track: track, timestamp: timestamp, flags: flags, lacing: lacing, frames: sizes.map { length in
            defer { cursor += length }
            return data.subdata(in: cursor..<(cursor + length))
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
                if index == 0 { data.append(try VInt.encode(UInt64(frame.count), reserveUnknown: false)) }
                else {
                    let delta = Int64(frame.count) - Int64(frames[index - 1].count)
                    guard let width = (1...8).first(where: {
                        let bias = Int64(VInt.mask($0) >> 1)
                        return (-bias...bias + 1).contains(delta)
                    }) else { throw WireError("Lace size difference exceeds range") }
                    data.append(try VInt.encode(UInt64(delta + Int64(VInt.mask(width) >> 1)), width: width, reserveUnknown: false))
                }
            }
        }
        for frame in frames { data.append(frame) }
        return data
    }
}
