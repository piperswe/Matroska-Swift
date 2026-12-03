public enum ElementKind: String, Sendable {
    case master, uinteger, integer, float, string, utf8 = "utf-8", binary, date
}

public struct ElementDefinition: Sendable {
    public let id: UInt32
    public let name: String
    public let kind: ElementKind
    public let parent: UInt32?
    public let recursive: Bool
    public let defaultValue: String?
    public let minimumCount: Int
    public let maximumCount: Int?
    public let minimumVersion: Int
    public let maximumVersion: Int?
    public let webM: Bool
    public let divX: Bool
    public let fixedSize: Int?
    public let allowsUnknownSize: Bool
    public let range: String?
    public init(_ id: UInt32, _ name: String, _ kind: ElementKind, parent: UInt32? = nil,
                recursive: Bool = false, defaultValue: String? = nil, minimumCount: Int = 0,
                maximumCount: Int? = nil, minimumVersion: Int = 1, maximumVersion: Int? = nil,
                webM: Bool = true, divX: Bool = false, fixedSize: Int? = nil,
                allowsUnknownSize: Bool = false, range: String? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.parent = parent
        self.recursive = recursive
        self.defaultValue = defaultValue
        self.minimumCount = minimumCount
        self.maximumCount = maximumCount
        self.minimumVersion = minimumVersion
        self.maximumVersion = maximumVersion
        self.webM = webM
        self.divX = divX
        self.fixedSize = fixedSize
        self.allowsUnknownSize = allowsUnknownSize
        self.range = range
    }
}
public struct Schema: Sendable {
    public let elements: [UInt32: ElementDefinition]
    public init(_ additional: [ElementDefinition] = []) {
        var elements = Dictionary(uniqueKeysWithValues: Self.base.map { ($0.id, $0) })
        for element in additional { elements[element.id] = element }
        self.elements = elements
    }
    public func allows(_ id: UInt32, under parent: UInt32?) -> Bool {
        if id == 0xEC || id == 0xBF { return true }
        guard let element = elements[id] else { return true }
        return element.parent == parent || (element.recursive && id == parent)
    }
    public static let header: UInt32 = 0x1A45DFA3
    public static let base: [ElementDefinition] = {
        let fields: [(UInt32, String, String)] = [(0x4286,"EBMLVersion","1"),(0x42F7,"EBMLReadVersion","1"),
            (0x42F2,"EBMLMaxIdLength","4"),(0x42F3,"EBMLMaxSizeLength","8"),(0x4282,"EBMLDocType","matroska"),
            (0x4287,"EBMLDocTypeVersion","1"),(0x4285,"EBMLDocTypeReadVersion","1")]
        return [.init(header, "EBMLHead", .master), .init(0xEC, "EBMLVoid", .binary), .init(0xBF, "EBMLCrc32", .binary, fixedSize: 4)]
            + fields.map { .init($0.0, $0.1, $0.0 == 0x4282 ? .string : .uinteger,
                                 parent: header, defaultValue: $0.2, minimumCount: 1, maximumCount: 1) }
    }()
}
