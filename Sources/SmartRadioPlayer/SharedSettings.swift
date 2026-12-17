import SmartRadioCore
import SwiftUI

// Von der Mac- und der iPhone-App gemeinsam genutzt.

enum SongLinkTarget: String, CaseIterable, Identifiable {
    case appleMusic, shazam
    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .appleMusic: "Apple Music"
        case .shazam: "Shazam"
        }
    }
}

/// Auswahl für den Sicherheitsabstand: „Aus“, 250 ms … 3 s.
struct CutMarginOptions: View {
    var body: some View {
        ForEach([0.0, 0.25, 0.5, 1, 2, 3], id: \.self) { s in
            if s == 0 { Text("Aus").tag(s) }
            else if s < 1 { Text(verbatim: "\(Int(s * 1000)) ms").tag(s) }
            else { Text(verbatim: "\(Int(s)) s").tag(s) }
        }
    }
}

enum AppLinks {
    /// Deutsch und Englisch; die Seite richtet sich nach der Sprache des Geräts.
    static let privacy = URL(string: "https://rummeyer.github.io/SmartRadioPlayer/privacy.html")!
}

enum SettingsKey {
    static let appearance = "appearance"
    static let language = "language"
    static let hideDockIcon = "hideDockIcon"
    static let playOnLaunch = "playOnLaunch"
    static let songLinkTarget = "songLinkTarget"
    static let audioOutput = "audioOutput"
    static let miniPlayerOnTop = "miniPlayerOnTop"
    static let detectSpeech = "detectSpeech"
    static let clearHistoryOnLaunch = "clearHistoryOnLaunch"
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
        .help(Text(radio.isStreamingPaused ? LocalizedStringKey("Puffern fortsetzen") : LocalizedStringKey("Puffern anhalten")))
    }
}

/// Auswahl der Pufferzeit vor dem Start; 0 steht für das Minimum.
struct InitialBufferOptions: View {
    var body: some View {
        ForEach([0.0, 1, 2, 5, 10, 15, 20, 30], id: \.self) { m in
            if m == 0 { Text(verbatim: "\(Int(RadioController.minimumBuffer)) s").tag(m) } else { Text("\(Int(m)) min").tag(m) }
        }
    }
}

/// Gesamte Puffergröße. Nicht unter 1 h: Die Hälfte liegt hinter der Wiedergabe, und „Puffern beim Start“ geht bis 30 min.
struct MaxBufferOptions: View {
    var body: some View {
        Text("1 Stunde").tag(60.0)
        Text("1,5 Stunden").tag(90.0)
        Text("2 Stunden").tag(120.0)
    }
}

struct MaxBufferHint: View {
    var body: some View {
        Text("Der Puffer liegt im Arbeitsspeicher: 2 Stunden brauchen bei 192 kbit/s rund 170 MB. Die Hälfte reicht zurück, die Hälfte voraus.")
            .font(.caption).foregroundStyle(.secondary)
    }
}

struct InitialBufferHint: View {
    var body: some View {
        Text("So lange puffert die App, bevor der letzte Sender von selbst losspielt. Mehr Puffer heißt mehr Werbung überspringen. Von Hand kannst du schon nach 30 s starten.")
            .font(.caption).foregroundStyle(.secondary)
    }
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
