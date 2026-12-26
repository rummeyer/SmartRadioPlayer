import SmartRadioCore
import SwiftUI
import UserNotifications

/// Mitteilungen auf diesem Gerät, wenn ein Lieblingssong im Vorlauf liegt oder schon läuft. Ein Tipp darauf springt hin.
/// Ohne Ton, denn es läuft ja Musik.
@MainActor
final class FavoriteNotifier: NSObject, UNUserNotificationCenterDelegate {
    /// Sitzung und Anfang des Songs, auf dessen Mitteilung getippt wurde.
    var onOpen: ((UUID, Double) -> Void)?

    struct Shown { let id: String; let session: UUID; let time: Double; let whilePlaying: Bool }
    private var shown: [Shown] = []

    /// Ohne App-Paket (`swift run`) gibt es keine Mitteilungen, der Aufruf stürzte ab.
    private static var center: UNUserNotificationCenter? {
        Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil
    }

    override init() {
        super.init()
        Self.center?.delegate = self
        // Von einem früheren Start übrig: Deren Songs liegen nicht mehr im Puffer.
        Self.center?.removeAllDeliveredNotifications()
    }

    /// Fragt beim ersten Mal nach der Erlaubnis.
    static func requestPermission() async -> Bool {
        (try? await center?.requestAuthorization(options: [.alert])) ?? false
    }

    /// Warum Mitteilungen gerade nicht oder verspätet zu sehen sind; einen Fokus verrät das System nicht.
    enum Obstacle {
        case blocked, delayed

        var text: LocalizedStringKey {
            switch self {
            case .blocked: "Das System zeigt keine Mitteilungen dieser App."
            case .delayed: "Kommt erst mit der geplanten Übersicht."
            }
        }
    }

    static func obstacle() async -> Obstacle? {
        guard let settings = await center?.notificationSettings() else { return nil }
        // Noch nie gefragt, etwa nach dem Umzug auf ein neues Gerät: Der Schalter zog mit um, die Erlaubnis nicht.
        if settings.authorizationStatus == .notDetermined { return await requestPermission() ? nil : .blocked }
        if settings.authorizationStatus == .denied { return .blocked }
        if settings.alertSetting != .enabled, settings.lockScreenSetting != .enabled { return .blocked }
        return settings.scheduledDeliverySetting == .enabled ? .delayed : nil
    }

    /// Unter dem App-Symbol steht auf dem iPhone nur „Smart Radio“: Der volle Name wäre dort zu lang.
    private static let appName = "Smart Radio Player"

    /// Gleich nach dem Einschalten, damit man sieht, dass es klappt.
    static func showSample() {
        let content = UNMutableNotificationContent()
        content.title = appName
        content.subtitle = String(localized: "Mitteilungen sind an")
        content.body = String(localized: "So sagt dir die App, dass ein Lieblingssong kommt.")
        center?.add(UNNotificationRequest(identifier: "sample", content: content, trigger: nil))
    }

    func show(title: String, artist: String?, lead: Double, station: String, session: UUID, time: Double) {
        let content = UNMutableNotificationContent()
        content.title = Self.appName
        content.subtitle = [title, artist].compactMap { $0 }.joined(separator: " – ")
        let minutes = Int((lead / 60).rounded())
        content.body = if lead < 5 {
            String(localized: "Lieblingssong läuft jetzt auf \(station)")
        } else if minutes < 1 {
            String(localized: "Lieblingssong gleich auf \(station)")
        } else {
            String(localized: "Lieblingssong in etwa \(minutes) min auf \(station)")
        }
        content.userInfo = ["session": session.uuidString, "time": time]
        let id = UUID().uuidString
        shown.append(Shown(id: id, session: session, time: time, whilePlaying: lead <= 0))
        Self.center?.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    /// Räumt Mitteilungen weg, deren Song gespielt wurde oder nicht mehr im Puffer ist: Bis dahin lässt er sich mit einem Tipp spielen.
    func removeGone(isNeeded: (Shown) -> Bool) {
        let gone = shown.filter { !isNeeded($0) }
        guard !gone.isEmpty else { return }
        shown.removeAll { song in gone.contains { $0.id == song.id } }
        Self.center?.removeDeliveredNotifications(withIdentifiers: gone.map(\.id))
    }

    // Beide mit `completionHandler` statt `async`: Dort käme die Rückmeldung an iOS von einem Nebenthread, und die App
    // stürzte beim Tippen auf eine Mitteilung ab. iOS ruft sie auf dem Hauptthread auf.

    /// Auch zeigen, wenn die App gerade offen ist.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier, let time = info["time"] as? Double,
           let session = (info["session"] as? String).flatMap(UUID.init) {
            Task { @MainActor in onOpen?(session, time) }
        }
        completionHandler()
    }
}

/// Schalter für die Einstellungen; ohne Erlaubnis geht er wieder aus und sagt, wo man sie erteilt.
/// Lässt das System die Mitteilungen später nicht mehr durch, steht das darunter.
struct FavoriteNotificationToggle<Name: View>: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.openURL) private var openURL
    @State private var showsDenied = false
    @State private var obstacle: FavoriteNotifier.Obstacle?
    /// Die Frage nach der Erlaubnis ist gerade zu sehen.
    @State private var asking = false
    @ViewBuilder let label: () -> Name

    private static var becameActive: Notification.Name {
        #if os(macOS)
        NSApplication.didBecomeActiveNotification
        #else
        UIApplication.didBecomeActiveNotification
        #endif
    }

    private static var systemSettings: URL? {
        #if os(macOS)
        URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        #else
        URL(string: UIApplication.openNotificationSettingsURLString)
        #endif
    }

    var body: some View {
        Toggle(isOn: Binding(get: { radio.notifiesFavorites }, set: change), label: label)
            .alert("Mitteilungen sind nicht erlaubt", isPresented: $showsDenied) {
                Button("Einstellungen öffnen", action: openSystemSettings)
                Button("OK", role: .cancel) {}
            } message: {
                Text("Erlaube sie für Smart Radio in den Systemeinstellungen.")
            }
            .task(id: radio.notifiesFavorites) { await check() }
            .onReceive(NotificationCenter.default.publisher(for: Self.becameActive)) { _ in Task { await check() } }
        if radio.notifiesFavorites, let obstacle {
            VStack(alignment: .leading, spacing: 4) {
                Text(obstacle.text).foregroundStyle(.orange)
                Button("Einstellungen öffnen", action: openSystemSettings).buttonStyle(.borderless)
            }
            .font(.caption)
        }
    }

    private func openSystemSettings() { if let url = Self.systemSettings { openURL(url) } }

    private func check() async {
        guard !RadioController.isDemo, !asking else { return }
        obstacle = radio.notifiesFavorites ? await FavoriteNotifier.obstacle() : nil
    }

    private func change(_ on: Bool) {
        radio.notifiesFavorites = on
        guard on else { return }
        asking = true
        Task {
            let allowed = await FavoriteNotifier.requestPermission()
            asking = false
            if allowed {
                FavoriteNotifier.showSample()
                await check()
            } else {
                radio.notifiesFavorites = false
                showsDenied = true
            }
        }
    }
}
