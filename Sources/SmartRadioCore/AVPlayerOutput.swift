import AVFoundation
import Foundation
import Network

/// Kleiner HTTP-Server nur auf 127.0.0.1: liefert den bereits bereinigten MP3- oder AAC-Strom
/// (Werbung übersprungen bzw. stumm) wie ein Internetradio aus – in Echtzeit mit wenigen
/// Sekunden Vorlauf, damit der Wiedergabe-Cursor nicht davonläuft.
public final class LoopbackStreamServer: @unchecked Sendable {
    public typealias Source = (_ maxBytes: Int, _ maxPackets: Int) -> [AudioFrame]

    private let source: Source
    private let queue = DispatchQueue(label: "LoopbackStreamServer")
    private var listener: NWListener?
    private var connection: NWConnection?
    private var timer: DispatchSourceTimer?
    private var sendInFlight = false
    private var streaming = false
    /// Seit wann der Client in Echtzeit spielt (`systemUptime`).
    private var startTime: Double?
    private var servedDuration = 0.0
    private var gain: Float = 1
    private var codec = AudioCodec.mp3
    private var converts = false
    private var sample: [AudioFrame] = []
    private var mixer: StreamMixer?
    /// Fürs Überblenden und die Musik beim Nachpuffern muss auch MP3 umgerechnet werden: Einen MP3-Encoder hat das System nicht.
    private var mixes = false
    public func setMixes(_ value: Bool) { queue.async { self.mixes = value } }
    /// AAC umrechnen, damit sich die Lautstärke im Strom ändern lässt. Auf dem Mac immer (AirPlay), sonst nur für
    /// gleichmäßige Lautstärke. Gilt ab der nächsten Verbindung: Das Format darf mitten im Strom nicht wechseln.
    #if os(macOS)
    private let convertsAAC = true
    #else
    private var convertsAAC = false
    public func setConvertsAAC(_ value: Bool) { queue.async { self.convertsAAC = value } }
    #endif

    /// Sekunden, die der Client höchstens vor der Echtzeit bekommt.
    public var lead: Double = 3
    /// Wird aufgerufen, wenn eine Verbindung durch eine neue ersetzt wird (AVPlayer prüft oft erst
    /// mit einer Probe-Verbindung): so viele Sekunden waren schon ausgeliefert und müssen zurück.
    public var onDiscardedServe: ((Double) -> Void)?

    /// Liefert Stille für so viele Sekunden, wenn der Player nichts mehr hat und auch nichts nachkommt; siehe
    /// `TimeShiftEngine.silenceAtLiveEnd`.
    public var silence: ((Double) -> [AudioFrame])?

    public init(source: @escaping Source) {
        self.source = source
    }

    deinit {
        timer?.cancel()
        connection?.cancel()
        listener?.cancel()
    }

