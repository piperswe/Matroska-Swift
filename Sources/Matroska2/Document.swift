import Foundation

/// An index of element headers. Binary data, including blocks and attachments, stays in the source.
public final class IndexedElement {
    public let header: ElementHeader
    public fileprivate(set) var end: UInt64
    public fileprivate(set) var children: [IndexedElement] = []
    fileprivate let blockPrefix: Data?
    public var id: UInt32 { header.id }
    public var range: Range<UInt64> { header.position..<end }
    fileprivate init(_ header: ElementHeader, blockPrefix: Data?) {
        self.header = header
        self.blockPrefix = blockPrefix
        end = header.dataPosition + (header.size ?? 0)
    }
    public subscript(_ id: UInt32) -> IndexedElement? { children.first { $0.id == id } }
}

public struct MatroskaDocument {
    public let reader: EBMLReader
    public let roots: [IndexedElement]
    public let skippedRegions: [Range<UInt64>]
    let incompleteSegment: IndexedElement?

    public init(_ source: any ByteSource, recovering: Bool = false) throws {
        try self.init(source, recovering: recovering, cacheBlockPrefixes: false)
    }
    package init(_ source: any ByteSource, recovering: Bool, cacheBlockPrefixes: Bool = false,
                 stopBeforeFirstCluster: Bool = false) throws {
        enum ScanStop: Error { case firstCluster }
        reader = EBMLReader(source, schema: Matroska.schema)
        var roots: [IndexedElement] = []
        var stack: [IndexedElement] = []
        var skipped: [Range<UInt64>] = []
        var incompleteSegment: IndexedElement?
        var blockPrefix: Data?
        do {
            try reader.scan(recovering: recovering, knownChildrenOnlyIn: [0x1F43B675], rejectedLeafEnd: { header in
                guard header.id == 0xA3 || header.id == 0xA1, let size = header.size, size >= 5 else { return nil }
                let prefix = try source.exactly(at: header.dataPosition, count: 5)
                // The foundation block reader accepts track numbers encoded in one or two bytes.
                if prefix[0] & 0xC0 == 0 { return header.dataPosition + 5 }
                // Five bytes cover both supported track widths, the timestamp and the flags.
                if cacheBlockPrefixes { blockPrefix = prefix }
                return nil
            }, onSkipped: { skipped.append($0) }) { event in
                switch event {
                case .begin(let header), .leaf(let header):
                    if stopBeforeFirstCluster, header.id == 0x1F43B675,
                       stack.count == 1, let segment = stack.last, segment.id == 0x18538067 {
                        incompleteSegment = segment
                        throw ScanStop.firstCluster
                    }
                    let item = IndexedElement(header, blockPrefix: blockPrefix)
                    blockPrefix = nil
                    if let parent = stack.last { parent.children.append(item) } else { roots.append(item) }
                    if case .begin = event { stack.append(item) }
                case .end(_, let end): stack.removeLast().end = end
                }
            }
        } catch ScanStop.firstCluster {}
        self.roots = roots
        skippedRegions = skipped
        self.incompleteSegment = incompleteSegment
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
    package func blockPrefix(of node: IndexedElement) throws -> Data {
        if let prefix = node.blockPrefix { return prefix }
        return try reader.source.exactly(at: node.header.dataPosition, count: Int(min(11, node.header.size ?? 0)))
    }
    public func block(_ node: IndexedElement, limit: Int = 64 << 20) throws -> Block {
        guard node.id == 0xA3 || node.id == 0xA1 else { throw CoreError.invalidData }
        return try Block(reader.payload(of: node.header, limit: limit))
    }
    public func copy(_ node: IndexedElement, to output: FileHandle) throws {
        try reader.source.chunks(in: node.range) { try output.write(contentsOf: $0) }
    }
}
