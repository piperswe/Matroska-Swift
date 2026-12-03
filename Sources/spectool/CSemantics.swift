// Ported from the upstream Matroska Foundation C and header schema transforms.
// Copyright (c) 2008-2022, Matroska (non-profit organisation). BSD-3-Clause.
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

#if os(macOS) || os(Linux)
struct CSemantics {
    let elements: [XMLElement]
    private let groups: [String: [XMLElement]]

    init(elements: [XMLElement]) {
        self.elements = elements
        groups = Dictionary(grouping: elements) { element in
            let path = element.normalizedPath
            return path.hasSuffix("\\" + element["name"]) ? String(path.dropLast(element["name"].count + 1)) : ""
        }
    }

    func implementation() -> String {
        let nodes = postorder()
        var result = banner(suffix: "c", year: 2020)
            + "#include \"matroska2/matroska.h\"\n#include \"matroska2/matroska_sem.h\"\n#include \"matroska2/matroska_classes.h\"\n\n"
        for node in nodes {
            let name = node.contextName
            result += "ebml_context MATROSKA_Context\(name);\n"
            result += "const ebml_context *MATROSKA_getContext\(name)(void) { return &MATROSKA_Context\(name); }\n"
        }
        for node in nodes where node["type"] == "master" {
            result += "\nconst ebml_semantic EBML_Semantic\(node.contextName)[] = {\n"
            if node["recursive"] == "1" { result += semantic(node, recursive: true) }
            for child in groups[node.normalizedPath] ?? [] { result += semantic(child, recursive: false) }
            result += "    {0, 0, NULL ,0} // end of the table\n};\n"
        }
        result += "\nvoid MATROSKA_InitSemantic(void)\n{\n"
        for node in nodes { result += definition(node) }
        return result + "}\n"
    }

    func header() -> String {
        var result = banner(suffix: "h", year: 2022)
            + "#include \"matroska2/matroska.h\"\n\n#ifndef MATROSKA_SEMANTIC_H\n#define MATROSKA_SEMANTIC_H\n\n"
            + "void MATROSKA_InitSemantic(void);\n\n"
        for node in postorder() {
            result += "MATROSKA_DLL const ebml_context *MATROSKA_getContext\(node.contextName)(void);\n"
            if node["type"] == "master" { result += "\n" }
        }
        let prioritized = ["TrackType", "ContentCompAlgo"]
        let ordered = prioritized.flatMap { name in elements.filter { $0["name"] == name } }
            + elements.filter { !prioritized.contains($0["name"]) }
        for element in ordered { result += CEnums.render(element) }
        return result + "#endif // MATROSKA_SEMANTIC_H\n"
    }

    private func postorder() -> [XMLElement] {
        guard let root = elements.first(where: { $0["path"] == "\\Segment" }) else {
            // The original templates emit one empty context declaration when Segment is absent.
            return [XMLElement(name: "element")]
        }
        var nodes: [XMLElement] = []
        var pending = [(root, false)]
        while let (node, visited) = pending.popLast() {
            if visited {
                nodes.append(node)
            } else {
                pending.append((node, true))
                if node["type"] == "master" {
                    pending.append(contentsOf: (groups[node.normalizedPath] ?? []).reversed().map { ($0, false) })
                }
            }
        }
        return nodes
    }

    private func banner(suffix: String, year: Int) -> String {
        """
        /*
         * DO NOT EDIT, GENERATED WITH schema_2_matroska_sem_\(suffix).xsl
         * https://github.com/Matroska-Org/foundation-source/tree/master/spectool
         *
         * Copyright (c) 2008-\(year), Matroska (non-profit organisation)
         * SPDX-License-Identifier: BSD-3-Clause
         */

        """
    }

