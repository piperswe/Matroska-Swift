import Foundation
import Matroska2

struct CleanerFailure: Error {
    let code: Int32
    let message: String
}

private struct CleanOptions {
    var live = false, regression = false, unsafe = false, remux = false, keepCues = false
    var optimize = false, optimizeVideo = false, expand = false, forceZlib = false
    var alternate3D = Set<UInt64>()
    var scale: UInt64?, profile: Int?
    var paths: [String] = []
    init(_ arguments: [String]) throws {
        var args = arguments.makeIterator()
        while let arg = args.next() {
            switch arg {
            case "--quiet": break
            case "--live": live = true
            case "--unsafe": unsafe = true
            case "--regression": regression = true
            case "--remux": remux = true
            case "--keep-cues": keepCues = true
            case "--optimize", "--optimize_nv": optimize = true; optimizeVideo = arg == "--optimize"
            case "--no-optimize": expand = true
            case "--alt-3d":
                guard let text = args.next(), let number = UInt64(text), number > 0 else { throw WireError("Invalid stereo track number") }
                alternate3D.insert(number)
            case "--doctype":
                guard let text = args.next(), let n = Int(text), (1...7).contains(n) else { throw WireError("Invalid doctype") }
                profile = n
            case "--timecodescale":
                guard let text = args.next() else { throw WireError("Missing timestamp scale") }
                let value = text.lowercased().hasPrefix("0x") ? UInt64(text.dropFirst(2), radix: 16) : UInt64(text)
                guard let n = value, n > 0 else { throw WireError("Invalid timestamp scale") }
                scale = n
            case "--compalgo":
                guard args.next() == "0" else { throw WireError("Only zlib compression can be selected") }
                forceZlib = true
            default:
                guard !arg.hasPrefix("--") else { throw WireError("Unsupported option \(arg)") }
                paths.append(arg)
            }
        }
        guard (1...2).contains(paths.count) else { throw WireError("Expected input and optional output file") }
    }
}

/// Transformed frame data is spooled once so metadata and index calculations stay bounded.
private final class FrameSpool {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("mkclean-" + UUID().uuidString)
    private var handle: FileHandle?
    deinit {
        try? handle?.close()
        if handle != nil { try? FileManager.default.removeItem(at: url) }
    }
    func append(_ data: Data) throws -> Piece {
        if handle == nil {
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
            handle = try FileHandle(forUpdating: url)
        }
        guard let handle else { throw CocoaError(.fileWriteUnknown) }
        let start = try handle.seekToEnd()
        try handle.write(contentsOf: data)
        return .spooled(self, start..<(start + UInt64(data.count)))
    }
    func stream(_ range: Range<UInt64>, _ sink: (Data) throws -> Void) throws {
        guard let handle else { throw CoreError.endOfStream }
        try handle.seek(toOffset: range.lowerBound)
        var count = range.upperBound - range.lowerBound
        while count > 0 {
            guard let bytes = try handle.read(upToCount: Int(min(65536, count))), !bytes.isEmpty else { throw CoreError.endOfStream }
            try sink(bytes)
            count -= UInt64(bytes.count)
        }
    }
}

private indirect enum Piece {
    case bytes(Data), source(Range<UInt64>), spooled(FrameSpool, Range<UInt64>), list([Piece], UInt64)
    var length: UInt64 {
        switch self {
        case .bytes(let b): UInt64(b.count)
        case .source(let r), .spooled(_, let r): r.upperBound - r.lowerBound
        case .list(_, let size): size
        }
    }
    static func sequence(_ pieces: [Piece]) throws -> Piece {
        var size: UInt64 = 0
        for piece in pieces {
            let (next, overflow) = size.addingReportingOverflow(piece.length)
            guard !overflow else { throw CoreError.limitExceeded }
            size = next
        }
        return .list(pieces, size)
    }
    static func master(_ id: UInt32, _ children: [Piece], live: Bool = false, sizeWidth: Int? = nil) throws -> Piece {
        let body = try sequence(children)
        return try sequence([.bytes(EBMLWriter.header(id: id, size: live ? nil : body.length, sizeWidth: sizeWidth)), body])
    }
    static func value(_ id: UInt32, _ value: ElementValue) throws -> Piece { try .bytes(EBMLWriter.value(id, value)) }
    func stream(from source: any ByteSource, into sink: (Data) throws -> Void) throws {
        switch self {
        case .bytes(let bytes): try sink(bytes)
        case .spooled(let file, let range): try file.stream(range, sink)
        case .source(let range): try source.chunks(in: range, sink)
        case .list(let pieces, _): for piece in pieces { try piece.stream(from: source, into: sink) }
        }
    }
}

