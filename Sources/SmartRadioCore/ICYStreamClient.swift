import Foundation

/// Lädt einen durchgehenden Stream (MP3 oder AAC, mit ICY-Titeln) per URLSession, trennt Audio und Titel und verbindet sich
/// bei Abbrüchen mit exponentiellem Backoff neu. Alle Callbacks laufen auf einer seriellen Queue.
/// Ist die Adresse statt eines Streams eine Liste (.m3u, .pls, HLS), meldet er das über `onPlaylist` und hört auf.
public final class ICYStreamClient: NSObject, URLSessionDataDelegate, RadioStream, @unchecked Sendable {
    public var onConnected: ((String?) -> Void)?
    public var onAudio: ((Data) -> Void)?
    public var onTitle: ((String) -> Void)?
    public var onStateChange: ((StreamState) -> Void)?
    /// Die Antwort war eine Liste statt Audio; danach ist der Client angehalten.
    public var onPlaylist: ((StreamPlaylist) -> Void)?

    public let url: URL
    private let delegateQueue: OperationQueue
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var parser = ICYParser(metaInt: 0)
    private var shouldRun = false
    private var retryDelay: Double = 1
    /// Beginn der laufenden Antwort. Hielt sie nur kurz, wächst der Abstand der Versuche weiter.
    private var connected: Date?
    private static let stableAfter = 5.0
    /// Es kam schon einmal Audio: Eine Webseite ist dann die Anmeldung eines WLANs, kein falsches Format.
    private var hasPlayed = false
    /// Bei `http://` ohne eigenen Port zuerst verschlüsselt versuchen; klappt das nicht, bleibt es bei http.
    private var secureURL: URL?
    /// Hat die Adresse schon einmal funktioniert, wird bei Abbrüchen nicht mehr auf http gewechselt.
    private var gotResponse = false
    /// Anfang der laufenden Antwort, solange offen ist, ob sie eine Liste ist; danach `nil`.
    private var head: Data? = Data()
    /// `icy-name` der laufenden Antwort; gemeldet wird er erst, wenn feststeht, dass Audio kommt.
    private var icyName: String?

    public init(url: URL) {
        self.url = url
        secureURL = Self.secureVariant(of: url)
        delegateQueue = OperationQueue()
        delegateQueue.maxConcurrentOperationCount = 1
        delegateQueue.name = "ICYStreamClient"
        super.init()
    }

    static func secureVariant(of url: URL) -> URL? {
        guard url.scheme?.lowercased() == "http", url.port == nil,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = "https"
        return parts.url
    }

    /// Unter https liegt bei manchen Sendern nur eine Webseite; der Strom läuft dann über http.
    static func isWebPage(_ response: HTTPURLResponse) -> Bool {
        response.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("text/html") == true
    }

