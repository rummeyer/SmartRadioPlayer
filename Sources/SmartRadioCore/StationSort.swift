import Foundation

/// Reihenfolge der Senderliste auf dem iPhone. Daten zählen vom jüngsten zum ältesten, bei Gleichstand der Name.
/// Ein Ordner steht, wo sein vorderster Sender stünde; leere und nie gespielte kommen zuletzt.
public enum StationSort: String, Sendable {
    case name, added, lastPlayed

    public func sorted(_ stations: [StationProfile], lastPlayed: [String: Date]) -> [StationProfile] {
        sorted(stations, name: \.name) { date(of: $0, lastPlayed) }
    }

    public func sorted(folders: [String], stations: [StationProfile], lastPlayed: [String: Date]) -> [String] {
        let inFolder = Dictionary(grouping: stations) { $0.folder }
        return sorted(folders, name: \.self) { folder in (inFolder[folder] ?? []).compactMap { date(of: $0, lastPlayed) }.max() }
    }

    private func date(of station: StationProfile, _ lastPlayed: [String: Date]) -> Date? {
        switch self {
        case .name: nil
        case .added: station.added
        case .lastPlayed: lastPlayed[station.id]
        }
    }

    private func sorted<Item>(_ items: [Item], name: (Item) -> String, date: (Item) -> Date?) -> [Item] {
        let dated = items.map { (item: $0, name: name($0), date: date($0) ?? Date.distantPast) }
        let ordered = dated.sorted { a, b in
            if a.date != b.date { return a.date > b.date }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return ordered.map { $0.item }
    }
}
