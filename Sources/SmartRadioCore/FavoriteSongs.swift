import Foundation

/// Ein Lieblingssong; mit Cover und Links, sofern Shazam ihn erkannt hat.
public struct FavoriteSong: Codable, Equatable, Identifiable, Sendable {
    public var song: SongName
    public var track: RecognizedTrack?
    public var added: Date
    public var id: SongName { song }

    public init(song: SongName, track: RecognizedTrack?, added: Date) {
        self.song = song
        self.track = track
        self.added = added
    }
}

/// Lieblingssongs, neueste zuerst. Wie die Sender per iCloud zwischen den Geräten abgeglichen.
public struct FavoriteSongs: Codable, Equatable, Sendable {
    public private(set) var songs: [FavoriteSong]
    /// Letzte Änderung auf irgendeinem Gerät – die neuere Liste gewinnt.
    public var modified: Date

    public init(songs: [FavoriteSong] = [], modified: Date = .distantPast) {
        self.songs = songs
        self.modified = modified
    }

    public func contains(_ song: SongName) -> Bool { songs.contains { $0.song.isSameSong(as: song) } }

    /// Hinzufügen oder, wenn schon da, entfernen. Ein später erkannter Song bekommt Cover und Links dazu.
    public mutating func toggle(_ song: SongName, track: RecognizedTrack?, now: Date) {
        if contains(song) { remove(song, now: now) } else { songs.insert(FavoriteSong(song: song, track: track, added: now), at: 0) }
        modified = now
    }

    public mutating func remove(_ song: SongName, now: Date) {
        songs.removeAll { $0.song.isSameSong(as: song) }
        modified = now
    }

    /// Shazam hat einen Song erkannt: Wer ihn vorher gemerkt hat, behält ihn unter seinem richtigen Namen, mit Cover und Links.
    /// Sender nennen Songs oft anders. `streamTitle`: So hieß er beim Sender.
    /// `modified` bleibt: Das hat niemand gewählt, und als neuere Liste verdrängte sie, was auf einem anderen Gerät dazukam.
    public mutating func learn(_ track: RecognizedTrack, streamTitle: SongName? = nil) -> Bool {
        let name = SongName(track)
        guard let i = songs.firstIndex(where: { entry in
            entry.track == nil && [name, streamTitle].contains { $0.map(entry.song.isSameSong) ?? false }
        }) else { return false }
        if songs.indices.contains(where: { $0 != i && songs[$0].song.isSameSong(as: name) }) {
            songs.remove(at: i)
        } else {
            songs[i].song = name
            songs[i].track = track
        }
        return true
    }

    /// Shazam hielt einen Song für `wrong`, es ist aber ein anderer: Der Daumen galt dem falschen Namen und fällt weg,
    /// auch der neue Name bekommt ihn nicht. Nur ein eben erst gesetzter: Bei einem älteren ist wirklich `wrong` gemeint.
    /// Ergebnis: ob sich etwas geändert hat.
    public mutating func dropMistaken(_ wrong: SongName, now: Date) -> Bool {
        guard songs.contains(where: { $0.song.isSameSong(as: wrong) && now.timeIntervalSince($0.added) < 3600 }) else { return false }
        remove(wrong, now: now)
        return true
    }

    /// Beide Listen zusammen, ohne doppelte Songs; neueste zuerst.
    public func merged(with other: FavoriteSongs, modified: Date) -> FavoriteSongs {
        var all = songs
        for s in other.songs where !all.contains(where: { $0.song.isSameSong(as: s.song) }) { all.append(s) }
        return FavoriteSongs(songs: all.sorted { $0.added > $1.added }, modified: modified)
    }
}

/// Gleicht die Lieblingssongs über den iCloud-Key-Value-Store ab, nach denselben Regeln wie `LibrarySync`.
@MainActor
public final class FavoritesSync {
    public enum Decision: Equatable {
        case keep, push(FavoriteSongs), adopt(FavoriteSongs), merge(FavoriteSongs)
    }

    private static let cloudKey = "favoriteSongs"
    private static let syncedKey = "favoriteSongsSynced"

    private let store: CloudStore
    private let defaults: UserDefaults
    private let local: () -> FavoriteSongs
    private let onRemoteChange: (FavoriteSongs) -> Void
    private var observer: CloudObserver?

    /// `local` liefert die aktuelle Liste des Geräts; `onRemoteChange` bekommt eine, die es übernehmen soll.
    public convenience init(local: @escaping () -> FavoriteSongs, onRemoteChange: @escaping (FavoriteSongs) -> Void) {
        self.init(store: NSUbiquitousKeyValueStore.default, defaults: .standard, local: local, onRemoteChange: onRemoteChange)
    }

    init(store: CloudStore, defaults: UserDefaults, local: @escaping () -> FavoriteSongs,
         onRemoteChange: @escaping (FavoriteSongs) -> Void) {
        self.store = store
        self.defaults = defaults
        self.local = local
        self.onRemoteChange = onRemoteChange
        observer = CloudObserver(store) { [weak self] isFirstContact in
            if isFirstContact { self?.defaults.removeObject(forKey: Self.syncedKey) }
            self?.reconcile()
        }
    }

    public func start() {
        reconcile()
        store.synchronize()
    }

    /// Nach jeder lokalen Änderung aufrufen.
    public func didChange(_ favorites: FavoriteSongs) {
        defaults.set(true, forKey: Self.syncedKey)
        upload(favorites)
    }

    private var cloud: FavoriteSongs? {
        store.data(forKey: Self.cloudKey).flatMap { CloudJSON.decode(FavoriteSongs.self, from: $0) }
    }

    private func reconcile() {
        switch Self.decide(local: local(), hasSynced: defaults.bool(forKey: Self.syncedKey), cloud: cloud, now: CloudJSON.now()) {
        case .keep: break
        case .push(let favorites): didChange(favorites)
        case .adopt(let favorites):
            defaults.set(true, forKey: Self.syncedKey)
            onRemoteChange(favorites)
        case .merge(let favorites):
            onRemoteChange(favorites)
            didChange(favorites)
        }
    }

    private func upload(_ favorites: FavoriteSongs) {
        guard let data = CloudJSON.encode(favorites) else { return }
        store.set(data, forKey: Self.cloudKey)
        store.synchronize()
    }

    /// Wer gewinnt. `hasSynced == false`: Dieses Gerät gleicht zum ersten Mal ab, dann wird nichts verloren.
    nonisolated public static func decide(local: FavoriteSongs, hasSynced: Bool, cloud: FavoriteSongs?, now: Date) -> Decision {
        guard let cloud else { return local.songs.isEmpty && !hasSynced ? .keep : .push(local) }
        guard hasSynced else {
            if local.songs.isEmpty { return .adopt(cloud) }
            let merged = cloud.merged(with: local, modified: now)
            return merged.songs == cloud.songs ? .adopt(cloud) : .merge(merged)
        }
        if cloud.modified > local.modified { return .adopt(cloud) }
        if local.modified > cloud.modified { return .push(local) }
        return .keep
    }
}
