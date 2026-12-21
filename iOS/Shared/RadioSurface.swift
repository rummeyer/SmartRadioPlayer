import AppIntents
import UIKit

// Von App und Widget-Erweiterung gemeinsam genutzt.

/// Was die Widgets von der Wiedergabe zeigen.
struct RadioState: Codable, Hashable {
    var station = ""
    var title = ""
    var subtitle = ""
    /// Spielt oder wartet noch auf den Puffer: Der Knopf zeigt „Pause“.
    var isPlaying = false
    var isWaiting = false
    /// Dateiname im gemeinsamen Ordner.
    var cover: String?
    var logo: String?
    var canSkip = false
    /// Daumen hoch für den laufenden Song; `nil`, solange kein Song läuft. Optional, damit ältere Dateien lesbar bleiben.
    var liked: Bool?
}

struct WidgetStation: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var logo: String?
}

/// Inhalt der Widgets. Die App schreibt ihn, die Erweiterung liest ihn.
struct WidgetContent: Codable, Equatable {
    var state: RadioState?
    var stationID: String?
    var stations: [WidgetStation] = []

    static let group = "group.com.rummeyer.SmartRadioPlayer"
    static let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    private static var file: URL? { folder?.appendingPathComponent("widget.json") }

    static func load() -> WidgetContent {
        file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(WidgetContent.self, from: $0) } ?? WidgetContent()
    }

    func save() {
        guard let file = Self.file, let data = try? JSONEncoder().encode(self) else { return }
        // Auch bei gesperrtem Gerät lesbar, sonst bliebe das Widget auf dem Sperrbildschirm leer.
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

enum SharedImage {
    static var folder: URL? { WidgetContent.folder?.appendingPathComponent("images", isDirectory: true) }

    /// Verkleinert: Widgets haben wenig Speicher.
    static func load(_ name: String?, points: CGFloat) -> UIImage? {
        guard let name, let url = folder?.appendingPathComponent(name), let image = UIImage(contentsOfFile: url.path) else { return nil }
        let pixels = points * 3
        guard max(image.size.width, image.size.height) > pixels else { return image }
        let scale = pixels / max(image.size.width, image.size.height)
        return image.preparingThumbnail(of: CGSize(width: image.size.width * scale, height: image.size.height * scale)) ?? image
    }
}

// MARK: - Knöpfe

/// Was ein Knopf außerhalb der App auslöst. iOS führt die Intents in der App aus und startet sie dafür im Hintergrund.
enum RadioCommand {
    case play, pause, next, station(String), like(Bool)

    @MainActor static var handler: ((RadioCommand) async -> Void)?
}

/// `SetValueIntent` auch für den Schalter im Kontrollzentrum: `value` ist der neue Zustand.
struct PlaybackIntent: AudioPlaybackIntent, SetValueIntent {
    static let title: LocalizedStringResource = "Wiedergabe"
    static let isDiscoverable = false

    /// Was der Knopf zeigt, gilt: Ein Umschalten träfe daneben, wenn die App inzwischen beendet wurde.
    @Parameter(title: "Abspielen") var value: Bool

    init() {}
    init(play: Bool) { value = play }

    func perform() async throws -> some IntentResult {
        await RadioCommand.handler?(value ? .play : .pause)
        return .result()
    }
}

struct NextSongIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Nächster Titel"

    func perform() async throws -> some IntentResult {
        await RadioCommand.handler?(.next)
        return .result()
    }
}

/// Daumen hoch im Widget. Wie die Wiedergabe-Knöpfe läuft es in der App, denn dort liegen die Lieblingssongs.
struct LikeIntent: AudioPlaybackIntent, SetValueIntent {
    static let title: LocalizedStringResource = "Gefällt mir"
    static let isDiscoverable = false

    /// Was der Knopf zeigt, gilt – wie bei `PlaybackIntent`.
    @Parameter(title: "Gefällt mir") var value: Bool

    init() {}
    init(like: Bool) { value = like }

    func perform() async throws -> some IntentResult {
        await RadioCommand.handler?(.like(value))
        return .result()
    }
}

struct PlayStationIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Sender"
    static let isDiscoverable = false

    @Parameter(title: "Sender") var station: String

    init() {}
    init(station: String) { self.station = station }

    func perform() async throws -> some IntentResult {
        await RadioCommand.handler?(.station(station))
        return .result()
    }
}
