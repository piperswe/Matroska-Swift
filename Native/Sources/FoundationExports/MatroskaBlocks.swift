import Foundation
import FoundationABI
import Matroska2

typealias BlockPointer = UnsafeMutablePointer<matroska_block>
let invalidTime = Int64.max

func blockPointer(_ p: Raw?) -> BlockPointer? {
    guard let p, ms_class(p) == MATROSKA_getContextBlock().pointee.Class else { return nil }
    return p.assumingMemoryBound(to: matroska_block.self)
}
func child(_ p: Raw?, _ id: UInt32) -> Raw? { nativeChildren(p).first { classID($0) == id } }
func ancestor(_ p: Raw?, _ id: UInt32) -> Raw? {
    var n = element(p)?.pointee.Base.Parent
    while let item = n {
        if classID(item) == id { return Raw(item) }
        n = item.pointee.Parent
    }
    return nil
}
func member(_ p: Raw?, _ id: UInt32) -> Int64? { child(p, id).map { integer($0) } }
func binaryBytes(_ p: Raw?) -> Data {
    guard let p, let data = getBinary(p) else { return Data() }
    return Data(bytes: data, count: p.assumingMemoryBound(to: ebml_binary.self).pointee.Data._Used)
}
func trackModel(_ p: Raw?) -> Track? {
    guard let p, let number = member(p, 0xD7), let codec = child(p, 0x86),
          let name = codec.assumingMemoryBound(to: ebml_string.self).pointee.Buffer else { return nil }
    let encodings = nativeChildren(child(p, 0x6D80)).filter { classID($0) == 0x6240 }.map { node in
        let comp = child(node, 0x5034)
        return Track.Encoding(order: UInt64(bitPattern: member(node, 0x5031) ?? 0),
              scope: UInt64(bitPattern: member(node, 0x5032) ?? 1),
              compression: member(node, 0x5033) ?? 0 == 0 ? ContentCompression(rawValue: UInt64(bitPattern: member(comp, 0x4254) ?? 0)) : nil,
              settings: binaryBytes(child(comp, 0x4255)))
    }.sorted { $0.order < $1.order }
    return Track(number: UInt64(bitPattern: number), uid: UInt64(bitPattern: member(p, 0x73C5) ?? 0),
                 type: UInt64(bitPattern: member(p, 0x83) ?? 0), codec: String(cString: name),
                 codecPrivate: binaryBytes(child(p, 0x63A2)), encodings: encodings,
                 sampleRate: child(child(p, 0xE1), 0xB5).map { floatValue($0) },
                 defaultDuration: member(p, 0x23E383).flatMap(UInt64.init(exactly:)))
}
func values<T>(_ a: array, as: T.Type) -> UnsafeBufferPointer<T> {
    UnsafeBufferPointer(start: a._Begin.map { ConstRaw($0).assumingMemoryBound(to: T.self) }, count: a._Used / MemoryLayout<T>.stride)
}
private func replace<T>(_ a: inout array, with items: [T]) throws {
    let size = items.count * MemoryLayout<T>.stride
    guard arrayResize(&a, size, 0) != 0 else { throw CoreError.limitExceeded }
    if size > 0 { items.withUnsafeBytes { _ = memcpy(a._Begin!, $0.baseAddress!, size) } }
}
func installBlockHeader(_ p: Raw, _ header: BlockLayout, _ position: filepos_t) throws {
    guard let b = blockPointer(p), let num = UInt16(exactly: header.track), header.frameSizes.allSatisfy({ Int32(exactly: $0) != nil }) else { throw CoreError.invalidData }
    b.pointee.GlobalTimestamp = invalidTime
    b.pointee.TrackNumber = num
    b.pointee.LocalTimestamp = header.timestamp
    b.pointee.LocalTimestampUsed = 1
    b.pointee.FirstFrameLocation = position + filepos_t(header.headerSize)
    b.pointee.IsKeyframe = header.flags & 0x80 == 0 ? 0 : 1
    b.pointee.Invisible = header.flags & 8 == 0 ? 0 : 1
    b.pointee.IsDiscardable = header.flags & 1 == 0 ? 0 : 1
    b.pointee.Lacing = CChar(header.lacing.rawValue)
    let sizes = header.frameSizes.map(Int32.init)
    try replace(&b.pointee.SizeListIn, with: sizes)
    try replace(&b.pointee.SizeList, with: sizes)
    arrayDrop(&b.pointee.Durations)
}
private func assignFrames(_ b: BlockPointer, _ frames: [Data]) throws {
    let counts = try frames.map { bytes -> Int32 in
        guard let size = Int32(exactly: bytes.count) else { throw CoreError.limitExceeded }
        return size
    }
    var data = array()
    defer { arrayClear(&data) }
    for frame in frames {
        guard frame.withUnsafeBytes({ arrayAppend(&data, $0.baseAddress, $0.count, 0) }) != 0 else { throw CoreError.limitExceeded }
    }
    try replace(&b.pointee.SizeList, with: counts)
    swap(&data, &b.pointee.Data)
    b.pointee.Base.Base.bValueIsSet = 1
}
@_cdecl("MATROSKA_BlockReadData")
public func readFrames(_ p: Raw?, _ stream: Raw?, _ profile: Int32) -> err_t {
    guard let b = blockPointer(p), let stream else { return -4 }
    let pos = b.pointee.FirstFrameLocation
    guard pos >= 0, ms_stream_seek(stream, pos, SEEK_SET) == pos else { return -21 }
    let track = trackModel(readTrack(p))
    do {
        var originals = [Data]()
        for count in values(b.pointee.SizeListIn, as: Int32.self) {
            guard count >= 0 else { return -3 }
            var bytes = Data(count: Int(count)), used = 0
            let code = bytes.withUnsafeMutableBytes { ms_stream_read(stream, $0.baseAddress, $0.count, &used) }
            guard code == 0, used == count else { return -21 }
            originals.append(bytes)
        }
        try assignFrames(b, try originals.map { try track?.decode($0) ?? $0 })
        storage(p)?.encodedFrames = originals
        return 0
    } catch { return -3 }
}
@_cdecl("MATROSKA_BlockReleaseData")
public func releaseFrames(_ p: Raw?, _ all: bool_t) -> err_t {
    guard let b = blockPointer(p) else { return -4 }
    if all == 0 && b.pointee.GlobalTimestamp == invalidTime { return 0 }
    if b.pointee.SizeListIn._Used > 0 && arrayCopy(&b.pointee.SizeList, &b.pointee.SizeListIn) == 0 { return -2 }
    storage(p)?.encodedFrames = nil
    arrayClear(&b.pointee.Data)
    arrayClear(&b.pointee.Base.Data)
    b.pointee.Base.Base.bValueIsSet = 0
    return 0
}
@_cdecl("MATROSKA_BlockGetFrameCount")
public func frameCount(_ p: Raw?) -> Int { (blockPointer(p)?.pointee.SizeList._Used ?? 0) / 4 }
@_cdecl("MATROSKA_BlockGetLength")
public func frameLength(_ p: Raw?, _ i: Int) -> Int {
    guard let b = blockPointer(p), (0..<frameCount(p)).contains(i) else { return 0 }
    return Int(values(b.pointee.SizeList, as: Int32.self)[i])
}
@_cdecl("MATROSKA_BlockSkipToFrame")
public func seekFrame(_ p: Raw?, _ input: Raw?, _ i: Int) -> err_t {
    guard let b = blockPointer(p), let input else { return -4 }
    let sizes = values(b.pointee.SizeListIn, as: Int32.self)
    guard sizes.indices.contains(i) else { return -4 }
    let pos = sizes.prefix(i).reduce(b.pointee.FirstFrameLocation) { $0 + filepos_t($1) }
    return ms_stream_seek(input, pos, SEEK_SET) == pos ? 0 : -21
}
@_cdecl("MATROSKA_BlockTrackNum")
public func blockTrackNumber(_ p: Raw?) -> UInt16 { blockPointer(p)?.pointee.TrackNumber ?? 0 }
@_cdecl("MATROSKA_BlockIsKeyframe")
public func isKeyframe(_ p: Raw?) -> bool_t { blockPointer(p)?.pointee.IsKeyframe ?? 0 }
@_cdecl("MATROSKA_BlockKeyframe")
public func keyframe(_ p: Raw?) -> bool_t {
    if isKeyframe(p) != 0 { return 1 }
    guard classID(p) == 0xA1, let group = ancestor(p, 0xA0) else { return 0 }
    return child(group, 0xFB) == nil ? 1 : 0
}
@_cdecl("MATROSKA_BlockDiscardable")
public func discardable(_ p: Raw?) -> bool_t { classID(p) == 0xA3 ? blockPointer(p)?.pointee.IsDiscardable ?? 0 : 0 }
@_cdecl("MATROSKA_BlockSetDiscardable")
public func setDiscardable(_ p: Raw?, _ flag: bool_t) {
    if classID(p) == 0xA3 { blockPointer(p)?.pointee.IsDiscardable = flag; markChanged(p) }
}
@_cdecl("MATROSKA_BlockSetKeyframe")
public func setKeyframe(_ p: Raw?, _ flag: bool_t) { blockPointer(p)?.pointee.IsKeyframe = flag; markChanged(p) }
@_cdecl("MATROSKA_BlockLaced")
public func isLaced(_ p: Raw?) -> bool_t { (blockPointer(p)?.pointee.Lacing ?? 0) == 0 ? 0 : 1 }
@_cdecl("MATROSKA_BlockGetFrameDuration")
public func frameDuration(_ p: Raw?, _ i: Int) -> Int64 {
    guard let b = blockPointer(p) else { return invalidTime }
    let items = values(b.pointee.Durations, as: Int64.self)
    return items.indices.contains(i) ? items[i] : invalidTime
}
func timeSum(_ a: Int64, _ b: Int64) -> Int64 {
    let (sum, overflow) = a.addingReportingOverflow(b)
    return overflow || a == invalidTime || b == invalidTime ? invalidTime : sum
}
private func startTime(_ p: Raw?, _ i: Int) -> Int64 {
    guard (0..<frameCount(p)).contains(i) else { return invalidTime }
    return (0..<i).reduce(blockTime(p)) { timeSum($0, frameDuration(p, $1)) }
}
@_cdecl("MATROSKA_BlockGetFrameStart")
public func frameStart(_ p: Raw?, _ i: Int) -> Int64 { frameDuration(p,i) == invalidTime ? invalidTime : startTime(p,i) }
@_cdecl("MATROSKA_BlockGetFrameEnd")
public func frameEnd(_ p: Raw?, _ i: Int) -> Int64 { timeSum(frameStart(p,i), frameDuration(p,i)) }
@_cdecl("MATROSKA_BlockGetFrame")
public func getFrame(_ p: Raw?, _ i: Int, _ output: UnsafeMutablePointer<matroska_frame>?, _ withData: bool_t) -> err_t {
    guard let b = blockPointer(p), let output, (0..<frameCount(p)).contains(i) else { return -4 }
    let sizes = values(b.pointee.SizeList, as: Int32.self)
    let offset = sizes.prefix(i).reduce(0) { $0 + Int($1) }
    guard withData == 0 || (b.pointee.Base.Base.bValueIsSet != 0 && offset + Int(sizes[i]) <= b.pointee.Data._Used) else { return -21 }
    output.pointee.Data = withData == 0 ? nil : b.pointee.Data._Begin.map { Raw($0 + offset).assumingMemoryBound(to: UInt8.self) }
    output.pointee.Timestamp = startTime(p,i)
    output.pointee.Duration = frameDuration(p,i)
    output.pointee.Size = UInt32(sizes[i])
    return 0
}
@_cdecl("MATROSKA_BlockAppendFrame")
public func appendFrame(_ p: Raw?, _ frame: UnsafePointer<matroska_frame>?, _ cluster: Int64) -> err_t {
    guard let b = blockPointer(p), let f = frame?.pointee, frameCount(p) < 256,
          let size = Int32(exactly: f.Size), size == 0 || f.Data != nil else { return -4 }
    if b.pointee.Base.Base.bValueIsSet == 0 && f.Timestamp != invalidTime {
        guard setBlockTime(p, f.Timestamp, cluster) == 0 else { return -3 }
    }
    var sizeValue = size, duration = f.Duration
    guard arrayAlloc(&b.pointee.SizeList, b.pointee.SizeList._Used + 4, 0) != 0,
          arrayAlloc(&b.pointee.Durations, b.pointee.Durations._Used + 8, 0) != 0,
          arrayAppend(&b.pointee.Data, f.Data, Int(size), 0) != 0 else { return -2 }
    _ = arrayAppend(&b.pointee.SizeList, &sizeValue, 4, 0)
    _ = arrayAppend(&b.pointee.Durations, &duration, 8, 0)
    b.pointee.Lacing = 4
    markChanged(p)
    return 0
}

