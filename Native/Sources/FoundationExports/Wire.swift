import Foundation
import FoundationABI
import EBML2

@_cdecl("EBML_ReadCodedSizeValue")
public func readSize(_ input: UnsafePointer<UInt8>?, _ size: UnsafeMutablePointer<Int>?, _ unknown: UnsafeMutablePointer<filepos_t>?) -> filepos_t {
    guard let size else { return 0 }
    let count = min(8, max(0,size.pointee))
    guard let input, let field = try? VInt(UnsafeBufferPointer(start: input, count: count)) else {
        size.pointee = 0
        unknown?.pointee = filepos_t(VInt.mask(min(8, count + 1)))
        return 0
    }
    size.pointee = field.width
    unknown?.pointee = filepos_t(VInt.mask(field.width))
    return filepos_t(field.value)
}
@_cdecl("EBML_ReadCodedSizeSignedValue")
public func readSigned(_ input: UnsafePointer<UInt8>?, _ size: UnsafeMutablePointer<Int>?, _ unknown: UnsafeMutablePointer<filepos_t>?) -> filepos_t {
    let n = readSize(input,size,unknown)
    let width = size?.pointee ?? 0
    return (1...4).contains(width) ? n - filepos_t(VInt.mask(width) >> 1) : n
}
@_cdecl("EBML_CodedSizeLength")
public func sizeWidth(_ value: filepos_t, _ requested: UInt8, _ finite: bool_t) -> UInt8 {
    let width = finite == 0 ? 1 : (1...4).first { value < filepos_t(VInt.mask($0)) } ?? 5
    return max(requested, UInt8(width))
}
@_cdecl("EBML_CodedSizeLengthSigned")
public func signedWidth(_ value: filepos_t, _ requested: UInt8) -> UInt8 {
    max(requested, UInt8((1...4).first { value.magnitude <= VInt.mask($0) >> 1 } ?? 5))
}
@_cdecl("EBML_CodedValueLength")
public func encodeSize(_ value: filepos_t, _ width: Int, _ out: UnsafeMutablePointer<UInt8>?, _ finite: bool_t) -> UInt8 {
    guard let out, (1...8).contains(width) else { return 0 }
    let masked = UInt64(truncatingIfNeeded: value) & VInt.mask(width)
    guard let bytes = try? VInt.encode(finite == 0 ? nil : masked, width: width, reserveUnknown: false) else { return 0 }
    bytes.copyBytes(to: out, count: width)
    return UInt8(width)
}
@_cdecl("EBML_CodedValueLengthSigned")
public func encodeSigned(_ value: filepos_t, _ width: Int, _ out: UnsafeMutablePointer<UInt8>?) -> UInt8 {
    let natural = Int(signedWidth(value,0))
    let offset = natural <= 4 ? filepos_t(VInt.mask(natural) >> 1) : 0
    return encodeSize(value + offset, width, out, 1)
}
@_cdecl("EBML_FillBufferID")
public func fillID(_ out: UnsafeMutablePointer<UInt8>?, _ count: Int, _ id: UInt32) -> Int {
    let bytes = integerBytes(UInt64(id), width: max(1,(32 - id.leadingZeroBitCount + 7)/8))
    guard count >= bytes.count, let out else { return 0 }
    bytes.copyBytes(to: out, count: bytes.count)
    return bytes.count
}
@_cdecl("EBML_BufferToID")
public func bufferID(_ input: UnsafePointer<UInt8>?) -> UInt32 {
    guard let input else { return 0 }
    let width = input.pointee.leadingZeroBitCount + 1
    guard width <= 4 else { return 0 }
    return UnsafeBufferPointer(start: input, count: width).reduce(0) { $0 << 8 | UInt32($1) }
}
@_cdecl("EBML_IdToString")
public func idString(_ output: UnsafeMutablePointer<CChar>?, _ count: Int, _ id: UInt32) -> Int {
    let bytes = integerBytes(UInt64(id), width: max(1,(32-id.leadingZeroBitCount+7)/8))
    guard let output, count >= 4*bytes.count+1 else { return 0 }
    let text = bytes.map { String(format: "[%02X]", $0) }.joined()
    _ = text.withCString { strcpy(output,$0) }
    return text.utf8.count
}
