import Foundation

public enum ElementValue: Equatable, Sendable {
    case unsigned(UInt64), signed(Int64), float32(Float), float64(Double), string(String), date(Int64), binary(Data)

    public init(bytes: Data, kind: ElementKind) throws {
        func number() throws -> UInt64 {
            guard bytes.count <= 8 else { throw CoreError.invalidData }
            return bytes.reduce(0) { $0 << 8 | UInt64($1) }
        }
        switch kind {
        case .master: throw CoreError.invalidData
        case .uinteger: self = try .unsigned(number())
        case .integer, .date:
            guard kind != .date || bytes.count == 8 || bytes.isEmpty else { throw CoreError.invalidData }
            var raw = try number()
            if let first = bytes.first, first >= 128, bytes.count < 8 { raw |= UInt64.max << (bytes.count * 8) }
            let value = Int64(bitPattern: raw)
            self = kind == .date ? .date(value) : .signed(value)
        case .float:
            switch bytes.count {
            case 0: self = .float32(0)
            case 4: self = try .float32(Float(bitPattern: UInt32(number())))
            case 8: self = try .float64(Double(bitPattern: number()))
            default: throw CoreError.invalidData
            }
        case .string, .utf8:
            guard let text = String(data: bytes.prefix(while: { $0 != 0 }), encoding: kind == .string ? .ascii : .utf8) else {
                throw CoreError.invalidData
            }
            self = .string(text)
        case .binary: self = .binary(bytes)
        }
    }

    public var bytes: Data {
        switch self {
        case .unsigned(let value): return integerBytes(value, width: max(1, (64 - value.leadingZeroBitCount + 7) / 8))
        case .signed(let value):
            let magnitude = value >= 0 ? UInt64(value) : UInt64(bitPattern: ~value)
            return integerBytes(UInt64(bitPattern: value), width: (65 - magnitude.leadingZeroBitCount + 7) / 8)
        case .float32(let value): return integerBytes(UInt64(value.bitPattern), width: 4)
        case .float64(let value): return integerBytes(value.bitPattern, width: 8)
        case .date(let value): return integerBytes(UInt64(bitPattern: value), width: 8)
        case .string(let text): return Data(text.utf8)
        case .binary(let data): return data
        }
    }
}
public enum EBMLWriter {
    public static func header(id: UInt32, size: UInt64?, sizeWidth: Int? = nil) throws -> Data {
        let bytes = integerBytes(UInt64(id), width: max(1, (32 - id.leadingZeroBitCount + 7) / 8))
        guard try VInt(bytes).width == bytes.count else { throw CoreError.invalidData }
        return try bytes + VInt.encode(size, width: sizeWidth)
    }
    public static func element(_ id: UInt32, _ data: Data, sizeWidth: Int? = nil) throws -> Data {
        try header(id: id, size: UInt64(data.count), sizeWidth: sizeWidth) + data
    }
    public static func value(_ id: UInt32, _ value: ElementValue) throws -> Data { try element(id, value.bytes) }
}
