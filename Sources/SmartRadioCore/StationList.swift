import Foundation

/// Sender und Ordner als eine JSON-Datei, zum Sichern und Weitergeben.
public struct StationList: Codable, Equatable, Sendable {
    public var stations: [StationProfile]
    public var folders: [String]

    public init(stations: [StationProfile], folders: [String]) {
        self.stations = stations
        self.folders = folders
    }

    /// Liest eine exportierte Datei oder eine `stations.json` aus dem Programmordner (nur die Liste der Sender).
    public init(json: Data) throws {
        let decoder = JSONDecoder()
        if let stations = try? decoder.decode([StationProfile].self, from: json) {
            self.init(stations: stations, folders: [])
        } else {
            self = try decoder.decode(StationList.self, from: json)
        }
    }

    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// Ergänzt Sender und Ordner, die noch fehlen; Vorhandenes (gleiche ID oder Stream-URL) bleibt, wie es ist.
    public func adding(_ other: StationList) -> StationList {
        var result = self
        for var station in other.stations {
            guard let scheme = station.streamURL.scheme?.lowercased(), ["http", "https"].contains(scheme) else { continue }
            if station.id.isEmpty { station.id = UUID().uuidString }
            guard !result.stations.contains(where: { $0.id == station.id || $0.streamURL == station.streamURL }) else { continue }
            result.stations.append(station)
        }
        let added = result.stations.dropFirst(stations.count).compactMap(\.folder)
        for folder in other.folders + added where !result.folders.contains(folder) { result.folders.append(folder) }
        return result
    }
}
