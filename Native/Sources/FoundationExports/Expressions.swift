import Foundation
import FoundationABI
import CoreC

public typealias Cursor = UnsafeMutablePointer<UnsafePointer<CChar>?>?
@_cdecl("ExprSkipSpace")
public func skipSpaces(_ cursor: Cursor) {
    guard var p = cursor?.pointee else { return }
    while isSpace(Int32(p.pointee)) != 0 { p += 1 }
    cursor?.pointee = p
}
@_cdecl("ExprTrimSpace")
public func trimSpace(_ cursor: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) {
    guard let p = cursor?.pointee else { return }
    var n = strlen(p)
    while n > 0 && isSpace(Int32(p[n-1])) != 0 { n -= 1 }
    p[n] = 0
}
@_cdecl("ExprSkipAfter")
public func skipAfter(_ cursor: Cursor, _ ch: Int32) -> bool_t {
    guard var p = cursor?.pointee else { return 0 }
    while p.pointee != 0 {
        let c = Int32(p.pointee)
        p += 1
        if c == ch || (ch == 0 && isSpace(c) != 0) {
            cursor?.pointee = p
            if ch == 0 { skipSpaces(cursor) }
            return 1
        }
    }
    cursor?.pointee = p
    return 0
}
@_cdecl("ExprIsSymbol")
public func symbol(_ cursor: Cursor, _ a: Int32) -> bool_t {
    skipSpaces(cursor)
    guard let p = cursor?.pointee, p.pointee != 0, p.pointee == a else { return 0 }
    cursor?.pointee = p + 1
    return 1
}
@_cdecl("ExprIsSymbol2")
public func symbol2(_ cursor: Cursor, _ a: Int32, _ b: Int32) -> bool_t {
    skipSpaces(cursor)
    guard let p = cursor?.pointee, p[0] != 0, p[0] == a, p[1] != 0, p[1] == b else { return 0 }
    cursor?.pointee = p + 2
    return 1
}
@_cdecl("ExprParamEnd")
public func paramEnd(_ cursor: Cursor) { _ = symbol(cursor,41) }
@_cdecl("ExprParamNext")
public func paramNext(_ cursor: Cursor) -> bool_t {
    if symbol(cursor,44) != 0 { return 1 }
    paramEnd(cursor)
    return 0
}
private func decimal(_ cursor: Cursor, _ digits: Int?) -> Int64? {
    guard let p = cursor?.pointee else { return nil }
    // Scanning a complete C string for every token would make expression lists quadratic.
    var n = (p.pointee == 43 || p.pointee == 45) ? 1 : 0
    let sign = n
    while isDigit(Int32(p[n])) != 0 && n-sign < (digits ?? Int.max) { n += 1 }
    let input = UnsafeBufferPointer(start: ConstRaw(p).assumingMemoryBound(to:UInt8.self),count:n)
    var reader = ExpressionReader(input)
    guard let value = reader.integer(digits:digits) else { return nil }
    cursor?.pointee = p + reader.index
    return value
}
@_cdecl("ExprIsInt64Ex")
public func fixed64(_ cursor: Cursor, _ n: Int32, _ out: UnsafeMutablePointer<Int64>?) -> bool_t {
    guard let v = decimal(cursor, Int(n)) else { return 0 }
    out?.pointee = v
    return 1
}
@_cdecl("ExprIsIntEx")
public func fixedInt(_ cursor: Cursor, _ n: Int32, _ out: UnsafeMutablePointer<Int>?) -> bool_t {
    guard let v = decimal(cursor, Int(n)), let value = Int(exactly:v) else { return 0 }
    out?.pointee = value
    return 1
}
@_cdecl("ExprIsInt64")
public func parse64(_ cursor: Cursor, _ out: UnsafeMutablePointer<Int64>?) -> bool_t {
    guard let v = decimal(cursor,nil) else { return 0 }
    out?.pointee = v
    return 1
}
@_cdecl("ExprIsInt")
public func parseInt(_ cursor: Cursor, _ out: UnsafeMutablePointer<Int>?) -> bool_t {
    guard let v = decimal(cursor,nil), let value = Int(exactly:v) else { return 0 }
    out?.pointee = value
    return 1
}
@_cdecl("SimplifyFrac")
public func simplify(_ f: UnsafeMutablePointer<cc_fraction>?, _ num: Int64, _ den: Int64) {
    var n = num.magnitude, d = den.magnitude
    let maximum = UInt64(Int32.max)
    if n > maximum || d > maximum {
        var a = n, b = d
        while a != 0 { (a,b) = (b % a,a) }
        if b > 1 { n /= b; d /= b }
        while n > maximum || d > maximum { n >>= 1; d >>= 1 }
    }
    f?.pointee.Num = (num < 0) != (den < 0) ? -int_fast32_t(n) : int_fast32_t(n)
    f?.pointee.Den = int_fast32_t(d)
}
@_cdecl("DoubleToFrac")
public func doubleFraction(_ f: UnsafeMutablePointer<cc_fraction>?, _ bits: Int64) {
    let value = Double(bitPattern: UInt64(bitPattern: bits))
    guard value.isFinite, value != 0 else { simplify(f,0,value.isFinite ? 1 : 0); return }
    let sig = Int64(value.magnitude.significand * 0x1p52)
    var num = value < 0 ? -sig : sig
    var power = 52 - value.exponent
    while power > 0 && num.isMultiple(of: 2) { num /= 2; power -= 1 }
    if power > 62 { simplify(f,0,1) }
    else if power >= 0 { simplify(f,num,1 << power) }
    else if let integral = Int64(exactly:value) { simplify(f,integral,1) }
    else { simplify(f,value < 0 ? -1 : 1,0) }
}
@_cdecl("ExprIsFrac")
public func parseFraction(_ cursor: Cursor, _ f: UnsafeMutablePointer<cc_fraction>?) -> bool_t {
    var local = cursor?.pointee
    guard var num = decimal(&local,nil), var p = local else { return 0 }
    var den: Int64 = 1
    if p.pointee == 46 || p.pointee == 44 {
        p += 1
        while isDigit(Int32(p.pointee)) != 0 {
            let (n,o1) = num.multipliedReportingOverflow(by: 10)
            let (sum,o2) = n.addingReportingOverflow(Int64(p.pointee-48))
            let (d,o3) = den.multipliedReportingOverflow(by: 10)
            guard !o1 && !o2 && !o3 else { return 0 }
            num = sum; den = d; p += 1
        }
    }
    simplify(f,num,den)
    cursor?.pointee = p
    return 1
}
private func hexadecimal(_ cursor: Cursor, _ rgb: Bool, _ out: UnsafeMutablePointer<Int>?) -> bool_t {
    guard var p = cursor?.pointee else { return 0 }
    var neg = false
    if rgb {
        guard p.pointee == 35 else { return 0 }
        p += 1
    } else {
        neg = p.pointee == 45
        if neg || p.pointee == 43 { p += 1 }
        guard p[0] == 48 && p[1] == 120 else { return 0 }
        p += 2
    }
    var count = 0, value = 0
    while true {
        let digit = hexDigit(Int32(p.pointee))
        if digit < 0 { break }
        value = value << 4 | Int(digit)
        count += 1; p += 1
    }
    guard count > 0 else { return 0 }
    if rgb { value = Int(UInt32(truncatingIfNeeded: count <= 6 ? value << 8 : value).bigEndian) }
    cursor?.pointee = p
    out?.pointee = neg ? 0 &- value : value
    return 1
}
@_cdecl("ExprIsHex")
public func exprHex(_ cursor: Cursor, _ out: UnsafeMutablePointer<Int>?) -> bool_t { hexadecimal(cursor,false,out) }
@_cdecl("ExprIsRGB")
public func exprRGB(_ cursor: Cursor, _ out: UnsafeMutablePointer<Int>?) -> bool_t { hexadecimal(cursor,true,out) }
@_cdecl("StringToFourCC")
public func stringToFourCC(_ s: UnsafePointer<CChar>?, _ upper: bool_t) -> UInt32 {
    guard let s, s.pointee != 0 else { return 0 }
    var code: UInt32 = 0x5f5f5f5f
    withUnsafeMutableBytes(of: &code) { bytes in
        for i in 0..<strnlen(s,4) {
            var b = UInt8(bitPattern: s[i])
            if upper != 0 && (97...122).contains(b) { b -= 32 }
            bytes[i] = b
        }
    }
    return code
}
@_cdecl("ExprIsFourCC")
public func exprFourCC(_ cursor: Cursor, _ out: UnsafeMutablePointer<Int>?) -> bool_t {
    guard let p = cursor?.pointee, p[0] == 64 && p[1] == 39 else { return 0 }
    var end = p+2
    while end.pointee != 39 && end.pointee != 0 && end-p < 7 { end += 1 }
    guard end.pointee == 39, end-p <= 6 else { return 0 }
    var bytes = Array(UnsafeBufferPointer(start:p+2,count:end-p-2))
    bytes.append(0)
    out?.pointee = Int(bytes.withUnsafeBufferPointer { stringToFourCC($0.baseAddress,0) })
    cursor?.pointee = end+1
    return 1
}
@_cdecl("ExprIsName")
public func exprName(_ cursor: Cursor, _ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ delimiter: UnsafePointer<CChar>?) -> bool_t {
    skipSpaces(cursor)
    guard let p = cursor?.pointee else { return 0 }
    var end = p
    while end.pointee != 0 && isSpace(Int32(end.pointee)) == 0 && delimiter.flatMap({ strchr($0,Int32(end.pointee)) }) == nil { end += 1 }
    _ = copyPart(out,n,p,end-p)
    cursor?.pointee = end
    return end != p && n > 1 ? 1 : 0
}
@_cdecl("BufferToBase64")
public func bufferTo64(_ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ p: UnsafePointer<UInt8>?, _ size: Int) -> bool_t {
    guard let out, n > 0, size >= 0, size == 0 || p != nil else { return 0 }
    let b64 = (p.map { Data(bytes:$0,count:size) } ?? Data()).base64EncodedString()
    guard b64.utf8.count < n else { return 0 }
    b64.withCString { _ = copyString(out,n,$0) }
    return 1
}
@_cdecl("ExprIsBase64")
public func exprBase64(_ cursor: Cursor, _ out: UnsafeMutablePointer<UInt8>?, _ size: Int) -> Int {
    skipSpaces(cursor)
    guard var p = cursor?.pointee else { return 0 }
    var bits = 0, accumulator: UInt32 = 0, count = 0
    while p.pointee != 0 {
        let value: UInt32
        switch p.pointee {
        case 65...90: value = UInt32(p.pointee-65)
        case 97...122: value = UInt32(p.pointee-97)+26
        case 48...57: value = UInt32(p.pointee-48)+52
        case 43: value = 62
        case 47: value = 63
        default:
            while p.pointee == 61 { p += 1 }
            cursor?.pointee = p
            return count
        }
        accumulator = accumulator << 6 | value
        bits += 6
        if bits >= 8 {
            bits -= 8
            if count < size { out?[count] = UInt8(truncatingIfNeeded:accumulator >> bits); count += 1 }
        }
        p += 1
    }
    cursor?.pointee = p
    return count
}
