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
    private var cancellables: Set<AnyCancellable> = []

    private init() {
        radio = RadioController(inBackground: true)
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
            case .like(let like):
                if let song = radio.currentSong, radio.isFavorite(song) != like { radio.toggleFavorite(song) }
            }
            await surfaces.commandRan()
        }
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [radio] _ in radio.appOpened() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)
            .sink { [radio] _ in radio.forgetBuffer() }
            .store(in: &cancellables)
        // Siri kennt die Sender beim Namen.
        radio.$stations
            .map { $0.map { [$0.id, $0.name, $0.isFavorite ? "1" : ""] } }
            .removeDuplicates()
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { _ in SmartRadioShortcuts.updateAppShortcutParameters() }
            .store(in: &cancellables)
    }
}

/// Hält die Widgets auf dem Stand der Wiedergabe.
@MainActor
final class SystemSurfaces {
    private let radio: RadioController
    private var cancellables: Set<AnyCancellable> = []
    private var content: WidgetContent?
    private var loading: Set<String> = []
    private var failed: Set<String> = []

    init(radio: RadioController) {
        self.radio = radio
        radio.objectWillChange
            .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.update() } }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.failed.removeAll()        // vielleicht war nur das Netz weg
                self?.update()
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)
            .sink { [weak self] _ in self?.terminate() }
            .store(in: &cancellables)
        update()
    }

    /// Nach einem Knopfdruck von außen: sofort zeigen und kurz warten, bis die Wiedergabe läuft oder die App dafür Zeit bekommen hat.
    func commandRan() async {
        update()
        for _ in 0..<12 where radio.isPlayingOrWaiting && !radio.isPlaying { try? await Task.sleep(for: .seconds(0.25)) }
        update()
    }

    // MARK: Inhalt

    private func currentState() -> RadioState? {
        guard radio.hasStation else { return nil }
        let now = radio.nowPlaying
        var state = RadioState(station: radio.station.name, title: now.title, subtitle: now.subtitle)
        state.isPlaying = radio.isPlayingOrWaiting
        state.isWaiting = state.isPlaying && !radio.isPlaying || radio.isWaitingForMusic
        // Der Zähler des Puffers änderte sich jede Sekunde.
        if state.isWaiting { state.subtitle = String(localized: "Puffert …") }
        if !state.isPlaying, radio.isPreloading || radio.isFilling { state.subtitle = String(localized: "Angehalten") }
        state.canSkip = radio.nextTrackStart != nil
        state.liked = radio.currentSong.map(radio.isFavorite)
        state.logo = image(radio.station.artworkURL)
        state.cover = image(now.artworkURL) ?? state.logo
        return state
    }

    /// Favoriten zuerst.
    private var tiles: [StationProfile] {
        Array(radio.stations.favoritesFirst.prefix(8))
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

    private func update() {
        let new = WidgetContent(state: currentState(), stationID: radio.hasStation ? radio.station.id : nil,
                                stations: tiles.map { WidgetStation(id: $0.id, name: Self.short($0.name), logo: image($0.artworkURL)) })
        guard new != content else { return }
        content = new
        new.save()
        WidgetCenter.shared.reloadAllTimelines()
        if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
        removeOldImages(keeping: Set(new.stations.compactMap(\.logo) + [new.state?.cover, new.state?.logo].compactMap { $0 }))
    }

    /// Alte Cover räumen; die letzten dürfen bleiben, ein Widget zeigt sie vielleicht noch.
    private func removeOldImages(keeping used: Set<String>) {
        guard let folder = SharedImage.folder,
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]),
              files.count > 40 else { return }
        func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        for file in files.sorted(by: { date($0) > date($1) }).dropFirst(25) where !used.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Die App wird beendet: Nichts spielt mehr, also darf auch nichts mehr danach aussehen.
    private func terminate() {
        if var last = content {
            last.state?.isPlaying = false
            last.state?.isWaiting = false
            last.state?.canSkip = false
            last.state?.liked = nil      // nach dem Neustart wäre kein Song da, dem der Daumen gelten könnte
            last.save()
            WidgetCenter.shared.reloadAllTimelines()
            if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
        }
    }
}
