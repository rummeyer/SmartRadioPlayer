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
    private let keeper = SilenceKeeper()
    private var artworkURL: URL?
    private var artwork: MPMediaItemArtwork?
    private var lastPlaying: Bool?
    private var lastRecording: Bool?
    private var idleLimit = IdleStreamLimit()
    /// Der Stream wurde vom Zeitlimit angehalten (nicht von Hand): beim Öffnen der App läuft er wieder an.
    private var stoppedByLimit = false

    init(radio: RadioController) {
        self.radio = radio
        configureSession(playing: radio.isPlaying)
        setUpRemoteCommands()
        radio.objectWillChange
            .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.update() } }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .sink { [weak self] note in self?.handleInterruption(note) }
            .store(in: &cancellables)
        update()
    }

    /// Spielt die App, gehört ihr der Ton. Pausiert sie, nimmt sie im Hintergrund noch bis zu fünf Minuten auf:
    /// Dafür läuft Stille im Mix mit anderen Apps, sonst würde iOS die App anhalten.
    private func configureSession(playing: Bool) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default,
                                 options: playing ? [] : [.mixWithOthers])
        try? session.setActive(true)
    }

    /// Pausiert im Hintergrund läuft der Stream höchstens fünf Minuten weiter; danach darf iOS die App anhalten.
    private func enforceIdleLimit() {
        let inBackground = UIApplication.shared.applicationState == .background
        if !radio.isStreamingPaused { stoppedByLimit = false }
        if stoppedByLimit, !inBackground {
            stoppedByLimit = false
            radio.resumeStreaming()
        }
        let idle = inBackground && radio.hasStation && !radio.isPlaying && !radio.isStreamingPaused
        if idleLimit.isExceeded(idle: idle) {
            radio.pauseStreaming()
            stoppedByLimit = true
        }
    }

    /// Play vom Sperrbildschirm, von AirPods oder nach einem Anruf: vom Zeitlimit Angehaltenes läuft wieder an.
    private func play() {
        if stoppedByLimit {
            stoppedByLimit = false
            radio.resumeStreaming()
        }
        radio.play()
    }

    private func update() {
        enforceIdleLimit()
        // Ohne Sender oder mit angehaltenem Stream gibt es nichts aufzunehmen: dann auch keine Stille im Hintergrund.
        let recording = radio.hasStation && !radio.isStreamingPaused
        if lastPlaying != radio.isPlaying || lastRecording != recording {
            lastPlaying = radio.isPlaying
            lastRecording = recording
            configureSession(playing: radio.isPlaying)
            if radio.isPlaying || !recording { keeper.stop() } else { keeper.start() }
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
            if radio.isPlayingOrWaiting { radio.pause() }
        } else if let opts = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
                  AVAudioSession.InterruptionOptions(rawValue: opts).contains(.shouldResume) {
            play()
        }
    }
}

/// Spielt lautlos weiter, solange das Radio pausiert ist und noch aufnimmt – sonst hielte iOS die App im Hintergrund an.
final class SilenceKeeper {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var running = false

    init() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0
    }

    func start() {
        guard !running else { return }
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100) else { return }
        buffer.frameLength = 44_100          // eine Sekunde Stille, endlos wiederholt
        do {
            try engine.start()
            player.scheduleBuffer(buffer, at: nil, options: .loops)
            player.play()
            running = true
        } catch {
            running = false
        }
    }

    func stop() {
        guard running else { return }
        player.stop()
        engine.stop()
        running = false
    }
}
