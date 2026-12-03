import Foundation

/// Core-C paths can name a local file or a stream using a protocol such as mem://.
public struct CorePath: Sendable {
    public let text: String
    public let scheme: String
    public let prefix: String
    public let remainder: String
    public let hasHost: Bool

    public init(_ text: String) {
        self.text = text
        if let colon = text.firstIndex(of: ":"), text[colon...].hasPrefix("://") {
            let start = text.index(colon, offsetBy: 3)
            prefix = String(text[..<start])
            scheme = String(text[..<colon].drop(while: { " \t\r\n".contains($0) }))
            remainder = String(text[start...])
            let local = ["file","con","res","root","mem","pose","vol","slot","simu","local","sdcard"]
            let protocolName = scheme.lowercased()
            hasHost = !local.contains(where: { protocolName.hasPrefix($0) })
        } else {
            scheme = "file"
            prefix = ""
            remainder = text
            hasHost = false
        }
    }
    private static func slash(_ c: Character) -> Bool { c == "/" || c == "\\" }
    public var parts: (directory: String, filename: String, stem: String, ext: String) {
        let directory: String
        var filename: String
        if let last = remainder.lastIndex(where: Self.slash) {
            directory = prefix + remainder[..<last]
            filename = String(remainder[remainder.index(after: last)...])
        } else {
            directory = hasHost ? text : prefix
            filename = hasHost ? "" : remainder
        }
        if scheme.lowercased() == "http", let hash = filename.lastIndex(of: "#") { filename.removeSubrange(hash...) }
        guard let dot = filename.lastIndex(of: ".") else { return (directory,filename,filename,"") }
        let ext = filename[filename.index(after: dot)...]
        return (directory,filename,String(filename[..<dot]),ext.isEmpty ? "." : String(ext))
    }
    public var removingDelimiter: String {
        text.count > 1 && !remainder.isEmpty && text.hasSuffix("/") ? String(text.dropLast()) : text
    }
    public var parent: (path: String, last: String)? {
        guard !text.isEmpty else { return nil }
        let path = CorePath(removingDelimiter)
        if let slash = path.remainder.lastIndex(where: Self.slash) {
            var dir = path.remainder[..<slash]
            while let last = dir.last, Self.slash(last) { dir = dir.dropLast() }
            return (path.prefix + dir,String(path.remainder[path.remainder.index(after: slash)...]))
        }
        if path.scheme.lowercased() == "smb" { return (path.prefix,path.prefix) }
        if path.hasHost && path.scheme.lowercased() != "upnp" { return nil }
        return path.remainder.isEmpty ? ("",path.text) : (path.prefix,path.remainder)
    }
    private var authority: String { prefix + (hasHost ? String(remainder.prefix { !Self.slash($0) }) : "") }
    public var normalized: String { prefix.isEmpty ? text : text.replacingOccurrences(of: "\\", with: "/") }
    public func absolute(relativeTo base: CorePath?) -> String {
        guard let base else { return normalized }
        let leading = text.prefix(while: Self.slash).count
        if !base.prefix.isEmpty && leading == 1 {
            return CorePath(base.authority + (base.hasHost ? text : String(text.dropFirst()))).normalized
        }
        let drive = text.dropFirst().hasPrefix(":") && (text.count == 2 || text.dropFirst(2).hasPrefix("\\"))
        guard prefix.isEmpty, leading == 0, !drive else { return normalized }
        let delimiter = base.remainder.isEmpty || base.text.hasSuffix("/") ? "" : "/"
        return CorePath(base.text + delimiter + text).normalized
    }
    public func relative(to base: CorePath) -> String {
        func tail(_ path: String, after prefix: String) -> Substring? {
            let start = path.prefix(prefix.count)
            guard start.compare(prefix, options: .caseInsensitive) == .orderedSame else { return nil }
            let rest = path.dropFirst(start.count)
            guard let first = rest.first, Self.slash(first) else { return nil }
            return rest
        }
        var source = text, root = base.text
        if !base.prefix.isEmpty, let rest = tail(text,after: base.authority) {
            source = String(rest)
            root = String(root.dropFirst(base.authority.count))
        }
        return tail(source,after: root).map { String($0.dropFirst()) } ?? source
    }
    public var reduced: String {
        let rooted = remainder.hasPrefix("/"), trailing = remainder.hasSuffix("/")
        var components: [Substring] = []
        for part in remainder.split(separator: "/") {
            if part == "..", let previous = components.last, previous != ".." { components.removeLast() }
            else { components.append(part) }
        }
        let body = components.joined(separator: "/")
        return prefix + (rooted ? "/" : "") + body + (trailing && !body.isEmpty ? "/" : "")
    }
    public func extensionType(in list: String) -> UInt8? {
        let ext = parts.ext.prefix { $0 != "?" }
        for entry in list.split(separator: ";") {
            if let split = entry.firstIndex(of: ":"), entry[..<split].lowercased() == ext.lowercased() {
                return entry[entry.index(after: split)...].utf8.first
            }
        }
        return nil
    }
}
