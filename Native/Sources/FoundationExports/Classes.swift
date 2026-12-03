import Foundation
import FoundationABI

public typealias MetaRow = UnsafePointer<nodemeta>
typealias ClassHook = @convention(c) (Raw?) -> err_t
typealias DeleteHook = @convention(c) (Raw?) -> Void
typealias VMTHook = @convention(c) (UInt32, Raw?) -> err_t

func metaValue(_ cls: UnsafePointer<nodeclass>?, _ id: dataid, _ field: datameta) -> UInt {
    var descriptor = cls
    while let c = descriptor {
        var row = c.pointee.Meta
        while let value = row?.pointee, value.Meta != 0 {
            if value.Id == id && value.Meta == field { return value.Data }
            row = row?.advanced(by:1)
        }
        descriptor = c.pointee.ParentClass
    }
    return 0
}
private func metadata(_ meta: MetaRow?) -> [nodemeta] {
    var src = meta, rows: [nodemeta] = []
    while let value = src?.pointee, value.Meta != 0 { rows.append(value); src = src?.advanced(by:1) }
    return rows
}
final class NativeClass {
    let id: UInt32
    private(set) var ptr: UnsafeMutablePointer<nodeclass>
    var vmt: Raw { Raw(ptr) + Int(MS_VMT_OFFSET) }
    private(set) var size: Int
    private(set) var parent: NativeClass?
    let rows: [nodemeta]
    var hierarchy: [NativeClass] { (parent?.hierarchy ?? []) + [self] }
    private func setting(_ key: Int32) -> UInt? {
        rows.first { $0.Meta == key && $0.Id == 0 }?.Data
    }

    init?(id: UInt32, parent: NativeClass?, module: Raw, ctx: UnsafeMutablePointer<nodecontext>,
          meta: MetaRow?, builtin: Bool, parentID: UInt32? = nil) {
        self.id = id
        self.parent = nil
        rows = metadata(meta)
        let requested = rows.first { $0.Meta == META_CLASS_VMT_SIZE }?.Data
        let width = builtin ? ms_vmt_size(id) : max(requested.flatMap(Int.init(exactly:)) ?? 0,
                                                     parent?.ptr.pointee.VMTSize ?? MemoryLayout<node_vmt>.size)
        guard width >= MemoryLayout<node_vmt>.size, width <= Int.max - Int(MS_VMT_OFFSET),
              let buffer = calloc(1, Int(MS_VMT_OFFSET) + width) else { return nil }
        ptr = buffer.assumingMemoryBound(to: nodeclass.self)
        size = builtin ? ms_class_size(id) : MemoryLayout<node>.size
        ptr.pointee.Meta = meta
        ptr.pointee.Module = module.assumingMemoryBound(to: nodemodule.self)
        ptr.pointee.ParentId = parentID ?? parent?.id ?? 0
        ptr.pointee.VMTSize = width
        vmt.assumingMemoryBound(to: node_vmt.self).pointee.ClassId = id
        if builtin {
            var nodeHeader = node()
            ms_init_node(&nodeHeader, ctx, id)
            guard let source = nodeHeader.VMT else { return nil }
            memcpy(vmt, source, width)
            ms_done_node(&nodeHeader)
        }
        if builtin || parent?.ptr.pointee.State == 1 || ptr.pointee.ParentId == 0 {
            activate(parent: parent, context: ctx, builtin: builtin)
        }
    }

