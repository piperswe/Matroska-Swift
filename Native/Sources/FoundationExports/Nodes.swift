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
func storage(_ p: ConstRaw?) -> NodeStorage? {
    guard let ptr = p?.assumingMemoryBound(to: node.self).pointee.Data else { return nil }
    return Unmanaged<NodeStorage>.fromOpaque(Raw(ptr)).takeUnretainedValue()
}
private func initialize(_ raw: Raw, context: UnsafeMutablePointer<nodecontext>, kind: UInt32) {
    let n = raw.assumingMemoryBound(to: node.self)
    ms_init_node(n, context, kind)
    let state = NodeStorage()
    state.pointer = raw
    n.pointee.Data = Unmanaged.passRetained(state).toOpaque().assumingMemoryBound(to: nodedata.self)
}
private func dispose(_ raw: Raw) {
    let n = raw.assumingMemoryBound(to: node.self)
    if let data = n.pointee.Data { Unmanaged<NodeStorage>.fromOpaque(Raw(data)).release() }
    ms_done_node(n)
}

@_cdecl("NodeContext_Init")
public func contextInit(_ ptr: Raw?, _ custom: ConstRaw?, _ heap: ConstRaw?, _ constHeap: ConstRaw?) {
    guard let ptr else { return }
    memset(ptr, 0, MemoryLayout<nodecontext>.size)
    let ctx = ptr.assumingMemoryBound(to: nodecontext.self)
    initialize(ptr, context: ctx, kind: ms_context_class())
    ctx.pointee.NodeHeap = heap?.assumingMemoryBound(to: cc_memheap.self) ?? MemHeap_GetDefault()
    ctx.pointee.NodeConstHeap = constHeap?.assumingMemoryBound(to: cc_memheap.self) ?? ctx.pointee.NodeHeap
}
@_cdecl("NodeContext_Done")
public func contextDone(_ ptr: Raw?) {
    if let ptr { dispose(ptr); memset(ptr, 0, MemoryLayout<nodecontext>.size) }
}
@_cdecl("ParserContext_Init")
public func parserInit(_ ptr: Raw?, _ custom: ConstRaw?, _ heap: ConstRaw?, _ constHeap: ConstRaw?) {
    guard let ptr else { return }
    memset(ptr, 0, MemoryLayout<parsercontext>.size)
    contextInit(ptr, custom, heap, constHeap)
    let ctx = ptr.assumingMemoryBound(to: parsercontext.self)
    tableInit(&ctx.pointee.StrTab,ctx.pointee.Base.NodeConstHeap,5120)
}
@_cdecl("ParserContext_Done")
public func parserDone(_ ptr: Raw?) {
    if let ctx = ptr?.assumingMemoryBound(to: parsercontext.self) { tableDone(&ctx.pointee.StrTab) }
    contextDone(ptr)
}

@_cdecl("NodeCreate")
public func nodeCreate(_ any: ConstRaw?, _ kind: UInt32) -> Raw? {
    guard let ctx = ms_context(any) else { return nil }
    let size = ms_class_size(kind)
    guard size > 0, let raw = calloc(1, size) else { return nil }
    initialize(raw, context: ctx, kind: kind)
    if ms_is_part(kind, UInt32(MS_STREAM)) != 0 { storage(raw)?.streamState = NativeStream() }
    return raw
}
@_cdecl("Node_AddRef")
public func addRef(_ raw: Raw?) { raw?.assumingMemoryBound(to: node.self).pointee.RefCount += 1 }

@_cdecl("NodeDelete")
public func nodeDelete(_ raw: Raw?) { releaseNode(raw) }

@_cdecl("Node_Release")
public func releaseNode(_ raw: Raw?) {
    guard let raw else { return }
    let tree = raw.assumingMemoryBound(to: nodetree.self)
    tree.pointee.Base.RefCount -= 1
    if tree.pointee.Base.RefCount != 0 { return }
    if isPart(raw, UInt32(MS_STREAM)) != 0 { dispose(raw); free(raw); return }
    _ = setParent(raw, nil, nil)
    while let child = tree.pointee.Children {
        _ = setParent(Raw(child), nil, nil)
        releaseNode(Raw(child))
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
    free(raw)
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
public func isPart(_ ptr: ConstRaw?, _ kind: UInt32) -> bool_t { ms_is_part(ms_class(ptr), kind) }

@_cdecl("ms_set")
public func setProperty(_ ptr: Raw?, _ id: dataid, _ value: ConstRaw?, _ count: Int) -> err_t {
    guard let object = storage(ptr), count >= 0 else { return -4 }
    if let stream = object.streamState, let result = stream.set(id, value, count) { return result }
    let type = object.properties[id]?.type ?? 0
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
    guard let property = storage(ptr)?.properties[id] else { return -12 }
    guard count >= property.count, let out else { return -1 }
    memcpy(out, property.bytes, property.count)
    return 0
}
@_cdecl("ms_set_data")
public func setData(_ ptr: Raw?, _ id: dataid, _ type: datatype, _ value: ConstRaw?) -> Raw? {
    guard let object = storage(ptr) else { return nil }
    let count = type == TYPE_STRING ? value.map { strlen($0.assumingMemoryBound(to: CChar.self)) + 1 } ?? 0 : NodeTypeSize(type)
    return replaceProperty(object, id, type, value, count)
}
@_cdecl("Node_AddData")
public func addData(_ ptr: Raw?, _ id: dataid, _ type: datatype, _ value: ConstRaw?) -> Raw? { setData(ptr, id, type, value) }
@_cdecl("Node_GetData")
public func getData(_ ptr: ConstRaw?, _ id: dataid, _ type: datatype) -> Raw? {
    guard let field = storage(ptr)?.properties[id], field.type == type else { return nil }
    return field.bytes
}
@_cdecl("Node_GetDataStr")
public func getString(_ ptr: ConstRaw?, _ id: dataid) -> UnsafePointer<CChar>? {
    getData(ptr,id,datatype(TYPE_STRING)).map { UnsafePointer($0.assumingMemoryBound(to: CChar.self)) }
}
@_cdecl("Node_RemoveData")
public func removeData(_ ptr: Raw?, _ id: dataid, _ type: datatype) {
    if getData(ptr,id,type) != nil { _ = setData(ptr,id,type,nil) }
}
