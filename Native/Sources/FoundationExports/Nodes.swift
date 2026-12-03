import Foundation
import FoundationABI
import CoreC

public typealias Raw = UnsafeMutableRawPointer
public typealias ConstRaw = UnsafeRawPointer

final class NodeStorage {
    struct Property {
        let type: datatype
        let bytes: UnsafeMutableRawPointer
        let count: Int
    }
    var dynamicSizes: [UInt:Int] = [:]
    var nativeClass: NativeClass?
    var registry: ClassRegistry?
    var ownsAllocation = false
    var createdClasses: [NativeClass] = []
    var observers: [dataid:[NativeObserver]] = [:]
    var notifying = Set<dataid>()
    var collectors: [NativeCollector] = []
    var encodedFrames: [Data]?
    var pointer: Raw?
    weak var readInfo: NodeStorage?
    weak var writeInfo: NodeStorage?
    weak var readTrack: NodeStorage?
    weak var writeTrack: NodeStorage?
    weak var linkedElement: NodeStorage?
    var properties: [dataid: Property] = [:]
    var value: UnsafeMutableRawPointer?
    var infinite = false
    var streamState: NativeStream?
    deinit {
        for property in properties.values { free(property.bytes) }
        free(value)
    }
}
// C callers own the node layout, including its linked list of dynamic data. Attach Swift
// state separately so stack-constructed nodes and shared class vtables retain that layout.
private final class ManagedNodes: @unchecked Sendable {
    static let shared = ManagedNodes()
    private let lock = NSLock()
    private var states: [UInt:NodeStorage] = [:]
    subscript(_ p: ConstRaw) -> NodeStorage? {
        get { lock.lock(); defer { lock.unlock() }; return states[UInt(bitPattern:p)] }
        set { lock.lock(); defer { lock.unlock() }; states[UInt(bitPattern:p)] = newValue }
    }
}
func storage(_ p: ConstRaw?) -> NodeStorage? { p.flatMap { ManagedNodes.shared[$0] } }
private func initialize(_ raw: Raw, context: UnsafeMutablePointer<nodecontext>, kind: UInt32, descriptor: NativeClass? = nil) {
    let n = raw.assumingMemoryBound(to: node.self)
    if let descriptor { ms_node_header(n,descriptor.vmt,kind) }
    else { ms_init_node(n,context,kind) }
    let state = NodeStorage()
    state.pointer = raw
    state.nativeClass = descriptor
    if descriptor?.derives(UInt32(MS_STREAM)) == true { state.streamState = NativeStream() }
    ManagedNodes.shared[raw] = state
}
private func dispose(_ raw: Raw) {
    let n = raw.assumingMemoryBound(to: node.self)
    let shared = storage(raw)?.nativeClass != nil
    while let data = n.pointee.Data { unlinkData(raw,data,nil) }
    let retained = storage(raw)
    ManagedNodes.shared[raw] = nil
    withExtendedLifetime(retained) {}
    n.pointee.Data = nil
    if shared { n.pointee.VMT = nil }
    else { ms_done_node(n) }
}
@_cdecl("NodeContext_Init")
public func contextInit(_ ptr: Raw?, _ custom: ConstRaw?, _ heap: ConstRaw?, _ constHeap: ConstRaw?) {
    guard let ptr else { return }
    memset(ptr, 0, MemoryLayout<nodecontext>.size)
    let ctx = ptr.assumingMemoryBound(to: nodecontext.self)
    initialize(ptr, context: ctx, kind: ms_context_class())
    ctx.pointee.NodeHeap = heap?.assumingMemoryBound(to: cc_memheap.self) ?? MemHeap_GetDefault()
    ctx.pointee.Base.Found = 1
    ctx.pointee.NodeConstHeap = constHeap?.assumingMemoryBound(to: cc_memheap.self) ?? ctx.pointee.NodeHeap
    let classes = ClassRegistry(ctx)
    storage(ptr)?.registry = classes
    let meta = custom?.assumingMemoryBound(to:nodemeta.self)
    if let meta { registerClass(ptr,meta) }
    let id = meta.map { UInt32(truncatingIfNeeded:$0.pointee.Data) } ?? ms_context_class()
    if let cls = classes.find(id) {
        let n = ptr.assumingMemoryBound(to:node.self)
        ms_done_node(n)
        ms_node_header(n,cls.vmt,id)
        storage(ptr)?.nativeClass = cls
        _ = constructFields(ptr,cls)
    }
    classes.singletons[id] = ptr
    _ = "corec v1.0.0".withCString { setData(ptr,dataid(NODECONTEXT_COREC_VERSION),datatype(TYPE_STRING),$0) }
}
@_cdecl("NodeContext_Done")
public func contextDone(_ ptr: Raw?) {
    if let ptr {
        let classes = storage(ptr)?.registry
        for value in classes?.singletons.values.map({ $0 }) ?? [] where value != ptr { releaseNode(value) }
        classes?.singletons.removeAll()
        destroyFields(ptr)
        dispose(ptr)
        memset(ptr, 0, MemoryLayout<nodecontext>.size)
    }
}
@_cdecl("ParserContext_Init")
public func parserInit(_ ptr: Raw?, _ custom: ConstRaw?, _ heap: ConstRaw?, _ constHeap: ConstRaw?) {
    guard let ptr else { return }
    memset(ptr, 0, MemoryLayout<parsercontext>.size)
    contextInit(ptr, custom, heap, constHeap)
    let ctx = ptr.assumingMemoryBound(to: parsercontext.self)
    ctx.pointee.Base.ExternalStr = { base,kind,id in
        guard let base else { return nil }
        return tableFind(&Raw(base).assumingMemoryBound(to:parsercontext.self).pointee.StrTab,kind,id)
    }
    tableInit(&ctx.pointee.StrTab,ctx.pointee.Base.NodeConstHeap,5120)
    fileInit(ptr)
}
@_cdecl("ParserContext_Done")
public func parserDone(_ ptr: Raw?) {
    if let ctx = ptr?.assumingMemoryBound(to: parsercontext.self) { tableDone(&ctx.pointee.StrTab) }
    contextDone(ptr)
}

