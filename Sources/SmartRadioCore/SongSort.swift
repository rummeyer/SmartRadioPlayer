import Foundation

/// Reihenfolge der Lieblingssongs und der unbeliebten Songs.
public enum SongSort: String, Sendable {
    case title, artist, added, lastPlayed

    /// `songs`: die zuletzt hinzugefügten zuerst, so bleiben sie bei `added`. `played`: was wann lief, für `lastPlayed`;
    /// Songs, die darin fehlen, stehen am Ende.
    public func sorted<Song>(_ songs: [Song], name: (Song) -> SongName, played: () -> [(song: SongName, date: Date)]) -> [Song] {
        switch self {
        case .added: return songs
        case .title: return ordered(songs) { [name($0).title, name($0).artist ?? ""] }
        case .artist: return ordered(songs) { [name($0).artist ?? "", name($0).title] }
        case .lastPlayed:
            // Nach Titeln geordnet: Jeden Song mit dem ganzen Verlauf zu vergleichen dauerte bei vielen zu lange.
            let played = played()
            let byTitle = Dictionary(grouping: played) { SongName.key($0.song.title) }
            let byID = Dictionary(grouping: played.filter { $0.song.shazamID != nil }) { $0.song.shazamID }
            let dated = songs.enumerated().map { index, song in
                let name = name(song)
                let same = (byTitle[SongName.key(name.title)] ?? []).filter { $0.song.isSameSong(as: name) }
                    + (name.shazamID.flatMap { byID[$0] } ?? [])
                return (index: index, song: song, date: same.map(\.date).max() ?? .distantPast)
            }
            return dated.sorted { $0.date != $1.date ? $0.date > $1.date : $0.index < $1.index }.map(\.song)
        }
    }

    /// Nach dem ersten Text, bei gleichem nach dem zweiten. Ohne Interpret: ans Ende.
    private func ordered<Song>(_ songs: [Song], by texts: (Song) -> [String]) -> [Song] {
        songs.map { (song: $0, texts: texts($0)) }.sorted { a, b in
            if a.texts[0].isEmpty != b.texts[0].isEmpty { return b.texts[0].isEmpty }
            let first = a.texts[0].localizedStandardCompare(b.texts[0])
            return (first == .orderedSame ? a.texts[1].localizedStandardCompare(b.texts[1]) : first) == .orderedAscending
        }.map(\.song)
    }
}
