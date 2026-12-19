import ActivityKit
import AppIntents
import UIKit

// Von App und Widget-Erweiterung gemeinsam genutzt.

/// Was außerhalb der App zu sehen ist: in den Widgets und in der Live-Aktivität.
struct RadioState: Codable, Hashable {
    var station = ""
    var title = ""
    var subtitle = ""
    /// Spielt oder wartet noch auf den Puffer: Der Knopf zeigt „Pause“.
    var isPlaying = false
    var isWaiting = false
    /// Laufzeit des Songs; die Anzeige zählt von selbst weiter. Angehalten gilt `position` (Anteil).
    var songStart: Date?
    var songEnd: Date?
    var position: Double?
    /// Sekunden hinter Live.
    var behind: Int?
    var next: String?
    var sleepEnd: Date?
    /// Dateiname im gemeinsamen Ordner.
    var cover: String?
    var logo: String?
    var canSkip = false

    /// Uhrzeiten wandern beim Nachmessen um Bruchteile: Erst ab 2 s ist es eine Änderung, beim Abstand zu Live ab 5 s.
    func steadied(by old: RadioState?) -> RadioState {
        guard let old, old.title == title else { return self }
        func steady(_ new: Date?, _ old: Date?) -> Date? {
            guard let new, let old, abs(new.timeIntervalSince(old)) < 2 else { return new }
            return old
        }
        var state = self
        state.songStart = steady(songStart, old.songStart)
        state.songEnd = steady(songEnd, old.songEnd)
        state.sleepEnd = steady(sleepEnd, old.sleepEnd)
        if let behind, let before = old.behind, abs(behind - before) < 5 { state.behind = before }
        return state
    }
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

    /// In der Dynamic Island erscheinen Bilder nur, wenn sie nicht viel größer sind als ihr Platz.
    static func load(_ name: String?, points: CGFloat) -> UIImage? {
        guard let name, let url = folder?.appendingPathComponent(name), let image = UIImage(contentsOfFile: url.path) else { return nil }
        let pixels = points * 3
        guard max(image.size.width, image.size.height) > pixels else { return image }
        let scale = pixels / max(image.size.width, image.size.height)
        return image.preparingThumbnail(of: CGSize(width: image.size.width * scale, height: image.size.height * scale)) ?? image
    }
}

struct RadioActivity: ActivityAttributes {
    typealias ContentState = RadioState
}

// MARK: - Knöpfe

/// Was ein Knopf außerhalb der App auslöst. iOS führt die Intents in der App aus und startet sie dafür im Hintergrund.
enum RadioCommand {
    case play, pause, next, station(String)

    @MainActor static var handler: ((RadioCommand) async -> Void)?
}

struct PlaybackIntent: AudioPlaybackIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Wiedergabe"
    static let isDiscoverable = false

    /// Was der Knopf zeigt, gilt: Ein Umschalten träfe daneben, wenn die App inzwischen beendet wurde.
    @Parameter(title: "Abspielen") var play: Bool

    init() {}
    init(play: Bool) { self.play = play }

    func perform() async throws -> some IntentResult {
        await RadioCommand.handler?(play ? .play : .pause)
        return .result()
    }
}

struct NextSongIntent: AudioPlaybackIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Nächster Titel"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await RadioCommand.handler?(.next)
        return .result()
    }
}

struct PlayStationIntent: AudioPlaybackIntent, LiveActivityIntent {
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
