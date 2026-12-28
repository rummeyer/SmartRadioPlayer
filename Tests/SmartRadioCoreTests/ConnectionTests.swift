import XCTest
@testable import SmartRadioCore

/// Verbindung zum Sender, gegen einen Server auf diesem Gerät.
final class ConnectionTests: XCTestCase {
    /// MP3-Frames mit 192 kbit/s, 44,1 kHz, Stereo.
    private static func mp3(_ frames: Int) -> Data {
        let header = AudioFrameHeader(0xFF, 0xFB, 0xB0, 0x00)!
        let frame = Data([0xFF, 0xFB, 0xB0, 0x00]) + Data(repeating: 0x55, count: header.frameLength - 4)
        return (0 ..< frames).reduce(into: Data()) { data, _ in data += frame }
    }

    private final class Listener {
        let names = Collected<String?>(), audio = Collected<Data>(), titles = Collected<String>(), states = Collected<StreamState>()
        var bytes: Data { audio.values.reduce(Data(), +) }

        init(_ stream: RadioStream) {
            stream.onConnected = { [names] in names.add($0) }
            stream.onAudio = { [audio] in audio.add($0) }
            stream.onTitle = { [titles] in titles.add($0) }
            stream.onStateChange = { [states] in states.add($0) }
        }
    }

    private func text(_ text: String) -> TestServer.Response { .init(body: Data(text.utf8)) }

    // MARK: Durchgehender Stream

    func testICYStreamSeparatesAudioAndTitle() throws {
        let audio = Self.mp3(4)
        let meta = Data("StreamTitle='Dunbar - Sea';".utf8)
        let blocks = (meta.count + 15) / 16
        let body = audio + Data([UInt8(blocks)]) + meta + Data(count: blocks * 16 - meta.count) + audio
        let server = try TestServer { _, _ in
            .init(headers: ["icy-metaint": "\(audio.count)", "icy-name": "Test FM"], body: body, staysOpen: true)
        }
        let stream = StationStream(url: server.url("/live"))
        let heard = Listener(stream)
        stream.start()
        stream.start()      // zweimal: Es bleibt bei einer Verbindung
        waitUntil("alles Audio") { heard.bytes.count == 2 * audio.count }
        XCTAssertEqual(heard.bytes, audio + audio)
        XCTAssertEqual(heard.titles.values, ["Dunbar - Sea"])
        XCTAssertEqual(heard.names.values, ["Test FM"])
        XCTAssertEqual(heard.states.values, [.connecting, .streaming])
        XCTAssertEqual(server.count("/live"), 1)
        stream.stop()
        waitUntil("angehalten") { heard.states.values.last == .idle }
    }

    func testReconnectsAfterErrorAndAfterTheStreamEnds() throws {
        let audio = Self.mp3(4)
        let server = try TestServer { _, count in
            count == 1 ? .init(status: 503) : .init(headers: ["icy-metaint": "0"], body: audio, staysOpen: count > 2)
        }
        let stream = StationStream(url: server.url("/live"))
        let heard = Listener(stream)
        stream.start()
        waitUntil("dritte Verbindung") { heard.names.values.count == 2 && heard.bytes.count == 2 * audio.count }
        XCTAssertEqual(heard.states.values, [.connecting, .failed("HTTP 503"), .reconnecting(in: 1), .connecting, .streaming,
                                             .reconnecting(in: 2), .connecting, .streaming])      // brach sofort wieder ab: länger warten
        stream.stop()
    }

    func testStopEndsTheRetries() throws {
        let server = try TestServer { _, _ in .init(status: 500) }
        let stream = StationStream(url: server.url("/live"))
        let heard = Listener(stream)
        stream.start()
        waitUntil("erster Fehler") { heard.states.values.contains(.reconnecting(in: 1)) }
        stream.stop()
        waitUntil("angehalten") { heard.states.values.last == .idle }
        RunLoop.current.run(until: Date().addingTimeInterval(1.3))
        XCTAssertEqual(server.count("/live"), 1)
    }

    func testOnlyPlainAddressesAreTriedEncrypted() {
        XCTAssertEqual(ICYStreamClient.secureVariant(of: URL(string: "http://radio.example/live?a=1")!)?.absoluteString,
                       "https://radio.example/live?a=1")
        XCTAssertNil(ICYStreamClient.secureVariant(of: URL(string: "http://radio.example:8000/live")!))
        XCTAssertNil(ICYStreamClient.secureVariant(of: URL(string: "https://radio.example/live")!))
    }

