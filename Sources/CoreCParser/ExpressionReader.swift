/// A cursor over UTF-8 expression text. Failed numeric reads leave the cursor at the token start.
public struct ExpressionReader<Bytes: Collection> where Bytes.Element == UInt8 {
    public let bytes: Bytes
    public private(set) var index: Bytes.Index
    public init(_ bytes: Bytes) { self.bytes = bytes; self.index = bytes.startIndex }
    public var remaining: Bytes.SubSequence { bytes[index...] }

    public mutating func skipWhitespace() {
        while index != bytes.endIndex && [9,10,13,32].contains(bytes[index]) { bytes.formIndex(after:&index) }
    }
    public mutating func consume(_ token: UInt8, skippingWhitespace: Bool = true) -> Bool {
        if skippingWhitespace { skipWhitespace() }
        guard index != bytes.endIndex && bytes[index] == token else { return false }
        bytes.formIndex(after:&index)
        return true
    }
    public mutating func integer(digits: Int? = nil) -> Int64? {
        var next = index
        guard next != bytes.endIndex else { return nil }
        let negative = bytes[next] == 45
        if negative || bytes[next] == 43 { bytes.formIndex(after:&next) }
        var value: Int64 = 0, count = 0
        while next != bytes.endIndex, count < (digits ?? Int.max), (48...57).contains(bytes[next]) {
            let digit = Int64(bytes[next]-48)
            let (scaled,overflow) = value.multipliedReportingOverflow(by:10)
            let (sum,overflow2) = scaled.addingReportingOverflow(negative ? -digit : digit)
            guard !overflow && !overflow2 else { return nil }
            value = sum
            count += 1
            bytes.formIndex(after:&next)
        }
        guard count > 0, digits == nil || count == digits else { return nil }
        index = next
        return value
    }
}
