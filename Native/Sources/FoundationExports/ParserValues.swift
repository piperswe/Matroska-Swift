import Foundation
import FoundationABI

func writeString(_ string: String, _ out: UnsafeMutablePointer<CChar>?, _ n: Int) {
    string.withCString { _ = copyString(out,n,$0) }
}
func hexString(_ value: some FixedWidthInteger, digits: Int) -> String {
    let text = String(value, radix: 16, uppercase: true)
    return String(repeating:"0",count:max(0,digits-text.count)) + text
}
@_cdecl("IntToString")
public func intText(_ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ v: Int32, _ hex: bool_t) {
    writeString(hex == 0 ? String(v) : "0x" + hexString(UInt32(bitPattern:v),digits:8),out,n)
}
@_cdecl("Int64ToString")
public func int64Text(_ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ v: Int64, _ hex: bool_t) {
    let low = Int32(truncatingIfNeeded:v), high = Int32(truncatingIfNeeded:v >> 32)
    let text = hex != 0 ? "0x" + hexString(UInt64(bitPattern:v),digits:16)
        : (high == 0 ? String(low) : String(high) + String(low))
    writeString(text,out,n)
}
@_cdecl("StringToInt")
public func textInt(_ input: UnsafePointer<CChar>?, _ hex: Int32) -> Int32 {
    guard var p = input else { return 0 }
    while isSpace(Int32(p.pointee)) != 0 { p += 1 }
    let base: Int32 = hex > 0 || (hex < 0 && p[0] == 48 && p[1] == 120) ? 16 : 10
    return Int32(truncatingIfNeeded: strtoll(p,nil,base))
}
@_cdecl("StringToInt64")
public func textInt64(_ input: UnsafePointer<CChar>?) -> Int64 {
    guard let p = input, p[0] == 48 && p[1] == 120 else { return 0 }
    func word(_ start: UnsafePointer<CChar>) -> (UInt32,Int) {
        var v: UInt32 = 0, n = 0
        while n < 8 {
            let digit = hexDigit(Int32(start[n]))
            if digit < 0 { break }
            v = v << 4 | UInt32(digit)
            n += 1
        }
        return (v,n)
    }
    let (hi,n) = word(p+2)
    let (lo,_) = word(p+2+n)
    return Int64(bitPattern: UInt64(hi) << 32) &+ Int64(Int32(bitPattern:lo))
}
@_cdecl("RGBToString")
public func rgbText(_ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ rgb: rgbval_t) {
    var text = "#" + hexString(UInt32(truncatingIfNeeded:rgb).bigEndian,digits:8)
    if text.hasSuffix("00") { text.removeLast(2) }
    writeString(text,out,n)
}
@_cdecl("GUIDToString")
public func guidText(_ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ ptr: UnsafePointer<cc_guid>?) {
    guard let g = ptr?.pointee else { return }
    let tail = withUnsafeBytes(of:g.v4) { bytes in bytes.map { hexString($0,digits:2) } }
    let groups = [hexString(g.v1,digits:8),hexString(g.v2,digits:4),hexString(g.v3,digits:4),
                  tail.prefix(2).joined(),tail.dropFirst(2).joined()]
    writeString(groups.joined(separator:"-").lowercased(),out,n)
}
@_cdecl("FractionToString")
public func fractionText(_ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ ptr: UnsafePointer<cc_fraction>?, _ percent: Int32, _ decimals: Int32) {
    guard let f = ptr?.pointee, (0...12).contains(decimals) else { return }
    let value = f.Den == 0 ? 0 : Double(f.Num) / Double(f.Den) * (percent == 0 ? 1 : 100)
    let text = String(format:"%.*f",decimals,value)
    writeString(text + (percent > 0 ? "%" : ""),out,n)
}
@_cdecl("SysTickToString")
public func tickText(_ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ tick: systick_t) {
    let ticks = Int64(tick).magnitude, seconds = ticks/1000
    let hours = seconds/3600, minutes = seconds/60 % 60
    var text = tick < 0 ? "-" : ""
    if hours > 0 { text += String(format:"%llu:%02llu:%02llu",hours,minutes,seconds % 60) }
    else if minutes > 0 { text += String(format:"%llu:%02llu",minutes,seconds % 60) }
    else { text += String(seconds) }
    writeString(text + String(format:".%03llu",ticks % 1000),out,n)
}
@_cdecl("ByteRateToString")
public func byteRateText(_ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ rate: Int32) {
    let kb = Int64(rate)*8/1000
    let text = kb >= 1000 ? String(format:"%.2f Mbit/s", Double(kb)/1000) : "\(kb) kbit/s"
    writeString(text,out,n)
}

