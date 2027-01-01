import SmartRadioCore
import SwiftUI
import UniformTypeIdentifiers

// Von der Mac- und der iPhone-App gemeinsam genutzt.

enum SongLinkTarget: String, CaseIterable, Identifiable {
    case appleMusic, spotify, shazam
    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .appleMusic: "Apple Music"
        case .spotify: "Spotify"
        case .shazam: "Shazam"
        }
    }

    static var current: SongLinkTarget {
        UserDefaults.standard.string(forKey: SettingsKey.songLinkTarget).flatMap(SongLinkTarget.init) ?? .appleMusic
    }

    /// Link zum Song und die App, in der er sich öffnet: Fehlt der gewünschte, gilt der andere von Shazam.
    func link(to track: RecognizedTrack) -> SongLink? {
        let apple = track.appleMusicURL.map { SongLink(url: $0, target: .appleMusic) }
        let shazam = track.webURL.map { SongLink(url: $0, target: .shazam) }
        return switch self {
        case .appleMusic: apple ?? shazam
        case .shazam: shazam ?? apple
        case .spotify: spotifySearch(title: track.title, artist: track.artist).map { SongLink(url: $0, target: .spotify) }
        }
    }
}

struct SongLink: Equatable {
    let url: URL
    let target: SongLinkTarget

    var label: LocalizedStringKey {
        switch target {
        case .appleMusic: "In Apple Music öffnen"
        case .spotify: "In Spotify suchen"
        case .shazam: "In Shazam öffnen"
        }
    }
}

/// Auswahl für den Sicherheitsabstand: 1 bis 10 s.
struct CutMarginOptions: View {
    var body: some View {
        ForEach([1.0, 2, 3, 5, 10], id: \.self) { Text(verbatim: "\(Int($0)) s").tag($0) }
    }
}

struct CutFadeOptions: View {
    var body: some View {
        Text("Aus").tag(0.0)
        ForEach([1.0, 2, 3, 5, 10], id: \.self) { Text(verbatim: "\(Int($0)) s").tag($0) }
    }
}

struct BufferSoundOptions: View {
    var body: some View {
        Text("Aus").tag(BufferSound.off)
        Text("Piep").tag(BufferSound.beep)
        Text("Sound").tag(BufferSound.sound)
    }
}

enum AppLinks {
    /// Deutsch und Englisch; die Seiten richten sich nach der Sprache des Geräts.
    static let website = URL(string: "https://rummeyer.github.io/SmartRadioPlayer/")!
    static let manual = URL(string: "https://rummeyer.github.io/SmartRadioPlayer/manual.html")!
    static let privacy = URL(string: "https://rummeyer.github.io/SmartRadioPlayer/privacy.html")!
    static let feedbackAddress = "info@rummeyer.com"

    static var feedback: URL {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        #if os(macOS)
        let name = "macOS"
        #else
        let name = "iOS"
        #endif
        var mail = URLComponents()
        mail.scheme = "mailto"
        mail.path = feedbackAddress
        mail.queryItems = [URLQueryItem(name: "subject", value: "Smart Radio Player \(AppInfo.version), \(name) \(system.majorVersion).\(system.minorVersion)")]
        return mail.url!
    }
}

enum AppInfo {
    /// Version und Build, z. B. „1.2.3 (45)“.
    static var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(v) (\(b))"
    }
}

enum SettingsKey {
    static let cutMargin = "cutMargin"
    static let cutMarginStart = "cutMarginStart"
    static let initialBufferMinutes = "initialBufferMinutes"
    static let maxBufferMinutes = "maxBufferMinutes"
    static let shazamEnabled = "shazamEnabled"
    static let volume = "volume"
    static let lastStationID = "lastStationID"
    static let demoArtwork = "demoArtwork"
    static let historyFilter = "historyFilter"
    static let historySort = "historySort"
    static let favoriteSongsSort = "favoriteSongsSort"
    static let dislikedSongsSort = "dislikedSongsSort"
    static let appearance = "appearance"
    static let language = "language"
    static let hideDockIcon = "hideDockIcon"
    static let playOnLaunch = "playOnLaunch"
    static let songLinkTarget = "songLinkTarget"
    static let audioOutput = "audioOutput"
    static let miniPlayerOnTop = "miniPlayerOnTop"
    static let clearHistoryOnLaunch = "clearHistoryOnLaunch"
    static let evenVolume = "evenVolume"
    static let cutFade = "cutFade"
    static let bufferSound = "bufferSound"
    static var chosenBufferSound: BufferSound {
        let defaults = UserDefaults.standard
        return .chosen(defaults.string(forKey: bufferSound), beeps: defaults.object(forKey: "beepsWhenBuffering") as? Bool)
    }
    static let skipsDisliked = "skipsDisliked"
    static let buffersPrevious = "buffersPrevious"
    static let bufferedStations = "bufferedStations"
    static let notifiesFavorites = "notifiesFavorites"
    static let showsStreamFormat = "showsStreamFormat"
}