@_cdecl("NodeCreate")
public func nodeCreate(_ any: ConstRaw?, _ kind: UInt32) -> Raw? {
    guard let ctx = ms_context(any), let cls = registry(any)?.find(kind), cls.ptr.pointee.State == 1,
          Int32(cls.ptr.pointee.Flags) & CFLAG_ABSTRACT == 0 else { return nil }
    if let existing = registry(any)?.singletons[kind] { addRef(existing); return existing }
    guard let heap = ctx.pointee.NodeHeap, let raw = heap.pointee.Alloc(heap,cls.size) else { return nil }
    memset(raw,0,cls.size)
    initialize(raw,context:ctx,kind:kind,descriptor:cls)
    storage(raw)?.ownsAllocation = true
    guard constructFields(raw,cls) == 0 else { releaseNode(raw); return nil }
    return raw
}
@_cdecl("Node_Constructor")
public func construct(_ any: Raw?, _ raw: Raw?, _ size: Int, _ kind: UInt32) -> err_t {
    guard let raw, let ctx = ms_context(any), let cls = registry(any)?.find(kind), cls.ptr.pointee.State == 1, size == 0 || size >= cls.size else { return -4 }
    memset(raw, 0, size == 0 ? cls.size : size)
    initialize(raw,context:ctx,kind:kind,descriptor:cls)
    let code = constructFields(raw,cls)
    if code != 0 { destroyFields(raw); dispose(raw) }
    else if Int32(cls.ptr.pointee.Flags) & CFLAG_SINGLETON != 0 {
        registry(any)?.singletons[kind] = raw
        addRef(raw)
    }
    return code
}
@_cdecl("Node_AddRef")
public func addRef(_ raw: Raw?) { raw?.assumingMemoryBound(to: node.self).pointee.RefCount += 1 }

@_cdecl("NodeDelete")
public func nodeDelete(_ raw: Raw?) { releaseNode(raw) }

@_cdecl("Node_Release")
public func releaseNode(_ raw: Raw?) {
    guard let raw else { return }
    let node = raw.assumingMemoryBound(to: node.self)
    node.pointee.RefCount -= 1
    if node.pointee.RefCount != 0 { return }
    let cls = storage(raw)?.nativeClass, heap = ms_context(raw)?.pointee.NodeHeap
    let owned = storage(raw)?.ownsAllocation == true
    destruct(raw)
    if owned, let heap, let cls { heap.pointee.Free(heap, raw, cls.size) }
}

