import AVFoundation
import Foundation
import Network

/// Kleiner HTTP-Server nur auf 127.0.0.1: liefert den bereits bereinigten MP3-Strom
/// (Werbung übersprungen bzw. stumm) wie ein Internetradio aus – in Echtzeit mit wenigen
/// Sekunden Vorlauf, damit der Wiedergabe-Cursor nicht davonläuft.
public final class LoopbackStreamServer: @unchecked Sendable {
    public typealias Source = (_ maxBytes: Int, _ maxPackets: Int) -> [MP3Frame]

    private let source: Source
    private let queue = DispatchQueue(label: "LoopbackStreamServer")
    private var listener: NWListener?
    private var connection: NWConnection?
    private var timer: DispatchSourceTimer?
    private var sendInFlight = false
    private var streaming = false
    private var startDate: Date?
    private var servedDuration = 0.0

    /// Sekunden, die der Client höchstens vor der Echtzeit bekommt.
    public var lead: Double = 3
    public var onLog: ((String) -> Void)?
    /// Wird aufgerufen, wenn eine Verbindung durch eine neue ersetzt wird (AVPlayer prüft oft erst
    /// mit einer Probe-Verbindung): so viele Sekunden waren schon ausgeliefert und müssen zurück.
    public var onDiscardedServe: ((Double) -> Void)?

    public init(source: @escaping Source) {
        self.source = source
    }

    /// Startet den Server und liefert den Port.
    public func start() throws -> UInt16 {
        if let port = listener?.port?.rawValue, port != 0 { return port }
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.acceptLocalOnly = true
        let l = try NWListener(using: params, on: .any)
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
                          userInfo: [NSLocalizedDescriptionKey: "Lokaler Audio-Server konnte nicht starten"])
        }
        return port
    }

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
        timer?.cancel()
        timer = nil
        connection?.cancel()
        connection = nil
        streaming = false
        sendInFlight = false
        startDate = nil
        servedDuration = 0
    }

    private func accept(_ c: NWConnection) {
        // Nur ein Client: ein neuer ersetzt den alten (z. B. nach Neuverbindung des Players).
        if connection != nil, servedDuration > 0 { onDiscardedServe?(servedDuration) }
        resetLocked()
        connection = c
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c else { return }
            if case .failed = state, c === self.connection { self.resetLocked() }
        }
        c.start(queue: queue)
        c.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            guard let self, c === self.connection else { return }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            self.onLog?("Lokaler Player verbunden: \(request.split(separator: "\r\n").first ?? "")")
            let header = "HTTP/1.1 200 OK\r\nContent-Type: audio/mpeg\r\nCache-Control: no-cache, no-store\r\n"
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
        let elapsed = startDate.map { Date().timeIntervalSince($0) } ?? 0
        guard servedDuration - elapsed < lead else { return }
        let frames = source(16384, 64)
        guard !frames.isEmpty else { return }
        if startDate == nil { startDate = Date() }
        var data = Data()
        for frame in frames { data.append(frame.data) }
        servedDuration += frames.reduce(0) { $0 + $1.duration }
        sendInFlight = true
        c.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.sendInFlight = false
            if error != nil, c === self.connection { self.resetLocked() }
        })
    }
}

/// Wiedergabe über AVPlayer – damit greift die AirPlay-Auswahl (AVRoutePickerView).
/// Der AVPlayer hört den bereinigten Strom vom LoopbackStreamServer.
public final class AVPlayerOutput: @unchecked Sendable {
    public let server: LoopbackStreamServer
    private let player = AVPlayer()
    private var port: UInt16 = 0

    public init(source: @escaping LoopbackStreamServer.Source) {
        server = LoopbackStreamServer(source: source)
        player.automaticallyWaitsToMinimizeStalling = true
    }

    public var isPlaying: Bool { player.timeControlStatus != .paused }

    public func start() throws {
        if port == 0 { port = try server.start() }
        _ = server.disconnect()
        // Neue URL je Start, damit nichts aus einem Cache kommt.
        let url = URL(string: "http://127.0.0.1:\(port)/stream/\(UUID().uuidString).mp3")!
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 2
        player.replaceCurrentItem(with: item)
        player.play()
    }

    /// Hält an und liefert, wie viele ausgelieferte Sekunden noch nicht zu hören waren –
    /// um die der Wiedergabe-Cursor zurückgesetzt werden muss, damit nichts verloren geht.
    @discardableResult
    public func interrupt() -> Double {
        let played = player.currentItem.map { CMTimeGetSeconds($0.currentTime()) } ?? 0
        player.pause()
        player.replaceCurrentItem(with: nil)
        let served = server.disconnect()
        return max(0, served - (played.isFinite ? played : 0))
    }

    public func stop() {
        _ = interrupt()
    }

    public func setVolume(_ value: Float) {
        player.volume = value
    }
}
