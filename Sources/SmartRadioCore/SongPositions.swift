import Foundation

/// Wo im Song die Wiedergabe gerade ist.
public struct SongProgress: Sendable {
    public let position: Double
    public let duration: Double
    /// Streamzeit, zu der die Originalfassung bei 0 steht.
    public let start: Double
    /// Stellen des Songs, die im Puffer liegen: Nur dorthin lässt sich springen.
    public private(set) var reachable: ClosedRange<Double>

    public init(position: Double, duration: Double, start: Double = 0) {
        self.position = position
        self.duration = duration
        self.start = start
        reachable = 0...max(0, duration)
    }

    /// `from`, `to`: verfügbarer Bereich in Streamzeit.
    public mutating func limit(to from: Double, _ to: Double) {
        let lower = min(max(0, from - start), duration)
        reachable = lower...max(lower, min(duration, to - start))
    }
}

/// Merkt sich aus Shazam-Treffern, wo in der Originalfassung der Strom gerade ist: für Länge und Position
/// in der Systemanzeige. Nach einem Sprung im Song (Sender kürzt ihn) zählt der Treffer, der der Stelle am nächsten liegt.
public struct SongPositions: Sendable {
    private struct Point: Sendable {
        let track: RecognizedTrack
        /// Streamzeit, zu der die Originalfassung bei 0 stünde.
        let start: Double
        let heard: Double
    }

    /// Reicht für den größten Puffer (2 h): etwa 15 Treffer pro Song.
    private static let limit = 600
    private var points: [Point] = []

    public init() {}

    /// `window`: Streamzeit, ab der der erkannte Ausschnitt beginnt.
    public mutating func add(_ match: ShazamMatch, window: Double) {
        guard match.isExact, match.track.duration != nil else { return }
        points.append(Point(track: match.track, start: window - match.offset, heard: window))
        if points.count > Self.limit { points.removeFirst() }
    }

    /// Position und Länge des Songs an einer Stelle im Strom; `nil`, wenn sie nicht sicher sind.
    public func progress(of track: RecognizedTrack, at time: Double) -> SongProgress? {
        guard let point = points.filter({ $0.track.isSameSong(as: track) }).min(by: { abs($0.heard - time) < abs($1.heard - time) }),
              let duration = point.track.duration else { return nil }
        let position = time - point.start
        // Der Titel wechselt schon, während die letzten Sekunden davor noch zu hören sind.
        return position >= -5 && position <= duration
            ? SongProgress(position: max(0, position), duration: duration, start: point.start) : nil
    }
}

/// Song erkannt, aber ohne Laufzeitleiste (Treffer nicht ganz genau, oder der Song geht nach einer Pause weiter):
/// Wann die App selbst noch einmal nachhört, wie mit dem Shazam-Knopf. 10 s nachdem die Leiste fehlt, höchstens zweimal pro Song.
public struct PositionRecheck: Sendable {
    public static let wait = 10.0
    public static let again = 20.0
    public static let tries = 2

    private var song: Double?
    private var done = 0
    private var due: Double?

    public init() {}

    /// `song`: Streamzeit des Titels; `heard`: was gerade zu hören ist; `missing`: die Leiste fehlt.
    /// `true`: jetzt nachhören.
    public mutating func isDue(song: Double, heard: Double, missing: Bool) -> Bool {
        if self.song != song { (self.song, done, due) = (song, 0, nil) }
        guard missing else { due = nil; return false }
        guard let at = due else { due = heard + Self.wait; return false }
        guard heard >= at, done < Self.tries else { return false }
        done += 1
        due = heard + Self.again
        return true
    }
}
