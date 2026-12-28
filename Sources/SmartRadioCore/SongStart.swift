import Foundation

/// Wie lange nach dem Songanfang ein Sender seine Titel meldet. Viele Sender liegen fast konstant daneben
/// (gemessen: Klassik Radio 30–31 s, Beats Radio um 40 s). Ist der Wert stabil, hilft er auch bei Songs,
/// die Shazam nicht kennt.
public struct TitleDelay: Sendable {
    /// Größerer Abstand zwischen Songanfang und Meldung gilt als Fehlmessung.
    public static let maximum = 75.0
    /// Wird mit dem Sender gespeichert und mit jedem genau bestimmten Song genauer.
    public private(set) var samples: [Double]
    private static let maxSamples = 25
    private static let tolerance = 2.0

    public init(samples: [Double] = []) { self.samples = samples.suffix(Self.maxSamples) }

    public mutating func add(_ delay: Double) {
        samples.append((delay * 10).rounded() / 10)
        if samples.count > Self.maxSamples { samples.removeFirst() }
    }

    /// Median, sofern mindestens drei Messungen und davon zwei Drittel eng beieinander liegen.
    /// Sind sich die letzten fünf einig, zählen sie allein: Der Sender kann seine Technik umstellen.
    public var estimate: Double? {
        let recent = samples.suffix(5)
        if recent.count == 5, let median = Self.median(recent), recent.allSatisfy({ abs($0 - median) <= Self.tolerance }) {
            let close = samples.filter { abs($0 - median) <= Self.tolerance }
            return max(0, Self.median(close[...]) ?? median)
        }
        guard samples.count >= 3, let median = Self.median(samples[...]) else { return nil }
        let close = samples.filter { abs($0 - median) <= Self.tolerance }.count
        return close * 3 >= samples.count * 2 ? max(0, median) : nil
    }

    private static func median(_ values: ArraySlice<Double>) -> Double? {
        values.isEmpty ? nil : values.sorted()[values.count / 2]
    }
}

public struct LocatedTrack: Sendable {
    public let track: RecognizedTrack
    public let match: ShazamMatch
    /// Streamzeit des Songanfangs; `nil`, wenn er sich nicht sicher bestimmen ließ.
    public let start: Double?
    /// An zwei Stellen mit gleichem Songanfang gehört, also kein Zufallstreffer.
    public let confirmed: Bool
    public let isExact: Bool
}

extension ShazamRecognizer {
    /// Erkennt den Song zwischen `from` und `to` und bestimmt, wo er begonnen hat: Shazam sagt, an welcher Stelle
    /// der Originalfassung der Ausschnitt liegt. Spielt der Sender eine kürzere Fassung, stimmt die Rechnung nicht –
    /// deshalb muss derselbe Song am errechneten Anfang auch zu hören sein.
    /// `clamp`: Läge der Anfang vor `earliest`, dort prüfen, statt ihn zu verwerfen (Einstieg mitten im Song).
    public func locate(in engine: TimeShiftEngine, from: Double, to: Double,
                       earliest: Double, clamp: Bool) async throws -> LocatedTrack? {
        guard let match = try await match(frames: engine.audio(from: from, to: to)) else { return nil }
        let computed = from - match.offset
        guard computed >= earliest || clamp else { return LocatedTrack(track: match.track, match: match, start: nil, confirmed: false, isExact: match.isExact) }
        let start = min(max(computed, earliest), to)
        if start >= from - 1 { return LocatedTrack(track: match.track, match: match, start: start, confirmed: false, isExact: match.isExact) }
        let check = try? await self.match(frames: engine.audio(from: start, to: start + Self.pieceLength))
        let same = check.map { $0.track.isSameSong(as: match.track) && abs(start - $0.offset - computed) <= SongFollower.tolerance } ?? false
        return LocatedTrack(track: match.track, match: match, start: same ? start : nil, confirmed: same, isExact: match.isExact)
    }
}

/// Sucht, ab wo ein Song zu hören ist, wenn ihn der Sender nicht von vorn spielt oder in den vorigen blendet.
public enum SongOnset {
    /// So genau wird gesucht.
    static let step = 3.0
    /// Ein Treffer braucht rund 6 s des Songs: So weit hinter dem ersten Ausschnitt mit Treffer beginnt er etwa
    /// (gemessen: 4,8–5,8 s gehörter Song reichten). Lieber etwas zu früh als mitten im Song.
    public static let lead = 5.0

    /// `from`: frühestens dort, `heard`: dort lief er sicher. `songStart`: errechneter Anfang der Originalfassung.
    /// `isHeard` prüft einen Ausschnitt ab der genannten Stelle.
    public static func find(from: Double, heard: Double, songStart: Double,
                            isHeard: (Double) async throws -> Bool) async rethrows -> Double {
        let earliest = max(from, songStart)
        guard heard > earliest else { return max(songStart, heard) }
        if try await isHeard(earliest) { return earliest }
        var (low, high) = (earliest, heard)
        while high - low > step {
            let middle = (low + high) / 2
            if try await isHeard(middle) { high = middle } else { low = middle }
        }
        return high + lead
    }

    /// Die letzte Stelle, an der der Song noch läuft: bei `low` sicher, bei `high` nicht mehr.
    public static func lastHeard(from low: Double, to high: Double, isHeard: (Double) async throws -> Bool) async rethrows -> Double {
        var (low, high) = (low, high)
        while high - low > SongFollower.shortInterval {
            let middle = (low + high) / 2
            if try await isHeard(middle) { low = middle } else { high = middle }
        }
        return low
    }

    /// Ein gesuchter Anfang ist nur auf einige Sekunden genau und liegt eher zu früh, dann ist davor noch ein Jingle
    /// zu hören. Meldet der Sender seine Titel verlässlich gleich spät, ist dessen Anfang genauer – sofern beide zusammenpassen.
    public static func refined(_ start: Double, announced: Double, delay: Double?) -> Double {
        guard let delay, case let usual = announced - delay, usual > start, usual - start <= lead else { return start }
        return usual
    }
}

extension RecognizedTrack {
    public func isSameSong(as other: RecognizedTrack) -> Bool {
        (shazamID != nil && shazamID == other.shazamID) || (title == other.title && artist == other.artist)
    }

    /// Passt der Shazam-Titel grob zum Titel des Senders?
    public func matches(_ streamTitle: String) -> Bool {
        let core = title.components(separatedBy: " (").first?.lowercased() ?? ""
        let key = String(core.prefix(12)).trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return true }
        // Nur ganze Wörter: „One“ steckt sonst auch in „Rolling Stones“. Ein gekürzter Titel darf mitten im Wort enden.
        let stream = streamTitle.lowercased(), isWhole = core.count <= 12
        func isWordPart(_ c: Character?) -> Bool { c.map { $0.isLetter || $0.isNumber } ?? false }
        var from = stream.startIndex
        while let found = stream.range(of: key, range: from..<stream.endIndex) {
            let before = found.lowerBound > stream.startIndex ? stream[stream.index(before: found.lowerBound)] : nil
            let after = found.upperBound < stream.endIndex ? stream[found.upperBound] : nil
            if !(isWordPart(before) && isWordPart(key.first)), !(isWhole && isWordPart(after) && isWordPart(key.last)) { return true }
            from = stream.index(after: found.lowerBound)
        }
        return false
    }
}