@_cdecl("Node_Destructor")
public func destruct(_ raw: Raw?) {
    guard let raw, storage(raw) != nil else { return }
    if let cls = storage(raw)?.nativeClass, let classes = registry(raw), classes.singletons[cls.id] == raw {
        classes.singletons[cls.id] = nil
    }
    _ = notifyNode(raw,dataid(NODE_DELETING))
    destroyFields(raw)
    if isPart(raw,UInt32(MS_TREE)) != 0 {
        let tree = raw.assumingMemoryBound(to: nodetree.self)
        _ = setParent(raw, nil, nil)
        while let child = tree.pointee.Children {
            _ = setParent(Raw(child), nil, nil)
            releaseNode(Raw(child))
        }
    }
    if let b = blockPointer(raw) {
        arrayClear(&b.pointee.Data)
        arrayClear(&b.pointee.SizeList)
        arrayClear(&b.pointee.SizeListIn)
        arrayClear(&b.pointee.Durations)
    }
    if isPart(raw, UInt32(MS_BINARY)) != 0 || ms_class(raw) == EBML_getContextEbmlCrc32().pointee.Class {
        arrayClear(&raw.assumingMemoryBound(to: ebml_binary.self).pointee.Data)
    }
    dispose(raw)
}

@_cdecl("ms_set_parent")
public func setParent(_ raw: Raw?, _ newParent: Raw?, _ before: Raw?) -> err_t {
    guard let node = raw?.assumingMemoryBound(to: nodetree.self) else { return -4 }
    let parent = newParent?.assumingMemoryBound(to: nodetree.self)
    let next = before?.assumingMemoryBound(to: nodetree.self)
    if next == node { return next?.pointee.Parent == parent ? 0 : -4 }
    if let next, next.pointee.Parent != parent { return -4 }
    var ancestor = parent
    while let p = ancestor {
        if p == node { return -4 }
        ancestor = p.pointee.Parent
    }
    if let old = node.pointee.Parent {
        if old.pointee.Children == node { old.pointee.Children = node.pointee.Next }
        else {
            var prev = old.pointee.Children
            while let p = prev, p.pointee.Next != node { prev = p.pointee.Next }
            prev?.pointee.Next = node.pointee.Next
        }
    }
    node.pointee.Parent = parent
    node.pointee.Next = next
    if let parent {
        if parent.pointee.Children == next { parent.pointee.Children = node }
        else {
            var prev = parent.pointee.Children
            while let p = prev, p.pointee.Next != next { prev = p.pointee.Next }
            prev?.pointee.Next = node
        }
    }
    return 0
}
@_cdecl("Node_IsPartOf")
public func isPart(_ ptr: ConstRaw?, _ kind: UInt32) -> bool_t { storage(ptr)?.nativeClass?.derives(kind) == true ? 1 : 0 }

@_cdecl("ms_set")
public func setProperty(_ ptr: Raw?, _ id: dataid, _ value: ConstRaw?, _ count: Int) -> err_t {
    guard let object = storage(ptr), count >= 0 else { return -4 }
    if let stream = object.streamState, let result = stream.set(id, value, count) { return result }
    if let code = setDefinedField(ptr,id,value,count) { return code }
    let type = object.properties[id]?.type ?? datatype(id == dataid(NODE_ID) ? TYPE_STRING : 0)
    return replaceProperty(object, id, type, value, count) == nil && value != nil ? -2 : 0
}
private func replaceProperty(_ object: NodeStorage, _ id: dataid, _ type: datatype, _ value: ConstRaw?, _ count: Int) -> Raw? {
    var new: NodeStorage.Property?
    if let value {
        guard let bytes = malloc(max(1,count)) else { return nil }
        memcpy(bytes, value, count)
        new = .init(type: type, bytes: bytes, count: count)
    }
    if let old = object.properties.updateValueOrRemove(new, forKey: id) { free(old.bytes) }
    return new?.bytes
}
private extension Dictionary {
    mutating func updateValueOrRemove(_ value: Value?, forKey key: Key) -> Value? {
        if let value { return updateValue(value, forKey: key) }
        return removeValue(forKey: key)
    }
}
@_cdecl("ms_get")
public func getProperty(_ ptr: Raw?, _ id: dataid, _ out: Raw?, _ count: Int) -> err_t {
    if let stream = storage(ptr)?.streamState, let result = stream.get(id, out, count) { return result }
    if let code = getDefinedField(ptr,id,out,count) { return code }
    guard let property = storage(ptr)?.properties[id] else {
        if let d = dynamicEntries(ptr).first(where: { $0.pointee.Code >> 8 == id }) {
            return readNodeData(ptr,id,datatype(d.pointee.Code & 255),out,count)
        }
        return -12
    }
    guard count >= property.count, let out else { return -1 }
    memcpy(out, property.bytes, property.count)
    return 0
}
@_cdecl("ms_set_data")
public func setData(_ ptr: Raw?, _ id: dataid, _ type: datatype, _ value: ConstRaw?) -> Raw? {
    guard let ptr else { return nil }
    let n = nodeDataSize(ptr,id,type,value,META_PARAM_UNSET)
    if let value, n > 0, UnsafeRawBufferPointer(start:value,count:n).contains(where: { $0 != 0 }) {
        if let existing = getData(ptr,id,type), NodeTypeSize(type) != Int(MS_MAX_DATA) {
            memmove(existing,value,n)
            return existing
        }
        let old = dynamicEntries(ptr).first { $0.pointee.Code == codeFor(id,type) }
        guard let result = addData(ptr,id,type,value) else { return nil }
        if let old { removeEntry(ptr,old) }
        return result
    }
    removeData(ptr,id,type)
    return nil
}

