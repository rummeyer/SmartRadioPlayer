import AppIntents
import SmartRadioCore

// Aktionen für Siri und die Kurzbefehle-App. iOS führt sie in der App aus und startet sie dafür im Hintergrund.

struct StationEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Radiosender"
    static let defaultQuery = StationQuery()

    let id: String
    let name: String

    init(_ station: StationProfile) {
        id = station.id
        name = station.name
    }

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct StationQuery: EntityStringQuery {
    @MainActor
    private var stations: [StationProfile] { AppModel.shared.radio.stations }

    @MainActor
    func entities(for identifiers: [String]) async throws -> [StationEntity] {
        stations.filter { identifiers.contains($0.id) }.map(StationEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [StationEntity] {
        let exact = stations.filter { $0.name.localizedStandardCompare(string) == .orderedSame }
        return (exact.isEmpty ? stations.filter { $0.name.localizedStandardContains(string) } : exact).map(StationEntity.init)
    }

    /// Favoriten zuerst: Siri lernt nur eine begrenzte Zahl von Namen.
    @MainActor
    func suggestedEntities() async throws -> [StationEntity] {
        (stations.filter(\.isFavorite) + stations.filter { !$0.isFavorite }).map(StationEntity.init)
    }
}

enum SiriError: Error, CustomLocalizedStringResourceConvertible {
    case noStation, notPlaying, noSong

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noStation: "Sender in der App hinzufügen"
        case .notPlaying: "Gerade läuft nichts."
        case .noSong: "Gerade läuft kein Song, den die App kennt."
        }
    }
}

struct PlayChosenStationIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Sender abspielen"
    static let description = IntentDescription("Spielt einen deiner Sender ab.")
    static var parameterSummary: some ParameterSummary { Summary("\(\.$station) abspielen") }

    @Parameter(title: "Radiosender") var station: StationEntity

    func perform() async throws -> some IntentResult {
        await RadioCommand.handler?(.station(station.id))
        return .result()
    }
}

struct PlayRadioIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Radio abspielen"
    static let description = IntentDescription("Spielt den zuletzt gehörten Sender weiter.")

    @MainActor
    func perform() async throws -> some IntentResult {
        guard AppModel.shared.radio.hasStation else { throw SiriError.noStation }
        await RadioCommand.handler?(.play)
        return .result()
    }
}

struct PauseRadioIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Radio anhalten"
    static let description = IntentDescription("Hält die Wiedergabe an.")

    func perform() async throws -> some IntentResult {
        await RadioCommand.handler?(.pause)
        return .result()
    }
}

struct CurrentSongIntent: AppIntent {
    static let title: LocalizedStringResource = "Aktueller Song"
    static let description = IntentDescription("Nennt Titel und Interpret.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let radio = AppModel.shared.radio
        guard radio.isPlaying else { throw SiriError.notPlaying }
        let now = radio.nowPlaying
        let text = [now.title, now.subtitle].filter { !$0.isEmpty }.joined(separator: " – ")
        return .result(value: text, dialog: "\(text)")
    }
}

struct LikeSongIntent: AppIntent {
    static let title: LocalizedStringResource = "Gefällt mir"
    static let description = IntentDescription("Merkt sich den laufenden Song unter den Lieblingssongs.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let title = AppModel.shared.radio.likeCurrentSong() else { throw SiriError.noSong }
        return .result(dialog: "„\(title)“ ist jetzt unter deinen Lieblingssongs.")
    }
}

struct DislikeSongIntent: AppIntent {
    static let title: LocalizedStringResource = "Gefällt mir nicht"
    static let description = IntentDescription("Der laufende Song wird künftig übersprungen, wenn das in den Einstellungen an ist.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let radio = AppModel.shared.radio
        guard let title = radio.dislikeCurrentSong() else { throw SiriError.noSong }
        return radio.skipsDisliked
            ? .result(dialog: "„\(title)“ läuft nicht wieder.")
            : .result(dialog: "Gemerkt. Übersprungen wird „\(title)“ erst, wenn „Unbeliebte Songs überspringen“ an ist.")
    }
}

enum SleepDuration: String, AppEnum {
    case five, ten, quarter, half, threeQuarters, hour, off

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Dauer"
    static let caseDisplayRepresentations: [SleepDuration: DisplayRepresentation] = [
        .five: "5 Minuten", .ten: "10 Minuten", .quarter: "15 Minuten", .half: "30 Minuten", .threeQuarters: "45 Minuten",
        .hour: "60 Minuten", .off: "Aus",
    ]

    var minutes: Int? {
        switch self {
        case .five: 5
        case .ten: 10
        case .quarter: 15
        case .half: 30
        case .threeQuarters: 45
        case .hour: 60
        case .off: nil
        }
    }
}

struct SleepTimerIntent: AppIntent {
    static let title: LocalizedStringResource = "Sleep-Timer"
    static let description = IntentDescription("Hält die Wiedergabe nach einer Zeit an.")
    static var parameterSummary: some ParameterSummary { Summary("Sleep-Timer: \(\.$duration)") }

    @Parameter(title: "Dauer") var duration: SleepDuration

    @MainActor
    func perform() async throws -> some IntentResult {
        let radio = AppModel.shared.radio
        guard duration == .off || radio.isPlayingOrWaiting else { throw SiriError.notPlaying }
        radio.setSleepTimer(minutes: duration.minutes)
        return .result()
    }
}

/// Ohne Einrichtung in Siri, Spotlight und der Kurzbefehle-App. Die Sätze sind in AppShortcuts.strings übersetzt.
struct SmartRadioShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PlayChosenStationIntent(), phrases: [
            "Spiele \(\.$station) in \(.applicationName)",
            "Spiele \(\.$station) mit \(.applicationName)",
            "Starte \(\.$station) in \(.applicationName)",
            "Spiele einen Sender in \(.applicationName)",
        ], shortTitle: "Sender abspielen", systemImageName: "radio")
        AppShortcut(intent: PlayRadioIntent(), phrases: [
            "Spiele \(.applicationName)",
            "Spiele Radio in \(.applicationName)",
        ], shortTitle: "Radio abspielen", systemImageName: "play.fill")
        AppShortcut(intent: CurrentSongIntent(), phrases: [
            "Was läuft in \(.applicationName)",
            "Welcher Song läuft in \(.applicationName)",
        ], shortTitle: "Aktueller Song", systemImageName: "music.note")
        AppShortcut(intent: LikeSongIntent(), phrases: [
            "Dieser Song gefällt mir in \(.applicationName)",
            "Gefällt mir in \(.applicationName)",
        ], shortTitle: "Gefällt mir", systemImageName: "hand.thumbsup")
        AppShortcut(intent: DislikeSongIntent(), phrases: [
            "Dieser Song gefällt mir nicht in \(.applicationName)",
            "Gefällt mir nicht in \(.applicationName)",
        ], shortTitle: "Gefällt mir nicht", systemImageName: "hand.thumbsdown")
        AppShortcut(intent: SleepTimerIntent(), phrases: [
            "Sleep-Timer in \(.applicationName)",
            "Stelle den Sleep-Timer in \(.applicationName)",
        ], shortTitle: "Sleep-Timer", systemImageName: "moon.zzz")
    }
}
