import SmartRadioCore
import SwiftUI

/// Verlauf: Titel im Vorlauf (zum Hinspringen) und gespielte Titel.
struct HistoryView: View {
    @EnvironmentObject private var radio: RadioController
    @State private var shared: SharedFile?

    var body: some View {
        NavigationStack {
            List {
                let upcoming = radio.upcomingTitles
                if !upcoming.isEmpty {
                    Section("Im Vorlauf") {
                        ForEach(upcoming) { event in
                            let parts = splitStreamTitle(event.title)
                            Button { radio.jump(to: event.time) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "play.circle").font(.title2).foregroundStyle(.secondary)
                                        .frame(width: 44)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            if event.time == radio.snapshot.titleEvents.last?.time { RecordingDot() }
                                            Text(parts.main).lineLimit(1)
                                        }
                                        Text(parts.secondary ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Text("in \(formatDuration(event.time - (radio.snapshot.playTime ?? 0)))")
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button { share(event.time, title: parts.main, artist: parts.secondary) } label: {
                                    Label("Als MP3 teilen", systemImage: "square.and.arrow.up")
                                }
                                .disabled(!radio.canSave(eventTime: event.time))
                            }
                        }
                    }
                }
                Section("Gespielt") {
                    if radio.history.isEmpty {
                        Text("Gespielte Titel erscheinen hier – mit Shazam-Infos, sobald erkannt.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(radio.history) { item in
                        historyRow(item)
                    }
                }
            }
            .navigationTitle("Verlauf")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Verlauf leeren", role: .destructive) { radio.clearHistory() }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .sheet(item: $shared) { ShareSheet(url: $0.url) }
        }
    }

    private func historyRow(_ item: HistoryItem) -> some View {
        let jumpable = radio.canJump(to: item)
        let current = radio.isCurrent(item)
        return Button { if jumpable { radio.jump(to: item.eventTime) } } label: {
            HStack(spacing: 12) {
                Artwork(url: item.track?.artworkURL, size: 44, corner: 6)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if current && item.eventTime == radio.snapshot.titleEvents.last?.time { RecordingDot() }
                        Text(item.title).fontWeight(current ? .semibold : .regular).lineLimit(1)
                    }
                    Text(item.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(item.date.formatted(date: .omitted, time: .shortened))
                    if let d = item.duration { Text(formatDuration(d)).monospacedDigit() }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .opacity(jumpable || current ? 1 : 0.55)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { radio.jump(to: item.eventTime) } label: { Label("Hierhin springen", systemImage: "play") }
                .disabled(!jumpable)
            Button { share(item.eventTime, title: item.title, artist: radio.artist(of: item)) } label: {
                Label("Als MP3 teilen", systemImage: "square.and.arrow.up")
            }
            .disabled(!radio.canSave(item))
            if let url = item.track?.appleMusicURL ?? item.track?.webURL {
                Link(destination: url) { Label("In Apple Music öffnen", systemImage: "music.note") }
            }
        }
    }

    private func share(_ time: Double, title: String, artist: String?) {
        if let url = radio.mp3TemporaryFile(eventTime: time, title: title, artist: artist) {
            shared = SharedFile(url: url)
        }
    }
}

/// Kleiner, sanft pulsierender roter Punkt: hier wird gerade aufgenommen.
struct RecordingDot: View {
    @State private var dim = false

