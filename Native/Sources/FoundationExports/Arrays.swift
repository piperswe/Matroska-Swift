import Foundation
import FoundationABI

@_cdecl("ms_heap_alloc")
public func heapAlloc(_ heap: ConstRaw?, _ size: Int) -> Raw? { size >= 0 ? malloc(size) : nil }
@_cdecl("ms_heap_free")
public func heapFree(_ heap: ConstRaw?, _ ptr: Raw?, _ size: Int) { free(ptr) }
@_cdecl("ms_heap_reallocate")
public func heapReallocate(_ heap: ConstRaw?, _ ptr: Raw?, _ old: Int, _ size: Int) -> Raw? { size >= 0 ? realloc(ptr, size) : nil }
@_cdecl("ms_heap_write")
public func heapWrite(_ heap: ConstRaw?, _ ptr: Raw?, _ bytes: ConstRaw?, _ pos: Int, _ size: Int) {
    if let ptr, let bytes, pos >= 0, size > 0 { memmove(ptr + pos, bytes, size) }
}

private let prefix = Int(MS_ARRAY_PREFIX)
private let capacityMask = Int.max >> 1
private func header(_ p: array) -> UnsafeMutablePointer<ms_array_header>? {
    p._Begin.map { (Raw($0) - prefix).assumingMemoryBound(to: ms_array_header.self) }
}
private func capacity(_ p: array) -> Int { (header(p)?.pointee.Size ?? 0) & capacityMask }
@_cdecl("ArrayInitEx")
public func arrayInit(_ p: UnsafeMutablePointer<array>?, _ heap: UnsafePointer<cc_memheap>?) {
    p?.pointee._Begin = heap.map { (Raw(mutating: $0) + Int(MS_HEAP_PREFIX)).assumingMemoryBound(to: CChar.self) }
    p?.pointee._Used = 0
}
@_cdecl("ArrayClear")
public func arrayClear(_ p: UnsafeMutablePointer<array>?) {
    guard let p, let head = header(p.pointee) else { return }
    let heap = head.pointee.Heap
    let size = capacity(p.pointee)
    if size > 0 {
        if let heap { heap.pointee.Free(heap, head, size + prefix) }
        else { free(head) }
    }
    arrayInit(p, heap)
}
@_cdecl("ArrayAlloc")
public func arrayAlloc(_ p: UnsafeMutablePointer<array>?, _ total: Int, _ alignment: Int) -> bool_t {
    guard let p, total >= 0, total <= capacityMask, alignment >= 0 else { return 0 }
    let old = capacity(p.pointee)
    if total <= old { return 1 }
    var align = alignment
    if align == 0 {
        align = 16
        while align < 16384 && align * 8 <= total { align *= 2 }
    }
    guard align.nonzeroBitCount == 1, align <= capacityMask else { return 0 }
    let size = (total + align - 1) & ~(align - 1)
    guard size <= capacityMask else { return 0 }
    let previous = header(p.pointee), heap = previous?.pointee.Heap
    let raw: Raw?
    if let heap {
        raw = old == 0 ? heap.pointee.Alloc(heap, size + prefix)
            : heap.pointee.ReAlloc(heap, previous, old + prefix, size + prefix)
    } else { raw = realloc(previous, size + prefix) }
    guard let raw else { return 0 }
    let head = raw.assumingMemoryBound(to: ms_array_header.self)
    head.pointee.Heap = heap
    head.pointee.Size = size | (1 << (Int.bitWidth - 2)) | (heap == nil ? 0 : Int.min)
    p.pointee._Begin = (raw + prefix).assumingMemoryBound(to: CChar.self)
    return 1
}
@_cdecl("ArrayResize")
public func arrayResize(_ p: UnsafeMutablePointer<array>?, _ size: Int, _ align: Int) -> bool_t {
    guard arrayAlloc(p, size, align) != 0 else { return 0 }
    p?.pointee._Used = size
    return 1
}
@_cdecl("ArrayDrop")
public func arrayDrop(_ p: UnsafeMutablePointer<array>?) { p?.pointee._Used = 0 }
@_cdecl("ArrayShrink")
public func arrayShrink(_ p: UnsafeMutablePointer<array>?, _ by: Int) {
    if let p, by >= 0 { p.pointee._Used = max(0, p.pointee._Used - by) }
}
@_cdecl("ArrayZero")
public func arrayZero(_ p: UnsafeMutablePointer<array>?) {
    if let p, let bytes = p.pointee._Begin { memset(bytes, 0, p.pointee._Used) }
}
@_cdecl("ArrayEq")
public func arrayEqual(_ a: UnsafePointer<array>?, _ b: UnsafePointer<array>?) -> bool_t {
    let n = a?.pointee._Used ?? 0
    guard n == b?.pointee._Used ?? 0 else { return 0 }
    guard n > 0, let x = a?.pointee._Begin, let y = b?.pointee._Begin else { return 1 }
    return memcmp(x, y, n) == 0 ? 1 : 0
}
@_cdecl("ArrayCopy")
public func arrayCopy(_ p: UnsafeMutablePointer<array>?, _ src: UnsafePointer<array>?) -> bool_t {
    guard let p, let src, arrayResize(p, src.pointee._Used, 0) != 0 else { return 0 }
    if let a = p.pointee._Begin, let b = src.pointee._Begin { memmove(a, b, src.pointee._Used) }
    return 1
}
@_cdecl("ArrayInsert")
public func arrayInsert(_ p: UnsafeMutablePointer<array>?, _ offset: Int, _ data: ConstRaw?, _ n: Int, _ align: Int) -> bool_t {
    guard let p, n >= 0, (0...p.pointee._Used).contains(offset) else { return 0 }
    if n == 0 { return 1 }
    let old = p.pointee._Used
    let (total, overflow) = old.addingReportingOverflow(n)
    guard !overflow else { return 0 }
    // Callers can insert bytes borrowed from the same array, even across growth.
    var borrowed: Data?
    if let data, let base = p.pointee._Begin, data >= ConstRaw(base), data < ConstRaw(base + old) {
        guard n <= ConstRaw(base + old) - data else { return 0 }
        borrowed = Data(bytes: data, count: n)
    }
    guard arrayResize(p, total, align) != 0, let base = p.pointee._Begin else { return 0 }
    memmove(base + offset + n, base + offset, old - offset)
    if let borrowed { borrowed.copyBytes(to: Raw(base + offset).assumingMemoryBound(to: UInt8.self), count: n) }
    else if let data { memcpy(base + offset, data, n) }
    return 1
}
@_cdecl("ArrayAppend")
public func arrayAppend(_ p: UnsafeMutablePointer<array>?, _ data: ConstRaw?, _ n: Int, _ align: Int) -> bool_t {
    arrayInsert(p, p?.pointee._Used ?? 0, data, n, align)
}
@_cdecl("ArrayDelete")
public func arrayDelete(_ p: UnsafeMutablePointer<array>?, _ offset: Int, _ n: Int) {
    guard let p, let base = p.pointee._Begin, (0...p.pointee._Used).contains(offset),
          (0...(p.pointee._Used - offset)).contains(n) else { return }
    p.pointee._Used -= n
    memmove(base + offset, base + offset + n, p.pointee._Used - offset)
}
@_cdecl("ArrayAppendStr")
public func arrayAppendString(_ p: UnsafeMutablePointer<array>?, _ string: UnsafePointer<CChar>?, _ merge: bool_t, _ align: Int) -> bool_t {
    guard let p, let string, string.pointee != 0 || merge == 0 else { return 1 }
    let used = p.pointee._Used
    if merge != 0 && used > 0 && p.pointee._Begin?[used - 1] == 0 { p.pointee._Used -= 1 }
    let ok = arrayAppend(p, string, strlen(string) + 1, align)
    if ok == 0 { p.pointee._Used = used }
    return ok
}

