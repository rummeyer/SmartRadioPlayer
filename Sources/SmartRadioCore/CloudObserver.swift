import Foundation

/// Der iCloud-Key-Value-Store, soweit ihn der Abgleich braucht; Tests setzen einen eigenen ein.
protocol CloudStore: AnyObject {
    var dictionaryRepresentation: [String: Any] { get }
    func data(forKey key: String) -> Data?
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    @discardableResult func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: CloudStore {}

/// Meldet Änderungen, die ein anderes Gerät im Store gemacht hat, solange es dieses Objekt gibt.
@MainActor
final class CloudObserver {
    private let token: NSObjectProtocol

    /// `isFirstContact`: Die Daten kommen zum ersten Mal auf dieses Gerät (neu installiert, anderes Konto).
    init(_ store: CloudStore, onChange: @escaping @MainActor (_ isFirstContact: Bool) -> Void) {
        token = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { note in
            let reason = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
            let isFirst = reason == NSUbiquitousKeyValueStoreInitialSyncChange || reason == NSUbiquitousKeyValueStoreAccountChange
            MainActor.assumeIsolated { onChange(isFirst) }
        }
    }

    deinit { NotificationCenter.default.removeObserver(token) }
}
