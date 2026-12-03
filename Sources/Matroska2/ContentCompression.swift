import Foundation
import LZOkay

public enum ContentCompression: UInt64, Sendable {
    case zlib, bzip2, lzo1x, headerStripping

    public func decode(_ input: Data, settings: Data = Data(), limit: Int = 64 << 20) throws -> Data {
        guard limit >= 0 else { throw CoreError.invalidRange }
        switch self {
        case .headerStripping:
            guard settings.count <= limit, input.count <= limit - settings.count else { throw CoreError.limitExceeded }
            return settings + input
        case .lzo1x:
            return try LZO.decompress(input, limit: limit)
        case .zlib, .bzip2:
            guard UInt64(input.count) <= UInt64(UInt32.max) else { throw CoreError.limitExceeded }
            let bytes = Array(input)
            return try Data(self == .zlib ? Zlib.decode(bytes, limit: limit) : BZip2.decode(bytes, limit: limit))
        }
    }

    public static func deflate(_ data: Data, level: Int32 = 9) throws -> Data {
        guard (-1...9).contains(level) else { throw CoreError.invalidData }
        return Data(ZlibEncoder.encode(Array(data), level: level == -1 ? 6 : Int(level)))
    }
}
