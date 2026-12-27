import Foundation

/// Zustand einer Verbindung zum Sender, gleich welches Format er liefert.
public enum StreamState: Equatable, Sendable {
    case idle
    case connecting
    case streaming
    case reconnecting(in: Double)
    case failed(String)
    /// Der Sender liefert ein Format, das die App nicht abspielen kann; ein neuer Versuch hilft nicht.
    case unsupported(String)
}

/// Was der Rest der App von einem Sender braucht: MP3- oder AAC-Daten (ADTS) am Stück und die Songtitel.
/// Wie sie ankommen – als durchgehender Stream oder in HLS-Abschnitten –, bleibt dahinter verborgen.
/// Alle Callbacks kommen nacheinander, nie gleichzeitig.
public protocol RadioStream: AnyObject, Sendable {
    /// Nach jedem (Neu-)Verbindungsaufbau, mit dem Namen, den der Sender mitschickt. Danach beginnt ein neuer Datenstrom.
    var onConnected: ((String?) -> Void)? { get set }
    /// Audio als MP3-Frames oder AAC mit ADTS-Kopf, so wie es ein durchgehender Stream liefert.
    var onAudio: ((Data) -> Void)? { get set }
    /// Titel, wie der Sender ihn meldet („Interpret - Titel“).
    var onTitle: ((String) -> Void)? { get set }
    var onStateChange: ((StreamState) -> Void)? { get set }

    func start()
    func stop()
}

/// Der Sender, wie die App ihn sieht. Beginnt mit einem gewöhnlichen Stream; stellt sich die Adresse als Liste heraus,
/// geht es mit der Adresse darin weiter (.m3u, .pls) oder mit HLS. So bleibt der bewährte Weg für MP3 und AAC unberührt,
/// und HLS kommt nur ins Spiel, wenn ein Sender es wirklich liefert.
public final class StationStream: RadioStream, @unchecked Sendable {
    public var onConnected: ((String?) -> Void)?
    public var onAudio: ((Data) -> Void)?
    public var onTitle: ((String) -> Void)?
    public var onStateChange: ((StreamState) -> Void)?
    /// Bei umgerechnetem Audio (Ogg, FLAC), jeweils vor `onAudio`: Name und bisherige Bytes des Originals.
    var onSource: ((StreamSource) -> Void)?

    public let url: URL
    private let lock = NSLock()
    private var current: RadioStream?
    private var running = false
    /// Listen, die auf Listen zeigen: Irgendwann ist Schluss.
    private static let maxRedirects = 4

    public init(url: URL) { self.url = url }

    public func start() {
        lock.withLock {
            guard !running else { return }
            running = true
        }
        open(url, redirects: 0)
    }

    public func stop() {
        let old = lock.withLock { () -> RadioStream? in
            running = false
            defer { current = nil }
            return current
        }
        old?.stop()
        if old == nil { onStateChange?(.idle) }
    }

    /// Bricht ab, weil die Daten kein unterstütztes Format sind.
    public func fail(_ format: String) {
        let old = lock.withLock { () -> RadioStream? in
            running = false
            defer { current = nil }
            return current
        }
        guard let old else { return }
        old.onStateChange = nil
        old.stop()
        onStateChange?(.unsupported(format))
    }

    private func open(_ address: URL, redirects: Int) {
        let source: RadioStream
        if HLSStreamClient.looksLikeHLS(address) {
            let client = HLSStreamClient(url: address)
            client.onPlaylist = { [weak self, weak client] playlist in
                guard let self, let client else { return }
                self.follow(playlist, from: client, at: address, redirects: redirects)
            }
            source = client
        } else {
            let client = ICYStreamClient(url: address)
            client.onPlaylist = { [weak self, weak client] playlist in
                guard let self, let client else { return }
                self.follow(playlist, from: client, at: address, redirects: redirects)
            }
            source = client
        }
        connect(source)
    }

    private func follow(_ playlist: StreamPlaylist, from client: RadioStream, at address: URL, redirects: Int) {
        guard lock.withLock({ running && current === client }) else { return }
        switch playlist {
        case .stream(let next) where redirects < Self.maxRedirects:
            open(next, redirects: redirects + 1)
        case .hls:
            connect(HLSStreamClient(url: address))
        default:
            fail(String(localized: "Liste ohne Stream"))
        }
    }

    /// Nur die aktuelle Quelle darf melden: Eine abgelöste kann noch Rückrufe in der Warteschlange haben.
    private func connect(_ source: RadioStream) {
        let isCurrent: () -> Bool = { [weak self, weak source] in
            guard let self, let source else { return false }
            return self.lock.withLock { self.running && self.current === source }
        }
        // Ogg und FLAC werden gleich hier zu AAC; je Verbindung neu, denn danach beginnt der Strom von vorn.
        let input = AudioInput()
        source.onConnected = { [weak self] name in
            input.reset()
            if isCurrent() { self?.onConnected?(name) }
        }
        source.onAudio = { [weak self] data in
            guard isCurrent(), let self else { return }
            let outputs = input.feed(data)
            if let source = input.source { onSource?(source) }
            for output in outputs {
                switch output {
                case .audio(let audio): onAudio?(audio)
                case .title(let title): onTitle?(title)
                case .unsupported(let format): fail(format)
                }
            }
        }
        source.onTitle = { [weak self] title in if isCurrent() { self?.onTitle?(title) } }
        source.onStateChange = { [weak self] state in if isCurrent() || state == .idle { self?.report(state) } }
        let old = lock.withLock { () -> RadioStream? in
            guard running else { return nil }
            defer { current = source }
            return current
        }
        if let old {
            old.onStateChange = nil
            old.stop()
        }
        guard lock.withLock({ current === source }) else { return }
        source.start()
    }

    /// Reicht MP3 und AAC unverändert durch; beginnt der Strom wie Ogg oder FLAC, geht er durch den `StreamTranscoder`.
    /// Läuft auf der Warteschlange der Quelle.
    private final class AudioInput: @unchecked Sendable {
        private var head: Data? = Data()
        private var transcoder: StreamTranscoder?

        var source: StreamSource? { transcoder.map { StreamSource(name: $0.formatName, sampleRate: $0.sampleRate, bytes: $0.audioBytes) } }

        func reset() {
            head = Data()
            transcoder = nil
        }

        func feed(_ data: Data) -> [StreamTranscoder.Output] {
            if let transcoder { return transcoder.feed(data) }
            guard var pending = head else { return [.audio(data)] }
            pending.append(data)
            guard pending.count >= 4 else {
                head = pending
                return []
            }
            head = nil
            guard let made = StreamTranscoder.make(for: pending) else { return [.audio(pending)] }
            transcoder = made
            return made.feed(pending)
        }
    }

    private func report(_ state: StreamState) {
        // Das „angehalten“ einer abgelösten Quelle gehört nicht zum Sender.
        if state == .idle, lock.withLock({ running }) { return }
        onStateChange?(state)
    }
}
