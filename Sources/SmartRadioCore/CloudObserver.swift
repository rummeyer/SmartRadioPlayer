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

    init(_ store: CloudStore, onChange: @escaping @MainActor () -> Void) {
        token = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { _ in
            MainActor.assumeIsolated { onChange() }
        }
    }

    deinit { NotificationCenter.default.removeObserver(token) }
}
