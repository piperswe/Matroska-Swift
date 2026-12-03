import Foundation
import FoundationABI

struct NativeObserver {
    let function: notifyproc
    let cookie: Raw?
}
struct NativeCollector {
    let function: memcollect
    let cookie: Raw?
}
@_cdecl("Node_Notify")
public func notifyNode(_ p: Raw?, _ id: dataid) -> bool_t {
    guard let p, let s = storage(p), let list = s.observers[id], !list.isEmpty, s.notifying.insert(id).inserted else { return 0 }
    defer { s.notifying.remove(id) }
    var event = nodeevt(Node:p.assumingMemoryBound(to:node.self),Id:id)
    if id != NODE_DELETING { addRef(p) }
    defer { if id != NODE_DELETING { releaseNode(p) } }
    for item in list.reversed() {
        let address = unsafeBitCast(item.function,to:UInt.self)
        if s.observers[id]?.contains(where: { unsafeBitCast($0.function,to:UInt.self) == address && $0.cookie == item.cookie }) == true {
            _ = item.function(item.cookie,&event)
        }
    }
    return 1
}
@_cdecl("Node_AddNotify")
public func addNotify(_ p: Raw?, _ id: dataid, _ fn: notifyproc?, _ cookie: Raw?) {
    if let fn { storage(p)?.observers[id,default:[]].append(.init(function:fn,cookie:cookie)) }
}
@_cdecl("Node_AddNotify_Update")
public func addNotifyAndCall(_ p: Raw?, _ id: dataid, _ fn: notifyproc?, _ cookie: Raw?) {
    addNotify(p,id,fn,cookie)
    var event = nodeevt(Node:p?.assumingMemoryBound(to:node.self),Id:id)
    _ = fn?(cookie,&event)
}
@_cdecl("Node_RemoveNotify")
public func removeNotify(_ p: Raw?, _ id: dataid, _ fn: notifyproc?, _ cookie: Raw?) {
    guard let s = storage(p), let fn else { return }
    if let i = s.observers[id]?.lastIndex(where: { $0.cookie == cookie && unsafeBitCast($0.function,to:UInt.self) == unsafeBitCast(fn,to:UInt.self) }) {
        s.observers[id]?.remove(at:i)
    }
}
@_cdecl("NodeHeap_Alloc")
public func nodeAllocate(_ p: ConstRaw?, _ n: Int) -> Raw? {
    guard n >= 0, let heap = ms_context(p)?.pointee.NodeHeap else { return nil }
    return heap.pointee.Alloc(heap,n)
}
@_cdecl("NodeHeap_Free")
public func nodeFree(_ p: ConstRaw?, _ ptr: Raw?, _ n: Int) {
    if let heap = ms_context(p)?.pointee.NodeHeap { heap.pointee.Free(heap,ptr,n) }
}
@_cdecl("Mem_AddCollector")
public func addCollector(_ p: Raw?, _ fn: memcollect?, _ cookie: Raw?) {
    if let ctx = ms_context(p), let fn { storage(ctx)?.collectors.append(.init(function:fn,cookie:cookie)) }
}
@_cdecl("Mem_RemoveCollector")
public func removeCollector(_ p: Raw?, _ fn: memcollect?, _ cookie: Raw?) {
    guard let ctx = ms_context(p), let s = storage(ctx), let fn else { return }
    if let i = s.collectors.firstIndex(where: { $0.cookie == cookie && unsafeBitCast($0.function,to:UInt.self) == unsafeBitCast(fn,to:UInt.self) }) { s.collectors.remove(at:i) }
}
@_cdecl("NodeContext_Cleanup")
public func cleanup(_ ctx: UnsafeMutablePointer<nodecontext>?, _ force: bool_t) -> bool_t {
    guard let ctx, let unload = ctx.pointee.FreeModule else { return 0 }
    var module = ctx.pointee.Base.Next, changed: bool_t = 0
    while let m = module {
        module = m.pointee.Next
        if m.pointee.Module != nil && m.pointee.Base.RefCount <= 1 {
            unload(ctx,m)
            changed = 1
        }
    }
    return changed
}
@_cdecl("NodeHibernate")
public func hibernate(_ p: Raw?) -> bool_t {
    guard let ctx = ms_context(p), ctx.pointee.InCollect == 0 else { return 0 }
    ctx.pointee.InCollect = 1
    defer { ctx.pointee.InCollect = 0 }
    var level = Int32(COLLECT_UNUSED)
    while true {
        var next = Int32.max, changed = false
        for c in storage(ctx)?.collectors ?? [] {
            let result = c.function(c.cookie,level)
            if result == COLLECT_FOUND { changed = true }
            if result > level { next = min(next,result) }
        }
        if changed { return 1 }
        if next == .max { return cleanup(ctx,0) }
        level = next
    }
}
@_cdecl("NodeTree_CreateChild")
public func createTreeChild(_ p: Raw?, _ name: UnsafePointer<CChar>?, _ kind: UInt32, _ before: Raw?) -> Raw? {
    guard let p, let item = nodeCreate(p,kind) else { return nil }
    guard isPart(item,UInt32(MS_TREE)) != 0, setParent(item,p,before) == 0 else { releaseNode(item); return nil }
    if let name, name.pointee != 0 { _ = setData(item,dataid(NODE_ID),datatype(TYPE_STRING),name) }
    return item
}
@_cdecl("NodeTree_ChildByClass")
public func treeChildClass(_ p: Raw?, _ kind: UInt32) -> Raw? { nativeChildren(p).first { isPart($0,kind) != 0 } }
@_cdecl("NodeTree_ChildByName")
public func treeChildName(_ p: Raw?, _ name: UnsafePointer<CChar>?, _ kind: UInt32, _ recursive: bool_t) -> Raw? {
    guard let p, let name, name.pointee != 0 else { return nil }
    var pending = [p]
    while let item = pending.popLast() {
        let children = nativeChildren(item)
        if let found = children.first(where: { isPart($0,kind) != 0 && getString($0,dataid(NODE_ID)).map { asciiEqual($0,name) != 0 } == true }) { return found }
        if recursive != 0 { pending.append(contentsOf:children.reversed()) }
    }
    return nil
}
@_cdecl("NodeTree_DetachAndRelease")
public func detachRelease(_ p: Raw?) -> Raw? {
    let next = p?.assumingMemoryBound(to:nodetree.self).pointee.Next.map(Raw.init)
    _ = setParent(p,nil,nil)
    releaseNode(p)
    return next
}
@_cdecl("NodeTree_MoveBefore")
public func moveBefore(_ p: Raw?, _ before: Raw?) {
    if let parent = p?.assumingMemoryBound(to:nodetree.self).pointee.Parent { _ = setParent(p,Raw(parent),before) }
}
@_cdecl("NodeTree_Clear")
public func clearTree(_ p: Raw?) {
    while let c = p?.assumingMemoryBound(to:nodetree.self).pointee.Children { _ = detachRelease(Raw(c)) }
    _ = setParent(p,nil,nil)
}
@_cdecl("ms_install_tree")
public func installTree(_ t: UnsafeMutablePointer<nodetree_vmt>) {
    t.pointee.AddChild = { p,c,b in setParent(c,p,b) }
    t.pointee.RemoveChild = { _,c in _ = setParent(c,nil,nil) }
    t.pointee.FindChild = { p,s in
        guard let s else { return nil }
        var pending = nativeChildren(p).reversed().map { $0 }
        while let item = pending.popLast() {
            if let name = getData(item,dataid(NODE_ID),datatype(TYPE_STRING)) {
                if asciiEqual(name.assumingMemoryBound(to:CChar.self),s) != 0 { return item.assumingMemoryBound(to:nodetree.self) }
            } else { pending.append(contentsOf:nativeChildren(item).reversed()) }
        }
        return nil
    }
    t.pointee.AddData = { _,_,_ in nil }
}
@_cdecl("Node_Toggle")
public func toggle(_ p: Raw?, _ id: dataid) -> err_t {
    guard let p, let table = p.assumingMemoryBound(to:node.self).pointee.VMT?.assumingMemoryBound(to:node_vmt.self) else { return -4 }
    var flag: bool_t = 0
    _ = table.pointee.Get(p,id,&flag,MemoryLayout<bool_t>.size)
    flag = flag == 0 ? 1 : 0
    return table.pointee.Set(p,id,&flag,MemoryLayout<bool_t>.size)
}
@_cdecl("NodeDup_Replace")
public func replaceDuplicate(_ list: UnsafePointer<array>?, _ p: UnsafeMutablePointer<UnsafeMutablePointer<node>?>?) {
    guard let list, let p, let found = values(list.pointee,as:nodedup.self).first(where: { $0.Orig == p.pointee }) else { return }
    p.pointee = found.Dup
}
@_cdecl("Node_Copy")
public func copyNode(_ dest: Raw?, _ source: Raw?, _ list: UnsafePointer<array>?) {
    guard let dest, let source else { return }
    for def in allDefinitions(source) where def.Flags & dataflags(TFLAG_RDONLY) == 0 {
        let type = datatype(def.Flags & dataflags(TYPE_MASK))
        let count = maximumSize(source,def.Id,def.Flags,META_PARAM_GET)
        guard count > 0, let buffer = calloc(1,count) else { continue }
        defer { free(buffer) }
        guard getProperty(source,def.Id,buffer,count) == 0 else { continue }
        if type == TYPE_NODE || type == TYPE_NODE_REF { replaceDuplicate(list,buffer.assumingMemoryBound(to:UnsafeMutablePointer<node>?.self)) }
        _ = setProperty(dest,def.Id,buffer,nodeDataSize(source,def.Id,type,buffer,META_PARAM_SET))
        if type == TYPE_ARRAY { arrayClear(buffer.assumingMemoryBound(to:array.self)) }
    }
}

