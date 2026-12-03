// LZO1X decoding based on LZOkay. Copyright (c) 2018 Jack Andersen. MIT.
import Foundation

public enum LZO {
    public enum Failure: Error { case truncated, outputLimit, lookbehind, invalidEnd }
    public static func decompress(_ input: Data, limit: Int) throws -> Data {
        var offset = input.startIndex, state = 0
        var output = Data()
        func byte() throws -> Int {
            guard offset < input.endIndex else { throw Failure.truncated }
            defer { offset += 1 }
            return Int(input[offset])
        }
        func literals(_ count: Int) throws {
            guard count <= input.endIndex - offset else { throw Failure.truncated }
            guard count <= limit - output.count else { throw Failure.outputLimit }
            output.append(input[offset..<(offset + count)])
            offset += count
        }
        func length(_ bits: Int, mask: Int) throws -> Int {
            if bits > 0 { return bits }
            var result = mask
            while true {
                let part = try byte()
                guard result <= Int.max - 258 else { throw Failure.outputLimit }
                if part != 0 { return result + part }
                result += 255
            }
        }
        guard limit >= 0, let first = input.first else { throw Failure.truncated }
        if first >= 18 {
            offset += 1
            let n = Int(first) - 17
            try literals(n)
            state = min(n, 4)
        }
        while true {
            let op = try byte()
            var distance: Int, n: Int, trailing = op & 3
            if op >= 64 {
                distance = try (byte() << 3) + (op >> 2 & 7) + 1
                n = (op >> 5) + 1
            } else if op >= 16 {
                let mask = op >= 32 ? 31 : 7
                n = try 2 + length(op & mask, mask: mask)
                let word = try byte() | (byte() << 8)
                trailing = word & 3
                distance = word >> 2
                if op >= 32 { distance += 1 } else {
                    distance += (op & 8) << 11
                    if distance == 0 {
                        guard n == 3, offset == input.endIndex else { throw Failure.invalidEnd }
                        return output
                    }
                    distance += 16384
                }
            } else if state == 0 {
                try literals(3 + length(op, mask: 15))
                state = 4
                continue
            } else {
                n = state == 4 ? 3 : 2
                distance = try (op >> 2) + (byte() << 2) + (state == 4 ? 2049 : 1)
            }
            guard distance <= output.count else { throw Failure.lookbehind }
            guard n <= limit - output.count else { throw Failure.outputLimit }
            for _ in 0..<n { output.append(output[output.count - distance]) }
            try literals(trailing)
            state = trailing
        }
    }
}
