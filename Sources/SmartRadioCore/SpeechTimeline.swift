import Foundation

/// Macht aus den nach und nach analysierten Fenstern die Abschnitte ohne Musik. Gehört zu einem Puffer.
public struct SpeechTimeline: Sendable {
    /// Was der Engine zu melden ist, siehe `AdSegmentTracker.addDetected`.
    public struct Section: Equatable, Sendable {
        public let range: ClosedRange<Double>
        public var isOngoing = false
        public var isCertain = false
        /// Nur vom eigenen Netz erkannt, nicht von Apples Erkennung und nicht an einem Signal.
        public var isFromOwnNet = false
    }

    /// Bis hierhin ist der Puffer analysiert.
    public private(set) var analyzedUntil = 0.0
    public private(set) var windows: [SpeechDetector.Window] = []
    /// Die Fenster der versetzten Raster, siehe `SpeechDetector.shifted`.
    private var shifted: [[SpeechDetector.Window]] = [[], [], []]
    /// Kurze Ansagen, die nur dort auffielen und schon gemeldet sind.
    private var extras: [ClosedRange<Double>] = []
    private var signals: [TrafficSignal] = []
    private var committedUntil = 0.0
    /// Ab hier läuft noch Sprache, siehe `SpeechDetector.speechRuns`.
    private(set) var openSince: Double?
    /// Als noch laufend gemeldete Sprache.
    private var ongoing: ClosedRange<Double>?

    /// So lange bleiben Fenster erhalten: für Übergänge, die erst später auffallen, und für das Ende einer Durchsage.
    static let memory = 180.0

    /// Ob laufende Sprache schon gemeldet wird. Beim Nachprüfen steht die Fortsetzung schon im Puffer.
    var reportsOngoing: Bool

    public init() { reportsOngoing = true }

    init(reportsOngoing: Bool) { self.reportsOngoing = reportsOngoing }

    /// Nimmt die Fenster und Signale eines neuen Stücks auf, das bis `end` reicht.
    public mutating func add(_ new: [SpeechDetector.Window], shifted more: [[SpeechDetector.Window]] = [], signals found: [TrafficSignal] = [],
                             until end: Double) -> [Section] {
        // Der Rest hinter dem letzten ganzen Fenster kommt mit dem nächsten Stück noch einmal.
        let until = new.last.map { min($0.end, end) } ?? end
        analyzedUntil = until
        windows += new
        signals += found.filter { new in !signals.contains { $0.range.overlaps(new.range) } }
        let announcements = TrafficSignal.announcements(signals)
        let (runs, stillOpen, openSince) = SpeechDetector.speechRuns(windows, announcements: announcements)
        self.openSince = openSince

        func section(_ range: ClosedRange<Double>, isOngoing: Bool = false) -> Section {
            let isAnnounced = announcements.contains { $0.overlaps(range) }
            return Section(range: range, isOngoing: isOngoing, isCertain: isAnnounced || SpeechDetector.isCertain(windows, in: range),
                           isFromOwnNet: !isAnnounced && Self.isFromOwnNet(windows, in: range))
        }
        var sections: [Section] = []
        for run in runs.compactMap(unreported) {
            sections.append(section(run))
            committedUntil = run.upperBound
        }
        let pending = reportsOngoing ? stillOpen.flatMap(unreported) : nil
        // Als laufend gemeldet, zählt aber doch nicht (Rap): abschließen, sonst bliebe es stumm.
        if let ongoing, pending?.lowerBound != ongoing.lowerBound, !sections.contains(where: { $0.range.lowerBound == ongoing.lowerBound }) {
            sections.append(Section(range: ongoing, isFromOwnNet: Self.isFromOwnNet(windows, in: ongoing)))
        }
        // Lange Sprache schon melden, während sie noch läuft: Sonst wäre sie bei kurzem Puffer längst zu hören.
        if let pending { sections.append(section(pending, isOngoing: true)) }
        ongoing = pending

        for (i, track) in more.enumerated() {
            // Die Stücke überlappen sich.
            let last = shifted[i].last?.end ?? -.infinity
            shifted[i] += track.filter { $0.start >= last - 0.1 }
        }
        sections += additional(besides: runs, openSince: openSince)

        let keepFrom = min(openSince ?? until, until - Self.memory)
        let windowsFrom = SpeechDetector.passageStart(at: keepFrom, in: windows)
        windows.removeAll { $0.end < windowsFrom }
        for i in shifted.indices {
            let from = SpeechDetector.passageStart(at: keepFrom, in: shifted[i])
            shifted[i].removeAll { $0.end < from }
        }
        extras.removeAll { $0.upperBound < keepFrom }
        signals.removeAll { $0.range.upperBound < keepFrom }
        return sections
    }

    /// Sprache, die nur in einem versetzten Raster auffällt. Wo das normale schon welche hat, gilt dessen Grenze;
    /// wo sie dort noch läuft (`openSince`), entscheidet sich das erst später. Ältere Stellen bleiben außen vor: Von ihnen
    /// ist vielleicht nur noch das Ende da, und das Ende einer gerappten Stelle kann allein nach Sprache klingen.
    /// Das eigene Netz hält gerappte Stellen eher für Ansagen: Bei ihm müssen zwei Raster dasselbe finden (gemessen in 14 h
    /// Radio: so kein Song angeschnitten, sonst zwei).
    private mutating func additional(besides runs: [ClosedRange<Double>], openSince: Double?) -> [Section] {
        let found = shifted.map { SpeechDetector.speechRuns($0).runs }
        return zip(shifted, found).flatMap { track, own in
            own.compactMap { run -> Section? in
                let isFromOwnNet = Self.isFromOwnNet(track, in: run)
                guard !isFromOwnNet || found.count(where: { $0.contains { $0.overlaps(run) } }) >= 2,
                      run.upperBound > analyzedUntil - Self.memory * 2 / 3, run.upperBound <= openSince ?? .infinity,
                      !(runs + extras).contains(where: { $0.overlaps(run) }) else { return nil }
                extras.append(run)
                return Section(range: run, isCertain: SpeechDetector.isCertain(track, in: run), isFromOwnNet: isFromOwnNet)
            }
        }
    }

    private static func isFromOwnNet(_ windows: [SpeechDetector.Window], in range: ClosedRange<Double>) -> Bool {
        windows.contains { $0.isFromOwnNet && $0.start < range.upperBound && $0.end > range.lowerBound }
    }

    /// Was davon noch nicht gemeldet ist: Ein spät gefundenes Signal kann fertige Sprache mit neuer verbinden.
    private func unreported(_ run: ClosedRange<Double>) -> ClosedRange<Double>? {
        let start = max(run.lowerBound, committedUntil)
        return run.upperBound - start >= 1 ? start...run.upperBound : nil
    }
}
