import Foundation

/// Zerlegt einen FLAC-Strom ohne Ogg („fLaC“, dann Metadaten, dann Frames) in Frames.
/// Ein Frame endet, wo der nächste gültige Frame-Kopf beginnt und die Prüfsumme bis dahin stimmt.
struct FLACReader {
    enum Event: Equatable {
        case setup(CodecSetup)
        case title(String)
        case frame(Data)
    }

    private var buffer = Data()
    private var inMetadata = true
    /// Ab hier wird nach dem Ende des laufenden Frames gesucht.
    private var searchFrom = 0
    /// Gültige Frame-Köpfe hinter `start`, bei denen der Frame davor nicht stimmte: Kandidaten für den nächsten Frame,
    /// falls der bei `start` kaputt ist.
    private var candidates: [Int] = []
    static let giveUpAfter = 256 * 1024

    static func looksLikeFLAC(_ data: Data) -> Bool { data.starts(with: Array("fLaC".utf8)) }

    /// `nil`, wenn es nicht nach FLAC aussieht.
    mutating func feed(_ data: Data) -> [Event]? {
        buffer.append(data)
        var events: [Event] = []
        if inMetadata {
            guard let header = readMetadata(into: &events) else { return buffer.count > Self.giveUpAfter ? nil : events }
            buffer.removeFirst(header)
            inMetadata = false
            searchFrom = 0
        }
        events += readFrames()
        return events
    }

    /// Länge des ganzen Kopfs, sobald er vollständig da ist.
    private func readMetadata(into events: inout [Event]) -> Int? {
        let b = [UInt8](buffer)
        guard b.count >= 4 else { return nil }
        guard b.starts(with: Array("fLaC".utf8)) else { return nil }
        var i = 4
        var found: [Event] = []
        while true {
            guard i + 4 <= b.count else { return nil }
            let last = b[i] & 0x80 != 0, type = b[i] & 0x7F
            let length = Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3])
            guard i + 4 + length <= b.count else { return nil }
            let body = Data(b[i + 4 ..< i + 4 + length])
            if type == 0, let info = FLACStreamInfo(block: body) { found.append(.setup(info.setup)) }
            if type == 4, let comments = VorbisComments.parse(body), let title = VorbisComments.title(from: comments) {
                found.append(.title(title))
            }
            i += 4 + length
            if last { break }
        }
        events += found
        return i
    }

    private mutating func readFrames() -> [Event] {
        var events: [Event] = []
        let b = [UInt8](buffer)
        var start = 0
        // Den Anfang des ersten Frames suchen (nach einem Abriss kann Müll davor liegen).
        while start + 16 <= b.count, Self.headerLength(b, at: start) == nil { start += 1 }
        guard start + 16 <= b.count else {
            buffer.removeFirst(max(0, min(start, b.count - 16)))
            searchFrom = 0
            candidates = []
            return events
        }
        var next = max(start + 16, searchFrom)
        var candidates = start == 0 ? self.candidates : []
        while next + 16 <= b.count {
            if Self.headerLength(b, at: next) != nil {
                if Self.crc16(b, start, next) == 0 {
                    events.append(.frame(Data(b[start ..< next])))
                    start = next
                } else if let good = candidates.first(where: { Self.crc16(b, $0, next) == 0 }) {
                    // Der Frame bei `start` ist kaputt; ab `good` stimmt es wieder: ihn auslassen.
                    events.append(.frame(Data(b[good ..< next])))
                    start = next
                } else {
                    candidates.append(next)
                    if candidates.count > 16 { candidates.removeFirst() }
                    next += 1
                    continue
                }
                candidates = []
                next = start + 16
                continue
            }
            next += 1
        }
        buffer.removeFirst(start)
        searchFrom = max(16, next - start)
        self.candidates = candidates.map { $0 - start }
        // Ohne gültiges Ende nach so viel Daten: Der Frame war kaputt, weitersuchen ab dem nächsten Kopf.
        if buffer.count > Self.giveUpAfter {
            buffer.removeFirst(1)
            searchFrom = 0
            self.candidates = []
        }
        return events
    }

    /// Länge des Frame-Kopfs bei `i`, wenn dort ein gültiger steht (mit CRC-8).
    static func headerLength(_ b: [UInt8], at i: Int) -> Int? {
        guard i + 6 <= b.count, b[i] == 0xFF, b[i + 1] & 0xFE == 0xF8 else { return nil }
        let blockCode = b[i + 2] >> 4, rateCode = b[i + 2] & 0x0F
        let channels = b[i + 3] >> 4, sizeCode = (b[i + 3] >> 1) & 0x07
        guard blockCode != 0, rateCode != 0x0F, channels < 11, sizeCode != 3, b[i + 3] & 1 == 0 else { return nil }
        var j = i + 4
        // Frame- bzw. Samplenummer, UTF-8-artig: 1 bis 7 Bytes.
        let lead = b[j]
        let extra: Int = switch lead {
        case 0x00 ... 0x7F: 0
        case 0xC0 ... 0xDF: 1
        case 0xE0 ... 0xEF: 2
        case 0xF0 ... 0xF7: 3
        case 0xF8 ... 0xFB: 4
        case 0xFC ... 0xFD: 5
        case 0xFE: 6
        default: -1
        }
        guard extra >= 0, j + 1 + extra <= b.count else { return nil }
        for k in 1 ... max(1, extra) where extra > 0 { guard b[j + k] & 0xC0 == 0x80 else { return nil } }
        j += 1 + extra
        if blockCode == 6 { j += 1 } else if blockCode == 7 { j += 2 }
        if rateCode == 12 { j += 1 } else if rateCode == 13 || rateCode == 14 { j += 2 }
        guard j < b.count else { return nil }
        var crc: UInt8 = 0
        for k in i ..< j { crc = crc8Table[Int(crc ^ b[k])] }
        return crc == b[j] ? j + 1 - i : nil
    }

    private static let crc8Table: [UInt8] = (0 ..< 256).map { i -> UInt8 in
        var c = UInt8(i)
        for _ in 0 ..< 8 { c = c & 0x80 != 0 ? (c << 1) ^ 0x07 : c << 1 }
        return c
    }

    private static let crc16Table: [UInt16] = (0 ..< 256).map { i -> UInt16 in
        var c = UInt16(i) << 8
        for _ in 0 ..< 8 { c = c & 0x8000 != 0 ? (c << 1) ^ 0x8005 : c << 1 }
        return c
    }

    /// CRC-16 über den ganzen Frame samt seiner eigenen Prüfsumme am Ende: 0, wenn er stimmt.
    static func crc16(_ b: [UInt8], _ from: Int, _ to: Int) -> UInt16 {
        var crc: UInt16 = 0
        for k in from ..< to { crc = (crc << 8) ^ crc16Table[Int(UInt8(crc >> 8) ^ b[k])] }
        return crc
    }
}