/// Puffern an/aus: rot blinkend, solange gepuffert wird, sonst schwarz (im dunklen Modus weiß).
/// Die Wiedergabe bleibt davon unberührt.
struct BufferButton: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var buffering: Bool { radio.hasStation && !radio.isStreamingPaused }

    var body: some View {
        Button { radio.toggleStreaming() } label: {
            TimelineView(.periodic(from: .distantPast, by: 0.7)) { context in
                let dimmed = buffering && !reduceMotion
                    && Int(context.date.timeIntervalSinceReferenceDate / 0.7) % 2 == 0
                Image(systemName: "record.circle")
                    .foregroundStyle(buffering ? Color.red : Color.primary)
                    .opacity(dimmed ? 0.2 : 1)
                    .animation(.easeInOut(duration: 0.3), value: dimmed)
            }
            .contentShape(Rectangle().inset(by: -10))
        }
        .buttonStyle(.plain)
        .disabled(!radio.hasStation)
        .accessibilityLabel(Text(radio.isStreamingPaused ? LocalizedStringKey("Puffern fortsetzen") : LocalizedStringKey("Puffern anhalten")))
        .tip(Text(radio.isStreamingPaused ? LocalizedStringKey("Puffern fortsetzen") : LocalizedStringKey("Puffern anhalten")))
    }
}

/// Auswahl der Pufferzeit vor dem Start.
struct InitialBufferOptions: View {
    var body: some View {
        ForEach([RadioController.shortestInitialBuffer, 2, 5, 10, 15, 20, 30], id: \.self) { Text("\(Int($0)) min").tag($0) }
    }
}

/// Gesamte Puffergröße. „Puffern beim Start“ geht höchstens bis zur Hälfte davon.
struct MaxBufferOptions: View {
    var body: some View {
        Text("\(30) min").tag(30.0)
        Text("1 Stunde").tag(60.0)
        Text("2 Stunden").tag(120.0)
    }
}

/// Wie viele Sender sich den Puffer teilen.
struct BufferedStationsOptions: View {
    var body: some View {
        ForEach(BufferShare.stationCounts, id: \.self) { Text(verbatim: "\($0)").tag($0) }
    }
}

struct MaxBufferHint: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if radio.buffersPrevious {
                Text("Die Sender teilen sich den Puffer: \(Int(radio.stationBufferMinutes)) min für jeden.")
                if radio.startDelayMinutes < radio.initialBufferMinutes {
                    Text("Beim Start puffern sie deshalb nur \(Int(radio.startDelayMinutes)) min.")
                }
                Text("2 Stunden brauchen je nach Sender rund 200 bis 450 MB Speicher.")
            } else {
                Text("So weit kannst du zurück. 2 Stunden brauchen je nach Sender rund 200 bis 450 MB Speicher.")
                if radio.startDelayMinutes < radio.initialBufferMinutes {
                    Text("Beim Start puffert die App höchstens \(Int(radio.startDelayMinutes)) min.")
                }
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }
}

struct InitialBufferHint: View {
    var body: some View {
        Text("Mehr Puffer überspringt mehr Werbung.")
            .font(.caption).foregroundStyle(.secondary)
    }
}

extension SkipMode {
    var localizedLabel: String { String(localized: String.LocalizationValue(label)) }
}

enum LaunchOption {
    /// Nur im Debug-Build: Startansicht per Startargument (`-screenshotTab history`), für Screenshots.
    static func value(_ key: String) -> String? {
        #if DEBUG
        UserDefaults.standard.string(forKey: key)
        #else
        nil
        #endif
    }
}

extension RadioController {
    /// Safari hängt an eine geladene JSON-Datei manchmal .txt an.
    static let stationListTypes: [UTType] = [.json, .plainText]

    /// Ergänzt die Sender aus einer Datei und liefert die Meldung dazu.
    func importStations(from url: URL) -> (heading: LocalizedStringKey, text: String) {
        // Dateien aus der iOS-Dateiauswahl sind nur dazwischen lesbar.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let count = try importStations(Data(contentsOf: url))
            return count == 0
                ? ("Keine neuen Sender", String(localized: "Alle Sender aus der Datei sind schon in deiner Senderliste."))
                : ("Sender importiert", String(localized: "Neu in deiner Senderliste: \(count)."))
        } catch is DecodingError {
            return ("Das hat nicht geklappt", String(localized: "Die Datei enthält keine Senderliste."))
        } catch {
            return ("Das hat nicht geklappt", error.localizedDescription)
        }
    }
}
