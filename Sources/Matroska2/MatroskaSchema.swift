import Foundation
@_exported import EBML2

public enum Matroska {
    public static let schema: Schema = {
        let rows = schemaRows.split(separator: "\n").map {
            $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        }
        let ids = Dictionary(uniqueKeysWithValues: rows.map { ($0[1], UInt32($0[0].dropFirst(2), radix: 16)!) })
        return Schema(rows.compactMap { row in
            let path = row[2].split(separator: "\\").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "+")) }
            if path.first == "EBML" { return nil }
            return ElementDefinition(ids[row[1]]!, row[1], ElementKind(rawValue: row[3])!,
                parent: path.dropLast().last.flatMap { ids[$0] }, recursive: row[13] == "1" || row[2].split(separator: "\\").last?.first == "+",
                defaultValue: row[4].isEmpty ? nil : row[4], minimumCount: Int(row[5]) ?? 0,
                maximumCount: Int(row[6]), minimumVersion: Int(row[7]) ?? 1, maximumVersion: Int(row[8]),
                webM: row[9] == "1", divX: row[10] == "1", fixedSize: Int(row[11]),
                allowsUnknownSize: row[12] == "1", range: row[14].isEmpty ? nil : row[14])
        })
    }()
}
