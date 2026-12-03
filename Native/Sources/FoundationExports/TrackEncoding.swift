import Foundation
import FoundationABI
import Matroska2

@_cdecl("CompressFrameZLib")
public func compressFrame(_ input: UnsafePointer<UInt8>?, _ n: Int, _ destination: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>?>?, _ length: UnsafeMutablePointer<Int>?) -> err_t {
    guard n >= 0, n == 0 || input != nil else { return -4 }
    let data = input.map { Data(bytes: $0, count: n) } ?? Data()
    guard let compressed = try? ContentCompression.deflate(data) else { return -3 }
    if let out = destination?.pointee, let limit = length?.pointee, limit > 0 {
        compressed.copyBytes(to: out, count: min(limit, compressed.count))
    }
    length?.pointee = compressed.count
    return 0
}
@_cdecl("MATROSKA_TrackGetBlockCompression")
public func blockCompression(_ p: Raw?, _ profile: Int32) -> Int32 {
    guard let encoding = child(child(p,0x6D80),0x6240), (member(encoding,0x5032) ?? 1) & 1 != 0,
          let compression = child(encoding,0x5034) else { return -1 }
    return Int32(truncatingIfNeeded: member(compression,0x4254) ?? 0)
}
@_cdecl("MATROSKA_TrackSetCompressionNone")
public func removeCompression(_ p: Raw?) -> bool_t {
    guard let encodings = child(p,0x6D80) else { return 0 }
    releaseNode(encodings)
    return 1
}
private func installCompression(_ p: Raw?, _ profile: Int32, _ algo: Int32, _ scope: Int32?, _ settings: Data?) {
    guard let p, let encodings = createElement(p,MATROSKA_getContextContentEncodings(),0,profile) else { return }
    defer { if element(encodings)?.pointee.Base.Parent == nil { releaseNode(encodings) } }
    guard let encoding = addChild(encodings,MATROSKA_getContextContentEncoding(),0,profile),
          let compression = addChild(encoding,MATROSKA_getContextContentCompression(),0,profile),
          let algorithm = addChild(compression,MATROSKA_getContextContentCompAlgo(),0,profile) else { return }
    setInteger(algorithm,Int64(algo))
    if let scope {
        guard let s = addChild(encoding,MATROSKA_getContextContentEncodingScope(),0,profile) else { return }
        setInteger(s,Int64(scope))
        _ = setParent(s,encoding,compression)
    }
    if let settings {
        guard let s = addChild(compression,MATROSKA_getContextContentCompSettings(),0,profile),
              settings.withUnsafeBytes({ setBinary(s,$0.baseAddress,$0.count) }) == 0 else { return }
    }
    _ = removeCompression(p)
    _ = appendChild(p,encodings)
}
@_cdecl("MATROSKA_TrackSetCompressionAlgo")
public func setCompression(_ p: Raw?, _ scope: Int32, _ profile: Int32, _ algo: Int32) -> bool_t {
    let had: bool_t = child(p,0x6D80) != nil ? 1 : 0
    if scope == 0 { return removeCompression(p) }
    installCompression(p,profile,algo,scope,nil)
    return had
}
@_cdecl("MATROSKA_TrackSetCompressionHeader")
public func setCompressionHeader(_ p: Raw?, _ data: UnsafePointer<UInt8>?, _ n: Int, _ profile: Int32) -> bool_t {
    guard let data, n > 0 else { return removeCompression(p) }
    let had: bool_t = child(p,0x6D80) != nil ? 1 : 0
    installCompression(p,profile,3,nil,Data(bytes: data,count: n))
    return had
}
@_cdecl("MATROSKA_AttachmentSort")
public func sortAttachments(_ p: Raw?) {
    func order(_ item: Raw) -> (Int, String) {
        guard let node = child(item,0x466E), let name = node.assumingMemoryBound(to: ebml_string.self).pointee.Buffer else { return (5,"") }
        let file = String(cString: name)
        let parts = file.lowercased().split(separator: ".", omittingEmptySubsequences: false)
        if parts.count == 2, parts[1] == "jpg" || parts[1] == "png",
           let rank = ["cover","small_cover","cover_land","small_cover_land"].firstIndex(of: String(parts[0])) {
            return (rank,"")
        }
        return (4,file)
    }
    for item in nativeChildren(p).sorted(by: { order($0) < order($1) }) { _ = setParent(item,p,nil) }
}
