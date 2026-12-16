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

extension RecognizedTrack {
    public func isSameSong(as other: RecognizedTrack) -> Bool {
        (shazamID != nil && shazamID == other.shazamID) || (title == other.title && artist == other.artist)
    }
}
