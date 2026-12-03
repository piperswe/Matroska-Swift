import Foundation
import FoundationABI

@_cdecl("NodeToString")
public func nodeToText(_ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ p: Raw?) -> bool_t {
    guard let out, n > 0 else { return 0 }
    out.pointee = 0
    if let p { _ = getProperty(p,dataid(NODE_ID),out,n) }
    return 1
}
@_cdecl("DataToString")
public func describeData(_ out: UnsafeMutablePointer<CChar>?, _ n: Int, _ bytes: ConstRaw?, _ size: Int, _ flags: dataflags) -> bool_t {
    guard let out, n > 0, let bytes, size >= 0 else { return 0 }
    let kind = Int32(truncatingIfNeeded:flags) & TYPE_MASK
    let count = size == 0 ? NodeTypeSize(datatype(kind)) : size
    if flags & dataflags(TFLAG_DEFAULT) != 0 {
        if kind == TYPE_STRING {
            if bytes.load(as:UInt8.self) == 0 { return 0 }
        } else if !UnsafeRawBufferPointer(start:bytes,count:count).contains(where: { $0 != 0 }) { return 0 }
    }
    out.pointee = 0
    let unit = Int32(truncatingIfNeeded:flags) & TUNIT_MASK
    let hex: bool_t = unit == TUNIT_HEX ? 1 : 0
    guard size == 0 || kind == TYPE_BINARY || kind == TYPE_STRING || size >= NodeTypeSize(datatype(kind)) else { return 0 }
    switch kind {
    case TYPE_BINARY:
        let prefix = UnsafeRawBufferPointer(start:bytes,count:min(count,(n-1)/2))
        writeString(prefix.map { hexString($0,digits:2) }.joined(),out,n)
    case TYPE_STRING: _ = copyPart(out,n,bytes.assumingMemoryBound(to:CChar.self),size == 0 ? n : size)
    case TYPE_RGB: rgbText(out,n,bytes.loadUnaligned(as:rgbval_t.self))
    case TYPE_GUID: guidText(out,n,bytes.assumingMemoryBound(to:cc_guid.self))
    case TYPE_SIZE: int64Text(out,n,Int64(bytes.loadUnaligned(as:Int.self)),0)
    case TYPE_INT8: intText(out,n,Int32(bytes.load(as:UInt8.self)),0)
    case TYPE_INT16: intText(out,n,Int32(bytes.loadUnaligned(as:Int16.self)),0)
    case TYPE_INT64, TYPE_FILEPOS: int64Text(out,n,bytes.loadUnaligned(as:Int64.self),hex)
    case TYPE_BOOL_BIT, TYPE_BOOLEAN: intText(out,n,Int32(bytes.loadUnaligned(as:bool_t.self)),0)
    case TYPE_FOURCC: _ = fourCCString(out,n,bytes.loadUnaligned(as:UInt32.self))
    case TYPE_DBNO, TYPE_DATETIME, TYPE_INT32: intText(out,n,bytes.loadUnaligned(as:Int32.self),hex)
    case TYPE_INT, TYPE_FIX16:
        let v = bytes.loadUnaligned(as:Int32.self)
        if unit == TUNIT_PERCENT || kind == TYPE_FIX16 {
            var f = cc_fraction(Num:int_fast32_t(v),Den:int_fast32_t(kind == TYPE_FIX16 ? 65536 : PERCENT_ONE))
            fractionText(out,n,&f,kind == TYPE_FIX16 ? 0 : -1,kind == TYPE_FIX16 ? 3 : 1)
        } else { intText(out,n,v,0) }
    case TYPE_FRACTION:
        var f = bytes.loadUnaligned(as:cc_fraction.self)
        if unit == TUNIT_PERCENT { fractionText(out,n,&f,-1,2) }
        else { writeString("\(f.Num):\(f.Den)",out,n) }
    case TYPE_POINT:
        let v = bytes.loadUnaligned(as:cc_point.self)
        writeString("\(v.x),\(v.y)",out,n)
    case TYPE_RECT:
        let v = bytes.loadUnaligned(as:cc_rect.self)
        writeString("\(v.x),\(v.y),\(v.Width),\(v.Height)",out,n)
    case TYPE_NODE: _ = nodeToText(out,n,bytes.loadUnaligned(as:Raw?.self))
    default: break
    }
    return 1
}
private func emitText(_ writer: UnsafeMutablePointer<textwriter>?, _ text: String) {
    text.withCString { _ = textWrite(writer,$0) }
}
@_cdecl("TextWrite")
public func textWrite(_ writer: UnsafeMutablePointer<textwriter>?, _ text: UnsafePointer<CChar>?) -> err_t {
    guard let w = writer?.pointee, let stream = w.Stream, let text else { return -4 }
    let n = strlen(text)
    var used = 0
    return ms_stream_write(stream,text,n,&used)
}
private func label(_ p: UnsafePointer<CChar>?) -> String { p.map(String.init(cString:)) ?? "" }
private func indent(_ depth: Int32) -> String { String(repeating:" ",count:max(0,Int(depth)-1)) }
@_cdecl("TextElementXML")
public func xmlStart(_ context: UnsafeMutablePointer<parsercontext>?, _ p: UnsafeMutablePointer<textwriter>?, _ root: UnsafePointer<CChar>?) {
    guard let p else { return }
    p.pointee.Element = root
    p.pointee.CC = context?.pointee.ToUTF8
    p.pointee.Deep = 1
    p.pointee.HasChild = 0
    p.pointee.SafeFormat = 0
    p.pointee.InsideContent = 0
    emitText(p,"<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<" + label(root))
}
@_cdecl("TextElementBegin")
public func beginText(_ out: UnsafeMutablePointer<textwriter>?, _ parent: UnsafeMutablePointer<textwriter>?, _ name: UnsafePointer<CChar>?) {
    guard let parent, let out else { return }
    if parent.pointee.HasChild == 0 {
        parent.pointee.HasChild = 1
        emitText(parent,parent.pointee.InsideContent != 0 ? ">" : ">\n")
    }
    out.pointee = parent.pointee
    out.pointee.HasChild = 0
    out.pointee.InsideContent = parent.pointee.Deep == 0 ? 1 : 0
    out.pointee.Deep = parent.pointee.InsideContent != 0 ? 0 : parent.pointee.Deep + 2
    out.pointee.Element = name
    emitText(out,indent(parent.pointee.Deep != 0 ? out.pointee.Deep : 0) + "<" + label(name))
}
@_cdecl("TextElementEnd")
public func endText(_ p: UnsafeMutablePointer<textwriter>?) {
    guard let w = p?.pointee else { return }
    let end = "</" + label(w.Element) + ">"
    if w.HasChild != 0 { emitText(p,w.InsideContent != 0 ? end+" " : indent(w.Deep)+end+"\n") }
    else { emitText(p,(w.SafeFormat != 0 ? ">"+end : "/>") + (w.InsideContent == 0 ? "\n" : "")) }
}
@_cdecl("TextElementAppendData")
public func appendText(_ p: UnsafeMutablePointer<textwriter>?, _ value: UnsafePointer<CChar>?) {
    guard let p else { return }
    let text = label(value)
    if p.pointee.Deep == 1 && text == " " { return }
    if p.pointee.HasChild != 0 { emitText(p,text) }
    else { emitText(p,">"+text); p.pointee.HasChild = 1; p.pointee.Deep = 0 }
}
@_cdecl("TextElementEndData")
public func endTextWithData(_ p: UnsafeMutablePointer<textwriter>?, _ value: UnsafePointer<CChar>?) {
    guard let w = p?.pointee else { return }
    let text = label(value), end = "</" + label(w.Element) + ">\n"
    emitText(p,w.HasChild != 0 ? text+indent(w.Deep)+end : ">"+text+end)
}
@_cdecl("TextAttribEx")
public func attributeSized(_ p: UnsafeMutablePointer<textwriter>?, _ name: UnsafePointer<CChar>?, _ bytes: ConstRaw?, _ size: Int, _ flags: dataflags) {
    var value = [CChar](repeating:0,count:Int(MS_MAX_DATA)+64)
    guard describeData(&value,value.count,bytes,size,flags) != 0 else { return }
    var text = value.withUnsafeBufferPointer { label($0.baseAddress) }
    if flags & dataflags(TYPE_MASK) == dataflags(TYPE_STRING) {
        text = text.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"\"",with:"&quot;")
            .replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")
    }
    emitText(p," " + label(name) + "=\"" + text + "\"")
}
@_cdecl("TextAttrib")
public func attribute(_ p: UnsafeMutablePointer<textwriter>?, _ name: UnsafePointer<CChar>?, _ bytes: ConstRaw?, _ flags: dataflags) {
    attributeSized(p,name,bytes,0,flags)
}