private func codeFor(_ id: dataid, _ type: datatype) -> Int { Int(truncatingIfNeeded:(id << 8) | dataid(type)) }
func dynamicEntries(_ p: ConstRaw?) -> [UnsafeMutablePointer<nodedata>] {
    var result: [UnsafeMutablePointer<nodedata>] = [], next = p?.assumingMemoryBound(to:node.self).pointee.Data
    while let item = next { result.append(item); next = item.pointee.Next }
    return result
}
@_cdecl("Node_AddData")
public func addData(_ ptr: Raw?, _ id: dataid, _ type: datatype, _ value: ConstRaw?) -> Raw? {
    guard let ptr, let value, let state = storage(ptr) else { return nil }
    let n = nodeDataSize(ptr,id,type,value,META_PARAM_UNSET), overhead = MemoryLayout<nodedata>.stride
    guard n > 0, n <= Int.max-overhead, let allocation = nodeAllocate(ptr,n + overhead) else { return nil }
    let entry = allocation.assumingMemoryBound(to:nodedata.self), node = ptr.assumingMemoryBound(to:FoundationABI.node.self)
    let data = allocation + overhead
    memcpy(data,value,n)
    entry.pointee.Code = codeFor(id,type)
    entry.pointee.Next = node.pointee.Data
    node.pointee.Data = entry
    state.dynamicSizes[UInt(bitPattern:data)] = n
    return data
}
@_cdecl("Node_GetData")
public func getData(_ p: ConstRaw?, _ id: dataid, _ type: datatype) -> Raw? {
    let entry = dynamicEntries(p).first { $0.pointee.Code == codeFor(id,type) }
    return entry.map { Raw($0+1) }
}
@_cdecl("Node_GetDataStr")
public func getString(_ p: ConstRaw?, _ id: dataid) -> UnsafePointer<CChar>? {
    getData(p,id,datatype(TYPE_STRING)).map { UnsafePointer($0.assumingMemoryBound(to:CChar.self)) } ?? emptyText()
}
private func unlinkData(_ p: Raw, _ d: UnsafeMutablePointer<nodedata>, _ previous: UnsafeMutablePointer<nodedata>?) {
    if let previous { previous.pointee.Next = d.pointee.Next }
    else { p.assumingMemoryBound(to:node.self).pointee.Data = d.pointee.Next }
    let n = storage(p)?.dynamicSizes.removeValue(forKey:UInt(bitPattern:d+1)) ?? 0
    nodeFree(p,Raw(d),MemoryLayout<nodedata>.stride+n)
}
private func removeEntry(_ p: Raw, _ d: UnsafeMutablePointer<nodedata>) {
    var previous: UnsafeMutablePointer<nodedata>?
    for entry in dynamicEntries(p) {
        if entry == d { unlinkData(p,d,previous); return }
        previous = entry
    }
}
@_cdecl("Node_RemoveData")
public func removeData(_ p: Raw?, _ id: dataid, _ type: datatype) {
    if let p, let d = dynamicEntries(p).first(where: { $0.pointee.Code == codeFor(id,type) }) { removeEntry(p,d) }
}
