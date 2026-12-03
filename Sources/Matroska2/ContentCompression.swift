import Foundation
import CZlib
import CBZip2
import LZOkay

public enum ContentCompression: UInt64, Sendable {
    case zlib, bzip2, lzo1x, headerStripping
    public func decode(_ input: Data, settings: Data = Data(), limit: Int = 64 << 20) throws -> Data {
        guard limit >= 0 else { throw CoreError.invalidRange }
        switch self {
        case .headerStripping:
            guard settings.count <= limit, input.count <= limit - settings.count else { throw CoreError.limitExceeded }
            return settings + input
        case .lzo1x: return try LZO.decompress(input, limit: limit)
        case .zlib, .bzip2:
            guard UInt64(input.count) <= UInt64(UInt32.max) else { throw CoreError.limitExceeded }
            var capacity = min(limit, max(4096, input.count))
            while true {
                var output = Data(count: max(1, capacity))
                let used: Int? = try output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                    try input.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                        if self == .zlib {
                            var size = uLong(capacity)
                            let code = uncompress(dst.bindMemory(to: UInt8.self).baseAddress, &size,
                                                  src.bindMemory(to: UInt8.self).baseAddress, uLong(src.count))
                            if code == Z_BUF_ERROR { return nil }
                            guard code == Z_OK else { throw CoreError.invalidData }
                            return Int(size)
                        }
                        guard let bound = UInt32(exactly: capacity) else { throw CoreError.limitExceeded }
                        var size = bound
                        let code = BZ2_bzBuffToBuffDecompress(dst.bindMemory(to: CChar.self).baseAddress, &size,
                            UnsafeMutablePointer(mutating: src.bindMemory(to: CChar.self).baseAddress), UInt32(src.count), 0, 0)
                        if code == BZ_OUTBUFF_FULL { return nil }
                        guard code == BZ_OK else { throw CoreError.invalidData }
                        return Int(size)
                    }
                }
                if let used { output.count = used; return output }
                if capacity == limit { throw CoreError.limitExceeded }
                capacity += min(max(1, capacity), limit - capacity)
            }
        }
    }
    public static func deflate(_ data: Data, level: Int32 = Z_BEST_COMPRESSION) throws -> Data {
        let bound = compressBound(uLong(data.count))
        guard let capacity = Int(exactly: bound) else { throw CoreError.limitExceeded }
        var dst = Data(count: capacity), size = bound
        let result = dst.withUnsafeMutableBytes { output in
            data.withUnsafeBytes { input in
                compress2(output.bindMemory(to: UInt8.self).baseAddress, &size, input.bindMemory(to: UInt8.self).baseAddress, uLong(input.count), level)
            }
        }
        guard result == Z_OK else { throw CoreError.invalidData }
        dst.count = Int(size)
        return dst
    }
}