@_cdecl("StrTab_Init")
public func tableInit(_ p: UnsafeMutablePointer<strtab>?, _ heap: UnsafePointer<cc_memheap>?, _ initial: Int) {
    guard let p else { return }
    p.pointee.Heap = heap ?? MemHeap_GetDefault()
    arrayInit(&p.pointee.Table,nil)
    _ = arrayAlloc(&p.pointee.Table,initial,1024)
}
@_cdecl("StrTab_Size")
public func tableSize(_ p: UnsafePointer<strtab>?) -> Int { (p?.pointee.Table._Used ?? 0)/MemoryLayout<Raw>.stride }
private func tableEntry(_ p: UnsafePointer<strtab>?, _ index: Int) -> Raw? {
    guard let p, (0..<tableSize(p)).contains(index) else { return nil }
    return values(p.pointee.Table, as: Raw.self)[index]
}
private func tableString(_ entry: Raw) -> UnsafePointer<CChar> { ConstRaw(entry+8).assumingMemoryBound(to:CChar.self) }
@_cdecl("StrTab_Done")
public func tableDone(_ p: UnsafeMutablePointer<strtab>?) {
    guard let p else { return }
    for i in 0..<tableSize(p) {
        guard let entry = tableEntry(p,i) else { continue }
        let size = 8 + textBytes(tableString(entry))
        if let heap = p.pointee.Heap { heap.pointee.Free(heap,entry,size) }
        else { free(entry) }
    }
    arrayClear(&p.pointee.Table)
}
@_cdecl("StrTab_Pos")
public func tablePosition(_ p: UnsafeMutablePointer<strtab>?, _ code: UInt32, _ id: Int32) -> Int {
    var low = 0, high = tableSize(p)
    while low < high {
        let mid = low + (high-low)/2
        guard let entry = tableEntry(p,mid) else { break }
        let pair = (entry.load(as:UInt32.self),(entry+4).load(as:Int32.self))
        if pair == (code,id) { return mid }
        if pair < (code,id) { low = mid+1 } else { high = mid }
    }
    return -1
}
@_cdecl("StrTab_GetPos")
public func tableGet(_ p: UnsafeMutablePointer<strtab>?, _ i: Int) -> UnsafePointer<CChar> {
    tableEntry(p,i).map(tableString) ?? UnsafeRawPointer(StaticString("").utf8Start).assumingMemoryBound(to:CChar.self)
}
@_cdecl("StrTab_Find")
public func tableFind(_ p: UnsafeMutablePointer<strtab>?, _ code: UInt32, _ id: Int32) -> UnsafePointer<CChar> { tableGet(p,tablePosition(p,code,id)) }
@_cdecl("StrTab_GetPosName")
public func tableName(_ p: UnsafeMutablePointer<strtab>?, _ i: Int, _ out: UnsafeMutablePointer<CChar>?, _ n: Int) {
    guard let out, n > 0 else { return }
    out.pointee = 0
    guard let e = tableEntry(p,i) else { return }
    _ = fourCCString(out,n,e.load(as:UInt32.self))
    if n > 4 { writeString(hexString((e+4).load(as:UInt32.self),digits:4),out+4,n-4) }
}
