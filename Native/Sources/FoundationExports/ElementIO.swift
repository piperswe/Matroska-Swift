import Foundation
import FoundationABI
import Matroska2

/// Uses the caller's stream virtual methods, including streams supplied by external clients.
struct Input: ByteSource {
    let pointer: Raw
    let length: UInt64
    init(_ pointer: Raw) throws {
        self.pointer = pointer
        let start = ms_stream_seek(pointer, 0, SEEK_CUR)
        let end = ms_stream_seek(pointer, 0, SEEK_END)
        guard start >= 0, end >= start, ms_stream_seek(pointer, start, SEEK_SET) == start else { throw CoreError.invalidRange }
        length = UInt64(end)
    }
    func read(at offset: UInt64, count: Int) throws -> Data {
        guard let pos = filepos_t(exactly: offset), ms_stream_seek(pointer, pos, SEEK_SET) == pos else { throw CoreError.invalidRange }
        var data = Data(count: count), used = 0
        let code = data.withUnsafeMutableBytes { ms_stream_read(pointer, $0.baseAddress, count, &used) }
        guard code == 0 || code == -9, used >= 0, used <= count else { throw CoreError.endOfStream }
        data.count = used
        return data
    }
}
private func childContext(_ parent: UnsafePointer<ebml_context>?, _ id: UInt32) -> UnsafePointer<ebml_context>? {
    guard let parent else { return nil }
    for table in [parent.pointee.Semantic, parent.pointee.GlobalContext] {
        var row = table
        while let ctx = row?.pointee.eClass {
            if ctx.pointee.Id == id { return ctx }
            row = row?.advanced(by: 1)
        }
    }
    return nil
}
private func parsed(_ header: ElementHeader, _ ctx: UnsafePointer<ebml_context>?, _ input: Raw, _ limit: UInt64, _ profile: Int32) -> Raw? {
    guard let p = createElement(input, ctx ?? EBML_getContextDummy(), 0, profile), let e = element(p) else { return nil }
    if ctx == nil {
        let dummy = p.assumingMemoryBound(to: ebml_dummy.self)
        dummy.pointee.DummyContext = EBML_getContextDummy().pointee
        dummy.pointee.DummyContext.Id = header.id
        withUnsafePointer(to: &dummy.pointee.DummyContext) { e.pointee.Context = $0 }
    }
    e.pointee.ElementPosition = filepos_t(header.position)
    e.pointee.SizePosition = filepos_t(header.dataPosition) - filepos_t(header.sizeWidth)
    e.pointee.SizeLength = Int8(header.sizeWidth)
    e.pointee.DataSize = header.size.map(filepos_t.init) ?? -1
    e.pointee.EndPosition = filepos_t(header.size.map { header.dataPosition + $0 } ?? limit)
    infiniteSize(p, header.size == nil ? 1 : 0)
    e.pointee.bNeedDataSizeUpdate = 0
    _ = ms_stream_seek(input, filepos_t(header.dataPosition), SEEK_SET)
    return p
}
@_cdecl("EBML_FindNextId")
public func findID(_ stream: Raw?, _ ctx: UnsafePointer<ebml_context>?, _ maximum: Int) -> Raw? {
    guard let stream, let source = try? Input(stream), let pos = UInt64(exactly: ms_stream_seek(stream, 0, SEEK_CUR)),
          let h = try? EBMLReader(source).header(at: pos, before: source.length),
          h.size.map({ $0 <= UInt64(bitPattern: Int64(maximum)) }) ?? true else { return nil }
    return parsed(h, h.id == ctx?.pointee.Id ? ctx : nil, stream, source.length, -1)
}
@_cdecl("EBML_FindNextElement")
public func findElement(_ stream: Raw?, _ parser: UnsafePointer<ebml_parser_context>?, _ upper: UnsafeMutablePointer<Int32>?, _ dummy: bool_t) -> Raw? {
    guard let stream, let parser, let source = try? Input(stream),
          var pos = UInt64(exactly: ms_stream_seek(stream, 0, SEEK_CUR)) else { return nil }
    let reader = EBMLReader(source)
    while pos < source.length {
        var frame: UnsafePointer<ebml_parser_context>? = parser
        var depth: Int32 = 0
        while let current = frame {
            let end = UInt64(exactly: current.pointee.EndPosition).map { min($0, source.length) } ?? source.length
            if pos < end, let h = try? reader.header(at: pos, before: end) {
                if let ctx = childContext(current.pointee.Context, h.id) {
                    upper?.pointee = depth
                    return parsed(h, ctx, stream, end, current.pointee.Profile)
                }
                if dummy != 0 && current.pointee.UpContext == nil {
                    upper?.pointee = 0
                    let root = current.pointee.Context
                    return parsed(h, root?.pointee.Id == h.id ? root : nil, stream, end, current.pointee.Profile)
                }
            }
            frame = current.pointee.UpContext
            depth += 1
        }
        if parser.pointee.UpContext == nil && parser.pointee.EndPosition >= 0 && pos >= UInt64(parser.pointee.EndPosition) { break }
        pos += 1
    }
    return nil
}
@_cdecl("EBML_ElementSkipData")
public func skipElement(_ p: Raw?, _ stream: Raw?, _ parser: UnsafePointer<ebml_parser_context>?, _ next: Raw?, _ dummy: bool_t) -> Raw? {
    guard let stream, let p else { return nil }
    if finiteSize(p) != 0 { _ = ms_stream_seek(stream, endPosition(p), SEEK_SET); return nil }
    if let next { _ = ms_stream_seek(stream, dataPosition(next), SEEK_SET); return next }
    var upper: Int32 = 0
    return findElement(stream, parser, &upper, dummy)
}

