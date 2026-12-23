import Foundation

/// JSON für den iCloud-Key-Value-Store, wie es `LibrarySync` und `FavoritesSync` ablegen: Zeiten in Millisekunden.
public enum CloudJSON {
    /// Grenze des Key-Value-Stores pro Schlüssel.
    private static let maxBytes = 1_000_000

    static func encode<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return (try? encoder.encode(value)).flatMap { $0.count <= maxBytes ? $0 : nil }
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try? decoder.decode(type, from: data)
    }

    /// Auf Millisekunden gerundet wie im JSON, sonst wäre die lokale Zeit nach dem Hochladen immer „neuer“.
    public static func now() -> Date { Date(timeIntervalSince1970: (Date().timeIntervalSince1970 * 1000).rounded() / 1000) }
}
