import Foundation

/// An index of element headers. Binary data, including blocks and attachments, stays in the source.
public final class IndexedElement {
    public let header: ElementHeader
    public fileprivate(set) var end: UInt64
    public fileprivate(set) var children: [IndexedElement] = []
    public var id: UInt32 { header.id }
    public var range: Range<UInt64> { header.position..<end }
    fileprivate init(_ header: ElementHeader) {
        self.header = header
        end = header.dataPosition + (header.size ?? 0)
    }
    public subscript(_ id: UInt32) -> IndexedElement? { children.first { $0.id == id } }
}

public struct MatroskaDocument {
    public let reader: EBMLReader
    public let roots: [IndexedElement]
    public let skippedRegions: [Range<UInt64>]
    public init(_ source: any ByteSource, recovering: Bool = false) throws {
        reader = EBMLReader(source, schema: Matroska.schema)
        var roots: [IndexedElement] = []
        var stack: [IndexedElement] = []
        var skipped: [Range<UInt64>] = []
        try reader.scan(recovering: recovering, knownChildrenOnlyIn: [0x1F43B675], rejectedLeafEnd: { header in
            guard header.id == 0xA3 || header.id == 0xA1, let size = header.size, size >= 5 else { return nil }
            let prefix = try source.exactly(at: header.dataPosition, count: 5)
            // The foundation block reader accepts track numbers encoded in one or two bytes.
            return prefix[0] & 0xC0 == 0 ? header.dataPosition + 5 : nil
        }, onSkipped: { skipped.append($0) }) { event in
            switch event {
            case .begin(let header), .leaf(let header):
                let item = IndexedElement(header)
                if let parent = stack.last { parent.children.append(item) } else { roots.append(item) }
                if case .begin = event { stack.append(item) }
            case .end(_, let end): stack.removeLast().end = end
            }
        }
        self.roots = roots
        skippedRegions = skipped
    }
    public func value(_ node: IndexedElement) throws -> ElementValue {
        try ElementValue(bytes: reader.payload(of: node.header), kind: reader.schema.elements[node.id]?.kind ?? .binary)
    }
    public func unsigned(_ node: IndexedElement?, default fallback: UInt64? = nil) throws -> UInt64? {
        guard let node else { return fallback }
        guard case .unsigned(let value) = try value(node) else { throw CoreError.invalidData }
        return value
    }
    public func text(_ node: IndexedElement?) throws -> String? {
        guard let node else { return nil }
        guard case .string(let value) = try value(node) else { throw CoreError.invalidData }
        return value
    }
    public func block(_ node: IndexedElement, limit: Int = 64 << 20) throws -> Block {
        guard node.id == 0xA3 || node.id == 0xA1 else { throw CoreError.invalidData }
        return try Block(reader.payload(of: node.header, limit: limit))
    }
    public func copy(_ node: IndexedElement, to output: FileHandle) throws {
        try reader.source.chunks(in: node.range) { try output.write(contentsOf: $0) }
    }
}
