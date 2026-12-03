import Foundation
import FoundationABI
import Matroska2

func nativeChildren(_ p: ConstRaw?) -> [Raw] {
    var node = p?.assumingMemoryBound(to: ebml_element.self).pointee.Base.Children
    var result: [Raw] = []
    while let item = node { result.append(Raw(item)); node = item.pointee.Next }
    return result
}
func rules(_ table: UnsafePointer<ebml_semantic>?) -> [ebml_semantic] {
    var result: [ebml_semantic] = [], cursor = table
    while let row = cursor?.pointee, row.eClass != nil { result.append(row); cursor = cursor?.advanced(by: 1) }
    return result
}
func nativeKind(_ p: ConstRaw?) -> ElementKind {
    if isDummy(p) != 0 { return .binary }
    if isPart(p, UInt32(MS_MASTER)) != 0 { return .master }
    if let known = Matroska.schema.elements[classID(p)] { return known.kind }
    if isPart(p, UInt32(MS_DATE)) != 0 { return .date }
    if isPart(p, UInt32(MS_SIGNED)) != 0 { return .integer }
    if isPart(p, UInt32(MS_UNSIGNED)) != 0 { return .uinteger }
    if isPart(p, UInt32(MS_FLOAT)) != 0 { return .float }
    if isPart(p, UInt32(MS_STRING)) != 0 { return .utf8 }
    return .binary
}
func nativeValue(_ p: Raw) -> ElementValue? {
    switch nativeKind(p) {
    case .master, .binary: return nil
    case .integer: return .signed(integer(p))
    case .uinteger: return .unsigned(UInt64(bitPattern: integer(p)))
    case .date: return .date(integer(p))
    case .float:
        return element(p)?.pointee.DefaultSize == 8 ? .float64(floatValue(p)) : .float32(Float(floatValue(p)))
    case .utf8, .string: return .string(p.assumingMemoryBound(to: ebml_string.self).pointee.Buffer.map(String.init(cString:)) ?? "")
    }
}
func nativeDefault(_ p: ConstRaw?) -> bool_t {
    guard let p, let ctx = context(p)?.pointee, ctx.HasDefault != 0 else { return 0 }
    if element(Raw(mutating: p))?.pointee.bValueIsSet == 0 { return 1 }
    switch nativeKind(p) {
    case .integer, .uinteger, .date: return integer(p) == Int64(ctx.DefaultValue) ? 1 : 0
    case .float: return floatValue(p) == Double(ctx.DefaultValue) ? 1 : 0
    case .string, .utf8:
        guard let value = p.assumingMemoryBound(to: ebml_string.self).pointee.Buffer,
              let def = UnsafePointer<CChar>(bitPattern: ctx.DefaultValue) else { return 0 }
        return strcmp(value, def) == 0 ? 1 : 0
    default: return 0
    }
}
@_cdecl("EBML_ElementForceContext")
public func forceContext(_ p: Raw?, _ ctx: UnsafePointer<ebml_context>?) { element(p)?.pointee.Context = ctx }
@_cdecl("EBML_ElementDataSize")
public func dataSize(_ p: ConstRaw?, _ defaults: bool_t) -> filepos_t { p?.assumingMemoryBound(to: ebml_element.self).pointee.DataSize ?? -1 }
@_cdecl("EBML_ElementForceDataSize")
public func forceDataSize(_ p: Raw?, _ size: filepos_t) { element(p)?.pointee.DataSize = size }
@_cdecl("EBML_ElementForcePosition")
public func forcePosition(_ p: Raw?, _ at: filepos_t) { element(p)?.pointee.ElementPosition = at }
@_cdecl("EBML_ElementInfiniteForceSize")
public func forceInfiniteSize(_ p: Raw?, _ n: filepos_t) -> bool_t {
    guard finiteSize(p) == 0 else { return 0 }
    forceDataSize(p, n)
    return 1
}
func identifierLength(_ p: ConstRaw?) -> filepos_t { filepos_t(max(1, (32 - classID(p).leadingZeroBitCount + 7) / 8)) }
@_cdecl("EBML_ElementFullSize")
public func nativeFullSize(_ p: Raw?, _ defaults: bool_t) -> filepos_t {
    guard p != nil, defaults != 0 || nativeDefault(p) == 0 else { return -1 }
    let n = dataSize(p, defaults)
    let (size, overflow) = n.addingReportingOverflow(identifierLength(p) + filepos_t(sizeWidth(n, sizeLength(p), finiteSize(p))))
    return overflow ? -1 : size
}
@_cdecl("EBML_VoidSetFullSize")
public func voidSize(_ p: Raw?, _ total: filepos_t) -> bool_t {
    guard let e = element(p), total >= 2 else { return 0 }
    let width = sizeWidth(total, 0, 1)
    e.pointee.DataSize = total - 1 - filepos_t(width)
    e.pointee.bValueIsSet = 1
    e.pointee.bNeedDataSizeUpdate = 0
    return 1
}
@_cdecl("EBML_MasterUseChecksum")
public func useChecksum(_ p: Raw?, _ use: bool_t) -> bool_t {
    guard let m = p?.assumingMemoryBound(to: ebml_master.self), (m.pointee.CheckSumStatus != 0) != (use != 0) else { return 0 }
    m.pointee.CheckSumStatus = use == 0 ? 0 : 1
    m.pointee.Base.bNeedDataSizeUpdate = 1
    return 1
}
@_cdecl("EBML_MasterIsChecksumValid")
public func validChecksum(_ p: ConstRaw?) -> bool_t {
    p?.assumingMemoryBound(to: ebml_master.self).pointee.CheckSumStatus == 1 ? 0 : 1
}
@_cdecl("EBML_MasterAddMandatory")
public func addMandatory(_ p: Raw?, _ defaults: bool_t, _ profile: Int32) {
    for rule in rules(context(p)?.pointee.Semantic) where rule.Mandatory != 0 && rule.Unique != 0 && rule.DisabledProfile & profile == 0 {
        _ = firstChild(p, rule.eClass, 1, defaults, profile)
    }
}
@_cdecl("EBML_MasterCheckMandatory")
public func checkMandatory(_ p: Raw?, _ defaults: bool_t, _ profile: Int32) -> bool_t {
    for rule in rules(context(p)?.pointee.Semantic) where rule.Mandatory != 0 && rule.DisabledProfile & profile == 0 {
        if (defaults != 0 || rule.eClass.pointee.HasDefault == 0) && firstChild(p, rule.eClass, 0, 0, profile) == nil { return 0 }
    }
    for child in nativeChildren(p) where nativeKind(child) == .master && checkMandatory(child, defaults, profile) == 0 { return 0 }
    return 1
}
@_cdecl("EBML_MasterCheckContext")
public func checkContext(_ p: Raw?, _ profile: Int32, _ callback: ContextCallback?, _ cookie: Raw?) {
    guard let callback else { return }
    let semantics = rules(context(p)?.pointee.Semantic)
    var seen = Set<UInt32>()
    for child in nativeChildren(p) {
        guard let rule = semantics.first(where: { $0.eClass.pointee.Id == classID(child) }) else { continue }
        let ctx = rule.eClass.pointee
        let reason: Int32
        if rule.DisabledProfile & profile != 0 { reason = MASTER_CHECK_PROFILE_INVALID }
        else if rule.Unique != 0 && seen.contains(ctx.Id) { reason = MASTER_CHECK_MULTIPLE_UNIQUE }
        else { seen.insert(ctx.Id); continue }
        if callback(cookie, reason, ctx.ElementName, child.assumingMemoryBound(to: ebml_element.self)) != 0 { releaseNode(child) }
        else { seen.insert(ctx.Id) }
    }
    for rule in semantics where rule.Mandatory != 0 && rule.eClass.pointee.HasDefault == 0 && firstChild(p, rule.eClass, 0, 0, profile) == nil {
        _ = callback(cookie, MASTER_CHECK_MISSING_MANDATORY, rule.eClass.pointee.ElementName, nil)
    }
}
func nativeSize(_ p: Raw?, _ defaults: bool_t, _ force: bool_t, _ profile: Int32) -> filepos_t {
    guard let p, let e = element(p) else { return -1 }
    let bytes: filepos_t
    switch nativeKind(p) {
    case .master:
        var sum: filepos_t = p.assumingMemoryBound(to: ebml_master.self).pointee.CheckSumStatus == 0 ? 0 : 6
        for item in nativeChildren(p) where defaults != 0 || nativeDefault(item) == 0 {
            guard nativeSize(item, defaults, force, profile) >= 0 else { return -1 }
            let childSize = nativeFullSize(item, defaults)
            let (next, overflow) = sum.addingReportingOverflow(childSize)
            guard childSize >= 0 && !overflow else { return -1 }
            sum = next
        }
        bytes = sum
    case .binary where blockPointer(p) != nil:
        guard let payload = try? serializedBlock(p),
              payload.withUnsafeBytes({ setBinary(p,$0.baseAddress,$0.count) }) == 0 else { return -1 }
        bytes = filepos_t(payload.count)
    case .binary: bytes = max(0, e.pointee.DataSize)
    default: bytes = max(filepos_t(nativeValue(p)?.bytes.count ?? 0), filepos_t(e.pointee.DefaultSize))
    }
    e.pointee.DataSize = bytes
    e.pointee.bNeedDataSizeUpdate = 0
    return bytes
}
func nativeCopy(_ source: ConstRaw?) -> Raw? {
    guard let source, let ctx = context(source), let dest = createElement(source, ctx, 0, -1) else { return nil }
    let original = source.assumingMemoryBound(to: ebml_element.self).pointee
    element(dest)?.pointee.DefaultSize = original.DefaultSize
    setSizeLength(dest, sizeLength(Raw(mutating: source)))
    infiniteSize(dest, finiteSize(source) == 0 ? 1 : 0)
    switch nativeKind(source) {
    case .master:
        dest.assumingMemoryBound(to: ebml_master.self).pointee.CheckSumStatus = source.assumingMemoryBound(to: ebml_master.self).pointee.CheckSumStatus
        for child in nativeChildren(source) {
            guard let clone = nativeCopy(child) else { releaseNode(dest); return nil }
            _ = appendChild(dest, clone)
        }
    case .binary where blockPointer(Raw(mutating: source)) != nil:
        guard copyNativeBlock(from: Raw(mutating: source), into: dest) else { releaseNode(dest); return nil }
    case .binary:
        if classID(source) != 0xEC, let bytes = getBinary(source), original.DataSize > 0 {
            guard setBinary(dest, bytes, Int(original.DataSize)) == 0 else { releaseNode(dest); return nil }
        }
    case .string, .utf8: _ = setString(dest, source.assumingMemoryBound(to: ebml_string.self).pointee.Buffer)
    case .float: setFloat(dest, floatValue(source))
    default: setInteger(dest, integer(source))
    }
    element(dest)?.pointee.DataSize = original.DataSize
    element(dest)?.pointee.bValueIsSet = original.bValueIsSet
    return dest
}