    // MARK: Listen

    func testFollowsAPlaylistToTheStream() throws {
        let audio = Self.mp3(4)
        let server = try TestServer { path, _ in
            path == "/list.m3u" ? .init(body: Data("#EXTM3U\n#EXTINF:-1,Test\n/live\n".utf8)) : .init(body: audio, staysOpen: true)
        }
        let stream = StationStream(url: server.url("/list.m3u"))
        let heard = Listener(stream)
        stream.start()
        waitUntil("Audio hinter der Liste") { heard.bytes == audio }
        XCTAssertEqual(server.count("/live"), 1)
        XCTAssertFalse(heard.states.values.contains(.idle))      // der Wechsel gehört nicht zum Sender
        stream.stop()
    }

    func testPlaylistsPointingAtEachOtherEnd() throws {
        let server = try TestServer { path, _ in .init(body: Data((path == "/a" ? "#EXTM3U\n/b\n" : "#EXTM3U\n/a\n").utf8)) }
        let stream = StationStream(url: server.url("/a"))
        let heard = Listener(stream)
        stream.start()
        waitUntil("aufgegeben") { heard.states.values.last == .unsupported("Liste ohne Stream") }
        XCTAssertEqual(server.count("/a") + server.count("/b"), 5)
        XCTAssertEqual(heard.names.values.count, 0)
    }

    // MARK: HLS

    func testHLSPlaysTheBestAudioAndOnlyNewSegments() throws {
        let audio = Self.mp3(2)
        let server = try TestServer { path, count in
            switch path {
            case "/radio":      // erst am Inhalt als HLS zu erkennen
                return .init(body: Data("""
                #EXTM3U
                #EXT-X-STREAM-INF:BANDWIDTH=64000,CODECS="mp4a.40.5"
                low.m3u8
                #EXT-X-STREAM-INF:BANDWIDTH=192000,CODECS="mp4a.40.2"
                high.m3u8
                #EXT-X-STREAM-INF:BANDWIDTH=900000,CODECS="avc1.4d401f,mp4a.40.2"
                video.m3u8
                """.utf8))
            case "/high.m3u8":
                // Der erste Abruf klärt nur, ob es noch eine Auswahl ist; danach kommt Abschnitt 5 dazu.
                let last = count > 2 ? 5 : 4
                let segments = (0 ... last).map { "#EXTINF:1,\n\($0).mp3\n" }.joined()
                return .init(body: Data("#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXT-X-MEDIA-SEQUENCE:0\n\(segments)".utf8))
            default:
                return .init(body: StreamFormatTests.id3(artist: "Band", title: path) + audio)
            }
        }
        let stream = StationStream(url: server.url("/radio"))
        let heard = Listener(stream)
        stream.start()
        waitUntil("neuer Abschnitt") { heard.titles.values.count == 4 }
        // Drei Abschnitte vor dem Live-Ende beginnen, danach nur das Neue.
        XCTAssertEqual(heard.titles.values, ["/2.mp3", "/3.mp3", "/4.mp3", "/5.mp3"].map { "Band - \($0)" })
        XCTAssertEqual(heard.bytes.count, 4 * audio.count)
        XCTAssertEqual(heard.names.values.count, 1)
        XCTAssertEqual(heard.states.values.last, .streaming)
        XCTAssertEqual(server.count("/low.m3u8") + server.count("/video.m3u8"), 0)
        stream.stop()
        waitUntil("angehalten") { heard.states.values.last == .idle }
    }

    func testHLSReportsWhatItCannotPlay() throws {
        let lists = ["/key.m3u8": ("#EXT-X-KEY:METHOD=AES-128,URI=\"k\"\n", "HLS (verschlüsselt)"),
                     "/mp4.m3u8": ("#EXT-X-MAP:URI=\"init.mp4\"\n", "HLS (fMP4)")]
        let server = try TestServer { path, _ in .init(body: Data("#EXTM3U\n#EXT-X-TARGETDURATION:1\n\(lists[path]!.0)#EXTINF:1,\na.ts\n".utf8)) }
        for (path, list) in lists {
            let stream = StationStream(url: server.url(path))
            let heard = Listener(stream)
            stream.start()
            waitUntil(list.1) { heard.states.values.last == .unsupported(list.1) }
            stream.stop()
        }
    }

