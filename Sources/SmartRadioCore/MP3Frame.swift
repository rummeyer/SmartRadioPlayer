import Foundation

/// Kopf eines MPEG-Audio-Layer-III-Frames.
public struct MP3FrameHeader: Equatable, Sendable {
    public let mpegVersion: Int      // 1, 2 oder 25 (= 2.5)
    public let bitrate: Int          // kbit/s
    public let sampleRate: Int
    public let channels: Int
    public let samplesPerFrame: Int
    public let frameLength: Int      // Bytes inkl. Header

    public var duration: Double { Double(samplesPerFrame) / Double(sampleRate) }

    private static let bitratesV1 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
    private static let bitratesV2 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]

    public init?(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, _ b3: UInt8) {
        guard b0 == 0xFF, b1 & 0xE0 == 0xE0 else { return nil }
        let versionBits = (b1 >> 3) & 0x03
        let layerBits = (b1 >> 1) & 0x03
        guard versionBits != 1, layerBits == 1 else { return nil }   // nur Layer III
        let bitrateIndex = Int(b2 >> 4)
        let rateIndex = Int((b2 >> 2) & 0x03)
        guard bitrateIndex != 0, bitrateIndex != 15, rateIndex != 3 else { return nil }
        let padding = Int((b2 >> 1) & 0x01)

        switch versionBits {
        case 3:
            mpegVersion = 1
            bitrate = Self.bitratesV1[bitrateIndex]
            sampleRate = [44100, 48000, 32000][rateIndex]
            samplesPerFrame = 1152
        case 2:
            mpegVersion = 2
            bitrate = Self.bitratesV2[bitrateIndex]
            sampleRate = [22050, 24000, 16000][rateIndex]
            samplesPerFrame = 576
        default:
            mpegVersion = 25
            bitrate = Self.bitratesV2[bitrateIndex]
            sampleRate = [11025, 12000, 8000][rateIndex]
            samplesPerFrame = 576
        }
        channels = (b3 >> 6) & 0x03 == 3 ? 1 : 2
        frameLength = (samplesPerFrame / 8) * bitrate * 1000 / sampleRate + padding
    }
}

public struct MP3Frame: Sendable {
    public let header: MP3FrameHeader
    public let data: Data

    public init(header: MP3FrameHeader, data: Data) {
        self.header = header
        self.data = data
    }

    public var duration: Double { header.duration }

    /// Gleich langer Frame, der zu Stille dekodiert (Seiteninformation und Hauptdaten = 0).
    /// So lässt sich sample-genau stummschalten, ohne den Decoder anzuhalten.
    public func silenced() -> MP3Frame {
        var bytes = [UInt8](data)
        bytes[1] |= 0x01                       // kein CRC
        for i in 4..<bytes.count { bytes[i] = 0 }
        return MP3Frame(header: header, data: Data(bytes))
    }

    public static func silent(header bytes: [UInt8]) -> MP3Frame? {
        guard bytes.count >= 4, let h = MP3FrameHeader(bytes[0], bytes[1], bytes[2], bytes[3]) else { return nil }
        var d = [UInt8](repeating: 0, count: h.frameLength)
        d[0..<4] = bytes[0..<4]
        d[1] |= 0x01
        return MP3Frame(header: h, data: Data(d))
    }
}

/// Zerlegt einen MP3-Bytestrom in einzelne Frames. Ein Frame gilt erst als gültig,
/// wenn direkt dahinter wieder ein Sync-Wort steht (schützt vor falschen Treffern).
public struct MP3FrameParser {
    private var pending: [UInt8] = []
    public private(set) var skippedBytes = 0

    public init() {}

    public mutating func reset() {
        pending.removeAll(keepingCapacity: true)
    }

    public mutating func feed(_ data: Data) -> [MP3Frame] {
        pending.append(contentsOf: data)
        var frames: [MP3Frame] = []
        var i = 0
        let n = pending.count
        while n - i >= 4 {
            guard let h = MP3FrameHeader(pending[i], pending[i + 1], pending[i + 2], pending[i + 3]) else {
                i += 1; skippedBytes += 1; continue
            }
            let len = h.frameLength
            if n - i < len + 2 { break }
            guard pending[i + len] == 0xFF, pending[i + len + 1] & 0xE0 == 0xE0 else {
                i += 1; skippedBytes += 1; continue
            }
            frames.append(MP3Frame(header: h, data: Data(pending[i..<i + len])))
            i += len
        }
        if i > 0 { pending.removeFirst(i) }
        if pending.count > 1 << 20 {            // Notbremse bei kaputtem Strom
            skippedBytes += pending.count
            pending.removeAll()
        }
        return frames
    }
}
