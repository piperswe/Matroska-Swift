import CoreCBare

public final class CoreNode {
    public let kind: FourCC
    public private(set) weak var parent: CoreNode?
    public private(set) var children: [CoreNode] = []
    public var properties: [FourCC: Property] = [:]
    public enum Property: Equatable, Sendable {
        case integer(Int64), text(String), bytes([UInt8]), flag(Bool)
    }
    public init(kind: FourCC) { self.kind = kind }
    public func append(_ node: CoreNode) throws {
        var ancestor: CoreNode? = self
        while let current = ancestor {
            if current === node { throw CoreError.invalidData }
            ancestor = current.parent
        }
        node.detach()
        children.append(node)
        node.parent = self
    }
    public func detach() {
        parent?.children.removeAll { $0 === self }
        parent = nil
    }
}

public final class NodeContext {
    private var factories: [FourCC: () -> CoreNode] = [:]
    public init() {}
    public func register(_ kind: FourCC, factory: @escaping () -> CoreNode) { factories[kind] = factory }
    public func make(_ kind: FourCC) -> CoreNode { factories[kind]?() ?? CoreNode(kind: kind) }
}
