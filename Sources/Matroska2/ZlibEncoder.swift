// Swift adaptation of zlib's one-shot DEFLATE encoder.
// Copyright (C) 1995-2022 Jean-loup Gailly and Mark Adler. See Licenses/Zlib.txt.

struct ZlibEncoder {
    private struct Match {
        var length = 2
        var start = 0
    }
    private struct Settings {
        let good: Int
        let lazy: Int
        let nice: Int
        let chain: Int

        init(_ good: Int, _ lazy: Int, _ nice: Int, _ chain: Int) {
            self.good = good
            self.lazy = lazy
            self.nice = nice
            self.chain = chain
        }
    }

    private static let settings = [
        Settings(0, 0, 0, 0),
        Settings(4, 4, 8, 4), Settings(4, 5, 16, 8), Settings(4, 6, 32, 32),
        Settings(4, 4, 16, 16), Settings(8, 16, 32, 32), Settings(8, 16, 128, 128),
        Settings(8, 32, 128, 256), Settings(32, 128, 258, 1024), Settings(32, 258, 258, 4096),
    ]
    private static let windowSize = 32768
    private static let lookahead = 262
    private static let maximumDistance = windowSize - lookahead
    private static let tokenLimit = 16383
    private static let lengthCodes = indexCodes(bases: Zlib.lengthBase, upper: 258)
    private static let distanceCodes = indexCodes(bases: Zlib.distanceBase, upper: 32768)
    private static let fixedLiteral = DeflateCodes(Zlib.fixedLiteralLengths)
    private static let fixedDistance = DeflateCodes(Zlib.fixedDistanceLengths)
    private static let extraCodeBits = Array(repeating: 0, count: 16) + [2, 3, 7]

    private let input: [UInt8]
    private let tuning: Settings
    private var writer: DeflateWriter
    private var heads = Array(repeating: 0, count: windowSize)
    private var links = Array(repeating: 0, count: windowSize)
    private var windowStart = 0
    private var loaded: Int
    private var blockStart = 0
    private var tokens: [Token] = []

    private enum Token {
        case literal(Int)
        case match(length: Int, back: Int)
    }

    static func encode(_ input: [UInt8], level: Int) -> [UInt8] {
        let flags: UInt8 = level < 2 ? 0x01 : level < 6 ? 0x5e : level == 6 ? 0x9c : 0xda
        var writer = DeflateWriter(bytes: [0x78, flags])
        if level == 0 {
            var start = 0
            repeat {
                let end = start + min(65535, input.count - start)
                writer.stored(input[start..<end], final: end == input.count)
                start = end
            } while start < input.count
        } else {
            var encoder = ZlibEncoder(input, tuning: settings[level], writer: writer)
            if level < 4 { encoder.encodeFast() } else { encoder.encodeLazy() }
            writer = encoder.writer
        }
        writer.align()
        let checksum = Zlib.adler32(input)
        for shift in [24, 16, 8, 0] {
            writer.bytes.append(UInt8(truncatingIfNeeded: checksum >> shift))
        }
        return writer.bytes
    }

    private init(_ input: [UInt8], tuning: Settings, writer: DeflateWriter) {
        self.input = input
        self.tuning = tuning
        self.writer = writer
        loaded = min(input.count, 2 * Self.windowSize)
    }

    private mutating func refill(at position: Int) {
        if loaded - position < Self.lookahead, position - windowStart >= Self.windowSize + Self.maximumDistance {
            windowStart += Self.windowSize
            loaded = windowStart + min(input.count - windowStart, 2 * Self.windowSize)
        }
    }

    private mutating func insert(_ position: Int) -> Int {
        let hash = ((Int(input[position]) << 10) ^ (Int(input[position + 1]) << 5) ^ Int(input[position + 2])) & 32767
        let previous = heads[hash]
        links[position & 32767] = previous
        heads[hash] = position
        return previous
    }

