import Foundation
import FoundationABI
import CoreC

private func path(_ input: UnsafePointer<CChar>?) -> CorePath { CorePath(input.map(String.init(cString:)) ?? "") }
private func writePath(_ text: String, _ out: UnsafeMutablePointer<CChar>?, _ n: Int) {
    if let out, n > 0 { text.withCString { _ = copyString(out,n,$0) } }
}
@_cdecl("CoreC_FileInit")
public func fileInit(_ module: Raw?) {
    guard let registry = registry(module) else { return }
    let streams = [(MS_STDIN,FileHandle.standardInput),(MS_STDOUT,FileHandle.standardOutput),(MS_STDERR,FileHandle.standardError)]
    for (id,handle) in streams {
        let kind = UInt32(id)
        if registry.singletons[kind] == nil, let p = nodeCreate(module,kind) {
            storage(p)?.streamState?.handle = handle
            registry.singletons[kind] = p
            registry.find(kind)?.ptr.pointee.Flags |= UInt8(CFLAG_SINGLETON)
        }
    }
}
@_cdecl("PathIsFolder")
public func pathIsFolder(_ input: UnsafePointer<CChar>?) -> bool_t {
    guard let input else { return 0 }
    var directory: ObjCBool = false
    return FileManager.default.fileExists(atPath: String(cString:input), isDirectory: &directory) && directory.boolValue ? 1 : 0
}
@_cdecl("FileErase")
public func eraseFile(_ input: UnsafePointer<CChar>?, _ force: bool_t, _ safe: bool_t) -> bool_t {
    guard let input else { return 0 }
    if force != 0 {
        var info = stat()
        if stat(input, &info) == 0 && info.st_mode & mode_t(S_IWUSR) == 0 { _ = chmod(input,info.st_mode | mode_t(S_IWUSR)) }
    }
    return unlink(input) == 0 ? 1 : 0
}
@_cdecl("GetProtocol")
public func getProtocol(_ input: UnsafePointer<CChar>?, _ out: UnsafeMutablePointer<CChar>?, _ n: Int32, _ host: UnsafeMutablePointer<bool_t>?) -> UnsafePointer<CChar>? {
    let value = path(input)
    host?.pointee = value.hasHost ? 1 : 0
    writePath(value.scheme,out,Int(n))
    return input?.advanced(by: value.prefix.utf8.count)
}
@_cdecl("AddPathDelimiter")
public func addDelimiter(_ out: UnsafeMutablePointer<CChar>?, _ n: Int) {
    guard let out, n > 0 else { return }
    let used = strnlen(out,n)
    if used + 1 < n && (used == 0 || out[used-1] != 47) { out[used] = 47; out[used+1] = 0 }
}
@_cdecl("RemovePathDelimiter")
public func removeDelimiter(_ out: UnsafeMutablePointer<CChar>?) {
    if let out { writePath(path(out).removingDelimiter,out,strlen(out)+1) }
}
@_cdecl("SplitPath")
public func splitPath(_ input: UnsafePointer<CChar>?, _ dir: UnsafeMutablePointer<CChar>?, _ dn: Int32,
                      _ name: UnsafeMutablePointer<CChar>?, _ nn: Int32, _ ext: UnsafeMutablePointer<CChar>?, _ en: Int32) {
    let parts = path(input).parts
    writePath(parts.directory,dir,Int(dn))
    writePath(name == ext ? parts.filename : parts.stem,name,Int(nn))
    if name != ext { writePath(parts.ext,ext,Int(en)) }
}
@_cdecl("UpperPath")
public func upperPath(_ out: UnsafeMutablePointer<CChar>?, _ last: UnsafeMutablePointer<CChar>?, _ n: Int) -> bool_t {
    guard let out else { return 0 }
    let current = path(out), capacity = strlen(out)+1
    guard let pair = current.parent else { writePath(current.removingDelimiter,out,capacity); return 0 }
    writePath(pair.path,out,capacity)
    writePath(pair.last,last,n)
    return 1
}
@_cdecl("AbsPath")
public func absolutePath(_ out: UnsafeMutablePointer<CChar>?, _ n: Int32, _ src: UnsafePointer<CChar>?, _ base: UnsafePointer<CChar>?) {
    writePath(path(src).absolute(relativeTo: base.map { path($0) }),out,Int(n))
}
@_cdecl("AbsPathNormalize")
public func normalizePath(_ out: UnsafeMutablePointer<CChar>?) { if let out { writePath(path(out).normalized,out,strlen(out)+1) } }
@_cdecl("ReduceLocalPath")
public func reducePath(_ out: UnsafeMutablePointer<CChar>?) { if let out { writePath(path(out).reduced,out,strlen(out)+1) } }
@_cdecl("RelPath")
public func relativePath(_ out: UnsafeMutablePointer<CChar>?, _ n: Int32, _ src: UnsafePointer<CChar>?, _ base: UnsafePointer<CChar>?) {
    writePath(path(src).relative(to: path(base)),out,Int(n))
}
@_cdecl("CheckExts")
public func checkExts(_ src: UnsafePointer<CChar>?, _ extensions: UnsafePointer<CChar>?) -> Int32 {
    Int32(path(src).extensionType(in: extensions.map(String.init(cString:)) ?? "") ?? 0)
}
