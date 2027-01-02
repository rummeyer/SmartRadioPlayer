import Foundation
import os

/// Ein Treffer aus der offenen Senderdatenbank radio-browser.info (die nutzt auch Eter).
public struct RadioBrowserStation: Decodable, Identifiable, Hashable, Sendable {
    public let stationuuid: String
    public let name: String
    public let url_resolved: String
    public let codec: String
    public let bitrate: Int
    public let favicon: String
    public let country: String
    public let votes: Int
    /// 1 = HLS (Playlist statt durchgehendem Strom).
    public let hls: Int?

    public var id: String { stationuuid }
    public var streamURL: URL? { URL(string: url_resolved) }
    public var artworkURL: URL? { favicon.isEmpty ? nil : URL(string: favicon.replacingOccurrences(of: "http://", with: "https://")) }

    /// MP3 und AAC (auch HE-AAC, dort „AAC+“), als durchgehender Strom oder per HLS, dazu Ogg (Vorbis, Opus, FLAC)
    /// und FLAC. Ohne Angabe meist auch das oder eine Liste (.m3u, .pls), die darauf zeigt; was es wirklich ist,
    /// zeigt sich beim Verbinden. Nicht: Sender mit Bild („AAC,H.264“).
    public var isSupported: Bool {
        ["MP3", "AAC", "AAC+", "OGG", "OPUS", "VORBIS", "FLAC", "UNKNOWN", ""].contains(codec.uppercased()) && streamURL != nil
    }

    public var details: String {
        let format = codec.isEmpty || codec.uppercased() == "UNKNOWN" ? "?" : codec
        // HLS steht dabei, auch wenn das Format unbekannt ist.
        let kind = hls != 1 ? format : format == "?" ? "HLS" : "\(format) HLS"
        var parts = [kind]
        if bitrate > 0 { parts.append("\(bitrate) kbit/s") }
        if !country.isEmpty { parts.append(country) }
        return parts.joined(separator: " · ")
    }

    /// Derselbe Sender in der Senderliste; nach dem Löschen lässt er sich wieder hinzufügen.
    public func station(in stations: [StationProfile]) -> StationProfile? {
        stations.first { $0.id == "rb-\(stationuuid)" } ?? stations.first { $0.streamURL == streamURL }
    }

    public func makeProfile(folder: String?) -> StationProfile? {
        guard let url = streamURL else { return nil }
        return StationProfile(id: "rb-\(stationuuid)", name: name.trimmingCharacters(in: .whitespaces),
                              streamURL: url, artworkURL: artworkURL, folder: folder)
    }
}

public enum RadioBrowser {
    /// Der Server, der zuletzt geantwortet hat; mit ihm beginnt die nächste Suche.
    static let server = OSAllocatedUnfairLock(initialState: "de1.api.radio-browser.info")
    /// Falls auch die Serverliste nicht zu bekommen ist.
    private static let knownServers = ["de1", "fi1", "at1"].map { $0 + domain }
    private static let domain = ".api.radio-browser.info"
    /// So lange darf ein Server schweigen, bevor der nächste dran ist.
    private static let patience: TimeInterval = 8

    static func searchURL(_ query: String, limit: Int, server: String) -> URL {
        var components = URLComponents(string: "https://\(server)/json/stations/search")!
        components.queryItems = [
            URLQueryItem(name: "name", value: query),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "hidebroken", value: "true"),
            URLQueryItem(name: "order", value: "votes"),
            URLQueryItem(name: "reverse", value: "true"),
        ]
        // Ein Plus bliebe so stehen, und der Server läse es als Leerzeichen („Radio+“).
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url!
    }

    /// Antwortet ein Server nicht, fragt die Suche die anderen, bis einer antwortet.
    public static func search(_ query: String, limit: Int = 60, session: URLSession = .shared) async throws -> [RadioBrowserStation] {
        func ask(_ server: String) async throws -> [RadioBrowserStation] {
            try await load(searchURL(query, limit: limit, server: server), session: session)
        }
        let first = server.withLock { $0 }
        do {
            return try await ask(first)
        } catch {
            // Ohne Internet oder nach dem Weitertippen hilft auch kein anderer Server.
            if Task.isCancelled || (error as? URLError)?.code == .notConnectedToInternet { throw error }
            for other in await servers(session: session) where other != first {
                try Task.checkCancellation()
                if let found = try? await ask(other) {
                    server.withLock { $0 = other }
                    return found
                }
            }
            throw error
        }
    }

    /// Alle Server des Verzeichnisses in zufälliger Reihenfolge, damit sich die Last verteilt.
    private static func servers(session: URLSession) async -> [String] {
        struct Server: Decodable { let name: String }
        let listed: [Server]? = try? await load(URL(string: "https://all\(domain)/json/servers")!, session: session)
        // Jeder Server steht für IPv4 und IPv6 einzeln darin.
        let names = Set((listed ?? []).map(\.name).filter { $0.hasSuffix(domain) })
        return (names.isEmpty ? knownServers : Array(names)).shuffled()
    }

    private static func load<Answer: Decodable>(_ url: URL, session: URLSession) async throws -> Answer {
        var request = URLRequest(url: url, timeoutInterval: patience)
        request.setValue("SmartRadioPlayer/0.3", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Answer.self, from: data)
    }
}

/// Ein Name auf zwei Zeilen, umbrochen an der Stelle, die ihn am gleichmäßigsten teilt: hinter einem Strich
/// („Klassik Radio -“, darunter „Klassik am Morgen“) oder vor Klammer und „feat.“ („Song“, darunter „(Radio Edit)“).
/// `nil` ohne solche Stelle.
public func nameInTwoLines(_ name: String) -> String? {
    // Das Leerzeichen, das dem Umbruch weicht.
    let spaces = [" - ", " – ", " — ", " | "].flatMap { name.ranges(of: $0) }.map { name.index(before: $0.upperBound) }
        + [" (", " [", " feat. ", " Feat. ", " ft. ", " Ft. "].flatMap { name.ranges(of: $0) }.map(\.lowerBound)
    let middle = name.count / 2
    func offset(_ space: String.Index) -> Int { abs(name.distance(from: name.startIndex, to: space) - middle) }
    guard let best = spaces.min(by: { offset($0) < offset($1) }) else { return nil }
    return name[..<best] + "\n" + name[name.index(after: best)...]
}