    private func longest(at position: Int, head: Int, previous: Match) -> Match {
        let maximum = min(258, loaded - position)
        let lowerBound = max(windowStart, position - Self.maximumDistance)
        let nice = min(tuning.nice, maximum)
        var best = previous
        var candidate = head
        var steps = previous.length >= tuning.good ? tuning.chain / 4 : tuning.chain
        if candidate > windowStart, candidate >= lowerBound, best.length < maximum {
            repeat {
                if input[candidate] == input[position],
                   input[candidate + 1] == input[position + 1],
                   input[candidate + best.length] == input[position + best.length],
                   input[candidate + best.length - 1] == input[position + best.length - 1] {
                    var length = 2
                    let scalarLimit = min(16, maximum)
                    while length < scalarLimit && input[candidate + length] == input[position + length] {
                        length += 1
                    }
                    if length == 16 {
                        length += commonBytePrefixLength(input, at: candidate + length,
                                                         input, at: position + length, limit: maximum - length)
                    }
                    if length > best.length {
                        best = Match(length: length, start: candidate)
                        if length >= nice { break }
                    }
                }
                candidate = links[candidate & 32767]
                steps -= 1
            } while candidate > lowerBound && steps > 0
        }
        best.length = min(best.length, maximum)
        return best
    }

    private mutating func encodeFast() {
        var position = 0
        while position < input.count {
            refill(at: position)
            let head = loaded - position >= 3 ? insert(position) : 0
            let match = longest(at: position, head: head, previous: Match())
            if match.length >= 3 {
                tokens.append(.match(length: match.length, back: position - match.start))
                let end = position + match.length
                if match.length <= tuning.lazy, loaded - end >= 3 {
                    for index in (position + 1)..<end { _ = insert(index) }
                }
                position = end
            } else {
                tokens.append(.literal(Int(input[position])))
                position += 1
            }
            if tokens.count == Self.tokenLimit { flush(at: position, final: false) }
        }
        flush(at: position, final: true)
    }

    private mutating func encodeLazy() {
        var position = 0
        var deferred = false
        var match = Match()
        while position < input.count {
            refill(at: position)
            let head = loaded - position >= 3 ? insert(position) : 0
            let previous = match
            match = Match()
            if previous.length < tuning.lazy, head > windowStart, position - head <= Self.maximumDistance {
                match = longest(at: position, head: head, previous: previous)
                if match.length == 3, position - match.start > 4096 { match.length = 2 }
            }
            if previous.length >= 3, match.length <= previous.length {
                tokens.append(.match(length: previous.length, back: position - 1 - previous.start))
                let end = position + previous.length - 1
                let insertionEnd = min(end, loaded - 2)
                if position + 1 < insertionEnd {
                    for index in (position + 1)..<insertionEnd { _ = insert(index) }
                }
                position = end
                match = Match()
                deferred = false
                if tokens.count == Self.tokenLimit { flush(at: position, final: false) }
            } else {
                if deferred {
                    tokens.append(.literal(Int(input[position - 1])))
                    if tokens.count == Self.tokenLimit { flush(at: position, final: false) }
                }
                deferred = true
                position += 1
            }
        }
        if deferred { tokens.append(.literal(Int(input[position - 1]))) }
        flush(at: position, final: true)
    }

