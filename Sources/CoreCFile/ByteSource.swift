import Foundation
import CoreCBare

/// Offsets are absolute. Reads may return fewer bytes than requested.
public protocol ByteSource {
    var length: UInt64 { get }
    func read(at offset: UInt64, count: Int) throws -> Data
}

extension ByteSource {
    public func exactly(at offset: UInt64, count: Int) throws -> Data {
        guard count >= 0, offset <= length, UInt64(count) <= length - offset else { throw CoreError.endOfStream }
        guard count > 0 else { return Data() }
        let first = try read(at: offset, count: count)
        guard !first.isEmpty, first.count <= count else { throw CoreError.endOfStream }
        if first.count == count, first.startIndex == 0 { return first }
        var data = Data(first)
        while data.count < count {
            let part = try read(at: offset + UInt64(data.count), count: count - data.count)
            guard !part.isEmpty, part.count <= count - data.count else { throw CoreError.endOfStream }
            data.append(part)
        }
        return data
    }

    public func chunks(in range: Range<UInt64>, _ consume: (Data) throws -> Void) throws {
        guard range.upperBound <= length else { throw CoreError.endOfStream }
        var offset = range.lowerBound
        while offset < range.upperBound {
            let count = Int(min(65536, range.upperBound - offset))
            try consume(exactly(at: offset, count: count))
            offset += UInt64(count)
        }
    }
}

public struct MemorySource: ByteSource {
    public let bytes: Data
    public init(_ bytes: Data) { self.bytes = Data(bytes) }
    public var length: UInt64 { UInt64(bytes.count) }
    public func read(at offset: UInt64, count: Int) throws -> Data {
        guard count >= 0, offset <= length else { throw CoreError.invalidRange }
        let start = Int(offset)
        return bytes.subdata(in: start..<(start + min(count, bytes.count - start)))
    }
}

public final class FileSource: ByteSource {
    private static let readAhead = 4 * 1024
    public let length: UInt64
    private let handle: FileHandle
    private var buffer = Data()
    private var start: UInt64 = 0
    public init(_ url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        length = try handle.seekToEnd()
    }
    public func read(at offset: UInt64, count: Int) throws -> Data {
        guard count >= 0, offset <= length else { throw CoreError.invalidRange }
        guard count > 0, offset < length else { return Data() }
        let wanted = Int(min(length - offset, UInt64(count)))
        if offset >= start, offset - start < UInt64(buffer.count) {
            let index = Int(offset - start)
            if wanted <= buffer.count - index {
                return buffer.subdata(in: index..<(index + wanted))
            }
        }
        do {
            if buffer.isEmpty || offset != start + UInt64(buffer.count) {
                try handle.seek(toOffset: offset)
            }
            let capacity = Int(min(length - offset, UInt64(max(Self.readAhead, wanted))))
            buffer = try handle.read(upToCount: capacity) ?? Data()
            start = offset
        } catch {
            // The next read must seek if the file position may have changed.
            buffer = Data()
            throw error
        }
        return wanted >= buffer.count ? buffer : Data(buffer.prefix(wanted))
    }
}
