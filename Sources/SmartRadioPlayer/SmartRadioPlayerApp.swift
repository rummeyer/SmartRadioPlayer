import AppKit
import SmartRadioCore
import SwiftUI

@main
struct SmartRadioPlayerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var radio = RadioController()

    var body: some Scene {
        Window("Smart Radio Player", id: "main") {
            ContentView()
                .environmentObject(radio)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 900, height: 560)
        .commands { PlaybackCommands(radio: radio) }

        Window("Mini-Player", id: "mini") {
            MiniPlayerView()
                .environmentObject(radio)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 320, height: 320)
        .commandsRemoved()

        Settings {
            SettingsView()
                .environmentObject(radio)
        }

        MenuBarExtra {
            MenuBarView()
                .environmentObject(radio)
        } label: {
            Image(systemName: menuBarSymbol)
        }
    }

    private var menuBarSymbol: String {
        guard radio.isPlaying else { return "radio" }
        return radio.snapshot.isMuted ? "speaker.slash.fill" : "radio.fill"
    }
}

/// Menü „Wiedergabe“ in der Menüleiste.
struct PlaybackCommands: Commands {
    @ObservedObject var radio: RadioController
    @ObservedObject private var updater = Updater.shared
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Nach Updates suchen …") { Task { await updater.check() } }
                .disabled(updater.busy)
        }
        CommandMenu("Wiedergabe") {
            Button(radio.isPlayingOrWaiting ? LocalizedStringKey("Pause") : LocalizedStringKey("Abspielen")) { radio.togglePlay() }
                .keyboardShortcut("p", modifiers: .command)
            Button(radio.isStreamingPaused ? LocalizedStringKey("Aufnahme fortsetzen") : LocalizedStringKey("Aufnahme anhalten")) { radio.toggleStreaming() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!radio.hasStation)
            Button("30 s zurück") { radio.seek(-30) }
                .keyboardShortcut(.leftArrow, modifiers: .command)
            Button("30 s vor") { radio.seek(30) }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Button("Vorheriger Titel") { radio.previousTrack() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(radio.previousTrackStart == nil)
            Button("Nächster Titel") { radio.nextTrack() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(radio.nextTrackStart == nil)
            Button("Zu Live springen") { radio.goLive() }
                .keyboardShortcut("l", modifiers: .command)
            Button(radio.isCurrentFavorite ? LocalizedStringKey("Aus Favoriten entfernen") : LocalizedStringKey("Als Favorit markieren")) {
                radio.toggleFavorite()
            }
            .keyboardShortcut("d", modifiers: .command)
            Divider()
            Picker("Wenn keine Musik läuft", selection: $radio.mode) {
                ForEach(SkipMode.allCases) { Text(LocalizedStringKey($0.label)).tag($0) }
            }
            Button("Mit Shazam erkennen") { radio.recognizeNow() }
                .keyboardShortcut("i", modifiers: .command)
        }
        CommandGroup(after: .windowArrangement) {
            Button("Smart Radio Player") { AppControl.showMainWindow() }
                .keyboardShortcut("0", modifiers: .command)
            Button("Mini-Player") { MiniPlayer.show(openWindow) }
                .keyboardShortcut("m", modifiers: [.command, .option])
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let defaults = UserDefaults.standard
        AppearanceMode(rawValue: defaults.string(forKey: SettingsKey.appearance) ?? "")?.apply()
        AppControl.applyDockIcon(hidden: defaults.bool(forKey: SettingsKey.hideDockIcon))
        // Gewählte Sprache für den nächsten Start festschreiben (überschreibt fremde Einträge).
        LanguageChoice(rawValue: defaults.string(forKey: SettingsKey.language) ?? "")?.apply()
        Task { @MainActor in Updater.shared.launchCheck() }
    }

    /// Schließen blendet nur aus – die App läuft mit Aufnahme weiter, bis sie über das Menü beendet wird.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Klick aufs Dock-Symbol holt das ausgeblendete Fenster zurück.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { Task { @MainActor in AppControl.showMainWindow() } }
        return true
    }
}
