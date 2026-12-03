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

@_cdecl("IsSpace")
public func isSpace(_ n: Int32) -> bool_t { [9,10,13,32].contains(n) ? 1 : 0 }
@_cdecl("IsDigit")
public func isDigit(_ n: Int32) -> bool_t { (48...57).contains(n) ? 1 : 0 }
@_cdecl("IsAlpha")
public func isAlpha(_ n: Int32) -> bool_t { (65...90).contains(n) || (97...122).contains(n) ? 1 : 0 }
@_cdecl("Hex")
public func hexDigit(_ n: Int32) -> Int32 {
    if isDigit(n) != 0 { return n - 48 }
    let upper = n & ~32
    return (65...70).contains(upper) ? upper - 55 : -1
}
@_cdecl("FourCCToString")
public func fourCCString(_ out: UnsafeMutablePointer<CChar>?, _ capacity: Int, _ code: UInt32) -> Int {
    guard let out, capacity > 0 else { return 0 }
    var n = min(4,capacity - 1)
    withUnsafeBytes(of: code) { bytes in
        for i in 0..<n { out[i] = CChar(bitPattern: bytes[i]) }
    }
    while n > 0 && out[n-1] == 95 { n -= 1 }
    out[n] = 0
    return n
}
@_cdecl("utf16len")
public func utf16Length(_ text: UnsafePointer<UInt16>?) -> Int {
    guard let text else { return 0 }
    var n = 0
    while text[n] != 0 { n += 1 }
    return n
}
@_cdecl("tcsbytes")
public func textBytes(_ s: UnsafePointer<CChar>?) -> Int { s.map { strlen($0) + 1 } ?? 0 }
@_cdecl("tcscmp")
public func textCompare(_ a: UnsafePointer<CChar>, _ b: UnsafePointer<CChar>) -> Int32 { strcmp(a,b) }
@_cdecl("tcsncmp")
public func textCompareN(_ a: UnsafePointer<CChar>, _ b: UnsafePointer<CChar>, _ n: Int) -> Int32 { strncmp(a,b,n) }
@_cdecl("tcsicmp")
public func textCaseCompare(_ a: UnsafePointer<CChar>, _ b: UnsafePointer<CChar>) -> Int32 { strcasecmp(a,b) }
@_cdecl("tcsnicmp")
public func textCaseCompareN(_ a: UnsafePointer<CChar>, _ b: UnsafePointer<CChar>, _ n: Int) -> Int32 { strncasecmp(a,b,n) }
private func upperASCII(_ c: UInt8) -> UInt8 { (97...122).contains(c) ? c - 32 : c }
@_cdecl("tcsnicmp_ascii")
public func asciiCompareN(_ a: UnsafePointer<CChar>, _ b: UnsafePointer<CChar>, _ n: Int) -> Int32 {
    var i = 0
    while i < n {
        let x = upperASCII(UInt8(bitPattern: a[i])), y = upperASCII(UInt8(bitPattern: b[i]))
        if x != y || x == 0 { return Int32(x) - Int32(y) }
        i += 1
    }
    return 0
}
@_cdecl("tcsicmp_ascii")
public func asciiCompare(_ a: UnsafePointer<CChar>, _ b: UnsafePointer<CChar>) -> Int32 { asciiCompareN(a,b,Int.max) }
@_cdecl("tcsisame_ascii")
public func asciiEqual(_ a: UnsafePointer<CChar>, _ b: UnsafePointer<CChar>) -> bool_t { asciiCompare(a,b) == 0 ? 1 : 0 }
@_cdecl("StrListIndex")
public func listIndex(_ s: UnsafePointer<CChar>?, _ list: UnsafePointer<CChar>?) -> Int32 {
    guard let s, s.pointee != 0 else { return -1 }
    let n = strlen(s)
    var item = list, i: Int32 = 0
    while let start = item {
        if asciiCompareN(start,s,n) == 0 && [0,32,44].contains(start[n]) { return i }
        item = strchr(start,44).map { UnsafePointer($0 + 1) }
        i += 1
    }
    return -1
}
@_cdecl("tcsupr")
public func upperText(_ s: UnsafeMutablePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    if let s { for i in 0..<strlen(s) { s[i] = CChar(bitPattern: upperASCII(UInt8(bitPattern: s[i]))) } }
    return s
}
@_cdecl("tcslwr")
public func lowerText(_ s: UnsafeMutablePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    if let s { for i in 0..<strlen(s) where (65...90).contains(s[i]) { s[i] += 32 } }
    return s
}
@_cdecl("TcsToUpper")
public func copyUpper(_ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ s: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    guard n > 0 else { return out }
    return upperText(copyString(out,n,s))
}
