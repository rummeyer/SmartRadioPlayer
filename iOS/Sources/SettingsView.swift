import SmartRadioCore
import SwiftUI
import UniformTypeIdentifiers

/// Einstellungen (vom Zahnrad und aus dem Player), nach Bereichen getrennt wie auf dem Mac.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SettingsPage("Einstellungen", close: close) {
                Section {
                    NavigationLink { PlaybackSettings(close: close) } label: { SettingLabel("Wiedergabe", "play.circle") }
                    NavigationLink { SkipSettings(close: close) } label: { SettingLabel("Überspringen", "forward") }
                    NavigationLink { MusicSettings(close: close) } label: { SettingLabel("Musik", "music.note") }
                    NavigationLink { DataSettings(close: close) } label: { SettingLabel("Daten", "externaldrive") }
                }
                Section {
                    NavigationLink { AboutSettings(close: close) } label: { SettingLabel("Info", "info.circle") }
                }
            }
        }
    }

    private func close() { dismiss() }
}

/// Eine Seite der Einstellungen. Das X schließt von jeder Seite aus alles; `dismiss` ginge dort nur eine Seite zurück.
private struct SettingsPage<Content: View>: View {
    let title: LocalizedStringKey
    let close: () -> Void
    @ViewBuilder let content: () -> Content

    init(_ title: LocalizedStringKey, close: @escaping () -> Void, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.close = close
        self.content = content
    }

    var body: some View {
        Form(content: content)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .primaryAction) { CloseButton(action: close) } }
    }
}

private struct PlaybackSettings: View {
    @EnvironmentObject private var radio: RadioController
    @AppStorage(SettingsKey.playOnLaunch) private var playOnLaunch = true
    let close: () -> Void

    var body: some View {
        SettingsPage("Wiedergabe", close: close) {
            Section("Start") {
                Toggle(isOn: $playOnLaunch) { SettingLabel("Letzten Sender beim Start abspielen", "play.circle") }
                SettingPicker("Puffern beim Start", "clock.arrow.circlepath", selection: $radio.initialBufferMinutes) { InitialBufferOptions() }
                InitialBufferHint()
            }
            Section("Puffer") {
                Toggle(isOn: $radio.buffersPrevious) { SettingLabel("Mehrere Sender puffern", "arrow.left.arrow.right") }
                if radio.buffersPrevious {
                    SettingPicker("Anzahl der Sender", "number", selection: $radio.bufferedStations) { BufferedStationsOptions() }
                }
                SettingPicker("Maximaler Puffer", "memorychip", selection: $radio.maxBufferMinutes) { MaxBufferOptions() }
                VStack(alignment: .leading, spacing: 4) {
                    MaxBufferHint()
                    Text("Pausiert puffert die App im Hintergrund nicht weiter.")
                }
                .font(.caption).foregroundStyle(.secondary)
                SettingPicker("Ton beim Puffern", "speaker.wave.1", selection: $radio.bufferSound) { BufferSoundOptions() }
            }
            Section("Darstellung") {
                Toggle(isOn: $radio.showsStreamFormat) { SettingLabel("Format und Bitrate anzeigen", "waveform") }
            }
        }
    }
}

private struct SkipSettings: View {
    @EnvironmentObject private var radio: RadioController
    let close: () -> Void

    var body: some View {
        SettingsPage("Überspringen", close: close) {
            Section("Sprache") {
                SettingPicker("Sprache:", "megaphone", selection: $radio.mode) {
                    ForEach(SkipMode.allCases) { Text(LocalizedStringKey($0.label)).tag($0) }
                }
                SettingPicker("Sicherheitsabstand am Songanfang", "scissors", selection: $radio.cutMargin.songStart) { CutMarginOptions() }
                SettingPicker("Sicherheitsabstand am Songende", "scissors", selection: $radio.cutMargin.songEnd) { CutMarginOptions() }
                Text("Schneidet um Werbung und Moderation etwas mehr weg.")
                    .font(.caption).foregroundStyle(.secondary)
                SettingPicker("Überblenden", "waveform.path", selection: $radio.cutFade) { CutFadeOptions() }
            }
            Section("Songs") {
                Toggle(isOn: $radio.skipsDisliked) { SettingLabel("Unbeliebte Songs überspringen", "hand.thumbsdown") }
                if radio.skipsDisliked {
                    NavigationLink { DislikedSongsView() } label: {
                        LabeledContent { Text(radio.skipList.blocked.count.formatted()) } label: { SettingLabel("Unbeliebte Songs", "list.bullet") }
                    }
                }
            }
        }
    }
}

private struct MusicSettings: View {
    @EnvironmentObject private var radio: RadioController
    @AppStorage(SettingsKey.songLinkTarget) private var songLink: SongLinkTarget = .appleMusic
    let close: () -> Void

    var body: some View {
        SettingsPage("Musik", close: close) {
            Section("Erkennung") {
                Toggle(isOn: $radio.shazamEnabled) { SettingLabel("Shazam-Erkennung", "shazam.logo") }
                if let status = radio.shazamStatus {
                    Text(status).font(.caption).foregroundStyle(.orange)
                }
                SettingPicker("Songs öffnen in", "music.note", selection: $songLink) {
                    ForEach(SongLinkTarget.allCases) { Text($0.label).tag($0) }
                }
            }
            Section("Lieblingssongs") {
                FavoriteNotificationToggle { SettingLabel("Mitteilung senden", "bell") }
                NavigationLink { FavoriteSongsView() } label: {
                    LabeledContent { Text(radio.favoriteSongs.songs.count.formatted()) } label: { SettingLabel("Lieblingssongs", "list.bullet") }
                }
            }
            Section("Klang") {
                Toggle(isOn: $radio.evenVolume) { SettingLabel("Gleichmäßige Lautstärke", "speaker.wave.2") }
            }
        }
    }
}

