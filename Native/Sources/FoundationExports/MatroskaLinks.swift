import Foundation
import FoundationABI
import Matroska2

@_cdecl("MATROSKA_BlockReadTrack")
public func readTrack(_ p: Raw?) -> Raw? { storage(p)?.readTrack?.pointer }
@_cdecl("MATROSKA_BlockWriteTrack")
public func writeTrack(_ p: Raw?) -> Raw? { storage(p)?.writeTrack?.pointer }
@_cdecl("MATROSKA_BlockReadSegmentInfo")
public func readInfo(_ p: Raw?) -> Raw? { storage(p)?.readInfo?.pointer }
@_cdecl("MATROSKA_BlockWriteSegmentInfo")
public func writeInfo(_ p: Raw?) -> Raw? { storage(p)?.writeInfo?.pointer }
@_cdecl("MATROSKA_LinkBlockWriteTrack")
public func linkWriteTrack(_ p: Raw?, _ track: Raw?, _ profile: Int32) -> err_t {
    guard let b = blockPointer(p), let n = member(track, 0xD7), let num = UInt16(exactly: n) else { return -3 }
    b.pointee.TrackNumber = num
    b.pointee.WriteTrack = track?.assumingMemoryBound(to: ebml_master.self)
    storage(p)?.writeTrack = storage(track)
    return 0
}
@_cdecl("MATROSKA_LinkBlockReadTrack")
public func linkReadTrack(_ p: Raw?, _ track: Raw?, _ write: bool_t, _ profile: Int32) -> err_t {
    guard let b = blockPointer(p), let n = member(track, 0xD7), let num = UInt16(exactly: n) else { return -3 }
    b.pointee.TrackNumber = num
    if readTrack(p) != track, let p, storage(p)?.encodedFrames != nil {
        do { try decodeOriginalFrames(p, track: trackModel(track)) } catch { return -3 }
    }
    b.pointee.ReadTrack = track?.assumingMemoryBound(to: ebml_master.self)
    storage(p)?.readTrack = storage(track)
    return write == 0 ? 0 : linkWriteTrack(p, track, profile)
}
private func matchingTrack(_ p: Raw?, _ tracks: Raw?) -> Raw? {
    nativeChildren(tracks).first { classID($0) == 0xAE && member($0, 0xD7) == Int64(blockTrackNumber(p)) }
}
@_cdecl("MATROSKA_LinkBlockWithReadTracks")
public func linkReadTracks(_ p: Raw?, _ tracks: Raw?, _ write: bool_t, _ profile: Int32) -> err_t {
    linkReadTrack(p, matchingTrack(p, tracks), write, profile)
}
@_cdecl("MATROSKA_LinkBlockWithWriteTracks")
public func linkWriteTracks(_ p: Raw?, _ tracks: Raw?, _ profile: Int32) -> err_t {
    linkWriteTrack(p, matchingTrack(p, tracks), profile)
}
@_cdecl("MATROSKA_LinkBlockWriteSegmentInfo")
public func linkWriteInfo(_ p: Raw?, _ info: Raw?) -> err_t {
    guard let b = blockPointer(p) else { return -4 }
    b.pointee.WriteSegInfo = info?.assumingMemoryBound(to: ebml_master.self)
    storage(p)?.writeInfo = storage(info)
    return 0
}
@_cdecl("MATROSKA_LinkBlockReadSegmentInfo")
public func linkReadInfo(_ p: Raw?, _ info: Raw?, _ write: bool_t) -> err_t {
    guard let b = blockPointer(p) else { return -4 }
    b.pointee.ReadSegInfo = info?.assumingMemoryBound(to: ebml_master.self)
    storage(p)?.readInfo = storage(info)
    return write == 0 ? 0 : linkWriteInfo(p, info)
}
@_cdecl("MATROSKA_LinkClusterWriteSegmentInfo")
public func linkClusterWrite(_ p: Raw?, _ info: Raw?) -> err_t {
    guard let s = storage(p) else { return -4 }
    s.writeInfo = storage(info)
    return 0
}
@_cdecl("MATROSKA_LinkClusterReadSegmentInfo")
public func linkClusterRead(_ p: Raw?, _ info: Raw?, _ write: bool_t) -> err_t {
    guard let s = storage(p) else { return -4 }
    s.readInfo = storage(info)
    return write == 0 ? 0 : linkClusterWrite(p, info)
}
@_cdecl("MATROSKA_ClusterTimestampScale")
public func clusterScale(_ p: Raw?, _ read: bool_t) -> Int64 { segmentScale(read == 0 ? writeInfo(p) : readInfo(p)) }

