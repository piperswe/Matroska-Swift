// Ported from the upstream Matroska Foundation documentation table transform.
// Copyright (c) 2008-2022, Matroska (non-profit organisation). BSD-3-Clause.
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

#if os(macOS) || os(Linux)
enum Documentation {
    private static let sections = [
        "0x1A45DFA3": ("LevelEBML", "EBML Header"),
        "0xEC": ("", "Global elements (used everywhere in the format)"),
        "0x18538067": ("LevelSegment", "Segment"),
        "0x114D9B74": ("MetaSeekInformation", "Meta Seek Information"),
        "0x1549A966": ("SegmentInformation", "Segment Information"),
        "0x1F43B675": ("LevelCluster", "Cluster"),
        "0x1654AE6B": ("LevelTrack", "Track"),
        "0x1C53BB6B": ("CueingData", "Cueing Data"),
        "0x1941A469": ("Attachment", "Attachment"),
        "0x1043A770": ("Chapters", "Chapters"),
        "0x1254C367": ("Tagging", "Tagging")
    ]
    private static let types = [
        "master": ("Master Elements", "m"), "integer": ("Signed Integer", "i"),
        "uinteger": ("Unsigned Integer", "u"), "date": ("Date", "d"), "float": ("Float", "f"),
        "string": ("String", "s"), "utf-8": ("UTF-8", "8"), "binary": ("Binary", "b")
    ]
    private static let columnTitles = [
        ("Level", "L"), ("Mandatory", "Ma"), ("Multiple", "Mu"), ("Range", "Rng"),
        ("Element Type", "T"), ("Version 1", "1"), ("Version 2", "2"), ("Version 3", "3"),
        ("Version 4", "4"), ("WebM", "W")
    ]
    private static let columns: String = {
        var output = "    <tr class=\"toptitle\">\n      <th style=\"white-space: nowrap\">Element Name</th>\n"
        for (title, short) in columnTitles {
            output += "      <th title=\"\(title)\">\n        <abbr title=\"\(title)\">\(short)</abbr>\n      </th>\n"
            if title == "Level" { output += "      <th style=\"white-space: nowrap\">EBML ID</th>\n" }
            if title == "Range" { output += "      <th>Default</th>\n" }
        }
        return output + "      <th>Description</th>\n    </tr>\n"
    }()

    static func render(_ root: XMLElement) -> String {
        let declaration = "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n"
        // The legacy stylesheet's element templates are unqualified. For
        // IETF schemas its built-in XML templates emit only descendant text.
        guard root.name == "table", root.uri?.isEmpty != false else {
            let content = descendantText(root)
            return declaration + (content.isEmpty ? "" : content + "\n")
        }
        let rows = root.elements("element").filter { $0.uri?.isEmpty != false }.map(row).joined()
        return declaration + "<table>\n  <tbody>\n" + rows + columns + "  </tbody>\n</table>\n"
    }

    private static func descendantText(_ root: XMLElement) -> String {
        var output = ""
        var pending = Array((root.children ?? []).reversed())
        while let node = pending.popLast() {
            if node.kind == .text { output += escaped(node.stringValue ?? "") }
            if node.kind == .element { pending.append(contentsOf: (node.children ?? []).reversed()) }
        }
        return output
    }

