import AudioToolbox
import Foundation

/// Was ein Decoder von Apple braucht: Format und „Magic Cookie“, so wie AudioFileStream sie für Ogg und FLAC liefert.
struct CodecSetup: Equatable {
    var format: AudioStreamBasicDescription
    var cookie: Data
    /// Was einen neuen Decoder verlangt; ohne Angabe das ganze Cookie. Bei Vorbis ohne die Kommentare,
    /// bei FLAC ohne Länge und MD5: Die ändern sich mit jedem Song, der Decoder aber muss nicht neu anfangen.
    var decoderKey: Data?

    var sampleRate: Double { format.mSampleRate }
    var channels: Int { Int(format.mChannelsPerFrame) }

    static func == (a: CodecSetup, b: CodecSetup) -> Bool {
        a.format.mFormatID == b.format.mFormatID && a.format.mSampleRate == b.format.mSampleRate
            && a.format.mChannelsPerFrame == b.format.mChannelsPerFrame && (a.decoderKey ?? a.cookie) == (b.decoderKey ?? b.cookie)
    }
}

/// Die Codecs in Ogg, die Radiosender verwenden, und wie man ihre Köpfe liest.
enum OggCodec: Equatable {
    case opus, vorbis, flac(headers: Int)

    /// „vorb“: erst in neueren SDKs benannt.
    static let vorbisFormat = AudioFormatID(0x766F_7262)

    var name: String {
        switch self {
        case .opus: "Opus"
        case .vorbis: "Vorbis"
        case .flac: "FLAC"
        }
    }

    /// Erkennt den Codec am ersten Paket eines logischen Stroms; `nil` bei allem anderen (Theora, Skeleton …).
    static func identify(_ packet: Data) -> OggCodec? {
        let b = [UInt8](packet.prefix(9))
        if packet.starts(with: Array("OpusHead".utf8)) { return .opus }
        if b.count >= 7, b[0] == 1, Array(b[1 ... 6]) == Array("vorbis".utf8) { return .vorbis }
        if b.count >= 9, b[0] == 0x7F, Array(b[1 ... 4]) == Array("FLAC".utf8) {
            return .flac(headers: Int(b[7]) << 8 | Int(b[8]))
        }
        return nil
    }

    /// Name des Formats für die Meldung „nicht unterstützt“.
    static func describe(_ packet: Data) -> String {
        if packet.count > 7, packet[packet.startIndex] == 0x80, packet.dropFirst().starts(with: Array("theora".utf8)) { return "Ogg Theora (Video)" }
        if packet.starts(with: Array("Speex".utf8)) { return "Ogg Speex" }
        return "Ogg"
    }

    /// Wie viele Pakete nach dem ersten noch zum Kopf gehören, bevor Audio kommt.
    /// Bei FLAC sagt das erste Paket es selbst; 0 heißt dort „unbekannt“: dann bis zum ersten Frame.
    var headerPackets: Int? {
        switch self {
        case .opus: 1          // OpusTags
        case .vorbis: 2        // Kommentar, Setup
        case .flac(let n): n == 0 ? nil : n
        }
    }

    /// Format und Cookie aus allen Kopfpaketen (das erste eingeschlossen).
    func setup(from headers: [Data]) -> CodecSetup? {
        guard let first = headers.first else { return nil }
        let b = [UInt8](first)
        switch self {
        case .opus:
            guard b.count >= 19 else { return nil }
            var f = AudioStreamBasicDescription()
            f.mFormatID = kAudioFormatOpus
            f.mSampleRate = 48000
            f.mChannelsPerFrame = UInt32(b[9])
            return CodecSetup(format: f, cookie: first)
        case .vorbis:
            guard headers.count >= 3, b.count >= 16 else { return nil }
            var f = AudioStreamBasicDescription()
            f.mFormatID = Self.vorbisFormat
            f.mChannelsPerFrame = UInt32(b[11])
            f.mSampleRate = Double(UInt32(b[12]) | UInt32(b[13]) << 8 | UInt32(b[14]) << 16 | UInt32(b[15]) << 24)
            // Xiph-Schnürung: Anzahl − 1, die Längen der ersten beiden, dann alle drei Köpfe.
            var cookie = Data([2])
            for header in headers.prefix(2) {
                var n = header.count
                while n >= 255 { cookie.append(255); n -= 255 }
                cookie.append(UInt8(n))
            }
            for header in headers.prefix(3) { cookie.append(header) }
            return CodecSetup(format: f, cookie: cookie, decoderKey: headers[0] + headers[2])
        case .flac:
            // 0x7F "FLAC" Version(2) Anzahl(2) "fLaC", dann der STREAMINFO-Block mit seinem Kopf.
            guard b.count >= 13 + 38 else { return nil }
            return FLACStreamInfo(block: Data(b[17 ..< 17 + 34]))?.setup
        }
    }

