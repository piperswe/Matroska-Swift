import CoreFoundation
import Foundation
import FoundationABI

private final class NativeCharset {
    let source, destination: CFStringEncoding
    init(_ source: CFStringEncoding, _ destination: CFStringEncoding) { self.source = source; self.destination = destination }
}
private let utf8 = CFStringBuiltInEncodings.UTF8.rawValue
private let utf16 = CFStringBuiltInEncodings.UTF16.rawValue
private let utf32 = CFStringBuiltInEncodings.UTF32.rawValue

private func charset(_ s: UnsafePointer<CChar>?) -> CFStringEncoding {
    guard let s else { return utf8 }
    let name = String(cString: s).uppercased()
    if name.isEmpty || name == "ASCII" { return CFStringBuiltInEncodings.ASCII.rawValue }
    if name.hasPrefix("CP"), let code = UInt32(name.dropFirst(2)) { return CFStringConvertWindowsCodepageToEncoding(code) }
    guard let label = CFStringCreateWithCString(nil,s,utf8) else { return kCFStringEncodingInvalidId }
    return CFStringConvertIANACharSetNameToEncoding(label)
}
@_cdecl("CharConvOpen")
public func charsetOpen(_ src: UnsafePointer<CChar>?, _ dst: UnsafePointer<CChar>?) -> Raw? {
    let a = charset(src), b = charset(dst)
    guard a != b, a != kCFStringEncodingInvalidId, b != kCFStringEncodingInvalidId else { return nil }
    return Unmanaged.passRetained(NativeCharset(a,b)).toOpaque()
}
@_cdecl("CharConvClose")
public func charsetClose(_ p: Raw?) { if let p { Unmanaged<NativeCharset>.fromOpaque(p).release() } }
@_cdecl("CharConvDefault")
public func charsetDefault(_ out: UnsafeMutablePointer<CChar>?, _ n: Int) {
    let encoding = CFStringGetSystemEncoding()
    guard let label = CFStringConvertEncodingToIANACharSetName(encoding), let out, n > 0 else { return }
    if !CFStringGetCString(label,out,n,utf8) { out[0] = 0 }
}

private func convert<S: FixedWidthInteger, D: FixedWidthInteger>(_ converter: Raw?, _ output: UnsafeMutablePointer<D>?, _ capacity: Int,
                        _ input: UnsafePointer<S>?, from src: CFStringEncoding, to dst: CFStringEncoding) {
    guard let output, capacity > 0 else { return }
    output.pointee = 0
    guard let input else { return }
    let handle = converter.map { Unmanaged<NativeCharset>.fromOpaque($0).takeUnretainedValue() }
    let source = handle?.source ?? src, destination = handle?.destination ?? dst
    var count = 0
    while input[count] != 0 { count += 1 }
    let sourceWidth = MemoryLayout<S>.stride, width = MemoryLayout<D>.stride
    if source == destination && sourceWidth == width {
        let n = min(capacity-1,count)
        memmove(output,input,n * width)
        output[n] = 0
        return
    }
    guard let text = CFStringCreateWithBytes(nil, ConstRaw(input).assumingMemoryBound(to: UInt8.self),
                                             count * sourceWidth, source, false) else { return }
    var used = 0
    _ = CFStringGetBytes(text, CFRange(location: 0,length: CFStringGetLength(text)), destination,
                         46, false, Raw(output).assumingMemoryBound(to: UInt8.self), (capacity-1)*width, &used)
    output[used/width] = 0
}
@_cdecl("CharConvSS")
public func convertSS(_ p: Raw?, _ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ input: UnsafePointer<CChar>?) {
    convert(p,out,n,input,from: utf8,to: utf8)
}
@_cdecl("CharConvWS")
public func convertWS(_ p: Raw?, _ out: UnsafeMutablePointer<wchar_t>?, _ n: Int, _ input: UnsafePointer<CChar>?) {
    convert(p,out,n,input,from: utf8,to: utf32)
}
@_cdecl("CharConvSW")
public func convertSW(_ p: Raw?, _ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ input: UnsafePointer<wchar_t>?) {
    convert(p,out,n,input,from: utf32,to: utf8)
}
@_cdecl("CharConvWW")
public func convertWW(_ p: Raw?, _ out: UnsafeMutablePointer<wchar_t>?, _ n: Int, _ input: UnsafePointer<wchar_t>?) {
    convert(p,out,n,input,from: utf32,to: utf32)
}
@_cdecl("CharConvUS")
public func convertUS(_ p: Raw?, _ out: UnsafeMutablePointer<UInt16>?, _ n: Int, _ input: UnsafePointer<CChar>?) {
    convert(p,out,n,input,from: utf8,to: utf16)
}
@_cdecl("CharConvSU")
public func convertSU(_ p: Raw?, _ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ input: UnsafePointer<UInt16>?) {
    convert(p,out,n,input,from: utf16,to: utf8)
}
@_cdecl("CharConvUW")
public func convertUW(_ p: Raw?, _ out: UnsafeMutablePointer<UInt16>?, _ n: Int, _ input: UnsafePointer<wchar_t>?) {
    convert(p,out,n,input,from: utf32,to: utf16)
}
@_cdecl("CharConvWU")
public func convertWU(_ p: Raw?, _ out: UnsafeMutablePointer<wchar_t>?, _ n: Int, _ input: UnsafePointer<UInt16>?) {
    convert(p,out,n,input,from: utf16,to: utf32)
}