    func activate(parent: NativeClass?, context: UnsafeMutablePointer<nodecontext>, builtin: Bool = false) {
        guard ptr.pointee.State == 0 else { return }
        self.parent = parent
        ptr.pointee.ParentClass = parent.map { UnsafePointer($0.ptr) }
        if !builtin {
            size = setting(META_CLASS_SIZE).flatMap(Int.init(exactly:)) ?? parent?.size ?? MemoryLayout<node>.size
            guard size >= (parent?.size ?? MemoryLayout<node>.size) else { ptr.pointee.State = -2; return }
            if let parent {
                let inheritedWidth = parent.ptr.pointee.VMTSize
                if inheritedWidth > ptr.pointee.VMTSize {
                    guard let larger = realloc(ptr, Int(MS_VMT_OFFSET) + inheritedWidth) else { ptr.pointee.State = -2; return }
                    ptr = larger.assumingMemoryBound(to: nodeclass.self)
                    ptr.pointee.VMTSize = inheritedWidth
                }
                memcpy(vmt, parent.vmt, inheritedWidth)
            }
        }
        let table = vmt.assumingMemoryBound(to: node_vmt.self)
        table.pointee.Context = context
        table.pointee.ClassId = id
        ptr.pointee.State = 1
        ptr.pointee.Flags = UInt8(truncatingIfNeeded: setting(META_CLASS_FLAGS) ?? 0)
        ptr.pointee.Priority = Int16(truncatingIfNeeded: Int(truncatingIfNeeded: setting(META_CLASS_PRIORITY) ?? UInt(PRI_DEFAULT)) &- Int(PRI_DEFAULT))
        for row in rows where Int32(row.Meta) & META_MODE_MASK == META_MODE_VMT {
            copyConstant(row, into: vmt, size: ptr.pointee.VMTSize)
        }
        if let hook = setting(META_CLASS_VMT_CREATE), hook != 0, unsafeBitCast(hook, to: VMTHook.self)(id, vmt) != 0 {
            ptr.pointee.State = -2
        }
    }

    deinit {
        if ptr.pointee.State != 0, let hook = setting(META_CLASS_VMT_DELETE), hook != 0 {
            typealias End = @convention(c) (UInt32, Raw?) -> Void
            unsafeBitCast(hook, to: End.self)(id, vmt)
        }
        free(ptr)
    }
    func derives(_ kind: UInt32) -> Bool { id == kind || parent?.derives(kind) == true }
    func field(_ id: dataid) -> nodemeta? {
        rows.first { $0.Id == id && Int32($0.Meta) & META_MODE_MASK == META_MODE_DATA } ?? parent?.field(id)
    }
}
func copyConstant(_ row: nodemeta, into raw: Raw, size: Int) {
    let width = NodeTypeSize(datatype(row.Meta & 63)), offset = Int(row.Id)
    guard width > 0 && width <= MemoryLayout<UInt>.size, width <= size, offset <= size-width else { return }
    var value = row.Data
    _ = withUnsafeBytes(of:&value) { bytes in
        #if _endian(little)
        memcpy(raw+offset,bytes.baseAddress!,width)
        #else
        memcpy(raw+offset,bytes.baseAddress!+bytes.count-width,width)
        #endif
    }
}

final class ClassRegistry {
    let context: UnsafeMutablePointer<nodecontext>
    var classes: [UInt32:[NativeClass]] = [:]
    var singletons: [UInt32:Raw] = [:]
    init(_ context: UnsafeMutablePointer<nodecontext>) {
        self.context = context
        var n = 0
        for row in UnsafeBufferPointer(start:ms_builtins(&n),count:n) {
            if let c = NativeClass(id:row.id,parent:classes[row.parent]?.first,module:Raw(context),ctx:context,meta:nil,builtin:true) {
                classes[row.id] = [c]
            }
        }
    }
    func activateWaitingClasses() -> [NativeClass] {
        var activated: [NativeClass] = []
        var changed: Bool
        repeat {
            changed = false
            for cls in classes.values.flatMap({ $0 }) where cls.ptr.pointee.State == 0 {
                let module = cls.ptr.pointee.Module.map(Raw.init)
                if let parent = find(cls.ptr.pointee.ParentId, module: module), parent.ptr.pointee.State == 1 {
                    cls.activate(parent: parent, context: context)
                    if cls.ptr.pointee.State == 1 { activated.append(cls) }
                    changed = true
                }
            }
        } while changed
        return activated
    }

