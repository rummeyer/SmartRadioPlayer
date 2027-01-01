import AVFoundation
import Combine
import SmartRadioCore
import UIKit

/// Alles, was ein Radio auf dem iPhone braucht: Audio-Session, Unterbrechungen und Weiterlaufen im Hintergrund.
/// Sperrbildschirm, Kontrollzentrum und Fernbedienung übernimmt `NowPlayingCenter`.
@MainActor
final class AudioSupport {
    private let radio: RadioController
    private var cancellables: Set<AnyCancellable> = []
    private var nowPlaying: NowPlayingCenter?
    private var sessionActive = false
    private var idleLimit = IdleStreamLimit(limit: 30)
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    /// Der Stream wurde vom Zeitlimit angehalten (nicht von Hand): beim Öffnen der App läuft er wieder an.
    private var stoppedByLimit = false
    /// Ein Anruf o. Ä. hat die Wiedergabe unterbrochen: Nur dann geht es danach von selbst weiter.
    private var resumeAfterInterruption = false

    init(radio: RadioController) {
        self.radio = radio
        configureSession()
        nowPlaying = NowPlayingCenter(radio: radio) { [weak self] in self?.play() }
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
        // Beim Öffnen läuft an, was das Zeitlimit angehalten hat; sonst stieße das pausiert nichts an.
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.update() }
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

    /// Pausiert im Hintergrund läuft der Stream nur noch kurz weiter (damit eine kleine Pause nichts kostet): 30 s.
    /// Länger gibt iOS auch als Hintergrundaufgabe nicht; endet sie früher, ruft es `stopIdling` auf.
    private func enforceIdleLimit() {
        let inBackground = UIApplication.shared.applicationState == .background
        if !radio.isStreamingPaused { stoppedByLimit = false }
        if stoppedByLimit, !inBackground {
            stoppedByLimit = false
            radio.resumeStreaming()
        }
        // Vor dem Start hält der Ton beim Puffern die App wach, bis genug da ist.
        let idle = inBackground && radio.hasStation && !radio.isPlaying && !radio.playsBufferSound && !radio.isStreamingPaused
        if idle { beginBackgroundTask() }
        if idleLimit.isExceeded(idle: idle) {
            stopIdling()
        } else if !idle {
            endBackgroundTask()
        }
    }

    /// Ein wartender Start beginnt beim nächsten Öffnen von vorn; sonst endet der Stream.
    private func stopIdling() {
        // Spielt sie inzwischen, ist nichts zu beenden.
        if !radio.isPlaying, !radio.playsBufferSound {
            if !radio.cancelWaitingLaunch() {
                radio.pause()
                radio.pauseStreaming()
            }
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

    /// Play vom Sperrbildschirm, aus einem Widget, von AirPods oder nach einem Anruf: vom Zeitlimit Angehaltenes läuft wieder an.
    func play() {
        if stoppedByLimit {
            stoppedByLimit = false
            radio.resumeStreaming()
        }
        activateSession()
        radio.play()
    }

    private func update() {
        enforceIdleLimit()
        // Bis der Start beginnt, bleibt das Display an.
        // Ohne Verbindung käme der Start nie, und das Display bliebe an.
        let staysOn = radio.isLaunchWaiting && radio.connection == .streaming
        if UIApplication.shared.isIdleTimerDisabled != staysOn { UIApplication.shared.isIdleTimerDisabled = staysOn }
        if radio.isPlayingOrWaiting { resumeAfterInterruption = false }
        if sessionActive != radio.isPlayingOrWaiting {
            sessionActive = radio.isPlayingOrWaiting
            if sessionActive { activateSession() }
        }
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
        nowPlaying?.republish()
    }
}
