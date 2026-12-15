import Foundation

/// Lädt einen ICY-Stream per URLSession, trennt Audio und Metadaten und verbindet sich
/// bei Abbrüchen mit exponentiellem Backoff neu. Alle Callbacks laufen auf einer seriellen Queue.
public final class ICYStreamClient: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case idle
        case connecting
        case streaming
        case reconnecting(in: Double)
        case failed(String)
    }

    /// Wird nach jedem (Neu-)Verbindungsaufbau mit dem `icy-name` des Streams aufgerufen.
    public var onConnected: ((String?) -> Void)?
    public var onAudio: ((Data) -> Void)?
    public var onMetadata: ((String) -> Void)?
    public var onStateChange: ((State) -> Void)?

    public let url: URL
    private let delegateQueue: OperationQueue
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var parser = ICYParser(metaInt: 0)
    private var shouldRun = false
    private var retryDelay: Double = 1
    /// Bei `http://` ohne eigenen Port zuerst verschlüsselt versuchen; klappt das nicht, bleibt es bei http.
    private var secureURL: URL?
    /// Hat die Adresse schon einmal funktioniert, wird bei Abbrüchen nicht mehr auf http gewechselt.
    private var gotResponse = false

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
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            if secureURL == nil { onStateChange?(.failed("HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1)")) }
            completionHandler(.cancel)
            return
        }
        parser = ICYParser(metaInt: Int(http.value(forHTTPHeaderField: "icy-metaint") ?? "") ?? 0)
        retryDelay = 1
        gotResponse = true
        onConnected?(http.value(forHTTPHeaderField: "icy-name"))
        onStateChange?(.streaming)
        completionHandler(.allow)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard dataTask === task else { return }
        for event in parser.feed(data) {
            switch event {
            case .audio(let audio): onAudio?(audio)
            case .metadata(let meta): onMetadata?(meta)
            }
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard task === self.task, shouldRun else { return }
        if secureURL != nil, !gotResponse {
            secureURL = nil
            connect()
            return
        }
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

/// Verbindet Stream → MP3-Framer → TimeShiftEngine. Läuft unabhängig von der Wiedergabe,
/// d. h. die App nimmt ab Start ständig auf und baut so Vorlauf auf.
public final class StationBufferer: @unchecked Sendable {
    public let engine: TimeShiftEngine
    public let client: ICYStreamClient
    private var parser = AudioFrameParser()
    private var lastTitle: String?

    public init(engine: TimeShiftEngine) {
        self.engine = engine
        client = ICYStreamClient(url: engine.profile.streamURL)
        // weak: Beim Senderwechsel kann der Bufferer verschwinden, während noch Callbacks anstehen.
        client.onConnected = { [weak self] icyName in
            guard let self else { return }
            parser.reset()
            lastTitle = nil
            if engine.profile.icyNameIsAd, let icyName { engine.addExactAdTitle(icyName) }
        }
        client.onAudio = { [weak self] data in
            guard let self else { return }
            engine.ingest(frames: parser.feed(data))
        }
        client.onMetadata = { [weak self] meta in
            guard let self, let title = ICYParser.streamTitle(in: meta), title != lastTitle else { return }
            lastTitle = title
            engine.ingest(title: title)
        }
    }

    public func start() { client.start() }
    public func stop() { client.stop() }
}
