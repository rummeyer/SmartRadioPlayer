import Foundation

/// Verfolgt am Live-Ende, welchen Song Shazam gerade hört. Einzelne Treffer können falsch sein
/// und sich sogar wiederholen, nennen dann aber jedes Mal einen anderen Songanfang. Ein neuer Song gilt
/// deshalb erst, wenn ihn zwei Prüfungen mit demselben Anfang melden.
public struct SongFollower: Sendable {
    public struct Song: Sendable {
        public let track: RecognizedTrack
        /// Errechneter Songanfang (Streamzeit); kann vor dem liegen, was der Sender davon gespielt hat.
        public fileprivate(set) var start: Double
        /// Erster Ausschnitt, in dem er zu hören war.
        public let firstHeard: Double
        /// Beginn des letzten Ausschnitts, in dem er zu hören war.
        public fileprivate(set) var lastHeard: Double
        public fileprivate(set) var hits: Int
        /// Treffer in Folge mit demselben errechneten Anfang; nach einer Lücke im Strom beginnt die Zählung neu.
        fileprivate(set) var steadyHits = 1
        /// Ab wo er gespielt wurde, siehe `begins(at:)`.
        fileprivate(set) var begin: Double?
        /// Derselbe Song lief schon vor dem vorigen, und zwar an passender Stelle: Er war nie unterbrochen,
        /// Shazam hat dazwischen nur eine Kopie unter fremdem Namen genannt.
        public fileprivate(set) var resumes = false

        /// Ab hier lief seit dem letzten Treffer sicher Musik. Ein Ausschnitt kann schon vor dem Song beginnen:
        /// Was davor lag (Moderation), bleibt draußen, sonst wäre der Sicherheitsabstand aufgebraucht.
        public var musicSince: Double { max(lastHeard, start, begin ?? start) }

        /// Songende aus Anfang und Länge der Originalfassung. Sender blenden meist etwas früher über (gemessen: um 3 s).
        /// `nil`, wenn es nicht dazu passt, wie lange der Song zu hören war (gekürzt oder andere Fassung).
        func computedEnd(windowLength: Double) -> Double? {
            guard let duration = track.duration else { return nil }
            let end = start + duration - 2
            return end >= lastHeard + 2 && end <= lastHeard + windowLength + 20 ? end : nil
        }
    }

    /// So weit dürfen zwei Treffer auseinanderliegen, um sich zu bestätigen.
    static let confirmation = 35.0
    /// So weit müssen sie mindestens auseinanderliegen: Derselbe Ton bestätigt sich sonst selbst.
    static let independence = 10.0
    /// So genau müssen die errechneten Songanfänge übereinstimmen (echte Treffer: auf 0,1 s).
    public static let tolerance = 2.0

    public private(set) var current: Song?
    /// Beginn des jüngsten geprüften Ausschnitts.
    public private(set) var lastProbe: Double?
    private var pending: Song?
    /// Prüfungen in Folge ohne Treffer, seit dem letzten Titelwechsel des Senders.
    private var misses = 0
    /// Der Song vor `current`.
    private var previous: Song?
    /// Der Song vor der jüngsten Unterbrechung, nur für `gap(before:)`.
    private var interruptedSong: Song?

    public init() {}

    /// Der Sender meldet etwas anderes als einen Song: Danach zählt auch derselbe Song neu. Wo der letzte endete,
    /// bleibt bekannt, sonst fiele die Lücke bis zum nächsten nicht auf.
    public mutating func interrupted() {
        let song = current ?? interruptedSong
        self = SongFollower()
        interruptedSong = song
    }

    /// Ergebnis der Prüfung ab `window` (`nil`: nichts erkannt). Liefert den Song, wenn damit ein neuer feststeht.
    /// `trusted`: Der Treffer passt zum Sendertitel und braucht keine zweite Prüfung.
    public mutating func add(_ match: ShazamMatch?, window: Double, trusted: Bool = false) -> Song? {
        lastProbe = window
        guard let match else {
            misses += 1
            return nil
        }
        misses = 0
        let track = match.track, start = window - match.offset
        if current?.track.isSameSong(as: track) == true {
            let steady = abs((current?.start ?? start) - start) <= Self.tolerance
            let steadyHits = current?.steadyHits ?? 0
            current?.steadyHits = steady ? steadyHits + 1 : 1
            current?.start = start
            current?.lastHeard = window
            current?.hits += 1
            pending = nil
            return nil
        }
        if var song = pending, song.track.isSameSong(as: track), abs(song.start - start) <= Self.tolerance,
           window - song.lastHeard <= Self.confirmation {
            song.lastHeard = window
            song.hits += 1
            song.steadyHits += 1
            guard trusted || window - song.firstHeard >= Self.independence else {
                pending = song
                return nil
            }
            replaceCurrent(with: song)
            pending = nil
            return current
        }
        let song = Song(track: track, start: start, firstHeard: window, lastHeard: window, hits: 1)
        if trusted {
            replaceCurrent(with: song)
            pending = nil
            return current
        }
        pending = song
        return nil
    }

    private mutating func replaceCurrent(with song: Song) {
        var song = song
        song.resumes = previous.map { $0.track.isSameSong(as: song.track) && abs($0.start - song.start) <= Self.tolerance } ?? false
        previous = current
        current = song
    }

    public static let shortInterval = 5.0
    static let knownInterval = 30.0
    static let unknownInterval = 15.0

