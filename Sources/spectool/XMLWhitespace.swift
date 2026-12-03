import Foundation

#if os(macOS) || os(Linux)
// Foundation on Darwin can discard blank text nodes even with
// nodePreserveWhitespace. The legacy docs renderer needs those exact nodes.
enum XMLWhitespace {
    static func preserve(in data: Data) throws -> Data {
        let bytes = Array(data)
        let encodings: [([UInt8], String.Encoding, Int)] = [
            ([0, 0, 254, 255], .utf32BigEndian, 4), ([255, 254, 0, 0], .utf32LittleEndian, 4),
            ([254, 255], .utf16BigEndian, 2), ([255, 254], .utf16LittleEndian, 2),
            ([0, 0, 0, 60], .utf32BigEndian, 0), ([60, 0, 0, 0], .utf32LittleEndian, 0),
            ([0, 60], .utf16BigEndian, 0), ([60, 0], .utf16LittleEndian, 0)
        ]
        for (prefix, encoding, bom) in encodings where bytes.starts(with: prefix) {
            guard let text = String(data: data.dropFirst(bom), encoding: encoding),
                  let normalized = String(decoding: preserve(Array(text.utf8)), as: UTF8.self).data(using: encoding) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return Data(bytes.prefix(bom)) + normalized
        }
        return Data(preserve(bytes))
    }

    private static func preserve(_ input: [UInt8]) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(input.count)
        var start = 0
        var depth = 0
        while start < input.count {
            let markup = input[start...].firstIndex(of: 60) ?? input.endIndex
            let text = input[start..<markup]
            if depth > 0, !text.isEmpty, text.allSatisfy({ [9, 10, 13, 32].contains($0) }) {
                output.append(contentsOf: "<![CDATA[".utf8)
                output.append(contentsOf: text)
                output.append(contentsOf: "]]>".utf8)
            } else {
                output.append(contentsOf: text)
            }
            guard markup != input.endIndex else { break }
            let token = input[markup...]
            let end: Int
            if token.starts(with: "<!--".utf8) {
                end = after("-->", in: input, from: markup + 4)
            } else if token.starts(with: "<![CDATA[".utf8) {
                end = after("]]>", in: input, from: markup + 9)
            } else if token.starts(with: "<?".utf8) {
                end = after("?>", in: input, from: markup + 2)
            } else {
                let declaration = token.starts(with: "<!".utf8)
                end = markupEnd(in: input, from: markup + 1, declaration: declaration)
                if token.starts(with: "</".utf8) { depth = max(0, depth - 1) }
                else if !declaration, end >= markup + 3, input[end - 2] != 47 { depth += 1 }
            }
            output.append(contentsOf: input[markup..<end])
            start = end
        }
        return output
    }

    private static func after(_ delimiter: String, in input: [UInt8], from start: Int) -> Int {
        let pattern = Array(delimiter.utf8)
        var offset = start
        while pattern.count <= input.count - offset {
            if input[offset..<(offset + pattern.count)].elementsEqual(pattern) { return offset + pattern.count }
            offset += 1
        }
        return input.count
    }

    private static func markupEnd(in input: [UInt8], from start: Int, declaration: Bool) -> Int {
        var offset = start
        var quote: UInt8?
        var brackets = 0
        while offset < input.count {
            let byte = input[offset]
            if let delimiter = quote {
                if byte == delimiter { quote = nil }
            } else if byte == 34 || byte == 39 {
                quote = byte
            } else if declaration, input[offset...].starts(with: "<!--".utf8) {
                offset = after("-->", in: input, from: offset + 4)
                continue
            } else if declaration, byte == 91 {
                brackets += 1
            } else if declaration, byte == 93, brackets > 0 {
                brackets -= 1
            } else if byte == 62, brackets == 0 {
                return offset + 1
            }
            offset += 1
        }
        return input.count
    }
}
#endif
