import Foundation
import MusicKit

/// Führt in der Apple-Music-Mediathek eine Playlist, die mit jedem Export wächst. Über die Web-Schnittstelle,
/// weil es `MusicLibrary.createPlaylist` auf dem Mac nicht gibt.
public enum AppleMusicPlaylist {
    public enum Failure: Error, Equatable {
        /// Zugriff auf Apple Music nicht erlaubt.
        case notAuthorized
        /// Kein Abo oder Mediatheksynchronisierung aus.
        case noLibrary
        /// Keiner der Songs ist im Apple Music des eigenen Landes zu haben.
        case noSongs
        /// Apple Music weist die Anfrage ab (401/403: meist ist MusicKit für die App-ID nicht eingeschaltet).
        case rejected(status: Int)
    }

    /// So viele Songs nimmt eine Anfrage auf.
    static let batch = 100

    /// Katalognummer aus einem Link wie `https://music.apple.com/de/album/name/123?i=456` oder `…/song/name/456`.
    public static func songID(_ url: URL) -> String? {
        guard url.host?.hasSuffix("music.apple.com") == true else { return nil }
        let item = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "i" }?.value
        let id = item ?? (url.pathComponents.contains("song") ? url.lastPathComponent : nil)
        guard let id, !id.isEmpty, id.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return id
    }

    /// Ein gehörter Song.
    public struct Heard: Equatable, Sendable {
        public let id: String
        public let date: Date
        public init(id: String, date: Date) {
            self.id = id
            self.date = date
        }
    }

    /// Was sich dieses Gerät merkt. Bewusst nicht über iCloud: Jedes Gerät hat seinen eigenen Verlauf.
    public struct Memory: Codable, Equatable, Sendable {
        public var id: String
        /// Wann zuletzt Songs hinzugefügt wurden: Nur danach gehörte kommen beim nächsten Mal dazu.
        public var lastUsed: Date?
        /// Seitdem einzeln hinzugefügt: Kommen beim nächsten Mal nicht noch einmal dazu.
        public var singles: [String]?
        /// Wann zuletzt einer einzeln dazukam.
        public var lastSingle: Date?

        /// „mark“ hieß das Datum in 1.2.28.
        enum CodingKeys: String, CodingKey { case id, lastUsed = "mark", singles, lastSingle }

        public init(id: String, lastUsed: Date?) {
            self.id = id
            self.lastUsed = lastUsed
        }

        /// `lastUsed` bleibt stehen, sonst fehlten beim nächsten Mal die übrigen Songs.
        mutating func addedSingle(_ song: String, now: Date) {
            singles = (singles ?? []).filter { $0 != song } + [song]
            lastSingle = now
        }
    }

    public struct Outcome: Sendable {
        /// `nil`: Es gibt noch keine Playlist und nichts, womit sie anfangen könnte.
        public var memory: Memory?
        public var added = 0
        public var unavailable = 0
        /// Falsch, wenn Apple Music unterwegs nicht mehr geantwortet hat.
        public var complete = true
    }

    /// Fügt der Playlist die Songs hinzu, die seit dem letzten Mal gehört wurden; gibt es sie nicht, wird sie angelegt.
    /// - Parameter songs: der Verlauf, ältester Song zuerst.
    /// - Parameter names: Der erste Name gilt beim Anlegen, gefunden wird sie unter jedem (z. B. vom iPhone in anderer Sprache).
    public static func add(songs: [Heard], names: [String], description: String, memory: Memory?) async throws -> Outcome {
        let now = Date()
        try await checkAccess()

        let new = heard(songs, after: memory?.lastUsed, except: memory?.singles ?? [])
        guard !new.isEmpty else {
            return Outcome(memory: memory.map { Memory(id: $0.id, lastUsed: now) })
        }

        // Eine einzige unbekannte Nummer ließe die ganze Anfrage scheitern: nur nehmen, was es im eigenen Land gibt.
        var known = Set<String>()
        for group in batches(new) { known.formUnion(try await available(group.map(\.id))) }
        var groups = batches(new.filter { known.contains($0.id) })
        guard !groups.isEmpty else { throw Failure.noSongs }

        var outcome = Outcome(unavailable: new.count - known.count)
        var id: String
        if let existing = try await playlist(names, memory: memory) {
            id = existing
        } else {
            let first = groups.removeFirst()
            id = try await create(names[0], description: description, songs: first.map(\.id))
            outcome.added = first.count
            outcome.memory = Memory(id: id, lastUsed: first.last?.date)
            outcome.memory?.singles = memory?.singles
        }
        for group in groups {
            do { try await send("me/library/playlists/\(id)/tracks", body: Tracks(group.map(\.id))) } catch {
                if outcome.added == 0 { throw error }
                // Die übrigen kommen beim nächsten Mal dazu.
                outcome.complete = false
                return outcome
            }
            outcome.added += group.count
            outcome.memory = Memory(id: id, lastUsed: group.last?.date)
            outcome.memory?.singles = memory?.singles
        }
        outcome.memory = Memory(id: id, lastUsed: now)
        return outcome
    }

    /// Fügt einen einzelnen Song hinzu, egal wann er lief.
    /// - Returns: was sich das Gerät merkt; `added` ist falsch, wenn der Song schon in der Playlist steht.
    public static func add(song: String, names: [String], description: String, memory: Memory?) async throws -> (memory: Memory, added: Bool) {
        try await checkAccess()
        guard try await !available([song]).isEmpty else { throw Failure.noSongs }
        let existing = try await playlist(names, memory: memory)
        var added = true
        var id = existing ?? ""
        if let existing {
            added = await !contains(song, playlist: existing)
            if added { try await send("me/library/playlists/\(existing)/tracks", body: Tracks([song])) }
        } else {
            id = try await create(names[0], description: description, songs: [song])
        }
        var updated = memory ?? Memory(id: id, lastUsed: nil)
        updated.id = id
        updated.addedSingle(song, now: Date())
        return (updated, added)
    }

    private static func checkAccess() async throws {
        guard await MusicAuthorization.request() == .authorized else { throw Failure.notAuthorized }
        guard try await MusicSubscription.current.hasCloudLibraryEnabled else { throw Failure.noLibrary }
    }

    /// Welche der Songs es im eigenen Land gibt.
    private static func available(_ ids: [String]) async throws -> [String] {
        let country = try await MusicDataRequest.currentCountryCode
        return try await items("catalog/\(country)/songs?ids=\(ids.joined(separator: ","))").map(\.id)
    }

    /// Ohne Antwort gilt er als nicht enthalten: lieber doppelt als gar nicht. Eine leere Playlist meldet Apple als Fehler.
    private static func contains(_ song: String, playlist id: String) async -> Bool {
        let tracks = try? await items("me/library/playlists/\(id)/tracks?limit=100")
        return tracks?.contains { $0.attributes?.playParams?.catalogId == song } ?? false
    }

    private static func playlist(_ names: [String], memory: Memory?) async throws -> String? {
        if let memory, try await exists(memory) { return memory.id }
        return try await find(names)
    }

    private static func create(_ name: String, description: String, songs: [String]) async throws -> String {
        let body = NewPlaylist(attributes: .init(name: name, description: description), relationships: .init(tracks: Tracks(songs)))
        let data = try await send("me/library/playlists", body: body)
        guard let id = try JSONDecoder().decode(Items.self, from: data).data.first?.id else { throw Failure.rejected(status: 200) }
        return id
    }

    /// Songs, die nach `date` gehört wurden; was in dieser Zeit mehrmals lief, nur einmal.
    static func heard(_ songs: [Heard], after date: Date?, except singles: [String] = []) -> [Heard] {
        var seen = Set(singles)
        return songs.filter { $0.date > date ?? .distantPast }.filter { seen.insert($0.id).inserted }
    }

    private static func exists(_ memory: Memory) async throws -> Bool {
        do { return try await !items("me/library/playlists/\(memory.id)").isEmpty } catch Failure.rejected(status: 404) {
            // Eine neue Playlist zeigt Apple erst nach einer Weile; ein zweiter Klick soll keine zweite anlegen.
            return [memory.lastUsed, memory.lastSingle].contains { $0.map { Date().timeIntervalSince($0) < 600 } ?? false }
        }
    }

    private static func find(_ names: [String]) async throws -> String? {
        var found: [String: String] = [:]
        for item in try await items("me/library/playlists?limit=100") {
            if let name = item.attributes?.name, item.attributes?.canEdit != false, found[name] == nil { found[name] = item.id }
        }
        return names.lazy.compactMap { found[$0] }.first
    }

    /// Alle Einträge einer Liste, über alle Seiten.
    private static func items(_ path: String) async throws -> [Items.Item] {
        var all: [Items.Item] = []
        var next: String? = path
        while let path = next {
            let page = try JSONDecoder().decode(Items.self, from: try await send(path))
            all += page.data
            next = page.next.map { $0.hasPrefix("/v1/") ? String($0.dropFirst(4)) : $0 }
        }
        return all
    }

    static func batches<T>(_ ids: [T]) -> [[T]] {
        stride(from: 0, to: ids.count, by: batch).map { Array(ids[$0..<min($0 + batch, ids.count)]) }
    }

    @discardableResult
    private static func send(_ path: String, body: (any Encodable)? = nil) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://api.music.apple.com/v1/" + path)!)
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        // Eine Ablehnung kommt als leere Antwort ohne Fehler.
        let response = try await MusicDataRequest(urlRequest: request).response()
        let status = response.urlResponse.statusCode
        guard (200..<300).contains(status) else { throw Failure.rejected(status: status) }
        return response.data
    }

    private struct Items: Decodable {
        struct Item: Decodable {
            struct Attributes: Decodable {
                let name: String?
                let canEdit: Bool?
                let playParams: PlayParams?
            }
            struct PlayParams: Decodable { let catalogId: String? }
            let id: String
            let attributes: Attributes?
        }
        let data: [Item]
        let next: String?
    }

    struct Tracks: Encodable {
        struct Track: Encodable { let id: String; let type = "songs" }
        let data: [Track]
        init(_ ids: [String]) { data = ids.map(Track.init) }
    }

    struct NewPlaylist: Encodable {
        struct Attributes: Encodable { let name, description: String }
        struct Relationships: Encodable { let tracks: Tracks }
        let attributes: Attributes
        let relationships: Relationships
    }
}
