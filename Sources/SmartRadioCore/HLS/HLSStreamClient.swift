import Foundation

/// Spielt einen HLS-Sender wie einen durchgehenden Stream: lädt die Liste, holt die neuen Abschnitte nacheinander
/// und gibt deren Audio (MP3 oder AAC mit ADTS-Kopf) und Titel weiter. Bei Abbrüchen neuer Versuch mit
/// wachsendem Abstand; ein Format, das nicht geht (fMP4, verschlüsselt), meldet er einmal und hört auf.
public final class HLSStreamClient: RadioStream, @unchecked Sendable {
    public var onConnected: ((String?) -> Void)?
    public var onAudio: ((Data) -> Void)?
    public var onTitle: ((String) -> Void)?
    public var onStateChange: ((StreamState) -> Void)?

    /// Die Adresse endet nur auf .m3u8, ist aber eine gewöhnliche Liste mit diesem Stream; danach ist Schluss.
    var onPlaylist: ((StreamPlaylist) -> Void)?

    public let url: URL
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    /// Alle Rückrufe laufen hier nacheinander, auch das „angehalten“ von `stop()`.
    private let queue = DispatchQueue(label: "HLSStreamClient")
    private let session: URLSession

    /// So viele Abschnitte vor dem Live-Ende fängt er an: genug, dass ein langsamer Abschnitt nicht gleich eine Lücke reißt.
    static let startSegments = 3

    public init(url: URL) {
        self.url = url
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        session = URLSession(configuration: config)
    }

    deinit { session.invalidateAndCancel() }

    /// Schon an der Adresse erkennbar; sonst merkt es `ICYStreamClient` am Inhalt.
    public static func looksLikeHLS(_ url: URL) -> Bool { url.pathExtension.lowercased() == "m3u8" }

    public func start() {
        lock.withLock {
            guard task == nil else { return }
            task = Task.detached(priority: .userInitiated) { [weak self] in await self?.run() }
        }
    }

    public func stop() {
        let running = lock.withLock { () -> Task<Void, Never>? in
            defer { task = nil }
            return task
        }
        running?.cancel()
        queue.async { self.onStateChange?(.idle) }      // hält sich fest, bis das gemeldet ist
    }

    private func emit(_ body: @escaping () -> Void) {
        guard !Task.isCancelled else { return }
        queue.sync(execute: body)
    }

    /// Wie weit er ist; bleibt über einen Abbruch hinweg, sonst käme dasselbe noch einmal.
    private struct Position {
        var list: URL
        var next: Int?
        /// Dieser Abschnitt ließ sich schon einmal nicht laden.
        var failed: Int?
    }

    private struct PlainPlaylist: Error { let found: StreamPlaylist }

    private func run() async {
        var retry = 1.0
        var position: Position?
        while !Task.isCancelled {
            emit { self.onStateChange?(.connecting) }
            do {
                try await play(&position) { retry = 1 }
            } catch let plain as PlainPlaylist {
                emit { self.onPlaylist?(plain.found) }
                return
            } catch HLSSegmentReader.Failure.unsupported(let format) {
                emit { self.onStateChange?(.unsupported(format)) }
                return
            } catch {
                if Task.isCancelled { return }
                let delay = retry
                retry = min(retry * 2, 30)
                emit { self.onStateChange?(.reconnecting(in: delay)) }
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    /// Läuft, bis etwas schiefgeht. `progressed`: Es kam wieder Audio an.
    private func play(_ position: inout Position?, progressed: () -> Void) async throws {
        let mediaURL = try await chooseMedia(url)
        // Dieselbe Liste, auch wenn sie eine neue Kennung in der Adresse trägt.
        if position?.list.host != mediaURL.host || position?.list.path != mediaURL.path { position = Position(list: mediaURL) }
        var reader = HLSSegmentReader()
        var announced = false
        while !Task.isCancelled {
            guard case .media(let media) = try await playlist(mediaURL) else {
                throw URLError(.cannotParseResponse)
            }
            if media.encrypted { throw HLSSegmentReader.Failure.unsupported(String(localized: "HLS (verschlüsselt)")) }
            if media.fragmentedMP4 { throw HLSSegmentReader.Failure.unsupported("HLS (fMP4)") }
            let first = media.segments.first?.sequence ?? 0
            let start: Int
            if let next = position?.next, !media.isRestarted(expecting: next) {
                start = max(next, first)      // zu weit zurückgefallen: beim ältesten noch vorhandenen weitermachen
            } else {
                start = media.segments.suffix(Self.startSegments).first?.sequence ?? first
            }
            let fresh = media.segments.filter { $0.sequence >= start }
            position?.next = start
            for segment in fresh {
                try Task.checkCancellation()
                let data: Data
                do { data = try await load(segment.url).data } catch {
                    // Beim zweiten Mal weiter mit dem nächsten: Fehlt er auf dem Server, hinge der Sender sonst daran fest.
                    if position?.failed == segment.sequence { position?.next = segment.sequence &+ 1 }
                    position?.failed = segment.sequence
                    throw error
                }
                let output = try reader.read(data)
                if !announced {
                    announced = true
                    emit { self.onConnected?(nil); self.onStateChange?(.streaming) }
                }
                progressed()
                emit {
                    for event in output.events {
                        switch event {
                        case .audio(let data): self.onAudio?(data)
                        case .title(let title): self.onTitle?(title)
                        }
                    }
                }
                position?.next = segment.sequence &+ 1
            }
            if media.ended && fresh.isEmpty { throw URLError(.networkConnectionLost) }   // Liste ist zu Ende: neu laden
            // Neue Abschnitte kommen etwa im Takt ihrer Länge; ohne Neues früher nachsehen.
            let wait = fresh.isEmpty ? media.targetDuration / 2 : (media.segments.last?.duration ?? media.targetDuration)
            try await Task.sleep(for: .seconds(min(60, max(1, wait))))
        }
    }

    /// Aus einer Auswahl die Fassung nur mit Ton und der besten Qualität, sonst die kleinste.
    private func chooseMedia(_ url: URL, depth: Int = 0) async throws -> URL {
        guard case .master(let variants) = try await playlist(url) else { return url }
        let audio = variants.filter(\.isAudioOnly)
        guard depth < 3, let pick = audio.max(by: { $0.bandwidth < $1.bandwidth })
                ?? variants.min(by: { $0.bandwidth < $1.bandwidth }) else { throw URLError(.cannotParseResponse) }
        return try await chooseMedia(pick.url, depth: depth + 1)
    }

    private func load(_ url: URL) async throws -> (data: Data, url: URL) {
        var request = URLRequest(url: url)
        request.setValue("SmartRadioPlayer/0.1", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw URLError(.badServerResponse) }
        return (data, response.url ?? url)
    }

    /// Adressen darin gelten ab der Stelle, zu der der Sender weitergeleitet hat.
    private func playlist(_ url: URL) async throws -> HLSPlaylist {
        let (d, base) = try await load(url)
        guard let text = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) else {
            throw URLError(.cannotDecodeContentData)
        }
        if !text.contains("#EXT-X-") {
            let found = StreamPlaylist.read(d, base: base, complete: true)
            if case .stream = found { throw PlainPlaylist(found: found) }
        }
        return try HLSPlaylist.parse(text, base: base)
    }
}
