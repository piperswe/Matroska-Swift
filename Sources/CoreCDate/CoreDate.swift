import Foundation

public struct EBMLDate: Equatable, Sendable {
    public let nanoseconds: Int64
    public init(nanoseconds: Int64) { self.nanoseconds = nanoseconds }
    public var date: Date { Date(timeIntervalSinceReferenceDate: Double(nanoseconds) / 1_000_000_000) }
}
