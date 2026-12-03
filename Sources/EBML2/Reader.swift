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
        let id = try VInt(bytes)
        guard id.width <= 4 else { throw WireError("Invalid element ID", at: position) }
        let size = try VInt(bytes.dropFirst(id.width))
        let start = position + UInt64(id.width + size.width)
        guard size.isUnknownSize || size.value <= limit - start else { throw WireError("Element exceeds parent", at: position) }
        return ElementHeader(id: bytes.prefix(id.width).reduce(0) { $0 << 8 | UInt32($1) },
                             position: position, dataPosition: start, size: size.isUnknownSize ? nil : size.value,
                             sizeWidth: size.width)
    }

    /// Scans headers in document order; leaf payloads remain in the source until requested.
    public func scan(maxDepth: Int = 64, _ visit: (ElementEvent) throws -> Void) throws {
        var offset: UInt64 = 0
        var stack: [(element: ElementHeader, limit: UInt64)] = []
        while offset < source.length {
            while let frame = stack.last, frame.limit == offset {
                stack.removeLast()
                try visit(.end(frame.element, offset))
            }
            let next = try header(at: offset, before: stack.last?.limit ?? source.length)
            while let frame = stack.last, frame.element.size == nil, !schema.allows(next.id, under: frame.element.id),
                  schema.allows(next.id, under: nil) || stack.dropLast().contains(where: { schema.allows(next.id, under: $0.element.id) }) {
                stack.removeLast()
                try visit(.end(frame.element, offset))
            }
            if schema.elements[next.id]?.kind == .master {
                guard stack.count < maxDepth else { throw WireError("Nesting limit exceeded", at: offset) }
                let end = next.size.map { next.dataPosition + $0 } ?? stack.last?.limit ?? source.length
                try visit(.begin(next))
                stack.append((next, end))
                offset = next.dataPosition
            } else {
                guard let size = next.size else { throw WireError("Unknown size on a leaf", at: offset) }
                try visit(.leaf(next))
                offset = next.dataPosition + size
            }
        }
        for frame in stack.reversed() { try visit(.end(frame.element, offset)) }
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
