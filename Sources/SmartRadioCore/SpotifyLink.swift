import Foundation

/// Suche in Spotify nach Titel und Interpret. Den Song selbst nennt Shazam nicht, und Spotifys Katalog verlangt eine Anmeldung.
public func spotifySearch(title: String, artist: String?) -> URL? {
    // „(feat. …)“ steht bei Spotify oft anders im Titel und verdirbt die Suche.
    let song = title.replacingOccurrences(of: #"\s*[(\[](feat|ft|with)\b[^)\]]*[)\]]"#, with: "",
                                          options: [.regularExpression, .caseInsensitive])
    let words = [song, artist ?? ""].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    // Auch „/“, „?“ und „&“ kodieren: AC/DC wäre sonst ein Pfad.
    guard !words.isEmpty, let query = words.joined(separator: " ").addingPercentEncoding(withAllowedCharacters: .alphanumerics)
    else { return nil }
    return URL(string: "https://open.spotify.com/search/" + query)
}
