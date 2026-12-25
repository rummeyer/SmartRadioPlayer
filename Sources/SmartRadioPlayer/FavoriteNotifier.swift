import SmartRadioCore
import SwiftUI
import UserNotifications

/// Mitteilungen auf diesem Gerät, wenn ein Lieblingssong im Vorlauf liegt oder schon läuft. Ein Tipp darauf springt hin.
/// Ohne Ton, denn es läuft ja Musik.
@MainActor
final class FavoriteNotifier: NSObject, UNUserNotificationCenterDelegate {
    /// Sitzung und Anfang des Songs, auf dessen Mitteilung getippt wurde.
    var onOpen: ((UUID, Double) -> Void)?

    private struct Shown { let id: String; let session: UUID; let time: Double }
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

    func show(title: String, artist: String?, lead: Double, station: String, session: UUID, time: Double) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = artist ?? ""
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
        shown.append(Shown(id: id, session: session, time: time))
        Self.center?.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    /// Räumt Mitteilungen weg, deren Song vorbei ist oder deren Sender nicht mehr läuft.
    func removePassed(session: UUID, isOver: (Double) -> Bool) {
        let passed = shown.filter { $0.session != session || isOver($0.time) }
        guard !passed.isEmpty else { return }
        shown.removeAll { song in passed.contains { $0.id == song.id } }
        Self.center?.removeDeliveredNotifications(withIdentifiers: passed.map(\.id))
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
struct FavoriteNotificationToggle<Name: View>: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.openURL) private var openURL
    @State private var showsDenied = false
    @ViewBuilder let label: () -> Name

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
                Button("Einstellungen öffnen") { if let url = Self.systemSettings { openURL(url) } }
                Button("OK", role: .cancel) {}
            } message: {
                Text("Erlaube sie für Smart Radio in den Systemeinstellungen.")
            }
    }

    private func change(_ on: Bool) {
        radio.notifiesFavorites = on
        guard on else { return }
        Task {
            guard await !FavoriteNotifier.requestPermission() else { return }
            radio.notifiesFavorites = false
            showsDenied = true
        }
    }
}
