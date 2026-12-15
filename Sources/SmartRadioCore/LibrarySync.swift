import Foundation

/// Sender und Ordner, wie sie zwischen den Geräten abgeglichen werden.
public struct SyncedLibrary: Codable, Equatable, Sendable {
    public var stations: [StationProfile]
    public var folders: [String]
    /// Zeitpunkt der letzten Änderung auf irgendeinem Gerät – die neuere Bibliothek gewinnt.
    public var modified: Date

    public init(stations: [StationProfile], folders: [String], modified: Date) {
        self.stations = stations
        self.folders = folders
        self.modified = modified
    }
}

/// Gleicht die Senderbibliothek über den iCloud-Key-Value-Store zwischen Mac und iPhone ab.
/// Beide Apps teilen den Store, weil sie dieselbe Bundle-ID im selben Team haben.
/// Ohne iCloud-Konto oder ohne Entitlement (z. B. `swift run`) bleibt alles lokal.
@MainActor
public final class LibrarySync {
    public enum Decision: Equatable {
        /// Nichts zu tun.
        case keep
        /// Lokale Bibliothek in die Cloud schreiben.
        case push(SyncedLibrary)
        /// Bibliothek aus der Cloud übernehmen (und lokal speichern).
        case adopt(SyncedLibrary)
        /// Erster Abgleich mit Daten auf beiden Seiten: vereinigen, übernehmen und hochladen.
        case merge(SyncedLibrary)
    }

    private static let cloudKey = "library"
    private static let modifiedKey = "libraryModified"
    /// Grenze des Key-Value-Stores pro Schlüssel.
    private static let maxBytes = 1_000_000

    private let store = NSUbiquitousKeyValueStore.default
    private let defaults: UserDefaults
    private let onRemoteChange: (SyncedLibrary) -> Void
    private var observer: NSObjectProtocol?

    /// `onRemoteChange` bekommt eine Bibliothek, die die App übernehmen soll (lokal schon gespeichert).
    public init(defaults: UserDefaults = .standard, onRemoteChange: @escaping (SyncedLibrary) -> Void) {
        self.defaults = defaults
        self.onRemoteChange = onRemoteChange
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcile() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// Beim Start: mit dem zuletzt bekannten Cloud-Stand abgleichen und neue Änderungen anfordern.
    public func start() {
        reconcile()
        store.synchronize()
    }

    /// Nach jeder lokalen Änderung aufrufen (die Bibliothek ist dann schon lokal gespeichert).
    public func libraryDidChange(stations: [StationProfile], folders: [String]) {
        let library = SyncedLibrary(stations: stations, folders: folders, modified: Self.now())
        defaults.set(library.modified, forKey: Self.modifiedKey)
        upload(library)
    }

    private var localModified: Date? { defaults.object(forKey: Self.modifiedKey) as? Date }

    private var cloudLibrary: SyncedLibrary? {
        guard let data = store.data(forKey: Self.cloudKey) else { return nil }
        return try? Self.decoder.decode(SyncedLibrary.self, from: data)
    }

    private func reconcile() {
        let local = StationProfile.loadLibrary()
        let decision = Self.decide(local: local, localModified: localModified, cloud: cloudLibrary, now: Self.now())
        switch decision {
        case .keep:
            break
        case .push(let library):
            defaults.set(library.modified, forKey: Self.modifiedKey)
            upload(library)
        case .adopt(let library):
            apply(library)
        case .merge(let library):
            apply(library)
            upload(library)
        }
    }

    private func apply(_ remote: SyncedLibrary) {
        var library = remote
        library.stations = remote.stations.keepingTitleDelays(from: StationProfile.loadLibrary().stations)
        StationProfile.saveLibrary(stations: library.stations, folders: library.folders)
        defaults.set(library.modified, forKey: Self.modifiedKey)
        onRemoteChange(library)
    }

    private func upload(_ library: SyncedLibrary) {
        guard let data = try? Self.encoder.encode(library), data.count <= Self.maxBytes else { return }
        store.set(data, forKey: Self.cloudKey)
        store.synchronize()
    }

    /// Entscheidet, wer gewinnt. `localModified == nil` heißt: dieses Gerät hat noch nie abgeglichen.
    public static func decide(local: (stations: [StationProfile], folders: [String]), localModified: Date?,
                              cloud: SyncedLibrary?, now: Date) -> Decision {
        let localEmpty = local.stations.isEmpty && local.folders.isEmpty
        guard let cloud else {
            // Cloud leer: eigene Bibliothek hochladen, sofern es eine gibt.
            if localEmpty { return .keep }
            return .push(SyncedLibrary(stations: local.stations, folders: local.folders, modified: localModified ?? now))
        }
        guard let localModified else {
            // Erster Abgleich dieses Geräts: nichts verlieren, beide Seiten vereinigen.
            if localEmpty { return .adopt(cloud) }
            let merged = merge(cloud: cloud, local: local, modified: now)
            return merged.stations == cloud.stations && merged.folders == cloud.folders ? .adopt(cloud) : .merge(merged)
        }
        if cloud.modified > localModified {
            return .adopt(cloud)
        }
        if localModified > cloud.modified {
            return .push(SyncedLibrary(stations: local.stations, folders: local.folders, modified: localModified))
        }
        return .keep
    }

    /// Cloud-Bibliothek plus lokale Sender und Ordner, die es dort noch nicht gibt (Abgleich über die Stream-URL bzw. ID).
    static func merge(cloud: SyncedLibrary, local: (stations: [StationProfile], folders: [String]), modified: Date) -> SyncedLibrary {
        var stations = cloud.stations
        for s in local.stations where !stations.contains(where: { $0.id == s.id || $0.streamURL == s.streamURL }) {
            stations.append(s)
        }
        var folders = cloud.folders
        for f in local.folders + stations.compactMap(\.folder) where !folders.contains(f) {
            folders.append(f)
        }
        return SyncedLibrary(stations: stations, folders: folders, modified: modified)
    }

    /// Auf Millisekunden gerundet wie im JSON, sonst wäre die lokale Zeit nach dem Hochladen immer „neuer“.
    static func now() -> Date {
        Date(timeIntervalSince1970: (Date().timeIntervalSince1970 * 1000).rounded() / 1000)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .millisecondsSince1970
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .millisecondsSince1970
        return d
    }()
}
