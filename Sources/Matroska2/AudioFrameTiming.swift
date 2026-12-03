import Foundation
import VorbisTiming

/// Packet durations used by foundation-source when splitting a lace at a cluster boundary.
public struct AudioFrameTiming {
    private let track: Track
    private let vorbis: VorbisTiming?
    public init(track: Track) throws {
        self.track = track
        vorbis = track.codec == "A_VORBIS" ? try track.vorbisTiming() : nil
    }

    public func nanoseconds(for encoded: Data) throws -> Int64? {
        try nanoseconds(forDecodedFrame: track.decode(encoded))
    }

    public func nanoseconds(forDecodedFrame frame: Data) throws -> Int64? {
        let samples: Int, rate: Int
        if let vorbis {
            samples = try vorbis.foundationBlockSize(for: frame)
            rate = Int(vorbis.sampleRate)
        } else if ["A_MPEG/L1", "A_MPEG/L2", "A_MPEG/L3"].contains(track.codec) {
            guard frame.count >= 3 else { throw CoreError.invalidData }
            let version = Int((frame[1] >> 3) & 3), layer = Int((frame[1] >> 1) & 3)
            let frequency = Int((frame[2] >> 2) & 3)
            guard version != 1, layer != 0, frequency != 3 else { throw CoreError.invalidData }
            rate = [44100, 48000, 32000][frequency] >> [2, 0, 1, 0][version]
            samples = layer == 3 ? 384 : (layer == 1 && version != 3 ? 576 : 1152)
        } else if track.codec == "A_AC3" {
            guard frame.count >= 6 else { throw CoreError.invalidData }
            let code = Int(frame[5] >> 3), frequency = Int(frame[4] >> 6)
            guard (8...10).contains(code), frequency < 3 else { throw CoreError.invalidData }
            rate = [48000, 44100, 32000][frequency] >> (code - 8)
            samples = 1536
        } else if track.codec == "A_EAC3" {
            guard frame.count >= 5 else { throw CoreError.invalidData }
            let frequency = Int(frame[4] >> 6), blocks = Int(frame[4] >> 4 & 3)
            guard frequency < 3 || blocks < 3 else { throw CoreError.invalidData }
            rate = [48000,44100,32000,24000,22050,16000][frequency == 3 ? 3 + blocks : frequency]
            samples = frequency == 3 ? 1536 : [256,512,768,1536][blocks]
        } else if track.codec == "A_DTS" {
            guard frame.count >= 9 else { throw CoreError.invalidData }
            rate = [0,8000,16000,32000,0,0,11025,22050,44100,0,0,12000,24000,48000,0,0][Int(frame[8] >> 2 & 15)]
            samples = ((Int(frame[4] & 1) << 7) + Int(frame[5] >> 2) + 1) * 32
        } else if track.codec == "A_AAC" || track.codec.hasPrefix("A_AAC/") {
            guard let hz = track.sampleRate, let frequency = Int(exactly: hz.rounded(.towardZero)) else { return nil }
            rate = frequency
            samples = 1024
        } else {
            return track.defaultDuration.flatMap(Int64.init(exactly:))
        }
        guard rate > 0 else { throw CoreError.invalidData }
        return Int64(samples) * 1_000_000_000 / Int64(rate)
    }
}