    static func looksLikeWebPage(_ data: Data) -> Bool {
        let start = String(decoding: data.prefix(64), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return start.hasPrefix("<!doctype html") || start.hasPrefix("<html")
    }

    public func start() {
        delegateQueue.addOperation { [self] in
            guard !shouldRun else { return }
            shouldRun = true
            retryDelay = 1
            connect()
        }
    }

    public func stop() {
        delegateQueue.addOperation { [self] in
            shouldRun = false
            task?.cancel()
            task = nil
            session?.invalidateAndCancel()
            session = nil
            onStateChange?(.idle)
        }
    }

    private func connect() {
        if session == nil {
            let config = URLSessionConfiguration.default
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.timeoutIntervalForRequest = 20
            session = URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)
        }
        head = Data()
        var request = URLRequest(url: secureURL ?? url)
        if secureURL != nil { request.timeoutInterval = 8 }
        request.setValue("1", forHTTPHeaderField: "Icy-MetaData")
        request.setValue("SmartRadioPlayer/0.1 (macOS)", forHTTPHeaderField: "User-Agent")
        task = session?.dataTask(with: request)
        onStateChange?(.connecting)
        task?.resume()
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                           completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        // Nach stop() können noch Rückrufe der alten Verbindung anstehen.
        guard dataTask === self.task else {
            completionHandler(.cancel)
            return
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              secureURL == nil || !Self.isWebPage(http) else {
            if secureURL == nil { onStateChange?(.failed("HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1)")) }
            completionHandler(.cancel)
            return
        }
        parser = ICYParser(metaInt: Int(http.value(forHTTPHeaderField: "icy-metaint") ?? "") ?? 0)
        gotResponse = true
        connected = Date()
        icyName = http.value(forHTTPHeaderField: "icy-name")
        // Mit ICY-Metadaten ist es sicher ein Stream; sonst erst am Anfang der Daten prüfen, ob es eine Liste ist.
        head = http.value(forHTTPHeaderField: "icy-metaint") == nil ? Data() : nil
        if head == nil {
            announce()
            hasPlayed = true
        }
        completionHandler(.allow)
    }

    private func announce() {
        onConnected?(icyName)
        onStateChange?(.streaming)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard dataTask === task else { return }
        if var pending = head {
            pending.append(data)
            if hasPlayed, Self.looksLikeWebPage(pending) {
                head = nil
                dataTask.cancel()      // neuer Versuch wie nach einem Abbruch
                return
            }
            switch StreamPlaylist.read(pending, base: dataTask.currentRequest?.url ?? url, complete: false) {
            case .incomplete:
                head = pending
                return
            case .notPlaylist:
                head = nil
                announce()
                deliver(pending)
                hasPlayed = true
            case let found:
                foundPlaylist(found)
            }
            return
        }
        deliver(data)
    }

    private func deliver(_ data: Data) {
        for event in parser.feed(data) {
            switch event {
            case .audio(let audio): onAudio?(audio)
            case .metadata(let meta): if let title = ICYParser.streamTitle(in: meta) { onTitle?(title) }
            }
        }
    }

    private func foundPlaylist(_ playlist: StreamPlaylist) {
        shouldRun = false
        task?.cancel()
        task = nil
        session?.invalidateAndCancel()
        session = nil
        onPlaylist?(playlist)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard task === self.task, shouldRun else { return }
        // Eine kurze Liste ist hier schon ganz angekommen.
        if let pending = head, !pending.isEmpty {
            let found = StreamPlaylist.read(pending, base: task.currentRequest?.url ?? url, complete: true)
            if found != .notPlaylist && found != .incomplete { return foundPlaylist(found) }
        }
        if secureURL != nil, !gotResponse {
            secureURL = nil
            connect()
            return
        }
        if let connected, Date().timeIntervalSince(connected) >= Self.stableAfter { retryDelay = 1 }
        connected = nil
        let delay = retryDelay
        retryDelay = min(retryDelay * 2, 30)
        onStateChange?(.reconnecting(in: delay))
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.delegateQueue.addOperation {
                // Inzwischen angehalten und neu gestartet? Dann läuft schon eine andere Verbindung.
                guard self.shouldRun, self.task === task else { return }
                self.connect()
            }
        }
    }
}

/// Verbindet Stream → MP3-/AAC-Framer → TimeShiftEngine. Läuft unabhängig von der Wiedergabe,
/// d. h. die App nimmt ab Start ständig auf und baut so Vorlauf auf. Welches Format der Sender liefert,
/// versteckt `StationStream`.
public final class StationBufferer: @unchecked Sendable {
    public let engine: TimeShiftEngine
    public let stream: StationStream
    private var parser = AudioFrameParser()
    private var lastTitle: String?
    /// Seit der Verbindung empfangen, ohne dass ein einziger Frame darin war.
    private var bytesWithoutFrames = 0
    private var sawFrames = false
    private var meter = StreamFormatMeter()
    private var source: StreamSource?
    private let lock = NSLock()
    private var measuredFormat: StreamFormat?
    /// Format und Bitrate des Senders, sobald sie gemessen sind.
    public var streamFormat: StreamFormat? { lock.withLock { measuredFormat } }
    /// So viel Daten ohne MP3- oder AAC-Frame: Das ist ein anderes Format.
    static let unsupportedAfter = 64 * 1024

    public init(engine: TimeShiftEngine) {
        self.engine = engine
        stream = StationStream(url: engine.profile.streamURL)
        // weak: Beim Senderwechsel kann der Bufferer verschwinden, während noch Callbacks anstehen.
        stream.onConnected = { [weak self] icyName in
            guard let self else { return }
            parser.reset()
            lastTitle = nil
            bytesWithoutFrames = 0
            sawFrames = false
            source = nil
            meter.restart()
            if let icyName { engine.addExactAdTitle(icyName) }
        }
        stream.onSource = { [weak self] in self?.source = $0 }
        stream.onAudio = { [weak self] data in
            guard let self else { return }
            let frames = parser.feed(data)
            measure(frames)
            if !frames.isEmpty { sawFrames = true }
            if !sawFrames {
                bytesWithoutFrames += data.count
                if bytesWithoutFrames > Self.unsupportedAfter { stream.fail("") }
            }
            engine.ingest(frames: frames)
        }
        stream.onTitle = { [weak self] title in
            guard let self, title != lastTitle else { return }
            lastTitle = title
            engine.ingest(title: title)
        }
    }

    private func measure(_ frames: [AudioFrame]) {
        let known = meter.format
        meter.add(frames, source: source)
        if meter.format != known { lock.withLock { measuredFormat = meter.format } }
    }

    public func start() { stream.start() }
    public func stop() { stream.stop() }
}
