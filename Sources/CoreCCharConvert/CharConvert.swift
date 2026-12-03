import Foundation
import CoreCBare

public enum CharacterConversion {
    public static func convert(_ bytes: Data, from source: String.Encoding, to destination: String.Encoding) throws -> Data {
        guard let text = String(data: bytes, encoding: source), let result = text.data(using: destination) else {
            throw CoreError.invalidData
        }
        return result
    }
}
