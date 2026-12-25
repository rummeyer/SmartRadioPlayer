import Foundation

/// Findet Lieblingssongs, die im Vorlauf neu dazugekommen sind. Jeder wird nur einmal gemeldet, auch nach Sprüngen,
/// einem Senderwechsel und zurück oder wenn sein Anfang nachträglich genauer bestimmt wird.
public struct FavoriteAlerts: Sendable {
    public struct Song: Equatable, Sendable {
        public let name: SongName
        /// Anfang (Streamzeit).
        public let time: Double

        public init(name: SongName, time: Double) {
            self.name = name
            self.time = time
        }
    }

    private struct Known { let session: UUID; let song: Song }

    /// So weit liegen zwei Anfänge höchstens auseinander, wenn derselbe Song nicht zweimal läuft.
    private static let sameAiring = 600.0
    /// Kommt der Song früher, lohnt keine Mitteilung mehr.
    public static let minimumLead = 5.0
    private static let limit = 100

    private var known: [Known] = []

    public init() {}

    /// - Parameters:
    ///   - favorites: alle Lieblingssongs im Puffer, auch schon gehörte.
    ///   - now: hörbare Stelle (Streamzeit).
    /// - Returns: die neuen, die noch kommen.
    public mutating func update(favorites: [Song], now: Double, session: UUID) -> [Song] {
        favorites.filter { song in
            guard isNew(song, session: session) else { return false }
            // Fast da, aber noch nicht vorbei: Auch das gilt als bekannt, sonst meldete ihn ein Sprung zurück.
            remember(song, session: session)
            return song.time - now >= Self.minimumLead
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
