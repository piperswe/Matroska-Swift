import Foundation
import FoundationABI

@discardableResult @_cdecl("tcsncpy_s")
public func copyPart(_ out: UnsafeMutablePointer<CChar>?, _ length: Int, _ input: UnsafePointer<CChar>?, _ n: Int) -> UnsafeMutablePointer<CChar>? {
    guard let out, length > 0 else { return out }
    let count = input.map { strnlen($0, min(n, length-1)) } ?? 0
    if let input { memmove(out,input,count) }
    out[count] = 0
    return out
}
@discardableResult @_cdecl("tcscpy_s")
public func copyString(_ out: UnsafeMutablePointer<CChar>?, _ length: Int, _ input: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    copyPart(out,length,input,Int.max)
}
@_cdecl("tcsncat_s")
public func catPart(_ out: UnsafeMutablePointer<CChar>?, _ length: Int, _ input: UnsafePointer<CChar>?, _ n: Int) -> UnsafeMutablePointer<CChar>? {
    guard let out, length > 0 else { return out }
    let used = strnlen(out,length)
    copyPart(out+used,length-used,input,n)
    return out
}
@_cdecl("tcscat_s")
public func catString(_ out: UnsafeMutablePointer<CChar>?, _ length: Int, _ input: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    catPart(out,length,input,Int.max)
}