    private mutating func flush(at end: Int, final: Bool) {
        var literals = Array(repeating: 0, count: 286)
        var distances = Array(repeating: 0, count: 30)
        literals[256] = 1
        var extraBits = 0
        for token in tokens {
            switch token {
            case let .literal(byte): literals[byte] += 1
            case let .match(length, back):
                let lengthCode = Self.lengthCodes[length]
                let distanceCode = Self.distanceCodes[back]
                literals[257 + lengthCode] += 1
                distances[distanceCode] += 1
                extraBits += Zlib.lengthExtra[lengthCode] + Zlib.distanceExtra[distanceCode]
            }
        }

        let literal = DeflateCodes(frequencies: literals, maximum: 15)
        let distance = DeflateCodes(frequencies: distances, maximum: 15)
        let runs = LengthRun.encode(literal.lengths) + LengthRun.encode(distance.lengths)
        var lengths = Array(repeating: 0, count: 19)
        for run in runs { lengths[run.symbol] += 1 }
        let length = DeflateCodes(frequencies: lengths, maximum: 7)
        let lengthCount = max(4, (Zlib.codeLengthOrder.lastIndex {
            $0 < length.lengths.count && length.lengths[$0] != 0
        } ?? 0) + 1)

        let fixedBits = Self.fixedLiteral.cost(literals) + Self.fixedDistance.cost(distances)
        let dynamicBits = literal.cost(literals) + distance.cost(distances) + length.cost(lengths)
            + runs.reduce(0) { $0 + Self.extraCodeBits[$1.symbol] } + 14 + 3 * lengthCount
        let fixedBytes = (fixedBits + extraBits + 10) / 8
        let dynamicBytes = (dynamicBits + extraBits + 10) / 8
        let stored = end - blockStart
        let last = final ? 1 : 0

        if blockStart >= windowStart, stored <= 65535, stored + 4 <= min(fixedBytes, dynamicBytes) {
            writer.stored(input[blockStart..<end], final: final)
        } else if fixedBytes <= dynamicBytes {
            writer.write(2 + last, count: 3)
            writeTokens(literal: Self.fixedLiteral, distance: Self.fixedDistance)
        } else {
            writer.write(4 + last, count: 3)
            writer.write(literal.lengths.count - 257, count: 5)
            writer.write(distance.lengths.count - 1, count: 5)
            writer.write(lengthCount - 4, count: 4)
            for symbol in Zlib.codeLengthOrder.prefix(lengthCount) {
                writer.write(symbol < length.lengths.count ? length.lengths[symbol] : 0, count: 3)
            }
            for run in runs {
                length.write(run.symbol, into: &writer)
                writer.write(run.extra, count: Self.extraCodeBits[run.symbol])
            }
            writeTokens(literal: literal, distance: distance)
        }
        blockStart = end
        tokens.removeAll(keepingCapacity: true)
    }

    private mutating func writeTokens(literal: DeflateCodes, distance: DeflateCodes) {
        for token in tokens {
            switch token {
            case let .literal(byte): literal.write(byte, into: &writer)
            case let .match(length, back):
                let lengthCode = Self.lengthCodes[length]
                literal.write(lengthCode + 257, into: &writer)
                writer.write(length - Zlib.lengthBase[lengthCode], count: Zlib.lengthExtra[lengthCode])
                let distanceCode = Self.distanceCodes[back]
                distance.write(distanceCode, into: &writer)
                writer.write(back - Zlib.distanceBase[distanceCode], count: Zlib.distanceExtra[distanceCode])
            }
        }
        literal.write(256, into: &writer)
    }

    private static func indexCodes(bases: [Int], upper: Int) -> [Int] {
        var codes = Array(repeating: 0, count: upper + 1)
        for index in bases.indices {
            let end = index + 1 < bases.count ? bases[index + 1] : upper + 1
            for value in bases[index]..<end { codes[value] = index }
        }
        return codes
    }
}

private struct DeflateWriter {
    var bytes: [UInt8]
    private var accumulator = 0
    private var pending = 0

    init(bytes: [UInt8]) { self.bytes = bytes }

    mutating func write(_ value: Int, count: Int) {
        accumulator |= value << pending
        pending += count
        while pending >= 8 {
            bytes.append(UInt8(truncatingIfNeeded: accumulator))
            accumulator >>= 8
            pending -= 8
        }
    }

    mutating func align() {
        if pending != 0 { write(0, count: 8 - pending) }
    }

    mutating func stored(_ input: ArraySlice<UInt8>, final: Bool) {
        write(final ? 1 : 0, count: 3)
        align()
        write(input.count, count: 16)
        write(input.count ^ 0xffff, count: 16)
        bytes.append(contentsOf: input)
    }
}

private struct LengthRun {
    let symbol: Int
    var extra = 0

    static func encode(_ lengths: [Int]) -> [LengthRun] {
        var runs: [LengthRun] = []
        var previous = -1
        var count = 0
        var maximum = lengths[0] == 0 ? 138 : 7
        var minimum = lengths[0] == 0 ? 3 : 4
        for index in lengths.indices {
            let current = lengths[index]
            let next = index + 1 < lengths.count ? lengths[index + 1] : -1
            count += 1
            if count < maximum, current == next { continue }
            if count < minimum {
                runs.append(contentsOf: repeatElement(LengthRun(symbol: current), count: count))
            } else if current != 0 {
                if previous != current { runs.append(LengthRun(symbol: current)); count -= 1 }
                runs.append(LengthRun(symbol: 16, extra: count - 3))
            } else if count <= 10 {
                runs.append(LengthRun(symbol: 17, extra: count - 3))
            } else {
                runs.append(LengthRun(symbol: 18, extra: count - 11))
            }
            previous = current
            count = 0
            if next == 0 { maximum = 138; minimum = 3 }
            else if next == current { maximum = 6; minimum = 3 }
            else { maximum = 7; minimum = 4 }
        }
        return runs
    }
}

