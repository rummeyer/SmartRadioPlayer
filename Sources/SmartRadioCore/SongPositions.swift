import Foundation

/// Merkt sich aus Shazam-Treffern, wo in der Originalfassung der Strom gerade ist: für Länge und Position
/// in der Systemanzeige. Nach einem Sprung im Song (Sender kürzt ihn) zählt der Treffer, der der Stelle am nächsten liegt.
public struct SongPositions: Sendable {
    private struct Point: Sendable {
        let track: RecognizedTrack
        /// Streamzeit, zu der die Originalfassung bei 0 stünde.
        let start: Double
        let heard: Double
    }

    private static let limit = 200
    private var points: [Point] = []

    public init() {}

    /// `window`: Streamzeit, ab der der erkannte Ausschnitt beginnt.
    public mutating func add(_ match: ShazamMatch, window: Double) {
        guard match.isExact, match.track.duration != nil else { return }
        points.append(Point(track: match.track, start: window - match.offset, heard: window))
        if points.count > Self.limit { points.removeFirst() }
    }

    /// Position und Länge des Songs an einer Stelle im Strom; `nil`, wenn sie nicht sicher sind.
    public func progress(of track: RecognizedTrack, at time: Double) -> (position: Double, duration: Double)? {
        guard let point = points.filter({ $0.track.isSameSong(as: track) }).min(by: { abs($0.heard - time) < abs($1.heard - time) }),
              let duration = point.track.duration else { return nil }
        let position = time - point.start
        // Der Titel wechselt schon, während die letzten Sekunden davor noch zu hören sind.
        return position >= -5 && position <= duration ? (max(0, position), duration) : nil
    }
}