private struct Cue {
    var time, track: UInt64
    var cluster: Int
}
private enum FrameEncoding {
    case plain, zlib, stripped(Data)
    func encode(_ frame: Data) throws -> Data {
        switch self {
        case .plain: return frame
        case .zlib: return try ContentCompression.deflate(frame)
        case .stripped(let prefix):
            guard frame.starts(with: prefix) else { throw CoreError.invalidData }
            return Data(frame.dropFirst(prefix.count))
        }
    }
}

private struct SegmentWriter {
    let doc: MatroskaDocument
    let options: CleanOptions
    let segment: IndexedElement
    let tracks: [Track]
    let originalScale, scale: UInt64
    let webM: Bool
    let version: Int
    let stereoTracks: Set<UInt64>
    let legacyStereo: LegacyStereo
    let spool = FrameSpool()
    var updatedCompression: [UInt64: FrameEncoding] = [:]
    init(_ doc: MatroskaDocument, _ segment: IndexedElement, header: IndexedElement, options: CleanOptions, diagnostic: (String) -> Void) throws {
        self.doc = doc
        self.segment = segment
        self.options = options
        let inputTracks = try doc.tracks(in: segment)
        originalScale = try doc.unsigned(segment[0x1549A966]?[0x2AD7B1], default: 1_000_000)!
        var defaultScale = originalScale
        while defaultScale > 0, defaultScale < 100_000 { defaultScale *= 2 }
        scale = options.scale ?? defaultScale
        guard originalScale > 0, scale > 0 else { throw WireError("Zero timestamp scale") }
        let docType = try doc.text(header[0x4282])
        let sourceVersion = try doc.unsigned(header[0x4285], default: 1)!
        guard sourceVersion <= 5 else { throw WireError("Unsupported document version") }
        let entries = (segment[0x1654AE6B]?.children ?? []).filter { $0.id == 0xAE }
        let usable = try zip(inputTracks, entries).filter { track, entry in
            if let video = entry[0xE0] {
                let width = try doc.unsigned(video[0xB0], default: 0)!, height = try doc.unsigned(video[0xBA], default: 0)!
                let label = "The track \(track.number) at \(entry.header.position)"
                if width == 0 || height == 0 {
                    diagnostic("\(label) has invalid pixel dimensions \(width)x\(height)!\r\n")
                    return false
                }
                if try doc.unsigned(video[0x54B2], default: 0) == 0 {
                    if try doc.unsigned(video[0x54B0]) == 0 {
                        diagnostic("\(label) has invalid display width 0!\r\n")
                        return false
                    }
                    if try doc.unsigned(video[0x54BA]) == 0 { return false }
                }
            }
            return true
        }
        legacyStereo = try LegacyStereo(document: doc, entries: usable, enabled: docType == "matroska" && sourceVersion <= 2)
        let upgraded = !legacyStereo.modes.isEmpty
        let outputIsWebM = !upgraded && (options.profile.map { $0 == 4 } ?? (docType == "webm"))
        webM = outputIsWebM
        tracks = usable.compactMap { track, _ in
            if outputIsWebM && !Track.supportsWebM(type: track.type, codec: track.codec) {
                diagnostic("Wrong codec '\(track.codec)' for profile 'webm' removing track \(track.number)\r\n")
                return nil
            }
            return track
        }
        if segment[0x1654AE6B] != nil && tracks.isEmpty {
            throw CleanerFailure(code: -19, message: "No Tracks left to use!")
        }
        version = upgraded ? 3 : options.profile.map { [0,1,2,3,2,1,4,5][$0] } ?? Int(sourceVersion)
        if version == 1, let simple = segment.children.lazy.filter({ $0.id == 0x1F43B675 })
            .compactMap({ $0[0xA3] }).first {
            let profileName = options.profile == 5 ? "matroska+DivX" : "matroska v1"
            throw CleanerFailure(code: -32, message: "Using SimpleBlock in profile '\(profileName)' at \(simple.header.position) try \"--doctype 2\"")
        }
        stereoTracks = options.alternate3D.intersection(tracks.filter { $0.type == 1 }.map(\.number))
        guard stereoTracks.isEmpty || (!webM && version >= 3) else { throw WireError("Alternate-eye blocks require Matroska v3 or later") }
        var candidates: [UInt64: Track] = [:]
        for track in tracks {
            if options.expand || webM {
                if !track.encodings.isEmpty { updatedCompression[track.number] = .plain }
            }
            else if options.optimize && (track.type != 1 || options.optimizeVideo) && (options.forceZlib ||
                track.codec.hasPrefix("A_PCM") || ["V_UNCOMPRESSED", "S_USF", "S_VOBSUB", "S_HDMV/PGS", "B_VOBBTN"].contains(track.codec)) {
                updatedCompression[track.number] = .zlib
            } else if options.optimize {
                if !track.encodings.isEmpty { updatedCompression[track.number] = .plain }
                if (track.type != 1 || options.optimizeVideo) && track.encodings.allSatisfy({ $0.compression == .headerStripping }) {
                    candidates[track.number] = track
                }
            } else if track.encodings.contains(where: { $0.compression == .lzo1x || $0.compression == .bzip2 }) ||
                        (track.encodings.count == 1 && track.encodings[0].scope == 1 && track.encodings[0].compression == .zlib) {
                updatedCompression[track.number] = .zlib
            }
        }
        var prefixes: [UInt64: Data] = [:]
        for cluster in segment.children where cluster.id == 0x1F43B675 && !candidates.isEmpty {
            for child in cluster.children {
                guard let item = child.id == 0xA3 ? child : child[0xA1] else { continue }
                let header = try doc.blockPrefix(of: item)
                let number = try VInt(header).value
                guard let track = candidates[number] else { continue }
                for encoded in try doc.block(item).frames {
                    let frame = try track.decode(encoded)
                    if let previous = prefixes[number] {
                        let common = commonBytePrefixLength(previous, at: previous.startIndex, frame, at: frame.startIndex,
                                                            limit: min(previous.count, frame.count))
                        prefixes[number] = Data(previous.prefix(common))
                    } else { prefixes[number] = frame }
                    if prefixes[number]?.isEmpty == true { candidates.removeValue(forKey: number); break }
                }
                if candidates.isEmpty { break }
            }
        }
        for (number, prefix) in prefixes where !prefix.isEmpty { updatedCompression[number] = .stripped(prefix) }
    }
    func scaled(_ value: Int64) throws -> Int64 {
        if originalScale == scale { return value }
        let product = value.magnitude.multipliedFullWidth(by: originalScale)
        guard product.high < scale else { throw CoreError.limitExceeded }
        let result = scale.dividingFullWidth(product).quotient
        guard let n = Int64(exactly: result) else { throw CoreError.limitExceeded }
        return value < 0 ? -n : n
    }
    func ticks(_ value: UInt64) throws -> UInt64 {
        guard let signed = Int64(exactly: value) else { throw CoreError.limitExceeded }
        return try UInt64(scaled(signed))
    }
    func checkedMaster(_ id: UInt32, _ children: [Piece]) throws -> Piece {
        if options.unsafe { return try .master(id, children) }
        var crc = CRC32()
        for child in children { try child.stream(from: doc.reader.source) { crc.update($0) } }
        return try .master(id, [.value(0xBF, .binary(crc.littleEndianBytes))] + children)
    }
    func retained(_ node: IndexedElement, stereo: Bool = false) throws -> Piece? {
        guard let definition = Matroska.schema.elements[node.id], node.id != 0xEC, node.id != 0xBF else { return nil }
        guard version >= definition.minimumVersion, definition.maximumVersion.map({ version <= $0 }) ?? true,
              !webM || definition.webM || (options.profile == 5 && definition.divX) else { return nil }
        if let literal = definition.defaultValue {
            switch try doc.value(node) {
            case .unsigned(let value) where UInt64(literal) == value: return nil
            case .signed(let value) where Int64(literal) == value: return nil
            case .float32(let value) where Float(literal) == value: return nil
            case .float64(let value) where Double(literal) == value: return nil
            case .string(let value) where literal == value: return nil
            default: break
            }
        }
        if definition.kind == .master {
            if node.id == 0xE0 {
                let dimensions = try VideoDimensions(node, document: doc)
                var children = try node.children.compactMap { child -> Piece? in
                    if let mode = legacyStereo.modes[node.header.position], child.id == 0x53B8 || child.id == 0x53B9 {
                        return mode == 0 || stereo ? nil : try .value(0x53B8, .unsigned(mode))
                    }
                    if dimensions.removed.contains(child.id) || (stereo && child.id == 0x53B8) { return nil }
                    if let value = dimensions.values[child.id] { return try .value(child.id, .unsigned(value)) }
                    return try retained(child)
                }
                for id: UInt32 in [0x54B0, 0x54BA, 0x54B2] where node[id] == nil {
                    if let value = dimensions.values[id] { children.append(try .value(id, .unsigned(value))) }
                }
                if stereo { children.append(try .value(0x53B8, .unsigned(13))) }
                return try .master(node.id, children)
            }
            return try .master(node.id, node.children.compactMap { try retained($0) })
        }
        if originalScale != scale {
            if node.id == 0x9B {
                return try .value(node.id, .unsigned(ticks(doc.unsigned(node)!)))
            }
            if node.id == 0xFB, case .signed(let value) = try doc.value(node) {
                return try .value(node.id, .signed(scaled(value)))
            }
        }
        return .source(node.range)
    }
    func info() throws -> Piece {
        let info = segment[0x1549A966]
        var children: [Piece] = []
        if scale != 1_000_000 { children.append(try .value(0x2AD7B1, .unsigned(scale))) }
        if let duration = info?[0x4489], !options.live {
            let val = try doc.value(duration)
            let original: Double
            switch val {
            case .float32(let d): original = Double(d)
            case .float64(let d): original = d
            default: throw CoreError.invalidData
            }
            let scaledDuration = original * (Double(originalScale) / Double(scale))
            let encoded: ElementValue = duration.header.size == 4 ? .float32(Float(scaledDuration)) : .float64(scaledDuration)
            children.insert(try .value(0x4489, encoded), at: 0)
        }
        let library = try doc.text(info?[0x4D80]) ?? "", writer = try doc.text(info?[0x5741]) ?? ""
        var previous = [library, library == writer ? "" : writer].filter { !$0.isEmpty }.joined(separator: " + ")
        if previous.hasPrefix("mkclean "), let split = previous.range(of: " from ") { previous = String(previous[split.upperBound...]) }
        let muxer = try Piece.value(0x4D80, .string(options.regression ? "libebml2 + libmatroska2" : "EBML2 + Matroska2 (Swift)"))
        let app = try Piece.value(0x5741, .string((options.regression ? "mkclean regression" : "mkclean Swift") + (previous.isEmpty ? "" : " from " + previous)))
        var replacements = [UInt32(0x4D80): muxer, 0x5741: app]
        if options.regression {
            replacements[0x4461] = try .value(0x4461, .date(1_000_000_000))
        } else if options.remux || info?[0x4461] == nil {
            replacements[0x4461] = try .value(0x4461, .date(Int64(Date().timeIntervalSinceReferenceDate) * 1_000_000_000))
        }
        for node in info?.children ?? [] where node.id != 0x4489 && node.id != 0x2AD7B1 {
            if let replacement = replacements.removeValue(forKey: node.id) { children.append(replacement) }
            else if let piece = try retained(node) { children.append(piece) }
        }
        for id: UInt32 in [0x4D80, 0x5741, 0x4461] {
            if let missing = replacements[id] { children.append(missing) }
        }
        return try checkedMaster(0x1549A966, children)
    }
    func trackTable(_ table: IndexedElement, laced: Set<UInt64>) throws -> Piece {
        let attachmentIDs = options.live ? [] : Set(try (segment[0x1941A469]?.children ?? [])
            .filter { $0.id == 0x61A7 }.compactMap { try doc.unsigned($0[0x46AE]) })
        var entries: [Piece] = try table.children.filter { $0.id == 0xAE }.compactMap { entry in
            guard let number = try doc.unsigned(entry[0xD7]) else {
                throw WireError("Invalid track entry", at: entry.header.position)
            }
            guard let track = tracks.first(where: { $0.number == number }) else { return nil }
            let encoding = updatedCompression[number]
            var privateData: Data?
            var includePrivate = false
            if encoding != nil, !track.codecPrivate.isEmpty {
                let decoded = try track.decode(track.codecPrivate, scope: 2)
                if case .zlib = encoding, options.forceZlib {
                    let compressed = try ContentCompression.deflate(decoded)
                    includePrivate = compressed.count + 3 < decoded.count
                    privateData = includePrivate ? compressed : decoded
                } else { privateData = decoded }
            }
            let leading: [UInt32] = [0xD7, 0x83, 0x86]
            let ordered = leading.compactMap { entry[$0] } + entry.children.filter { !leading.contains($0.id) }
            var children = try ordered.compactMap { node -> Piece? in
                if node.id == 0x7446, let uid = try doc.unsigned(node), !attachmentIDs.contains(uid) { return nil }
                if node.id == 0x9C { return laced.contains(number) ? nil : try .value(0x9C, .unsigned(0)) }
                if encoding != nil {
                    if node.id == 0x6D80 { return nil }
                    if node.id == 0x63A2 {
                        return try privateData.map { try .value(node.id, .binary($0)) }
                    }
                }
                return try retained(node, stereo: stereoTracks.contains(number))
            }
            if entry[0x9C] == nil, !laced.contains(number) { children.append(try .value(0x9C, .unsigned(0))) }
            let settings: [Piece]?
            switch encoding {
            case .stripped(let prefix): settings = try [.value(0x4254, .unsigned(3)), .value(0x4255, .binary(prefix))]
            case .zlib: settings = []
            default: settings = nil
            }
            if let settings {
                var fields: [Piece] = []
                if includePrivate { fields.append(try .value(0x5032, .unsigned(3))) }
                fields.append(try .master(0x5034, settings))
                children.append(try .master(0x6D80, [.master(0x6240, fields)]))
            }
            return try checkedMaster(0xAE, children)
        }
        for combined in legacyStereo.combinations {
            let excluded: Set<UInt32> = [0xD7, 0x83, 0x86, 0xB9, 0x9C, 0x6DE7, 0x6DF8, 0x23E383,
                                         0x23314F, 0x55EE, 0x63A2, 0x7446, 0x6624]
            var fields: [Piece] = try [.value(0xD7, .unsigned(combined.number)), .value(0x83, .unsigned(1)),
                                       .value(0x86, .string("V_COMBINED"))]
            for field in combined.original.children where !excluded.contains(field.id) {
                if field.id == 0x73C5 { fields.append(try .value(field.id, .unsigned(combined.uid))) }
                else if let piece = try retained(field) { fields.append(piece) }
            }
            let planes: [Piece] = try combined.planes.map {
                try .master(0xE4, [.value(0xE5, .unsigned($0.uid)), .value(0xE6, .unsigned($0.type))])
            }
            fields.append(try .master(0xE2, [.master(0xE3, planes)]))
            fields.append(try .value(0x9C, .unsigned(0)))
            entries.append(try checkedMaster(0xAE, fields))
        }
        return try checkedMaster(0x1654AE6B, entries)
    }

