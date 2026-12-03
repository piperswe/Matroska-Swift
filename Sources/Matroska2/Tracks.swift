import Foundation
import VorbisTiming

public struct Track: Sendable {
    public struct Encoding: Sendable {
        public let order, scope: UInt64
        public let compression: ContentCompression?
        public let settings: Data
        public init(order: UInt64, scope: UInt64, compression: ContentCompression?, settings: Data = Data()) {
            self.order = order
            self.scope = scope
            self.compression = compression
            self.settings = settings
        }
    }
    public let number, uid, type: UInt64
    public let codec: String
    public let codecPrivate: Data
    public let encodings: [Encoding]
    public let sampleRate: Double?
    public let defaultDuration: UInt64?
    public init(number: UInt64, uid: UInt64, type: UInt64, codec: String, codecPrivate: Data = Data(),
                encodings: [Encoding] = [], sampleRate: Double? = nil, defaultDuration: UInt64? = nil) {
        self.number = number
        self.uid = uid
        self.type = type
        self.codec = codec
        self.codecPrivate = codecPrivate
        self.encodings = encodings
        self.sampleRate = sampleRate
        self.defaultDuration = defaultDuration
    }
    public func decode(_ bytes: Data, scope: UInt64 = 1, limit: Int = 64 << 20) throws -> Data {
        var result = bytes
        for encoding in encodings.reversed() where encoding.scope & scope != 0 {
            guard let compression = encoding.compression else { throw CoreError.unsupported }
            result = try compression.decode(result, settings: encoding.settings, limit: limit)
        }
        return result
    }
    public func vorbisTiming() throws -> VorbisTiming {
        let data = try decode(codecPrivate, scope: 2)
        guard codec == "A_VORBIS", data.first == 2 else { throw CoreError.invalidData }
        var cursor = 1, lengths: [Int] = []
        for _ in 0..<2 {
            var length = 0
            while true {
                guard cursor < data.count else { throw CoreError.invalidData }
                let byte = Int(data[cursor])
                cursor += 1
                length += byte
                if byte < 255 { break }
            }
            lengths.append(length)
        }
        let offset = cursor + lengths[0] + lengths[1]
        guard offset <= data.count else { throw CoreError.invalidData }
        return try VorbisTiming(identification: data.subdata(in: cursor..<(cursor + lengths[0])),
                                setup: data.subdata(in: offset..<data.count))
    }
}

extension MatroskaDocument {
    public func tracks(in segment: IndexedElement) throws -> [Track] {
        try (segment[0x1654AE6B]?.children ?? []).filter { $0.id == 0xAE }.map { entry in
            guard let number = try unsigned(entry[0xD7]), let uid = try unsigned(entry[0x73C5]),
                  let type = try unsigned(entry[0x83]), let codec = try text(entry[0x86]) else { throw CoreError.invalidData }
            let encodings = try (entry[0x6D80]?.children ?? []).filter { $0.id == 0x6240 }.map { node in
                let compression = node[0x5034]
                let algorithm = try unsigned(compression?[0x4254], default: 0)!
                let encrypted = try unsigned(node[0x5033], default: 0) != 0
                return try Track.Encoding(order: unsigned(node[0x5031], default: 0)!, scope: unsigned(node[0x5032], default: 1)!,
                    compression: encrypted ? nil : ContentCompression(rawValue: algorithm),
                    settings: compression?[0x4255].map { try reader.payload(of: $0.header) } ?? Data())
            }.sorted { $0.order < $1.order }
            let rate: Double?
            switch try entry[0xE1]?[0xB5].map({ try value($0) }) {
            case .float32(let hz): rate = Double(hz)
            case .float64(let hz): rate = hz
            default: rate = nil
            }
            return try Track(number: number, uid: uid, type: type, codec: codec,
                codecPrivate: entry[0x63A2].map { try reader.payload(of: $0.header) } ?? Data(),
                encodings: encodings, sampleRate: rate, defaultDuration: unsigned(entry[0x23E383]))
        }
    }
}
