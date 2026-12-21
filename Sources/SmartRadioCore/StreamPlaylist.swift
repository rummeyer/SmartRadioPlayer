import Foundation

/// Manche Sender verlinken statt des Streams eine kleine Liste (.m3u oder .pls), in der die eigentliche Adresse steht.
/// Gemessen: Bei radio-browser.info sind das die meisten Sender mit unbekanntem Format, darunter alle des BR.
public enum StreamPlaylist: Equatable, Sendable {
    /// Darin steht dieser Stream.
    case stream(URL)
    /// HLS: eine Liste von Abschnitten statt eines durchgehenden Stroms – nicht unterstützt.
    case hls
    /// Keine Liste, sondern (vermutlich) Audio.
    case notPlaylist
    /// Sieht nach einer Liste aus, ist aber noch nicht vollständig da.
    case incomplete

    /// So viel reicht für jede Liste; was länger ist, ist Audio.
    public static let maxLength = 16_384

    /// Liest den Anfang einer Antwort. `complete`: Die Antwort ist zu Ende.
    public static func read(_ data: Data, base: URL, complete: Bool) -> StreamPlaylist {
        let head = data.prefix(64)
        guard let start = String(data: head, encoding: .utf8) ?? String(data: head, encoding: .isoLatin1) else { return .notPlaylist }
        let trimmed = start.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isPLS = trimmed.hasPrefix("[playlist]")
        let isM3U = trimmed.hasPrefix("#extm3u") || trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")
        guard isPLS || isM3U else { return .notPlaylist }
        guard let text = String(data: data.prefix(maxLength), encoding: .utf8)
                ?? String(data: data.prefix(maxLength), encoding: .isoLatin1) else { return .notPlaylist }
        if text.contains("#EXT-X-") { return .hls }
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        let candidates: [String] = isPLS
            ? lines.compactMap { line in
                guard line.lowercased().hasPrefix("file"), let eq = line.firstIndex(of: "=") else { return nil }
                return String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            }
            : lines.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        // Die erste Zeile kann abgeschnitten sein, solange die Antwort noch läuft.
        let usable = complete ? candidates : Array(candidates.dropLast(text.hasSuffix("\n") ? 0 : 1))
        for line in usable {
            if let url = URL(string: line, relativeTo: base)?.absoluteURL, ["http", "https"].contains(url.scheme?.lowercased()) {
                return .stream(url)
            }
        }
        return complete || data.count >= maxLength ? .notPlaylist : .incomplete
    }
}
