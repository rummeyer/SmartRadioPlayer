import Foundation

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
    static func searchURL(_ query: String, limit: Int) -> URL {
        var components = URLComponents(string: "https://de1.api.radio-browser.info/json/stations/search")!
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

    public static func search(_ query: String, limit: Int = 60, session: URLSession = .shared) async throws -> [RadioBrowserStation] {
        var request = URLRequest(url: searchURL(query, limit: limit))
        request.setValue("SmartRadioPlayer/0.3", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await session.data(for: request)
        return try JSONDecoder().decode([RadioBrowserStation].self, from: data)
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
