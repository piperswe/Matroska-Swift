public struct StringTable: Sendable {
    private var entries: [UInt32: [Int: String]] = [:]
    public init() {}
    public subscript(group: UInt32, id: Int) -> String? {
        get { entries[group]?[id] }
        set { entries[group, default: [:]][id] = newValue }
    }
}
