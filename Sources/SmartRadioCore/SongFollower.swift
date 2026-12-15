import Foundation

/// Verfolgt am Live-Ende, welchen Song Shazam gerade hört. Einzelne Treffer können falsch sein
/// und sich sogar wiederholen, nennen dann aber jedes Mal einen anderen Songanfang. Ein neuer Song gilt
/// deshalb erst, wenn ihn zwei Prüfungen mit demselben Anfang melden.
public struct SongFollower: Sendable {
    public struct Song: Sendable {
        public let track: RecognizedTrack
        /// Errechneter Songanfang (Streamzeit); kann vor dem liegen, was der Sender davon gespielt hat.
        public let start: Double
        /// Erster Ausschnitt, in dem er zu hören war.
        public let firstHeard: Double
        /// Beginn des letzten Ausschnitts, in dem er zu hören war.
        public fileprivate(set) var lastHeard: Double
        public fileprivate(set) var hits: Int

        /// Songende aus Anfang und Länge der Aufnahme. Sender blenden meist etwas früher über (gemessen: um 3 s).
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
    static let independence = 8.0
    /// So genau müssen die errechneten Songanfänge übereinstimmen (echte Treffer: auf 0,1 s).
    static let tolerance = 2.0

    public private(set) var current: Song?
    /// Beginn des jüngsten geprüften Ausschnitts.
    public private(set) var lastProbe: Double?
    private var pending: Song?
    /// Der Song vor `current`.
    private var previous: Song?

    public init() {}

    /// Ergebnis der Prüfung ab `window` (`nil`: nichts erkannt). Liefert den Song, wenn damit ein neuer feststeht.
    /// `trusted`: Der Treffer passt zum Sendertitel und braucht keine zweite Prüfung.
    public mutating func add(_ match: ShazamMatch?, window: Double, trusted: Bool = false) -> Song? {
        lastProbe = window
        guard let match else { return nil }
        let track = match.track, start = window - match.offset
        if current?.track.isSameSong(as: track) == true {
            current?.lastHeard = window
            current?.hits += 1
            pending = nil
            return nil
        }
        if var song = pending, song.track.isSameSong(as: track), abs(song.start - start) <= Self.tolerance,
           window - song.lastHeard <= Self.confirmation {
            song.lastHeard = window
            song.hits += 1
            guard trusted || window - song.firstHeard >= Self.independence else {
                pending = song
                return nil
            }
            previous = current
            current = song
            pending = nil
            return song
        }
        let song = Song(track: track, start: start, firstHeard: window, lastHeard: window, hits: 1)
        if trusted {
            previous = current
            current = song
            pending = nil
            return song
        }
        pending = song
        return nil
    }

    /// Beginn von `current`, wenn er sich nicht selbst bestimmen ließ (der Sender hat das Intro übersprungen):
    /// das Ende des vorigen Songs.
    public func startAfterPrevious(windowLength: Double) -> Double? {
        guard let current, let end = previous?.computedEnd(windowLength: windowLength),
              end <= current.firstHeard + windowLength, end >= current.firstHeard - 20 else { return nil }
        return end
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
