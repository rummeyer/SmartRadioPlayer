import Foundation

/// Teilt die Hörstatistik über den iCloud-Key-Value-Store. Jedes Gerät schreibt nur seinen eigenen Schlüssel,
/// so überschreibt keines das andere, auch wenn beide gleichzeitig spielen; gezeigt wird die Summe.
/// „Löschen“ gilt für alle Geräte: Es setzt einen Zeitpunkt, und wer ihn sieht, leert seine eigene.
@MainActor
public final class StatsSync {
    /// Was ein Gerät hochlädt: seine Statistik und die Löschung, die es schon ausgeführt hat.
    struct Payload: Codable {
        var stats: ListeningStats
        var reset: Date?
    }

    nonisolated static let prefix = "stats."
    private static let resetKey = "statsReset"
    private static let deviceKey = "statsDevice"
    private static let appliedKey = "statsResetApplied"

    private let store = NSUbiquitousKeyValueStore.default
    private let defaults: UserDefaults
    private let key: String
    private let onReset: () -> Void
    private let onChange: () -> Void
    private var observer: NSObjectProtocol?
    /// Die Statistik der anderen Geräte, wie zuletzt gelesen.
    public private(set) var others: [ListeningStats] = []

    /// `onReset`: Ein anderes Gerät hat gelöscht, die eigene Statistik leeren. `onChange`: `others` ist neu.
    public init(defaults: UserDefaults = .standard, onReset: @escaping () -> Void, onChange: @escaping () -> Void) {
        self.defaults = defaults
        let device = defaults.string(forKey: Self.deviceKey) ?? UUID().uuidString
        defaults.set(device, forKey: Self.deviceKey)
        key = Self.prefix + device
        self.onReset = onReset
        self.onChange = onChange
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcile() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    public func start() {
        reconcile()
        store.synchronize()
    }

    /// Nach dem Speichern der eigenen Statistik aufrufen.
    public func didChange(_ stats: ListeningStats) {
        let payload = Payload(stats: stats, reset: defaults.object(forKey: Self.appliedKey) as? Date)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        store.set(data, forKey: key)
    }

    /// Löschen auf allen Geräten.
    public func reset(_ empty: ListeningStats) {
        let now = Date()
        defaults.set(now, forKey: Self.appliedKey)
        store.set(now.timeIntervalSince1970, forKey: Self.resetKey)
        didChange(empty)
        others = []
        store.synchronize()
        onChange()
    }

    private func reconcile() {
        let cloudReset = store.object(forKey: Self.resetKey) as? Double
        let applied = (defaults.object(forKey: Self.appliedKey) as? Date)?.timeIntervalSince1970
        if let cloudReset, cloudReset > applied ?? 0 {
            defaults.set(Date(timeIntervalSince1970: cloudReset), forKey: Self.appliedKey)
            onReset()
        }
        others = Self.others(in: store.dictionaryRepresentation, except: key, resetAt: cloudReset)
        onChange()
    }

    /// Die Statistik der anderen Geräte; wer die letzte Löschung noch nicht ausgeführt hat, zählt (noch) nicht mit.
    nonisolated static func others(in values: [String: Any], except own: String, resetAt reset: Double?) -> [ListeningStats] {
        values.compactMap { key, value -> ListeningStats? in
            guard key.hasPrefix(prefix), key != own, let data = value as? Data,
                  let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return nil }
            if let reset, (payload.reset?.timeIntervalSince1970 ?? 0) < reset { return nil }
            return payload.stats
        }
    }
}
