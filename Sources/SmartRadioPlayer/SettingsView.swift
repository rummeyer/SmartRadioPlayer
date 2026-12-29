import SmartRadioCore
import SwiftUI
import UniformTypeIdentifiers

/// Einstellungen in Reitern wie bei den Apps von Apple; jeder mit wenigen, gruppierten Abschnitten.
struct SettingsView: View {
    /// `-settingsTab playback` für scripts/mac-screenshots.sh.
    @State private var tab = LaunchOption.value("settingsTab") ?? "general"

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings()
                .tabItem { Label("Allgemein", systemImage: "gearshape") }.tag("general")
            PlaybackSettings()
                .tabItem { Label("Wiedergabe", systemImage: "play.circle") }.tag("playback")
            SkipSettings()
                .tabItem { Label("Überspringen", systemImage: "forward") }.tag("skip")
            MusicSettings()
                .tabItem { Label("Musik", systemImage: "music.note") }.tag("music")
            DataSettings()
                .tabItem { Label("Daten", systemImage: "externaldrive") }.tag("data")
            AboutView()
                .tabItem { Label("Info", systemImage: "info.circle") }.tag("about")
        }
        .frame(width: 540, height: 540)
    }
}

/// Zeile mit Symbol, Namen und einer kleinen Erklärung darunter.
private struct ExplainedLabel: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey?
    let icon: String

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey?, icon: String) {
        self.title = title
        self.detail = detail
        self.icon = icon
    }

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
        } icon: { Image(systemName: icon) }
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject private var radio: RadioController
    @AppStorage(SettingsKey.appearance) private var appearance: AppearanceMode = .system
    @AppStorage(SettingsKey.language) private var language: LanguageChoice = .system
    @AppStorage(SettingsKey.hideDockIcon) private var hideDockIcon = false
    @AppStorage(Updater.automaticKey) private var checkForUpdates = true

    var body: some View {
        Form {
            Section("Darstellung") {
                Picker(selection: $appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.label).tag($0) }
                } label: {
                    Label("Farbmodus", systemImage: "paintpalette")
                }
                .pickerStyle(.segmented)
                .onChange(of: appearance) { _, mode in mode.apply() }

                Picker(selection: $language) {
                    ForEach(LanguageChoice.allCases) { Text($0.label).tag($0) }
                } label: {
                    Label(String(localized: "settings.language", defaultValue: "Sprache"), systemImage: "globe")
                }
                .onChange(of: language) { _, choice in choice.apply() }
                if !language.matchesRunningLanguage {
                    HStack {
                        Text("Die Sprache wird nach einem Neustart der App übernommen.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Jetzt neu starten") {
                            language.apply()
                            AppControl.relaunch()
                        }
                    }
                }

                Toggle(isOn: $radio.showsStreamFormat) {
                    Label("Format und Bitrate anzeigen", systemImage: "waveform")
                }
            }

            Section("App") {
                Toggle(isOn: $hideDockIcon) {
                    ExplainedLabel("App-Symbol im Dock ausblenden",
                                   detail: "Die App bleibt über das Radio-Symbol in der Menüleiste erreichbar.", icon: "dock.rectangle")
                }
                .onChange(of: hideDockIcon) { _, hidden in AppControl.applyDockIcon(hidden: hidden) }

                LabeledContent {
                    Text("Fenster ausblenden").foregroundStyle(.secondary)
                } label: {
                    ExplainedLabel("Schließen-Knopf", detail: "Das Puffern läuft weiter. Beenden über das Menü (⌘Q).", icon: "xmark.circle")
                }

                Toggle(isOn: $checkForUpdates) {
                    // Screenshots ohne fremde Marken
                    ExplainedLabel("Automatisch nach Updates suchen",
                                   detail: RadioController.isDemo ? nil : "Bei jedem Start auf GitHub. Von Hand: Smart Radio Player → Nach Updates suchen …",
                                   icon: "arrow.down.circle")
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct PlaybackSettings: View {
    @EnvironmentObject private var radio: RadioController
    @AppStorage(SettingsKey.playOnLaunch) private var playOnLaunch = true
    @AppStorage(SettingsKey.audioOutput) private var audioOutput = PlaybackOutput.Kind.airplay.rawValue

    var body: some View {
        Form {
            Section("Start") {
                Toggle(isOn: $playOnLaunch) {
                    Label("Beim Start zuletzt gehörten Sender abspielen", systemImage: "play.circle")
                }
                Picker(selection: $radio.initialBufferMinutes) {
                    InitialBufferOptions()
                } label: {
                    Label("Puffern beim Start", systemImage: "clock.arrow.circlepath")
                }
                InitialBufferHint()
            }

            Section("Puffer") {
                Toggle(isOn: $radio.buffersPrevious) {
                    Label("Mehrere Sender puffern", systemImage: "arrow.left.arrow.right")
                }
                if radio.buffersPrevious {
                    Picker(selection: $radio.bufferedStations) {
                        BufferedStationsOptions()
                    } label: {
                        Label("Anzahl der Sender", systemImage: "number")
                    }
                }
                Picker(selection: $radio.maxBufferMinutes) {
                    MaxBufferOptions()
                } label: {
                    Label("Maximaler Puffer", systemImage: "memorychip")
                }
                MaxBufferHint()
                Picker(selection: $radio.bufferSound) {
                    BufferSoundOptions()
                } label: {
                    Label("Ton beim Puffern", systemImage: "speaker.wave.1")
                }
            }

            Section("Audioausgabe") {
                Picker(selection: $audioOutput) {
                    ForEach(PlaybackOutput.Kind.allCases) { Text($0.label).tag($0.rawValue) }
                } label: {
                    Label("Audioausgabe", systemImage: "airplayaudio")
                }
                .onChange(of: audioOutput) { _, _ in radio.applyAudioOutput() }
                Text("AirPlay-fähig spielt über AVPlayer, damit der AirPlay-Knopf greift. Direkt reagiert schneller auf Sprünge, aber ohne AirPlay.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct SkipSettings: View {
    @EnvironmentObject private var radio: RadioController
    @State private var showsDisliked = false

    var body: some View {
        Form {
            Section("Ohne Musik") {
                Picker(selection: $radio.mode) {
                    ForEach(SkipMode.allCases) { Text(LocalizedStringKey($0.label)).tag($0) }
                } label: {
                    Label("Sprache:", systemImage: "megaphone")
                }
                .pickerStyle(.segmented)

                Picker(selection: $radio.cutMargin.songStart) {
                    CutMarginOptions()
                } label: {
                    Label("Sicherheitsabstand am Songanfang", systemImage: "scissors")
                }
                Picker(selection: $radio.cutMargin.songEnd) {
                    CutMarginOptions()
                } label: {
                    Label("Sicherheitsabstand am Songende", systemImage: "scissors")
                }
                Text("Schneidet um Werbung und Moderation etwas mehr weg.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker(selection: $radio.cutFade) {
                    CutFadeOptions()
                } label: {
                    Label("Überblenden", systemImage: "waveform.path")
                }
            }

            Section("Songs") {
                Toggle(isOn: $radio.skipsDisliked) {
                    Label("Unbeliebte Songs überspringen", systemImage: "hand.thumbsdown")
                }
                if radio.skipsDisliked {
                    LabeledContent("Unbeliebte Songs") {
                        Button { showsDisliked = true } label: {
                            HStack(spacing: 4) {
                                Text(radio.skipList.blocked.count.formatted())
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                            }
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showsDisliked) {
            NavigationStack {
                DislikedSongsView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { showsDisliked = false } } }
            }
            .frame(width: 420, height: 400)
        }
    }
}

private struct MusicSettings: View {
    @EnvironmentObject private var radio: RadioController
    @AppStorage(SettingsKey.songLinkTarget) private var songLinkTarget: SongLinkTarget = .appleMusic

    var body: some View {
        Form {
            Section("Erkennung") {
                Toggle(isOn: $radio.shazamEnabled) {
                    Label("Shazam-Liedererkennung", systemImage: "shazam.logo")
                }
                if let status = radio.shazamStatus {
                    Text(status).font(.caption).foregroundStyle(.orange)
                }
                Picker(selection: $songLinkTarget) {
                    ForEach(SongLinkTarget.allCases) { Text($0.label).tag($0) }
                } label: {
                    Label("Öffne Lieder in …", systemImage: "music.note")
                }
            }

            Section("Lieblingssongs") {
                FavoriteNotificationToggle { Label("Mitteilung senden", systemImage: "bell") }
            }

            Section("Klang") {
                Toggle(isOn: $radio.evenVolume) {
                    Label("Gleichmäßige Lautstärke", systemImage: "speaker.wave.2")
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct DataSettings: View {
    @EnvironmentObject private var radio: RadioController
    @AppStorage(SettingsKey.clearHistoryOnLaunch) private var clearHistoryOnLaunch = false
    @State private var confirmClearHistory = false
    @State private var showsStationsResult = false
    @State private var stationsHeading: LocalizedStringKey = ""
    @State private var stationsResult = ""

    var body: some View {
        Form {
            Section("Verlauf") {
                Toggle(isOn: $clearHistoryOnLaunch) {
                    Label("Verlauf beim Start leeren", systemImage: "clock.badge.xmark")
                }
                LabeledContent {
                    Button(role: .destructive) { confirmClearHistory = true } label: { Text("Löschen").foregroundStyle(.red) }
                } label: {
                    Label("Verlauf löschen", systemImage: "clock.arrow.circlepath")
                }
            }

            Section("Dateien") {
                LabeledContent {
                    HStack {
                        Button("Exportieren …", action: exportStations).disabled(radio.stations.isEmpty)
                        Button("Importieren …", action: importStations)
                    }
                } label: {
                    Label("Senderliste", systemImage: "doc.text")
                }
                LabeledContent {
                    Button("Öffnen") { radio.openLogFolder() }
                } label: {
                    Label("Protokolle", systemImage: "folder")
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Wiedergabeverlauf löschen?", isPresented: $confirmClearHistory) {
            Button("Löschen", role: .destructive) { radio.clearHistory() }
        }
        .alert(stationsHeading, isPresented: $showsStationsResult) { Button("OK") {} } message: { Text(stationsResult) }
    }

    private func exportStations() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = String(localized: "Meine Radiosender") + ".json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try radio.exportStations().write(to: url, options: .atomic) } catch {
            showResult("Das hat nicht geklappt", error.localizedDescription)
        }
    }

    private func importStations() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = RadioController.stationListTypes
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let result = radio.importStations(from: url)
        showResult(result.heading, result.text)
    }

    private func showResult(_ heading: LocalizedStringKey, _ text: String) {
        stationsHeading = heading
        stationsResult = text
        showsStationsResult = true
    }
}

private struct AboutView: View {
    var body: some View {
        VStack(spacing: 14) {
            AboutBanner()
                .frame(width: 320)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            Text("Smart Radio Player puffert deinen Sender voraus und spielt ihn ein Stück hinter live ab. Wird gesprochen oder läuft keine Musik, springt er direkt zum nächsten Song – ohne Lücke, ohne dass du etwas tun musst.")
                .multilineTextAlignment(.center)
            VStack(spacing: 8) {
                FeedbackButton { Label("Feedback senden …", systemImage: "envelope") }
                HStack(spacing: 8) {
                    Link("Website", destination: AppLinks.website)
                    diamond
                    Link("Anleitung", destination: AppLinks.manual)
                    diamond
                    Link("Datenschutz", destination: AppLinks.privacy)
                }
                .font(.caption)
            }
            AboutFooter()
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 40)
    }

    private var diamond: some View {
        Image(systemName: "diamond.fill").font(.system(size: 5)).foregroundStyle(.tertiary).accessibilityHidden(true)
    }
}
