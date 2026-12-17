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

    /// Die Playlist vom letzten Mal, zum Merken in den Einstellungen.
    public struct Memory: Codable, Equatable, Sendable {
        public var id: String
        public var created: Date
        /// Alle Songs, die je in der Playlist waren: Wer einen davon löscht, will ihn nicht wiederhaben.
        public var added: [String]
        /// Bis hierhin ist der Verlauf erledigt: Nur danach gehörte Songs kommen noch dazu.
        public var mark: Date?

        public init(id: String, created: Date, added: [String], mark: Date? = nil) {
            self.id = id
            self.created = created
            self.added = added
            self.mark = mark
        }
    }

    public struct Outcome: Sendable {
        public var memory: Memory
        public var added = 0
        public var unavailable = 0
        /// Falsch, wenn Apple Music unterwegs nicht mehr geantwortet hat.
        public var complete = true
    }

    /// Fügt der Playlist die Songs hinzu, die seit dem letzten Mal gehört wurden; gibt es sie nicht, wird sie angelegt.
    /// - Parameter songs: der Verlauf, ältester Song zuerst.
    /// - Parameter names: Der erste Name gilt beim Anlegen, gefunden wird sie unter jedem (z. B. vom iPhone in anderer Sprache).
    public static func add(songs: [Heard], names: [String], description: String, memory: Memory?) async throws -> Outcome {
        guard await MusicAuthorization.request() == .authorized else { throw Failure.notAuthorized }
        guard try await MusicSubscription.current.hasCloudLibraryEnabled else { throw Failure.noLibrary }

        var present: [String] = []
        var playlist: Memory?
        if let memory, try await exists(memory) {
            playlist = memory
        } else if let id = try await find(names) {
            playlist = Memory(id: id, created: .distantPast, added: [])
        }
        if let id = playlist?.id {
            present = try await tracks(of: id)
            let known = Set(playlist?.added ?? [])
            playlist?.added += present.filter { !known.contains($0) }
        }
        let wanted = missing(songs, memory: playlist, isFirstTime: memory?.id != playlist?.id)

        // Eine einzige unbekannte Nummer ließe die ganze Anfrage scheitern: nur nehmen, was es im eigenen Land gibt.
        let country = try await MusicDataRequest.currentCountryCode
        var known = Set<String>()
        for ids in batches(wanted) {
            known.formUnion(try await items("catalog/\(country)/songs?ids=\(ids.joined(separator: ","))").map(\.id))
        }
        var groups = batches(wanted.filter(known.contains))

        var added = 0
        if playlist == nil {
            guard !groups.isEmpty else { throw Failure.noSongs }
            let first = groups.removeFirst()
            let body = NewPlaylist(attributes: .init(name: names[0], description: description),
                                   relationships: .init(tracks: Tracks(first)))
            let data = try await send("me/library/playlists", body: body)
            guard let id = try JSONDecoder().decode(Items.self, from: data).data.first?.id else { throw Failure.rejected(status: 200) }
            playlist = Memory(id: id, created: Date(), added: first)
            added = first.count
        }
        var outcome = Outcome(memory: playlist!, added: added, unavailable: wanted.count - known.count)
        for ids in groups {
            do { try await send("me/library/playlists/\(outcome.memory.id)/tracks", body: Tracks(ids)) } catch {
                if outcome.added == 0 { throw error }
                outcome.complete = false
                break
            }
            outcome.added += ids.count
            outcome.memory.added += ids
        }
        // Nach einem Abbruch bleibt die Marke stehen, damit die übrigen beim nächsten Mal dazukommen.
        if outcome.complete { outcome.memory.mark = mark(songs, memory: outcome.memory) }
        return outcome
    }

    /// Songs nach der Marke, die noch nie in der Playlist waren, jeder nur einmal.
    /// Fehlt die Marke (Playlist aus Version 1.2.25–1.2.27), gilt der jüngste Song, der schon drin war.
    /// `isFirstTime`: Dieses Gerät hat noch nichts beigetragen, also zählt sein ganzer Verlauf.
    static func missing(_ songs: [Heard], memory: Memory?, isFirstTime: Bool = false) -> [String] {
        let start = memory.flatMap { isFirstTime ? nil : $0.mark ?? mark(songs, memory: $0) } ?? .distantPast
        var seen = Set(memory?.added ?? [])
        return songs.filter { $0.date > start }.map(\.id).filter { seen.insert($0).inserted }
    }

    /// Wann der jüngste Song gehört wurde, der schon in der Playlist war; nie vor der bisherigen Marke.
    static func mark(_ songs: [Heard], memory: Memory) -> Date? {
        let added = Set(memory.added)
        return (songs.filter { added.contains($0.id) }.map(\.date) + [memory.mark].compactMap { $0 }).max()
    }

    private static func exists(_ memory: Memory) async throws -> Bool {
        do { return try await !items("me/library/playlists/\(memory.id)").isEmpty } catch Failure.rejected(status: 404) {
            // Eine neue Playlist zeigt Apple erst nach einer Weile; ein zweiter Klick soll keine zweite anlegen.
            return Date().timeIntervalSince(memory.created) < 600
        }
    }

    private static func find(_ names: [String]) async throws -> String? {
        var found: [String: String] = [:]
        for item in try await items("me/library/playlists?limit=100") {
            if let name = item.attributes?.name, item.attributes?.canEdit != false, found[name] == nil { found[name] = item.id }
        }
        return names.lazy.compactMap { found[$0] }.first
    }

    private static func tracks(of id: String) async throws -> [String] {
        // Eine leere Playlist beantwortet Apple mit 404.
        do { return try await items("me/library/playlists/\(id)/tracks?limit=100").compactMap { $0.attributes?.playParams?.catalogId } }
        catch Failure.rejected(status: 404) { return [] }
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

    static func batches(_ ids: [String]) -> [[String]] {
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
                struct PlayParams: Decodable { let catalogId: String? }
                let name: String?
                let canEdit: Bool?
                let playParams: PlayParams?
            }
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
