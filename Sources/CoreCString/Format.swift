public enum CoreString {
    public enum Padding: Sendable { case leadingSpaces, trailingSpaces, zeroes }
    public enum FloatingStyle: Sendable { case fixed, significantDigits }

    public static func decimal(_ value: Int64, width: UInt16 = 0,
                               padding: Padding = .leadingSpaces) -> String {
        pad(String(value.magnitude), prefix: value < 0 ? "-" : "", width: width, padding: padding)
    }

    public static func hexadecimal(_ value: UInt64, minimumDigits: UInt16 = 1,
                                   uppercase: Bool = false) -> String {
        pad(String(value, radix: 16, uppercase: uppercase), width: minimumDigits, padding: .zeroes)
    }

    public static func address(_ value: UInt, width: UInt16 = 0,
                               padding: Padding = .leadingSpaces) -> String {
        pad(String(value, radix: 16), prefix: "0x", width: width, padding: padding)
    }

    public static func floating(_ value: Double, style: FloatingStyle = .fixed, precision: UInt16 = 6,
                                width: UInt16 = 0, padding: Padding = .leadingSpaces) -> String {
        let sign = value.sign == .minus ? "-" : ""
        guard value.isFinite else {
            return pad(value.isNaN ? "nan" : "inf", prefix: sign, width: width,
                       padding: padding == .zeroes ? .leadingSpaces : padding)
        }
        let decimal = ExactDecimal(value.magnitude)
        let precision = Int(precision)
        let body: String
        switch style {
        case .fixed:
            let rounded = decimal.rounded(at: decimal.point + precision)
            body = render(rounded, fraction: precision, trim: false)
        case .significantDigits:
            let count = max(1, precision)
            let rounded = decimal.rounded(at: count)
            let exponent = value == 0 ? 0 : decimal.point + rounded.count - count - 1
            if exponent < -4 || exponent >= count {
                let digits = render(rounded, fraction: rounded.count - 1, trim: true)
                let power = pad(String(abs(exponent)), width: 2, padding: .zeroes)
                body = digits + (exponent < 0 ? "e-" : "e+") + power
            } else {
                body = render(rounded, fraction: max(0, rounded.count - exponent - 1), trim: true)
            }
        }
        return pad(body, prefix: sign, width: width, padding: padding)
    }

    private static func pad(_ body: String, prefix: String = "", width: UInt16,
                            padding: Padding) -> String {
        let count = max(0, Int(width) - body.utf8.count - prefix.utf8.count)
        switch padding {
        case .leadingSpaces: return String(repeating: " ", count: count) + prefix + body
        case .trailingSpaces: return prefix + body + String(repeating: " ", count: count)
        case .zeroes: return prefix + String(repeating: "0", count: count) + body
        }
    }

    private static func render(_ digits: [UInt8], fraction: Int, trim: Bool) -> String {
        guard fraction > 0 else { return String(decoding: digits, as: UTF8.self) }
        let split = digits.count - fraction
        let whole = split > 0 ? String(decoding: digits.prefix(split), as: UTF8.self) : "0"
        var tail = Array(repeating: UInt8(48), count: max(0, -split)) + digits.dropFirst(max(0, split))
        if trim { while tail.last == 48 { tail.removeLast() } }
        return tail.isEmpty ? whole : whole + "." + String(decoding: tail, as: UTF8.self)
    }
}

// A finite Double is an integer significand times a power of two. Expanding
// that value in decimal avoids rounding a shortest round-trip string twice.
private struct ExactDecimal {
    let digits: [UInt8]
    let point: Int

    init(_ value: Double) {
        let bits = value.bitPattern
        let encodedExponent = Int(bits >> 52)
        let fraction = bits & ((1 << 52) - 1)
        let significand = encodedExponent == 0 ? fraction : fraction | (1 << 52)
        guard significand != 0 else { digits = [48]; point = 1; return }

        let exponent = max(1, encodedExponent) - 1075
        let base: UInt64 = 1_000_000_000
        var words = [significand % base]
        if significand >= base { words.append(significand / base) }

        var remaining = abs(exponent)
        while remaining > 0 {
            let step = min(remaining, exponent < 0 ? 12 : 29)
            var factor: UInt64 = 1 << step
            if exponent < 0 { factor = (0..<step).reduce(UInt64(1)) { result, _ in result * 5 } }
            var carry: UInt64 = 0
            for index in words.indices {
                let product = words[index] * factor + carry
                words[index] = product % base
                carry = product / base
            }
            if carry > 0 { words.append(carry) }
            remaining -= step
        }

        var text = String(words.removeLast())
        for word in words.reversed() {
            let part = String(word)
            text += String(repeating: "0", count: 9 - part.count) + part
        }
        digits = Array(text.utf8)
        point = digits.count + min(0, exponent)
    }

    func rounded(at count: Int) -> [UInt8] {
        guard count >= 0 else { return [48] }
        guard count < digits.count else { return digits + Array(repeating: 48, count: count - digits.count) }
        var result = Array(digits.prefix(count))
        let next = digits[count]
        if next > 53 || (next == 53 && ((result.last ?? 48) % 2 == 1 || digits.dropFirst(count + 1).contains { $0 != 48 })) {
            var index = result.count
            while index > 0 {
                index -= 1
                if result[index] < 57 { result[index] += 1; return result }
                result[index] = 48
            }
            result.insert(49, at: 0)
        }
        return result.isEmpty ? [48] : result
    }
}