func decodeOriginalFrames(_ p: Raw, track: Track?) throws {
    guard let b = blockPointer(p), let originals = storage(p)?.encodedFrames else { return }
    try assignFrames(b, try originals.map { try track?.decode($0) ?? $0 })
}
func serializedBlock(_ p: Raw) throws -> Data {
    guard let b = blockPointer(p), b.pointee.Base.Base.bValueIsSet != 0 else { throw CoreError.invalidData }
    let write = trackModel(writeTrack(p)), read = trackModel(readTrack(p))
    let frames = try (0..<frameCount(p)).map { i -> Data in
        var f = matroska_frame()
        guard getFrame(p,i,&f,1) == 0 else { throw CoreError.invalidData }
        var data = f.Data.map { Data(bytes: $0, count: Int(f.Size)) } ?? Data()
        if writeTrack(p) == readTrack(p), let originals = storage(p)?.encodedFrames, originals.indices.contains(i),
           try (read?.decode(originals[i]) ?? originals[i]) == data { return originals[i] }
        for encoding in write?.encodings ?? [] where encoding.scope & 1 != 0 {
            switch encoding.compression {
            case .zlib: data = try ContentCompression.deflate(data)
            case .headerStripping:
                guard data.starts(with: encoding.settings) else { throw CoreError.invalidData }
                data = Data(data.dropFirst(encoding.settings.count))
            default: throw CoreError.unsupported
            }
        }
        return data
    }
    var flags: UInt8 = b.pointee.Invisible != 0 ? 8 : 0
    if classID(p) == 0xA3 {
        flags |= b.pointee.IsKeyframe != 0 ? 0x80 : 0
        flags |= b.pointee.IsDiscardable != 0 ? 1 : 0
    }
    var block = Block(track: UInt64(b.pointee.TrackNumber), timestamp: b.pointee.LocalTimestamp,
                      flags: flags, frames: frames)
    block.lacing = try Lacing(rawValue: UInt8(bitPattern: b.pointee.Lacing)) ?? block.preferredLacing()
    return try block.encoded()
}
func copyNativeBlock(from p: Raw, into dest: Raw) -> Bool {
    guard let a = blockPointer(p), let b = blockPointer(dest) else { return false }
    b.pointee.GlobalTimestamp = a.pointee.GlobalTimestamp
    b.pointee.FirstFrameLocation = a.pointee.FirstFrameLocation
    b.pointee.TrackNumber = a.pointee.TrackNumber
    b.pointee.LocalTimestamp = a.pointee.LocalTimestamp
    b.pointee.LocalTimestampUsed = a.pointee.LocalTimestampUsed
    b.pointee.Lacing = a.pointee.Lacing
    b.pointee.IsKeyframe = a.pointee.IsKeyframe
    b.pointee.IsDiscardable = a.pointee.IsDiscardable
    b.pointee.Invisible = a.pointee.Invisible
    if let track = readTrack(p) { _ = linkReadTrack(dest,track,0,-1) }
    if let track = writeTrack(p) { _ = linkWriteTrack(dest,track,-1) }
    _ = linkReadInfo(dest,readInfo(p),0)
    _ = linkWriteInfo(dest,writeInfo(p))
    storage(dest)?.encodedFrames = storage(p)?.encodedFrames
    return arrayCopy(&b.pointee.Durations,&a.pointee.Durations) != 0
        && arrayCopy(&b.pointee.Data,&a.pointee.Data) != 0
        && arrayCopy(&b.pointee.SizeList,&a.pointee.SizeList) != 0
        && arrayCopy(&b.pointee.SizeListIn,&a.pointee.SizeListIn) != 0
}
@_cdecl("MATROSKA_BlockProcessFrameDurations")
public func processDurations(_ p: Raw?, _ input: Raw?, _ profile: Int32) -> err_t {
    guard let b = blockPointer(p), let track = trackModel(readTrack(p)), track.type == 2 else { return -3 }
    let loaded = b.pointee.Base.Base.bValueIsSet == 0
    if loaded, readFrames(p,input,profile) != 0 { return -21 }
    defer { if loaded { _ = releaseFrames(p,1) } }
    do {
        let timing = try AudioFrameTiming(track: track)
        var result: [Int64] = []
        for i in 0..<frameCount(p) {
            if let originals = storage(p)?.encodedFrames, originals.indices.contains(i) {
                result.append(try timing.nanoseconds(for: originals[i]) ?? invalidTime)
            } else {
                var f = matroska_frame()
                guard getFrame(p,i,&f,1) == 0 else { return -3 }
                let bytes = f.Data.map { Data(bytes: $0, count: Int(f.Size)) } ?? Data()
                result.append(try timing.nanoseconds(forDecodedFrame: bytes) ?? invalidTime)
            }
        }
        try replace(&b.pointee.Durations, with: result)
        return 0
    } catch { return -3 }
}
