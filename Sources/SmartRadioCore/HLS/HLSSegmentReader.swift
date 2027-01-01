import Foundation

/// Holt aus einem HLS-Abschnitt das Audio (MP3 oder AAC mit ADTS-Kopf, wie in einem durchgehenden Stream)
/// und den Titel, falls einer mitkommt. Zwei Verpackungen kommen bei Radio vor:
/// - „packed audio“: ADTS oder MP3 direkt, davor ein ID3-Tag mit Zeitstempel und manchmal dem Titel;
/// - MPEG-TS: Audio in PES-Paketen, Titel als zeitgesteuertes ID3 in einem eigenen Datenstrom.
/// Hält den Stand zwischen den Abschnitten, denn PAT und PMT kommen nicht in jedem.
struct HLSSegmentReader {
    enum Failure: Error, Equatable {
        /// fMP4, LATM, verschlüsselt …: Was es war, steht dabei.
        case unsupported(String)
    }

    enum Event: Equatable {
        case audio(Data)
        case title(String)
    }

    /// Ton und Titel in der Reihenfolge des Abschnitts: Ein Titel gilt ab dem Ton, der nach ihm kommt.
    struct Output: Equatable {
        var events: [Event] = []
        var audio: Data { events.reduce(into: Data()) { if case .audio(let data) = $1 { $0 += data } } }
        var titles: [String] { events.compactMap { if case .title(let title) = $0 { title } else { nil } } }
    }

    private var pmtPID: Int?
    private var audioPID: Int?
    private var id3PID: Int?
    private var unsupportedAudio: String?
    private var pendingID3 = Data()

    mutating func read(_ segment: Data) throws -> Output {
        if segment.first == 0x47, segment.count >= 188, segment.count < 376 || segment[segment.startIndex + 188] == 0x47 {
            return try readTransportStream(segment)
        }
        if Self.isFragmentedMP4(segment) { throw Failure.unsupported("HLS (fMP4)") }
        var output = Output()
        var rest = segment[...]
        // Mehrere ID3-Tags hintereinander sind erlaubt.
        while let tag = ID3Tag(rest) {
            if let title = tag.title { output.events.append(.title(title)) }
            rest = rest.dropFirst(tag.length)
        }
        if !rest.isEmpty { output.events.append(.audio(Data(rest))) }
        return output
    }

    static func isFragmentedMP4(_ data: Data) -> Bool {
        guard data.count >= 8 else { return false }
        let type = String(decoding: data[data.startIndex + 4 ..< data.startIndex + 8], as: UTF8.self)
        return ["ftyp", "styp", "moof", "sidx"].contains(type)
    }

    // MARK: MPEG-TS

    private mutating func readTransportStream(_ data: Data) throws -> Output {
        var output = Output()
        var audio = Data()
        // Wo der Titel in `pendingID3` hingehört; ganz ist er erst später da.
        var titlePosition = 0
        func flushAudio() {
            guard !audio.isEmpty else { return }
            output.events.append(.audio(audio))
            audio = Data()
        }
        let bytes = [UInt8](data)
        var i = 0
        while i + 188 <= bytes.count {
            guard bytes[i] == 0x47 else {
                // Aus dem Takt: bis zum nächsten Sync-Byte weitersuchen.
                i += 1
                continue
            }
            defer { i += 188 }
            let start = bytes[i + 1] & 0x40 != 0
            let pid = Int(bytes[i + 1] & 0x1F) << 8 | Int(bytes[i + 2])
            let adaptation = (bytes[i + 3] >> 4) & 0x3
            var offset = i + 4
            if adaptation == 2 { continue }                        // nur Anpassungsfeld, keine Nutzdaten
            if adaptation == 3 { offset += 1 + Int(bytes[i + 4]) }
            guard offset < i + 188 else { continue }
            let payload = bytes[offset ..< i + 188]
            if pid == 0 {
                readPAT(payload, start: start)
            } else if pid == pmtPID {
                readPMT(payload, start: start)
                if audioPID == nil, let unsupportedAudio { throw Failure.unsupported(unsupportedAudio) }
            } else if pid == audioPID {
                audio.append(contentsOf: start ? Self.pesPayload(payload) : payload)
            } else if pid == id3PID {
                if start {
                    flushAudio()
                    if let title = takePendingTitle() { output.events.insert(.title(title), at: titlePosition) }
                    titlePosition = output.events.count
                    pendingID3 = Data(Self.pesPayload(payload))
                } else {
                    pendingID3.append(contentsOf: payload)
                }
            }
        }
        flushAudio()
        if let title = takePendingTitle() { output.events.insert(.title(title), at: titlePosition) }
        return output
    }

    /// Ein fertig gelesener Titel zählt einmal; ein angefangenes Tag geht im nächsten Abschnitt weiter.
    private mutating func takePendingTitle() -> String? {
        guard let title = ID3Tag(pendingID3)?.title else { return nil }
        pendingID3 = Data()
        return title
    }