    func testHLSTriesAgainAfterAnError() throws {
        let audio = Self.mp3(2)
        let server = try TestServer { path, count in
            if path == "/a.mp3" { return .init(body: audio) }
            return count == 1 ? .init(status: 404) : .init(body: Data("#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXTINF:1,\na.mp3\n".utf8))
        }
        let client = HLSStreamClient(url: server.url("/live.m3u8"))
        let heard = Listener(client)
        client.start()
        waitUntil("Audio nach dem Fehler") { heard.bytes == audio }
        XCTAssertEqual(heard.states.values, [.connecting, .reconnecting(in: 1), .connecting, .streaming])
        client.stop()
    }

    /// Ein Aussetzer: Es geht hinter dem zuletzt gehörten Abschnitt weiter. Einer, der auf dem Server fehlt, hält nicht auf.
    func testHLSRepeatsNothingAfterAnError() throws {
        let audio = Self.mp3(2)
        let server = try TestServer { [self] path, count in
            switch path {
            case "/live.m3u8": return count == 3 ? .init(status: 502) : list(from: 1, count: count < 3 ? 3 : 5)
            case "/4.mp3": return .init(status: 404)
            default: return .init(body: StreamFormatTests.id3(artist: "Band", title: path) + audio)
            }
        }
        let client = HLSStreamClient(url: server.url("/live.m3u8"))
        let heard = Listener(client)
        client.start()
        waitUntil("Abschnitt 5", timeout: 15) { heard.titles.values.last == "Band - /5.mp3" }
        XCTAssertEqual(heard.titles.values, [1, 2, 3, 5].map { "Band - /\($0).mp3" })
        client.stop()
    }

    func testPlainListEndingInM3U8IsFollowed() throws {
        let audio = Self.mp3(4)
        let server = try TestServer { path, _ in
            path == "/list.m3u8" ? .init(body: Data("#EXTM3U\n#EXTINF:-1,Test\n/live\n".utf8)) : .init(body: audio, staysOpen: true)
        }
        let stream = StationStream(url: server.url("/list.m3u8"))
        let heard = Listener(stream)
        stream.start()
        waitUntil("Audio hinter der Liste") { heard.bytes == audio }
        stream.stop()
    }

    /// Anmeldeseite eines WLANs beim Wiederverbinden: weiter versuchen, nicht als falsches Format aufgeben.
    func testLoginPageAfterTheStreamIsTriedAgain() throws {
        let audio = Self.mp3(4)
        let server = try TestServer { _, count in
            count == 2 ? .init(body: Data("<!DOCTYPE html><html>".utf8) + Data(repeating: 0x20, count: 100_000))
                : .init(body: audio, staysOpen: count > 2)
        }
        let bufferer = StationBufferer(engine: TimeShiftEngine(profile: StationProfile(id: "t", name: "T", streamURL: server.url("/live"))))
        let states = Collected<StreamState>()
        bufferer.stream.onStateChange = { states.add($0) }
        bufferer.start()
        waitUntil("dritte Verbindung") { server.count("/live") == 3 && states.values.last == .streaming }
        XCTAssertFalse(states.values.contains(.unsupported("")))
        bufferer.stop()
    }

    /// Kam eine Weile nichts, stand auch der Player: Danach darf der Server nicht mehr als seinen üblichen Vorsprung schicken.
    func testServerDoesNotCatchUpAfterAGap() throws {
        var parser = AudioFrameParser()
        let frames = parser.feed(Self.mp3(20)), started = Date()
        let server = LoopbackStreamServer { _, _ in
            let t = Date().timeIntervalSince(started)
            return t < 0.3 || t > 4 ? frames : []
        }
        let port = try server.start()
        let task = URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:\(port)/x")!)
        task.resume()
        RunLoop.current.run(until: started.addingTimeInterval(3.9))
        let before = server.served
        XCTAssertGreaterThan(before, 0)
        RunLoop.current.run(until: started.addingTimeInterval(5))
        XCTAssertGreaterThan(server.served - before, 2.5)
        XCTAssertLessThan(server.served, before + 4.8)       // 1 s Echtzeit, 3 s Vorsprung
        task.cancel()
        server.shutDown()
    }

    private func list(from first: Int, count: Int, folder: String = "") -> TestServer.Response {
        let segments = (first ..< first + count).map { "#EXTINF:1,\n\(folder)\($0).mp3\n" }.joined()
        return text("#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXT-X-MEDIA-SEQUENCE:\(first)\n\(segments)")
    }

