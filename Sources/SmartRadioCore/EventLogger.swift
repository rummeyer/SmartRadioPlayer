import Foundation

/// Schreibt Titelwechsel, Werbeblöcke und Sprünge als TSV nach
/// ~/Library/Logs/SmartRadioPlayer/<sender>-<datum>.tsv – Grundlage für die Kalibrierung.
public final class EventLogger: @unchecked Sendable {
    public let directory: URL
    private let stationID: String
    private let timestamp = ISO8601DateFormatter()
    private let day: DateFormatter

    public init(stationID: String, directory: URL? = nil) {
        self.stationID = stationID
        self.directory = directory ?? FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/SmartRadioPlayer")
        day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        timestamp.timeZone = .current
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    public func write(_ events: [LoggedEvent]) {
        guard !events.isEmpty else { return }
        let lines = events.map { e in
            "\(timestamp.string(from: e.date))\t\(e.event.kind)\t\(String(format: "%.2f", e.event.streamTime))\t\(e.event.detail)\n"
        }.joined()
        let url = directory.appendingPathComponent("\(stationID)-\(day.string(from: Date())).tsv")
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: Data("zeit\tereignis\tstreamzeit\tdetail\n".utf8))
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        // Nur die Fassungen, die Fehler werfen: Bei vollem Speicher stürzte die App sonst ab.
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(lines.utf8))
        try? handle.close()
    }
}
