import SmartRadioCore
import SwiftUI
import UniformTypeIdentifiers

/// Einstellungen im Stil von Eter: Reiter „Einstellungen“ und „Info“, gruppierte Abschnitte.
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings()
                .tabItem { Label("Einstellungen", systemImage: "gearshape") }
            AboutView()
                .tabItem { Label("Info", systemImage: "info.circle") }
        }
        .frame(width: 520, height: 640)
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject private var radio: RadioController
    @AppStorage(SettingsKey.appearance) private var appearance: AppearanceMode = .system
    @AppStorage(SettingsKey.language) private var language: LanguageChoice = .system
    @AppStorage(SettingsKey.hideDockIcon) private var hideDockIcon = false
    @AppStorage(SettingsKey.playOnLaunch) private var playOnLaunch = true
    @AppStorage(Updater.automaticKey) private var checkForUpdates = true
    @AppStorage(SettingsKey.detectSpeech) private var detectSpeech = true
    @AppStorage(SettingsKey.clearHistoryOnLaunch) private var clearHistoryOnLaunch = false
    @AppStorage(SettingsKey.songLinkTarget) private var songLinkTarget: SongLinkTarget = .appleMusic
    @AppStorage(SettingsKey.audioOutput) private var audioOutput = PlaybackOutput.Kind.airplay.rawValue
    @State private var languageChanged = false
    @State private var confirmClearHistory = false
    @State private var showsDisliked = false
    @State private var showsStationsResult = false
    @State private var stationsHeading: LocalizedStringKey = ""
    @State private var stationsResult = ""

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
                    Label("Sprache", systemImage: "globe")
                }
                .onChange(of: language) { _, choice in
                    choice.apply()
                    languageChanged = true
                }
                if languageChanged || !language.matchesRunningLanguage {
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
            }

            Section("Verhalten") {
                Toggle(isOn: $hideDockIcon) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("App-Symbol im Dock ausblenden")
                            Text("Die App bleibt über das Radio-Symbol in der Menüleiste erreichbar.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "dock.rectangle") }
                }
                .onChange(of: hideDockIcon) { _, hidden in AppControl.applyDockIcon(hidden: hidden) }

                Toggle(isOn: $playOnLaunch) {
                    Label("Beim Start zuletzt gehörten Sender abspielen", systemImage: "play.circle")
                }
                Toggle(isOn: $radio.buffersPrevious) {
                    Label("Vorherigen Sender weiter puffern", systemImage: "arrow.left.arrow.right")
                }
                Picker(selection: $radio.initialBufferMinutes) {
                    InitialBufferOptions()
                } label: {
                    Label("Puffern beim Start", systemImage: "clock.arrow.circlepath")
                }
                InitialBufferHint()
                Picker(selection: $radio.maxBufferMinutes) {
                    MaxBufferOptions()
                } label: {
                    Label("Maximaler Puffer", systemImage: "memorychip")
                }
                MaxBufferHint()

                Toggle(isOn: $checkForUpdates) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Automatisch nach Updates suchen")
                            if !RadioController.isDemo {      // Screenshots ohne fremde Marken
                                Text("Einmal am Tag beim Start auf GitHub. Von Hand: Smart Radio Player → Nach Updates suchen …")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } icon: { Image(systemName: "arrow.down.circle") }
                }

                LabeledContent {
                    Text("Fenster ausblenden").foregroundStyle(.secondary)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Schließen-Knopf")
                            Text("Das Puffern läuft weiter. Beenden über das Menü (⌘Q).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "xmark.circle") }
                }
            }

            Section("Überspringen") {
                Picker(selection: $radio.mode) {
                    ForEach(SkipMode.allCases) { Text(LocalizedStringKey($0.label)).tag($0) }
                } label: {
                    Label("Wenn keine Musik läuft", systemImage: "megaphone")
                }
                .pickerStyle(.segmented)

                Toggle(isOn: $detectSpeech) {
                    Label("Moderation und Nachrichten am Klang erkennen", systemImage: "waveform")
                }
                Text("Erkennt Sprache direkt auf dem Mac, auch wenn der Sender den Songtitel stehen lässt.")
                    .font(.caption).foregroundStyle(.secondary)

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
                Text("Schneidet um Werbung und Moderation etwas mehr weg. Läuft über dem Anfang der Songs noch ein Jingle, hilft dort ein größerer Wert.")
                    .font(.caption).foregroundStyle(.secondary)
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

            Section("Musik") {
                Toggle(isOn: $radio.shazamEnabled) {
                    Label("Shazam-Liedererkennung", systemImage: "shazam.logo")
                }
                if let status = radio.shazamStatus {
                    Text(status).font(.caption).foregroundStyle(.orange)
                }
                Toggle(isOn: $radio.evenVolume) {
                    Label("Gleichmäßige Lautstärke", systemImage: "speaker.wave.2")
                }
                Toggle(isOn: $radio.skipsDisliked) {
                    Label("Ungeliebte Songs überspringen", systemImage: "hand.thumbsdown")
                }
                if radio.skipsDisliked {
                    LabeledContent("Nie wieder spielen") {
                        Button("\(radio.skipList.blocked.count) Songs …") { showsDisliked = true }
                    }
                }
                Picker(selection: $songLinkTarget) {
                    ForEach(SongLinkTarget.allCases) { Text($0.label).tag($0) }
                } label: {
                    Label("Öffne Lieder in …", systemImage: "music.note")
                }
            }

            Section("Daten") {
                Toggle(isOn: $clearHistoryOnLaunch) {
                    Label("Verlauf beim Start leeren", systemImage: "clock.badge.xmark")
                }
                LabeledContent {
                    Button("Löschen", role: .destructive) { confirmClearHistory = true }
                } label: {
                    Label("Verlauf löschen", systemImage: "clock.arrow.circlepath")
                }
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
        .sheet(isPresented: $showsDisliked) {
            NavigationStack {
                DislikedSongsView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { showsDisliked = false } } }
            }
            .frame(width: 420, height: 400)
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
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let count = try radio.importStations(Data(contentsOf: url))
            showResult(count == 0 ? "Keine neuen Sender" : "Sender importiert",
                       count == 0 ? String(localized: "Alle Sender aus der Datei sind schon in deiner Senderliste.")
                                  : String(localized: "Neu in deiner Senderliste: \(count)."))
        } catch is DecodingError {
            showResult("Das hat nicht geklappt", String(localized: "Die Datei enthält keine Senderliste."))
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

private struct AboutView: View {
    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(v) (\(b))"
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 128, height: 128)
            Text("Smart Radio Player").font(.title2.bold())
            Text("Version \(version)").foregroundStyle(.secondary)
            Text("Internetradio mit Timeshift, das alles außer Musik erkennt und überspringt – Werbung, Jingles, Moderation. Titelerkennung per Shazam, Sender aus radio-browser.info.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 360)
            Link("Datenschutz", destination: AppLinks.privacy).font(.caption)
            Text("© 2026 Rummeyer Consulting GmbH").font(.caption).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(30)
    }
}
