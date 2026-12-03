import Foundation

public struct ElementHeader: Sendable {
    public let id: UInt32
    public let position: UInt64
    public let dataPosition: UInt64
    public let size: UInt64?
    public let sizeWidth: Int
}

public enum ElementEvent { case begin(ElementHeader), leaf(ElementHeader), end(ElementHeader, UInt64) }

public struct EBMLReader {
    public let source: any ByteSource
    public let schema: Schema
    public init(_ source: any ByteSource, schema: Schema = Schema()) {
        self.source = source
        self.schema = schema
    }
    public func header(at position: UInt64, before limit: UInt64) throws -> ElementHeader {
        guard position < limit, limit <= source.length else { throw WireError("Missing header", at: position) }
        let bytes = try source.exactly(at: position, count: Int(min(12, limit - position)))
        var iterator = bytes.makeIterator()
        let id = try VInt(reading: &iterator)
        guard id.width <= 4 else { throw WireError("Invalid element ID", at: position) }
        let size = try VInt(reading: &iterator)
        let start = position + UInt64(id.width + size.width)
        let length = size.isUnknownSize ? nil : size.value
        if let length, length > limit - start { throw WireError("Element exceeds parent", at: position) }
        let elementID = UInt32(id.value) | (1 << (7 * id.width))
        return ElementHeader(id: elementID, position: position, dataPosition: start, size: length, sizeWidth: size.width)
    }

    /// Scans headers in document order; leaf payloads remain in the source until requested.
    public func scan(maxDepth: Int = 64, recovering: Bool = false,
                     knownChildrenOnlyIn: Set<UInt32> = [],
                     rejectedLeafEnd: (ElementHeader) throws -> UInt64? = { _ in nil },
                     onSkipped: (Range<UInt64>) throws -> Void = { _ in }, _ visit: (ElementEvent) throws -> Void) throws {
        var offset: UInt64 = 0
        var stack: [(element: ElementHeader, limit: UInt64, knownChildrenOnly: Bool)] = []
        while offset < source.length {
            while let frame = stack.last, frame.limit == offset {
                stack.removeLast()
                try visit(.end(frame.element, offset))
            }
            let limit = stack.last?.limit ?? source.length
            let next: ElementHeader
            let definition: ElementDefinition?
            do {
                next = try header(at: offset, before: limit)
                definition = schema.elements[next.id]
                if recovering {
                    guard validSize(next, definition) else { throw WireError("Invalid element size", at: offset) }
                    if let parent = stack.last, parent.knownChildrenOnly {
                        let closesUnknownParent = parent.element.size == nil && definition != nil
                        guard definition != nil, closesUnknownParent || schema.allows(next.id, under: parent.element.id) else {
                            throw WireError("Unexpected child", at: offset)
                        }
                    }
                }
            } catch {
                guard recovering else { throw error }
                let parents = stack.reversed().prefix { $0.element.size == nil }
                let allowed = parents.map { $0.element.id } + stack.reversed().dropFirst(parents.count).prefix(1).map { $0.element.id }
                let strict = stack.last?.knownChildrenOnly == true
                let ancestors = strict ? stack.dropLast().map { ($0.element.id, $0.limit) } : []
                let resumed = try resynchronize(after: offset, before: limit, parents: allowed, ancestors: ancestors,
                                                rootAllowed: parents.count == stack.count)
                try onSkipped(offset..<resumed)
                offset = resumed
                continue
            }
            while let frame = stack.last, frame.element.size == nil, !schema.allows(next.id, under: frame.element.id),
                  schema.allows(next.id, under: nil) || stack.dropLast().contains(where: { schema.allows(next.id, under: $0.element.id) }) {
                stack.removeLast()
                try visit(.end(frame.element, offset))
            }
            if definition?.kind == .master {
                guard stack.count < maxDepth else { throw WireError("Nesting limit exceeded", at: offset) }
                let end = next.size.map { next.dataPosition + $0 } ?? stack.last?.limit ?? source.length
                try visit(.begin(next))
                let strict = stack.last?.knownChildrenOnly == true || knownChildrenOnlyIn.contains(next.id)
                stack.append((next, end, strict))
                offset = next.dataPosition
            } else {
                guard let size = next.size else { throw WireError("Unknown size on a leaf", at: offset) }
                if recovering, let resume = try rejectedLeafEnd(next) {
                    guard resume > offset && resume <= limit else { throw WireError("Invalid recovery offset", at: offset) }
                    try onSkipped(offset..<resume)
                    offset = resume
                    continue
                }
                try visit(.leaf(next))
                offset = next.dataPosition + size
            }
        }
        for frame in stack.reversed() { try visit(.end(frame.element, offset)) }
    }

    private func validSize(_ element: ElementHeader, _ definition: ElementDefinition?) -> Bool {
        guard let size = element.size else { return definition?.kind == .master }
        if let fixed = definition?.fixedSize { return size == UInt64(fixed) }
        switch definition?.kind {
        case .integer, .uinteger: return size <= 8
        case .date: return size == 0 || size == 8
        case .float: return size == 0 || size == 4 || size == 8
        default: return true
        }
    }

    private func resynchronize(after position: UInt64, before limit: UInt64, parents: [UInt32], ancestors: [(UInt32, UInt64)], rootAllowed: Bool) throws -> UInt64 {
        // Search in chunks so padding and damaged payloads do not cause a seek per byte.
        let candidates = schema.elements.keys.filter { id in
            (rootAllowed && schema.allows(id, under: nil)) || parents.contains { schema.allows(id, under: $0) }
        }
        let ids = Set(candidates)
        let ancestorIDs = schema.elements.keys.filter { id in ancestors.contains { schema.allows(id, under: $0.0) } }
        let prefixes = Set((candidates + ancestorIDs).map { id in UInt8(truncatingIfNeeded: id >> (((31 - id.leadingZeroBitCount) / 8) * 8)) })
        var start = position + 1
        while start < limit {
            let bytes = try source.exactly(at: start, count: Int(min(65536, limit - start)))
            for index in bytes.indices where prefixes.contains(bytes[index]) {
                let absolute = start + UInt64(index - bytes.startIndex)
                if let item = try? header(at: absolute, before: limit), ids.contains(item.id),
                   validSize(item, schema.elements[item.id]) {
                    return absolute
                }
                // A recognizable outer element ends recovery within a finite damaged master.
                for (parent, end) in ancestors.reversed() {
                    if let item = try? header(at: absolute, before: end), let definition = schema.elements[item.id],
                       schema.allows(item.id, under: parent), validSize(item, definition) { return limit }
                }
            }
            start += UInt64(bytes.count)
        }
        return limit
    }

    public func payload(of element: ElementHeader, limit: Int = 16 * 1024 * 1024) throws -> Data {
        guard limit >= 0, let size = element.size, size <= UInt64(limit) else { throw CoreError.limitExceeded }
        return try source.exactly(at: element.dataPosition, count: Int(size))
    }
    public func checksum(of master: ElementHeader, endingAt end: UInt64, excluding crc: ElementHeader) throws -> Bool {
        guard crc.id == 0xBF, crc.size == 4, master.dataPosition <= crc.position,
              crc.dataPosition <= end, end - crc.dataPosition >= 4 else { throw CoreError.invalidRange }
        var checksum = CRC32()
        try source.chunks(in: master.dataPosition..<crc.position) { checksum.update($0) }
        try source.chunks(in: (crc.dataPosition + 4)..<end) { checksum.update($0) }
        return try checksum.littleEndianBytes == payload(of: crc)
    }
}