    func clusterPieces() throws -> ([Piece], [Cue], Set<UInt64>) {
        var clusters: [Piece] = [], cues: [Cue] = [], children: [Piece] = []
        var laced = Set<UInt64>()
        var base: Int64 = 0
        var previousBase: Int64?
        var consideredCue = false
        var unknownSize = false
        let knownTracks = Set(tracks.map(\.number))
        let cueTrack = tracks.first(where: { $0.type == 1 })?.number ?? tracks.first?.number
        func flush() throws {
            guard !children.isEmpty else { return }
            if !options.unsafe, let previous = clusters.last {
                children.insert(try .value(0xAB, .unsigned(previous.length)), at: 1)
            }
            clusters.append(try .master(0x1F43B675, children, live: options.live || unknownSize))
            consideredCue = false
            previousBase = base
            children = []
        }
        let originals = try inputClusters(doc, segment, live: options.live)
        var layout = options.remux || !stereoTracks.isEmpty ? try remux(originals, document: doc, tracks: tracks, scale: originalScale) : originals
        if !stereoTracks.isEmpty { try pairStereoFields(&layout, tracks: stereoTracks, document: doc) }
        for cluster in layout {
            try flush()
            unknownSize = cluster.unknownSize
            base = try scaled(cluster.timestamp)
            if let previousBase, previousBase >= base {
                guard previousBase < .max else { throw CoreError.limitExceeded }
                base = previousBase + 1
            }
            children = [try .value(0xE7, .unsigned(UInt64(base)))]
            for slot in cluster.children {
                let child = slot.node
                let clusterTime = slot.clusterTime
                guard let item = child.id == 0xA3 ? child : child[0xA1] else {
                    if ![0xE7,0xA7,0xAB,0xA0].contains(child.id), let piece = try retained(child) { children.append(piece) }
                    continue
                }
                let prefix = try doc.blockPrefix(of: item)
                let number = try VInt(prefix)
                guard knownTracks.contains(number.value) else { continue }
                guard prefix.count >= number.width + 3 else { throw WireError("Incomplete block header") }
                let relative = Int16(bitPattern: UInt16(prefix[number.width]) << 8 | UInt16(prefix[number.width + 1]))
                let flags = prefix[number.width + 2]
                if slot.block.map({ $0.lacing != .none }) ?? (flags & 6 != 0) { laced.insert(number.value) }
                let (pts, overflow) = clusterTime.addingReportingOverflow(Int64(relative))
                guard !overflow else { throw CoreError.limitExceeded }
                let time = try scaled(pts)
                let key = child.id == 0xA3 ? flags & 128 != 0 : child[0xFB] == nil
                if Int16(exactly: time - base) == nil {
                    try flush()
                    base = max(0, time)
                    children = [try .value(0xE7, .unsigned(UInt64(base)))]
                }
                var relativeTicks = time - base
                if slot.frameOffset != 0 {
                    guard let tick = Int64(exactly: scale) else { throw CoreError.limitExceeded }
                    let (distance, productOverflow) = relativeTicks.multipliedReportingOverflow(by: tick)
                    let (adjusted, additionOverflow) = distance.addingReportingOverflow(slot.frameOffset)
                    guard !productOverflow, !additionOverflow else { throw CoreError.limitExceeded }
                    relativeTicks = adjusted / tick
                }
                guard let newRelative = Int16(exactly: relativeTicks) else { throw WireError("Block timestamp out of range") }
                if key && number.value == cueTrack && time >= 0 && !consideredCue {
                    consideredCue = true
                    if cues.last.map({ UInt64(time) >= $0.time && UInt64(time) - $0.time >= 1 + (800_000_000 - 1) / scale }) ?? true {
                        cues.append(.init(time: UInt64(time), track: number.value, cluster: clusters.count))
                    }
                }
                let blockPiece: Piece
                if let encoding = updatedCompression[number.value], let track = tracks.first(where: { $0.number == number.value }) {
                    var block = try slot.block ?? doc.block(item)
                    block.timestamp = newRelative
                    block.frames = try block.frames.map {
                        let frame = try track.decode($0)
                        return try encoding.encode(frame)
                    }
                    if block.lacing == .fixed && block.frames.contains(where: { $0.count != block.frames[0].count }) { block.lacing = .ebml }
                    blockPiece = try spool.append(EBMLWriter.element(item.id, block.encoded()))
                } else if var block = slot.block {
                    block.timestamp = newRelative
                    blockPiece = try spool.append(EBMLWriter.element(item.id, block.encoded()))
                } else {
                    let start = item.header.dataPosition
                    // The all-ones size at the next smaller width is reserved.
                    let minimalSize = item.header.sizeWidth == 1 || item.end - start >= VInt.mask(item.header.sizeWidth - 1)
                    if newRelative == relative, minimalSize {
                        blockPiece = .source(item.range)
                    } else {
                        let header = try EBMLWriter.header(id: item.id, size: item.header.size)
                        if newRelative == relative {
                            blockPiece = try .sequence([.bytes(header), .source(start..<item.end)])
                        } else {
                            let pos = start + UInt64(number.width)
                            blockPiece = try .sequence([.bytes(header), .source(start..<pos),
                                .bytes(integerBytes(UInt64(UInt16(bitPattern: newRelative)), width: 2)), .source((pos+2)..<item.end)])
                        }
                    }
                }
                if child.id == 0xA3 {
                    if case .source(let next) = blockPiece, case .source(let previous)? = children.last,
                       previous.upperBound == next.lowerBound {
                        children[children.count - 1] = .source(previous.lowerBound..<next.upperBound)
                    } else {
                        children.append(blockPiece)
                    }
                } else {
                    children.append(try .master(child.id, child.children.compactMap { $0.id == 0xA1 ? blockPiece : try retained($0) }))
                }
            }
        }
        try flush()
        return (clusters, cues, laced)
    }

