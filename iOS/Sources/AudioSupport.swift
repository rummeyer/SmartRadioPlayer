import AVFoundation
import Combine
import MediaPlayer
import SmartRadioCore
import UIKit

/// Alles, was ein Radio auf dem iPhone braucht: Audio-Session, Sperrbildschirm und Kontrollzentrum,
/// Fernbedienung (AirPods, Auto) und Weiterlaufen im Hintergrund.
@MainActor
final class AudioSupport {
    private let radio: RadioController
    private var cancellables: Set<AnyCancellable> = []
    private var artworkURL: URL?
    private var artwork: MPMediaItemArtwork?
    private var sessionActive = false
    private var idleLimit = IdleStreamLimit(limit: 20)
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    /// Der Stream wurde vom Zeitlimit angehalten (nicht von Hand): beim Öffnen der App läuft er wieder an.
    private var stoppedByLimit = false
    /// Ein Anruf o. Ä. hat die Wiedergabe unterbrochen: Nur dann geht es danach von selbst weiter.
    private var resumeAfterInterruption = false

    init(radio: RadioController) {
        self.radio = radio
        configureSession()
        setUpRemoteCommands()
        radio.objectWillChange
            .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.update() } }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .sink { [weak self] note in self?.handleInterruption(note) }
            .store(in: &cancellables)
        // Diese beiden kommen nicht unbedingt auf dem Hauptthread.
        NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in self?.handleRouteChange(note) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.handleMediaServicesReset() }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.update() }
            .store(in: &cancellables)
        update()
    }

    private func configureSession() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    }

    /// Erst beim Abspielen gehört der Ton der App; bloßes Öffnen unterbricht keine andere.
    /// Schon beim Puffern aktivieren, damit die Wiedergabe auch im Hintergrund beginnen kann.
    private func activateSession() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    /// Pausiert im Hintergrund läuft der Stream nur noch kurz weiter (damit eine kleine Pause nichts kostet).
    /// Die Zeit dafür gibt iOS als Hintergrundaufgabe, höchstens etwa 30 s; danach hält es die App an.
    private func enforceIdleLimit() {
        let inBackground = UIApplication.shared.applicationState == .background
        if !radio.isStreamingPaused { stoppedByLimit = false }
        if stoppedByLimit, !inBackground {
            stoppedByLimit = false
            radio.resumeStreaming()
        }
        let idle = inBackground && radio.hasStation && !radio.isPlaying && !radio.isStreamingPaused
        if idle { beginBackgroundTask() }
        if idleLimit.isExceeded(idle: idle) {
            stopIdling()
        } else if !idle {
            endBackgroundTask()
        }
    }

    /// Wartet die Wiedergabe noch auf den Puffer, beginnt sie jetzt; sonst endet der Stream.
    private func stopIdling() {
        // Spielt sie inzwischen, ist nichts zu beenden.
        if !radio.isPlaying, !(radio.isPlayingOrWaiting && radio.playWithoutWaiting()) {
            radio.pause()
            radio.pauseStreaming()
            stoppedByLimit = true
        }
        endBackgroundTask()
    }

    private func beginBackgroundTask() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.stopIdling() }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// Play vom Sperrbildschirm, von AirPods oder nach einem Anruf: vom Zeitlimit Angehaltenes läuft wieder an.
    private func play() {
        if stoppedByLimit {
            stoppedByLimit = false
            radio.resumeStreaming()
        }
        activateSession()
        radio.play()
    }

    private func update() {
        enforceIdleLimit()
        if radio.isPlayingOrWaiting { resumeAfterInterruption = false }
        if sessionActive != radio.isPlayingOrWaiting {
            sessionActive = radio.isPlayingOrWaiting
            if sessionActive { activateSession() }
        }
        let now = radio.nowPlaying
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: now.title,
            MPMediaItemPropertyArtist: now.subtitle,
            MPMediaItemPropertyAlbumTitle: radio.station.name,
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: radio.isPlaying ? 1.0 : 0.0,
        ]
        let url = now.artworkURL ?? radio.station.artworkURL
        if url != artworkURL {
            artworkURL = url
            artwork = nil
            if let url { loadArtwork(url) }
        }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = radio.isPlaying ? .playing : .paused
        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = radio.nextTrackStart != nil
        center.previousTrackCommand.isEnabled = radio.previousTrackStart != nil
    }

    private func loadArtwork(_ url: URL) {
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let image = UIImage(data: data), url == artworkURL else { return }
            artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            update()
        }
    }

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        center.pauseCommand.addTarget { [weak self] _ in self?.radio.pause(); return .success }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            if radio.isPlayingOrWaiting { radio.pause() } else { play() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in self?.radio.nextTrack(); return .success }
        center.previousTrackCommand.addTarget { [weak self] _ in self?.radio.previousTrack(); return .success }
        center.skipForwardCommand.preferredIntervals = [30]
        center.skipBackwardCommand.preferredIntervals = [30]
        center.skipForwardCommand.addTarget { [weak self] _ in self?.radio.seek(30); return .success }
        center.skipBackwardCommand.addTarget { [weak self] _ in self?.radio.seek(-30); return .success }
    }

    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            guard radio.isPlayingOrWaiting else { return }
            radio.pause()
            // Kopfhörer weg: angehalten bleiben, nicht am Lautsprecher weiterspielen.
            let reason = note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt
            resumeAfterInterruption = reason != AVAudioSession.InterruptionReason.routeDisconnected.rawValue
        } else {
            let resume = resumeAfterInterruption && !radio.isPlayingOrWaiting
            resumeAfterInterruption = false
            if resume, let opts = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
               AVAudioSession.InterruptionOptions(rawValue: opts).contains(.shouldResume) {
                play()
            }
        }
    }

    /// Kopfhörer abgezogen oder AirPods getrennt: iOS hält den Player an, die App muss es auch tun.
    private func handleRouteChange(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable,
              radio.isPlayingOrWaiting else { return }
        radio.pause()
    }

    /// iOS hat seinen Audiodienst neu gestartet: Session und Player sind unbrauchbar und müssen neu entstehen.
    private func handleMediaServicesReset() {
        configureSession()
        if radio.isPlayingOrWaiting { activateSession() }
        radio.rebuildPlayer()
    }
}