    /// Die Kommentare eines Kopfpakets („ARTIST=…“, „TITLE=…“), falls es welche trägt.
    func comments(in packet: Data) -> [String: String]? {
        switch self {
        case .opus:
            guard packet.starts(with: Array("OpusTags".utf8)) else { return nil }
            return VorbisComments.parse(packet.dropFirst(8))
        case .vorbis:
            guard packet.first == 3, packet.dropFirst().starts(with: Array("vorbis".utf8)) else { return nil }
            return VorbisComments.parse(packet.dropFirst(7))
        case .flac:
            // Metadatenblock Typ 4: VORBIS_COMMENT.
            guard let type = packet.first, type & 0x7F == 4, packet.count > 4 else { return nil }
            return VorbisComments.parse(packet.dropFirst(4))
        }
    }
}

/// Kommentare im Vorbis-Format (auch bei Opus und FLAC): Längen in Little Endian, „NAME=Wert“.
enum VorbisComments {
    static func parse(_ data: Data) -> [String: String]? {
        let b = [UInt8](data)
        var i = 0
        func u32() -> Int? {
            guard i + 4 <= b.count else { return nil }
            defer { i += 4 }
            return Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24
        }
        guard let vendor = u32(), i + vendor <= b.count else { return nil }
        i += vendor
        guard let count = u32() else { return nil }
        var result: [String: String] = [:]
        for _ in 0 ..< min(count, 1000) {
            guard let n = u32(), i + n <= b.count else { break }
            let entry = String(decoding: b[i ..< i + n], as: UTF8.self)
            i += n
            guard let eq = entry.firstIndex(of: "=") else { continue }
            result[entry[..<eq].uppercased()] = String(entry[entry.index(after: eq)...])
        }
        return result
    }

    /// „Interpret - Titel“ wie bei ICY; manche Sender schreiben beides schon in TITLE.
    static func title(from comments: [String: String]) -> String? {
        let title = comments["TITLE"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let artist = comments["ARTIST"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if title.isEmpty { return artist.isEmpty ? nil : artist }
        return artist.isEmpty ? title : "\(artist) - \(title)"
    }
}

/// Der STREAMINFO-Block von FLAC (34 Bytes).
struct FLACStreamInfo {
    let maxBlockSize: Int
    let sampleRate: Double
    let channels: Int
    let bitsPerSample: Int

    init?(block: Data) {
        let b = [UInt8](block)
        guard b.count >= 34 else { return nil }
        maxBlockSize = Int(b[2]) << 8 | Int(b[3])
        let rate = Int(b[10]) << 12 | Int(b[11]) << 4 | Int(b[12]) >> 4
        channels = Int((b[12] >> 1) & 0x07) + 1
        bitsPerSample = Int((b[12] & 0x01) << 4 | b[13] >> 4) + 1
        guard rate > 0 else { return nil }
        sampleRate = Double(rate)
        self.block = Data(b.prefix(34))
    }

    private let block: Data

    /// Wie AudioFileStream es meldet: Bits der Quelle als Flag, Cookie ist der „dfLa“-Kasten aus MP4.
    var setup: CodecSetup {
        var f = AudioStreamBasicDescription()
        f.mFormatID = kAudioFormatFLAC
        f.mSampleRate = sampleRate
        f.mChannelsPerFrame = UInt32(channels)
        f.mFramesPerPacket = UInt32(maxBlockSize)
        f.mFormatFlags = switch bitsPerSample {
        case ...16: kAppleLosslessFormatFlag_16BitSourceData
        case ...20: kAppleLosslessFormatFlag_20BitSourceData
        case ...24: kAppleLosslessFormatFlag_24BitSourceData
        default: kAppleLosslessFormatFlag_32BitSourceData
        }
        var cookie = Data([0, 0, 0, 50]) + Data("dfLa".utf8) + Data([0, 0, 0, 0])
        cookie += Data([0x80, 0, 0, 34]) + block
        return CodecSetup(format: f, cookie: cookie, decoderKey: block.prefix(18))
    }
}