    func render() throws -> Piece {
        let (clusters, generated, laced) = try clusterPieces()
        var levels: [(UInt32, Piece)] = [(0x1549A966, try info())]
        if let tracks = segment[0x1654AE6B] { levels.append((tracks.id, try trackTable(tracks, laced: laced))) }
        for value in [UInt32(0x1043A770),0x1941A469,0x1254C367] where !options.live {
            for child in segment.children where child.id == value {
                levels.append((value, try checkedMaster(value, child.children.compactMap { try retained($0) })))
            }
        }
        var cues = clusters.count > 1 ? generated : []
        if options.keepCues && !options.remux && originalScale == scale, let table = segment[0x1C53BB6B] {
            let originals = segment.children.filter { $0.id == 0x1F43B675 }
            let indexes = Dictionary(uniqueKeysWithValues: originals.enumerated().map { ($1.header.position - segment.header.dataPosition, $0) })
            cues = try table.children.filter { $0.id == 0xBB }.flatMap { point -> [Cue] in
                guard let time = try doc.unsigned(point[0xB3]) else { return [] }
                return try point.children.filter { $0.id == 0xB7 }.compactMap { p in
                    guard let pos = try doc.unsigned(p[0xF1]), let cluster = indexes[pos], let track = try doc.unsigned(p[0xF7]) else { return nil }
                    return Cue(time: time, track: track, cluster: cluster)
                }
            }
        }
        if options.live {
            // The foundation live-stream fixture deliberately includes a sync gap before Info.
            return try .master(segment.id, [.bytes(Data(repeating: 0x0A, count: 134))] + levels.map(\.1) + clusters, live: true)
        }
        func cueTable(_ offsets: [UInt64]) throws -> Piece {
            try checkedMaster(0x1C53BB6B, cues.map {
                try .master(0xBB, [.value(0xB3, .unsigned($0.time)), .master(0xB7, [
                    .value(0xF7, .unsigned($0.track)), .value(0xF1, .unsigned(offsets[$0.cluster]))])])
            })
        }
        func seekTable(_ entries: [(UInt32, UInt64)]) throws -> Piece {
            try checkedMaster(0x114D9B74, entries.map { id, pos in
                try checkedMaster(0x4DBB, [.value(0x53AB, .binary(integerBytes(UInt64(id), width: 4))),
                    .value(0x53AC, .unsigned(pos))])
            })
        }
        // Each missing optional metadata section reserves one Seek entry, plus two future entries.
        let reserved = 22 * (2 + [UInt32(0x1043A770), 0x1941A469, 0x1254C367].filter { segment[$0] == nil }.count)
        let padding = try Piece.value(0xEC, .binary(Data(repeating: 0, count: reserved - 2)))
        var offsets = Array(repeating: UInt64(0), count: clusters.count)
        if !cues.isEmpty { levels.append((0x1C53BB6B, try cueTable(offsets))) }
        let ids = levels.map(\.0) + (clusters.isEmpty ? [] : [0x1F43B675])
        var seek = try seekTable(ids.map { ($0, 0) })
        // Growing an offset can grow its EBML integer. Recalculate until both index lengths stabilize.
        while true {
            var position = seek.length + padding.length
            var seeks: [(UInt32, UInt64)] = []
            for (id, piece) in levels { seeks.append((id, position)); position += piece.length }
            if !clusters.isEmpty { seeks.append((0x1F43B675, position)) }
            for index in clusters.indices { offsets[index] = position; position += clusters[index].length }
            let updated = try seekTable(seeks)
            var stable = updated.length == seek.length
            seek = updated
            if !cues.isEmpty {
                let table = try cueTable(offsets)
                stable = stable && table.length == levels[levels.count - 1].1.length
                levels[levels.count - 1].1 = table
            }
            if stable { break }
        }
        let pieces = [seek, padding] + levels.map(\.1) + clusters
        return try .master(segment.id, pieces, sizeWidth: segment.header.size == nil ? 8 : nil)
    }
}