private func product(_ n: Int64?, _ scale: Int64) -> Int64 {
    guard let n else { return invalidTime }
    let (value, overflow) = n.multipliedReportingOverflow(by: scale)
    return overflow ? invalidTime : value
}
@_cdecl("MATROSKA_ClusterTimestamp")
public func clusterTime(_ p: Raw?) -> Int64 { product(member(p, 0xE7), clusterScale(p, 1)) }
@_cdecl("MATROSKA_BlockSetTimestamp")
public func setBlockTime(_ p: Raw?, _ time: Int64, _ cluster: Int64) -> err_t {
    guard let b = blockPointer(p), time != invalidTime, cluster != invalidTime else { return -3 }
    let (diff, overflow) = time.subtractingReportingOverflow(cluster)
    let scale = Double(segmentScale(writeInfo(p))) * trackScale(writeTrack(p))
    guard !overflow, scale > 0, let divisor = Int64(exactly: scale.rounded(.towardZero)), divisor > 0,
          let ticks = Int16(exactly: diff / divisor) else { return -3 }
    b.pointee.LocalTimestamp = ticks
    b.pointee.LocalTimestampUsed = 1
    return 0
}
@_cdecl("MATROSKA_BlockTimestamp")
public func blockTime(_ p: Raw?) -> Int64 {
    guard let b = blockPointer(p) else { return invalidTime }
    if b.pointee.GlobalTimestamp != invalidTime { return b.pointee.GlobalTimestamp }
    guard let track = readTrack(p), let c = ancestor(p, 0x1F43B675) else { return invalidTime }
    let delta = Double(b.pointee.LocalTimestamp) * Double(segmentScale(readInfo(p))) * trackScale(track)
    guard let ticks = Int64(exactly: delta.rounded(.towardZero)) else { return invalidTime }
    let time = timeSum(clusterTime(c), ticks)
    b.pointee.GlobalTimestamp = time
    return time
}
private func clusterBlocks(_ p: Raw?) -> [(container: Raw, block: Raw)] {
    nativeChildren(p).compactMap { item in
        if classID(item) == 0xA3 { return (item, item) }
        if classID(item) == 0xA0, let block = child(item, 0xA1) { return (item, block) }
        return nil
    }
}
@_cdecl("MATROSKA_ClusterSetTimestamp")
public func setClusterTime(_ p: Raw?, _ time: Int64) {
    let scale = clusterScale(p, 0)
    guard scale > 0, time != invalidTime, let stamp = firstChild(p, MATROSKA_getContextTimestamp(), 1, 0, 0) else { return }
    let blocks = clusterBlocks(p).map { ($0.block, blockTime($0.block)) }
    setInteger(stamp, time / scale)
    for (block, absolute) in blocks where absolute != invalidTime { _ = setBlockTime(block, absolute, time) }
}
@_cdecl("MATROSKA_GetBlockForTimestamp")
public func blockForTime(_ p: Raw?, _ time: Int64, _ track: Int16) -> Raw? {
    clusterBlocks(p).first { blockTrackNumber($0.block) == UInt16(bitPattern: track) && blockTime($0.block) == time }?.block
}
@_cdecl("MATROSKA_LinkClusterBlocks")
public func linkBlocks(_ p: Raw?, _ info: Raw?, _ tracks: Raw?, _ keep: bool_t, _ profile: Int32) {
    _ = linkClusterRead(p,info,1)
    for item in clusterBlocks(p) {
        if linkReadTracks(item.block, tracks, 1, profile) == 0 { _ = linkReadInfo(item.block, info, 1) }
        else if keep == 0 { releaseNode(item.container) }
    }
}
@_cdecl("MATROSKA_ClusterSort")
public func sortCluster(_ p: Raw?) {
    let sorted = clusterBlocks(p).sorted {
        let a = blockTime($0.block), b = blockTime($1.block)
        return a == b ? blockTrackNumber($0.block) > blockTrackNumber($1.block) : a < b
    }
    for item in sorted { _ = setParent(item.container,p,nil) }
}