private struct DeflateCodes {
    let lengths: [Int]
    private let codes: [Int]

    init(_ lengths: [Int]) {
        self.lengths = lengths
        var counts = Array(repeating: 0, count: 16)
        for length in lengths where length != 0 { counts[length] += 1 }
        var next = counts.map { _ in 0 }
        for length in 1..<counts.count { next[length] = (next[length - 1] + counts[length - 1]) << 1 }
        codes = lengths.map { length in
            guard length != 0 else { return 0 }
            var code = next[length]
            next[length] += 1
            var reversed = 0
            for _ in 0..<length {
                reversed = (reversed << 1) | (code & 1)
                code >>= 1
            }
            return reversed
        }
    }

    init(frequencies: [Int], maximum: Int) {
        let size = frequencies.count
        var weight = frequencies + Array(repeating: 0, count: size)
        var depth = weight.map { _ in 0 }
        var parents = depth
        var heap = [-1] + frequencies.indices.filter { frequencies[$0] > 0 }
        var last = heap.last ?? -1
        while heap.count < 3 {
            let symbol = last < 2 ? last + 1 : 0
            last = max(last, symbol)
            weight[symbol] = 1
            heap.append(symbol)
        }
        func smaller(_ a: Int, _ b: Int) -> Bool {
            weight[a] < weight[b] || (weight[a] == weight[b] && depth[a] <= depth[b])
        }
        func sift(from start: Int) {
            var index = start
            let item = heap[index]
            var child = index * 2
            while child < heap.count {
                if child + 1 < heap.count && smaller(heap[child + 1], heap[child]) { child += 1 }
                if smaller(item, heap[child]) { break }
                heap[index] = heap[child]
                index = child
                child *= 2
            }
            heap[index] = item
        }
        for index in stride(from: (heap.count - 1) / 2, through: 1, by: -1) { sift(from: index) }
        var extracted: [Int] = []
        var parent = size
        while heap.count > 2 {
            let first = heap[1]
            let bottom = heap.removeLast()
            heap[1] = bottom
            sift(from: 1)
            let second = heap[1]
            extracted.append(first)
            extracted.append(second)
            weight[parent] = weight[first] + weight[second]
            depth[parent] = max(depth[first], depth[second]) + 1
            parents[first] = parent
            parents[second] = parent
            heap[1] = parent
            sift(from: 1)
            parent += 1
        }

        var lengths = weight.map { _ in 0 }
        var counts = Array(repeating: 0, count: maximum + 1)
        var overflow = 0
        for node in extracted.reversed() {
            let length = lengths[parents[node]] + 1
            if length > maximum { overflow += 1 }
            lengths[node] = min(length, maximum)
            if node < size { counts[lengths[node]] += 1 }
        }
        if overflow > 0 {
            while overflow > 0 {
                var length = maximum - 1
                while counts[length] == 0 { length -= 1 }
                counts[length] -= 1
                counts[length + 1] += 2
                counts[maximum] -= 1
                overflow -= 2
            }
            var leaves = extracted.lazy.filter { $0 < size }.makeIterator()
            for length in stride(from: maximum, through: 1, by: -1) {
                for _ in 0..<counts[length] {
                    if let leaf = leaves.next() { lengths[leaf] = length }
                }
            }
        }
        self.init(Array(lengths[...last]))
    }

    func cost(_ frequencies: [Int]) -> Int {
        zip(lengths, frequencies).reduce(0) { $0 + $1.0 * $1.1 }
    }

    func write(_ symbol: Int, into writer: inout DeflateWriter) {
        writer.write(codes[symbol], count: lengths[symbol])
    }
}