    private func semantic(_ node: XMLElement, recursive: Bool) -> String {
        let required = !recursive && !node["minOccurs"].isEmpty && node["minOccurs"] != "0" ? 1 : 0
        let unique = node["recurring"] != "1" && node["maxOccurs"] == "1" ? 1 : 0
        let minimum = Double(node["minver"])
        let maximum = Double(node["maxver"])
        let extensions = node.elements("extension")
        let webm = extensions.contains { $0["webm"] == "1" }
        let divxAllowed = extensions.contains { $0["divx"] == "1" }
        let divxDenied = extensions.contains { $0["divx"] == "0" }
        let hasDivx = extensions.contains { $0.value("divx") != nil }
        func excluded(_ version: Int) -> Bool {
            (maximum ?? .infinity) < Double(version) || (minimum ?? -.infinity) > Double(version)
        }
        var profiles = ""
        if (node.value("minver") == nil || (minimum ?? .infinity) < 2), webm, !hasDivx || divxAllowed {
            profiles += "0"
        }
        for version in 1...5 where excluded(version) {
            if version > 1 && excluded(version - 1) { profiles += "|" }
            profiles += "PROFILE_MATROSKA_V\(version)"
        }
        if divxDenied || (!divxAllowed && ((maximum ?? .infinity) < 2 || (minimum ?? -.infinity) > 1)) {
            if node.value("maxver") != nil || (minimum ?? -.infinity) > 1 { profiles += "|" }
            profiles += "PROFILE_DIVX"
        }
        if !webm {
            if node.value("maxver") != nil || (minimum ?? -.infinity) > 1 || divxDenied { profiles += "|" }
            profiles += "PROFILE_WEBM"
        }
        let comment = recursive ? " // recursive" : ""
        return "    {\(required), \(unique), &MATROSKA_Context\(node.contextName), \(profiles)},\(comment)\n"
    }

    private func definition(_ node: XMLElement) -> String {
        let name = node["name"]
        let context = node.contextName
        let initial = node.value("default")
        var value = "0, 0, "
        var children = "NULL"
        let type: String
        switch node["type"] {
        case "master":
            let classes = ["AttachedFile": "MATROSKA_ATTACHMENT", "Cluster": "MATROSKA_CLUSTER",
                           "BlockGroup": "MATROSKA_BLOCKGROUP", "CuePoint": "MATROSKA_CUEPOINT",
                           "Seek": "MATROSKA_SEEKPOINT", "TrackEntry": "MATROSKA_TRACKENTRY"]
            type = classes[name] ?? "EBML_MASTER"
            children = "EBML_Semantic" + name
        case "binary":
            switch name {
            case "FileData": type = "MATROSKA_BIGBINARY"
            case "Block", "SimpleBlock": type = "MATROSKA_BLOCK"
            default: type = Double(node["length"]) == 16 ? "MATROSKA_SEGMENTUID" : "EBML_BINARY"
            }
        case "uinteger", "integer":
            type = node["type"] == "integer" ? "EBML_SINTEGER" : node["range"] == "0-1" ? "EBML_BOOLEAN" : "EBML_INTEGER"
            if let initial, let number = Double(initial.trimmingCharacters(in: .whitespacesAndNewlines)), !number.isNaN {
                value = "1, \(initial), "
            }
        case "utf-8", "string":
            type = node["type"] == "utf-8" ? "EBML_UNISTRING" : "EBML_STRING"
            if let initial { value = "1, (intptr_t)\"\(initial)\", " }
        case "float":
            type = "EBML_FLOAT"
            if let initial, initial.hasPrefix("0x") {
                let literals = ["0x1p+0": "1, ", "0x0p+0": "0, ", "0x1.f4p+12": "8000, "]
                value = "1, " + (literals[initial] ?? ", (intptr_t)\(initial)")
            }
        case "date": type = "EBML_DATE"
        default: return ""
        }
        let variable = node["type"] == "master" ? name : context
        return "    MATROSKA_Context\(variable) = (ebml_context) {\(node["id"]), \(type)_CLASS, "
            + value + "\"\(context)\", \(children), EBML_getSemanticGlobals()};\n"
    }
}
#endif