@_cdecl("EBML_MasterSort")
public func sortMaster(_ p: Raw?, _ compare: arraycmp?, _ cookie: ConstRaw?) {
    let children = nativeChildren(p).sorted { left, right in
        if let compare {
            var a = left, b = right
            return compare(cookie,&a,&b) < 0
        }
        return classID(left) == classID(right) && ms_element_compare(left,right) < 0
    }
    for item in children { _ = setParent(item,p,nil) }
}

@_cdecl("EBML_VoidReplaceWith")
public func replaceVoid(_ hole: Raw?, _ replacement: Raw?, _ stream: Raw?, _ restore: bool_t, _ defaults: bool_t) -> filepos_t {
    guard let hole, let replacement, let stream, classID(hole) == 0xEC, position(hole) >= 0,
          nativeSize(replacement, defaults, 0, -1) >= 0 else { return -1 }
    let span = nativeFullSize(hole,1), length = nativeFullSize(replacement,1)
    guard length >= 0, span >= length, span - length != 1 else { return -1 }
    let saved = ms_stream_seek(stream,0,SEEK_CUR)
    guard saved >= 0, ms_stream_seek(stream,position(hole),SEEK_SET) == position(hole) else { return -1 }
    defer { if restore != 0 { _ = ms_stream_seek(stream,saved,SEEK_SET) } }
    guard renderNative(replacement, stream, defaults, 0, 1, -1, nil) == 0 else { return -1 }
    let remaining = span - length
    if remaining > 0 {
        guard let pad = createElement(hole,EBML_getContextEbmlVoid(),0,-1) else { return -1 }
        defer { releaseNode(pad) }
        guard let width = (1...8).first(where: { width in
            let payload = remaining - filepos_t(1 + width)
            return payload >= 0 && UInt64(payload) < VInt.mask(width)
        }) else { return -1 }
        setSizeLength(pad, UInt8(width))
        forceDataSize(pad, remaining - filepos_t(width + 1))
        guard renderHead(pad,stream,0,nil) == 0 else { return -1 }
    }
    return span
}