private func load(_ p: Raw, from source: Input, scope: Int32, dummy: bool_t, crcDepth: Int, nesting: Int, index: IndexedElement? = nil) throws {
    guard nesting < 64, let e = element(p), let start = UInt64(exactly: dataPosition(p)),
          let end = UInt64(exactly: e.pointee.EndPosition), start <= end, end <= source.length else { throw CoreError.invalidRange }
    guard scope != SCOPE_NO_DATA else { return }
    let reader = EBMLReader(source, schema: Matroska.schema)
    switch nativeKind(p) {
    case .master:
        eraseMaster(p)
        var pos = start
        var checksum: ElementHeader?
        var indexedChildren = index?.children.makeIterator()
        while pos < end {
            let indexed = indexedChildren?.next()
            if index != nil && indexed == nil { pos = end; break }
            let h = try indexed?.header ?? reader.header(at: pos, before: end)
            pos = h.position
            let ctx = childContext(context(p), h.id)
            if ctx == nil && finiteSize(p) == 0 { break }
            let next = h.size.map { h.dataPosition + $0 } ?? end
            if pos == start && crcDepth > 0 && h.id == 0xBF && h.size == 4 { checksum = h; pos = next; continue }
            if ctx == nil && dummy == 0 { pos = next; continue }
            guard let item = parsed(h, ctx, source.pointer, end, -1) else { throw CoreError.invalidData }
            do { try load(item, from: source, scope: scope, dummy: dummy, crcDepth: max(0, crcDepth-1), nesting: nesting + 1, index: indexed) }
            catch {
                releaseNode(item)
                if index != nil { pos = indexed?.end ?? next; continue }
                throw error
            }
            guard appendChild(p, item) == 0 else { releaseNode(item); throw CoreError.invalidData }
            pos = h.size == nil ? UInt64(endPosition(item)) : next
        }
        e.pointee.EndPosition = filepos_t(pos)
        if let checksum {
            let header = try reader.header(at: UInt64(e.pointee.ElementPosition), before: source.length)
            let match = try reader.checksum(of: header, endingAt: pos, excluding: checksum)
            p.assumingMemoryBound(to: ebml_master.self).pointee.CheckSumStatus = match ? 2 : 1
        }
    case .binary where blockPointer(p) != nil:
        var pos = start
        var cache = Data(), index = 0
        let header = try BlockLayout(payloadSize: Int(end - start), allowTruncatedFixedLace: true) {
            if index == cache.count {
                cache = try source.exactly(at: pos, count: Int(min(1024, end - pos)))
                index = 0
            }
            defer { index += 1; pos += 1 }
            return cache[index]
        }
        try installBlockHeader(p, header, filepos_t(start))
        if scope == SCOPE_ALL_DATA {
            guard readFrames(p, source.pointer, -1) == 0 else { throw CoreError.invalidData }
        } else {
            _ = releaseFrames(p, 1)
            _ = ms_stream_seek(source.pointer, e.pointee.EndPosition, SEEK_SET)
            return
        }
    case .binary where classID(p) == 0xEC: break
    case .binary where scope == SCOPE_PARTIAL_DATA && classID(p) == 0x465C: break
    default:
        guard let count = Int(exactly: end - start) else { throw CoreError.limitExceeded }
        let bytes = try source.exactly(at: start, count: count)
        switch try ElementValue(bytes: bytes, kind: nativeKind(p)) {
        case .unsigned(let n): setInteger(p, Int64(bitPattern: n))
        case .signed(let n), .date(let n): setInteger(p, n)
        case .float32(let n): e.pointee.DefaultSize = 4; setFloat(p, Double(n))
        case .float64(let n): e.pointee.DefaultSize = 8; setFloat(p, n)
        case .string(let s): guard s.withCString({ setString(p, $0) }) == 0 else { throw CoreError.limitExceeded }
        case .binary(let b):
            guard b.withUnsafeBytes({ setBinary(p, $0.baseAddress, $0.count) }) == 0 else { throw CoreError.limitExceeded }
        }
    }
    e.pointee.bValueIsSet = 1
    e.pointee.bNeedDataSizeUpdate = 0
    _ = ms_stream_seek(source.pointer, e.pointee.EndPosition, SEEK_SET)
}
func readNative(_ p: Raw?, _ stream: UnsafeMutablePointer<stream>?, _ parser: UnsafePointer<ebml_parser_context>?,
                _ dummy: bool_t, _ scope: Int32, _ crcDepth: Int) -> err_t {
    guard let p, let stream else { return -4 }
    do {
        let source = try Input(Raw(stream))
        do { try load(p, from: source, scope: scope, dummy: dummy, crcDepth: crcDepth, nesting: 0) }
        catch {
            guard classID(p) == 0x1F43B675, let start = UInt64(exactly: position(p)) else { throw error }
            let recovered = try MatroskaDocument(source, recovering: true)
            let clusters = recovered.roots.lazy.flatMap { $0.id == 0x18538067 ? $0.children : [$0] }
            guard let cluster = clusters.first(where: { $0.id == 0x1F43B675 && $0.header.position == start }) else { throw error }
            try load(p, from: source, scope: scope, dummy: dummy, crcDepth: crcDepth, nesting: 0, index: cluster)
        }
        return 0
    } catch { return -21 }
}

