import SmartRadioCore
import SwiftUI
import UserNotifications

/// Mitteilungen auf diesem Gerät, wenn ein Lieblingssong im Vorlauf liegt oder schon läuft. Ein Tipp darauf springt hin.
/// Ohne Ton, denn es läuft ja Musik.
@MainActor
final class FavoriteNotifier: NSObject, UNUserNotificationCenterDelegate {
    /// Sitzung und Anfang des Songs, auf dessen Mitteilung getippt wurde.
    var onOpen: ((UUID, Double) -> Void)?

    struct Shown {
        let id: String; let session: UUID; let time: Double; let whilePlaying: Bool
        let song: String; let station: String
        fileprivate(set) var text: String
    }
    /// Wann der Song kommt: in so vielen Sekunden, oder er wurde übersprungen und liegt noch im Puffer.
    enum Arrival { case ahead(Double), buffered }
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
        let notice = Shown(id: UUID().uuidString, session: session, time: time, whilePlaying: lead <= 0,
                           song: [title, artist].compactMap { $0 }.joined(separator: " – "), station: station,
                           text: Self.text(.ahead(lead), station: station))
        shown.append(notice)
        Self.center?.add(Self.request(notice))
    }

    private static func text(_ arrival: Arrival, station: String) -> String {
        guard case .ahead(let lead) = arrival else { return String(localized: "Lieblingssong im Puffer von \(station)") }
        let minutes = Int((lead / 60).rounded())
        if lead < 5 { return String(localized: "Lieblingssong läuft jetzt auf \(station)") }
        if minutes < 1 { return String(localized: "Lieblingssong gleich auf \(station)") }
        return String(localized: "Lieblingssong in etwa \(minutes) min auf \(station)")
    }

    private static func request(_ notice: Shown) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = appName
        content.subtitle = notice.song
        content.body = notice.text
        content.userInfo = ["session": notice.session.uuidString, "time": notice.time]
        return UNNotificationRequest(identifier: notice.id, content: content, trigger: nil)
    }

    /// Schreibt die Zeit in den Mitteilungen fort, sobald sich der Text ändert (`nil`: bleibt, wie er ist).
    /// Dieselbe Kennung ersetzt die alte Mitteilung, „passiv“ heißt: ohne Banner, und das Display bleibt dunkel.
    func refresh(_ arrival: (Shown) -> Arrival?) {
        var changed: [Shown] = []
        for i in shown.indices {
            guard let new = arrival(shown[i]).map({ Self.text($0, station: shown[i].station) }), new != shown[i].text else { continue }
            shown[i].text = new
            changed.append(shown[i])
        }
        guard !changed.isEmpty, let center = Self.center else { return }
        Task {
            // Weggewischte sollen nicht wiederkommen.
            let visible: Set<String> = await withCheckedContinuation { done in
                center.getDeliveredNotifications { done.resume(returning: Set($0.map(\.request.identifier))) }
            }
            for notice in changed where visible.contains(notice.id) && shown.contains(where: { $0.id == notice.id }) {
                let request = Self.request(notice)
                let content = request.content.mutableCopy() as! UNMutableNotificationContent
                content.interruptionLevel = .passive
                try? await center.add(UNNotificationRequest(identifier: notice.id, content: content, trigger: nil))
            }
        }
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

    /// Auch zeigen, wenn die App gerade offen ist; eine fortgeschriebene Zeit ohne Banner.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(notification.request.content.interruptionLevel == .passive ? .list : [.banner, .list])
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
