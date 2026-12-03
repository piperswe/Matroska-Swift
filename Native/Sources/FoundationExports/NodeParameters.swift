import Foundation
import FoundationABI

typealias GetField = @convention(c) (Raw?, dataid, Raw?, Int) -> err_t
typealias SetField = @convention(c) (Raw?, dataid, ConstRaw?, Int) -> err_t

func constructFields(_ raw: Raw, _ cls: NativeClass) -> err_t {
    for c in cls.hierarchy {
        for row in c.rows where Int32(row.Meta) & META_MODE_MASK == META_MODE_CONST { copyConstant(row,into:raw,size:cls.size) }
        if let initRow = c.rows.first(where: { $0.Meta == META_CLASS_CREATE }), initRow.Data != 0 {
            let err = unsafeBitCast(initRow.Data,to:ClassHook.self)(raw)
            if err != 0 { return err }
        }
        storage(raw)?.createdClasses.append(c)
    }
    return 0
}
func destroyFields(_ p: Raw) {
    guard let s = storage(p), let cls = s.nativeClass else { return }
    for c in s.createdClasses.reversed() {
        if let row = c.rows.first(where: { $0.Meta == META_CLASS_DELETE }), row.Data != 0 {
            unsafeBitCast(row.Data,to:DeleteHook.self)(p)
        }
        for row in c.rows where Int32(row.Meta) & META_MODE_MASK == META_MODE_DATA {
            let type = Int32(row.Meta) & TYPE_MASK
            guard let location = fieldAddress(p,cls,row,NodeTypeSize(datatype(type))) else { continue }
            if type == TYPE_ARRAY { arrayClear(location.assumingMemoryBound(to:array.self)) }
            if type == TYPE_NODE_REF { releaseNode(location.loadUnaligned(as:Raw?.self)) }
        }
    }
    s.createdClasses.removeAll()
}
private func fieldAddress(_ p: Raw, _ cls: NativeClass, _ field: nodemeta, _ n: Int) -> Raw? {
    guard let offset = Int(exactly:field.Data), offset >= MemoryLayout<node>.size,
          n >= 0, n <= cls.size, offset <= cls.size-n else { return nil }
    return p+offset
}
@_cdecl("Node_MaxDataSize")
public func maximumSize(_ p: Raw?, _ id: dataid, _ flags: dataflags, _ query: Int32) -> Int {
    let t = flags & dataflags(TYPE_MASK)
    let fallback = NodeTypeSize(datatype(t))
    if fallback == Int(MS_MAX_DATA) && t != TYPE_STRING, let cls = storage(p)?.nativeClass {
        let size = metaValue(cls.ptr,id,datameta(META_PARAM_SIZE))
        if size > 0 { return Int(clamping:size) }
    }
    return fallback
}
@_cdecl("Node_DataSize")
public func nodeDataSize(_ p: Raw?, _ id: dataid, _ type: datatype, _ data: ConstRaw?, _ query: Int32) -> Int {
    guard let data else { return 0 }
    switch Int32(truncatingIfNeeded:type) {
    case TYPE_STRING, TYPE_EXPRSTRING, TYPE_EXPRPARAM: return textBytes(data.assumingMemoryBound(to:CChar.self))
    case TYPE_EXPR: return ms_context(p)?.pointee.ExprSize?(OpaquePointer(data)) ?? 0
    default: return maximumSize(p,id,dataflags(type),query)
    }
}
func getDefinedField(_ p: Raw?, _ id: dataid, _ out: Raw?, _ n: Int) -> err_t? {
    guard let p, let cls = storage(p)?.nativeClass else { return nil }
    let callback = metaValue(cls.ptr,id,datameta(META_PARAM_GET))
    if callback != 0 { return unsafeBitCast(callback,to:GetField.self)(p,id,out,n) }
    guard let field = cls.field(id) else { return nil }
    let t = datatype(field.Meta & 63)
    if field.Data == UInt.max { return readNodeData(p,id,t,out,n) }
    let len = t == TYPE_STRING ? Int(clamping:metaValue(cls.ptr,id,datameta(META_PARAM_SIZE))) : maximumSize(p,id,dataflags(t),META_PARAM_GET)
    guard let ptr = fieldAddress(p,cls,field,len), let out, n > 0 else { return -4 }
    if t == TYPE_STRING { _ = copyPart(out.assumingMemoryBound(to:CChar.self),n,ptr.assumingMemoryBound(to:CChar.self),len); return 0 }
    guard n >= len else { return -4 }
    if t == TYPE_ARRAY { return arrayCopy(out.assumingMemoryBound(to:array.self),ptr.assumingMemoryBound(to:array.self)) == 0 ? -2 : 0 }
    memcpy(out,ptr,len)
    return 0
}
func setDefinedField(_ p: Raw?, _ id: dataid, _ value: ConstRaw?, _ n: Int) -> err_t? {
    guard let p, let cls = storage(p)?.nativeClass else { return nil }
    let hook = metaValue(cls.ptr,id,datameta(META_PARAM_SET))
    if hook != 0 { return unsafeBitCast(hook,to:SetField.self)(p,id,value,n) }
    let event = metaValue(cls.ptr,id,datameta(META_PARAM_EVENT))
    if event != 0 { return unsafeBitCast(event,to:nodeupdatefunc.self)(p,id) }
    guard let field = cls.field(id) else { return nil }
    let type = datatype(field.Meta & 63), flags = Int32(truncatingIfNeeded:metaValue(cls.ptr,id,datameta(META_PARAM_DATA_FLAGS)))
    guard flags & DFLAG_RDONLY == 0 else { return -5 }
    let len = type == TYPE_STRING ? Int(clamping:metaValue(cls.ptr,id,datameta(META_PARAM_SIZE))) : maximumSize(p,id,dataflags(type),META_PARAM_SET)
    if field.Data == UInt.max {
        if let value {
            let count = type == TYPE_STRING ? min(n,strnlen(value.assumingMemoryBound(to:CChar.self),n)+1) : len
            guard count <= n else { return -4 }
            if type == TYPE_STRING && count > 0 && value.load(fromByteOffset:count-1,as:UInt8.self) != 0 { return -4 }
        }
        _ = setData(p,id,type,value)
    } else {
        guard let ptr = fieldAddress(p,cls,field,len) else { return -4 }
        if type == TYPE_STRING {
            _ = copyPart(ptr.assumingMemoryBound(to:CChar.self),len,value?.assumingMemoryBound(to:CChar.self),n)
        } else if type == TYPE_ARRAY {
            guard let value, n >= len, arrayCopy(ptr.assumingMemoryBound(to:array.self),value.assumingMemoryBound(to:array.self)) != 0 else { return -4 }
        } else {
            guard value == nil || n >= len else { return -4 }
            if flags & DFLAG_CMP != 0, equalNodeData(p,id,dataflags(type),ptr,value) != 0 { return 0 }
            let old = type == TYPE_NODE_REF ? ptr.loadUnaligned(as:Raw?.self) : nil
            if type == TYPE_NODE_REF { addRef(value?.loadUnaligned(as:Raw?.self)) }
            if let value { memmove(ptr,value,len) } else { memset(ptr,0,len) }
            if let old { releaseNode(old) }
        }
    }
    let update = metaValue(cls.ptr,id,datameta(META_PARAM_DATA_UPDATE))
    if flags & DFLAG_NOTIFY != 0 { _ = notifyNode(p,id) }
    return update == 0 ? 0 : unsafeBitCast(update,to:nodeupdatefunc.self)(p,id)
}
@_cdecl("Node_ReadData")
public func readNodeData(_ p: Raw?, _ id: dataid, _ type: datatype, _ out: Raw?, _ n: Int) -> err_t {
    guard let out, n >= 0 else { return -4 }
    guard let data = getData(p,id,type) else { memset(out,0,n); return 0 }
    if type == TYPE_STRING { _ = copyString(out.assumingMemoryBound(to:CChar.self),n,data.assumingMemoryBound(to:CChar.self)); return 0 }
    guard let size = storage(p)?.dynamicSizes[UInt(bitPattern:data)], size <= n else { return -4 }
    memcpy(out,data,size)
    return 0
}
@_cdecl("Node_GetDataDatetime")
public func getNodeDate(_ p: Raw?, _ id: dataid) -> datetime_t { getData(p,id,datatype(TYPE_DATETIME))?.loadUnaligned(as:datetime_t.self) ?? 0 }
@_cdecl("Node_EqData")
public func equalNodeData(_ p: Raw?, _ id: dataid, _ flags: dataflags, _ a: ConstRaw?, _ b: ConstRaw?) -> bool_t {
    let t = Int32(truncatingIfNeeded:flags) & TYPE_MASK
    if a == b { return 1 }
    if [TYPE_STRING,TYPE_EXPRSTRING,TYPE_EXPRPARAM].contains(t) {
        return strcmp(a?.assumingMemoryBound(to:CChar.self) ?? emptyText(),b?.assumingMemoryBound(to:CChar.self) ?? emptyText()) == 0 ? 1 : 0
    }
    if t == TYPE_ARRAY { return arrayEqual(a?.assumingMemoryBound(to:array.self),b?.assumingMemoryBound(to:array.self)) }
    if t == TYPE_FRACTION, let x = a?.loadUnaligned(as:cc_fraction.self), let y = b?.loadUnaligned(as:cc_fraction.self) {
        if x.Den == 0 || y.Den == 0 { return x.Den == y.Den ? 1 : 0 }
        let left = Int64(x.Num).multipliedFullWidth(by:Int64(y.Den))
        let right = Int64(y.Num).multipliedFullWidth(by:Int64(x.Den))
        return left == right ? 1 : 0
    }
    let count = maximumSize(p,id,flags,META_PARAM_GET)
    if let a, let b { return memcmp(a,b,count) == 0 ? 1 : 0 }
    return UnsafeRawBufferPointer(start:a ?? b,count:count).allSatisfy { $0 == 0 } ? 1 : 0
}
func allDefinitions(_ p: Raw?) -> [datadef] {
    guard let s = storage(p) else { return [] }
    var defs = s.properties.mapValues { dataflags($0.type) }
    for entry in dynamicEntries(p) {
        defs[dataid(truncatingIfNeeded:entry.pointee.Code >> 8)] = dataflags(entry.pointee.Code & 255)
    }
    for cls in s.nativeClass?.hierarchy ?? [] {
        for row in cls.rows where row.Meta == META_PARAM_TYPE { defs[dataid(row.Id)] = dataflags(row.Data) }
    }
    return defs.sorted { $0.key < $1.key }.map { datadef(Id:$0.key,Flags:$0.value) }
}
@_cdecl("NodeDataDef")
public func nodeDefinition(_ p: Raw?, _ id: dataid, _ out: UnsafeMutablePointer<datadef>?) -> bool_t {
    guard let def = allDefinitions(p).first(where: { $0.Id == id }) else { return 0 }
    out?.pointee = def
    return 1
}
@_cdecl("NodeEnumDef")
public func enumDefinitions(_ p: Raw?, _ out: UnsafeMutablePointer<array>?) {
    arrayInit(out,nil)
    allDefinitions(p).withUnsafeBytes { _ = arrayAppend(out,$0.baseAddress,$0.count,0) }
}
@_cdecl("NodeParamName")
public func paramName(_ p: Raw?, _ id: dataid, _ output: UnsafeMutablePointer<CChar>?, _ length: Int) {
    if let cls = storage(p)?.nativeClass, let name = UnsafePointer<CChar>(bitPattern:metaValue(cls.ptr,id,datameta(META_PARAM_NAME))) {
        _ = copyString(output,length,name)
    } else if id > 1 << 24 { _ = fourCCString(output,length,UInt32(truncatingIfNeeded:id)) }
    else { writeString("_" + hexString(id,digits:4).lowercased(),output,length) }
}
@_cdecl("NodeFindDef")
public func findDefinition(_ p: Raw?, _ s: UnsafePointer<CChar>?, _ def: UnsafeMutablePointer<datadef>?) -> bool_t {
    guard let s else { return 0 }
    let id: dataid
    if s[0] == 95, let number = dataid(String(cString:s+1),radix:16) { id = number }
    else {
        var buf = [CChar](repeating:0,count:128)
        for d in allDefinitions(p) {
            paramName(p,d.Id,&buf,buf.count)
            if asciiEqual(s,buf) != 0 { def?.pointee = d; return 1 }
        }
        id = dataid(stringToFourCC(s,0))
    }
    return nodeDefinition(p,id,def)
}
@_cdecl("ms_install_base")
public func installBase(_ table: UnsafeMutablePointer<node_vmt>) {
    table.pointee.Meta = { p,id,meta in
        if let cls = storage(p)?.nativeClass {
            let value = metaValue(cls.ptr,id,meta)
            if value != 0 { return value }
        }
        return meta == META_PARAM_TYPE ? UInt(storage(p)?.properties[id]?.type ?? 0) : 0
    }
    table.pointee.Enum = { p,out in
        arrayInit(out,nil)
        let ids = allDefinitions(p).map(\.Id)
        ids.withUnsafeBytes { _ = arrayAppend(out,$0.baseAddress,$0.count,0) }
    }
    table.pointee.FindParam = { p,s in
        var d = datadef()
        return findDefinition(p,s,&d) != 0 ? d.Id : 0
    }
    table.pointee.UnSet = { p,id,_,_ in
        let type = storage(p)?.properties[id]?.type ?? 0
        removeData(p,id,type)
        return 0
    }
}
