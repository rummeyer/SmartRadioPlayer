import Foundation

/// Reihenfolge der Senderliste. Das Neueste oder Meiste zuerst, bei Gleichstand der Name.
/// Ein Ordner steht, wo sein vorderster Sender stünde; leere und nie gehörte kommen zuletzt.
public enum StationSort: String, Sendable {
    case name, added, lastPlayed, mostPlayed

    /// `listened`: gehörte Sekunden je Sendername, für `mostPlayed`.
    public func sorted(_ stations: [StationProfile], lastPlayed: [String: Date], listened: [String: Double]) -> [StationProfile] {
        sorted(stations, name: \.name) { rank(of: $0, lastPlayed, listened) }
    }

    public func sorted(folders: [String], stations: [StationProfile], lastPlayed: [String: Date], listened: [String: Double]) -> [String] {
        let inFolder = Dictionary(grouping: stations) { $0.folder }
        return sorted(folders, name: \.self) { folder in (inFolder[folder] ?? []).compactMap { rank(of: $0, lastPlayed, listened) }.max() }
    }

    private func rank(of station: StationProfile, _ lastPlayed: [String: Date], _ listened: [String: Double]) -> Double? {
        switch self {
        case .name: nil
        case .added: station.added?.timeIntervalSinceReferenceDate
        case .lastPlayed: lastPlayed[station.id]?.timeIntervalSinceReferenceDate
        case .mostPlayed: listened[station.name]
        }
    }

    private func sorted<Item>(_ items: [Item], name: (Item) -> String, rank: (Item) -> Double?) -> [Item] {
        let ranked = items.map { (item: $0, name: name($0), rank: rank($0) ?? -.infinity) }
        let ordered = ranked.sorted { a, b in
            if a.rank != b.rank { return a.rank > b.rank }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return ordered.map { $0.item }
    }
}
