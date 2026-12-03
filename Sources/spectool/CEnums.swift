// Ported from the upstream Matroska Foundation header schema transform.
// Copyright (c) 2008-2022, Matroska (non-profit organisation). BSD-3-Clause.
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

#if os(macOS) || os(Linux)
enum CEnums {
    private static let prefixes = [
        "ContentCompAlgo": "TRACK_ENCODING_COMP", "TrackType": "TRACK_TYPE", "StereoMode": "VIDEO_STEREO",
        "DisplayUnit": "DISPLAY_UNIT", "TransferCharacteristics": "TRANSFER", "TargetTypeValue": "TARGET_TYPE"
    ]
    private static let typeNames = [
        "ContentCompAlgo": "TrackEncodingCompAlgo", "ChromaSitingHorz": "ColourChromaSitingHorz",
        "ChromaSitingVert": "ColourChromaSitingVert", "ChapProcessTime": "ChapterProcessTime",
        "ContentSigAlgo": "ContentSignatureAlgo", "ContentEncAlgo": "ContentEncodingAlgo"
    ]
    private static let exactLabels = [
        "Header Stripping": "HeaderStrip", "display aspect ratio": "DisplayAspectRatio",
        "tff": "TopFieldFirst", "bff": "BottomFieldFirst",
        "tff (interleaved)": "TopFieldSwapped", "bff (interleaved)": "BottomFieldSwapped"
    ]

    static func render(_ element: XMLElement) -> String {
        let values = element.elements("restriction").flatMap { $0.elements("enum") }
        guard !values.isEmpty, element["type"] != "string" else { return "" }
        let name = element["name"]
        let path = element["path"]
        let video = path.contains("\\TrackEntry\\Video\\")
        let audio = path.contains("\\TrackEntry\\Audio\\")
        let prefix = asciiUppercase(prefixes[name] ?? ((video ? "VIDEO_" : "") + name))
        var result = "/**\n *\(clean(element.definition ?? "", title: true))\n */\ntypedef enum {\n"
        if name == "ContentCompAlgo" { result += "  MATROSKA_\(prefix)_NONE             = -1,\n" }
        for value in values {
            let label = label(value["label"])
            let number: String
            if name == "TrackType" {
                let raw = UInt64(value["value"]) ?? 0
                number = "0x" + (raw == 0 ? "" : String(raw, radix: 16, uppercase: true))
            } else { number = value["value"] }
            result += "  MATROSKA_\(prefix)_\(label) = \(number),"
            if let definition = value.definition { result += " // " + clean(definition, title: false) }
            result += "\n"
        }
        let type = typeNames[name] ?? ((video ? "Video" : audio ? "Audio" : "") + name)
        return result + "} Matroska\(type);\n\n"
    }

    private static func label(_ input: String) -> String {
        var text = input
        while true {
            if let exact = exactLabels[text] { text = exact; continue }
            if let replacement = replace(text) { text = replacement; continue }
            if let separator = [")", " collocated", " (", " /"].first(where: { text.contains($0) }),
               let range = text.range(of: separator) {
                text = String(text[..<range.lowerBound])
                continue
            }
            if let range = text.range(of: "__") { text.removeSubrange(range); continue }
            if let character = ["-", " ", "."].first(where: { text.contains($0) }) {
                text = text.replacingOccurrences(of: character, with: "_")
                continue
            }
            break
        }
        let upper = asciiUppercase(text)
        return upper + String(repeating: " ", count: max(0, 16 - upper.unicodeScalars.count))
    }

    private static func replace(_ text: String) -> String? {
        let leading = [
            ("top - bottom (left eye is first)", "top bottom"), ("top - bottom (right eye is first)", "bottom top"),
            ("anaglyph (cyan/red)", "anaglyph cyan red"), ("anaglyph (green/magenta)", "anaglyph green mag")
        ]
        if let (_, replacement) = leading.first(where: { text.contains($0.0) }) { return replacement }
        if let range = text.range(of: "side by side (") { return String(text[range.upperBound...]) }
        for (marker, ending) in [("(right eye is first)", "rl"), ("(left eye is first)", "lr")] {
            if let range = text.range(of: marker) { return String(text[..<range.lowerBound]) + ending }
        }
        if text.contains("left eye first") { return "left right" }
        if text.contains("right eye first") { return "right left" }
        for (marker, replacement) in [("column ", "col "), ("laced in one ", ""), ("The ", "")] {
            if let range = text.range(of: marker) {
                return String(text[..<range.lowerBound]) + replacement + String(text[range.upperBound...])
            }
        }
        let shortened = [
            ("during the ", "during"), ("before starting ", "before"), ("after playback ", "after"),
            ("Gamma 2.2 curve", "Gamma22"), ("Gamma 2.8 curve", "Gamma28"), ("ITU-R BT.709", "BT709"),
            ("ITU-R BT.2020 10 bit", "BT2020 10-bit"), ("ITU-R BT.2020 12 bit", "BT2020 12-bit"),
            ("ITU-R BT.2020", "BT2020"), ("ITU-R BT.1361", "BT1361 ECG"),
            ("Perceptual Quantization", "BT2100 PQ"), ("EBU Tech. 3213-E", "JEDEC_P22"),
            ("ITU-R BT.470BG", "BT470BG"), ("ITU-R BT.470M", "BT470M"), ("ITU-R BT.601 525", "BT601 525")
        ]
        if let (_, replacement) = shortened.prefix(3).first(where: { text.contains($0.0) }) { return replacement }
        if let range = text.range(of: "SMPTE ST ") {
            return "SMPTE " + String(text[..<range.lowerBound]) + String(text[range.upperBound...])
        }
        if let (_, replacement) = shortened.dropFirst(3).first(where: { text.contains($0.0) }) { return replacement }
        for (marker, ending) in [(" Non-constant Luminance", " NCL"), (" Constant Luminance", " CL")] {
            if let range = text.range(of: marker) {
                return String(text[..<range.lowerBound]) + String(text[range.upperBound...]) + ending
            }
        }
        return nil
    }

    private static func clean(_ input: String, title: Bool) -> String {
        let backtick = String(UnicodeScalar(96))
        var text = input
        var title = title
        while true {
            if let range = text.range(of: " [@!") ?? text.range(of: " [@?") {
                let rest = text[range.upperBound...]
                let end = rest.firstIndex(of: "]")
                let citation = end.map { String(rest[..<$0]) } ?? ""
                let remaining = end.map { String(rest[rest.index(after: $0)...]) } ?? ""
                text = String(text[..<range.lowerBound]) + (title ? " " + citation : " (" + citation + ")") + remaining
            } else if !title, let range = text.range(of: "; see usage notes") {
                text.removeSubrange(range)
            } else if let range = text.range(of: " " + backtick) {
                let rest = text[range.upperBound...]
                let end = rest.firstIndex(of: Character(backtick))
                let code = end.map { String(rest[..<$0]) } ?? ""
                let remaining = end.map { String(rest[rest.index(after: $0)...]) } ?? ""
                text = String(text[..<range.lowerBound]) + " " + code + remaining
                title = false
            } else {
                return title ? text : text.replacingOccurrences(of: "\n", with: " ")
            }
        }
    }

    private static func asciiUppercase(_ text: String) -> String {
        String(decoding: text.utf8.map { (97...122).contains($0) ? $0 - 32 : $0 }, as: UTF8.self)
    }
}
#endif
