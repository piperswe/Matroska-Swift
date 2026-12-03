import Foundation

extension Track {
    /// Codec and track-type combinations admitted by the foundation WebM profile.
    public static func supportsWebM(type: UInt64, codec: String) -> Bool {
        switch (type, codec.uppercased()) {
        case (1, "V_VP8"), (1, "V_VP9"), (2, "A_VORBIS"), (2, "A_OPUS"): true
        default: false
        }
    }
}

extension MatroskaDocument {
    func validateTrack(_ track: IndexedElement, webM: Bool, attachmentIDs: Set<UInt64>?,
                       report: (Int, String, Diagnostic.Severity) throws -> Void) throws {
        guard let number = try unsigned(track[0xD7]) else { return }
        guard let codec = try text(track[0x86]) else {
            try report(0x300, "Track #\(number) has no CodecID defined", .error)
            return
        }
        guard let type = try unsigned(track[0x83]) else {
            try report(0x301, "Track #\(number) has no type defined", .error)
            return
        }
        let uppercase = codec.uppercased()
        if codec != uppercase { try report(0x307, "Track #\(number) codec '\(codec)' should be uppercase", .warning) }
        if uppercase.count < 3 || !["A_", "V_", "S_", "B_"].contains(where: uppercase.hasPrefix) {
            try report(0x308, "Track #\(number) codec '\(uppercase)' doesn't appear to be valid", .warning)
        }
        if type == 2 {
            if let audio = track[0xE1] {
                for (id, name): (UInt32, String) in [(0x78B5, "output sampling"), (0xB5, "sampling")] {
                    if let node = audio[id] {
                        let val = try value(node)
                        if val == .float32(0) || val == .float64(0) {
                            try report(0x30A, "Audio Track #\(number) has a null \(name) frequency", .error)
                        }
                    }
                }
            } else { try report(0x309, "Audio Track #\(number) has no audio settings", .error) }
        }
        if webM && !Track.supportsWebM(type: type, codec: codec) {
            if type == 1 || type == 2 {
                try report(type == 1 ? 0x304 : 0x303, "Track #\(number) codec \(codec) not supported for profile 'webm'", .error)
            } else { try report(0x302, "Track #\(number) type \(type) not supported for profile 'webm'", .error) }
        }
        for link in track.children where link.id == 0x7446 {
            guard let attachmentIDs else {
                try report(0x305, "Track #\(number) has attachment links but not attachments in the file", .error)
                break
            }
            if let uid = try unsigned(link), !attachmentIDs.contains(uid) {
                try report(0x306, "Track #\(number) attachment link UID 0x\(String(uid, radix: 16)) not found in attachments", .error)
            }
        }
    }

    func validateVideo(_ entry: IndexedElement, number: UInt64, webM: Bool,
                       report: (Int, String, Diagnostic.Severity) throws -> Void) throws {
        guard let video = entry[0xE0] else {
            try report(0xE0, "Video track at \(entry.header.position) is missing a Video element", .error)
            return
        }
        let name = "Video track #\(number) at \(entry.header.position)"
        let pixelsX = try unsigned(video[0xB0]), pixelsY = try unsigned(video[0xBA])
        if pixelsX == nil { try report(0xE1, "\(name) has no pixel width", .error) }
        if pixelsY == nil { try report(0xE2, "\(name) has no pixel height", .error) }
        let unit = try unsigned(video[0x54B2], default: 0)!
        let displayX = try unsigned(video[0x54B0]), displayY = try unsigned(video[0x54BA])
        if unit != 0 {
            if displayX == nil { try report(0xE2, "\(name) has an implied non pixel width", .error) }
            if displayY == nil { try report(0xE2, "\(name) has an implied non pixel height", .error) }
        }
        let width = displayX ?? (unit == 0 ? pixelsX ?? 0 : 0)
        let height = displayY ?? (unit == 0 ? pixelsY ?? 0 : 0)
        if height == 0 { try report(0xE7, "\(name) has a null display height", .error) }
        if width == 0 { try report(0xE7, "\(name) has a null display width", .error) }
        if unit == 0, let pixelsX, let pixelsY, width > 0, height > 0, width < pixelsX && height < pixelsY {
            var a = width, b = height
            while b != 0 { (a, b) = (b, a % b) }
            var score = a == 1 ? 1 : 0
            if width.multipliedFullWidth(by: pixelsY) == height.multipliedFullWidth(by: pixelsX) { score += 1 }
            if width <= pixelsX / 8 && height <= pixelsY / 8 { score += 2 }
            if !webM { score -= 1 }
            if score != 0 {
                try report(0xE3, "The output pixels for Video track #\(number) seem wrong \(width)x\(height)px from \(pixelsX)x\(pixelsY)", score > 2 ? .error : .warning)
            }
        }
        if unit == 3 {
            for (id, edge): (UInt32, String) in [(0x54BB, "top"), (0x54AA, "bottom"), (0x54CC, "left"), (0x54DD, "right")] {
                if let crop = video[id] {
                    try report(0xE4, "Video track #\(number) is using unconstrained aspect ratio and has \(edge) crop at \(crop.header.position)", .error)
                }
            }
            for (display, pixels, axis) in [(width, pixelsX, "width"), (height, pixelsY, "height")] where pixels == display {
                try report(0xE7, "DisplayUnit seems to be pixels not aspect-ratio for Video track #\(number) \(display)px \(axis) from \(display)", .warning)
            }
        } else {
            for (first, second, dimension, code, axis): (UInt32, UInt32, UInt64, Int, String) in [
                (0x54BB, 0x54AA, height, 0xE5, "vertical"), (0x54CC, 0x54DD, width, 0xE6, "horizontal")
            ] {
                let a = try unsigned(video[first], default: 0)!, b = try unsigned(video[second], default: 0)!
                if a >= dimension || b >= dimension - a {
                    try report(code, "Video track #\(number) is cropping too many \(axis) pixels \(dimension) vs \(a) + \(b)", .error)
                }
            }
        }
    }
}
