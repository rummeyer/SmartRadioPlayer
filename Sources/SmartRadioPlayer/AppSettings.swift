import AppKit
import SwiftUI

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .system: "Automatisch"
        case .light: "Hell"
        case .dark: "Dunkel"
        }
    }

    func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

enum LanguageChoice: String, CaseIterable, Identifiable {
    case system, de, en
    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .system: "Systemsprache"
        case .de: "Deutsch"
        case .en: "English"
        }
    }

    /// Sprache, in der die App gerade tatsächlich läuft.
    static var running: String { Bundle.main.preferredLocalizations.first ?? "de" }

    /// Passt die laufende Sprache zur Auswahl? (Sonst ist ein Neustart nötig.)
    var matchesRunningLanguage: Bool {
        switch self {
        case .system:
            let system = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleLanguages"] as? [String]
                ?? Locale.preferredLanguages
            let wanted = Bundle.preferredLocalizations(from: Bundle.main.localizations, forPreferences: system).first
            return wanted == nil || wanted == Self.running
        case .de, .en:
            return Self.running == rawValue
        }
    }

    /// Sprache der App (wirkt auch auf die macOS-Menüs) – greift nach einem Neustart der App.
    func apply() {
        switch self {
        case .system: UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        case .de, .en: UserDefaults.standard.set([rawValue], forKey: "AppleLanguages")
        }
    }
}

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

enum SettingsKey {
    static let appearance = "appearance"
    static let language = "language"
    static let hideDockIcon = "hideDockIcon"
    static let playOnLaunch = "playOnLaunch"
    static let songLinkTarget = "songLinkTarget"
    static let audioOutput = "audioOutput"
    static let miniPlayerOnTop = "miniPlayerOnTop"
    static let detectSpeech = "detectSpeech"
}

@MainActor
enum AppControl {
    static func applyDockIcon(hidden: Bool) {
        NSApp.setActivationPolicy(hidden ? .accessory : .regular)
        if !hidden { NSApp.activate(ignoringOtherApps: true) }
    }

    /// Startet die App neu (z. B. nach einem Sprachwechsel).
    static func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open \"\(path)\""]
        try? task.run()
        NSApp.terminate(nil)
    }

    /// Zeigt das Hauptfenster wieder an (nach Ausblenden per Schließen-Knopf).
    static func showMainWindow() {
        if let window = MainWindowTracker.shared.window {
            window.makeKeyAndOrderFront(nil)
        } else {
            MainWindowTracker.shared.openWindow?()
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - Schließen = Ausblenden

/// Merkt sich das Hauptfenster und lenkt "Schließen" (roter Knopf, ⌘W) auf Ausblenden um.
/// So bleibt die App mit Aufnahme und Puffer aktiv; beendet wird nur über das Menü (⌘Q).
@MainActor
final class MainWindowTracker: NSObject, NSWindowDelegate {
    static let shared = MainWindowTracker()
    weak var window: NSWindow?
    var openWindow: (() -> Void)?
    private weak var originalDelegate: NSWindowDelegate?

    func attach(_ window: NSWindow) {
        guard self.window !== window || window.delegate !== self else { return }
        self.window = window
        if window.delegate !== self {
            originalDelegate = window.delegate
            window.delegate = self
        }
        window.isReleasedWhenClosed = false
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    // Alle übrigen Delegate-Aufrufe an SwiftUIs eigenen Delegate weiterreichen.
    override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (originalDelegate?.responds(to: aSelector) ?? false)
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if originalDelegate?.responds(to: aSelector) == true { return originalDelegate }
        return super.forwardingTarget(for: aSelector)
    }
}

/// Unsichtbare Hilfsansicht, die an das NSWindow der SwiftUI-Ansicht herankommt.
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { if let w = view.window { onWindow(w) } }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { if let w = nsView.window { onWindow(w) } }
    }
}