private let typeNames: [StaticString?] = ["none","boolean","integer","fraction","string","rectangle","point","rgb","fourcc","filepos","node",nil,"packet",nil,nil,"pointer",nil,nil,"integer_8","integer_16","integer_32","integer_64",nil,"node_ref",nil,"pin","event",nil,"point_16","rect_16",nil,nil,nil,"datetime","db_no","guid","fix_16",nil,nil,nil,nil,"size"]
private let unitNames: [StaticString?] = [nil,"kbyte","second","mhz","xcoord","ycoord","byterate","folder","number","fix16","ip","coord","password","upper","checklist","percent","hex","task"]
private func staticCString(_ table: [StaticString?], _ index: Int) -> UnsafePointer<CChar>? {
    guard table.indices.contains(index), let s = table[index] else { return nil }
    return ConstRaw(s.utf8Start).assumingMemoryBound(to:CChar.self)
}
@_cdecl("NodeContext_TypeName")
public func typeName(_ type: datatype) -> UnsafePointer<CChar>? { staticCString(typeNames,Int(type & datatype(TYPE_MASK))) }
@_cdecl("NodeContext_UnitName")
public func unitName(_ flags: datatype) -> UnsafePointer<CChar>? { staticCString(unitNames,Int((flags & datatype(TUNIT_MASK)) >> TUNIT_SHIFT)) }
@_cdecl("NodeContext_FindDataType")
public func findType(_ s: UnsafePointer<CChar>?, _ format: UnsafePointer<CChar>?) -> dataflags {
    guard let s, let i = typeNames.indices.first(where: { staticCString(typeNames,$0).map { asciiEqual($0,s) != 0 } == true }) else { return 0 }
    let j = unitNames.indices.first { index in
        guard let format, let unit = staticCString(unitNames,index) else { return false }
        return asciiEqual(format,unit) != 0
    } ?? 0
    return dataflags(i | j << Int(TUNIT_SHIFT))
}
