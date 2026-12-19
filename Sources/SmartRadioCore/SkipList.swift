import Foundation

/// Ein Song mit Titel und Interpret, wie ihn Shazam oder der Sender nennt.
public struct SongName: Codable, Hashable, Sendable {
    public var title: String
    public var artist: String?
    public var shazamID: String?

    public init(title: String, artist: String?, shazamID: String? = nil) {
        self.title = title
        self.artist = artist
        self.shazamID = shazamID
    }

    public init(_ track: RecognizedTrack) { self.init(title: track.title, artist: track.artist, shazamID: track.shazamID) }

    public init(streamTitle: String) {
        let parts = splitStreamTitle(streamTitle)
        self.init(title: parts.main, artist: parts.secondary)
    }

    /// Ohne Zusätze in Klammern, Groß-/Kleinschreibung, Akzente und Satzzeichen.
    static func key(_ text: String) -> String {
        func plain(_ s: String) -> String {
            String(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
                .unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(Character.init))
        }
        let core = plain(text.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression))
        return core.isEmpty ? plain(text) : core
    }

    /// Derselbe Song, auch wenn der Interpret einmal mit und einmal ohne Gäste genannt ist.
    public func isSameSong(as other: SongName) -> Bool {
        if let a = shazamID, let b = other.shazamID, a == b { return true }
        let title = Self.key(title)
        guard !title.isEmpty, title == Self.key(other.title) else { return false }
        let (a, b) = (Self.key(artist ?? ""), Self.key(other.artist ?? ""))
        if a.isEmpty || b.isEmpty { return a == b }
        return a.contains(b) || b.contains(a)
    }
}

/// Songs, die nie wieder laufen sollen: von Hand gewählt oder gelernt, weil sie immer wieder weggedrückt wurden.
public struct SkipList: Equatable, Sendable {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public var song: SongName
        /// Von Hand auf „Nie wieder spielen“ gesetzt.
        public var marked = false
        /// So oft weggedrückt.
        public var skips = 0
        public var id: SongName { song }
        public var isBlocked: Bool { marked || skips >= SkipList.limit }
    }

    /// So oft muss ein Song weggedrückt werden, bis er als unbeliebt gilt.
    public static let limit = 3
    private static let maximum = 1000

    /// Neueste zuerst.
    public private(set) var entries: [Entry]

    public init(entries: [Entry] = []) { self.entries = entries }

    public var blocked: [Entry] { entries.filter(\.isBlocked) }

    public func blocks(_ song: SongName) -> Bool { entries.contains { $0.isBlocked && $0.song.isSameSong(as: song) } }

    public mutating func mark(_ song: SongName) { change(song) { $0.marked = true } }

    public mutating func skipped(_ song: SongName) { change(song) { $0.skips += 1 } }

    public mutating func forget(_ song: SongName) { entries.removeAll { $0.song.isSameSong(as: song) } }

    private mutating func change(_ song: SongName, _ edit: (inout Entry) -> Void) {
        var entry = entries.firstIndex { $0.song.isSameSong(as: song) }.map { entries.remove(at: $0) } ?? Entry(song: song)
        edit(&entry)
        entries.insert(entry, at: 0)
        // Voll: zuerst das älteste nur gelegentlich Weggedrückte.
        if entries.count > Self.maximum { entries.remove(at: entries.lastIndex { !$0.isBlocked } ?? entries.count - 1) }
    }
}

/// Bereich eines Songs im Puffer, der übersprungen wird.
public struct BlockedSong: Equatable, Sendable {
    public let start: Double
    public let end: Double
    public let title: String

    public init(start: Double, end: Double, title: String) {
        self.start = start
        self.end = end
        self.title = title
    }

    /// Songs, deren Ende schon im Puffer liegt. `isBlocked` bekommt die Stelle des Titels.
    public static func find(in events: [TitleInfo], where isBlocked: (TitleInfo) -> Bool) -> [BlockedSong] {
        zip(events, events.dropFirst()).compactMap { event, next in
            !event.isAd && isBlocked(event) ? BlockedSong(start: event.time, end: next.time, title: event.title) : nil
        }
    }
}
