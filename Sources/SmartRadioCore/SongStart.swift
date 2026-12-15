import Foundation

/// Wie lange nach dem Songanfang ein Sender seine Titel meldet. Viele Sender liegen fast konstant daneben
/// (gemessen: Klassik Radio 30–31 s, Beats Radio um 40 s). Ist der Wert stabil, hilft er auch bei Songs,
/// die Shazam nicht kennt.
public struct TitleDelay: Sendable {
    /// Größerer Abstand zwischen Songanfang und Meldung gilt als Fehlmessung.
    public static let maximum = 75.0
    private var samples: [Double] = []

    public init() {}

    public mutating func add(_ delay: Double) {
        samples.append(delay)
        if samples.count > 9 { samples.removeFirst() }
    }

    /// Median, sofern mindestens drei Messungen und davon zwei Drittel eng beieinander liegen.
    public var estimate: Double? {
        guard samples.count >= 3 else { return nil }
        let median = samples.sorted()[samples.count / 2]
        let close = samples.filter { abs($0 - median) <= 2 }.count
        return close * 3 >= samples.count * 2 ? max(0, median) : nil
    }
}

public struct LocatedTrack: Sendable {
    public let track: RecognizedTrack
    /// Streamzeit des Songanfangs; `nil`, wenn er sich nicht sicher bestimmen ließ.
    public let start: Double?
}

extension ShazamRecognizer {
    /// Erkennt den Song zwischen `from` und `to` und bestimmt, wo er begonnen hat: Shazam sagt, an welcher Stelle
    /// der Aufnahme der Ausschnitt liegt. Spielt der Sender eine kürzere Fassung, stimmt die Rechnung nicht –
    /// deshalb muss derselbe Song am errechneten Anfang auch zu hören sein.
    /// `clamp`: Läge der Anfang vor `earliest`, dort prüfen, statt ihn zu verwerfen (Einstieg mitten im Song).
    public func locate(in engine: TimeShiftEngine, from: Double, to: Double,
                       earliest: Double, clamp: Bool) async throws -> LocatedTrack? {
        guard let match = try await match(frames: engine.audio(from: from, to: to)) else { return nil }
        let computed = from - match.offset
        guard computed >= earliest || clamp else { return LocatedTrack(track: match.track, start: nil) }
        let start = min(max(computed, earliest), to)
        if start >= from - 1 { return LocatedTrack(track: match.track, start: start) }
        let check = try? await self.match(frames: engine.audio(from: start, to: start + 10))
        return LocatedTrack(track: match.track, start: check?.track.isSameSong(as: match.track) == true ? start : nil)
    }
}

extension RecognizedTrack {
    public func isSameSong(as other: RecognizedTrack) -> Bool {
        (shazamID != nil && shazamID == other.shazamID) || (title == other.title && artist == other.artist)
    }
}