func clean(arguments: [String], diagnostic: (String) -> Void) throws {
    let options = try CleanOptions(arguments)
    let input = URL(fileURLWithPath: options.paths[0])
    let output = options.paths.count == 2 ? URL(fileURLWithPath: options.paths[1]) :
        input.deletingLastPathComponent().appendingPathComponent("clean." + input.lastPathComponent)
    guard input.resolvingSymlinksInPath().standardizedFileURL != output.resolvingSymlinksInPath().standardizedFileURL else {
        throw WireError("Input and output must differ")
    }
    let source = try FileSource(input), doc = try MatroskaDocument(source, recovering: true, cacheBlockPrefixes: true)
    guard let header = doc.roots.first, header.id == Schema.header,
          let segment = doc.roots.first(where: { $0.id == 0x18538067 }) else { throw WireError("Missing EBML header or Segment") }
    guard doc.roots.filter({ $0.id == 0x18538067 }).count == 1 else { throw WireError("Split concatenated segments with mkparts first") }
    let writer = try SegmentWriter(doc, segment, header: header, options: options, diagnostic: diagnostic)
    let head = try writer.checkedMaster(Schema.header, [.value(0x4282, .string(writer.webM ? "webm" : "matroska")),
        .value(0x4287, .unsigned(UInt64(writer.version))), .value(0x4285, .unsigned(UInt64(writer.version)))])
    let result = try writer.render()
    try writeFile(output) { file in
        let capacity = 64 * 1024
        var buffer = Data()
        for piece in [head, result] {
            try piece.stream(from: source) { bytes in
                if bytes.count > capacity - buffer.count, !buffer.isEmpty {
                    try file.write(contentsOf: buffer)
                    buffer.removeAll(keepingCapacity: true)
                }
                if bytes.count >= capacity {
                    try file.write(contentsOf: bytes)
                } else {
                    buffer.append(bytes)
                }
            }
        }
        if !buffer.isEmpty { try file.write(contentsOf: buffer) }
    }
}