    /// Startet den Server und liefert den Port.
    public func start() throws -> UInt16 {
        if let port = listener?.port?.rawValue, port != 0 { return port }
        let params = NWParameters.tcp
        #if targetEnvironment(simulator)
        // Im Simulator kommt der Player über `requiredInterfaceType` je nach Netz des Macs nicht durch.
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let l = try NWListener(using: params)
        #else
        params.requiredInterfaceType = .loopback
        params.acceptLocalOnly = true
        let l = try NWListener(using: params, on: .any)
        #endif
        let ready = DispatchSemaphore(value: 0)
        l.stateUpdateHandler = { state in
            switch state {
            case .ready, .failed, .cancelled: ready.signal()
            default: break
            }
        }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.start(queue: queue)
        _ = ready.wait(timeout: .now() + 3)
        listener = l
        guard let port = l.port?.rawValue, port != 0 else {
            throw NSError(domain: "LoopbackStreamServer", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: String(localized: "Lokaler Audio-Server konnte nicht starten")])
        }
        return port
    }

    /// Beendet auch den Listener; der nächste Start öffnet einen neuen Port.
    public func shutDown() {
        disconnect()
        listener?.cancel()
        listener = nil
    }

    /// Lautstärke, die in den ausgelieferten Strom eingerechnet wird (1 = unverändert).
    public func setGain(_ value: Float) {
        queue.async { self.gain = value }
    }

    /// Format des Stroms für die nächste Verbindung. `sample`: Frames des Senders. Beginnt die Wiedergabe mit Stille,
    /// wäre daran nicht zu erkennen, dass er HE-AAC sendet. Liefert das Format, das ausgeliefert wird, und ob sich darin
    /// zwei Songs mischen lassen.
    public func setFormat(_ value: AudioCodec, sample: [AudioFrame]) -> (codec: AudioCodec, mixes: Bool) {
        queue.sync {
            let mixes = mixes && StreamMixer(sample: sample) != nil
            codec = mixes ? .aac : value
            converts = mixes || value == .aac && convertsAAC
            self.sample = sample
            return (codec, mixes)
        }
    }

    /// So viele Sekunden Audio hat der aktuelle Client bekommen.
    public var served: Double { queue.sync { servedDuration } }

    /// Trennt den aktuellen Client und liefert, wie viele Sekunden Audio an ihn ausgeliefert wurden.
    @discardableResult
    public func disconnect() -> Double {
        queue.sync {
            let served = servedDuration
            resetLocked()
            return served
        }
    }

    private func resetLocked() {
        closeLocked()
        servedDuration = 0
    }

    /// Verbindung abgerissen: `servedDuration` bleibt, damit `disconnect` noch weiß, was der Player nicht mehr gespielt hat.
    private func closeLocked() {
        timer?.cancel()
        timer = nil
        connection?.cancel()
        connection = nil
        streaming = false
        sendInFlight = false
        startTime = nil
        mixer = nil
    }

    private func accept(_ c: NWConnection) {
        // Nur ein Client: ein neuer ersetzt den alten (z. B. nach Neuverbindung des Players), auch wenn dessen Verbindung schon
        // zu ist. Was davon noch niemand gehört hat, muss zurück.
        if servedDuration > 0 { onDiscardedServe?(servedDuration) }
        resetLocked()
        connection = c
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c else { return }
            if case .failed = state, c === self.connection { self.closeLocked() }
        }
        c.start(queue: queue)
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] _, _, _, _ in
            guard let self, c === self.connection else { return }
            let header = "HTTP/1.1 200 OK\r\nContent-Type: \(self.codec.contentType)\r\nCache-Control: no-cache, no-store\r\n"
                + "Accept-Ranges: none\r\nConnection: close\r\n\r\n"
            c.send(content: Data(header.utf8), completion: .contentProcessed { _ in })
            self.streaming = true
            self.startTimer()
        }
    }

    private func startTimer() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: 0.05)
        t.setEventHandler { [weak self] in self?.pump() }
        t.resume()
        timer = t
    }

    private func pump() {
        guard streaming, let c = connection, !sendInFlight else { return }
        // Nicht `Date()`: Stellt jemand die Uhr zurück, stünde sonst die Wiedergabe.
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = startTime.map { now - $0 } ?? 0
        guard servedDuration - elapsed < lead else { return }
        var frames = source(16384, 64)
        // Erst wenn der Player alles gespielt hat: Kurze Aussetzer überbrückt er besser selbst.
        if frames.isEmpty, startTime != nil, elapsed >= servedDuration { frames = silence?(2) ?? [] }
        guard !frames.isEmpty else { return }
        // War nichts da, stand auch der Player: Das holt er nicht auf. Sonst käme beim nächsten Nachpuffern so viel Stille zu viel.
        if startTime == nil || elapsed > servedDuration { startTime = now - servedDuration }
        let data = encoded(frames)
        servedDuration += frames.reduce(0) { $0 + $1.duration }
        guard !data.isEmpty else { return }
        sendInFlight = true
        c.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.sendInFlight = false
            if error != nil, c === self.connection { self.closeLocked() }
        })
    }

    private func encoded(_ frames: [AudioFrame]) -> Data {
        if converts {
            if mixer == nil { mixer = StreamMixer(sample: sample.isEmpty ? frames : sample) }
            if let mixer { return mixer.process(frames, volume: gain) }
        }
        return frames.reduce(into: Data()) { $0.append($1.scaled(by: gain * $1.gain).data) }
    }
}

/// Wiedergabe über AVPlayer – damit greift die AirPlay-Auswahl (AVRoutePickerView).
/// Der AVPlayer hört den bereinigten Strom vom LoopbackStreamServer.
public final class AVPlayerOutput: @unchecked Sendable {
    public let server: LoopbackStreamServer
    private var player = AVPlayer()
    private var endObservers: [NSObjectProtocol] = []
    /// Der Strom endet nie von selbst: Ist das Item zu Ende, ist die Verbindung abgerissen.
    private var ended = false
    private var lastPlayed = 0.0
    /// Verbindet sich der Player mitten in der Wiedergabe neu, zählt der Server wieder von vorn, die Uhr des Players nicht.
    private let lock = NSLock()
    private var playedBefore = 0.0
    /// Neu verbunden: So viele ausgelieferte Sekunden hat niemand gehört, sie müssen zurück. Was schon zu hören war, nicht –
    /// sonst spränge die Wiedergabe um alles seit dem letzten Start zurück.
    public var onDiscarded: ((Double) -> Void)?
    private var port: UInt16 = 0
    private var volume: Float = 1
    #if os(macOS)
    private static let airPlayKey = "lastRouteAirPlay"
    private var routeTimer: Timer?
    private var routeChecks = 0
    /// Spielt der Ton über AirPlay? Gemerkt, damit der nächste Start gleich in der richtigen Lautstärke beginnt.
    public private(set) var isAirPlay = UserDefaults.standard.bool(forKey: airPlayKey)
    #else
    public let isAirPlay = false
    #endif

    public init(source: @escaping LoopbackStreamServer.Source) {
        server = LoopbackStreamServer(source: source)
        player.automaticallyWaitsToMinimizeStalling = true
        server.onDiscardedServe = { [weak self] served in
            guard let self else { return }
            let clock = clockSeconds
            let heard = lock.withLock { () -> Double in
                // Beim Neuverbinden meldet der Player evtl. 0: dann zählt die zuletzt gesehene Position.
                let heard = max(clock >= self.playedBefore ? clock - self.playedBefore : clock, self.lastPlayed)
                self.playedBefore = clock
                self.lastPlayed = 0
                return heard
            }
            onDiscarded?(max(0, served - heard))
        }
    }

