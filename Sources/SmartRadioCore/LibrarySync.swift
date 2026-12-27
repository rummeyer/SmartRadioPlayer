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

    private let store: CloudStore
    private let defaults: UserDefaults
    private let directory: URL
    private let onRemoteChange: (SyncedLibrary) -> Void
    private var observer: CloudObserver?

    /// `onRemoteChange` bekommt eine Bibliothek, die die App übernehmen soll (lokal schon gespeichert).
    public convenience init(onRemoteChange: @escaping (SyncedLibrary) -> Void) {
        self.init(store: NSUbiquitousKeyValueStore.default, defaults: .standard, directory: StationProfile.supportDirectory,
                  onRemoteChange: onRemoteChange)
    }

    init(store: CloudStore, defaults: UserDefaults, directory: URL, onRemoteChange: @escaping (SyncedLibrary) -> Void) {
        self.directory = directory
        self.store = store
        self.defaults = defaults
        self.onRemoteChange = onRemoteChange
        observer = CloudObserver(store) { [weak self] isFirstContact in
            // Was hier vorher schon angelegt wurde, darf die Liste der anderen Geräte nicht ersetzen: vereinigen.
            if isFirstContact { self?.defaults.removeObject(forKey: Self.modifiedKey) }
            self?.reconcile()
        }
    }

    /// Beim Start: mit dem zuletzt bekannten Cloud-Stand abgleichen und neue Änderungen anfordern.
    public func start() {
        reconcile()
        store.synchronize()
    }

    /// Nach jeder lokalen Änderung aufrufen (die Bibliothek ist dann schon lokal gespeichert).
    public func libraryDidChange(stations: [StationProfile], folders: [String]) {
        let library = SyncedLibrary(stations: stations, folders: folders, modified: CloudJSON.now())
        defaults.set(library.modified, forKey: Self.modifiedKey)
        upload(library)
    }

    private var localModified: Date? { defaults.object(forKey: Self.modifiedKey) as? Date }

    private var cloudLibrary: SyncedLibrary? {
        store.data(forKey: Self.cloudKey).flatMap { CloudJSON.decode(SyncedLibrary.self, from: $0) }
    }

    private func reconcile() {
        let local = StationProfile.loadLibrary(from: directory)
        // Fehlt die Liste (sie war beschädigt), gilt das Gerät als neu: Die leere darf die in der iCloud nicht ersetzen.
        let localModified = StationProfile.hasLibrary(in: directory) ? localModified : nil
        let decision = Self.decide(local: local, localModified: localModified, cloud: cloudLibrary, now: CloudJSON.now())
        switch decision {
        case .keep:
            break
        case .push(let library):
            defaults.set(library.modified, forKey: Self.modifiedKey)
            upload(library)
        case .adopt(let library):
            apply(library)
        case .merge(let library):
            upload(apply(library))
        }
    }

    /// Gibt zurück, was jetzt auf diesem Gerät gilt (mit nachgetragenen Daten).
    @discardableResult
    private func apply(_ remote: SyncedLibrary) -> SyncedLibrary {
        var library = remote
        let known = StationProfile.loadLibrary(from: directory).stations
        library.stations = remote.stations.keepingTitleDelays(from: known).datingAdded(from: known)
        StationProfile.saveLibrary(stations: library.stations, folders: library.folders, in: directory)
        defaults.set(library.modified, forKey: Self.modifiedKey)
        onRemoteChange(library)
        return library
    }

    private func upload(_ library: SyncedLibrary) {
        guard let data = CloudJSON.encode(library) else { return }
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
        let all = StationList(stations: cloud.stations, folders: cloud.folders)
            .adding(StationList(stations: local.stations, folders: local.folders))
        return SyncedLibrary(stations: all.stations, folders: all.folders, modified: modified)
    }
}
