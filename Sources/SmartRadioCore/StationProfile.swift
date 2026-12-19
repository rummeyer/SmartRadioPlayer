import Foundation

/// Ein Sender der Liste. Regeln für die Erkennung gibt es hier bewusst keine: Sie gelten für alle Sender gleich.
/// Die Senderliste liegt in ~/Library/Application Support/SmartRadioPlayer/stations.json
/// und kann dort ohne Neubau angepasst oder erweitert werden.
public struct StationProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var streamURL: URL
    public var artworkURL: URL?
    /// Ordnername in der Senderliste; `nil` = oberste Ebene.
    public var folder: String?
    /// Als Favorit markiert (Stern).
    public var isFavorite: Bool
    /// Puffergröße in Sekunden (Standard 1 h, zusammen mit dem Vorlauf höchstens 2 h: ≈ 170 MB RAM bei 192 kbit/s).
    public var bufferCapacity: Double
    /// Gelernt: wie viele Sekunden nach dem Songanfang der Sender seine Titel meldet (jüngste Messungen zuletzt).
    public var titleDelays: [Double]?

    public static let standardCapacity = 3600.0

    enum CodingKeys: String, CodingKey {
        case id, name, streamURL, artworkURL, folder, isFavorite, bufferCapacity, titleDelays
    }

    public init(id: String, name: String, streamURL: URL, artworkURL: URL? = nil, folder: String? = nil,
                isFavorite: Bool = false, bufferCapacity: Double = Self.standardCapacity) {
        self.id = id
        self.name = name
        self.streamURL = streamURL
        self.artworkURL = artworkURL
        self.folder = folder
        self.isFavorite = isFavorite
        self.bufferCapacity = bufferCapacity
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
        // 7500 war bis 1.2.13 der Standard und steht in jedem gespeicherten Sender.
        let capacity = try c.decodeIfPresent(Double.self, forKey: .bufferCapacity)
        bufferCapacity = capacity == 7500 ? Self.standardCapacity : capacity ?? Self.standardCapacity
        titleDelays = try c.decodeIfPresent([Double].self, forKey: .titleDelays)
    }
}

extension Array where Element == StationProfile {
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

    public static var stationsFileURL: URL {
        supportDirectory.appendingPathComponent("stations.json")
    }

    public static var foldersFileURL: URL {
        supportDirectory.appendingPathComponent("folders.json")
    }

    /// Platzhalter, solange (z. B. in der iPhone-App) noch kein Sender angelegt ist.
    public static let none = StationProfile(id: "", name: "Smart Radio", streamURL: URL(string: "about:blank")!)

    /// Lädt Sender und Ordner. Ohne gespeicherte Dateien ist die Bibliothek leer.
    public static func loadLibrary() -> (stations: [StationProfile], folders: [String]) {
        func load<T: Decodable>(_ url: URL) -> [T] {
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([T].self, from: $0) } ?? []
        }
        return (load(stationsFileURL), load(foldersFileURL))
    }

    public static func saveLibrary(stations: [StationProfile], folders: [String]) {
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try? encoder.encode(stations).write(to: stationsFileURL, options: .atomic)
        try? encoder.encode(folders).write(to: foldersFileURL, options: .atomic)
    }
}