    /// Der Sender hat einen neuen Titel gemeldet: wieder oft prüfen.
    public mutating func titleChanged() { misses = 0 }

    /// Sekunden bis zur nächsten Prüfung. Läuft ein sicher erkannter Song, steht sein Ende fest: Bis kurz davor
    /// reicht eine Kontrolle alle 30 s (der Sender kann ihn kürzen). Kennt Shazam den Song nicht, alle 15 s.
    /// `settled`: Der jüngste Titel gehört zu diesem Song, es ist also kein Wechsel angekündigt.
    public func interval(settled: Bool, windowLength: Double) -> Double {
        if pending != nil { return Self.shortInterval }
        if settled, let current, current.lastHeard == lastProbe, current.steadyHits >= 2 {
            guard let duration = current.track.duration else { return Self.shortInterval * 2 }
            let remaining = current.start + duration - 2 - (current.lastHeard + windowLength)
            return min(Self.knownInterval, max(Self.shortInterval, remaining - 10))
        }
        return misses >= 12 ? Self.unknownInterval : Self.shortInterval
    }

    /// Nach einer langen Pause zwischen zwei Prüfungen war der Song nicht mehr zu hören: In diesem Bereich liegt
    /// sein Ende. `nil`, wenn es schon genau genug bekannt ist.
    public func unknownEnd(window: Double) -> ClosedRange<Double>? {
        guard let current, current.lastHeard == lastProbe, window - current.lastHeard > Self.shortInterval * 2 else { return nil }
        return current.lastHeard...window
    }

    /// Nachträglich geprüft: `current` war auch ab `window` noch zu hören.
    public mutating func stillHeard(_ track: RecognizedTrack, window: Double) {
        guard let current, current.track.isSameSong(as: track), window > current.lastHeard else { return }
        self.current?.lastHeard = window
    }

    /// `current` wurde ab hier gespielt; beim gekürzten Intro liegt das hinter `Song.start`.
    public mutating func begins(at time: Double) { current?.begin = time }

    /// Beginn von `current`, wenn er sich nicht selbst bestimmen ließ (der Sender hat das Intro übersprungen):
    /// das Ende des vorigen Songs.
    public func startAfterPrevious(windowLength: Double) -> Double? {
        guard let current, let previous else { return nil }
        let end = previous.computedEnd(windowLength: windowLength) ?? previous.lastHeard + windowLength
        guard end <= current.firstHeard + windowLength, end >= current.firstHeard - 20 else { return nil }
        return end
    }

    /// Was zwischen dem errechneten Ende eines Songs und dem Anfang des nächsten als Lücke gilt. Kürzer ist es
    /// Ungenauigkeit oder eine Blende, länger könnte ein Song dazwischen liegen, den niemand gemeldet hat.
    static let gapLength = 6.0...90.0

    /// Der nächste Song beginnt nachweislich erst bei `start`, der vorige war aber schon vorher zu Ende:
    /// der Bereich dazwischen (Moderation, Werbung, Jingles). `nil`, wenn sie aneinander anschließen.
    public func gap(before start: Double, windowLength: Double) -> ClosedRange<Double>? {
        guard let song = [current, previous, interruptedSong].compactMap({ $0 }).first(where: { $0.start < start - 20 && $0.lastHeard < start }),
              song.hits >= 2, let end = song.computedEnd(windowLength: windowLength),
              Self.gapLength.contains(start - end) else { return nil }
        return end...start
    }

    /// Wie `gap(before:)`, wenn sich der Anfang von `current` nicht bestimmen ließ (Suite, andere Fassung): Meldet der
    /// Sender verlässlich gleich spät, verrät die Meldung ihn. Spätestens beginnt er, wo er zu hören war.
    public func gap(announced: Double, delay: Double, windowLength: Double) -> ClosedRange<Double>? {
        guard let current else { return nil }
        return gap(before: min(announced - delay, current.firstHeard), windowLength: windowLength)
    }

    /// Wo ein Song beginnt, den Shazam nicht kennt: wo der vorige endet, sonst frühestens dort,
    /// wo der vorige zuletzt zu hören war.
    /// `delay`: übliche Verspätung des Senders. `nil`, solange sich nichts Besseres als die Meldung sagen lässt.
    public func startOfUnknownSong(announced: Double, after known: RecognizedTrack?, delay: Double?,
                                   windowLength: Double) -> Double? {
        var heardUntil: Double?
        if let known, let current, current.track.isSameSong(as: known) {
            // Erst nach einer Prüfung hinter der Meldung steht fest, dass der vorige Song vorbei ist.
            guard let lastProbe, lastProbe >= announced else { return nil }
            // Am genauesten: Anfang und Länge des vorigen Songs sind bekannt.
            if let end = current.computedEnd(windowLength: windowLength) {
                // Meldet der Sender verlässlich gleich spät, beginnt der neue Song erst dort: Dazwischen lief keine Musik.
                if let delay, Self.gapLength.contains(announced - delay - end) { return announced - delay }
                return end < announced - 1 && announced - end <= TitleDelay.maximum ? end : nil
            }
            heardUntil = current.lastHeard + windowLength
            // Einzelne Lücken kommen vor: Nur ein zuvor zuverlässig erkannter Song verrät sein Ende.
            if delay == nil, current.hits < 3 { return nil }
        }
        guard let start = [delay.map { announced - $0 }, heardUntil].compactMap({ $0 }).max(),
              start < announced - 1, announced - start <= TitleDelay.maximum else { return nil }
        return start
    }
}