private struct DataSettings: View {
    @EnvironmentObject private var radio: RadioController
    @AppStorage(SettingsKey.clearHistoryOnLaunch) private var clearHistoryOnLaunch = false
    @State private var confirmClearHistory = false
    @State private var exportedList: StationListDocument?
    @State private var showsExporter = false
    @State private var showsImporter = false
    @State private var showsStationsResult = false
    @State private var stationsHeading: LocalizedStringKey = ""
    @State private var stationsResult = ""
    let close: () -> Void

    var body: some View {
        SettingsPage("Daten", close: close) {
            Section("Verlauf") {
                Toggle(isOn: $clearHistoryOnLaunch) { SettingLabel("Verlauf beim Start leeren", "clock.badge.xmark") }
                Button { confirmClearHistory = true } label: { SettingLabel("Verlauf löschen", "trash").foregroundStyle(.red) }
                    // In der Mitte: Als Blase an der Zeile verdeckte die Frage die halbe Seite.
                    .alert("Möchtest du den Verlauf wirklich löschen?", isPresented: $confirmClearHistory) {
                        Button("Verlauf löschen", role: .destructive) { radio.clearHistory() }
                        Button("Abbrechen", role: .cancel) {}
                    }
            }
            Section("Senderliste") {
                Button(action: exportStations) { SettingLabel("Exportieren …", "square.and.arrow.up") }
                    .disabled(radio.stations.isEmpty)
                Button { showsImporter = true } label: { SettingLabel("Importieren …", "square.and.arrow.down") }
            }
        }
        .fileExporter(isPresented: $showsExporter, document: exportedList, contentType: .json,
                      defaultFilename: String(localized: "Meine Radiosender")) { result in
            if case .failure(let error) = result { showResult("Das hat nicht geklappt", error.localizedDescription) }
        }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: RadioController.stationListTypes) { result in
            switch result {
            case .success(let url):
                let imported = radio.importStations(from: url)
                showResult(imported.heading, imported.text)
            case .failure(let error):
                showResult("Das hat nicht geklappt", error.localizedDescription)
            }
        }
        .alert(stationsHeading, isPresented: $showsStationsResult) { Button("OK") {} } message: { Text(stationsResult) }
    }

    private func exportStations() {
        do {
            exportedList = StationListDocument(data: try radio.exportStations())
            showsExporter = true
        } catch {
            showResult("Das hat nicht geklappt", error.localizedDescription)
        }
    }

    private func showResult(_ heading: LocalizedStringKey, _ text: String) {
        stationsHeading = heading
        stationsResult = text
        showsStationsResult = true
    }
}

private struct AboutSettings: View {
    let close: () -> Void

    /// Wie die Ecken der Liste darunter.
    private static var rowCorner: CGFloat { if #available(iOS 26, *) { 26 } else { 10 } }

    var body: some View {
        SettingsPage("Info", close: close) {
            if UIDevice.current.userInterfaceIdiom == .pad {
                Section { AboutPage().listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
            } else {
                Section { AboutPicture(width: nil, corner: Self.rowCorner).listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
                Section {
                    FeedbackButton { SettingLabel("Feedback senden …", "envelope") }
                    Link(destination: AppLinks.website) { SettingLabel("Website", "globe") }
                    Link(destination: AppLinks.manual) { SettingLabel("Anleitung", "book") }
                    Link(destination: AppLinks.privacy) { SettingLabel("Datenschutz", "hand.raised") }
                } footer: {
                    AboutFooter().padding(.top, 12)
                }
            }
        }
    }
}

/// Zeile mit Symbol wie in den Mac-Einstellungen: Symbol in Textfarbe, nicht in der Akzentfarbe.
private struct SettingLabel: View {
    let title: LocalizedStringKey
    let icon: String

    init(_ title: LocalizedStringKey, _ icon: String) {
        self.title = title
        self.icon = icon
    }

    var body: some View {
        // Schmaler als ein Label, damit lange Namen mit ihrem Wert in eine Zeile passen.
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(.primary).frame(width: 24)
                .accessibilityHidden(true)
            Text(title)
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
    }
}

/// Auswahl mit Symbol in einer Zeile: Symbol, Name, Menü. Ein Picker mit Symbol im Namen setzt den Wert sonst darunter.
private struct SettingPicker<Value: Hashable, Options: View>: View {
    let title: LocalizedStringKey
    let icon: String
    @Binding var selection: Value
    @ViewBuilder let options: () -> Options

    init(_ title: LocalizedStringKey, _ icon: String, selection: Binding<Value>, @ViewBuilder options: @escaping () -> Options) {
        self.title = title
        self.icon = icon
        _selection = selection
        self.options = options
    }

    var body: some View {
        HStack(spacing: 4) {
            SettingLabel(title, icon)
            Spacer(minLength: 0)
            // Ohne eigenen Namen: Ein versteckter Name nimmt sonst trotzdem Platz.
            Picker(selection: $selection, content: options) { EmptyView() }
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel(Text(title))
        }
    }
}

/// Senderliste als JSON-Datei für den Export.
private struct StationListDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
