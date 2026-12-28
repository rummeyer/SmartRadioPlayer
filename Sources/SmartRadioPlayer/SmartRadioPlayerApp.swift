import AppKit
import SmartRadioCore
import SwiftUI

@main
struct SmartRadioPlayerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var radio: RadioController
    private let nowPlaying: NowPlayingCenter

    init() {
        // Tooltips nach gut einer halben Sekunde statt nach fast zwei: Die Knöpfe zeigen nur Symbole.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 600])
        // Nicht erst mit dem Fenster: Es kann beim Start ausgeblendet sein.
        let radio = RadioController()
        _radio = StateObject(wrappedValue: radio)
        nowPlaying = NowPlayingCenter(radio: radio)
    }

    var body: some Scene {
        Window("Smart Radio Player", id: "main") {
            ContentView()
                .modifier(StationSwitchQuestion())
                .environmentObject(radio)
                #if DEBUG
                .modifier(ScreenshotWindow())
                #endif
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
            PlaybackMenu(radio: radio)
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

    /// Schließen blendet nur aus – die App puffert weiter, bis sie über das Menü beendet wird.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Klick aufs Dock-Symbol holt das ausgeblendete Fenster zurück.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { Task { @MainActor in AppControl.showMainWindow() } }
        return true
    }
}

#if DEBUG
/// Für scripts/mac-screenshots.sh: `-screenshotSize 920x520` setzt die Fenstergröße, `-screenshotWindow mini|settings`
/// öffnet stattdessen den Mini-Player oder die Einstellungen.
private struct ScreenshotWindow: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    func body(content: Content) -> some View {
        content.task {
            try? await Task.sleep(for: .seconds(1))
            if let size = LaunchOption.value("screenshotSize")?.split(separator: "x").compactMap({ Double($0) }), size.count == 2,
               let window = MainWindowTracker.shared.window {
                window.setFrame(NSRect(x: 100, y: 200, width: size[0], height: size[1]), display: true)
                window.ignoresMouseEvents = true      // sonst zeigt das Bild Hinweise für den Mauszeiger, der zufällig dort steht
            }
            switch LaunchOption.value("screenshotWindow") {
            case "mini": MiniPlayer.show(openWindow)
            case "settings": openSettings(); MainWindowTracker.shared.window?.orderOut(nil)
            default: break
            }
        }
    }
}
#endif