    func testHLSContinuesAfterTheStationRestartsAndAfterFallingBehind() throws {
        let audio = Self.mp3(2)
        let server = try TestServer { [self] path, count in
            guard path == "/live.m3u8" else { return .init(body: StreamFormatTests.id3(artist: "Band", title: path) + audio) }
            switch count {
            case 1, 2: return list(from: 5000, count: 1)
            case 3: return list(from: 5002, count: 5)       // 5001 verpasst: alles noch Vorhandene, nicht nur die letzten drei
            default: return list(from: 0, count: 2)         // zählt wieder von vorn
            }
        }
        let client = HLSStreamClient(url: server.url("/live.m3u8"))
        let heard = Listener(client)
        client.start()
        waitUntil("nach dem Neustart") { heard.titles.values.count == 8 }
        XCTAssertEqual(heard.titles.values, [5000, 5002, 5003, 5004, 5005, 5006, 0, 1].map { "Band - /\($0).mp3" })
        client.stop()
    }

    func testHLSResolvesAddressesAfterARedirect() throws {
        let audio = Self.mp3(2)
        let server = try TestServer { [self] path, _ in
            switch path {
            case "/live.m3u8": return .init(status: 302, headers: ["Location": "/weit/weg/list.m3u8"])
            case "/weit/weg/list.m3u8": return list(from: 1, count: 1)
            case "/weit/weg/1.mp3": return .init(body: audio)
            default: return .init(status: 404)
            }
        }
        let client = HLSStreamClient(url: server.url("/live.m3u8"))
        let heard = Listener(client)
        client.start()
        waitUntil("Audio") { heard.bytes == audio }
        client.stop()
    }

    func testStoppedStreamsAreReleased() throws {
        let server = try TestServer { _, _ in .init(headers: ["icy-metaint": "0"], body: Self.mp3(4), staysOpen: true) }
        weak var released: StationStream?
        weak var source: AnyObject?
        try autoreleasepool {
            let stream = StationStream(url: server.url("/live"))
            let heard = Listener(stream)
            stream.start()
            waitUntil("verbunden") { !heard.bytes.isEmpty }
            released = stream
            source = Mirror(reflecting: stream).children.first { $0.label == "current" }
                .flatMap { Mirror(reflecting: $0.value).children.first?.value as AnyObject? }
            XCTAssertNotNil(source)
            stream.stop()
            waitUntil("angehalten") { heard.states.values.last == .idle }
        }
        waitUntil("freigegeben") { released == nil && source == nil }
    }

    func testWebPageInsteadOfAStream() throws {
        func page(_ type: String?) throws -> Bool {
            ICYStreamClient.isWebPage(try XCTUnwrap(HTTPURLResponse(url: URL(string: "https://example.com")!, statusCode: 200, httpVersion: nil,
                                                                   headerFields: type.map { ["Content-Type": $0] })))
        }
        XCTAssertTrue(try page("text/html; charset=utf-8"))
        XCTAssertFalse(try page("audio/mpeg"))
        XCTAssertFalse(try page(nil))
    }

    // MARK: Bis in den Puffer

    func testBuffererFillsTheBufferAndMeasuresTheFormat() throws {
        let audio = Self.mp3(400)
        let meta = Data("StreamTitle='Dunbar - Sea';".utf8) + Data(count: 5)
        let body = Data([UInt8(meta.count / 16)]) + meta
        let server = try TestServer { _, _ in
            .init(headers: ["icy-metaint": "\(audio.count)"], body: audio + body, staysOpen: true)
        }
        let engine = TimeShiftEngine(profile: StationProfile(id: "t", name: "Test", streamURL: server.url("/live")))
        let bufferer = StationBufferer(engine: engine)
        bufferer.start()
        waitUntil("Titel im Puffer") { !engine.snapshot().titleEvents.isEmpty }
        let seconds = 400 * 1152 / 44100.0
        XCTAssertEqual(engine.snapshot().bufferedDuration, seconds, accuracy: 0.1)
        XCTAssertEqual(engine.snapshot().titleEvents.first?.title, "Dunbar - Sea")
        XCTAssertEqual(bufferer.streamFormat?.name, "MP3")
        XCTAssertEqual(bufferer.streamFormat?.sampleRate, 44100)
        bufferer.stop()
    }

