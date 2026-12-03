@_exported import EBML2

public enum Matroska {
    public static let schema: Schema = {
        let rows = schemaRows.utf8.split(separator: UInt8(ascii: "\n")).map { line in
            let fields = line.split(separator: UInt8(ascii: "\t"), omittingEmptySubsequences: false)
            let id = UInt32(String(decoding: fields[0].dropFirst(2), as: UTF8.self), radix: 16)!
            return (id, String(decoding: fields[1], as: UTF8.self), fields)
        }
        let ids = Dictionary(uniqueKeysWithValues: rows.map { ($0.1, $0.0) })
        let plus = UInt8(ascii: "+")
        return Schema(rows.compactMap { id, name, fields in
            let path = fields[2].split(separator: UInt8(ascii: "\\"))
            if let root = path.first, root.elementsEqual("EBML".utf8) { return nil }
            let parent = path.dropLast().last.flatMap { component in
                ids[String(decoding: component.drop(while: { $0 == plus }), as: UTF8.self)]
            }
            func text(_ index: Int) -> String { String(decoding: fields[index], as: UTF8.self) }
            func enabled(_ index: Int) -> Bool { fields[index].elementsEqual("1".utf8) }
            return ElementDefinition(id, name, ElementKind(rawValue: text(3))!,
                parent: parent, recursive: enabled(13) || path.last?.first == plus,
                defaultValue: fields[4].isEmpty ? nil : text(4), minimumCount: Int(text(5)) ?? 0,
                maximumCount: Int(text(6)), minimumVersion: Int(text(7)) ?? 1, maximumVersion: Int(text(8)),
                webM: enabled(9), divX: enabled(10), fixedSize: Int(text(11)),
                allowsUnknownSize: enabled(12), range: fields[14].isEmpty ? nil : text(14))
        })
    }()
}
