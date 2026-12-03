import Foundation
import FoundationABI

final class NativeStream {
    var handle: FileHandle?
    var address: ConstRaw?
    var size = 0, cursor = 0
    var offset: Int64 = 0
    var url: URL?
    var flags: Int32 = 0

    func set(_ id: dataid, _ data: ConstRaw?, _ count: Int) -> err_t? {
        switch Int32(truncatingIfNeeded: id) {
        case MEMSTREAM_DATA:
            guard count >= 0, count == 0 || data != nil else { return -4 }
            address = data
            size = count
            cursor = 0
        case MEMSTREAM_OFFSET:
            guard count == 8, let data else { return -4 }
            offset = data.loadUnaligned(as: Int64.self)
        default: return nil
        }
        return 0
    }
    func get(_ id: dataid, _ out: Raw?, _ count: Int) -> err_t? {
        guard let out else { return -4 }
        switch Int32(truncatingIfNeeded: id) {
        case STREAM_LENGTH:
            guard count >= 8 else { return -4 }
            if let url, let n = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber {
                out.storeBytes(of: n.int64Value, as: Int64.self)
            } else { out.storeBytes(of: Int64(size), as: Int64.self) }
        case MEMSTREAM_OFFSET:
            guard count >= 8 else { return -4 }
            out.storeBytes(of: offset, as: Int64.self)
        case MEMSTREAM_PTR:
            guard count >= MemoryLayout<ConstRaw?>.size else { return -4 }
            out.storeBytes(of: address, as: ConstRaw?.self)
        case STREAM_FLAGS:
            guard count >= 4 else { return -4 }
            out.storeBytes(of: flags, as: Int32.self)
        default: return nil
        }
        return 0
    }
    func open(_ path: UnsafePointer<CChar>?, flags: Int32) -> err_t {
        guard let path else { handle = nil; url = nil; return 0 }
        let name = String(cString: path)
        let url = name.hasPrefix("file://") ? URL(string: name) : URL(fileURLWithPath: name)
        guard let url, url.isFileURL else { return -5 }
        do {
            if flags & SFLAG_CREATE != 0 {
                guard FileManager.default.createFile(atPath: url.path, contents: nil) else { return -22 }
            }
            handle = try flags & SFLAG_RDONLY != 0 ? FileHandle(forReadingFrom: url) : FileHandle(forUpdating: url)
            self.url = url
            self.flags = flags
            return 0
        } catch { return -8 }
    }
    func read(_ out: Raw?, _ count: Int, _ used: UnsafeMutablePointer<Int>?) -> err_t {
        used?.pointee = 0
        guard count >= 0, count == 0 || out != nil else { return -4 }
        if count == 0 { return 0 }
        if let handle {
            do {
                let bytes = try handle.read(upToCount: count) ?? Data()
                bytes.copyBytes(to: out!.assumingMemoryBound(to: UInt8.self), count: bytes.count)
                used?.pointee = bytes.count
                return bytes.count == count ? 0 : -9
            } catch { return -21 }
        }
        let length = min(count, size - cursor)
        if let address, length > 0 { memcpy(out!, address + cursor, length) }
        cursor += length
        used?.pointee = length
        return length == count ? 0 : -9
    }
    func write(_ data: ConstRaw?, _ count: Int, _ used: UnsafeMutablePointer<Int>?) -> err_t {
        used?.pointee = 0
        guard count >= 0, count == 0 || data != nil else { return -4 }
        if count == 0 { return 0 }
        if let handle {
            do { try handle.write(contentsOf: Data(bytesNoCopy: Raw(mutating: data!), count: count, deallocator: .none)) }
            catch { return -22 }
        } else {
            guard let address, count <= size - cursor else { return -4 }
            memcpy(Raw(mutating: address) + cursor, data!, count)
            cursor += count
        }
        used?.pointee = count
        return 0
    }
    func seek(_ delta: Int64, _ mode: Int32) -> Int64 {
        if let handle {
            do {
                let origin: UInt64
                switch mode {
                case SEEK_SET: origin = 0
                case SEEK_CUR: origin = try handle.offset()
                case SEEK_END: origin = try handle.seekToEnd()
                default: return -1
                }
                guard let start = Int64(exactly: origin) else { return -1 }
                let (pos, overflow) = start.addingReportingOverflow(delta)
                guard !overflow, pos >= 0 else { return -1 }
                try handle.seek(toOffset: UInt64(pos))
                return pos
            } catch { return -1 }
        }
        let base: Int64
        switch mode {
        case SEEK_CUR: base = Int64(cursor)
        case SEEK_END: base = Int64(size)
        case SEEK_SET:
            let (value, overflow) = delta.subtractingReportingOverflow(offset)
            guard !overflow else { return -1 }
            cursor = Int(clamping: min(Int64(size), max(0, value)))
            return position
        default: return -1
        }
        let (value, overflow) = base.addingReportingOverflow(delta)
        guard !overflow else { return -1 }
        cursor = Int(min(Int64(size), max(0, value)))
        return position
    }
    private var position: Int64 {
        let result = offset.addingReportingOverflow(Int64(cursor))
        return result.overflow ? -1 : result.partialValue
    }
}