    func testBuffererGivesUpOnOtherFormats() throws {
        let server = try TestServer { _, _ in .init(body: Data(repeating: 0x20, count: StationBufferer.unsupportedAfter + 1000), staysOpen: true) }
        let engine = TimeShiftEngine(profile: StationProfile(id: "t", name: "Test", streamURL: server.url("/video")))
        let bufferer = StationBufferer(engine: engine)
        let states = Collected<StreamState>()
        bufferer.stream.onStateChange = { states.add($0) }
        bufferer.start()
        waitUntil("nicht unterstützt") { states.values.last == .unsupported("") }
        XCTAssertEqual(engine.snapshot().bufferedDuration, 0)
    }

    // MARK: Lokaler Server für den Player

    func testLoopbackServerKeepsItsLeadAndCountsWhatItServed() throws {
        let frame = AudioFrame(header: AudioFrameHeader(0xFF, 0xFB, 0xB0, 0x00)!, data: Self.mp3(1))
        let server = LoopbackStreamServer { _, _ in Array(repeating: frame, count: 20) }
        server.lead = 1
        let discarded = Collected<Double>()
        server.onDiscardedServe = { discarded.add($0) }
        let port = try server.start()
        XCTAssertEqual(try server.start(), port)
        let first = ICYStreamClient(url: URL(string: "http://127.0.0.1:\(port)/stream.mp3")!)
        let heard = Listener(first)
        first.start()
        waitUntil("Audio") { heard.bytes.count >= frame.data.count * 40 }
        XCTAssertEqual(heard.bytes.prefix(frame.data.count), frame.data)
        let served = server.served
        XCTAssertGreaterThanOrEqual(served, 1)
        XCTAssertLessThan(served, 3)      // nicht so schnell, wie die Leitung hergibt
        // Ein neuer Client ersetzt den alten und beginnt von vorn.
        let second = ICYStreamClient(url: URL(string: "http://127.0.0.1:\(port)/again.mp3")!)
        let again = Listener(second)
        second.start()
        waitUntil("zweiter Client") { !again.bytes.isEmpty }
        XCTAssertGreaterThanOrEqual(discarded.values.first ?? 0, served)
        first.stop()
        second.stop()
        XCTAssertGreaterThan(server.disconnect(), 0)
        XCTAssertEqual(server.served, 0)
        server.shutDown()
    }

    /// Kommt nichts mehr, liefert der Server Stille – aber erst, wenn der Player alles gespielt hat.
    func testLoopbackServerFillsGapsWithSilence() throws {
        let frame = AudioFrame(header: AudioFrameHeader(0xFF, 0xFB, 0xB0, 0x00)!, data: Self.mp3(1))
        let left = Collected<Int>()
        let server = LoopbackStreamServer { _, _ in
            guard left.values.isEmpty else { return [] }
            left.add(1)
            return Array(repeating: frame, count: 40)
        }
        let asked = Collected<Double>()
        server.silence = { seconds in
            asked.add(seconds)
            return Array(repeating: frame.silenced(), count: 77)
        }
        let client = ICYStreamClient(url: URL(string: "http://127.0.0.1:\(try server.start())/stream.mp3")!)
        let heard = Listener(client)
        client.start()
        waitUntil("Audio") { !heard.bytes.isEmpty }
        XCTAssertTrue(asked.values.isEmpty)
        waitUntil("Stille") { server.served > 3 }
        XCTAssertEqual(asked.values.first, 2)
        client.stop()
        server.shutDown()
    }

    /// Reißt die Verbindung ab, muss die App noch wissen, wie viel der Player nicht mehr gespielt hat.
    func testLoopbackServerRemembersWhatItServedAfterADrop() throws {
        let frame = AudioFrame(header: AudioFrameHeader(0xFF, 0xFB, 0xB0, 0x00)!, data: Self.mp3(1))
        let server = LoopbackStreamServer { _, _ in Array(repeating: frame, count: 20) }
        let client = ICYStreamClient(url: URL(string: "http://127.0.0.1:\(try server.start())/stream.mp3")!)
        let heard = Listener(client)
        client.start()
        waitUntil("Audio") { !heard.bytes.isEmpty }
        client.stop()
        waitUntil("Der Server merkt den Abbruch und sendet nichts mehr") {
            let served = server.served
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))
            return server.served == served
        }
        XCTAssertGreaterThan(server.disconnect(), 0)
        XCTAssertEqual(server.disconnect(), 0)
        server.shutDown()
    }
}
