import Foundation

public enum AudioCodec: Sendable {
    case mp3, aac

    public var fileExtension: String { self == .mp3 ? "mp3" : "aac" }
    var contentType: String { self == .mp3 ? "audio/mpeg" : "audio/aac" }
}

/// Kopf eines MP3-Frames (MPEG Audio Layer III) oder eines AAC-Frames im ADTS-Format.
public struct AudioFrameHeader: Equatable, Sendable {
    public let codec: AudioCodec
    public let mpegVersion: Int      // 1, 2 oder 25 (= 2.5)
    public let bitrate: Int          // kbit/s
    public let sampleRate: Int
    public let channels: Int
    public let samplesPerFrame: Int
    public let frameLength: Int      // Bytes inkl. Header
    public let headerLength: Int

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
        codec = .mp3
        headerLength = 4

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

    static let adtsSampleRates = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]

    /// ADTS-Kopf (AAC). Bei HE-AAC nennt er die halbe Abtastrate; die Dauer stimmt trotzdem.
    public init?(adts b: ArraySlice<UInt8>) {
        let i = b.startIndex
        guard b.count >= 7, b[i] == 0xFF, b[i + 1] & 0xF6 == 0xF0 else { return nil }
        let rateIndex = Int((b[i + 2] >> 2) & 0x0F)
        guard rateIndex < Self.adtsSampleRates.count else { return nil }
        codec = .aac
        mpegVersion = b[i + 1] & 0x08 == 0 ? 4 : 2
        bitrate = 0                      // steht nicht im Kopf
        sampleRate = Self.adtsSampleRates[rateIndex]
        let configuration = Int(b[i + 2] & 0x01) << 2 | Int(b[i + 3] >> 6)
        channels = configuration == 0 ? 2 : configuration
        samplesPerFrame = 1024 * (Int(b[i + 6] & 0x03) + 1)
        frameLength = Int(b[i + 3] & 0x03) << 11 | Int(b[i + 4]) << 3 | Int(b[i + 5] >> 5)
        headerLength = b[i + 1] & 0x01 == 1 ? 7 : 9
        guard frameLength > headerLength else { return nil }
    }
}

public struct AudioFrame: Sendable {
    public let header: AudioFrameHeader
    public let data: Data
    /// Lautstärke, mit der dieser Frame zu spielen ist (siehe `EvenVolume`); eingerechnet wird sie erst bei der Ausgabe.
    public var gain: Float = 1
    /// Klingt gleichzeitig aus: der Frame des vorigen Songs beim Überblenden (siehe `TimeShiftEngine.overlaps`).
    public var underneath: [AudioFrame] = []
    /// Beim Nachpuffern: Stelle der Musik, die `StreamMixer` über diesen stillen Frame legt (siehe `BufferLoop`).
    var loopTime: Double?

    public init(header: AudioFrameHeader, data: Data) {
        self.header = header
        self.data = data
    }

    public var duration: Double { header.duration }

    /// Gleich langer Frame, der zu Stille dekodiert (Seiteninformation und Hauptdaten = 0).
    /// So lässt sich sample-genau stummschalten, ohne den Decoder anzuhalten.
    public func silenced() -> AudioFrame {
        if header.codec == .aac { return Self.silentAAC(like: self) }
        var bytes = [UInt8](data)
        bytes[1] |= 0x01                       // kein CRC
        for i in 4..<bytes.count { bytes[i] = 0 }
        return AudioFrame(header: header, data: Data(bytes))
    }

    /// Nutzdaten ohne ADTS-Kopf, wie sie Apples AAC-Decoder erwartet.
    var payload: Data { header.codec == .aac ? data.dropFirst(header.headerLength) : data }

    /// Stiller AAC-Frame mit gleicher Abtastrate und Dauer (kürzer, AAC hat variable Framelängen).
    private static func silentAAC(like frame: AudioFrame) -> AudioFrame {
        let mono: [UInt8] = [0x00, 0xC8, 0x00, 0x80, 0x23, 0x80]
        let stereo: [UInt8] = [0x21, 0x00, 0x49, 0x90, 0x02, 0x19, 0x00, 0x23, 0x80]
        guard frame.header.channels <= 2 else { return frame }
        let block = frame.header.channels == 1 ? mono : stereo
        var bytes = adtsHeader(sampleRate: frame.header.sampleRate, channels: frame.header.channels, payload: block.count)
        bytes += block
        guard let header = AudioFrameHeader(adts: bytes[...]) else { return frame }
        return AudioFrame(header: header, data: Data(bytes))
    }

    /// ADTS-Kopf für einen AAC-LC-Frame.
    static func adtsHeader(sampleRate: Int, channels: Int, payload: Int) -> [UInt8] {
        let rate = AudioFrameHeader.adtsSampleRates.firstIndex(of: sampleRate) ?? 4
        let length = payload + 7
        return [0xFF, 0xF1, UInt8(1 << 6 | rate << 2 | channels >> 2), UInt8((channels & 3) << 6 | length >> 11),
                UInt8(length >> 3 & 0xFF), UInt8((length & 7) << 5 | 0x1F), 0xFC]
    }

    public static func silent(header bytes: [UInt8]) -> AudioFrame? {
        guard bytes.count >= 4, let h = AudioFrameHeader(bytes[0], bytes[1], bytes[2], bytes[3]) else { return nil }
        var d = [UInt8](repeating: 0, count: h.frameLength)
        d[0..<4] = bytes[0..<4]
        d[1] |= 0x01
        return AudioFrame(header: h, data: Data(d))
    }
}

/// Zerlegt einen MP3- oder AAC-Bytestrom (ADTS) in einzelne Frames. Ein Frame gilt erst als gültig,
/// wenn direkt dahinter wieder ein passender Kopf steht (schützt vor falschen Treffern).
/// Der erste gültige Frame legt das Format fest.
public struct AudioFrameParser {
    private var pending: [UInt8] = []
    private var codec: AudioCodec?

    public init() {}

    public mutating func reset() {
        pending.removeAll(keepingCapacity: true)
        codec = nil
    }

    private func header(at i: Int) -> AudioFrameHeader? {
        guard pending[i] == 0xFF else { return nil }
        if codec != .aac, let h = AudioFrameHeader(pending[i], pending[i + 1], pending[i + 2], pending[i + 3]) { return h }
        return codec != .mp3 ? AudioFrameHeader(adts: pending[i..<i + 7]) : nil
    }

    public mutating func feed(_ data: Data) -> [AudioFrame] {
        pending.append(contentsOf: data)
        var frames: [AudioFrame] = []
        var i = 0
        let n = pending.count
        while n - i >= 7 {
            guard let h = header(at: i) else {
                i += 1; continue
            }
            let len = h.frameLength
            if n - i < len + 7 { break }
            guard let next = header(at: i + len), next.codec == h.codec, next.sampleRate == h.sampleRate else {
                i += 1; continue
            }
            codec = h.codec
            frames.append(AudioFrame(header: h, data: Data(pending[i..<i + len])))
            i += len
        }
        if i > 0 { pending.removeFirst(i) }
        if pending.count > 1 << 20 {            // Notbremse bei kaputtem Strom
            pending.removeAll()
            codec = nil
        }
        return frames
    }
}
