public enum CoreError: Error, Equatable, Sendable {
    case endOfStream, invalidRange, invalidData, limitExceeded, unsupported
}

public struct FourCC: Hashable, Sendable {
    public let value: UInt32
    public init(_ value: UInt32) { self.value = value }
    public init?(_ text: String) {
        guard text.utf8.count == 4 else { return nil }
        value = text.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }
}
