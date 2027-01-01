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

    /// Die Verbindung zu Apple Music; Tests setzen eine eigene ein.
    struct Server: Sendable {
        var checkAccess: @Sendable () async throws -> Void
        var country: @Sendable () async throws -> String
        var respond: @Sendable (URLRequest) async throws -> (data: Data, status: Int)

        static let apple = Server(checkAccess: {
            guard await MusicAuthorization.request() == .authorized else { throw Failure.notAuthorized }
            guard try await MusicSubscription.current.hasCloudLibraryEnabled else { throw Failure.noLibrary }
        }, country: { try await MusicDataRequest.currentCountryCode }, respond: { request in
            let response = try await MusicDataRequest(urlRequest: request).response()
            return (response.data, response.urlResponse.statusCode)
        })
    }

    @TaskLocal static var server = Server.apple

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
        /// Wann zuletzt etwas dazukam.
        public var lastUsed: Date?
        /// Songs, die schon dazukamen. Kein Zeitpunkt: Erkennt Shazam einen Song erst später, fehlte er sonst für immer.
        /// Was aus der Playlist gelöscht wurde, bleibt gelöscht.
        public private(set) var done: [String]?

        /// „mark“ hieß das Datum in 1.2.28.
        enum CodingKeys: String, CodingKey { case id, lastUsed = "mark", done }

        public init(id: String, lastUsed: Date? = nil) {
            self.id = id
            self.lastUsed = lastUsed
        }

        /// Der Verlauf hat höchstens 500 Einträge; ältere Nummern braucht niemand mehr.
        mutating func add(_ songs: [String], now: Date) {
            let new = Set(songs)
            done = Array(((done ?? []).filter { !new.contains($0) } + songs).suffix(5000))
            lastUsed = now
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

    /// Was `add` tun wird: geprüft, aber noch nichts geändert.
    public struct Plan: Sendable {
        fileprivate let names: [String], description: String
        fileprivate let memory: Memory?
        /// Noch nicht dazugekommen, auch was schon in der Playlist steht oder nicht zu haben ist.
        fileprivate let new: [String]
        fileprivate let wanted: [String]
        fileprivate let unavailable: Int
        /// So viele Songs kommen dazu.
        public var count: Int { wanted.count }
    }

    /// Sucht die Songs heraus, die noch nicht dazukamen und nicht schon in der Playlist stehen; gibt es sie nicht, sind es alle.
    /// - Parameter songs: der Verlauf, in beliebiger Reihenfolge.
    /// - Parameter names: Der erste Name gilt beim Anlegen, gefunden wird sie unter jedem (z. B. vom iPhone in anderer Sprache).
    public static func plan(songs: [Heard], names: [String], description: String, memory: Memory?) async throws -> Plan {
        try await server.checkAccess()
        let existing = try await playlist(names, memory: memory)
        // Eine neue oder gelöschte Playlist fängt von vorn an.
        let updated = existing.map { id in
            var known = memory ?? Memory(id: id)
            known.id = id
            return known
        }
        let new = new(songs, memory: updated)
        guard !new.isEmpty else {
            return Plan(names: names, description: description, memory: updated, new: [], wanted: [], unavailable: 0)
        }

        // Eine einzige unbekannte Nummer ließe die ganze Anfrage scheitern: nur nehmen, was es im eigenen Land gibt.
        var known: [String: Entry] = [:]
        for group in batches(new) { for song in try await available(group) { known[song.id] = song } }
        // Gibt es die Playlist schon, ist das kein Fehler: Es kommt nur nichts dazu.
        guard !known.isEmpty || existing != nil else { throw Failure.noSongs }

        let there = if let existing { try await present(in: existing) } else { [Entry]() }
        return Plan(names: names, description: description, memory: updated, new: new,
                    wanted: missing(new.compactMap { known[$0] }, in: there), unavailable: new.count - known.count)
    }

    /// Fügt die Songs hinzu; gibt es die Playlist noch nicht, wird sie angelegt.
    public static func add(_ plan: Plan) async throws -> Outcome {
        var updated = plan.memory
        guard !plan.new.isEmpty else { return Outcome(memory: updated) }
        var outcome = Outcome(unavailable: plan.unavailable)
        for group in batches(plan.wanted) {
            if let id = updated?.id {
                do { try await send("me/library/playlists/\(id)/tracks", body: Tracks(group)) } catch {
                    if outcome.added == 0 { throw error }
                    // Die übrigen kommen beim nächsten Mal dazu.
                    outcome.complete = false
                    return outcome
                }
            } else {
                updated = Memory(id: try await create(plan.names[0], description: plan.description, songs: group))
            }
            updated?.add(group, now: Date())
            outcome.added += group.count
            outcome.memory = updated
        }
        updated?.add(plan.new, now: Date())
        outcome.memory = updated
        return outcome
    }

    /// Fügt einen einzelnen Song hinzu, auch wenn er schon einmal dazukam.
    /// - Parameter again: auch, wenn er schon in der Playlist steht.
    /// - Returns: was sich das Gerät merkt; `added` ist falsch, wenn der Song schon in der Playlist steht.
    public static func add(song: String, again: Bool = false, names: [String], description: String, memory: Memory?) async throws -> (memory: Memory, added: Bool) {
        try await server.checkAccess()
        let known = try await available([song])
        guard !known.isEmpty else { throw Failure.noSongs }
        var updated: Memory
        var added = true
        if let id = try await playlist(names, memory: memory) {
            if !again { added = !missing(known, in: try await present(in: id)).isEmpty }
            if added { try await send("me/library/playlists/\(id)/tracks", body: Tracks([song])) }
            updated = memory ?? Memory(id: id)
            updated.id = id
        } else {
            updated = Memory(id: try await create(names[0], description: description, songs: [song]))
        }
        updated.add([song], now: Date())
        return (updated, added)
    }

    /// Ein Song im Katalog oder in der Playlist. Dort kann er eine andere Nummer haben, etwa von einem anderen Album.
    struct Entry: Equatable {
        let id: String
        let name: String

        init(id: String, title: String?, artist: String?) {
            self.id = id
            name = title.map { "\($0)\n\(artist ?? "")".lowercased() } ?? ""
        }
    }

    /// Was von `songs` nicht schon in der Playlist steht, jeder Song nur einmal.
    static func missing(_ songs: [Entry], in there: [Entry]) -> [String] {
        var ids = Set(there.map(\.id)), names = Set(there.map(\.name).filter { !$0.isEmpty })
        return songs.filter { song in
            let isNew = !ids.contains(song.id) && !names.contains(song.name)
            ids.insert(song.id)
            if !song.name.isEmpty { names.insert(song.name) }
            return isNew
        }.map(\.id)
    }

    /// Welche der Songs es im eigenen Land gibt.
    private static func available(_ ids: [String]) async throws -> [Entry] {
        let country = try await server.country()
        return try await items("catalog/\(country)/songs?ids=\(ids.joined(separator: ","))")
            .map { Entry(id: $0.id, title: $0.attributes?.name, artist: $0.attributes?.artistName) }
    }

    /// Songs, die schon darin stehen. Eine leere oder ganz neue Playlist meldet Apple als „nicht gefunden“.
    private static func present(in id: String) async throws -> [Entry] {
        do {
            return try await items("me/library/playlists/\(id)/tracks?limit=100").map {
                Entry(id: $0.attributes?.playParams?.catalogId ?? "", title: $0.attributes?.name, artist: $0.attributes?.artistName)
            }
        } catch Failure.rejected(status: 404) { return [] }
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

    /// Was noch nicht dazukam, älteste zuerst; was mehrmals lief, nur einmal.
    static func new(_ songs: [Heard], memory: Memory?) -> [String] {
        var seen = Set(memory?.done ?? [])
        return songs.sorted { $0.date < $1.date }.map(\.id).filter { seen.insert($0).inserted }
    }

    private static func exists(_ memory: Memory) async throws -> Bool {
        do { return try await !items("me/library/playlists/\(memory.id)").isEmpty } catch Failure.rejected(status: 404) {
            // Eine neue Playlist zeigt Apple erst nach einer Weile; ein zweiter Klick soll keine zweite anlegen.
            return memory.lastUsed.map { Date().timeIntervalSince($0) < 600 } ?? false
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
        let (data, status) = try await server.respond(request)
        guard (200..<300).contains(status) else { throw Failure.rejected(status: status) }
        return data
    }

    private struct Items: Decodable {
        struct Item: Decodable {
            struct Attributes: Decodable {
                let name: String?
                let artistName: String?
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
