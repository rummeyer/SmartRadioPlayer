import SmartRadioCore
import SwiftUI

/// Verlauf: Titel im Vorlauf (zum Hinspringen) und gespielte Titel.
struct PhoneHistoryView: View {
    @EnvironmentObject private var radio: RadioController
    @StateObject private var export = PlaylistExport()
    @AppStorage(SettingsKey.songLinkTarget) private var songLink: SongLinkTarget = .appleMusic
    @State private var showsStatistics = LaunchOption.value("screenshotStats") == "1"

    var body: some View {
        NavigationStack {
            List {
                let upcoming = radio.upcomingTitles
                if !upcoming.isEmpty {
                    Section("Im Vorlauf") {
                        ForEach(upcoming) { event in
                            let song = radio.song(at: event.time)
                            Button { radio.jump(to: event.time) } label: {
                                HStack(spacing: 12) {
                                    Artwork(url: song?.artworkURL, size: 66, corner: 9)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            if event.time == radio.snapshot.titleEvents.last?.time { BufferingDot() }
                                            Text(song?.title ?? event.title).lineLimit(1)
                                        }
                                        Text(song?.subtitle ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                    Text(upcomingLabel(event, playTime: radio.snapshot.playTime ?? 0, skipped: radio.willSkip(event)))
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                .opacity(radio.willSkip(event) ? 0.5 : 1)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                DislikeMenuItem(enabled: radio.skipsDisliked, disliked: radio.isDisliked(event)) { radio.toggleDislike(event) }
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
            .playlistExport(export)
            // Nicht im Menü selbst: Mit ihm verschwände auch das Blatt.
            .sheet(isPresented: $showsStatistics) { StatisticsView() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if songLink == .appleMusic {
                            Button { export.add(radio.history) } label: {
                                Label("Songs zur Playlist hinzufügen", systemImage: "text.badge.plus")
                            }
                            .disabled(export.running || PlaylistExport.songs(radio.history).isEmpty)
                        }
                        Button { showsStatistics = true } label: { Label("Statistik", systemImage: "chart.bar") }
                        Button("Verlauf leeren", role: .destructive) { radio.clearHistory() }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
        }
    }

    private func historyRow(_ item: HistoryItem) -> some View {
        let jumpable = radio.canJump(to: item)
        let current = radio.isCurrent(item)
        return Button { if jumpable { radio.jump(to: item.eventTime) } } label: {
            HStack(spacing: 12) {
                Artwork(url: item.track?.artworkURL ?? (current ? radio.nowPlaying.artworkURL : nil), size: 66, corner: 9)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if current && item.eventTime == radio.snapshot.titleEvents.last?.time { BufferingDot() }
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
            if let link = item.track.flatMap(songLink.link) {
                Link(destination: link.url) { Label(link.label, systemImage: "music.note") }
            }
            DislikeMenuItem(enabled: radio.skipsDisliked, disliked: radio.isDisliked(item)) { radio.toggleDislike(item) }
        }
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
                        stat("Hinter Live", radio.hasStation ? formatDuration(radio.displayedDelay) : "—")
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

/// Einstellungen (vom Zahnrad und aus dem Player).
struct SettingsView: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.playOnLaunch) private var playOnLaunch = true
    @AppStorage(SettingsKey.clearHistoryOnLaunch) private var clearHistoryOnLaunch = false
    @AppStorage(SettingsKey.songLinkTarget) private var songLink = SongLinkTarget.appleMusic.rawValue

    var body: some View {
        NavigationStack {
            Form {
                Section("Überspringen") {
                    Picker("Wenn keine Musik läuft", selection: $radio.mode) {
                        ForEach(SkipMode.allCases) { Text(LocalizedStringKey($0.label)).tag($0) }
                    }
                    Picker("Sicherheitsabstand am Songanfang", selection: $radio.cutMargin.songStart) { CutMarginOptions() }
                    Picker("Sicherheitsabstand am Songende", selection: $radio.cutMargin.songEnd) { CutMarginOptions() }
                    Text("Schneidet um Werbung und Moderation etwas mehr weg. Läuft über dem Anfang der Songs noch ein Jingle, hilft dort ein größerer Wert.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Neu mit Vorlauf starten") { radio.restartWithDelay(); dismiss() }
                        .disabled(!radio.canRestartWithDelay)
                }
                Section("Musik") {
                    Toggle("Shazam-Erkennung", isOn: $radio.shazamEnabled)
                    Toggle("Gleichmäßige Lautstärke", isOn: $radio.evenVolume)
                    Toggle("Ungeliebte Songs überspringen", isOn: $radio.skipsDisliked)
                    if radio.skipsDisliked {
                        NavigationLink { DislikedSongsView() } label: {
                            LabeledContent("Nie wieder spielen", value: radio.skipList.blocked.count.formatted())
                        }
                    }
                    Picker("Songs öffnen in", selection: $songLink) {
                        ForEach(SongLinkTarget.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                }
                Section("Verhalten") {
                    Toggle("Letzten Sender beim Start abspielen", isOn: $playOnLaunch)
                    Toggle("Vorherigen Sender weiter puffern", isOn: $radio.buffersPrevious)
                    Picker("Puffern beim Start", selection: $radio.initialBufferMinutes) { InitialBufferOptions() }
                    InitialBufferHint()
                    Picker("Maximaler Puffer", selection: $radio.maxBufferMinutes) { MaxBufferOptions() }
                    MaxBufferHint()
                    Toggle("Verlauf beim Start leeren", isOn: $clearHistoryOnLaunch)
                }
                Section {
                    Text("Pausiert hört die App im Hintergrund nach wenigen Sekunden auf zu puffern. Auf dem iPhone reicht der Puffer bis zu einer Stunde zurück.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Link(destination: AppLinks.privacy) { Label("Datenschutz", systemImage: "hand.raised") }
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