    var body: some View {
        Circle().fill(Color.red).frame(width: 7, height: 7)
            .opacity(dim ? 0.3 : 1)
            .onAppear { withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { dim = true } }
    }
}

/// Was die App gefunden und getan hat.
struct NoMusicView: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        stat("Hinter Live", radio.snapshot.delay.map(formatDuration) ?? "—")
                        stat("Gepuffert", formatDuration(radio.snapshot.bufferedDuration))
                        stat("Übersprungen", "\(radio.snapshot.skippedCount)× · \(formatDuration(radio.snapshot.skippedSeconds))")
                    }
                }
                Section("Erkannte Abschnitte ohne Musik (\(radio.snapshot.segments.count))") {
                    if radio.snapshot.segments.isEmpty { Text("Noch keine").foregroundStyle(.secondary) }
                    ForEach(radio.snapshot.segments.reversed()) { segment in
                        HStack {
                            Image(systemName: segment.title == "Sprache" ? "waveform" : "megaphone")
                                .foregroundStyle(.red)
                            Text(segment.title == "Sprache" ? String(localized: "Sprache erkannt") : segment.title)
                                .lineLimit(1)
                            Spacer()
                            Text(formatDuration(segment.duration(liveTime: radio.snapshot.liveTime)))
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Ereignisse") {
                    ForEach(radio.recentEvents.prefix(100)) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(entry.event.displayKind).font(.caption.bold())
                                Spacer()
                                Text(entry.date.formatted(date: .omitted, time: .standard))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Text(entry.event.displayDetail).font(.subheadline).lineLimit(2)
                        }
                    }
                }
            }
            .navigationTitle("Keine Musik")
        }
    }

    private func stat(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension EngineEvent {
    var displayKind: String {
        switch self {
        case .note: String(localized: "Hinweis")
        case .title: String(localized: "Titel")
        case .segment(.opened): String(localized: "Keine Musik")
        case .segment(.closed): String(localized: "Musik")
        case .segment(.discarded): String(localized: "Verworfen")
        case .skipped: String(localized: "Übersprungen")
        }
    }

    var displayDetail: String {
        switch self {
        case .note(let text, _): text
        case .title(let title, _): title
        case .segment(.opened(let s)): s.title == "Sprache" ? String(localized: "Sprache erkannt") : s.title
        case .segment(.closed(let s)): String(localized: "nach \(formatDuration(s.duration(liveTime: s.end ?? s.start)))")
        case .segment(.discarded(_, let reason)): reason
        case .skipped(let from, let to, let title): title.isEmpty ? formatDuration(to - from) : "\(formatDuration(to - from)) · \(title)"
        }
    }
}

/// Einstellungen (vom Zahnrad und aus dem Player).
struct SettingsView: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.detectSpeech) private var detectSpeech = true
    @AppStorage(SettingsKey.playOnLaunch) private var playOnLaunch = true
    @AppStorage(SettingsKey.songLinkTarget) private var songLink = SongLinkTarget.appleMusic.rawValue

    var body: some View {
        NavigationStack {
            Form {
                Section("Überspringen & Vorlauf") {
                    Picker("Wenn keine Musik läuft", selection: $radio.mode) {
                        ForEach(SkipMode.allCases) { Text(LocalizedStringKey($0.label)).tag($0) }
                    }
                    Toggle("Moderation und Nachrichten am Klang erkennen", isOn: $detectSpeech)
                    Picker("Sicherheitsabstand", selection: $radio.cutMargin) { CutMarginOptions() }
                    Text("Schneidet vor und nach Werbung und Moderation etwas mehr weg. Dafür kann ein Song kurz angeschnitten sein.")
                        .font(.caption).foregroundStyle(.secondary)
                    Picker("Vorlauf beim Start", selection: $radio.startDelayMinutes) {
                        ForEach([0.0, 15, 30, 45, 60], id: \.self) { m in
                            if m == 0 { Text(verbatim: "30 s").tag(m) } else { Text("\(Int(m)) min").tag(m) }
                        }
                    }
                    Button("Neu mit Vorlauf starten") { radio.restartWithDelay(); dismiss() }
                }
                Section("Musik") {
                    Toggle("Shazam-Erkennung", isOn: $radio.shazamEnabled)
                    Picker("Songs öffnen in", selection: $songLink) {
                        ForEach(SongLinkTarget.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                }
                Section("Verhalten") {
                    Toggle("Letzten Sender beim Start abspielen", isOn: $playOnLaunch)
                }
                Section {
                    Text("Pausiert nimmt die App im Hintergrund noch bis zu fünf Minuten auf, dann hält sie den Stream an. Auf dem iPhone reicht der Puffer bis zu einer Stunde zurück.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Einstellungen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
    }
}
