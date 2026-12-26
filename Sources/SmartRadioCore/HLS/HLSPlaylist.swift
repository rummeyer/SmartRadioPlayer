import Foundation

/// Eine HLS-Liste (RFC 8216), soweit Radio sie braucht: entweder eine Auswahl an Fassungen (Master)
/// oder die laufende Folge von Abschnitten (Media).
enum HLSPlaylist: Equatable {
    case master([Variant])
    case media(Media)

    struct Variant: Equatable {
        let url: URL
        let bandwidth: Int
        let codecs: String
        /// Nur Ton, kein Bild.
        var isAudioOnly: Bool {
            let c = codecs.lowercased()
            return !c.isEmpty && !c.contains("avc") && !c.contains("hvc") && !c.contains("hev")
        }
    }

    struct Media: Equatable {
        struct Segment: Equatable {
            let sequence: Int
            let url: URL
            let duration: Double
        }
        var targetDuration: Double
        var segments: [Segment]
        /// Die Liste ist abgeschlossen (kein Live-Strom).
        var ended: Bool
        /// Abschnitte im fMP4-Format (`#EXT-X-MAP`): nicht unterstützt.
        var fragmentedMP4: Bool
        /// Verschlüsselt (`#EXT-X-KEY` mit Methode außer NONE): nicht unterstützt.
        var encrypted: Bool

        /// Der Sender zählt wieder von vorn: Seine Liste liegt weit vor dem nächsten erwarteten Abschnitt. Ein, zwei fehlende
        /// Abschnitte zählen nicht: Manche Server hinken kurz hinterher.
        func isRestarted(expecting next: Int) -> Bool {
            guard let last = segments.last else { return false }
            return last.sequence &+ segments.count &+ 1 < next
        }
    }

    enum ParseError: Error { case notHLS }

    static func parse(_ text: String, base: URL) throws -> HLSPlaylist {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard lines.first?.hasPrefix("#EXTM3U") == true else { throw ParseError.notHLS }
        if lines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }) { return .master(variants(lines, base: base)) }
        if let audio = audioRendition(lines, base: base) { return .master([audio]) }
        return .media(media(lines, base: base))
    }

    private static func variants(_ lines: [String], base: URL) -> [Variant] {
        var result: [Variant] = []
        for (i, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF:") {
            guard let uri = lines.dropFirst(i + 1).first(where: { !$0.hasPrefix("#") }),
                  let url = URL(string: uri, relativeTo: base)?.absoluteURL else { continue }
            let attributes = attributeList(String(line.dropFirst("#EXT-X-STREAM-INF:".count)))
            result.append(Variant(url: url, bandwidth: Int(attributes["BANDWIDTH"] ?? "") ?? 0, codecs: attributes["CODECS"] ?? ""))
        }
        if let audio = audioRendition(lines, base: base) { result.append(audio) }
        return result
    }

    /// Eigene Tonspur neben Bild-Fassungen (`#EXT-X-MEDIA:TYPE=AUDIO`).
    private static func audioRendition(_ lines: [String], base: URL) -> Variant? {
        for line in lines where line.hasPrefix("#EXT-X-MEDIA:") {
            let attributes = attributeList(String(line.dropFirst("#EXT-X-MEDIA:".count)))
            if attributes["TYPE"] == "AUDIO", let uri = attributes["URI"], let url = URL(string: uri, relativeTo: base)?.absoluteURL {
                return Variant(url: url, bandwidth: 0, codecs: "mp4a")
            }
        }
        return nil
    }

    private static func media(_ lines: [String], base: URL) -> Media {
        var target = 10.0, sequence = 0, duration = 0.0
        var media = Media(targetDuration: target, segments: [], ended: false, fragmentedMP4: false, encrypted: false)
        for line in lines {
            if line.hasPrefix("#EXT-X-TARGETDURATION:") {
                target = Double(line.dropFirst("#EXT-X-TARGETDURATION:".count)) ?? target
            } else if line.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") {
                sequence = Int(line.dropFirst("#EXT-X-MEDIA-SEQUENCE:".count)) ?? 0
            } else if line.hasPrefix("#EXTINF:") {
                duration = Double(line.dropFirst("#EXTINF:".count).split(separator: ",").first ?? "") ?? 0
            } else if line.hasPrefix("#EXT-X-ENDLIST") {
                media.ended = true
            } else if line.hasPrefix("#EXT-X-MAP") {
                media.fragmentedMP4 = true
            } else if line.hasPrefix("#EXT-X-KEY:") {
                let method = attributeList(String(line.dropFirst("#EXT-X-KEY:".count)))["METHOD"] ?? "NONE"
                if method != "NONE" { media.encrypted = true }
            } else if !line.hasPrefix("#"), let url = URL(string: line, relativeTo: base)?.absoluteURL {
                media.segments.append(.init(sequence: sequence, url: url, duration: duration))
                sequence &+= 1
            }
        }
        media.targetDuration = target
        return media
    }

    /// `KEY=VALUE,KEY="VALUE, MIT KOMMA"`.
    static func attributeList(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        var key = "", value = "", inKey = true, quoted = false
        func flush() {
            if !key.isEmpty { result[key.trimmingCharacters(in: .whitespaces)] = value }
            key = ""; value = ""; inKey = true
        }
        for ch in text {
            if inKey {
                if ch == "=" { inKey = false } else if ch != "," { key.append(ch) }
            } else if ch == "\"" {
                quoted.toggle()
            } else if ch == ",", !quoted {
                flush()
            } else {
                value.append(ch)
            }
        }
        flush()
        return result
    }
}
