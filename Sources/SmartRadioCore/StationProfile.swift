import Foundation

/// Ein Sender der Liste. Regeln für die Erkennung gibt es hier bewusst keine: Sie gelten für alle Sender gleich.
/// Die Senderliste liegt in ~/Library/Application Support/SmartRadioPlayer/stations.json
/// und kann dort ohne Neubau angepasst oder erweitert werden.
public struct StationProfile: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var streamURL: URL
    public var artworkURL: URL?
    /// Ordnername in der Senderliste; `nil` = oberste Ebene.
    public var folder: String?
    /// Als Favorit markiert (Stern).
    public var isFavorite: Bool
    /// Gelernt: wie viele Sekunden nach dem Songanfang der Sender seine Titel meldet (jüngste Messungen zuletzt).
    public var titleDelays: [Double]?
    /// Wann der Sender hinzugefügt wurde, auf die Sekunde.
    public var added: Date?

    enum CodingKeys: String, CodingKey {
        case id, name, streamURL, artworkURL, folder, isFavorite, titleDelays, added
    }

    public init(id: String, name: String, streamURL: URL, artworkURL: URL? = nil, folder: String? = nil,
                isFavorite: Bool = false) {
        self.id = id
        self.name = name
        self.streamURL = streamURL
        self.artworkURL = artworkURL
        self.folder = folder
        self.isFavorite = isFavorite
    }

    /// Von Hand eingegeben; `nil`, solange der Name fehlt oder die Stream-URL nicht mit http(s) beginnt.
    public init?(id: String = UUID().uuidString, name: String, stream: String, artwork: String, folder: String? = nil) {
        func url(_ text: String) -> URL? {
            guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), url.host?.isEmpty == false,
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            return url
        }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let stream = url(stream) else { return nil }
        self.init(id: id, name: name, streamURL: stream, artworkURL: url(artwork), folder: folder)
    }

    /// Fehlende Felder bekommen Standardwerte – so bleiben ältere JSON-Dateien lesbar.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        streamURL = try c.decode(URL.self, forKey: .streamURL)
        artworkURL = try c.decodeIfPresent(URL.self, forKey: .artworkURL)
        folder = try c.decodeIfPresent(String.self, forKey: .folder)
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        titleDelays = try c.decodeIfPresent([Double].self, forKey: .titleDelays)
        added = (try? c.decodeIfPresent(String.self, forKey: .added)).flatMap { try? Date($0, strategy: .iso8601) }
    }

    /// Das Datum als Text („2026-12-25T20:15:00Z“), gleich lesbar in Datei, Export und iCloud.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(streamURL, forKey: .streamURL)
        try c.encodeIfPresent(artworkURL, forKey: .artworkURL)
        try c.encodeIfPresent(folder, forKey: .folder)
        try c.encode(isFavorite, forKey: .isFavorite)
        try c.encodeIfPresent(titleDelays, forKey: .titleDelays)
        try c.encodeIfPresent(added?.formatted(.iso8601), forKey: .added)
    }
}

extension Array where Element == StationProfile {
    /// Für Widgets und Siri, wo nur wenige Platz haben.
    public var favoritesFirst: [StationProfile] { filter(\.isFavorite) + filter { !$0.isFavorite } }

    /// Übernimmt gelernte Verspätungen aus `known` für Sender, die keine mitbringen (z. B. von einer älteren
    /// App-Version abgeglichen oder gerade bearbeitet) – nur bei unverändertem Stream.
    public func keepingTitleDelays(from known: [StationProfile]) -> [StationProfile] {
        map { station in
            guard station.titleDelays == nil,
                  let old = known.first(where: { $0.id == station.id && $0.streamURL == station.streamURL }) else { return station }
            var station = station
            station.titleDelays = old.titleDelays
            return station
        }
    }

    /// Trägt fehlende Daten nach: aus `known` (eine ältere App-Version kennt sie nicht und lässt sie weg), sonst `now`.
    public func datingAdded(from known: [StationProfile] = [], now: Date = Date()) -> [StationProfile] {
        let second = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))      // wie im JSON
        return map { station in
            guard station.added == nil else { return station }
            var station = station
            station.added = known.first { $0.id == station.id }?.added ?? second
            return station
        }
    }

    /// Bringt die Sender `ids` in diese Reihenfolge, auf den Plätzen, die sie bisher belegen.
    /// Alle anderen (z. B. in Ordnern oder keine Favoriten) bleiben, wo sie sind.
    public func reordered(_ ids: [String]) -> [StationProfile] {
        let slots = indices.filter { ids.contains(self[$0].id) }
        let moved = ids.compactMap { id in first { $0.id == id } }
        guard slots.count == moved.count else { return self }
        var result = self
        for (slot, station) in zip(slots, moved) { result[slot] = station }
        return result
    }
}

extension Array where Element == String {
    /// Setzt `item` direkt vor oder hinter `target`.
    public func moving(_ item: String, nextTo target: String, after: Bool) -> [String] {
        guard item != target, contains(item) else { return self }
        var result = filter { $0 != item }
        guard let i = result.firstIndex(of: target) else { return self }
        result.insert(item, at: after ? i + 1 : i)
        return result
    }
}

extension StationProfile {
    public static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SmartRadioPlayer")
    }

    private static func stationsFile(in directory: URL) -> URL { directory.appendingPathComponent("stations.json") }
    private static func foldersFile(in directory: URL) -> URL { directory.appendingPathComponent("folders.json") }

    /// Platzhalter, solange (z. B. in der iPhone-App) noch kein Sender angelegt ist.
    public static let none = StationProfile(id: "", name: "Smart Radio", streamURL: URL(string: "about:blank")!)

    static func hasLibrary(in directory: URL) -> Bool { FileManager.default.fileExists(atPath: stationsFile(in: directory).path) }

    /// Lädt Sender und Ordner. Ohne gespeicherte Dateien ist die Bibliothek leer.
    public static func loadLibrary(from directory: URL = supportDirectory) -> (stations: [StationProfile], folders: [String]) {
        func load<T: Decodable>(_ url: URL) -> [T] {
            guard let data = try? Data(contentsOf: url) else { return [] }
            if let list = try? JSONDecoder().decode([T].self, from: data) { return list }
            // Beschädigt, etwa von Hand falsch bearbeitet: aufheben, sonst überschriebe die nächste Änderung sie.
            let kept = url.appendingPathExtension("bad")
            try? FileManager.default.removeItem(at: kept)
            try? FileManager.default.moveItem(at: url, to: kept)
            return []
        }
        let stations: [StationProfile] = load(stationsFile(in: directory))
        var folders: [String] = load(foldersFile(in: directory))
        // Von Hand eingetragener Ordner: Ohne ihn in der Liste wäre der Sender nirgends zu sehen.
        for folder in stations.compactMap(\.folder) where !folders.contains(folder) { folders.append(folder) }
        return (stations, folders)
    }

    public static func saveLibrary(stations: [StationProfile], folders: [String], in directory: URL = supportDirectory) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try? encoder.encode(stations).write(to: stationsFile(in: directory), options: .atomic)
        try? encoder.encode(folders).write(to: foldersFile(in: directory), options: .atomic)
    }
}
