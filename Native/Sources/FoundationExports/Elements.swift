import Foundation
import FoundationABI
import Matroska2

@_cdecl("EBML_Init")
public func initEBML(_ ptr: Raw?) -> err_t {
    guard let ptr else { return -4 }
    _ = "libebml2 v0.21.3".withCString { setData(ptr,0x400,datatype(TYPE_STRING),$0) }
    return 0
}
@_cdecl("MATROSKA_Init")
public func initMatroska(_ ptr: Raw?) -> err_t {
    guard initEBML(ptr) == 0 else { return -4 }
    ms_init_semantics()
    _ = "libmatroska2 v0.22.3".withCString { setData(ptr,0x402,datatype(TYPE_STRING),$0) }
    return 0
}
func element(_ ptr: Raw?) -> UnsafeMutablePointer<ebml_element>? { ptr?.assumingMemoryBound(to: ebml_element.self) }
func context(_ ptr: ConstRaw?) -> UnsafePointer<ebml_context>? { ptr?.assumingMemoryBound(to: ebml_element.self).pointee.Context }
@_cdecl("EBML_ElementCreate")
public func createElement(_ any: ConstRaw?, _ ctx: UnsafePointer<ebml_context>?, _ defaults: bool_t, _ profile: Int32) -> Raw? {
    guard let ctx, let ptr = nodeCreate(any,ctx.pointee.Class), let e = element(ptr) else { return nil }
    e.pointee.Context = ctx
    e.pointee.DataSize = -1
    e.pointee.ElementPosition = -1
    e.pointee.EndPosition = -1
    e.pointee.SizePosition = -1
    e.pointee.DefaultSize = -1
    e.pointee.bNeedDataSizeUpdate = 1
    switch nativeKind(ptr) {
    case .integer, .uinteger: e.pointee.DefaultSize = 1
    case .float: e.pointee.DefaultSize = 4
    case .date: e.pointee.DefaultSize = 8
    case .master where defaults != 0: addMandatory(ptr, defaults, profile); markChanged(ptr)
    default: break
    }
    if defaults != 0 && ctx.pointee.HasDefault != 0 {
        let val = ctx.pointee.DefaultValue
        switch nativeKind(ptr) {
        case .string, .utf8: _ = setString(ptr, UnsafePointer<CChar>(bitPattern: val))
        case .float: setFloat(ptr, Double(val))
        case .integer, .uinteger, .date: setInteger(ptr, Int64(val))
        default: break
        }
    }
    return ptr
}
@_cdecl("EBML_ElementGetClassName")
public func className(_ ptr: ConstRaw?) -> UnsafePointer<CChar>? { context(ptr)?.pointee.ElementName }
@_cdecl("EBML_ElementGetName")
public func elementName(_ ptr: ConstRaw?, _ out: UnsafeMutablePointer<CChar>?, _ count: Int) {
    _ = copyString(out,count,className(ptr))
}
@_cdecl("EBML_ElementClassID")
public func classID(_ ptr: ConstRaw?) -> UInt32 { context(ptr)?.pointee.Id ?? 0 }
@_cdecl("EBML_ElementContext")
public func elementContext(_ ptr: ConstRaw?) -> UnsafePointer<ebml_context>? { context(ptr) }
@_cdecl("EBML_ElementIsType")
public func elementIsType(_ ptr: ConstRaw?, _ ctx: UnsafePointer<ebml_context>?) -> bool_t {
    ptr != nil && ctx != nil && classID(ptr) == ctx?.pointee.Id ? 1 : 0
}
@_cdecl("EBML_ElementIsDummy")
public func isDummy(_ ptr: ConstRaw?) -> bool_t { ms_class(ptr) == EBML_getContextDummy().pointee.Class ? 1 : 0 }
@_cdecl("EBML_ElementSetInfiniteSize")
public func infiniteSize(_ ptr: Raw?, _ infinite: bool_t) { storage(ptr)?.infinite = infinite != 0 }
@_cdecl("EBML_ElementIsFiniteSize")
public func finiteSize(_ ptr: ConstRaw?) -> bool_t { storage(ptr)?.infinite == true ? 0 : 1 }
@_cdecl("EBML_ElementSizeLength")
public func sizeLength(_ ptr: Raw?) -> UInt8 { UInt8(bitPattern: element(ptr)?.pointee.SizeLength ?? 0) }
@_cdecl("EBML_ElementSetSizeLength")
public func setSizeLength(_ ptr: Raw?, _ len: UInt8) { if len <= 8 { element(ptr)?.pointee.SizeLength = Int8(len) } }
@_cdecl("EBML_ElementPosition")
public func position(_ ptr: Raw?) -> filepos_t { element(ptr)?.pointee.ElementPosition ?? -1 }
@_cdecl("EBML_ElementPositionEnd")
public func endPosition(_ ptr: Raw?) -> filepos_t { element(ptr)?.pointee.EndPosition ?? -1 }
@_cdecl("EBML_ElementPositionData")
public func dataPosition(_ ptr: Raw?) -> filepos_t {
    guard let e = element(ptr), e.pointee.SizePosition >= 0 else { return -1 }
    if finiteSize(ptr) == 0 { return sizeLength(ptr) == 0 ? -1 : e.pointee.SizePosition + filepos_t(sizeLength(ptr)) }
    return e.pointee.SizePosition + filepos_t(sizeWidth(e.pointee.DataSize,sizeLength(ptr),1))
}
@_cdecl("EBML_IntegerValue")
public func integer(_ ptr: ConstRaw?) -> Int64 { ptr?.assumingMemoryBound(to: ebml_integer.self).pointee.Value ?? 0 }
@_cdecl("EBML_IntegerSetValue")
public func setInteger(_ ptr: Raw?, _ val: Int64) {
    ptr?.assumingMemoryBound(to: ebml_integer.self).pointee.Value = val
    markChanged(ptr)
}
func markChanged(_ ptr: Raw?) {
    element(ptr)?.pointee.bValueIsSet = 1
    element(ptr)?.pointee.bNeedDataSizeUpdate = 1
}
@_cdecl("EBML_FloatValue")
public func floatValue(_ ptr: ConstRaw?) -> Double { ptr?.assumingMemoryBound(to: ebml_float.self).pointee.Value ?? 0 }
@_cdecl("EBML_FloatSetValue")
public func setFloat(_ ptr: Raw?, _ value: Double) {
    ptr?.assumingMemoryBound(to: ebml_float.self).pointee.Value = value
    markChanged(ptr)
}
@_cdecl("EBML_StringSetValue")
public func setString(_ ptr: Raw?, _ value: UnsafePointer<CChar>?) -> err_t {
    guard let ptr, let s = storage(ptr), let value else { return -4 }
    guard let owned = strdup(value) else { return -2 }
    free(s.value)
    s.value = Raw(owned)
    ptr.assumingMemoryBound(to: ebml_string.self).pointee.Buffer = UnsafePointer(owned)
    markChanged(ptr)
    return 0
}
@_cdecl("EBML_UniStringSetValue")
public func setUnicode(_ ptr: Raw?, _ value: UnsafePointer<CChar>?) -> err_t { setString(ptr,value) }
@_cdecl("EBML_StringGet")
public func getText(_ ptr: ConstRaw?, _ out: UnsafeMutablePointer<CChar>?, _ count: Int) {
    _ = copyString(out,count,ptr?.assumingMemoryBound(to: ebml_string.self).pointee.Buffer)
}
@_cdecl("EBML_BinarySetData")
public func setBinary(_ ptr: Raw?, _ data: ConstRaw?, _ count: Int) -> err_t {
    guard let ptr, let s = storage(ptr), count >= 0, count == 0 || data != nil else { return -4 }
    let buffer = malloc(max(count,1))
    guard let buffer else { return -2 }
    if let data { memcpy(buffer,data,count) }
    free(s.value)
    s.value = buffer
    let binary = ptr.assumingMemoryBound(to: ebml_binary.self)
    binary.pointee.Data._Begin = buffer.assumingMemoryBound(to: CChar.self)
    binary.pointee.Data._Used = count
    binary.pointee.Base.DataSize = filepos_t(count)
    markChanged(ptr)
    return 0
}
@_cdecl("EBML_BinaryGetData")
public func getBinary(_ ptr: ConstRaw?) -> ConstRaw? { storage(ptr)?.value.map(ConstRaw.init) }
@_cdecl("EBML_DateTime")
public func dateTime(_ ptr: ConstRaw?) -> datetime_t { datetime_t(truncatingIfNeeded: integer(ptr) / 1_000_000_000) }
@_cdecl("EBML_DateSetDateTime")
public func setDate(_ ptr: Raw?, _ date: datetime_t) -> err_t {
    guard date != 0 else { return -4 }
    let (ns, overflow) = Int64(date).multipliedReportingOverflow(by: 1_000_000_000)
    guard !overflow else { return -4 }
    setInteger(ptr, ns)
    return 0
}
@_cdecl("EBML_MasterAppend")
public func appendChild(_ ptr: Raw?, _ item: Raw?) -> err_t {
    let result = setParent(item,ptr,nil)
    if result == 0 { markChanged(ptr) }
    return result
}
@_cdecl("EBML_MasterAddElt")
public func addChild(_ ptr: Raw?, _ ctx: UnsafePointer<ebml_context>?, _ defaults: bool_t, _ profile: Int32) -> Raw? {
    guard let child = createElement(ptr,ctx,defaults,profile) else { return nil }
    if appendChild(ptr,child) == 0 { return child }
    releaseNode(child)
    return nil
}
@_cdecl("EBML_MasterFindFirstElt")
public func firstChild(_ ptr: Raw?, _ ctx: UnsafePointer<ebml_context>?, _ create: bool_t, _ defaults: bool_t, _ profile: Int32) -> Raw? {
    var current = element(ptr)?.pointee.Base.Children
    while let child = current {
        if elementIsType(child,ctx) != 0 { return Raw(child) }
        current = child.pointee.Next
    }
    return create == 0 ? nil : addChild(ptr,ctx,defaults,profile)
}
@_cdecl("EBML_MasterFindNextElt")
public func nextChild(_ ptr: Raw?, _ current: Raw?, _ create: bool_t, _ defaults: bool_t, _ profile: Int32) -> Raw? {
    var next = element(current)?.pointee.Base.Next
    let ctx = context(current)
    while let n = next {
        if elementIsType(n,ctx) != 0 { return Raw(n) }
        next = n.pointee.Next
    }
    return create == 0 ? nil : addChild(ptr,ctx,defaults,profile)
}
@_cdecl("EBML_MasterCount")
public func masterCount(_ ptr: Raw?) -> Int {
    var child = element(ptr)?.pointee.Base.Children, n = 0
    while let p = child { n += 1; child = p.pointee.Next }
    return n
}
@_cdecl("EBML_MasterClear")
public func clearMaster(_ ptr: Raw?) {
    while let child = element(ptr)?.pointee.Base.Children { _ = setParent(Raw(child),nil,nil) }
}
@_cdecl("EBML_MasterErase")
public func eraseMaster(_ ptr: Raw?) {
    while let child = element(ptr)?.pointee.Base.Children {
        _ = setParent(Raw(child),nil,nil)
        releaseNode(Raw(child))
    }
}
@_cdecl("MATROSKA_SegmentInfoTimestampScale")
public func segmentScale(_ ptr: Raw?) -> Int64 {
    firstChild(ptr,MATROSKA_getContextTimestampScale(),0,0,0).map { integer($0) } ?? 1_000_000
}
@_cdecl("MATROSKA_TrackTimestampScale")
public func trackScale(_ ptr: Raw?) -> Double {
    firstChild(ptr,MATROSKA_getContextTrackTimestampScale(),0,0,0).map { floatValue($0) } ?? 1
}