    private static func row(_ element: XMLElement) -> String {
        let id = element["id"]
        var output = ""
        if let (anchor, title) = sections[id] {
            let attribute = anchor.isEmpty ? "" : " id=\"\(anchor)\""
            output += columns + "    <tr>\n      <th colspan=\"14\"\(attribute)>\(title)</th>\n    </tr>\n"
        }

        let level = element["level"]
        let minimum = element.value("minver")
        let maximum = element.value("maxver")
        let noVersion = minimum == nil || minimum == "0"
        let rowClass = noVersion || maximum != nil ? "version2" : level == "-1" ? "level1" : "level" + level
        output += "    <tr id=\"\(escaped(element["name"], attribute: true))\" class=\"\(escaped(rowClass, attribute: true))\">\n"
        output += cell(element["name"])
        output += cell((level == "-1" ? "g" : level) + (element["recursive"] == "1" ? "+" : ""))

        let digits = Array(id.dropFirst(2).prefix(8))
        let bytes = stride(from: 0, to: digits.count & ~1, by: 2).map { "[\(String(digits[$0..<($0 + 2)]))]" }
        output += cell(bytes.joined(), attributes: Double(level) == 0 ? " style=\"white-space: nowrap\"" : "")
        output += element["mandatory"] == "1" ? cell("mand.") : cell("-", attributes: " class=\"unset\"")
        output += element["multiple"] == "1" ? cell("mult.") : cell("-", attributes: " class=\"unset\"")
        for key in ["range", "default"] {
            output += element.value(key).map { cell($0) } ?? cell("-", attributes: " class=\"unset\"")
        }
        if let (title, symbol) = types[element["type"]] {
            output += "      <td>\n        <abbr title=\"\(title)\">\(symbol)</abbr>\n      </td>\n"
        } else {
            output += "      <td>\n        <abbr class=\"unset\">ERROR</abbr>\n      </td>\n"
        }
        let flagNot = " class=\"flagnot\""
        for version in 1...4 {
            if noVersion { output += cell("") }
            else if (version < 4 || maximum == nil), Double(minimum ?? "") ?? .infinity <= Double(version) {
                output += cell("*")
            } else { output += cell("", attributes: flagNot) }
        }
        let webm = element.value("webm")
        if (minimum == nil && maximum == nil) || minimum == "0" || maximum == "0" { output += cell("") }
        else if webm == "0" || maximum != nil || (webm != "1" && minimum == "4") {
            output += cell("", attributes: flagNot)
        } else { output += cell("*") }
        return output + description(element) + "    </tr>\n"
    }

    private static func cell(_ content: String, attributes: String = "") -> String {
        if content.isEmpty { return "      <td\(attributes)/>\n" }
        return "      <td\(attributes)>\(escaped(content))</td>\n"
    }

    private static func description(_ element: XMLElement) -> String {
        let children = element.children ?? []
        guard !children.isEmpty else { return cell("") }
        if children.contains(where: { $0.kind == .text }) {
            return "      <td>" + children.map(compact).joined() + "</td>\n"
        }
        let content = children.map { serialized($0, pretty: true) }
            .map { $0.split(separator: "\n", omittingEmptySubsequences: false).map { "        " + $0 }.joined(separator: "\n") }
        return "      <td>\n" + content.joined(separator: "\n") + "\n      </td>\n"
    }

    private static func compact(_ node: XMLNode) -> String {
        if node.kind == .text { return escaped(node.stringValue ?? "") }
        return serialized(node, pretty: false)
    }

    private static func serialized(_ node: XMLNode, pretty: Bool) -> String {
        let options: XMLNode.Options = pretty ? [.nodeCompactEmptyElement, .nodePrettyPrint] : .nodeCompactEmptyElement
        let text = node.xmlString(options: options)
        var result = ""
        var position = text.startIndex
        while let start = text.range(of: "<![CDATA[", range: position..<text.endIndex),
              let end = text.range(of: "]]>", range: start.upperBound..<text.endIndex) {
            result += text[position..<start.lowerBound]
            result += escaped(String(text[start.upperBound..<end.lowerBound]))
            position = end.upperBound
        }
        result += text[position...]
        return result
    }

    private static func escaped(_ input: String, attribute: Bool = false) -> String {
        var output = ""
        for scalar in input.unicodeScalars {
            switch scalar {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            case "\"": output += attribute ? "&quot;" : "\""
            case "\t" where attribute: output += "&#9;"
            case "\n" where attribute: output += "&#10;"
            case "\r": output += "&#13;"
            default: output.unicodeScalars.append(scalar)
            }
        }
        return output
    }
}
#endif