private func headBytes(_ p: Raw) throws -> Data {
    let n = dataSize(p, 0)
    let width = sizeWidth(n, sizeLength(p), finiteSize(p))
    return try EBMLWriter.header(id: classID(p), size: finiteSize(p) == 0 ? nil : UInt64(exactly: n), sizeWidth: Int(width))
}
private func advanced(_ position: filepos_t, by length: filepos_t) throws -> filepos_t {
    let (end, overflow) = position.addingReportingOverflow(length)
    guard length >= 0, !overflow else { throw CoreError.invalidRange }
    return end
}
private func emitPayload(_ p: Raw, defaults: bool_t, at position: filepos_t?, _ send: (Data) throws -> Void) throws {
    if nativeKind(p) == .master {
        let children = nativeChildren(p).filter { defaults != 0 || nativeDefault($0) == 0 }
        func content(at position: filepos_t?, _ emit: (Data) throws -> Void) throws {
            var cursor = position
            for child in children {
                let head = try headBytes(child)
                try emit(head)
                var dataStart: filepos_t?
                if let start = cursor, let e = element(child) {
                    dataStart = try advanced(start, by: filepos_t(head.count))
                    cursor = try advanced(dataStart!, by: e.pointee.DataSize)
                    e.pointee.ElementPosition = start
                    e.pointee.SizePosition = try advanced(start, by: identifierLength(child))
                    e.pointee.EndPosition = finiteSize(child) == 0 ? -1 : cursor!
                }
                try emitPayload(child, defaults: defaults, at: dataStart, emit)
            }
        }
        var start = position
        if p.assumingMemoryBound(to: ebml_master.self).pointee.CheckSumStatus != 0 {
            var crc = CRC32()
            try content(at: nil) { crc.update($0) }
            let checksum = try EBMLWriter.element(0xBF, crc.littleEndianBytes)
            try send(checksum)
            if let position { start = try advanced(position, by: filepos_t(checksum.count)) }
        }
        try content(at: start, send)
    } else if let value = nativeValue(p) {
        let bytes = value.bytes
        let kind = nativeKind(p)
        let extra = max(0, Int(dataSize(p, defaults)) - bytes.count)
        let trailing = kind == .string || kind == .utf8
        let fill = Data(repeating: kind == .integer && integer(p) < 0 ? 255 : 0, count: extra)
        if !trailing && extra > 0 { try send(fill) }
        try send(bytes)
        if trailing && extra > 0 { try send(fill) }
    } else {
        var offset = 0
        let n = Int(dataSize(p, defaults)), ptr = classID(p) == 0xEC ? nil : getBinary(p)
        guard ptr != nil || n == 0 || classID(p) == 0xEC else { throw CoreError.invalidData }
        while offset < n {
            let count = min(65536, n - offset)
            try send(ptr.map { Data(bytesNoCopy: Raw(mutating: $0 + offset), count: count, deallocator: .none) } ?? Data(count: count))
            offset += count
        }
    }
}
private func write(_ data: Data, to stream: Raw) throws {
    var used = 0
    let code = data.withUnsafeBytes { ms_stream_write(stream, $0.baseAddress, $0.count, &used) }
    guard code == 0 && used == data.count else { throw CoreError.endOfStream }
}
@_cdecl("EBML_ElementRenderHead")
public func renderHead(_ p: Raw?, _ stream: Raw?, _ keep: bool_t, _ rendered: UnsafeMutablePointer<filepos_t>?) -> err_t {
    rendered?.pointee = 0
    guard let p, let stream, let e = element(p) else { return -4 }
    do {
        let pos = ms_stream_seek(stream, 0, SEEK_CUR)
        let bytes = try headBytes(p)
        try write(bytes, to: stream)
        if keep == 0 {
            e.pointee.ElementPosition = pos
            e.pointee.SizePosition = try advanced(pos, by: identifierLength(p))
            e.pointee.EndPosition = finiteSize(p) == 0 ? -1 : try advanced(advanced(pos, by: filepos_t(bytes.count)), by: e.pointee.DataSize)
        }
        rendered?.pointee = filepos_t(bytes.count)
        return 0
    } catch { return -22 }
}
func renderData(_ p: Raw?, _ stream: Raw?, _ force: bool_t, _ defaults: bool_t, _ profile: Int32, _ rendered: UnsafeMutablePointer<filepos_t>?) -> err_t {
    rendered?.pointee = 0
    guard let p, let stream else { return -4 }
    do {
        let start = ms_stream_seek(stream, 0, SEEK_CUR)
        try emitPayload(p, defaults: defaults, at: start >= 0 ? start : nil) {
            try write($0, to: stream)
            rendered?.pointee += filepos_t($0.count)
        }
        return 0
    } catch { return -22 }
}
@_cdecl("EBML_ElementRender")
public func renderNative(_ p: Raw?, _ stream: Raw?, _ defaults: bool_t, _ keep: bool_t, _ force: bool_t, _ profile: Int32, _ rendered: UnsafeMutablePointer<filepos_t>?) -> err_t {
    rendered?.pointee = 0
    guard let p, let stream, defaults != 0 || nativeDefault(p) == 0,
          force != 0 || nativeKind(p) != .master || checkMandatory(p, defaults, profile) != 0,
          nativeSize(p, defaults, force, profile) >= 0 else { return -1 }
    var head: filepos_t = 0, body: filepos_t = 0
    let code = renderHead(p, stream, keep, &head)
    guard code == 0 else { return code }
    let result = renderData(p, stream, force, defaults, profile, &body)
    rendered?.pointee = head + body
    return result
}