private func elementCount(_ p: array, _ count: Int, _ width: Int) -> Int {
    guard width > 0 else { return 0 }
    let n = p._Used / width
    return count == -1 ? n : max(0, min(n, count))
}
@_cdecl("ArrayFindEx")
public func arrayFind(_ p: UnsafePointer<array>?, _ count: Int, _ width: Int, _ key: ConstRaw?,
                      _ compare: arraycmp?, _ context: ConstRaw?, _ found: UnsafeMutablePointer<bool_t>?) -> Int {
    found?.pointee = 0
    guard let p, let base = p.pointee._Begin, let key else { return 0 }
    var low = 0, high = elementCount(p.pointee, count, width)
    if let compare {
        while low < high {
            let mid = low + (high - low - 1) / 2
            let order = compare(context, base + mid * width, key)
            if order == 0 { found?.pointee = 1; return mid }
            if order < 0 { low = mid + 1 } else { high = mid }
        }
    } else {
        while low < high {
            if memcmp(base + low * width, key, width) == 0 { found?.pointee = 1; break }
            low += 1
        }
    }
    return low
}
@_cdecl("ArrayAddEx")
public func arrayAdd(_ p: UnsafeMutablePointer<array>?, _ count: Int, _ width: Int, _ key: ConstRaw?,
                     _ compare: arraycmp?, _ context: ConstRaw?, _ align: Int) -> Int {
    guard let p, width > 0, let key else { return -1 }
    var found: bool_t = 0
    let index = arrayFind(p, count, width, key, compare, context, &found)
    if found != 0 { memmove(p.pointee._Begin! + index * width, key, width) }
    else if arrayInsert(p, index * width, key, width, align) == 0 { return -1 }
    return index
}
@_cdecl("ArrayRemoveEx")
public func arrayRemove(_ p: UnsafeMutablePointer<array>?, _ count: Int, _ width: Int, _ key: ConstRaw?,
                        _ compare: arraycmp?, _ context: ConstRaw?) -> bool_t {
    guard let p else { return 0 }
    var found: bool_t = 0
    let pos = arrayFind(p, count, width, key, compare, context, &found)
    if found != 0 { arrayDelete(p, pos * width, width) }
    return found
}
@_cdecl("ArraySortEx")
public func arraySort(_ p: UnsafeMutablePointer<array>?, _ count: Int, _ width: Int, _ compare: arraycmp?,
                      _ context: ConstRaw?, _ unique: bool_t) {
    guard let p, let base = p.pointee._Begin, let compare else { return }
    let n = elementCount(p.pointee, count, width)
    guard n > 1, let snapshot = malloc(n * width) else { return }
    defer { free(snapshot) }
    memcpy(snapshot, base, n * width)
    let order = (0..<n).sorted { compare(context, snapshot + $0 * width, snapshot + $1 * width) < 0 }
    var written = 0
    for i in order {
        let item = snapshot + i * width
        if unique != 0 && written > 0 && compare(context, base + (written - 1) * width, item) == 0 { continue }
        memcpy(base + written * width, item, width)
        written += 1
    }
    if unique != 0 { p.pointee._Used = written * width }
}
@_cdecl("Fifo_Clear")
public func fifoClear(_ p: UnsafeMutablePointer<cc_fifo>?) {
    if let p { arrayClear(&p.pointee._Base); p.pointee._Read = 0 }
}
@_cdecl("Fifo_Drop")
public func fifoDrop(_ p: UnsafeMutablePointer<cc_fifo>?) {
    if let p { arrayDrop(&p.pointee._Base); p.pointee._Read = 0 }
}
@_cdecl("Fifo_Alloc")
public func fifoAlloc(_ p: UnsafeMutablePointer<cc_fifo>?, _ size: Int, _ align: Int) -> bool_t {
    guard let p else { return 0 }
    return arrayAlloc(&p.pointee._Base, size, align)
}
@_cdecl("Fifo_Write")
public func fifoWrite(_ p: UnsafeMutablePointer<cc_fifo>?, _ bytes: ConstRaw?, _ size: Int, _ align: Int) -> UnsafeMutablePointer<UInt8>? {
    guard let p, size >= 0, size <= capacityMask, (0...p.pointee._Base._Used).contains(p.pointee._Read) else { return nil }
    let read = p.pointee._Read, used = p.pointee._Base._Used
    guard size <= capacityMask - Int(SAFETAIL), used <= capacityMask - size - Int(SAFETAIL) else { return nil }
    if let bytes, let base = p.pointee._Base._Begin, bytes >= ConstRaw(base), bytes < ConstRaw(base + used), size > 0 {
        guard size <= ConstRaw(base + used) - bytes else { return nil }
        return Data(bytes: bytes, count: size).withUnsafeBytes { fifoWrite(p, $0.baseAddress, size, align) }
    }
    if used + size + Int(SAFETAIL) > capacity(p.pointee._Base), read > 0 {
        arrayDelete(&p.pointee._Base, 0, read)
        p.pointee._Read = 0
    }
    let start = p.pointee._Base._Used
    guard arrayAlloc(&p.pointee._Base, start + size + Int(SAFETAIL), align) != 0,
          arrayAppend(&p.pointee._Base, bytes, size, align) != 0, let base = p.pointee._Base._Begin else { return nil }
    return Raw(base + start).assumingMemoryBound(to: UInt8.self)
}