    /// Nach dem `pointer_field` beginnt die Tabelle.
    private static func section(_ payload: ArraySlice<UInt8>, start: Bool) -> ArraySlice<UInt8>? {
        guard start, let pointer = payload.first else { return nil }
        let begin = payload.startIndex + 1 + Int(pointer)
        guard begin + 3 <= payload.endIndex else { return nil }
        let length = Int(payload[begin + 1] & 0x0F) << 8 | Int(payload[begin + 2])
        return payload[begin ..< min(payload.endIndex, begin + 3 + length)]
    }

    private mutating func readPAT(_ payload: ArraySlice<UInt8>, start: Bool) {
        guard let table = Self.section(payload, start: start), table.count >= 12 else { return }
        var j = table.startIndex + 8
        while j + 4 <= table.endIndex - 4 {                         // ohne CRC am Ende
            let program = Int(table[j]) << 8 | Int(table[j + 1])
            if program != 0 {
                pmtPID = Int(table[j + 2] & 0x1F) << 8 | Int(table[j + 3])
                return
            }
            j += 4
        }
    }

    private mutating func readPMT(_ payload: ArraySlice<UInt8>, start: Bool) {
        guard let table = Self.section(payload, start: start), table.count >= 16 else { return }
        let infoLength = Int(table[table.startIndex + 10] & 0x0F) << 8 | Int(table[table.startIndex + 11])
        var j = table.startIndex + 12 + infoLength
        var audio: Int?, id3: Int?
        while j + 5 <= table.endIndex - 4 {
            let type = table[j]
            let pid = Int(table[j + 1] & 0x1F) << 8 | Int(table[j + 2])
            let esLength = Int(table[j + 3] & 0x0F) << 8 | Int(table[j + 4])
            switch type {
            case 0x0F, 0x03, 0x04: if audio == nil { audio = pid }   // AAC mit ADTS, MPEG-Audio (MP3)
            case 0x11: unsupportedAudio = "HLS (AAC LATM)"
            case 0x81, 0x87: unsupportedAudio = "HLS (AC-3)"
            case 0x15: id3 = pid                                      // zeitgesteuerte Metadaten (ID3)
            default: break
            }
            j += 5 + esLength
        }
        audioPID = audio
        id3PID = id3
    }

    /// Nutzdaten eines PES-Pakets ohne dessen Kopf.
    static func pesPayload(_ packet: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        let s = packet.startIndex
        guard packet.count >= 9, packet[s] == 0, packet[s + 1] == 0, packet[s + 2] == 1 else { return packet }
        let begin = s + 9 + Int(packet[s + 8])
        return begin <= packet.endIndex ? packet[begin...] : []
    }
}

/// Ein ID3v2-Tag am Anfang von Daten; liefert „Interpret - Titel“, sofern TIT2 darin steht.
struct ID3Tag {
    let length: Int
    let title: String?

    init?(_ data: some Collection<UInt8>) {
        let bytes = Array(data.prefix(10))
        guard bytes.count == 10, bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33 else { return nil }
        let size = Self.syncsafe(bytes[6...9])
        let footer = bytes[5] & 0x10 != 0 ? 10 : 0
        length = 10 + size + footer
        let body = Array(data.dropFirst(10).prefix(size))
        let version = bytes[3]
        var frames: [String: String] = [:]
        var j = 0
        while j + 10 <= body.count {
            let id = String(decoding: body[j ..< j + 4], as: UTF8.self)
            guard id.allSatisfy({ $0.isLetter || $0.isNumber }) else { break }
            let frameSize = version >= 4 ? Self.syncsafe(body[j + 4 ... j + 7])
                : body[j + 4 ... j + 7].reduce(0) { $0 << 8 | Int($1) }
            let start = j + 10, end = min(body.count, start + frameSize)
            if id.hasPrefix("T"), start < end { frames[id] = Self.text(Array(body[start ..< end])) }
            j = end
        }
        let parts = [frames["TPE1"], frames["TIT2"]].compactMap { $0 }.filter { !$0.isEmpty }
        title = frames["TIT2"].map { _ in parts.joined(separator: " - ") }
    }

    private static func syncsafe(_ b: ArraySlice<UInt8>) -> Int { b.reduce(0) { $0 << 7 | Int($1 & 0x7F) } }

    private static func text(_ b: [UInt8]) -> String? {
        guard let encoding = b.first else { return nil }
        let content = Data(b.dropFirst())
        let string: String? = switch encoding {
        case 1: String(data: content, encoding: .utf16)
        case 2: String(data: content, encoding: .utf16BigEndian)
        case 3: String(data: content, encoding: .utf8)
        default: String(data: content, encoding: .isoLatin1)
        }
        return string?.trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespacesAndNewlines))
    }
}
