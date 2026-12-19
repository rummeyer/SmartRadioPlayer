import ActivityKit
import Combine
import CryptoKit
import SmartRadioCore
import UIKit
import WidgetKit

/// Die App als Ganzes. Entsteht beim Start, auch wenn ein Widget sie nur im Hintergrund weckt und kein Fenster erscheint.
@MainActor
final class AppModel {
    static let shared = AppModel()

    let radio: RadioController
    let audio: AudioSupport
    private let surfaces: SystemSurfaces

    private init() {
        radio = RadioController()
        audio = AudioSupport(radio: radio)
        surfaces = SystemSurfaces(radio: radio)
        RadioCommand.handler = { [radio, audio, surfaces] command in
            switch command {
            case .play: audio.play()
            case .pause: radio.pause()
            case .next: radio.nextTrack()
            case .station(let id):
                guard let station = radio.stations.first(where: { $0.id == id }) else { break }
                if station.id != radio.station.id { radio.select(station) }
                if !radio.isPlaying { audio.play() }
            }
            await surfaces.commandRan()
        }
    }
}

/// Hält Widgets und Live-Aktivität auf dem Stand der Wiedergabe.
@MainActor
final class SystemSurfaces {
    private let radio: RadioController
    private var cancellables: Set<AnyCancellable> = []
    private var content: WidgetContent?
    private var loading: Set<String> = []
    private var failed: Set<String> = []

    private var activity: Activity<RadioActivity>?
    private var shown: RadioState?
    /// Vom Lockscreen gewischt: bleibt weg, bis die Wiedergabe neu beginnt.
    private var dismissed = false
    private var wasPlaying = false
    private var pausedSince: Date?
    /// Nur im Vordergrund oder während ein Knopf ausgeführt wird, darf eine Live-Aktivität beginnen.
    private var runsCommand = false
    private var lastChange: Task<Void, Never>?

    /// So lange bleibt die angehaltene Aktivität stehen.
    private static let pausedLimit: TimeInterval = 10 * 60