@_cdecl("ms_install_element")
public func installElement(_ vmt: UnsafeMutablePointer<ebml_element_vmt>) {
    vmt.pointee.ValidateSize = { p in
        let n = dataSize(p, 0)
        switch nativeKind(p) {
        case .master: return 1
        case .date: return n == 0 || n == 8 ? 1 : 0
        case .integer, .uinteger: return (0...8).contains(n) ? 1 : 0
        case .float: return n == 4 || n == 8 ? 1 : 0
        default: return finiteSize(p)
        }
    }
    vmt.pointee.ReadData = { p, s, parser, dummy, scope, depth in readNative(p, s, parser, dummy, scope, depth) }
    vmt.pointee.RenderData = { p, s, force, defaults, profile, n in renderData(p, s.map(Raw.init), force, defaults, profile, n) }
    vmt.pointee.IsDefaultValue = { nativeDefault($0) }
    vmt.pointee.DefaultIsSet = { context($0)?.pointee.HasDefault ?? 0 }
    vmt.pointee.UpdateDataSize = { nativeSize($0, $1, $2, $3) }
    vmt.pointee.NeedsDataSizeUpdate = { p, _ in
        guard let p else { return 0 }
        return nativeChildren(p).contains { element($0)?.pointee.bNeedDataSizeUpdate != 0 }
            || element(Raw(mutating: p))?.pointee.bNeedDataSizeUpdate != 0 ? 1 : 0
    }
    vmt.pointee.Copy = { nativeCopy($0)?.assumingMemoryBound(to: ebml_element.self) }
    vmt.pointee.Cmp = { a, b in
        guard let a, let b else { return 0 }
        switch nativeKind(a) {
        case .integer, .uinteger, .date: return integer(a) == integer(b) ? 0 : (integer(a) < integer(b) ? -1 : 1)
        case .float: return floatValue(a) == floatValue(b) ? 0 : (floatValue(a) < floatValue(b) ? -1 : 1)
        default: return classID(a) == classID(b) ? 0 : (classID(a) < classID(b) ? -1 : 1)
        }
    }
    vmt.pointee.PostCreate = { _, _, _ in }
}
