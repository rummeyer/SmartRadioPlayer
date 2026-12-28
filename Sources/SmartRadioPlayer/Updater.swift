import AppKit
import SmartRadioCore

/// Sucht auf GitHub nach einer neueren Version (über das Menü oder bei jedem Start),
/// lädt sie auf Wunsch, prüft die Signatur, setzt sie an die Stelle dieser App und startet neu.
/// Wie in macOS-RO; die Entscheidungen stehen in `SmartRadioCore.Updates`.
@MainActor
final class Updater: ObservableObject {
    static let shared = Updater()
    static let automaticKey = "checkForUpdatesAutomatically"

    @Published private(set) var busy = false

    static var current: AppVersion {
        AppVersion(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") ?? AppVersion("0")!
    }

    /// Bei jedem Start: still, außer es gibt ein Update.
    func launchCheck() {
        guard UserDefaults.standard.object(forKey: Self.automaticKey) as? Bool ?? true else { return }
        // Nur eine signierte App aus einem Bundle kann sich ersetzen (nicht `swift run`).
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        Task { await check(quietly: true) }
    }

    /// Über das Menü: sagt immer, was es gefunden hat.
    func check(quietly: Bool = false) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let update = try await Updates.check(current: Self.current)
            if let update {
                await offer(update)
            } else if !quietly {
                let alert = NSAlert()
                alert.messageText = String(localized: "Smart Radio Player ist aktuell.")
                alert.informativeText = String(localized: "Version \(Self.current.description) ist die neueste.")
                await activateAndRun(alert)
            }
        } catch {
            if !quietly { await fail(error) }
        }
    }

    private func offer(_ update: AvailableUpdate) async {
        let alert = NSAlert()
        alert.messageText = String(localized: "Smart Radio Player \(update.version.description) ist verfügbar.")
        alert.informativeText = String(localized: "Installiert ist \(Self.current.description). Jetzt installieren? Die App wird beendet und neu gestartet; der Puffer geht dabei verloren.")
        alert.addButton(withTitle: String(localized: "Installieren und neu starten"))
        alert.addButton(withTitle: String(localized: "Versionshinweise"))
        alert.addButton(withTitle: String(localized: "Später"))
        switch await activateAndRun(alert) {
        case .alertFirstButtonReturn: Task { await install(update) }
        case .alertSecondButtonReturn: NSWorkspace.shared.open(update.page)
        default: break
        }
    }

    private func install(_ update: AvailableUpdate) async {
        busy = true
        defer { busy = false }
        do {
            let running = Bundle.main.bundleURL
            let (app, folder) = try await Updates.download(update, like: running)
            _ = try Updates.startSwap(old: running, new: app, pid: ProcessInfo.processInfo.processIdentifier,
                                      cleanup: folder)
            AppControl.quit()
        } catch {
            await fail(error)
        }
    }

    private func fail(_ error: Error) async {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Das Update hat nicht geklappt.")
        alert.informativeText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Release-Seite öffnen"))
        if await activateAndRun(alert) == .alertSecondButtonReturn { NSWorkspace.shared.open(Updates.releasesPage) }
    }

    /// Die App kann im Hintergrund laufen (ohne Dock-Symbol): nach vorn holen, damit man den Dialog sieht.
    @discardableResult
    private func activateAndRun(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        // Nicht direkt aus der Aufgabe heraus: Solange der Dialog offen ist, kämen sonst alle anderen Aufgaben der App nicht dran.
        return await withCheckedContinuation { continuation in
            RunLoop.main.perform { continuation.resume(returning: MainActor.assumeIsolated { alert.runModal() }) }
        }
    }
}
