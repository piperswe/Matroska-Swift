import Matroska2

/// Computes the foundation cleaner's edits without loading the video's frame data.
struct VideoDimensions {
    var removed = Set<UInt32>()
    var values: [UInt32: UInt64] = [:]
    init(_ video: IndexedElement, document: MatroskaDocument) throws {
        let width = try document.unsigned(video[0xB0], default: 0)!
        let height = try document.unsigned(video[0xBA], default: 0)!
        var x = try document.unsigned(video[0x54B0]), y = try document.unsigned(video[0x54BA])
        guard x != nil || y != nil else { return }
        var unit = try document.unsigned(video[0x54B2], default: 0)!
        if unit == 3 && (x ?? width) == width && (y ?? height) == height { unit = 0 }
        if unit == 0 {
            x = x ?? width
            y = y ?? height
            if let dw = x, let dh = y, dw > 0, dh > 0, dw < width, dh < height {
                var a = dw, b = dh
                while b != 0 { (a, b) = (b, a % b) }
                var score = a == 1 ? 1 : 0
                if dw <= width / 8 && dh <= height / 8 { score += 1 }
                else if dw >= width - width / 2 && dh >= height - height / 2 { score -= 1 }
                if score != 0 {
                    let numerator = dw > dh ? height.multipliedFullWidth(by: dw) : width.multipliedFullWidth(by: dh)
                    let denominator = dw > dh ? dh : dw
                    if numerator.high < denominator {
                        let scaled = denominator.dividingFullWidth(numerator)
                        if scaled.remainder == 0 {
                            x = dw > dh ? scaled.quotient : width
                            y = dw > dh ? height : scaled.quotient
                        } else { unit = 3 }
                    } else { unit = 3 }
                }
            }
            if x == width { x = nil }
            if y == height { y = nil }
        }
        for (id, value): (UInt32, UInt64?) in [(0x54B0, x), (0x54BA, y), (0x54B2, unit == 0 ? nil : unit)] {
            if let value { values[id] = value } else { removed.insert(id) }
        }
        let left = try document.unsigned(video[0x54CC], default: 0)!, right = try document.unsigned(video[0x54DD], default: 0)!
        let top = try document.unsigned(video[0x54BB], default: 0)!, bottom = try document.unsigned(video[0x54AA], default: 0)!
        let w = x ?? width, h = y ?? height
        if unit == 3 || left >= w || right >= w - left || top >= h || bottom >= h - top {
            removed.formUnion([0x54CC, 0x54DD, 0x54BB, 0x54AA])
        }
    }
}
