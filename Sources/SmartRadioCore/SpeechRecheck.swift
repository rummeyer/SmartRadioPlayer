import Foundation

/// Was nur das eigene Netz geprüft hat (iPhone gesperrt oder App im Hintergrund), wird noch einmal mit Apples Erkennung
/// geprüft, sobald sie wieder geht: ab der Wiedergabe, denn davor ist alles schon gehört. Gehört zu einem Puffer.
public struct SpeechRecheck: Sendable {
    public struct Piece: Equatable, Sendable {
        /// Ab hier wird der Ton gebraucht: Die versetzten Raster beginnen möglichst ein Fenster früher.
        public let audioStart: Double
        public let start: Double
        public let end: Double
        /// Danach kommt nichts mehr, das nur das eigene Netz kennt.
        let isLast: Bool
    }

    public struct Result: Equatable, Sendable {
        /// Sprache, die Apples Erkennung findet.
        public var talk: [SpeechTimeline.Section] = []
        /// Was das eigene Netz für Sprache hielt und was davon nach Apple übrig bleibt (`nil`: nichts).
        public var corrections: [Correction] = []
    }

    public struct Correction: Equatable, Sendable {
        public let own: ClosedRange<Double>
        public let talk: ClosedRange<Double>?
    }

    /// Noch nicht nachgeprüft, aufsteigend.
    private(set) var ranges: [ClosedRange<Double>] = []
    /// Vom eigenen Netz gemeldete Sprache.
    private var own: [ClosedRange<Double>] = []

    /// Stücke, die aneinander anschließen: seit wann, was darin gefunden wurde und ihre Fenster.
    private var run = (start: -1.0, talk: [ClosedRange<Double>](), timeline: SpeechTimeline(reportsOngoing: false))

    /// So viel daneben wird mitgeprüft: Sprache kann laufen, während die Erkennung wechselt.
    static let margin = 9.0
    static let pieceLength = 60.0

    public init() {}

    /// `range` hat gerade nur das eigene Netz geprüft.
    public mutating func add(_ range: ClosedRange<Double>) {
        let start = max(0, range.lowerBound - Self.margin)
        if let last = ranges.last, start <= last.upperBound {
            ranges[ranges.count - 1] = min(start, last.lowerBound)...max(range.upperBound, last.upperBound)
        } else {
            ranges.append(start...range.upperBound)
        }
    }

    /// Eine abgeschlossene Meldung des eigenen Netzes: Ihre Grenzen werden nachgeprüft.
    public mutating func add(_ section: SpeechTimeline.Section) {
        if section.isFromOwnNet, !section.isOngoing { own.append(section.range) }
    }

    /// Das nächste Stück, das zu hören sein wird. `playTime`: `nil`, solange nichts läuft.
    public mutating func next(playTime: Double?, oldestTime: Double, liveTime: Double) -> Piece? {
        ranges.removeAll { $0.upperBound <= oldestTime }
        own.removeAll { $0.upperBound <= oldestTime }
        let window = SpeechDetector.windowDuration
        let from = max(playTime ?? oldestTime, oldestTime)
        // Ein Rest kürzer als ein Fenster lohnt nicht.
        guard let range = ranges.first(where: { $0.upperBound >= from + window }) else { return nil }
        let start = max(range.lowerBound, from), limit = min(range.upperBound + Self.margin, liveTime)
        guard limit - start >= window else { return nil }
        // Das letzte Stück ist etwas länger, damit der Rand daneben immer dabei ist.
        let isLast = limit - start <= Self.pieceLength + Self.margin
        return Piece(audioStart: start - window >= oldestTime ? start - window : start,
                     start: start, end: isLast ? limit : start + Self.pieceLength, isLast: isLast)
    }

    /// `grids`: Apples Ergebnis für `piece`, siehe `SpeechDetector.appleGrids`.
    public mutating func add(_ grids: [[SpeechDetector.Window]], for piece: Piece) -> Result {
        if run.timeline.analyzedUntil != piece.start || run.start < 0 {
            run = (piece.start, [], SpeechTimeline(reportsOngoing: false))
        }
        run.timeline.reportsOngoing = piece.isLast
        let windows = grids.first?.filter { $0.start >= piece.start - 0.1 } ?? []
        var result = Result(talk: run.timeline.add(windows, shifted: Array(grids.dropFirst()), until: piece.end))
        run.talk += result.talk.map(\.range)
        let done = piece.isLast ? piece.end : run.timeline.analyzedUntil
        ranges = ranges.flatMap { range -> [ClosedRange<Double>] in
            guard range.lowerBound < done, range.upperBound > piece.start else { return [range] }
            return [(range.lowerBound, piece.start), (done, range.upperBound)].filter { $0.0 < $0.1 }.map { $0.0...$0.1 }
        }
        // Wo Sprache noch läuft, steht ihr Ende erst nach dem nächsten Stück fest.
        let settled = own.filter { $0.lowerBound >= run.start && $0.upperBound <= run.timeline.openSince ?? done }
        own.removeAll(where: settled.contains)
        result.corrections = settled.map { own in
            let talk = run.talk.filter { $0.overlaps(own) }.map { $0.clamped(to: own) }
            guard let start = talk.map(\.lowerBound).min(), let end = talk.map(\.upperBound).max() else { return Correction(own: own, talk: nil) }
            return Correction(own: own, talk: start...end)
        }
        return result
    }
}