@_cdecl("ms_install_stream")
public func installStream(_ table: UnsafeMutablePointer<stream_vmt>) {
    table.pointee.Open = { p, path, flags in storage(p)?.streamState?.open(path, flags: flags) ?? -4 }
    table.pointee.Duplicate = { p, flags in
        guard let url = storage(p)?.streamState?.url else { return nil }
        return url.path.withCString { streamOpen(p, $0, flags)?.assumingMemoryBound(to: stream.self) }
    }
    table.pointee.Read = { p, out, n, used in storage(p)?.streamState?.read(out, n, used) ?? -4 }
    table.pointee.ReadOneOrMore = { p, out, n, used in
        var count = 0
        let error = storage(p)?.streamState?.read(out, n, &count) ?? -4
        used?.pointee = count
        return count > 0 ? 0 : error
    }
    table.pointee.ReadBlock = { p, block, offset, n, used in
        guard let address = block?.pointee.Ptr, offset >= 0 else { return -4 }
        return storage(p)?.streamState?.read(Raw(mutating: address) + offset, n, used) ?? -4
    }
    table.pointee.Write = { p, data, n, used in storage(p)?.streamState?.write(data, n, used) ?? -4 }
    table.pointee.Seek = { p, pos, mode in filepos_t(storage(p)?.streamState?.seek(Int64(pos), mode) ?? -1) }
    table.pointee.Flush = { p in
        do { try storage(p)?.streamState?.handle?.synchronize(); return 0 } catch { return -22 }
    }
    table.pointee.Skip = { p, n in
        guard let n, let state = storage(p)?.streamState else { return -4 }
        let start = state.seek(0, SEEK_CUR), end = state.seek(Int64(n.pointee), SEEK_CUR)
        guard start >= 0, end >= start else { return -4 }
        n.pointee -= Int(end - start)
        return n.pointee == 0 ? 0 : -9
    }
    table.pointee.Blocking = { _, _ in 0 }
    table.pointee.Wait = { _, _, _ in -5 }
    table.pointee.ResetReadTimeout = { _, _ in -5 }
    table.pointee.OpenDir = { _, _, _ in -5 }
    table.pointee.EnumDir = { _, _, _, _ in -5 }
}

@_cdecl("StreamOpen")
public func streamOpen(_ any: ConstRaw?, _ path: UnsafePointer<CChar>?, _ flags: Int32) -> Raw? {
    guard let raw = nodeCreate(any, UInt32(MS_FILE)) else { return nil }
    if storage(raw)?.streamState?.open(path, flags: flags) == 0 { return raw }
    releaseNode(raw)
    return nil
}
@_cdecl("StreamClose")
public func streamClose(_ p: Raw?) { releaseNode(p) }
