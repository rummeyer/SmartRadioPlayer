import Combine
import MediaPlayer
import SmartRadioCore
import SwiftUI

#if os(macOS)
private typealias SystemImage = NSImage
#else
private typealias SystemImage = UIImage
#endif

/// Meldet dem System, was gerade läuft: für Sperrbildschirm, Kontrollzentrum, AirPlay-Geräte und die Watch.
/// Nimmt umgekehrt deren Befehle entgegen, auch die der Medientasten und der AirPods.
@MainActor
final class NowPlayingCenter {
    private struct Entry: Equatable {
        var title: String
        var artist: String
        var station: String
        var isPlaying: Bool
        var artworkURL: URL?
        var hasArtwork: Bool
        var duration: Double?
    }

    private let radio: RadioController
    private let play: () -> Void
    private var cancellable: AnyCancellable?
    private var published: Entry?
    /// Zuletzt gemeldete Position; von dort zählt das System selbst weiter.
    private var publishedPosition: (seconds: Double, date: Date)?
    private var artworkURL: URL?
    private var artwork: MPMediaItemArtwork?

    /// `play`: Wiedergabe beginnen, falls dafür mehr nötig ist als `RadioController.play` (Audio-Session auf dem iPhone).
    init(radio: RadioController, play: (() -> Void)? = nil) {
        self.radio = radio
        self.play = play ?? { radio.play() }
        setUpRemoteCommands()
        cancellable = radio.objectWillChange
            .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.update() } }
        update()
    }

    /// Alles noch einmal melden, auch wenn sich nichts geändert hat.
    func republish() {
        published = nil
        update()
    }

    private func update() {
        let commands = MPRemoteCommandCenter.shared()
        commands.nextTrackCommand.isEnabled = radio.nextTrackStart != nil
        commands.previousTrackCommand.isEnabled = radio.previousTrackStart != nil

        commands.changePlaybackPositionCommand.isEnabled = radio.songProgress != nil

        let center = MPNowPlayingInfoCenter.default()
        guard radio.hasStation else {
            if published != nil {
                published = nil
                center.nowPlayingInfo = nil
                center.playbackState = .stopped
            }
            return
        }
        let now = radio.nowPlaying
        let url = now.artworkURL ?? radio.station.artworkURL
        if url != artworkURL {
            artworkURL = url
            artwork = nil
            if let url { loadArtwork(url) }
        }
        let progress = radio.songProgress
        let entry = Entry(title: now.title, artist: now.subtitle, station: radio.station.name,
                          isPlaying: radio.isPlaying, artworkURL: url, hasArtwork: artwork != nil,
                          duration: progress?.duration)
        guard entry != published || hasJumped(to: progress?.position) else { return }
        published = entry
        publishedPosition = progress.map { ($0.position, Date()) }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: entry.title,
            MPMediaItemPropertyArtist: entry.artist,
            MPMediaItemPropertyAlbumTitle: entry.station,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyPlaybackRate: entry.isPlaying ? 1.0 : 0.0,
        ]
        // Nur vom Song, sonst leer: Als Livestream gemeldet stünde dort „Live“, und das stimmt beim Zeitversatz nicht.
        if let progress {
            info[MPMediaItemPropertyPlaybackDuration] = progress.duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = progress.position
        }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        center.nowPlayingInfo = info
        center.playbackState = entry.isPlaying ? .playing : .paused
    }

    /// Weicht die Position von dem ab, was das System inzwischen anzeigt?
    private func hasJumped(to position: Double?) -> Bool {
        guard let position, let last = publishedPosition else { return false }
        let shown = last.seconds + (published?.isPlaying == true ? Date().timeIntervalSince(last.date) : 0)
        return abs(position - shown) > 2
    }

    private func loadArtwork(_ url: URL) {
        Task {
            // Ein Funkloch beim Songwechsel soll nicht den ganzen Song ohne Cover lassen.
            for pause in [0.0, 3, 15] {
                try? await Task.sleep(for: .seconds(pause))
                guard url == artworkURL else { return }
                guard let (data, _) = try? await URLSession.shared.data(from: url), let image = SystemImage(data: data) else { continue }
                guard url == artworkURL else { return }
                artwork = Self.artwork(image)
                return update()
            }
        }
    }

    /// Das System fragt das Bild auf einem eigenen Thread ab, also nicht an den Hauptthread gebunden.
    private nonisolated static func artwork(_ image: SystemImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        center.pauseCommand.addTarget { [weak self] _ in self?.radio.pause(); return .success }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            if radio.pausesOnToggle { radio.pause() } else { play() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in self?.radio.nextTrack(); return .success }
        center.previousTrackCommand.addTarget { [weak self] _ in self?.radio.previousTrack(); return .success }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.radio.seekInSong(to: event.positionTime)
            return .success
        }
        // Sonst zeigt das iPhone die 30-Sekunden-Tasten anstelle von „Zurück“ und „Weiter“.
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
    }
}
