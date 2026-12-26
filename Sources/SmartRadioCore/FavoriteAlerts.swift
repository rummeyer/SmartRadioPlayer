import Foundation

/// Findet Lieblingssongs, die im Vorlauf neu dazugekommen sind oder, nahe an Live, schon laufen. Jeder wird nur einmal gemeldet, auch nach Sprüngen,
/// einem Senderwechsel und zurück oder wenn sein Anfang nachträglich genauer bestimmt wird.
public struct FavoriteAlerts: Sendable {
    public struct Song: Equatable, Sendable {
        public let name: SongName
        /// Anfang (Streamzeit).
        public let time: Double
        /// Ende (Streamzeit); `nil`: Es ist noch nicht im Puffer.
        public let end: Double?

        public init(name: SongName, time: Double, end: Double? = nil) {
            self.name = name
            self.time = time
            self.end = end
        }

        public func isPlaying(at now: Double) -> Bool { time <= now && end.map { $0 > now } ?? true }

        /// Braucht es die Mitteilung noch? Bis der Song läuft; kam sie erst, als er schon lief, bis er vorbei ist.
        /// Ein ausgelassener Song behält sie.
        public func needsNotice(at now: Double, shownWhilePlaying: Bool) -> Bool { isPlaying(at: now) == shownWhilePlaying }
    }

    private struct Known { let session: UUID; let song: Song }

    /// So weit liegen zwei Anfänge höchstens auseinander, wenn derselbe Song nicht zweimal läuft.
    private static let sameAiring = 600.0
    private static let limit = 100

    private var known: [Known] = []

    public init() {}

    /// - Parameters:
    ///   - favorites: alle Lieblingssongs im Puffer, auch schon gehörte.
    ///   - now: hörbare Stelle (Streamzeit).
    /// - Returns: die neuen, die noch kommen oder gerade laufen.
    public mutating func update(favorites: [Song], now: Double, session: UUID) -> [Song] {
        favorites.filter { song in
            guard isNew(song, session: session) else { return false }
            // Schon vorbei gilt auch als bekannt, sonst meldete ihn ein Sprung zurück.
            remember(song, session: session)
            return song.end.map { $0 > now } ?? true
        }
    }

    /// Ein Song, den man gerade selbst in der Liste gewählt hat, braucht keine Mitteilung; die übrigen Lieblingssongs schon.
    public mutating func ignore(_ name: SongName, in favorites: [Song], session: UUID) {
        for song in favorites where song.name.isSameSong(as: name) && isNew(song, session: session) { remember(song, session: session) }
    }

    private func isNew(_ song: Song, session: UUID) -> Bool {
        !known.contains { $0.session == session && abs($0.song.time - song.time) < Self.sameAiring && $0.song.name.isSameSong(as: song.name) }
    }

    private mutating func remember(_ song: Song, session: UUID) {
        known.append(Known(session: session, song: song))
        if known.count > Self.limit { known.removeFirst(known.count - Self.limit) }
    }
}
