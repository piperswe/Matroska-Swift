import Foundation
import FoundationABI

@_cdecl("Node_FromStr")
public func fromStr(_ p: ConstRaw?, _ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ s: UnsafePointer<CChar>?) { copyString(out, n, s) }
@_cdecl("Node_ToStr")
public func toStr(_ p: ConstRaw?, _ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ s: UnsafePointer<CChar>?) { copyString(out, n, s) }
@_cdecl("Node_FromUTF8")
public func fromUTF8(_ p: ConstRaw?, _ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ s: UnsafePointer<CChar>?) { copyString(out, n, s) }
@_cdecl("Node_ToUTF8")
public func toUTF8(_ p: ConstRaw?, _ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ s: UnsafePointer<CChar>?) { copyString(out, n, s) }

@_cdecl("Node_ToUTF16")
public func toUTF16(_ p: ConstRaw?, _ out: UnsafeMutablePointer<UInt16>?, _ n: Int, _ s: UnsafePointer<CChar>?) {
    guard let out, n > 0 else { return }
    let units = (s.map(String.init(cString:)) ?? "").utf16
    var count = 0
    for unit in units.prefix(n - 1) { out[count] = unit; count += 1 }
    if count > 0, (0xD800...0xDBFF).contains(out[count-1]) { count -= 1 }
    out[count] = 0
}
@_cdecl("Node_FromUTF16")
public func fromUTF16(_ p: ConstRaw?, _ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ s: UnsafePointer<UInt16>?) {
    (s.map { String(decodingCString: $0, as: UTF16.self) } ?? "").withCString { _ = copyString(out, n, $0) }
}
@_cdecl("Node_ToWcs")
public func toWcs(_ p: ConstRaw?, _ out: UnsafeMutablePointer<wchar_t>?, _ n: Int, _ s: UnsafePointer<CChar>?) {
    guard let out, n > 0 else { return }
    let scalars = (s.map(String.init(cString:)) ?? "").unicodeScalars
    var count = 0
    for scalar in scalars.prefix(n-1) { out[count] = wchar_t(scalar.value); count += 1 }
    out[count] = 0
}
@_cdecl("Node_FromWcs")
public func fromWcs(_ p: ConstRaw?, _ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ s: UnsafePointer<wchar_t>?) {
    var value = String.UnicodeScalarView(), ptr = s
    while let v = ptr?.pointee, v != 0 {
        value.append(UnicodeScalar(UInt32(truncatingIfNeeded: v)) ?? "\u{FFFD}")
        ptr = ptr?.advanced(by: 1)
    }
    String(value).withCString { _ = copyString(out, n, $0) }
}
@_cdecl("GetTimeTick")
public func timeTick() -> systick_t { systick_t(truncatingIfNeeded: Int64(Date().timeIntervalSince1970 * 1000)) }
@_cdecl("GetTimeDate")
public func timeDate() -> datetime_t {
    let t = datetime_t(truncatingIfNeeded: Int64(Date().timeIntervalSinceReferenceDate))
    return t == 0 ? 1 : t
}
@_cdecl("GetDatePacked")
public func packedDate(_ t: datetime_t, _ out: UnsafeMutablePointer<datepack_t>?, _ local: bool_t) -> bool_t {
    guard t != 0, let out else { return 0 }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = local == 0 ? TimeZone(secondsFromGMT: 0)! : .current
    let d = calendar.dateComponents([.year,.month,.day,.hour,.minute,.second,.weekday], from: Date(timeIntervalSinceReferenceDate: Double(t)))
    out.pointee = datepack_t(Year: d.year!, Month: d.month!, Day: d.day!, Hour: d.hour!, Minute: d.minute!, Second: d.second!, WeekDay: d.weekday!)
    return 1
}