    deinit { removeEndObservers() }

    public var isPlaying: Bool { player.timeControlStatus != .paused }

    /// Regelmäßig während der Wiedergabe aufrufen; wahr, wenn der Player nicht von selbst weiterspielen wird.
    /// Bloß angehalten (z. B. Kopfhörer abgezogen) zählt nicht: Sonst ginge es am Lautsprecher weiter.
    public func checkFailed() -> Bool {
        if ended || player.status == .failed || player.currentItem?.status == .failed { return true }
        let played = playedSeconds
        lock.withLock { lastPlayed = max(lastPlayed, played) }
        return false
    }

    /// Ausgeliefert, aber noch nicht zu hören: um so viel ist der Wiedergabe-Cursor voraus.
    public var unheard: Double { max(0, server.served - playedSeconds) }

    /// Gehört, seit sich der Player zuletzt verbunden hat.
    private var playedSeconds: Double {
        let clock = clockSeconds
        return lock.withLock { clock >= playedBefore ? clock - playedBefore : clock }
    }

    private var clockSeconds: Double {
        let seconds = player.currentItem?.currentTime().seconds ?? 0
        return seconds.isFinite ? seconds : 0
    }

    /// Verwirft Player und lokalen Server; `start` beginnt mit neuen. Liefert wie `interrupt()` die ungehörten Sekunden.
    public func rebuild() -> Double {
        let unheard = interrupt()
        server.shutDown()
        port = 0
        player = AVPlayer()
        player.automaticallyWaitsToMinimizeStalling = true
        applyVolume()
        ended = true      // bis `start` gelingt
        return unheard
    }

    private func observeEnd(of item: AVPlayerItem) {
        removeEndObservers()
        endObservers = [AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: item, queue: .main) { [weak self] _ in
                self?.ended = true
            }
        }
    }

    private func removeEndObservers() {
        endObservers.forEach(NotificationCenter.default.removeObserver)
        endObservers = []
    }

    /// Liefert, ob die Ausgabe zwei Songs mischen kann.
    public func start(codec: AudioCodec, sample: [AudioFrame]) throws -> Bool {
        if port == 0 { port = try server.start() }
        _ = server.disconnect()
        let (codec, mixes) = server.setFormat(codec, sample: sample)
        // Neue URL je Start, damit nichts aus einem Cache kommt.
        let url = URL(string: "http://127.0.0.1:\(port)/stream/\(UUID().uuidString).\(codec.fileExtension)")!
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 2
        ended = false
        lock.withLock { (playedBefore, lastPlayed) = (0, 0) }
        observeEnd(of: item)
        player.replaceCurrentItem(with: item)
        player.play()
        #if os(macOS)
        startRouteTimer()
        #endif
        return mixes
    }

    #if os(macOS)
    private func startRouteTimer() {
        routeChecks = 0
        guard routeTimer == nil else { return }
        routeTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.checkRoute() }
    }

    /// Erst umschalten, wenn die Wiedergabe läuft und drei Messungen in Folge dasselbe sagen:
    /// beim Start und beim Wechsel des Geräts ist die Ausgabe kurz aus.
    private func checkRoute() {
        guard player.timeControlStatus == .playing, player.currentTime().seconds > 0.5,
              let local = AirPlayRoute.isOutputLocal(), local == isAirPlay else {
            routeChecks = 0
            return
        }
        routeChecks += 1
        guard routeChecks >= 3 else { return }
        routeChecks = 0
        isAirPlay = !local
        UserDefaults.standard.set(isAirPlay, forKey: Self.airPlayKey)
        applyVolume()
    }
    #endif

    /// Hält an und liefert, wie viele ausgelieferte Sekunden noch nicht zu hören waren –
    /// um die der Wiedergabe-Cursor zurückgesetzt werden muss, damit nichts verloren geht.
    @discardableResult
    public func interrupt() -> Double {
        // Ein ausgefallener Player meldet evtl. 0: dann zählt die zuletzt gesehene Position.
        let clock = playedSeconds
        let played = lock.withLock { () -> Double in
            defer { lastPlayed = 0 }
            return max(clock, lastPlayed)
        }
        removeEndObservers()
        #if os(macOS)
        routeTimer?.invalidate()
        routeTimer = nil
        #endif
        player.pause()
        player.replaceCurrentItem(with: nil)
        let served = server.disconnect()
        return max(0, served - played)
    }

    public func stop() {
        _ = interrupt()
    }

    public func setVolume(_ value: Float) {
        volume = value
        applyVolume()
    }

    /// Lokal regelt der Player sofort. Bei AirPlay ignoriert macOS dessen Lautstärke: dann steckt sie im Strom.
    private func applyVolume() {
        player.volume = volume
        server.setGain(isAirPlay ? volume : 1)
    }
}