    init(radio: RadioController) {
        self.radio = radio
        // Reste vom letzten Mal, etwa wenn iOS die App beendet hat.
        for old in Activity<RadioActivity>.activities { change { await old.end(nil, dismissalPolicy: .immediate) } }
        radio.objectWillChange
            .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.update() } }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateActivity() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.update() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)
            .sink { [weak self] _ in self?.terminate() }
            .store(in: &cancellables)
        update()
    }

    /// Nach einem Knopfdruck von außen: sofort zeigen und kurz warten, bis die Wiedergabe läuft oder die App dafür Zeit bekommen hat.
    func commandRan() async {
        runsCommand = true
        dismissed = false
        update()
        for _ in 0..<12 where radio.isPlayingOrWaiting && !radio.isPlaying { try? await Task.sleep(for: .seconds(0.25)) }
        update()
        await lastChange?.value
        runsCommand = false
    }

    private func update() {
        updateWidgets()
        updateActivity()
    }

    // MARK: Inhalt

    private func currentState() -> RadioState? {
        guard radio.hasStation else { return nil }
        let now = radio.nowPlaying
        var state = RadioState(station: radio.station.name, title: now.title, subtitle: now.subtitle)
        state.isPlaying = radio.isPlayingOrWaiting
        state.isWaiting = state.isPlaying && !radio.isPlaying
        // Der Zähler des Puffers änderte sich jede Sekunde.
        if state.isWaiting { state.subtitle = String(localized: "Puffert …") }
        if !state.isPlaying, radio.isPreloading { state.subtitle = String(localized: "Angehalten") }
        if let progress = radio.songProgress {
            if radio.isPlaying {
                state.songStart = Date().addingTimeInterval(-progress.position)
                state.songEnd = state.songStart?.addingTimeInterval(progress.duration)
            } else {
                state.position = (progress.position / max(progress.duration, 1) * 100).rounded() / 100
            }
        }
        if radio.isPlaying { state.behind = radio.isLive ? 0 : Int(radio.displayedDelay) }
        state.sleepEnd = radio.sleepRemaining.map { Date().addingTimeInterval($0) }
        let heard = radio.snapshot.playTime ?? 0
        state.next = radio.upcomingTitles.first { $0.time > heard + 0.5 && !radio.willSkip($0) }.flatMap { radio.song(at: $0.time)?.title }
        state.canSkip = radio.nextTrackStart != nil
        state.logo = image(radio.station.artworkURL)
        state.cover = image(now.artworkURL) ?? state.logo
        return state
    }

    /// Favoriten zuerst.
    private var tiles: [StationProfile] {
        Array((radio.stations.filter(\.isFavorite) + radio.stations.filter { !$0.isFavorite }).prefix(8))
    }

    /// „Klassik Radio - Movie“ → „Movie“: Auf der Kachel ist nur Platz für wenige Zeichen, und den Rest zeigt das Logo.
    private static func short(_ name: String) -> String {
        guard name.count > 14, let dash = name.range(of: " - ", options: .backwards), dash.upperBound < name.endIndex else { return name }
        return String(name[dash.upperBound...])
    }

    /// Dateiname des Bildes, sobald es im gemeinsamen Ordner liegt; sonst wird es geladen.
    private func image(_ url: URL?) -> String? {
        guard let url, let folder = SharedImage.folder else { return nil }
        let name = SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() + ".png"
        let file = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: file.path) { return name }
        guard !loading.contains(name), !failed.contains(name) else { return nil }
        loading.insert(name)
        Task {
            defer { loading.remove(name) }
            guard let image = await ArtworkLoader.load(url), let data = Self.small(image).pngData() else {
                failed.insert(name)
                return
            }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            update()
        }
        return nil
    }

    private static func small(_ image: UIImage) -> UIImage {
        let scale = min(1, 300 / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    // MARK: Widgets

    private func updateWidgets() {
        var new = WidgetContent(state: currentState(), stationID: radio.hasStation ? radio.station.id : nil,
                                stations: tiles.map { WidgetStation(id: $0.id, name: Self.short($0.name), logo: image($0.artworkURL)) })
        // Was nur die Live-Aktivität zeigt, soll die Widgets nicht ständig neu laden.
        new.state?.songStart = nil
        new.state?.songEnd = nil
        new.state?.position = nil
        new.state?.behind = nil
        new.state?.next = nil
        new.state?.sleepEnd = nil
        guard new != content else { return }
        content = new
        new.save()
        WidgetCenter.shared.reloadAllTimelines()
        removeOldImages(keeping: Set(new.stations.compactMap(\.logo) + [new.state?.cover, new.state?.logo].compactMap { $0 }))
    }

    /// Alte Cover räumen; die letzten dürfen bleiben, die Live-Aktivität zeigt sie vielleicht noch.
    private func removeOldImages(keeping used: Set<String>) {
        guard let folder = SharedImage.folder,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]),
              files.count > 40 else { return }
        func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        for file in files.sorted(by: { date($0) > date($1) }).dropFirst(25) where !used.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: Live-Aktivität

    private var isEnabled: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.liveActivity) as? Bool ?? true
    }

    private func updateActivity() {
        let playing = radio.isPlayingOrWaiting
        if playing, !wasPlaying { dismissed = false }
        wasPlaying = playing
        pausedSince = playing ? nil : pausedSince ?? Date()
        if let activity, activity.activityState == .dismissed || activity.activityState == .ended {
            dismissed = activity.activityState == .dismissed
            self.activity = nil
            shown = nil
        }
        guard isEnabled, let state = currentState()?.steadied(by: shown) else { return end(.immediate) }
        guard playing else {
            if let pausedSince, Date().timeIntervalSince(pausedSince) > Self.pausedLimit {
                end(.immediate)
            } else if radio.isStreamingPaused, UIApplication.shared.applicationState == .background {
                // Gleich hält iOS die App an, dann könnte sie nichts mehr beenden.
                show(state)
                end(.after(Date().addingTimeInterval(Self.pausedLimit)))
            } else {
                show(state)
            }
            return
        }
        if activity == nil { start(state) } else { show(state) }
    }

    private func start(_ state: RadioState) {
        guard !dismissed, runsCommand || UIApplication.shared.applicationState == .active,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        // Eine schon beendete steht vielleicht noch auf dem Sperrbildschirm.
        for old in Activity<RadioActivity>.activities { change { await old.end(nil, dismissalPolicy: .immediate) } }
        activity = try? Activity.request(attributes: RadioActivity(), content: ActivityContent(state: state, staleDate: nil))
        shown = activity == nil ? nil : state
    }

    private func show(_ state: RadioState) {
        guard let activity, state != shown else { return }
        shown = state
        change { await activity.update(ActivityContent(state: state, staleDate: nil)) }
    }

    private func end(_ policy: ActivityUIDismissalPolicy) {
        guard let activity else { return }
        let last = shown.map { ActivityContent(state: $0, staleDate: nil) }
        self.activity = nil
        shown = nil
        change { await activity.end(last, dismissalPolicy: policy) }
    }

    /// Nacheinander, sonst überholte ein älterer Stand den neueren.
    private func change(_ work: @escaping @Sendable () async -> Void) {
        let before = lastChange
        lastChange = Task.detached {
            await before?.value
            await work()
        }
    }

    /// Die App wird beendet: Nichts spielt mehr, also darf auch nichts mehr danach aussehen.
    private func terminate() {
        if var last = content {
            last.state?.isPlaying = false
            last.state?.isWaiting = false
            last.state?.canSkip = false
            last.save()
            WidgetCenter.shared.reloadAllTimelines()
        }
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            for activity in Activity<RadioActivity>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }
}