@_cdecl("MATROSKA_LinkMetaSeekElement")
public func linkSeek(_ p: Raw?, _ target: Raw?) -> err_t {
    guard let s = storage(p) else { return -4 }
    s.linkedElement = storage(target)
    return 0
}
@_cdecl("MATROSKA_MetaSeekID")
public func seekID(_ p: Raw?) -> UInt32 {
    guard let node = child(p, 0x53AB), let bytes = getBinary(node)?.assumingMemoryBound(to: UInt8.self),
          dataSize(node, 0) > 0, bytes.pointee.leadingZeroBitCount < dataSize(node, 0) else { return 0 }
    return bufferID(bytes)
}
@_cdecl("MATROSKA_MetaSeekIsClass")
public func seekIsType(_ p: Raw?, _ ctx: UnsafePointer<ebml_context>?) -> bool_t { seekID(p) == ctx?.pointee.Id ? 1 : 0 }
@_cdecl("MATROSKA_MetaSeekPosInSegment")
public func seekRelative(_ p: Raw?) -> filepos_t { filepos_t(member(p, 0x53AC) ?? -1) }
@_cdecl("MATROSKA_MetaSeekAbsolutePos")
public func seekAbsolute(_ p: Raw?) -> filepos_t {
    let relative = seekRelative(p)
    guard relative >= 0, let segment = ancestor(p, 0x18538067) else { return -1 }
    let (pos, overflow) = dataPosition(segment).addingReportingOverflow(relative)
    return overflow ? -1 : pos
}
@_cdecl("MATROSKA_MetaSeekUpdate")
public func updateSeek(_ p: Raw?) -> err_t {
    if classID(p) == 0xEC { return 0 }
    guard let target = storage(p)?.linkedElement?.pointer, let segment = ancestor(p,0x18538067),
          position(target) >= dataPosition(segment), dataPosition(segment) >= 0 else { return -3 }
    guard let id = firstChild(p, MATROSKA_getContextSeekID(), 1, 0, 0), let pos = firstChild(p, MATROSKA_getContextSeekPosition(), 1, 0, 0) else { return -2 }
    let bytes = integerBytes(UInt64(classID(target)), width: Int(identifierLength(target)))
    let err = bytes.withUnsafeBytes { setBinary(id,$0.baseAddress,$0.count) }
    if err == 0 { setInteger(pos, Int64(position(target) - dataPosition(segment))) }
    return err
}
@_cdecl("MATROSKA_LinkCueSegmentInfo")
public func linkCueInfo(_ p: Raw?, _ info: Raw?) -> err_t {
    guard let s = storage(p) else { return -4 }
    s.readInfo = storage(info)
    return 0
}
@_cdecl("MATROSKA_LinkCuePointBlock")
public func linkCueBlock(_ p: Raw?, _ block: Raw?) -> err_t { linkSeek(p,block) }
@_cdecl("MATROSKA_CueTrackNum")
public func cueTrack(_ p: Raw?) -> UInt16 { UInt16(truncatingIfNeeded: member(child(p, 0xB7), 0xF7) ?? -1) }
@_cdecl("MATROSKA_CuePosInSegment")
public func cuePos(_ p: Raw?) -> filepos_t { filepos_t(member(child(p, 0xB7), 0xF1) ?? invalidTime) }
@_cdecl("MATROSKA_CueTimestamp")
public func cueTime(_ p: Raw?) -> Int64 { product(member(p, 0xB3), segmentScale(readInfo(p))) }
@_cdecl("MATROSKA_CuePointUpdate")
public func updateCue(_ p: Raw?, _ segment: Raw?, _ profile: Int32) -> err_t {
    guard let block = storage(p)?.linkedElement?.pointer, let cluster = ancestor(block,0x1F43B675),
          let info = readInfo(p), segmentScale(info) > 0, position(cluster) >= dataPosition(segment),
          dataPosition(segment) >= 0, blockTime(block) != invalidTime else { return -3 }
    eraseMaster(p)
    guard let time = firstChild(p,MATROSKA_getContextCueTime(),1,0,profile),
          let pos = firstChild(p,MATROSKA_getContextCueTrackPositions(),1,0,profile),
          let track = firstChild(pos,MATROSKA_getContextCueTrack(),1,0,profile),
          let relative = firstChild(pos,MATROSKA_getContextCueClusterPosition(),1,0,profile) else { return -2 }
    setInteger(time, blockTime(block) / segmentScale(info))
    setInteger(track,Int64(blockTrackNumber(block)))
    setInteger(relative,Int64(position(cluster) - dataPosition(segment)))
    return 0
}
@_cdecl("MATROSKA_CuesSort")
public func sortCues(_ p: Raw?) {
    let sorted = nativeChildren(p).sorted { (cueTime($0), cueTrack($0)) < (cueTime($1), cueTrack($1)) }
    for cue in sorted { _ = setParent(cue,p,nil) }
}
@_cdecl("MATROSKA_CuesGetTimestampStart")
public func cueForTime(_ p: Raw?, _ time: Int64) -> Raw? {
    guard time != invalidTime else { return nil }
    let cues = nativeChildren(p)
    return cues.prefix { cueTime($0) <= time }.last ?? cues.first
}