    func find(_ kind: UInt32, module: Raw? = nil) -> NativeClass? {
        let entries = (classes[kind] ?? []).filter { $0.ptr.pointee.State >= 0 }
        return entries.first(where: { $0.ptr.pointee.Module.map(Raw.init) == module }) ?? entries.max { $0.ptr.pointee.Priority < $1.ptr.pointee.Priority }
    }
}
func registry(_ p: ConstRaw?) -> ClassRegistry? { ms_context(p).flatMap { storage($0)?.registry } }
@_cdecl("NodeRegisterClassEx")
public func registerClass(_ module: Raw?, _ start: MetaRow?) {
    guard let module, let ctx = ms_context(module), let registry = registry(module) else { return }
    var header = start
    while let row = header, row.pointee.Meta == META_CLASS_CLASS_ID {
        let first = row+1
        var end = first
        while end.pointee.Meta != META_CLASS_PARENT_ID { end += 1 }
        let parentID = UInt32(truncatingIfNeeded: end.pointee.Data)
        let parent = registry.find(parentID, module: module)
        var id = UInt32(truncatingIfNeeded:row.pointee.Data)
        if id == 0 { ctx.pointee.DynamicClass &+= 1; id = ctx.pointee.DynamicClass }
        if registry.classes[id]?.contains(where: { $0.ptr.pointee.Module.map(Raw.init) == module }) != true,
           let c = NativeClass(id: id, parent: parent, module: module, ctx: ctx, meta: first, builtin: false, parentID: parentID) {
            registry.classes[id,default:[]].append(c)
            let waiting = registry.activateWaitingClasses()
            for cls in [c] + waiting where cls.ptr.pointee.State == 1 {
                let flags = Int32(cls.ptr.pointee.Flags)
                if flags & (CFLAG_SINGLETON | CFLAG_OWN_MEMORY) == CFLAG_SINGLETON, registry.singletons[cls.id] == nil,
                   let obj = nodeCreate(module, cls.id) { registry.singletons[cls.id] = obj }
            }
        }
        header = end.pointee.Id == 0 ? nil : end+1
    }
}
@_cdecl("NodeContext_FindClass")
public func findClass(_ any: ConstRaw?, _ id: UInt32) -> UnsafePointer<nodeclass>? { registry(any)?.find(id).map { UnsafePointer($0.ptr) } }
@_cdecl("NodeContext_FindClassEx")
public func findClassEx(_ any: ConstRaw?, _ id: UInt32, _ module: Raw?) -> UnsafePointer<nodeclass>? {
    registry(any)?.find(id,module:module).map { UnsafePointer($0.ptr) }
}
@_cdecl("NodeIsClass")
public func isClass(_ any: ConstRaw?, _ id: UInt32, _ base: UInt32) -> bool_t { registry(any)?.find(id)?.derives(base) == true ? 1 : 0 }
@_cdecl("NodeClass_Meta")
public func classMeta(_ c: UnsafePointer<nodeclass>?, _ id: dataid, _ meta: datameta) -> UInt { metaValue(c,id,meta) }
@_cdecl("NodeClass_Parent")
public func classParent(_ c: UnsafePointer<nodeclass>?) -> UInt32 { c?.pointee.ParentId ?? 0 }
@_cdecl("NodeClass_Priority")
public func classPriority(_ c: UnsafePointer<nodeclass>?) -> Int32 { c.map { Int32($0.pointee.Priority) } ?? PRI_MINIMUM }
@_cdecl("NodeClassSetPriority")
public func setPriority(_ p: Raw?, _ value: Int32) { storage(p)?.nativeClass?.ptr.pointee.Priority = Int16(truncatingIfNeeded:value &- PRI_DEFAULT) }
@_cdecl("NodeClassFlags")
public func classFlags(_ p: Raw?) -> Int32 { Int32(storage(p)?.nativeClass?.ptr.pointee.Flags ?? 0) }
@_cdecl("NodeClassModule")
public func classModule(_ p: Raw?, _ id: UInt32) -> Raw? { findClass(p,id)?.pointee.Module.map(Raw.init) ?? ms_context(p).map(Raw.init) }
@_cdecl("NodeModule")
public func nodeModule(_ p: Raw?) -> Raw? { storage(p)?.nativeClass?.ptr.pointee.Module.map(Raw.init) }
@_cdecl("Node_InheritedVMT")
public func inherited(_ p: Raw?, _ id: UInt32) -> ConstRaw? {
    storage(p)?.nativeClass?.hierarchy.first { $0.id == id }?.parent.map { ConstRaw($0.vmt) }
}
@_cdecl("NodeSingleton")
public func singleton(_ p: ConstRaw?, _ id: UInt32) -> Raw? { registry(p)?.singletons[id] }
@_cdecl("NodeEnumSingletons")
public func enumSingletons(_ p: Raw?, _ out: UnsafeMutablePointer<array>?) {
    arrayInit(out,nil)
    for (_, value) in (registry(p)?.singletons ?? [:]).sorted(by: { $0.key < $1.key }) {
        var raw = value
        _ = arrayAppend(out,&raw,MemoryLayout<Raw>.size,0)
    }
}
@_cdecl("NodeSingletonEvent")
public func singletonEvent(_ p: Raw?, _ id: dataid, _ module: Raw?) {
    for raw in registry(p)?.singletons.values.map({ $0 }) ?? [] where module == nil || nodeModule(raw) == module {
        _ = raw.assumingMemoryBound(to:node.self).pointee.VMT.assumingMemoryBound(to:node_vmt.self).pointee.Set(raw,id,nil,0)
    }
}
@_cdecl("NodeEnumClassFilterRated")
public func enumRated(_ p: Raw?, _ out: UnsafeMutablePointer<array>?, _ base: UInt32, _ filter: nodeenumclassfilterrated?, _ cookie: Raw?) -> UInt32 {
    arrayInit(out,nil)
    let classes = registry(p)?.classes.values.flatMap { $0 } ?? []
    let ranked = classes.compactMap { c -> (Int32,Int16,UInt32)? in
        guard c.ptr.pointee.State == 1, c.derives(base), Int32(c.ptr.pointee.Flags) & CFLAG_ABSTRACT == 0 else { return nil }
        let rating = filter?(cookie,c.ptr) ?? 1
        return rating > 0 ? (rating,c.ptr.pointee.Priority,c.id) : nil
    }.sorted { a,b in a.0 != b.0 ? a.0 > b.0 : a.1 != b.1 ? a.1 > b.1 : a.2 < b.2 }
    var seen = Set<UInt32>()
    if let out {
        for item in ranked where seen.insert(item.2).inserted {
            var id = item.2
            _ = arrayAppend(out,&id,4,0)
        }
    }
    return ranked.first?.2 ?? 0
}
@_cdecl("NodeEnumClass")
public func enumClasses(_ p: Raw?, _ out: UnsafeMutablePointer<array>?, _ base: UInt32) -> UInt32 { enumRated(p,out,base,nil,nil) }
@_cdecl("NodeEnumClassStr")
public func enumClassStr(_ p: Raw?, _ out: UnsafeMutablePointer<array>?, _ base: UInt32, _ id: Int32, _ s: UnsafePointer<CChar>?) -> UInt32 {
    guard let s else { return 0 }
    var cookie = (id,s)
    return withUnsafeMutablePointer(to:&cookie) { user in
        enumRated(p,out,base,{ cookie, cls in
            guard let args = cookie?.assumingMemoryBound(to:(Int32,UnsafePointer<CChar>).self).pointee else { return 0 }
            let list = UnsafePointer<CChar>(bitPattern:metaValue(cls,dataid(truncatingIfNeeded:args.0),datameta(META_PARAM_STRING)))
            return listIndex(args.1,list) >= 0 ? 1 : 0
        },user)
    }
}
let emptyCText: StaticString = ""
func emptyText() -> UnsafePointer<CChar> { ConstRaw(emptyCText.utf8Start).assumingMemoryBound(to:CChar.self) }
@_cdecl("NodeClass_Str")
public func classString(_ p: Raw?, _ c: UnsafePointer<nodeclass>?, _ id: Int32) -> UnsafePointer<CChar> {
    UnsafePointer<CChar>(bitPattern:metaValue(c,dataid(truncatingIfNeeded:id),datameta(META_PARAM_STRING))) ?? emptyText()
}
@_cdecl("NodeParamStr")
public func paramString(_ p: Raw?, _ id: Int32) -> UnsafePointer<CChar> { classString(p, storage(p)?.nativeClass.map { UnsafePointer($0.ptr) },id) }
@_cdecl("NodeStr2")
public func nodeString2(_ p: Raw?, _ kind: UInt32, _ id: Int32) -> UnsafePointer<CChar> {
    let text = classString(p,findClass(p,kind),id)
    return text.pointee != 0 ? text : nodeStringEx(p,kind,id)
}
@_cdecl("NodeStrEx")
public func nodeStringEx(_ p: Raw?, _ kind: UInt32, _ id: Int32) -> UnsafePointer<CChar> {
    guard let ctx = ms_context(p) else { return emptyText() }
    return ctx.pointee.ExternalStr?(ctx,kind,id) ?? emptyText()
}
