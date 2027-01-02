import AVFoundation
import XCTest
@testable import SmartRadioCore

/// Beispielsender für die Tests.
private let klassikRadio = StationProfile(
    id: "klassikradio-live",
    name: "Klassik Radio - Live",
    streamURL: URL(string: "https://stream.klassikradio.de/live/mp3-192/www.klassikradio.de/")!
)

/// MPEG-1 Layer III, 192 kbit/s, 44,1 kHz, Stereo
private let header192: [UInt8] = [0xFF, 0xFB, 0xB0, 0x00]

/// Frame mit Nutzdaten ≠ 0, damit sich Stummschaltung nachweisen lässt.
private func loudFrame() -> AudioFrame {
    let h = AudioFrameHeader(header192[0], header192[1], header192[2], header192[3])!
    var bytes = [UInt8](repeating: 0x55, count: h.frameLength)
    bytes[0..<4] = header192[0..<4]
    return AudioFrame(header: h, data: Data(bytes))
}

final class ICYParserTests: XCTestCase {
    func testSplitsAudioAndMetadataEvenByteByByte() {
        var meta = Data("StreamTitle='A - B';".utf8)
        meta.append(Data(repeating: 0, count: 32 - meta.count))
        var stream = Data([1, 2, 3, 4])
        stream.append(2)
        stream.append(meta)
        stream.append(contentsOf: [5, 6, 7, 8])
        stream.append(0)
        stream.append(contentsOf: [9, 10])

        var parser = ICYParser(metaInt: 4)
        var events: [ICYParser.Event] = []
        for byte in stream { events += parser.feed(Data([byte])) }

        let audio = events.reduce(into: Data()) { acc, e in if case .audio(let d) = e { acc.append(d) } }
        let metas = events.compactMap { e -> String? in if case .metadata(let m) = e { return m } else { return nil } }
        XCTAssertEqual(audio, Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]))
        XCTAssertEqual(metas, ["StreamTitle='A - B';"])
    }

    func testStreamTitleExtraction() {
        XCTAssertEqual(ICYParser.streamTitle(in: "StreamTitle='Mozart - Sinfonie Nr.41';StreamUrl='';"),
                       "Mozart - Sinfonie Nr.41")
        XCTAssertEqual(ICYParser.streamTitle(in: "StreamTitle='Rock 'n' Roll';"), "Rock 'n' Roll")
        XCTAssertNil(ICYParser.streamTitle(in: "foo"))
    }

    func testWindowsTitleKeepsItsApostrophe() {
        var parser = ICYParser(metaInt: 1)
        let text = Data("StreamTitle='Don".utf8) + [0x92] + Data("t Stop';".utf8)
        let events = parser.feed(Data([0, 2]) + text + Data(count: 32 - text.count))
        guard case .metadata(let meta)? = events.last else { return XCTFail("kein Titel") }
        XCTAssertEqual(ICYParser.streamTitle(in: meta), "Don’t Stop")
    }
}

final class MP3Tests: XCTestCase {
    func testHeader() throws {
        let h = try XCTUnwrap(AudioFrameHeader(0xFF, 0xFB, 0xB0, 0x00))
        XCTAssertEqual(h.frameLength, 626)
        XCTAssertEqual(h.sampleRate, 44100)
        XCTAssertEqual(h.channels, 2)
        XCTAssertEqual(h.duration, 1152.0 / 44100, accuracy: 1e-12)
        XCTAssertEqual(AudioFrameHeader(0xFF, 0xFB, 0xB2, 0x00)?.frameLength, 627)   // Padding
        XCTAssertNil(AudioFrameHeader(0xFF, 0xFB, 0xF0, 0x00))                      // ungültige Bitrate
    }

    func testParserResyncsAndHandlesChunkBoundaries() {
        let frame = loudFrame()
        var stream = Data([0x00, 0x12, 0xFF, 0x00])         // Müll vor dem ersten Sync
        for _ in 0..<5 { stream.append(frame.data) }
        var parser = AudioFrameParser()
        var frames: [AudioFrame] = []
        var i = 0
        while i < stream.count {
            let end = min(i + 100, stream.count)
            frames += parser.feed(stream.subdata(in: i..<end))
            i = end
        }
        XCTAssertEqual(frames.count, 4)                       // letzter Frame wartet auf den nächsten Sync
        XCTAssertTrue(frames.allSatisfy { $0.data == frame.data })
    }

    func testScalingLowersOnlyGlobalGain() {
        // Seiteninformation ab Byte 4: global_gain des ersten Granulats bei Bit 20 + 21.
        func gains(_ f: AudioFrame, start: Int) -> [Int] {
            let bits = f.data.flatMap { b in (0..<8).map { Int(b >> (7 - $0)) & 1 } }
            return (0..<4).map { i in bits[(start * 8 + 41 + i * 59)...].prefix(8).reduce(0) { $0 * 2 + $1 } }
        }
        let frame = loudFrame()
        let half = frame.scaled(by: 0.5)                      // −6 dB = 4 Schritte
        XCTAssertEqual(gains(half, start: 4), gains(frame, start: 4).map { $0 - 4 })
        XCTAssertEqual(half.data.count, frame.data.count)
        XCTAssertEqual(half.data.dropFirst(36), frame.data.dropFirst(36))
        XCTAssertEqual(frame.scaled(by: 1).data, frame.data)
        XCTAssertEqual(frame.scaled(by: 0).data, frame.silenced().data)

        var bytes = [UInt8](frame.data)                       // mit CRC: Seiteninformation erst ab Byte 6
        bytes[1] = 0xFA
        let crcFrame = AudioFrame(header: frame.header, data: Data(bytes))
        let scaled = crcFrame.scaled(by: 0.5)
        XCTAssertEqual(gains(scaled, start: 6), gains(crcFrame, start: 6).map { $0 - 4 })
        let b = [UInt8](scaled.data)
        XCTAssertEqual(UInt16(b[4]) << 8 | UInt16(b[5]), AudioFrame.crc16(b[2..<4] + b[6..<38]))
    }

    func testSilencedFrameKeepsLength() {
        let s = loudFrame().silenced()
        XCTAssertEqual(s.data.count, 626)
        XCTAssertTrue(s.data.dropFirst(4).allSatisfy { $0 == 0 })
    }
}

final class AACTests: XCTestCase {
    /// ADTS-Frame (44,1 kHz, stereo) mit `count` Bytes Nutzdaten.
    private func frame(_ count: Int) -> [UInt8] {
        AudioFrame.adtsHeader(sampleRate: 44100, channels: 2, payload: count) + [UInt8](repeating: 0x55, count: count)
    }

    func testParserReadsVariableLengthFrames() {
        var stream = Data([0x00, 0xFF, 0xF1])                 // Müll mit falschem Sync
        for n in [300, 250, 2000, 9] { stream.append(contentsOf: frame(n)) }
        var parser = AudioFrameParser()
        var frames: [AudioFrame] = []
        for i in stream.indices { frames += parser.feed(stream.subdata(in: i..<i + 1)) }
        XCTAssertEqual(frames.map(\.data.count), [307, 257, 2007])   // letzter wartet auf den nächsten Kopf
        XCTAssertTrue(frames.allSatisfy { $0.header.codec == .aac && $0.header.channels == 2 })
        XCTAssertEqual(frames[0].duration, 1024.0 / 44100, accuracy: 1e-12)
        XCTAssertEqual(frames[0].payload.count, 300)
    }

    func testSilentFrameKeepsDurationAndFormat() throws {
        let h = try XCTUnwrap(AudioFrameHeader(adts: frame(300)[...]))
        let s = AudioFrame(header: h, data: Data(frame(300))).silenced()
        XCTAssertEqual(s.duration, h.duration)
        XCTAssertEqual(s.header.channels, 2)
        XCTAssertEqual(s.data.count, s.header.frameLength)
    }
}

final class DetectionTests: XCTestCase {
    /// Der Sendername steht oft über Musik, und Werbung läuft unter Songtiteln: Titel schneiden nichts heraus.
    func testTitlesNeverSkipAnything() {
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .skip)
        engine.addExactAdTitle("Beats Radio national")
        for title in ["Beats Radio national", "Werbung", "*** Jingle", "farfetch'd - The Look Of Love"] {
            engine.ingest(title: title)
            engine.ingest(frames: Array(repeating: loudFrame(), count: 400))
        }
        let s = engine.snapshot()
        XCTAssertEqual(s.segments, [])
        XCTAssertEqual(s.titleEvents.map(\.isAd), [true, true, true, false])       // nur keine Songnamen
        engine.startPlayback(delay: 10_000)
        XCTAssertEqual(drain(engine).count, 1600)
    }

    /// Meldet sich der Sender als Titel mit seinem eigenen Namen, steht im Protokoll „Sender“ statt „Titel“.
    func testStationNameAsTitleIsLoggedAsStation() {
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .skip)
        engine.addExactAdTitle("antenne 1 Stuttgart")
        engine.ingest(title: "antenne 1 Stuttgart")
        engine.ingest(title: "RAG 'N' BONE MAN - HUMAN")
        XCTAssertEqual(engine.drainEvents().map(\.event.kind), ["SENDER", "TITEL"])
    }

    /// Gemessen: Gesang (dasding), Werbung über Musik und Senderkennung (Beats Radio).
    func testVocalsAreNotTalk() {
        func window(_ speech: Double, _ music: Double, _ vocals: Double) -> Bool {
            SpeechDetector.Window(start: 0, duration: 3, speech: speech, music: music, vocals: vocals).isSpeech
        }
        XCTAssertFalse(window(0.61, 0.73, 0.68))
        XCTAssertFalse(window(0.54, 0.42, 0.60))
        XCTAssertTrue(window(0.65, 0.77, 0.04))
        XCTAssertTrue(window(0.87, 0.53, 0.36))
    }

    /// Solange geredet wird, bleibt der Abschnitt offen; eine endlose Wortsendung gilt nur bis zur geprüften Stelle.
    func testRunningTalkIsOpenUntilItsEndIsKnown() {
        var t = AdSegmentTracker(profile: klassikRadio)
        _ = t.addDetected(start: 60, end: 69, ongoing: true)
        XCTAssertEqual(t.segments.map(\.end), [nil])
        XCTAssertEqual(SkipPolicy.decide(time: 80, segments: t.segments, liveTime: 200, mode: .skip), .mute)
        _ = t.addDetected(start: 60, end: 100, ongoing: true)
        XCTAssertEqual(t.addDetected(start: 60, end: 100).count, 1)
        XCTAssertEqual(t.segments.map(\.end), [100])
        _ = t.addDetected(start: 200, end: 700, ongoing: true)    // über der Grenze von 480 s
        XCTAssertEqual(t.segments.map(\.end), [100, 700])
    }

    /// „Out of Sea“: Shazam kennt das Musikbett der Werbung. Eindeutige Sprache bleibt trotzdem draußen, vorher wie nachher.
    func testRecognizedMusicUnderClearTalkStaysSkipped() {
        var t = AdSegmentTracker(profile: klassikRadio)
        _ = t.addDetected(start: 100, end: 130, certain: true)
        t.musicHeard(from: 95, to: 140)
        XCTAssertEqual(t.segments.map { [$0.start, $0.end ?? -1] }, [[100, 130]])
        _ = t.addDetected(start: 110, end: 138)                    // unsicher: Dort ist der Song belegt
        XCTAssertEqual(t.segments.map { [$0.start, $0.end ?? -1] }, [[100, 130]])

        t = AdSegmentTracker(profile: klassikRadio)
        t.musicHeard(from: 95, to: 140)
        _ = t.addDetected(start: 100, end: 130, certain: true)
        XCTAssertEqual(t.segments.map { [$0.start, $0.end ?? -1] }, [[100, 130]])
    }

    /// Beats Radio: Mitten im Werbeblock lief ein Spot 27 s lang nur mit Klavier und Gesang. Das ist kein Song.
    func testShortMusicInsideABreakIsSkipped() {
        func spans(_ prepare: (inout AdSegmentTracker) -> Void, songs: [Double] = [159], next: Double = 340) -> [[Double]] {
            var t = AdSegmentTracker(profile: klassikRadio)
            _ = t.addDetected(start: 286, end: 313)
            prepare(&t)
            _ = t.addDetected(start: next, end: next + 12, songs: songs, ongoing: true)
            _ = t.addDetected(start: next, end: next + 90, songs: songs)
            return t.segments.map { [$0.start, $0.end ?? -1] }
        }
        XCTAssertEqual(spans { _ in }, [[286, 340], [340, 430]])
        XCTAssertEqual(spans { $0.musicHeard(from: 316, to: 330) }, [[286, 313], [340, 430]])
        XCTAssertEqual(spans({ _ in }, songs: [159, 314]), [[286, 313], [340, 430]])
        XCTAssertEqual(spans({ _ in }, next: 360), [[286, 313], [360, 450]])
    }

    /// Hört Shazam im offenen Abschnitt einen Song, endet er dort.
    func testSongClosesUncertainRunningTalk() {
        var t = AdSegmentTracker(profile: klassikRadio)
        _ = t.addDetected(start: 100, end: 120, ongoing: true)
        t.musicHeard(from: 50, to: 60)
        XCTAssertEqual(t.segments.map(\.end), [nil])
        t.musicHeard(from: 112, to: 125)
        XCTAssertEqual(t.segments.map { [$0.start, $0.end ?? -1] }, [[100, 112]])
    }

    private func drain(_ engine: TimeShiftEngine) -> [AudioFrame] {
        var all: [AudioFrame] = []
        while case let f = engine.nextFrames(maxBytes: 8192, maxPackets: 64), !f.isEmpty { all += f }
        return all
    }

    func testBrandSlogansAndEmptyTitlesAreNotMusic() {
        var swr3 = klassikRadio
        swr3.name = "SWR3"
        var tracker = AdSegmentTracker(profile: swr3)
        XCTAssertFalse(tracker.isAdTitle(""))                                   // noch keine echten Titel gesehen
        tracker.titleChanged("Leona Lewis - Bleeding love")
        XCTAssertTrue(tracker.isAdTitle("*** Einfach gute Musik. Einfach SWR3"))
        XCTAssertTrue(tracker.isAdTitle(""))                                    // jetzt: Nachrichten o. Ä.
        XCTAssertFalse(tracker.isAdTitle("Wincent Weiss & Johannes Oerding - Die guten Zeiten"))
        XCTAssertTrue(tracker.isAdTitle("*** Jingle"))
        XCTAssertTrue(tracker.isAdTitle("*** Verkehr"))
        XCTAssertTrue(tracker.isAdTitle("Nachrichten"))
        XCTAssertTrue(tracker.isAdTitle("Werbung"))
        XCTAssertTrue(tracker.isAdTitle("Commercials"))

        let klassik = AdSegmentTracker(profile: klassikRadio)
        XCTAssertTrue(klassik.isAdTitle("Klassik Radio - Musik zum Entspannen und Geniessen"))
        XCTAssertTrue(klassik.isAdTitle("Klassik Radio Movie - Filmmusik zum Wohlfühlen und Entspannen"))
        XCTAssertFalse(klassik.isAdTitle("Claude Debussy - Clair de lune (Suite Bergamasque)"))
        XCTAssertNil(AdSegmentTracker.brand(from: "Radio"))
        XCTAssertNil(AdSegmentTracker.brand(from: "Live"))
    }

    func testSpeechRuns() {
        func w(_ t: Double, _ speech: Double, _ music: Double) -> SpeechDetector.Window {
            SpeechDetector.Window(start: t, duration: 3, speech: speech, music: music)
        }
        // Song (Sprache < 0,45), dann 15 s Moderation über Musikbett mit einem Ausreißer, dann Song.
        var windows = (0..<5).map { w(Double($0) * 3, 0.3, 0.8) }
        windows += [w(15, 0.8, 0.7), w(18, 0.85, 0.6), w(21, 0.4, 0.8), w(24, 0.9, 0.4), w(27, 0.7, 0.6)]
        windows += (10..<14).map { w(Double($0) * 3, 0.1, 0.9) }
        let result = SpeechDetector.speechRuns(windows)
        XCTAssertEqual(result.runs, [15...30])
        XCTAssertNil(result.pending)
        XCTAssertNil(result.openSince)
        // Läuft die Sprache bis ans Ende, ist der Abschnitt noch offen.
        let open = SpeechDetector.speechRuns(Array(windows.prefix(10)))
        XCTAssertTrue(open.runs.isEmpty)
        XCTAssertEqual(open.pending, 15...30)
        XCTAssertEqual(open.openSince, 12)
    }

    /// Werte aus Aufnahmen von Beats Radio, SWR3 und Capital London.
    func testShortStationCallsAndLaughterCount() {
        func runs(_ values: [(Double, Double, Double)]) -> [ClosedRange<Double>] {
            let song = (0.05, 0.8, 0.5)
            return SpeechDetector.speechRuns(([song, song] + values + [song, song]).enumerated().map { i, v in
                SpeechDetector.Window(start: Double(i) * 3, duration: 3, speech: v.0, music: v.1, vocals: v.2)
            }).runs
        }
        // „Einfach gute Musik vom Rheinland bis zum Bodensee. Einfach SWR3.“
        XCTAssertEqual(runs([(0.72, 0.82, 0.02), (0.85, 0.59, 0.24)]), [6...12])
        // Gesungen („Cozy Little Christmas“) – kein Abschnitt.
        XCTAssertEqual(runs([(0.86, 0.81, 0.44), (0.60, 0.81, 0.15)]), [])
        // Ein Fenster allein genügt nicht, auch nicht neben Gesang.
        XCTAssertEqual(runs([(0.84, 0.65, 0.09)]), [])
        XCTAssertEqual(runs([(0.80, 0.65, 0.67), (0.82, 0.62, 0.70), (0.70, 0.62, 0.60)]), [])
        // Lachen mitten in der Moderation trennt nicht und gehört auch am Rand dazu.
        XCTAssertEqual(runs([(0.81, 0.75, 0.61)] + Array(repeating: (0.82, 0.6, 0.1), count: 5) + [(0.80, 0.65, 0.67), (0.82, 0.62, 0.70), (0.89, 0.68, 0.21)]),
                       [6...33])
        // Gerappt, 9 und 15 s (bigFM US Rap und Deutschrap) – beides kein Abschnitt.
        XCTAssertEqual(runs([(0.82, 0.58, 0.34), (0.87, 0.46, 0.48), (0.69, 0.52, 0.28)]), [])
        XCTAssertEqual(runs([(0.82, 0.69, 0.60), (0.65, 0.48, 0.62), (0.75, 0.52, 0.41), (0.75, 0.38, 0.34), (0.70, 0.23, 0.03)]), [])
        // Der halbe Satz vor einer Werbung gehört dazu („Weißt du noch? Kindheitserinnerungen,“), leiser Gesang nicht.
        let ad = [(0.61, 0.87, 0.04), (0.72, 0.79, 0.02), (0.67, 0.94, 0.09)]
        XCTAssertEqual(runs([(0.36, 0.95, 0.06)] + ad), [6...18])
        XCTAssertEqual(runs([(0.34, 0.89, 0.45)] + ad), [9...18])
        // Für sich allein ist er keine Sprache.
        XCTAssertEqual(runs([(0.56, 0.85, 0.15), (0.55, 0.84, 0.07), (0.55, 0.84, 0.07), (0.55, 0.84, 0.07)]), [])
    }

    /// Verkehrsfunk-Signal: lang davor, kurz danach, auch leise unter anderem Ton. Ein reiner Ton ist keins.
    func testTrafficSignal() {
        let rate = 44100.0
        func sound(_ seconds: Double, level: Double, modulation: Double = 1, _ signal: [ClosedRange<Double>]) -> [Float] {
            (0..<Int(seconds * rate)).map { i in
                let t = Double(i) / rate
                var value = 0.2 * sin(2 * .pi * 180 * t) + 0.1 * sin(2 * .pi * 910 * t)
                if signal.contains(where: { $0.contains(t) }) { value += level * sin(2 * .pi * 2350 * t + modulation * sin(2 * .pi * 123 * t)) }
                return Float(value)
            }
        }
        for level in [0.3, 0.01] {
            let found = TrafficSignal.find(in: sound(12, level: level, [2...3.25, 9...9.55]), sampleRate: rate, startTime: 100)
            XCTAssertEqual(found.map(\.kind), [.start, .end])
            XCTAssertEqual(found.first?.range.lowerBound ?? 0, 102, accuracy: 0.1)
            XCTAssertEqual(found.last?.range.upperBound ?? 0, 109.55, accuracy: 0.1)
        }
        XCTAssertTrue(TrafficSignal.find(in: sound(6, level: 0.3, modulation: 0, [2...3.25]), sampleRate: rate, startTime: 0).isEmpty)
        // Am Ende abgeschnitten: Das nächste Stück beginnt früher und enthält es ganz.
        XCTAssertTrue(TrafficSignal.find(in: sound(3, level: 0.3, [2...3.25]), sampleRate: rate, startTime: 0).isEmpty)
    }

    /// Eine Warnung mitten im Song: übersprungen wird genau von Signal zu Signal.
    func testAnnouncementIsCutAtItsSignals() {
        let start = TrafficSignal(.start, 10...11.4), end = TrafficSignal(.end, 20...20.7)
        let windows = (0..<12).map {
            SpeechDetector.Window(start: Double($0) * 3, duration: 3, speech: (4...6).contains($0) ? 0.8 : 0.4, music: 0.7)
        }
        XCTAssertEqual(TrafficSignal.announcements([start, end]), [10...20.7])
        XCTAssertEqual(SpeechDetector.speechRuns(windows, announcements: [10...20.7]).runs, [10...20.7])
        XCTAssertEqual(TrafficSignal.announcements([start, TrafficSignal(.end, 200...200.7)]), [10...11.4])
        XCTAssertEqual(TrafficSignal.announcements([end]), [])
    }

    private func pieces(_ speech: [Double], from start: Double = 0) -> [SpeechDetector.Window] {
        speech.enumerated().map { SpeechDetector.Window(start: start + Double($0.offset) * 3, duration: 3, speech: $0.element, music: 0.7) }
    }

    /// Das zweite Signal kommt nie an: Der Song danach darf nicht fehlen.
    func testAnnouncementWithoutItsEndStopsWithTheTalk() {
        var timeline = SpeechTimeline()
        XCTAssertEqual(timeline.add(pieces([0.1, 0.1, 0.1]), signals: [], until: 9), [])
        let open = timeline.add(pieces([0.2, 0.9, 0.9], from: 9), signals: [TrafficSignal(.start, 10...11.4)], until: 18)
        XCTAssertEqual(open, [.init(range: 10...18, isOngoing: true, isCertain: true)])
        XCTAssertEqual(timeline.add(pieces([0.9, 0.1, 0.1], from: 18), signals: [], until: 27), [.init(range: 10...21, isCertain: true)])
        for start in stride(from: 27.0, to: 200, by: 9) {
            XCTAssertEqual(timeline.add(pieces([0.1, 0.1, 0.1], from: start), signals: [], until: start + 9), [])
        }
    }

    /// Das zweite Signal kommt, als die Sprache schon als beendet galt: Der Rest bis dorthin kommt dazu.
    func testLateEndSignalAddsTheRest() {
        var timeline = SpeechTimeline()
        _ = timeline.add(pieces([0.9, 0.9, 0.9, 0.1, 0.1]), signals: [TrafficSignal(.start, 0...1.3)], until: 15)
        XCTAssertEqual(timeline.add(pieces([0.1, 0.1, 0.1], from: 15), signals: [TrafficSignal(.end, 20...20.6)], until: 24),
                       [.init(range: 9...20.6, isOngoing: true, isCertain: true)])
        XCTAssertEqual(timeline.add(pieces([0.1, 0.1, 0.1], from: 24), signals: [], until: 33), [.init(range: 9...20.6, isCertain: true)])
    }

    /// Nur ganze Fenster zählen als analysiert, sonst fehlte der Rest jedes Stücks.
    func testRestOfAPieceIsAnalyzedAgain() {
        var timeline = SpeechTimeline()
        _ = timeline.add(pieces([0.1, 0.1, 0.1]), signals: [], until: 11.5)
        XCTAssertEqual(timeline.analyzedUntil, 9)
        _ = timeline.add([], signals: [], until: 20)      // Analyse fehlgeschlagen: weiter, nicht hängen bleiben
        XCTAssertEqual(timeline.analyzedUntil, 20)
    }

    /// Fenster in den drei versetzten Rastern, je Raster mit eigenen Werten für Sprache.
    private func shifted(_ speech: [[Double]], from start: Double = 0, vocals: Double = 0) -> [[SpeechDetector.Window]] {
        speech.enumerated().map { track, values in
            values.enumerated().map {
                SpeechDetector.Window(start: start + Double(track + 1) * 0.75 + Double($0.offset) * 3, duration: 3,
                                      speech: $0.element, music: 0.7, vocals: vocals)
            }
        }
    }

    /// Eine kurze Ansage liegt so, dass sie im normalen Raster kein Fenster füllt: Sie zählt trotzdem, aber nur einmal.
    func testShortTalkIsFoundInAShiftedGrid() {
        var timeline = SpeechTimeline()
        let quiet = [0.1, 0.1, 0.1, 0.1, 0.1, 0.1]
        let more = shifted([quiet, [0.1, 0.8, 0.85, 0.1, 0.1, 0.1], [0.1, 0.8, 0.8, 0.1, 0.1, 0.1]])
        XCTAssertEqual(timeline.add(pieces([0.1, 0.4, 0.8, 0.3, 0.1, 0.1]), shifted: more, signals: [], until: 18),
                       [.init(range: 4.5...10.5, isCertain: true)])
        // Das nächste Stück bringt das letzte Fenster noch einmal mit.
        for start in stride(from: 18.0, to: 400, by: 18) {
            XCTAssertEqual(timeline.add(pieces(quiet, from: start), shifted: shifted([quiet, quiet, quiet].map { $0 + [0.1] }, from: start - 3),
                                        signals: [], until: start + 18), [])
        }
    }

    /// Vom eigenen Netz zählt eine Ansage nur, wenn zwei Raster sie finden.
    func testOwnNetNeedsTwoShiftedGrids() {
        func own(_ speech: [[Double]]) -> [[SpeechDetector.Window]] {
            speech.enumerated().map { track, values in
                SpeechDetector.windows(values.map { [Float($0), 0.7, 0] }, startTime: Double(track + 1) * 0.75)
            }
        }
        let quiet = [0.1, 0.1, 0.1, 0.1, 0.1, 0.1], talk = [0.1, 0.8, 0.85, 0.1, 0.1, 0.1]
        var timeline = SpeechTimeline()
        XCTAssertEqual(timeline.add(pieces(quiet), shifted: own([quiet, talk, quiet]), signals: [], until: 18), [])
        timeline = SpeechTimeline()
        XCTAssertEqual(timeline.add(pieces(quiet), shifted: own([quiet, talk, talk]), signals: [], until: 18).map(\.range), [4.5...10.5])
    }

    /// Prüft `speech` (Fenster zu 3 s ab 0) nach und liefert die geprüften Stücke und die gefundene Sprache.
    private func recheckAll(_ recheck: inout SpeechRecheck, _ speech: [Double], playTime: Double?) -> (starts: [Double], found: [ClosedRange<Double>]) {
        var starts: [Double] = [], found: [ClosedRange<Double>] = []
        while let piece = recheck.next(playTime: playTime, oldestTime: 0, liveTime: Double(speech.count) * 3), starts.count < 50 {
            starts.append(piece.start)
            let first = Int(piece.start / 3), last = Int(piece.end / 3)
            found += recheck.add([pieces(Array(speech[first..<last]), from: Double(first) * 3)], for: piece).talk.map(\.range)
        }
        return (starts, found)
    }

    /// Nachgeprüft wird ab der Wiedergabe, in Stücken; Sprache über deren Grenzen bleibt ein Abschnitt.
    func testRecheckFindsTalkAcrossPieces() {
        var speech = [Double](repeating: 0.1, count: 100)
        for i in 17..<24 { speech[i] = 0.9 }                // 51–72, über die Grenze bei 60
        for i in 58..<62 { speech[i] = 0.9 }                // 174–186, reicht über das Ende bei 180 hinaus
        var recheck = SpeechRecheck()
        for start in stride(from: 9.0, to: 180, by: 9) { recheck.add(start...(start + 9)) }
        XCTAssertEqual(recheck.ranges, [0...180])
        var fromHere = recheck
        let all = recheckAll(&recheck, speech, playTime: nil)
        XCTAssertEqual(all.starts, [0, 60, 120])
        XCTAssertEqual(all.found, [51...72, 174...186])
        XCTAssertEqual(recheck.ranges, [])
        let later = recheckAll(&fromHere, speech, playTime: 90)
        XCTAssertEqual(later.starts, [90, 150])
        XCTAssertEqual(later.found, [174...186])
        XCTAssertEqual(fromHere.ranges, [0...90])           // zurückgespult käme das noch dran
    }

    /// Gesang nach kurzer Sprache: Beim Nachprüfen bleibt davon nichts übrig, auch nicht über die Grenze zweier Stücke.
    func testRecheckKeepsRapAcrossPieces() {
        var recheck = SpeechRecheck()
        recheck.add(9...120)
        let first = recheck.next(playTime: nil, oldestTime: 0, liveTime: 200)!
        XCTAssertEqual(recheck.add([pieces([Double](repeating: 0.1, count: 16) + [0.9, 0.9, 0.9, 0.9])], for: first), .init())
        let second = recheck.next(playTime: nil, oldestTime: 0, liveTime: 200)!
        let rap = (0..<20).map { SpeechDetector.Window(start: 60 + Double($0) * 3, duration: 3, speech: 0.7, music: 0.8, vocals: 0.65) }
        XCTAssertEqual(recheck.add([rap], for: second), .init())
    }

    func testRecheckOnlyCoversWhatIsStillToBeHeard() {
        var recheck = SpeechRecheck()
        XCTAssertNil(recheck.next(playTime: nil, oldestTime: 0, liveTime: 100))     // Apples Erkennung ging immer
        recheck.add(9...60)
        XCTAssertEqual(recheck.next(playTime: nil, oldestTime: 0, liveTime: 100), .init(audioStart: 0, start: 0, end: 69, isLast: true))
        XCTAssertEqual(recheck.next(playTime: 40, oldestTime: 0, liveTime: 65), .init(audioStart: 37, start: 40, end: 65, isLast: true))
        XCTAssertNil(recheck.next(playTime: 58, oldestTime: 0, liveTime: 100))      // schon gehört
        XCTAssertNil(recheck.next(playTime: nil, oldestTime: 60, liveTime: 200))    // nicht mehr im Puffer
        XCTAssertEqual(recheck.ranges, [])
    }

    /// Das eigene Netz begann zu früh und hörte zu spät auf, hielt Gesang für Sprache oder lag richtig.
    func testRecheckCorrectsTheOwnNet() {
        var speech = [Double](repeating: 0.1, count: 80)
        for i in 6..<12 { speech[i] = 0.9 }                 // 18–36
        for i in 18..<23 { speech[i] = 0.9 }                // 54–69, über die Grenze bei 60
        var recheck = SpeechRecheck()
        recheck.add(9...150)
        for range in [12.0...42, 54...69, 90...105] { recheck.add(.init(range: range, isFromOwnNet: true)) }
        recheck.add(.init(range: 120...130))                // von Apple oder einem Signal: bleibt
        var corrections: [SpeechRecheck.Correction] = []
        while let piece = recheck.next(playTime: nil, oldestTime: 0, liveTime: 240) {
            let windows = pieces(Array(speech[Int(piece.start / 3)..<Int(piece.end / 3)]), from: piece.start)
            corrections += recheck.add([windows], for: piece).corrections
        }
        XCTAssertEqual(corrections, [.init(own: 12...42, talk: 18...36), .init(own: 54...69, talk: 54...69), .init(own: 90...105, talk: nil)])
    }

    /// Sprache, in der man gerade mittendrin ist, wurde nicht ganz nachgeprüft und bleibt, wie sie ist.
    func testRecheckLeavesHalfCheckedTalkAlone() {
        var recheck = SpeechRecheck()
        recheck.add(9...60)
        recheck.add(.init(range: 12...42, isFromOwnNet: true))
        let piece = recheck.next(playTime: 30, oldestTime: 0, liveTime: 100)!
        XCTAssertEqual(recheck.add([pieces([Double](repeating: 0.1, count: 13), from: 30)], for: piece), .init())
    }

    func testCorrectionOnlyMovesTheOwnNetsEdges() {
        var tracker = AdSegmentTracker(profile: klassikRadio)
        func add(_ start: Double, _ end: Double, title: Double? = nil) {
            _ = tracker.addDetected(start: start, end: end, titleChanges: title.map { [$0] } ?? [], certain: true)
        }
        add(100, 130)
        add(200, 215)
        add(300, 330, title: 335)                           // bis zum Titelwechsel verlängert
        tracker.correct(100...130, to: 106...121)
        tracker.correct(200...215, to: nil)
        tracker.correct(300...330, to: 303...324)
        XCTAssertEqual(tracker.segments.map(\.start), [106, 303])
        XCTAssertEqual(tracker.segments.map(\.end), [121, 335])
        tracker.titleMoved(from: 1000, to: 900)             // trägt sonst jede erkannte Sprache wieder ein
        XCTAssertEqual(tracker.segments.count, 2)
        tracker.musicHeard(from: 190, to: 220)              // und Shazam darf dort wieder Musik hören
        XCTAssertEqual(tracker.addDetected(start: 200, end: 215), [])
    }

    /// Hat Shazam eine Grenze schon verschoben, darf die Korrektur keinen Abschnitt hinterlassen, der vor seinem Anfang endet:
    /// Beim nächsten erkannten Song stürzte die App daran ab.
    func testCorrectionAfterShazamLeavesNoInvertedSegment() {
        for (music, talk) in [(104.0...160.0, 109.0...130.0), (60.0...125.0, 100.0...115.0)] {
            var tracker = AdSegmentTracker(profile: klassikRadio)
            _ = tracker.addDetected(start: 100, end: 130)
            tracker.musicHeard(from: music.lowerBound, to: music.upperBound)
            XCTAssertEqual(tracker.segments.count, 1)
            tracker.correct(100...130, to: talk)
            XCTAssertEqual(tracker.segments, [])
            tracker.musicHeard(from: 300, to: 340)
        }
    }

    /// Nachgeprüfte Sprache: neu, wo keine bekannt war; sonst wächst der bekannte Abschnitt, statt doppelt zu zählen.
    func testRecheckedTalkIsNotCountedTwice() {
        var tracker = AdSegmentTracker(profile: klassikRadio)
        _ = tracker.addDetected(start: 100, end: 120)
        _ = tracker.addDetected(start: 300, end: 320)
        XCTAssertEqual(tracker.addRechecked(start: 97, end: 126, certain: true), [])
        XCTAssertEqual(tracker.addRechecked(start: 200, end: 210).count, 1)
        XCTAssertEqual(tracker.segments.map(\.start), [97, 200, 300])
        XCTAssertEqual(tracker.segments.map(\.end), [126, 210, 320])
        tracker.extendDetected(to: 325)                     // der jüngste am Live-Ende wächst weiter
        XCTAssertEqual(tracker.segments.last?.end, 325)
        // Wo Shazam einen Song gehört hat, zählt nur eindeutige Sprache.
        tracker.musicHeard(from: 400, to: 500)
        XCTAssertEqual(tracker.addRechecked(start: 430, end: 440), [])
        XCTAssertEqual(tracker.addRechecked(start: 430, end: 440, certain: true).count, 1)
        // Läuft dort gerade ein offener Abschnitt, bleibt es dabei.
        _ = tracker.addDetected(start: 600, end: 610, ongoing: true)
        XCTAssertEqual(tracker.addRechecked(start: 605, end: 615, certain: true), [])
        XCTAssertNil(tracker.segments.last?.end)
    }

    /// Eine Ansage über die Grenze zweier Stücke hinweg.
    func testShortTalkInAShiftedGridCrossesPieces() {
        var timeline = SpeechTimeline()
        XCTAssertEqual(timeline.add(pieces([0.1, 0.1, 0.4]), shifted: shifted([[0.1, 0.1], [0.1, 0.1], [0.1, 0.8]]), signals: [], until: 9), [])
        XCTAssertEqual(timeline.add(pieces([0.4, 0.1, 0.1], from: 9), shifted: shifted([[0.1, 0.1, 0.1], [0.1, 0.1, 0.1], [0.8, 0.1, 0.1]], from: 6),
                                    signals: [], until: 18), [.init(range: 5.25...11.25, isCertain: true)])
        XCTAssertEqual(timeline.add(pieces([0.1, 0.1, 0.1], from: 18), shifted: shifted([[0.1, 0.1, 0.1], [0.1, 0.1, 0.1], [0.1, 0.1, 0.1]], from: 15),
                                    signals: [], until: 27), [])
    }

    /// Wo das normale Raster Sprache kennt oder sie dort noch läuft, melden die versetzten nichts dazu.
    func testShiftedGridsLeaveKnownTalkAlone() {
        var timeline = SpeechTimeline()
        let talk = [0.1, 0.9, 0.9, 0.9, 0.9, 0.1, 0.1]
        XCTAssertEqual(timeline.add(pieces(talk), shifted: shifted([talk, talk, talk]), signals: [], until: 21), [.init(range: 3...15, isCertain: true)])
        // Im normalen Raster noch offen, im versetzten schon zu Ende.
        timeline = SpeechTimeline()
        let ended = [0.9, 0.9, 0.1, 0.1]
        XCTAssertEqual(timeline.add(pieces([0.1, 0.9, 0.9, 0.1, 0.9]), shifted: shifted([ended, ended, ended]), signals: [], until: 15)
            .map(\.range), [3...15])
    }

    /// Rap bleibt Musik, auch wenn von einer langen Stelle nur noch das Ende da ist.
    func testShiftedGridsKeepRap() {
        var timeline = SpeechTimeline()
        let rap = [Double](repeating: 0.7, count: 20), quiet = [Double](repeating: 0.1, count: 20)
        let more = shifted([rap, rap, rap], vocals: 0.65).map { track in
            Array(track.dropLast(3)) + track.suffix(3).map { SpeechDetector.Window(start: $0.start, duration: 3, speech: 0.8, music: 0.7) }
        }
        XCTAssertEqual(timeline.add(pieces(quiet), shifted: more, signals: [], until: 60), [])
        for start in stride(from: 60.0, to: 600, by: 9) {
            XCTAssertEqual(timeline.add(pieces([0.1, 0.1, 0.1], from: start), shifted: shifted([[0.1, 0.1, 0.1], [0.1, 0.1, 0.1], [0.1, 0.1, 0.1]], from: start),
                                        signals: [], until: start + 9), [])
        }
    }

    /// Ein gerapptes Stück, das als Ganzes nicht zählt, darf auch dann nicht zählen, wenn es langsam aus dem Gedächtnis fällt.
    func testOldRapIsNotTakenForTalk() {
        var timeline = SpeechTimeline()
        let rap = (0..<20).map { SpeechDetector.Window(start: Double($0) * 3, duration: 3, speech: $0 < 17 ? 0.7 : 0.8, music: 0.7, vocals: $0 < 17 ? 0.65 : 0) }
        XCTAssertEqual(timeline.add(rap, signals: [], until: 60), [])
        for start in stride(from: 60.0, to: 600, by: 9) {
            XCTAssertEqual(timeline.add(pieces([0.1, 0.1, 0.1], from: start), signals: [], until: start + 9), [], "\(start)")
        }
        XCTAssertLessThan(timeline.windows.count, 80)      // danach ist es vergessen
    }

    /// Als laufend gemeldet, dann doch Rap: wird abgeschlossen, bleibt also nicht stumm.
    func testRunningTalkThatTurnsOutToBeRapIsClosed() {
        var timeline = SpeechTimeline()
        XCTAssertEqual(timeline.add(pieces([0.9, 0.9, 0.9, 0.9]), signals: [], until: 12).map(\.isOngoing), [true])
        let rap = (0..<12).map { SpeechDetector.Window(start: 12 + Double($0) * 3, duration: 3, speech: 0.7, music: 0.8, vocals: 0.65) }
        XCTAssertEqual(timeline.add(rap, signals: [], until: 48), [.init(range: 0...12)])
    }

    /// Nur was allein vom eigenen Netz stammt, darf die Nachprüfung ändern – auch, wenn es erst als laufend gemeldet war.
    func testSectionsKnowWhoFoundThem() {
        func own(_ speech: [Float], from start: Double, vocals: Float = 0) -> [SpeechDetector.Window] {
            SpeechDetector.windows(speech.map { [$0, 0.7, vocals] }, startTime: start)
        }
        var timeline = SpeechTimeline()
        XCTAssertEqual(timeline.add(own([0.9, 0.9, 0.9, 0.9], from: 0), until: 12).map(\.isFromOwnNet), [true])
        XCTAssertEqual(timeline.add(own([Float](repeating: 0.7, count: 12), from: 12, vocals: 0.65), until: 48), [.init(range: 0...12, isFromOwnNet: true)])
        timeline = SpeechTimeline()
        XCTAssertEqual(timeline.add(pieces([0.9, 0.9, 0.9, 0.1, 0.1]), until: 15).map(\.isFromOwnNet), [false])
        timeline = SpeechTimeline()
        let announced = timeline.add(own([0.9, 0.9, 0.9, 0.1, 0.1], from: 0), signals: [TrafficSignal(.start, 0...1.3)], until: 15)
        XCTAssertEqual(announced.map(\.isFromOwnNet), [false])
    }

    /// Im Betrieb kommen die Fenster nach und nach: Was als laufend gemeldet wurde, muss später genauso anfangen.
    func testOngoingSpeechKeepsItsStart() {
        let scores = [0.05, 0.05, 0.4, 0.8, 0.8, 0.8, 0.4, 0.8, 0.8, 0.8, 0.45, 0.05, 0.05, 0.05]
        let windows = scores.enumerated().map { SpeechDetector.Window(start: Double($0) * 3, duration: 3, speech: $1, music: 0.7) }
        var pending = 0
        for count in 1...windows.count {
            let result = SpeechDetector.speechRuns(Array(windows.prefix(count)))
            if let range = result.pending { pending += 1; XCTAssertEqual(range.lowerBound, 6) }
            if let run = result.runs.first { XCTAssertEqual(run, 6...33) }
        }
        XCTAssertGreaterThan(pending, 3)
        XCTAssertEqual(SpeechDetector.speechRuns(windows).runs, [6...33])
    }

    /// Nach dem errechneten Songende kommt erst Moderation: Der nächste Song beginnt dahinter.
    func testSpeechBetweenTwoSongs() {
        func w(_ t: Double, _ speech: Double) -> SpeechDetector.Window {
            SpeechDetector.Window(start: t, duration: 3, speech: speech, music: 0.6)
        }
        func windows(speechAt: [Int], until: Int = 20) -> [SpeechDetector.Window] {
            (0..<until).map { w(Double($0) * 3, speechAt.contains($0) ? 0.8 : 0.1) }
        }
        // Kurze Sprache (6 s) nach 2 s Ausklang, dann ein Musikbett und noch ein Satz.
        var t = SpeechDetector.transition(windows(speechAt: [5, 6, 9]), at: 13)
        XCTAssertEqual(t.block, 13...30)
        XCTAssertFalse(t.open)
        // Der Song beginnt sofort; Sprache viel später gehört nicht zum Übergang.
        t = SpeechDetector.transition(windows(speechAt: [15]), at: 13)
        XCTAssertNil(t.block)
        XCTAssertFalse(t.open)
        // Ein einzelnes Fenster mit Musik ist meist Gesang.
        XCTAssertNil(SpeechDetector.transition(windows(speechAt: [5]), at: 13).block)
        // Noch nicht weit genug geprüft.
        XCTAssertTrue(SpeechDetector.transition(windows(speechAt: [5, 6], until: 7), at: 13).open)
        XCTAssertTrue(SpeechDetector.transition(windows(speechAt: [], until: 6), at: 13).open)
    }

    func testDetectedSpeechSurvivesAnAssumedSongStart() {
        // Der Songanfang wird zu früh errechnet, mitten in der Sprache.
        var t = AdSegmentTracker(profile: klassikRadio)
        _ = t.addDetected(start: 103, end: 140, titleChanges: [145])
        t.titleMoved(from: 145, to: 110)
        XCTAssertTrue(t.segments.contains { $0.contains(139) })
        XCTAssertFalse(t.segments.contains { $0.contains(141) })
        XCTAssertEqual(t.musicStart(after: 98), 140)
        XCTAssertEqual(t.musicStart(after: 80), 80)
        XCTAssertEqual(t.musicStart(after: 141), 141)
    }

    func testLongSpeechGrowsWhileItRuns() {
        var t = AdSegmentTracker(profile: klassikRadio)
        XCTAssertEqual(t.addDetected(start: 60, end: 69).count, 1)
        XCTAssertEqual(t.addDetected(start: 60, end: 90), [])
        XCTAssertEqual(t.segments.map(\.end), [90])
    }

    func testSkipPolicy() {
        let segments = [
            AdSegment(id: 1, start: 100, end: 200, detectedAt: 100),
            AdSegment(id: 2, start: 500, end: nil, detectedAt: 500),
        ]
        func d(_ t: Double, live: Double = 1000, _ m: SkipMode = .skip) -> PlaybackDecision {
            SkipPolicy.decide(time: t, segments: segments, liveTime: live, mode: m)
        }
        XCTAssertEqual(d(50), .play)
        XCTAssertEqual(d(150), .jump(to: 200))
        XCTAssertEqual(d(150, .mute), .mute)
        XCTAssertEqual(d(150, .off), .play)
        XCTAssertEqual(d(150, live: 200.5), .mute)              // Ende noch nicht sicher gepuffert
        XCTAssertEqual(d(600), .mute)                            // Block läuft noch
    }

    func testCutMarginWidensBothEnds() {
        let segments = [AdSegment(id: 1, start: 100, end: 200, detectedAt: 100)]
        func d(_ t: Double, live: Double = 1000, _ m: SkipMode = .skip) -> PlaybackDecision {
            SkipPolicy.decide(time: t, segments: segments, liveTime: live, mode: m, margin: CutMargin(songEnd: 2, songStart: 2))
        }
        XCTAssertEqual(d(97.9), .play)
        XCTAssertEqual(d(98), .jump(to: 202))
        XCTAssertEqual(d(201), .jump(to: 202))
        XCTAssertEqual(d(202), .play)
        XCTAssertEqual(d(98, live: 202.5), .mute)
        XCTAssertEqual(d(201, .mute), .mute)
        XCTAssertEqual(d(150, .off), .play)
    }

    func testDetectedSpeechReachesToTheNextTitle() {
        // Titelwechsel schon bekannt …
        var t = AdSegmentTracker(profile: klassikRadio)
        _ = t.addDetected(start: 1577, end: 1607, titleChanges: [1270, 1614, 1615])
        XCTAssertEqual(t.segments[0].end, 1614)
        // … oder er kommt erst danach; weit entfernte zählen nicht.
        t = AdSegmentTracker(profile: klassikRadio)
        _ = t.addDetected(start: 1577, end: 1607, titleChanges: [1270, 1700])
        XCTAssertEqual(t.segments[0].end, 1607)
        t.extendDetected(to: 1700)
        XCTAssertEqual(t.segments[0].end, 1607)
        t.extendDetected(to: 1614)
        XCTAssertEqual(t.segments[0].end, 1614)
    }
}

final class EngineTests: XCTestCase {
    /// Die Lücke endet am nachgewiesenen Songanfang, auch wenn kurz danach noch ein Titelwechsel kommt.
    func testGapEndsWhereTheSongStarts() {
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .skip)
        let second = Int(1 / loudFrame().duration)
        engine.addExactAdTitle("Klassik Radio Movie")
        for (title, seconds) in [("A - Eins", 60), ("Klassik Radio Movie", 12), ("B - Zwei", 3), ("Klassik Radio Movie", 12)] {
            engine.ingest(title: title)
            engine.ingest(frames: Array(repeating: loudFrame(), count: seconds * second))
        }
        engine.addSpeechSegment(start: 54, end: 66)
        engine.musicHeard(from: 66, to: 80)
        XCTAssertEqual(engine.snapshot().segments.map { [$0.start, $0.end ?? -1] }, [[54, 66]])
    }

    /// Der Sender zeigt den neuen Titel 3 s lang, dann noch einmal seinen Namen, dann wieder den Titel:
    /// Das kurze Stück ist der Anfang des Songs und kein Rest, der übersprungen gehört.
    func testShortTitleBeforeTheStationsNameWaitsForItsReturn() {
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .skip)
        let second = Int(1 / loudFrame().duration)
        func play(_ title: String, _ seconds: Int) {
            engine.ingest(title: title)
            engine.ingest(frames: Array(repeating: loudFrame(), count: seconds * second))
        }
        func shortPiece() -> String? {
            let s = engine.snapshot()
            return ShortPiece.first(in: s.titleEvents, liveTime: s.liveTime)?.event.title
        }
        engine.addExactAdTitle("Klassik Radio Movie")
        play("Rachel Portman - Passage of Time", 60)
        play("Klassik Radio Movie - Filmzitat Zorro", 12)
        play("Alexandre Desplat - Dino Lovers", 3)
        play("Klassik Radio Movie - Filmzitat Zorro", 12)
        XCTAssertNil(shortPiece())
        play("Alexandre Desplat - Dino Lovers", 60)
        XCTAssertNil(shortPiece())
        XCTAssertEqual(engine.snapshot().titleEvents.filter { !$0.isAd }.count, 2)

        // Kommt der Titel nicht wieder, war es wirklich nur ein Rest.
        play("Klassik Radio Movie - Nachrichten", 10)
        play("John Barry - Zulu", 3)
        play("Klassik Radio Movie - Nachrichten", 40)
        XCTAssertEqual(shortPiece(), "John Barry - Zulu")
    }

    /// Eigenwerbung mitten im Song, die nicht nach dem Sender klingt: Kommt derselbe Titel gleich wieder, ist es ein Song.
    func testAnyShortTitleDuringASongIsDropped() {
        let second = Int(1 / loudFrame().duration)
        func titles(_ parts: [(String, Int)], recognizedAt time: Double? = nil) -> [String] {
            let engine = TimeShiftEngine(profile: klassikRadio, mode: .skip)
            for (i, (title, seconds)) in parts.enumerated() {
                engine.ingest(title: title)
                engine.ingest(frames: Array(repeating: loudFrame(), count: seconds * second))
                if i == 1, let time { _ = engine.musicRecognized("Band - Hit", at: time, newSong: true) }
            }
            return engine.snapshot().titleEvents.map(\.title)
        }
        let promo = "YouTube @Sender -> subscribe"
        XCTAssertEqual(titles([("Slow Dice", 100), (promo, 30), ("Slow Dice", 90)]), ["Slow Dice"])
        XCTAssertEqual(titles([("Slow Dice", 100), (promo, 30), ("Slow Dice", 90), (promo, 30), ("Slow Dice", 60), ("Warm Hands", 60)]),
                       ["Slow Dice", "Warm Hands"])
        // Ein anderer Song danach, oder zu lang für eine Einblendung: bleibt.
        XCTAssertEqual(titles([("Slow Dice", 100), (promo, 30), ("Warm Hands", 90)]), ["Slow Dice", promo, "Warm Hands"])
        XCTAssertEqual(titles([("Slow Dice", 100), ("Warm Hands", 60), ("Slow Dice", 90)]), ["Slow Dice", "Warm Hands", "Slow Dice"])
        // Shazam hat darin einen Song erkannt.
        XCTAssertEqual(titles([("Slow Dice", 100), ("Kurz", 30), ("Slow Dice", 90)], recognizedAt: 110).count, 4)
    }

    /// Der Sender blendet mitten im Song kurz seinen Namen ein und dann wieder denselben Titel: Das ist kein neuer Song.
    func testStationNameFlashedDuringASongDoesNotRepeatIt() {
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .skip)
        let second = Int(1 / loudFrame().duration)
        engine.addExactAdTitle("Klassik Radio Movie")
        engine.ingest(title: "James Horner - For the Love of a Princess")
        engine.ingest(frames: Array(repeating: loudFrame(), count: 7 * second))
        engine.ingest(title: "Klassik Radio Movie - Filmzitat Dirty Dancing")
        engine.ingest(frames: Array(repeating: loudFrame(), count: 8 * second))
        engine.ingest(title: "James Horner - For the Love of a Princess")
        engine.ingest(frames: Array(repeating: loudFrame(), count: 60 * second))
        XCTAssertEqual(engine.snapshot().titleEvents.map(\.title), ["James Horner - For the Love of a Princess"])

        // Nach einer langen Pause ist es wirklich wieder derselbe Song.
        engine.ingest(title: "Klassik Radio Movie - Filmzitat Dirty Dancing")
        engine.ingest(frames: Array(repeating: loudFrame(), count: 120 * second))
        engine.ingest(title: "James Horner - For the Love of a Princess")
        XCTAssertEqual(engine.snapshot().titleEvents.count, 3)
    }

    /// Der Sender lässt seinen Werbetitel stehen, Shazam erkennt aber schon Musik.
    func testRecognizedMusicBecomesTheTitle() throws {
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .skip)
        let second = Int(1 / loudFrame().duration)
        engine.ingest(title: "Klassik Radio - Deutschland national")
        engine.ingest(frames: Array(repeating: loudFrame(), count: 30 * second))
        engine.addSpeechSegment(start: 0, end: 25, ongoing: true)
        XCTAssertEqual(engine.playableDuration(delay: 60), 0, accuracy: 0.01)

        engine.musicHeard(from: 15, to: 28)
        let start = try XCTUnwrap(engine.musicRecognized("Toma Otowa - Klassik Radio", at: 15))
        XCTAssertEqual(start, 15)
        XCTAssertEqual(engine.snapshot().currentTitle?.title, "Toma Otowa - Klassik Radio")
        XCTAssertEqual(engine.snapshot().currentTitle?.isAd, false)      // auch wenn die Marke darin vorkommt
        XCTAssertEqual(engine.playableDuration(delay: 60), engine.snapshot().liveTime - 15, accuracy: 0.01)
        XCTAssertNil(engine.musicRecognized("Toma Otowa - Klassik Radio", at: 16))   // derselbe läuft noch

        engine.ingest(title: "Pierre Langer - Rise of an empire")
        XCTAssertEqual(engine.snapshot().titleEvents.map(\.isAd), [true, false, false])
    }

    /// Sender ganz ohne Titel: Jeder erkannte Song wird zum Titel.
    func testRecognizedSongsWithoutAnyStationTitle() {
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .skip)
        engine.ingest(frames: Array(repeating: loudFrame(), count: 1600))
        XCTAssertEqual(engine.musicRecognized("A - Eins", at: 4), 4)
        XCTAssertEqual(engine.musicRecognized("B - Zwei", at: 24), 24)
        XCTAssertEqual(engine.snapshot().titleEvents.map(\.title), ["A - Eins", "B - Zwei"])
        XCTAssertTrue(engine.snapshot().titleEvents.allSatisfy { $0.recognized && !$0.isAd })
    }

    /// Der Sender meldet den Titel zu spät: Er rückt an den Songanfang, der schon am Klang erkannte geht darin auf.
    func testLateTitleMovesToSongStart() throws {
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .skip)
        let ten = Array(repeating: loudFrame(), count: Int(10 / loudFrame().duration))
        engine.ingest(title: "A - Eins")
        for _ in 0..<5 { engine.ingest(frames: ten) }
        engine.ingest(title: "B - Zwei")
        for _ in 0..<5 { engine.ingest(frames: ten) }
        let announced = engine.snapshot().titleEvents[1].time
        XCTAssertEqual(engine.moveTitle(at: announced, to: 20, located: true), [])
        let moved = engine.snapshot().titleEvents[1]
        XCTAssertEqual(moved.time, 20)
        XCTAssertEqual(moved.announced, announced)
        XCTAssertNil(engine.moveTitle(at: 20, to: 0, located: true))            // nicht vor den vorigen Titel

        var buffer = TimeShiftBuffer(capacity: 1000)
        for _ in 0..<5 { ten.forEach { buffer.append($0) } }
        buffer.insertRecognizedTitle("B", at: 19)
        buffer.addTitle("B - Zwei")
        XCTAssertEqual(buffer.moveTitle(at: buffer.liveTime, to: 20, located: true), [19])
        XCTAssertEqual(buffer.titles.map(\.title), ["B - Zwei"])

        // Beim Einschalten stand noch der Titel davor, obwohl schon „Zwei“ lief: Der neue tritt an seine Stelle.
        buffer = TimeShiftBuffer(capacity: 1000)
        ten.forEach { buffer.append($0) }
        buffer.addTitle("A - Eins")
        let stale = buffer.liveTime
        for _ in 0..<3 { ten.forEach { buffer.append($0) } }
        buffer.addTitle("B - Zwei")
        XCTAssertNil(buffer.moveTitle(at: buffer.liveTime, to: stale, located: true))
        XCTAssertEqual(buffer.moveTitle(at: buffer.liveTime, to: stale, located: true, replacing: true), [stale])
        XCTAssertEqual(buffer.titles.map(\.title), ["B - Zwei"])
        XCTAssertEqual(buffer.titles.map(\.time), [stale])
    }

    func testMovedTitleShortensTheSectionBeforeIt() {
        var t = AdSegmentTracker(profile: klassikRadio)
        _ = t.addDetected(start: 60, end: 92, titleChanges: [100])
        t.titleMoved(from: 100, to: 94)
        XCTAssertEqual(t.segments[0].end, 94)
        t.titleMoved(from: 94, to: 50)                                          // vor dem Abschnitt: unverändert
        XCTAssertEqual(t.segments[0].end, 94)
    }

    func testTitleDelayIsKeptWithStationAndImproves() throws {
        var d = TitleDelay(samples: [30.2, 31.4, 30.7])
        XCTAssertEqual(d.estimate, 30.7)
        [30.3, 30.4, 30.3, 30.4].forEach { d.add($0) }
        XCTAssertEqual(d.estimate, 30.4)
        [6.1, 6.0, 6.2, 6.1, 6.1].forEach { d.add($0) }                         // Sender hat umgestellt
        XCTAssertEqual(d.estimate, 6.1)

        var station = klassikRadio
        station.titleDelays = d.samples
        let decoded = try JSONDecoder().decode(StationProfile.self, from: JSONEncoder().encode(station))
        XCTAssertEqual(decoded.titleDelays, d.samples)

        var other = station
        other.titleDelays = nil
        XCTAssertEqual([other].keepingTitleDelays(from: [station])[0].titleDelays, d.samples)
        other.streamURL = URL(string: "https://example.com/other")!
        XCTAssertNil([other].keepingTitleDelays(from: [station])[0].titleDelays)
    }

    func testTitleDelayNeedsConsistentMeasurements() {
        var d = TitleDelay()
        d.add(31.2); d.add(31.4)
        XCTAssertNil(d.estimate)
        d.add(30.5)
        XCTAssertEqual(d.estimate, 31.2)
        var swr = TitleDelay()
        for x in [8.7, 18.7, 5.1] { swr.add(x) }
        XCTAssertNil(swr.estimate)
    }

    /// Gemessen: Mitten in „For the Love of a Princess“ nannte Shazam zweimal eine Kopie unter fremdem Namen.
    func testSameSongGoesOnAfterAFalseName() throws {
        var f = SongFollower()
        for w in stride(from: 2560.0, through: 2735, by: 25) { _ = f.add(match("Princess", w - 2557.7, duration: 243.8), window: w, trusted: true) }
        XCTAssertNil(f.add(match("Seguridad", 499, duration: 542), window: 2742))
        XCTAssertEqual(f.add(match("Seguridad", 509, duration: 542), window: 2752)?.resumes, false)
        XCTAssertNil(f.add(match("Princess", 2760.4 - 2557.6, duration: 243.8), window: 2760.4))
        XCTAssertEqual(f.add(match("Princess", 2771 - 2557.6, duration: 243.8), window: 2771)?.resumes, true)
        // Noch einmal von vorn gespielt ist ein neuer Eintrag.
        var again = SongFollower()
        _ = again.add(match("A", 10), window: 10, trusted: true)
        _ = again.add(match("B", 10), window: 210, trusted: true)
        XCTAssertEqual(again.add(match("A", 10), window: 410, trusted: true)?.resumes, false)
    }

    private func match(_ title: String, _ offset: Double, skew: Double = 0, duration: Double? = nil) -> ShazamMatch {
        ShazamMatch(track: RecognizedTrack(title: title, artist: nil, artworkURL: nil, appleMusicURL: nil,
                                           webURL: nil, shazamID: title, duration: duration), offset: offset, skew: skew)
    }

    /// Werte aus dem Programm von Klassik Radio Games: lauter falsche Treffer.
    func testFollowerIgnoresFalseMatches() {
        var f = SongFollower()
        XCTAssertNil(f.add(match("Life", 66.31), window: 180))
        XCTAssertNil(f.add(match("Folding into the Sky", 73.81), window: 190))
        XCTAssertNil(f.add(match("Life", 140.17), window: 195))
        XCTAssertNil(f.add(match("Music 4/6", 30.73), window: 240))
        XCTAssertNil(f.add(match("Music 4/6", 185.06), window: 245))            // gleicher Name, anderer Anfang
        XCTAssertNil(f.current)
        XCTAssertTrue(match("Resurgam", 0, skew: -0.00008).isExact)
        XCTAssertFalse(match("Relaja Tu Vida", 0, skew: -0.0027).isExact)
    }

    func testFollowerStartsSongAfterTwoHits() {
        var f = SongFollower()
        XCTAssertNil(f.add(match("A", 91), window: 0))
        XCTAssertEqual(f.add(match("A", 101), window: 10)?.start, -91)
        XCTAssertNil(f.add(match("A", 111), window: 20))
        XCTAssertNil(f.add(match("B", -5), window: 30))
        XCTAssertNil(f.add(nil, window: 40))                                    // eine Lücke ist erlaubt
        XCTAssertEqual(f.add(match("B", 15), window: 50)?.start, 35)
        XCTAssertEqual(f.current?.hits, 2)
    }

    /// Werte aus dem Programm von Klassik Radio Movie.
    func testSongEndComesFromStartAndLength() throws {
        var f = SongFollower()
        for w in stride(from: 3.0, through: 98, by: 5) {
            _ = f.add(match("Resurgam", w + 91.1, duration: 205.8), window: w)
        }
        _ = f.add(nil, window: 118)
        let start = f.startOfUnknownSong(announced: 117.1, after: match("Resurgam", 0).track, delay: nil, windowLength: 10)
        XCTAssertEqual(try XCTUnwrap(start), 111.3, accuracy: 2)                // dort beginnt „Rose“ wirklich
        // Der nächste Song ohne sein Intro: beginnt am Ende des vorigen.
        _ = f.add(match("Sacrifice", 30), window: 113)
        XCTAssertNotNil(f.add(match("Sacrifice", 40), window: 123))
        XCTAssertEqual(try XCTUnwrap(f.startAfterPrevious(windowLength: 10)), 112.7, accuracy: 0.1)
        // Vom Sender gekürzt: Die Rechnung passt nicht, es zählt, bis wann er zu hören war.
        var cut = SongFollower()
        for w in stride(from: 0.0, through: 50, by: 5) { _ = cut.add(match("A", w, duration: 200), window: w) }
        _ = cut.add(nil, window: 80)
        XCTAssertEqual(cut.startOfUnknownSong(announced: 75, after: match("A", 0).track, delay: nil, windowLength: 10), 60)
    }

    func testChecksLessOftenInsideKnownSongs() {
        var f = SongFollower()
        func next(_ settled: Bool = true) -> Double { f.interval(settled: settled, windowLength: 10) }
        XCTAssertEqual(next(), 5)
        _ = f.add(match("A", 10, duration: 200), window: 10)                    // Anfang 0, Ende 198
        XCTAssertEqual(next(), 5)                                               // noch nicht bestätigt
        _ = f.add(match("A", 20, duration: 200), window: 20)
        XCTAssertEqual(next(), 30)
        XCTAssertEqual(next(false), 5)                                          // Sender kündigt etwas anderes an
        _ = f.add(match("A", 160, duration: 200), window: 160)
        XCTAssertEqual(next(), 18)                                              // kurz vor Schluss wieder oft
        _ = f.add(match("A", 180, duration: 200), window: 180)
        XCTAssertEqual(next(), 5)
        _ = f.add(match("A", 150, duration: 200), window: 190)                  // Lücke im Strom: Anfang verschoben
        XCTAssertEqual(next(), 5)

        var unknown = SongFollower()
        for w in 0..<12 { _ = unknown.add(nil, window: Double(w) * 5) }
        XCTAssertEqual(unknown.interval(settled: false, windowLength: 10), 15)
        unknown.titleChanged()
        XCTAssertEqual(unknown.interval(settled: false, windowLength: 10), 5)
    }

    func testSongCutShortBetweenTwoChecks() {
        var f = SongFollower()
        _ = f.add(match("A", 10, duration: 300), window: 10)
        _ = f.add(match("A", 20, duration: 300), window: 20)
        XCTAssertNil(f.unknownEnd(window: 25))
        XCTAssertEqual(f.unknownEnd(window: 50), 20...50)
        f.stillHeard(match("A", 0).track, window: 35)
        _ = f.add(nil, window: 50)
        XCTAssertNil(f.unknownEnd(window: 55))                                  // schon eingegrenzt
        _ = f.add(nil, window: 70)
        XCTAssertEqual(f.startOfUnknownSong(announced: 65, after: match("A", 0).track, delay: 5, windowLength: 10), 60)
        _ = f.add(match("A", 5, duration: 300), window: 75)
        XCTAssertEqual(f.current?.lastHeard, 75)
    }

    func testOverlappingHitsDoNotConfirmEachOther() {
        var f = SongFollower()
        XCTAssertNil(f.add(match("A", 50), window: 50))
        XCTAssertNil(f.add(match("A", 55), window: 55))                         // halb derselbe Ton
        XCTAssertEqual(f.add(match("A", 60), window: 60)?.firstHeard, 50)
        XCTAssertNotNil(f.add(match("B", 1), window: 65, trusted: true))        // passt zum Sendertitel
    }

    /// Vom iPad: Der vorige Song endet bei 921, der Sender meldet den nächsten bei 981,7 und liegt sonst stets 30,6 s
    /// zu spät. Der Song beginnt also erst bei 951, dazwischen lief Werbung.
    func testGapBetweenTwoSongs() throws {
        var f = SongFollower()
        for w in stride(from: 745.0, through: 905, by: 10) {
            _ = f.add(match("Crysis", w - 732.3, duration: 190.7), window: w)
        }
        for w in stride(from: 915.0, through: 985, by: 5) { _ = f.add(nil, window: w) }
        let known = match("Crysis", 0).track
        let start = try XCTUnwrap(f.startOfUnknownSong(announced: 981.7, after: known, delay: 30.6, windowLength: 10))
        XCTAssertEqual(start, 951.1, accuracy: 0.1)
        let gap = try XCTUnwrap(f.gap(before: start, windowLength: 10))
        XCTAssertEqual(gap.lowerBound, 921, accuracy: 0.1)
        XCTAssertEqual(gap.upperBound, start)
        // Schließt der Song an, gibt es keine Lücke; ohne verlässliche Verspätung gilt das Songende.
        XCTAssertNil(f.gap(before: 924, windowLength: 10))
        XCTAssertEqual(try XCTUnwrap(f.startOfUnknownSong(announced: 981.7, after: known, delay: nil, windowLength: 10)), 921, accuracy: 0.1)
    }

    /// Zwischen zwei Songs zeigt der Sender seinen Namen: Der neue wird für sich geprüft, das Ende des vorigen
    /// bleibt aber bekannt. Zeiten aus einem Protokoll: 10 s Filmzitat zwischen „Passage of Time“ und „Dino Lovers“.
    func testGapIsFoundAcrossTheStationsName() throws {
        var f = SongFollower()
        for w in stride(from: 2145.0, through: 2265, by: 30) {
            _ = f.add(match("Passage of Time", w - 2135.1, duration: 152.1), window: w)
        }
        f.interrupted()
        XCTAssertNil(f.current)
        _ = f.add(nil, window: 2292)
        XCTAssertNotNil(f.add(match("Dino Lovers", 3, duration: 179.3), window: 2300, trusted: true))
        let gap = try XCTUnwrap(f.gap(before: 2297.1, windowLength: 10))
        XCTAssertEqual(gap.lowerBound, 2285.2, accuracy: 0.1)
        XCTAssertEqual(gap.upperBound, 2297.1)
        XCTAssertNil(f.startAfterPrevious(windowLength: 10))                    // dort lief ja keine Musik
        f.interrupted()
    }

    /// Aus einem Protokoll: Filmzitat vor einer Suite. Deren Anfang kennt Shazam nicht, der Sender meldet sie bei 6531,8
    /// und liegt stets 5,9 s zu spät.
    func testGapEndsAtTheAnnouncedSongWhenItsStartIsUnknown() throws {
        var f = SongFollower()
        for w in stride(from: 6385.0, through: 6505, by: 30) {
            _ = f.add(match("Meeting Ruth", w - 6374.6, duration: 142.2), window: w)
        }
        f.interrupted()
        XCTAssertNil(f.gap(announced: 6531.8, delay: 5.9, windowLength: 10))    // noch kein neuer Song
        _ = f.add(nil, window: 6533)
        XCTAssertNotNil(f.add(match("I'm Not a Hero", 95, duration: 394), window: 6546, trusted: true))
        let gap = try XCTUnwrap(f.gap(announced: 6531.8, delay: 5.9, windowLength: 10))
        XCTAssertEqual(gap.lowerBound, 6514.8, accuracy: 0.1)
        XCTAssertEqual(gap.upperBound, 6525.9, accuracy: 0.1)
        // Schließt der gemeldete Song an, ist da keine Lücke.
        XCTAssertNil(f.gap(announced: 6522, delay: 5.9, windowLength: 10))
    }

    func testUnknownSongStartsWhereThePreviousOneEnded() {
        var f = SongFollower()
        for w in stride(from: 60.0, through: 100, by: 10) { _ = f.add(match("A", w + 91), window: w) }
        let a = match("A", 0).track
        func start(_ delay: Double?) -> Double? {
            f.startOfUnknownSong(announced: 130, after: a, delay: delay, windowLength: 10)
        }
        _ = f.add(nil, window: 120)
        XCTAssertNil(start(nil))                                                // noch nicht hinter der Meldung geprüft
        _ = f.add(nil, window: 131)
        XCTAssertEqual(start(nil), 110)
        XCTAssertEqual(start(15), 115)                                          // übliche Verspätung
        XCTAssertEqual(start(40), 110)                                          // aber nie in den vorigen Song hinein
        XCTAssertNil(f.startOfUnknownSong(announced: 130, after: nil, delay: nil, windowLength: 10))
        XCTAssertEqual(f.startOfUnknownSong(announced: 130, after: nil, delay: 30, windowLength: 10), 100)
        _ = f.add(match("A", 222), window: 131)
        XCTAssertNil(start(nil))                                                // Titel kam zu früh
    }

    func testNewSongIsInsertedAfterStationTitle() {
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .skip)
        engine.ingest(title: "Johann Sebastian Bach - Air")
        engine.ingest(frames: Array(repeating: loudFrame(), count: 400))
        XCTAssertEqual(engine.musicRecognized("B", at: 5, newSong: true), 5)
        engine.ingest(title: "B - Zwei")
        let announced = engine.snapshot().titleEvents.last!.time
        XCTAssertEqual(engine.moveTitle(at: announced, to: 5, located: true), [5])
        XCTAssertEqual(engine.snapshot().titleEvents.map(\.title), ["Johann Sebastian Bach - Air", "B - Zwei"])
    }

    /// Filmsuite: Zwischen zwei erkannten Teilen bleibt ein falscher Treffer für Sekunden stehen. Er entfällt und wird übersprungen.
    func testShortSongPieceIsSkipped() throws {
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .skip)
        engine.ingest(title: "Klaus Badelt - Fluch der Karibik / Filmsuite")
        engine.ingest(frames: Array(repeating: loudFrame(), count: 1600))
        XCTAssertEqual(engine.musicRecognized("Klaus Badelt - The Medallion Calls", at: 10, newSong: true), 10)
        XCTAssertEqual(engine.musicRecognized("Baron Music - Summer Night", at: 20, newSong: true), 20)
        XCTAssertEqual(engine.musicRecognized("Klaus Badelt - He's a Pirate", at: 23, newSong: true), 23)

        let piece = try XCTUnwrap(ShortPiece.first(in: engine.snapshot().titleEvents))
        XCTAssertEqual(piece.event.title, "Baron Music - Summer Night")
        XCTAssertEqual(piece.end, 23)
        XCTAssertTrue(engine.removeTitle(at: piece.event.time))
        engine.addNoMusic(start: piece.event.time, end: piece.end)
        let s = engine.snapshot()
        XCTAssertNil(ShortPiece.first(in: s.titleEvents))
        XCTAssertEqual(s.titleEvents.map(\.title).last, "Klaus Badelt - He's a Pirate")
        // Genau dieser Bereich, nicht bis zum nächsten Titel.
        XCTAssertEqual(s.segments.map { [$0.start, $0.end ?? -1] }, [[20, 23]])
    }

    /// Der jüngste Titel läuft noch, der erste hat keinen Anfang im Puffer, Werbung ist ohnehin kurz: Sie bleiben.
    func testShortPieceKeepsFirstLatestAndAds() {
        func info(_ time: Double, _ isAd: Bool = false) -> TitleInfo { TitleInfo(time: time, title: "\(time)", isAd: isAd) }
        XCTAssertNil(ShortPiece.first(in: [info(0), info(2)]))
        XCTAssertNil(ShortPiece.first(in: [info(0), info(100, true), info(102), info(200)]))
        XCTAssertEqual(ShortPiece.first(in: [info(0), info(100, true), info(102), info(105)])?.event.time, 102)
        XCTAssertNil(ShortPiece.first(in: [info(0), info(100), info(105), info(300)]))
    }

    func testRecognizedMusicDoesNotReplaceStationTitle() {
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .skip)
        engine.ingest(title: "Johann Sebastian Bach - Air")
        engine.ingest(frames: Array(repeating: loudFrame(), count: 400))
        XCTAssertNil(engine.musicRecognized("Falsch", at: 5))
        XCTAssertEqual(engine.snapshot().titleEvents.count, 1)
    }

    private func makeEngine(_ mode: SkipMode) -> TimeShiftEngine {
        let engine = TimeShiftEngine(profile: klassikRadio, mode: mode)
        let frame = loudFrame()                                  // ≈ 26 ms
        engine.ingest(title: "Wolfgang Amadeus Mozart - Jupiter")
        engine.ingest(frames: Array(repeating: frame, count: 400))
        engine.ingest(title: "Klassik Radio - Deutschland national")
        engine.ingest(frames: Array(repeating: frame, count: 400))
        engine.addNoMusic(start: engine.snapshot().titleEvents[1].time, end: engine.snapshot().liveTime)
        engine.ingest(title: "Johann Sebastian Bach - Air")
        engine.ingest(frames: Array(repeating: frame, count: 400))
        return engine
    }

    private func drain(_ engine: TimeShiftEngine, limit: Int = .max) -> [AudioFrame] {
        var all: [AudioFrame] = []
        while all.count < limit {
            let f = engine.nextFrames(maxBytes: 8192, maxPackets: 64)
            if f.isEmpty { break }
            all += f
        }
        return all
    }

    func testSkipJumpsOverBufferedAdBlock() {
        let engine = makeEngine(.skip)
        engine.startPlayback(delay: 10_000)
        let frames = drain(engine)
        XCTAssertEqual(frames.count, 800)
        XCTAssertTrue(frames.allSatisfy { $0.data[10] == 0x55 })   // nichts stumm
        XCTAssertEqual(engine.snapshot().skippedCount, 1)
        XCTAssertEqual(engine.snapshot().skippedSeconds, 400 * 1152.0 / 44100, accuracy: 0.01)
    }

    /// Musik 0–10,4 s, Werbung bis 20,9 s, Musik bis 31,3 s: vor dem Schnitt leiser, danach wieder lauter.
    func testFadesAroundACut() {
        let hard = makeEngine(.skip)
        hard.startPlayback(delay: 10_000)
        XCTAssertTrue(drain(hard).allSatisfy { $0.gain == 1 })

        let engine = makeEngine(.skip)
        engine.fade = 2
        engine.setGains([], usual: 0.5)                          // gleichmäßige Lautstärke gilt weiter
        engine.startPlayback(delay: 10_000)
        let gains = drain(engine).map(\.gain)
        XCTAssertEqual(gains.count, 800)                         // nichts fehlt, nichts kommt dazu
        XCTAssertTrue(gains[..<320].allSatisfy { $0 == 0.5 })    // auch der Anfang des Puffers
        XCTAssertTrue(gains[480...].allSatisfy { $0 == 0.5 })
        XCTAssertEqual(gains[400 - 38], 0.25, accuracy: 0.01)    // 1 s vor dem Schnitt
        XCTAssertEqual(gains[400 + 38], 0.25, accuracy: 0.01)
        XCTAssertLessThan(gains[399], 0.01)
        XCTAssertLessThan(gains[400], 0.01)
        XCTAssertGreaterThan(gains[400], 0)
        XCTAssertEqual(gains[320..<400].sorted(by: >), Array(gains[320..<400]))
        XCTAssertEqual(gains[400..<480].sorted(), Array(gains[400..<480]))
    }

    /// Überblenden: Der nächste Song beginnt vor dem Schnitt, der vorige klingt darunter aus.
    func testSongsOverlapAtACut() throws {
        try assertOverlap(2)
        try assertOverlap(10)
    }

    private func assertOverlap(_ length: Double) throws {
        let d = 1152.0 / 44100
        let music = 600      // Frames vor und nach der Sprache, gut 15 s
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .skip)
        engine.ingest(frames: Array(repeating: loudFrame(), count: music + 400 + music))
        engine.addNoMusic(start: Double(music) * d, end: Double(music + 400) * d)
        engine.fade = length
        engine.overlaps = true
        engine.setGains([], usual: 0.5)
        engine.startPlayback(delay: 10_000)
        let frames = drain(engine)
        let mixed = frames.indices.filter { !frames[$0].underneath.isEmpty }
        XCTAssertEqual(Double(mixed.count) * d, length, accuracy: 2 * d)
        XCTAssertEqual(frames.count, 2 * music - mixed.count, accuracy: 1)            // um den Übergang kürzer, sonst fehlt nichts
        XCTAssertEqual(mixed, Array(mixed.first!...mixed.last!))
        XCTAssertEqual(mixed.last!, music - 1, accuracy: 1)                           // endet mit dem vorigen Song
        XCTAssertTrue(frames.indices.allSatisfy { mixed.contains($0) || abs(frames[$0].gain - 0.5) < 0.01 })
        for i in mixed {                                                        // zusammen gleich laut
            XCTAssertEqual(pow(frames[i].gain, 2) + pow(try XCTUnwrap(frames[i].underneath.first).gain, 2), 0.25, accuracy: 0.001)
        }
        XCTAssertLessThan(frames[mixed.first!].gain, 0.02)
        XCTAssertLessThan(try XCTUnwrap(frames[mixed.last!].underneath.first).gain, 0.02)
        XCTAssertEqual(engine.snapshot().skippedCount, 1)
        XCTAssertEqual(engine.snapshot().skippedSeconds, 400 * d, accuracy: 0.05)
    }

    /// Der Player gibt Ungehörtes zurück: Danach kommt genau dasselbe noch einmal, vor und mitten im Übergang.
    func testOverlapIsRepeatedWhenThePlayerGivesBack() throws {
        let d = 1152.0 / 44100
        let whole = makeEngine(.skip), engine = makeEngine(.skip)
        for e in [whole, engine] {
            e.fade = 2
            e.overlaps = true
            e.startPlayback(delay: 10_000)
        }
        let expected = drain(whole).map(\.gain)
        var heard: [Float] = []
        while case let frames = engine.nextFrames(maxBytes: 8192, maxPackets: 7), !frames.isEmpty { heard += frames.map(\.gain) }
        XCTAssertEqual(heard, expected)
        for back in [370, 460] {                                                // so viele Frames vor dem Ende: im und vor dem Übergang
            engine.seek(by: -Double(back) * d)
            let again = drain(engine).map(\.gain)
            XCTAssertEqual(again.count, back, accuracy: 1)
            for (a, b) in zip(again.reversed(), expected.reversed()) { XCTAssertEqual(a, b, accuracy: 0.03) }
        }
    }

    /// Ohne Überlappung, wo es nicht geht: nächster Song noch nicht gepuffert, stumm, oder jemand springt selbst dorthin.
    func testOverlapOnlyWhereItFits() throws {
        let d = 1152.0 / 44100
        func engine(_ mode: SkipMode = .skip, before: Int = 400, music: Int) -> TimeShiftEngine {
            let engine = TimeShiftEngine(profile: klassikRadio, mode: mode)
            engine.ingest(frames: Array(repeating: loudFrame(), count: before + 400 + music))
            engine.addNoMusic(start: Double(before) * d, end: Double(before + 400) * d)
            engine.fade = 2
            engine.overlaps = true
            engine.startPlayback(delay: 10_000)
            return engine
        }
        XCTAssertFalse(drain(engine(music: 400)).allSatisfy(\.underneath.isEmpty))
        XCTAssertTrue(drain(engine(.mute, music: 400)).allSatisfy(\.underneath.isEmpty))
        let short = drain(engine(music: 100))
        XCTAssertTrue(short.allSatisfy(\.underneath.isEmpty))
        XCTAssertEqual(short.count, 500)
        XCTAssertLessThan(short[399].gain, 0.02)                                 // wie bisher aus- und eingeblendet
        for time in [800 * d, 399 * d] {
            let chosen = engine(music: 400)
            chosen.seek(to: time)
            XCTAssertTrue(drain(chosen).allSatisfy(\.underneath.isEmpty))
        }
        // Aufgefüllt wird am Ende des Songs, nicht schon vor dem Übergang.
        let refilling = engine(before: 800, music: 400)
        refilling.refillsAtBreaks = true
        refilling.waitTarget = 60
        XCTAssertTrue(drain(refilling, limit: 900).allSatisfy(\.underneath.isEmpty))
        XCTAssertTrue(refilling.snapshot().isWaiting)
        XCTAssertEqual(try XCTUnwrap(refilling.snapshot().playTime), 800 * d, accuracy: 0.05)
    }

    /// Kurze Musik zwischen zwei Schnitten: Die Übergänge davor und danach berühren sich nicht.
    func testOverlapsAroundShortMusic() {
        let d = 1152.0 / 44100
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .skip)
        engine.ingest(frames: Array(repeating: loudFrame(), count: 1500))
        engine.addNoMusic(start: 400 * d, end: 600 * d)
        engine.blockedSongs = [BlockedSong(start: 700 * d, end: 1000 * d, title: "Weg")]      // dazwischen 2,6 s
        engine.fade = 5
        engine.overlaps = true
        engine.startPlayback(delay: 10_000)
        let frames = drain(engine)
        let mixed = frames.filter { !$0.underneath.isEmpty }.count
        XCTAssertEqual(mixed, 100, accuracy: 4)
        XCTAssertEqual(frames.count, 1000 - mixed, accuracy: 2)
        XCTAssertTrue(engine.drainEvents().contains { if case .note(let text, _) = $0.event { text.contains("Weg") } else { false } })
    }

    /// Stumm: rund um die Stille. Spielen: Es wird nichts geschnitten, also auch nichts geblendet.
    func testFadeFollowsTheMode() {
        let muting = makeEngine(.mute)
        muting.fade = 2
        muting.startPlayback(delay: 10_000)
        let muted = drain(muting).map(\.gain)
        XCTAssertEqual(muted.count, 1200)
        XCTAssertLessThan(muted[399], 0.02)
        XCTAssertLessThan(muted[800], 0.02)
        XCTAssertEqual(muted[1000], 1)

        let playing = makeEngine(.off)
        playing.fade = 2
        playing.startPlayback(delay: 10_000)
        XCTAssertTrue(drain(playing).allSatisfy { $0.gain == 1 })
    }

    /// Auch ein übersprungener Song wird ausgeblendet, samt Sicherheitsabstand davor beginnt es entsprechend früher.
    func testFadesAroundDislikedSongsAndMargins() {
        let d = 1152.0 / 44100
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .off)
        engine.ingest(frames: Array(repeating: loudFrame(), count: 1200))
        engine.fade = 1
        engine.blockedSongs = [BlockedSong(start: 400 * d, end: 800 * d, title: "Weg")]
        engine.startPlayback(delay: 10_000)
        let gains = drain(engine).map(\.gain)
        XCTAssertLessThan(gains.min() ?? 1, 0.02)
        XCTAssertEqual(gains[300], 1)

        let margin = makeEngine(.skip)
        margin.fade = 1
        margin.cutMargin = CutMargin(songEnd: 2, songStart: 0)
        margin.startPlayback(delay: 10_000)
        let earlier = drain(margin).map(\.gain)
        XCTAssertEqual(earlier.count, 800 - 76, accuracy: 1)
        XCTAssertLessThan(earlier[322], 0.05)
    }

    /// 30 s zurück kurz nach einem langen Abschnitt ohne Musik: Es zählt nur Musik, sonst landete der Sprung darin.
    func testSkippingBySecondsCountsOnlyMusic() throws {
        let d = 1152.0 / 44100                                   // Musik 0–10,4 s, Werbung bis 20,9 s, Musik bis 31,3 s
        let play = { (e: TimeShiftEngine) in try XCTUnwrap(e.snapshot().playTime) }
        let engine = makeEngine(.skip)
        engine.startPlayback(delay: 1)
        engine.seek(to: 900 * d)                                 // 2,6 s nach dem Block
        engine.skip(by: -5)
        XCTAssertEqual(try play(engine), 500 * d - 5, accuracy: 0.05)
        engine.skip(by: 5)                                       // und wieder zurück
        XCTAssertEqual(try play(engine), 900 * d, accuracy: 0.1)
        engine.skip(by: -100)
        XCTAssertEqual(try play(engine), 0, accuracy: 0.01)

        engine.cutMargin = CutMargin(songEnd: 1, songStart: 1)                                     // Der Sicherheitsabstand ist auch nicht zu hören.
        engine.seek(to: 900 * d)
        engine.skip(by: -5)
        XCTAssertEqual(try play(engine), 500 * d - 5 - 2, accuracy: 0.05)

        let muting = makeEngine(.mute)                           // Stumm: Der Block läuft mit und zählt.
        muting.startPlayback(delay: 1)
        muting.seek(to: 900 * d)
        muting.skip(by: -5)
        XCTAssertEqual(try play(muting), 900 * d - 5, accuracy: 0.05)
    }

    func testHistoryFollowsStreamOrder() {
        XCTAssertEqual(streamPosition(of: 10, newestFirst: []), 0)
        XCTAssertEqual(streamPosition(of: 500, newestFirst: [400, 100]), 0)          // der Reihe nach: oben
        XCTAssertEqual(streamPosition(of: 200, newestFirst: [400, 100]), 1)          // übersprungen, später gehört: dazwischen
        XCTAssertEqual(streamPosition(of: 50, newestFirst: [400, 100, nil]), 2)      // vor allen, aber über älteren Sitzungen
        XCTAssertEqual(streamPosition(of: 200, newestFirst: [nil, 400, nil, 100]), 2)
        XCTAssertEqual(streamPosition(of: 200, newestFirst: [nil, 100]), 0)          // zurück vom anderen Sender: oben
    }

    /// Ein Song in zwei Teilen ist ein Eintrag; 37 Minuten später dahinter zurückgesprungen, kam der erste Teil noch einmal dazu.
    func testJumpingBackDoesNotRepeatASongOrMixUpTheClock() {
        let noon = Date(timeIntervalSinceReferenceDate: 0)
        func at(_ minutes: Double) -> Date { noon.addingTimeInterval(minutes * 60) }
        let list: [(time: Double?, date: Date)] = [(900, at(0)), (300, at(-2)), (nil, at(-30))]
        let place = { (time: Double, same: Int?) in historyPlace(of: time, now: at(37), newestFirst: list) { $0 == same } }
        XCTAssertEqual(place(700, 0), .existing(0))                 // erster Teil des Songs, der bei 900 weitergeht
        XCTAssertEqual(place(400, 1), .existing(1))                 // weiterer Teil des Songs darunter
        XCTAssertEqual(place(700, nil), .new(1, date: at(0)))       // dazwischen: nicht später als der Song darüber
        XCTAssertEqual(place(100, nil), .new(2, date: at(-2)))
        XCTAssertEqual(place(1200, nil), .new(0, date: at(37)))     // oben: jetzt
        XCTAssertEqual(place(100, 2), .new(2, date: at(-2)))        // anderer Abend, derselbe Song: neuer Eintrag
        XCTAssertEqual(place(2000, 0), .new(0, date: at(37)))       // derselbe Song viel später im Stream
    }

    func testSkippingBackOutOfRunningNoMusic() throws {
        let d = 1152.0 / 44100
        let engine = makeEngine(.skip)
        engine.ingest(title: "Klassik Radio - Deutschland national")
        engine.ingest(frames: Array(repeating: loudFrame(), count: 400))
        engine.addSpeechSegment(start: 1200 * d, end: 1550 * d, ongoing: true)
        engine.startPlayback(delay: 1)
        engine.seek(to: 1500 * d)
        engine.skip(by: -5)
        XCTAssertEqual(try XCTUnwrap(engine.snapshot().playTime), 1200 * d - 5, accuracy: 0.05)
    }

    /// Spielt nah an Live, bis nach 5 s eine Pause beginnt, deren Ende noch nicht gepuffert ist.
    private func engineAtOpenBreak(_ mode: SkipMode = .skip) -> (engine: TimeShiftEngine, play: (Int) -> [Bool]) {
        let second = Int(44100 / 1152.0)
        let engine = TimeShiftEngine(profile: StationProfile(id: "t", name: "T", streamURL: URL(string: "http://t")!), mode: mode)
        let silent = loudFrame().silenced().data
        let play = { (seconds: Int) -> [Bool] in
            engine.ingest(frames: Array(repeating: loudFrame(), count: seconds * second))
            return engine.nextFrames(maxBytes: .max, maxPackets: seconds * second).map { $0.data != silent }
        }
        engine.ingest(frames: Array(repeating: loudFrame(), count: second))
        engine.startPlayback(delay: 1)
        XCTAssertTrue(play(5).allSatisfy { $0 })
        engine.addSpeechSegment(start: 4.9, end: 6, ongoing: true)
        _ = play(1)
        return (engine, play)
    }

    /// Zu nah an Live zum Überspringen: Die Wiedergabe steht, bis hinter der Pause der Vorlauf liegt.
    func testBreakNearLiveWaitsForHeadStart() throws {
        let (engine, play) = engineAtOpenBreak()
        let start = try XCTUnwrap(engine.snapshot().playTime)
        XCTAssertTrue(engine.snapshot().isWaiting)
        let silence = play(20)
        XCTAssertFalse(silence.isEmpty)                          // Stille statt nichts: Sonst hielte iOS die App an
        XCTAssertTrue(silence.allSatisfy { !$0 })
        XCTAssertEqual(try XCTUnwrap(engine.snapshot().playTime), start)
        XCTAssertEqual(engine.playableAhead, 0, accuracy: 0.1)
        engine.addSpeechSegment(start: 4.9, end: 25)
        XCTAssertTrue(play(40).allSatisfy { !$0 })
        XCTAssertTrue(engine.snapshot().isWaiting)
        XCTAssertTrue(play(30).allSatisfy { $0 })                // über 60 s Musik gepuffert
        let after = engine.snapshot()
        XCTAssertFalse(after.isWaiting)
        XCTAssertGreaterThan(try XCTUnwrap(after.playTime), 25)
        XCTAssertEqual(after.skippedCount, 1)
    }

    /// Beim Start läuft eine Pause: Die Musik davor beginnt, bevor sie aus dem Vorlauf rutscht.
    func testStartsWithTheMusicBeforeABreak() {
        let second = Int(44100 / 1152.0)
        let engine = TimeShiftEngine(profile: StationProfile(id: "t", name: "T", streamURL: URL(string: "http://t")!), mode: .skip)
        let buffer = { (seconds: Int) in engine.ingest(frames: Array(repeating: loudFrame(), count: seconds * second)) }
        let canStart = { engine.canStart(delay: 60, minimum: 30) }
        buffer(40)
        XCTAssertTrue(canStart())
        engine.addSpeechSegment(start: 23, end: 39, ongoing: true)
        XCTAssertFalse(canStart())                               // die eingestellte Zeit ist noch nicht um
        XCTAssertTrue(engine.isWithoutMusicAtLive)
        buffer(21)
        XCTAssertTrue(canStart())
        buffer(20)                                               // zu wenig Musik übrig
        XCTAssertFalse(canStart())
        engine.addSpeechSegment(start: 23, end: 80)
        buffer(20)
        XCTAssertFalse(engine.isWithoutMusicAtLive)
        XCTAssertFalse(canStart())                               // nach der Pause zählt wieder die ganze Mindestmenge
        buffer(20)
        XCTAssertTrue(canStart())
    }

    /// 30 s Vorlauf: Eine kurze Ansage darin verhindert den Anfang nicht.
    func testShortHeadStartWithAnAnnouncement() {
        let engine = TimeShiftEngine(profile: StationProfile(id: "t", name: "T", streamURL: URL(string: "http://t")!), mode: .skip)
        engine.ingest(frames: Array(repeating: loudFrame(), count: 31 * Int(44100 / 1152.0)))
        engine.addSpeechSegment(start: 10, end: 15)
        XCTAssertTrue(engine.canStart(delay: 30, minimum: 30))
        engine.addSpeechSegment(start: 3, end: 26)
        XCTAssertFalse(engine.canStart(delay: 30, minimum: 30))
    }

    /// „Abspielen“ kürzt das Warten ab, überspringt die Pause aber trotzdem.
    func testWaitCanBeCutShort() throws {
        let (engine, play) = engineAtOpenBreak()
        engine.endWait()
        XCTAssertTrue(play(10).allSatisfy { !$0 })               // noch keine Musik da
        XCTAssertTrue(engine.snapshot().isWaiting)
        engine.addSpeechSegment(start: 4.9, end: 12)
        XCTAssertTrue(play(20).allSatisfy { !$0 })
        engine.endWait()
        XCTAssertTrue(play(1).allSatisfy { $0 })
        XCTAssertGreaterThan(try XCTUnwrap(engine.snapshot().playTime), 12)
    }

    func testModeChangeEndsWait() throws {
        let (engine, play) = engineAtOpenBreak()
        let start = try XCTUnwrap(engine.snapshot().playTime)
        _ = play(20)
        engine.mode = .off
        XCTAssertTrue(play(5).allSatisfy { $0 })                 // die Pause ab der Stelle, an der es stand
        XCTAssertEqual(try XCTUnwrap(engine.snapshot().playTime), start + 5, accuracy: 0.2)
        XCTAssertFalse(engine.snapshot().isWaiting)
    }

    func testMuteModeNeverWaits() throws {
        let (engine, play) = engineAtOpenBreak(.mute)
        let start = try XCTUnwrap(engine.snapshot().playTime)
        XCTAssertTrue(play(10).allSatisfy { !$0 })
        XCTAssertTrue(engine.snapshot().isMuted)
        XCTAssertFalse(engine.snapshot().isWaiting)
        XCTAssertEqual(try XCTUnwrap(engine.snapshot().playTime), start + 10, accuracy: 0.2)
    }

    /// Fehlalarm: Stellt sich heraus, dass es Musik war, geht es gleich weiter.
    func testWaitEndsWhenItWasMusic() {
        let (engine, play) = engineAtOpenBreak()
        _ = play(5)
        engine.musicHeard(from: 0, to: 12)
        XCTAssertTrue(play(2).allSatisfy { $0 })
    }

    /// Der Player gibt ungehörte Stille zurück: Die Wiedergabestelle bleibt, erst Ton davor zählt.
    func testUnheardSilenceIsNotRewound() throws {
        let (engine, play) = engineAtOpenBreak()
        let start = try XCTUnwrap(engine.snapshot().playTime)
        _ = play(10)
        XCTAssertEqual(try XCTUnwrap(engine.playTime(before: 3)), start, accuracy: 0.05)
        engine.seek(by: -3)
        XCTAssertEqual(try XCTUnwrap(engine.snapshot().playTime), start, accuracy: 0.05)
        XCTAssertTrue(engine.snapshot().isWaiting)
        engine.addSpeechSegment(start: 4.9, end: 15)
        _ = play(70)
        let end = try XCTUnwrap(engine.snapshot().playTime)
        XCTAssertEqual(try XCTUnwrap(engine.playTime(before: 72)), 15, accuracy: 0.2)      // 70 s Musik, 2 s Stille
        XCTAssertEqual(try XCTUnwrap(engine.playTime(before: 30)), end - 30, accuracy: 0.2)
        engine.seek(by: -200)                                    // weiter zurück als alles Gelieferte
        XCTAssertLessThan(try XCTUnwrap(engine.snapshot().playTime), start)
    }

    /// 25 s hinter Live, 12 s später eine Pause von 4 s: Bei 60 s Vorlauf bleibt danach weniger als die Hälfte.
    private func engineAtShortBreak(target: Double = 60) -> (engine: TimeShiftEngine, play: (Int) -> [Bool]) {
        let second = Int(44100 / 1152.0)
        let engine = TimeShiftEngine(profile: StationProfile(id: "t", name: "T", streamURL: URL(string: "http://t")!), mode: .skip)
        engine.waitTarget = target
        engine.refillsAtBreaks = true
        engine.ingest(frames: Array(repeating: loudFrame(), count: 25 * second))
        engine.startPlayback(delay: 25)
        engine.addSpeechSegment(start: 12, end: 16)
        let silent = loudFrame().silenced().data
        return (engine, { seconds in
            engine.ingest(frames: Array(repeating: loudFrame(), count: seconds * second))
            return engine.nextFrames(maxBytes: .max, maxPackets: seconds * second).map { $0.data != silent }
        })
    }

    func testBufferSoundIsTheGrooveUnlessChosenOtherwise() {
        XCTAssertEqual(BufferSound.chosen(nil, beeps: nil), .sound)
        XCTAssertEqual(BufferSound.chosen("off", beeps: true), .off)
        XCTAssertEqual(BufferSound.chosen(nil, beeps: true), .beep)
        XCTAssertEqual(BufferSound.chosen(nil, beeps: false), .off)
    }

    /// Steht die Wiedergabe, kommt der Ton im Strom selbst: gleich nach der Musik, danach Stille.
    func testBeepsWhenTheMusicStops() {
        let heard = [true, false].map { beeps in
            let (engine, play) = engineAtShortBreak()
            engine.waitSound = beeps ? .beep : .off
            let frames = play(11) + play(2) + play(4)      // endet vor der ersten Wiederholung
            XCTAssertTrue(engine.snapshot().isWaiting)
            XCTAssertTrue(frames.suffix(100).allSatisfy { !$0 })
            return frames.filter { $0 }.count
        }
        XCTAssertEqual(heard[0] - heard[1], BufferTone.frames(like: loudFrame()).count)
    }

    /// Nach dem Neuansetzen verwirft der Player den Anfang des Stroms und holt ihn neu: Der Ton darf dabei nicht verloren gehen.
    func testBeepIsRepeatedWhenThePlayerDropsTheStart() {
        let (engine, play) = engineAtShortBreak()
        engine.waitSound = .beep
        _ = play(11)
        engine.addSpeechSegment(start: 30, end: 60)
        engine.seek(to: 34)
        let tone = BufferTone.frames(like: loudFrame()).count
        XCTAssertTrue(engine.nextFrames(maxBytes: .max, maxPackets: 1).isEmpty)      // ab hier steht sie
        XCTAssertTrue(engine.snapshot().isWaiting)
        let silent = loudFrame().silenced().data
        func beeps(_ count: Int) -> Int { engine.nextFrames(maxBytes: .max, maxPackets: count).filter { $0.data != silent }.count }
        for dropped in [20, 30] {
            _ = beeps(dropped)
            engine.seek(by: -Double(dropped) * loudFrame().duration)
        }
        XCTAssertEqual(beeps(100), tone)
        XCTAssertEqual(beeps(100), 0)
    }

    /// Der Sound beim Nachpuffern läuft ohne Lücke weiter, auch wenn der Player etwas zurückgibt. Kann die Ausgabe nicht mischen, piept es.
    func testSoundPlaysWhileBuffering() {
        let (engine, play) = engineAtShortBreak()
        engine.waitSound = .sound
        engine.overlaps = true
        _ = play(11)
        engine.addSpeechSegment(start: 30, end: 60)
        engine.seek(to: 34)
        XCTAssertTrue(engine.nextFrames(maxBytes: .max, maxPackets: 1).isEmpty)
        let silent = loudFrame().silenced().data, d = loudFrame().duration
        func next(_ count: Int) -> [AudioFrame] { engine.nextFrames(maxBytes: .max, maxPackets: count) }
        var times = next(100).map(\.loopTime)
        XCTAssertEqual(times.prefix { $0 == nil }.count, Int((BufferLoop.delay / d).rounded(.up)))
        engine.seek(by: -40 * d)
        times = times.dropLast(40) + next(500).map(\.loopTime)
        for (i, time) in times.enumerated() where time != nil { XCTAssertEqual(time!, Double(i) * d - BufferLoop.delay, accuracy: 0.001) }
        XCTAssertTrue(next(400).allSatisfy { $0.data == silent && $0.loopTime != nil })
        engine.overlaps = false
        XCTAssertTrue(next(400).contains { $0.data != silent && $0.loopTime == nil })
        engine.waitSound = .off
        XCTAssertTrue(next(400).allSatisfy { $0.data == silent && $0.loopTime == nil })
    }

    /// Vor dem ersten Start: Der Ton läuft schon, und die Musik schließt ohne neues Ansetzen daran an.
    func testSoundPlaysBeforeTheStart() throws {
        let silent = loudFrame().silenced().data, d = loudFrame().duration
        func engine() -> TimeShiftEngine {
            let engine = TimeShiftEngine(profile: StationProfile(id: "t", name: "T", streamURL: URL(string: "http://t")!), mode: .skip)
            engine.waitSound = .sound
            engine.overlaps = true
            engine.beginInitialWait()
            XCTAssertTrue(engine.nextFrames(maxBytes: .max, maxPackets: 10).isEmpty)      // noch nichts gepuffert
            engine.ingest(frames: Array(repeating: loudFrame(), count: Int(40 / d)))
            XCTAssertTrue(engine.nextFrames(maxBytes: .max, maxPackets: 10).isEmpty)      // niemand wartet
            engine.beginInitialWait()
            return engine
        }
        let waiting = engine()
        _ = waiting.nextFrames(maxBytes: .max, maxPackets: 300)
        waiting.seek(by: -100 * d)      // Probe-Verbindung des Players
        let next = waiting.nextFrames(maxBytes: .max, maxPackets: 100)
        XCTAssertEqual(try XCTUnwrap(next.first?.loopTime), 200 * d - BufferLoop.delay, accuracy: 0.001)
        XCTAssertTrue(next.allSatisfy { $0.data == silent })
        XCTAssertFalse(waiting.isPlaybackActive)
        XCTAssertFalse(waiting.snapshot().isWaiting)

        waiting.startPlayback(delay: 30, continuing: true)
        let start = try XCTUnwrap(waiting.snapshot().playTime)
        XCTAssertFalse(waiting.snapshot().isWaiting)
        XCTAssertTrue(waiting.nextFrames(maxBytes: .max, maxPackets: 100).allSatisfy { $0.data != silent && $0.loopTime == nil })
        // Pause: 2 s Musik und 3 s Ton waren noch nicht zu hören. Zurück geht es nur bis zum Anfang der Musik.
        XCTAssertEqual(try XCTUnwrap(waiting.playTime(before: 100 * d + 3)), start, accuracy: 0.03)
        waiting.seek(by: -(100 * d + 3))
        XCTAssertEqual(try XCTUnwrap(waiting.snapshot().playTime), start, accuracy: 0.03)
        XCTAssertTrue(waiting.nextFrames(maxBytes: .max, maxPackets: 10).allSatisfy { $0.data != silent })

        let pressed = engine()      // „Abspielen“ gedrückt: neu angesetzt, gleich Musik
        _ = pressed.nextFrames(maxBytes: .max, maxPackets: 100)
        pressed.startPlayback(delay: 30)
        XCTAssertTrue(pressed.nextFrames(maxBytes: .max, maxPackets: 10).allSatisfy { $0.data != silent })

        let ended = engine()
        ended.endInitialWait()
        XCTAssertTrue(ended.nextFrames(maxBytes: .max, maxPackets: 10).isEmpty)
    }

    /// Ohne Ton: Stille hält die App im Hintergrund wach, bis die Musik beginnt.
    func testSilencePlaysBeforeTheStart() {
        let silent = loudFrame().silenced().data
        let engine = TimeShiftEngine(profile: StationProfile(id: "t", name: "T", streamURL: URL(string: "http://t")!), mode: .skip)
        engine.waitSound = .off
        engine.ingest(frames: Array(repeating: loudFrame(), count: Int(40 / loudFrame().duration)))
        engine.beginInitialWait()
        let waiting = engine.nextFrames(maxBytes: .max, maxPackets: 1000)
        XCTAssertEqual(waiting.count, 1000)
        XCTAssertTrue(waiting.allSatisfy { $0.data == silent && $0.loopTime == nil })
        engine.startPlayback(delay: 30, continuing: true)
        XCTAssertTrue(engine.nextFrames(maxBytes: .max, maxPackets: 100).allSatisfy { $0.data != silent })
    }

    /// Solange nachgepuffert wird, kommt der Ton alle 5 s wieder.
    func testBeepIsRepeatedWhileBuffering() {
        let (engine, play) = engineAtShortBreak()
        engine.waitSound = .beep
        _ = play(11)
        engine.addSpeechSegment(start: 30, end: 60)
        engine.seek(to: 34)
        XCTAssertTrue(engine.nextFrames(maxBytes: .max, maxPackets: 1).isEmpty)
        let silent = loudFrame().silenced().data, d = loudFrame().duration
        var frames: [Bool] = []
        while Double(frames.count) * d < 14 { frames += engine.nextFrames(maxBytes: .max, maxPackets: 7).map { $0.data != silent } }
        let starts = frames.indices.filter { frames[$0] && ($0 == 0 || !frames[$0 - 1]) }.map { Double($0) * d }
        XCTAssertEqual(starts.count, 3)
        for (start, expected) in zip(starts, [0.3, 5.3, 10.3]) { XCTAssertEqual(start, expected, accuracy: 0.1) }
        XCTAssertEqual(frames.filter { $0 }.count, 3 * BufferTone.frames(like: loudFrame()).count)
    }

    /// Weniger als der halbe Vorlauf übrig: An der Pause auffüllen, bis er wieder ganz da ist, dann mit dem Song weiter.
    func testRefillsAtABreakBelowHalfTheHeadStart() throws {
        let (engine, play) = engineAtShortBreak()
        XCTAssertTrue(play(11).allSatisfy { $0 })                // nie mitten in der Musik
        XCTAssertFalse(engine.snapshot().isWaiting)
        _ = play(2)
        XCTAssertTrue(engine.snapshot().isWaiting)
        XCTAssertEqual(try XCTUnwrap(engine.snapshot().playTime), 11.5, accuracy: 1)
        XCTAssertTrue(play(38).allSatisfy { !$0 })
        XCTAssertGreaterThan(engine.playableAhead, 55)
        XCTAssertTrue(engine.snapshot().isWaiting)
        XCTAssertTrue(play(4).allSatisfy { $0 })                 // über 60 s Musik gepuffert
        let after = engine.snapshot()
        XCTAssertFalse(after.isWaiting)
        XCTAssertGreaterThan(try XCTUnwrap(after.playTime), 16)
        XCTAssertEqual(after.skippedCount, 1)
    }

    func testNoRefillWithEnoughHeadStart() {
        let (engine, play) = engineAtShortBreak(target: 30)      // 21 s bleiben, die Hälfte wären 15
        XCTAssertTrue(play(20).allSatisfy { $0 })
        XCTAssertEqual(engine.snapshot().skippedCount, 1)
    }

    /// Nichts kommt nach, oder jemand ist gerade erst hierher gesprungen: gleich weiter.
    func testNoRefillWhileStreamingIsPausedOrRightAfterAJump() {
        let (paused, playPaused) = engineAtShortBreak()
        paused.refillsAtBreaks = false
        XCTAssertTrue(playPaused(20).allSatisfy { $0 })
        let (jumped, playJumped) = engineAtShortBreak()
        jumped.seek(to: 8)
        XCTAssertTrue(playJumped(10).allSatisfy { $0 })
        XCTAssertFalse(jumped.snapshot().isWaiting)
    }

    /// „Abspielen“ geht gleich weiter, und die nächste Ansage kurz danach hält nicht wieder an.
    func testRefillCanBeCutShort() {
        let (engine, play) = engineAtShortBreak()
        _ = play(15)
        XCTAssertTrue(engine.snapshot().isWaiting)
        engine.addSpeechSegment(start: 25, end: 28)
        engine.endWait()
        XCTAssertTrue(play(15).allSatisfy { $0 })
        XCTAssertFalse(engine.snapshot().isWaiting)
        XCTAssertEqual(engine.snapshot().skippedCount, 2)
    }

    /// Ein Songanfang liegt meist mitten in einem Frame. Ein Sprung dorthin darf nicht kurz den Song davor (und sein Cover) zeigen.
    func testSeekingToASongShowsThatSong() {
        let d = 1152.0 / 44100
        let engine = TimeShiftEngine(profile: StationProfile(id: "t", name: "T", streamURL: URL(string: "http://t")!), mode: .skip)
        for (title, count) in [("A - Eins", 1000), ("B - Zwei", 1000), ("C - Drei", 1000)] {
            engine.ingest(title: title)
            engine.ingest(frames: Array(repeating: loudFrame(), count: count))
        }
        engine.moveTitle(at: engine.snapshot().titleEvents[1].time, to: 990.4 * d, located: true)
        engine.startPlayback(delay: 5)
        let start = engine.snapshot().titleEvents[1].time
        XCTAssertEqual(start, 990.4 * d, accuracy: 0.001)
        engine.seek(to: start)
        XCTAssertEqual(engine.snapshot().currentTitle?.title, "B - Zwei")
        XCTAssertEqual(engine.snapshot().playTime ?? 0, start, accuracy: 0.03)
    }

    /// Wer selbst springt, beendet das Warten.
    func testSeekingEndsWait() throws {
        let (engine, play) = engineAtOpenBreak()
        _ = play(10)
        engine.seek(to: 1)
        XCTAssertFalse(engine.snapshot().isWaiting)
        XCTAssertTrue(engine.nextFrames(maxBytes: .max, maxPackets: 50).allSatisfy { $0.data != loudFrame().silenced().data })
    }

    /// Schon ausgelieferter, aber ungehörter Ton reicht über einen übersprungenen Block: Es geht an die gehörte Stelle zurück.
    func testUnheardAudioIsRewoundAcrossSkippedSection() throws {
        let d = 1152.0 / 44100
        let engine = makeEngine(.skip)
        engine.startPlayback(delay: 1)
        engine.seek(to: 300 * d)
        XCTAssertEqual(engine.nextFrames(maxBytes: 1 << 20, maxPackets: 200).count, 200)
        XCTAssertEqual(try XCTUnwrap(engine.snapshot().playTime), 900 * d, accuracy: 0.05)
        engine.seek(by: -150 * d)                                // gehört sind nur 50 Frames
        XCTAssertEqual(try XCTUnwrap(engine.snapshot().playTime), 350 * d, accuracy: 0.05)
    }

    func testPlayableDurationLeavesOutSkippedSections() {
        let d = 1152.0 / 44100
        let skip = makeEngine(.skip)                             // 400 Frames Musik, 400 Werbung, 400 Musik
        XCTAssertEqual(skip.playableDuration(delay: 10_000), 800 * d, accuracy: 0.01)
        XCTAssertEqual(skip.playableDuration(delay: 600 * d), 400 * d, accuracy: 0.01)
        skip.cutMargin = CutMargin(songEnd: 1, songStart: 1)
        XCTAssertEqual(skip.playableDuration(delay: 10_000), 800 * d - 2, accuracy: 0.01)
        skip.ingest(title: "Klassik Radio - Deutschland national")   // laufende Werbung zählt nicht
        skip.ingest(frames: Array(repeating: loudFrame(), count: 400))
        skip.addSpeechSegment(start: 1200 * d, end: 1550 * d, ongoing: true)
        XCTAssertEqual(skip.playableDuration(delay: 10_000), 800 * d - 3, accuracy: 0.01)
        XCTAssertEqual(makeEngine(.mute).playableDuration(delay: 10_000), 1200 * d, accuracy: 0.01)
    }

    func testDelayBeforePlaybackIsTheOneItWouldStartWith() {
        let total = 1200 * 1152.0 / 44100
        let engine = makeEngine(.skip)
        XCTAssertEqual(EngineSnapshot().delay(startDelay: 30), 0)
        XCTAssertEqual(engine.snapshot().delay(startDelay: 10_000), total, accuracy: 0.01)   // nur das Gepufferte
        let expected = engine.snapshot().delay(startDelay: 10)
        XCTAssertEqual(expected, 10)
        engine.startPlayback(delay: 10)
        XCTAssertEqual(engine.snapshot().delay ?? 0, expected, accuracy: 0.03)
        engine.startPlayback(delay: 5)                             // läuft sie, zählt die Wiedergabeposition
        XCTAssertEqual(engine.snapshot().delay(startDelay: 10), 5, accuracy: 0.03)
    }

    /// Kommt während laufender Sprache ein zweiter Abschnitt dazu, der etwas früher beginnt (Lücke zwischen zwei
    /// Songs), schließt das Ende der Sprache trotzdem den offenen Abschnitt (gemessen: danach blieb alles stumm).
    func testOpenSpeechClosesAfterOverlappingGap() {
        var t = AdSegmentTracker(profile: klassikRadio)
        _ = t.addDetected(start: 723, end: 740, ongoing: true)
        _ = t.addDetected(start: 722, end: 770)
        _ = t.addDetected(start: 723, end: 768)
        XCTAssertFalse(t.segments.contains { $0.end == nil })
        XCTAssertEqual(SkipPolicy.decide(time: 800, segments: t.segments, liveTime: 900, mode: .skip), .play)
    }

    /// Moderation beginnt über dem Ende eines Songs und gilt erst später als eindeutig: Der zuerst gemeldete Abschnitt fing
    /// später an und darf nicht offen zurückbleiben.
    func testSpeechThatTurnsCertainLeavesNothingOpen() {
        var t = AdSegmentTracker(profile: klassikRadio)
        t.musicHeard(from: 50, to: 103)
        _ = t.addDetected(start: 100, end: 112, ongoing: true)
        XCTAssertEqual(t.segments.map(\.start), [103])
        _ = t.addDetected(start: 100, end: 121, ongoing: true, certain: true)
        _ = t.addDetected(start: 100, end: 130, certain: true)
        XCTAssertEqual(t.segments.map(\.start), [100])
        XCTAssertEqual(t.segments.map(\.end), [130])
        XCTAssertEqual(SkipPolicy.decide(time: 140, segments: t.segments, liveTime: 300, mode: .skip), .play)
    }

    func testTitleMatchesOnlyWholeWords() {
        func matches(_ title: String, _ stream: String) -> Bool { RecognizedTrack(title: title, artist: nil, artworkURL: nil, appleMusicURL: nil, webURL: nil, shazamID: nil).matches(stream) }
        XCTAssertFalse(matches("One", "Rolling Stones - Angie"))
        XCTAssertFalse(matches("If", "Jennifer Rush - Destiny"))
        XCTAssertTrue(matches("One", "U2 - One"))
        XCTAssertTrue(matches("One", "Rolling Stones - One"))
        XCTAssertTrue(matches("One (Remastered)", "U2 – ONE!"))
        XCTAssertTrue(matches("Bohemian Rhapsody", "Queen - Bohemian Rhapsody"))       // gekürzt auf 12 Zeichen
        XCTAssertTrue(matches("Für Elise", "Beethoven: Für Elise"))
    }

    /// Das Update kommt an die Stelle der alten App; klappt das Kopieren nicht, bleibt die alte. Übrig bleibt nichts.
    func testUpdateSwapsTheAppOrKeepsTheOldOne() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("swap '\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = folder.appendingPathComponent("My App.app"), new = folder.appendingPathComponent("download/My App.app")
        func write(_ text: String, to app: URL) throws {
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            try text.write(to: app.appendingPathComponent("version"), atomically: true, encoding: .utf8)
        }
        func swap() throws -> String {
            let p = try Updates.startSwap(old: old, new: new, pid: 99_999_999, cleanup: new.deletingLastPathComponent(), relaunch: false)
            p.waitUntilExit()
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["My App.app"])
            return try String(contentsOf: old.appendingPathComponent("version"), encoding: .utf8)
        }
        try write("1", to: old)
        XCTAssertEqual(try swap(), "1")      // kein Download da
        try write("2", to: new)
        XCTAssertEqual(try swap(), "2")
    }

    /// Nach einem Verbindungsabriss meldet der Sender den laufenden Titel noch einmal: Der Song bleibt ein Eintrag.
    func testSameTitleAfterReconnectIsOneSong() {
        let engine = TimeShiftEngine(profile: StationProfile(id: "t", name: "T", streamURL: URL(string: "http://t")!), mode: .skip)
        let titles = { engine.snapshot().titleEvents.map(\.title) }
        engine.ingest(title: "A - Eins")
        engine.ingest(frames: Array(repeating: loudFrame(), count: 1000))
        engine.ingest(title: "A - Eins")
        XCTAssertEqual(titles(), ["A - Eins"])
        engine.ingest(frames: Array(repeating: loudFrame(), count: 1000))
        engine.ingest(title: "B - Zwei")
        XCTAssertEqual(titles(), ["A - Eins", "B - Zwei"])
    }

    /// Puffer leer, weil das Netz weg ist: Es kommt Stille, damit iOS die App nicht anhält, und danach geht es genau dort weiter.
    func testSilenceAtTheLiveEndKeepsThePlace() throws {
        let second = Int(44100 / 1152.0)
        let engine = TimeShiftEngine(profile: StationProfile(id: "t", name: "T", streamURL: URL(string: "http://t")!), mode: .skip)
        XCTAssertTrue(engine.silenceAtLiveEnd(seconds: 2).isEmpty)
        engine.ingest(frames: Array(repeating: loudFrame(), count: 10 * second))
        engine.startPlayback(delay: 5)
        XCTAssertTrue(engine.silenceAtLiveEnd(seconds: 2).isEmpty)               // es ist noch Musik da
        let music = { engine.nextFrames(maxBytes: .max, maxPackets: 100 * second).count }
        XCTAssertGreaterThan(music(), 0)
        let end = try XCTUnwrap(engine.snapshot().playTime)
        let silent = loudFrame().silenced().data
        for _ in 0..<3 {
            let silence = engine.silenceAtLiveEnd(seconds: 2)
            XCTAssertEqual(silence.reduce(0) { $0 + $1.duration }, 2, accuracy: 0.05)
            XCTAssertTrue(silence.allSatisfy { $0.data == silent })
        }
        XCTAssertFalse(engine.snapshot().isWaiting)                              // der Pause-Knopf bleibt bedienbar
        XCTAssertEqual(try XCTUnwrap(engine.playTime(before: 3)), end, accuracy: 0.05)
        engine.seek(by: -3)                                                      // ungehörte Stille: nichts doppelt
        XCTAssertEqual(try XCTUnwrap(engine.snapshot().playTime), end, accuracy: 0.05)
        engine.ingest(frames: Array(repeating: loudFrame(), count: 5 * second))
        XCTAssertEqual(music(), 5 * second)
        XCTAssertEqual(try XCTUnwrap(engine.playTime(before: 5)), end, accuracy: 0.1)
        // Beginnt danach eine Pause, wartet sie wie immer.
        engine.addSpeechSegment(start: engine.snapshot().liveTime - 0.1, end: engine.snapshot().liveTime + 1, ongoing: true)
        _ = engine.silenceAtLiveEnd(seconds: 2)
        engine.ingest(frames: Array(repeating: loudFrame(), count: second))
        _ = music()
        XCTAssertTrue(engine.snapshot().isWaiting)
    }

    /// Dieselbe Pause, zweimal erkannt, zählt in „Keine Musik“ einmal; was noch kommt, zählt schon mit.
    func testSkipsMergeOverlappingSections() {
        var s = EngineSnapshot()
        s.liveTime = 400
        s.segments = [AdSegment(id: 1, start: 100, end: 163, detectedAt: 100),
                      AdSegment(id: 2, start: 102, end: 165, detectedAt: 102),
                      AdSegment(id: 3, start: 200, end: 240, detectedAt: 200),
                      AdSegment(id: 4, start: 380, end: nil, detectedAt: 380)]
        XCTAssertEqual(s.skips, [100...165, 200...240, 380...400])
        XCTAssertEqual(s.skipsDuration, 125)
    }

    func testEachSectionCountsAsSkippedOnce() {
        let engine = makeEngine(.skip)
        engine.startPlayback(delay: 10_000)
        _ = drain(engine)
        let first = engine.snapshot()
        XCTAssertEqual(first.skippedCount, 1)
        for start in [0.0, 12, 15] {                               // zurück, auch mitten in den Abschnitt
            engine.seek(to: start)
            _ = drain(engine)
        }
        let again = engine.snapshot()
        XCTAssertEqual(again.skippedCount, 1)
        XCTAssertEqual(again.skippedSeconds, first.skippedSeconds, accuracy: 0.05)
        XCTAssertGreaterThan(again.jumps, first.jumps)
        let events = engine.drainEvents().filter { if case .skipped = $0.event { true } else { false } }
        XCTAssertEqual(events.count, 1)
    }

    func testTitleIsPostponedWhileThePreviousSongContinues() {
        var buffer = TimeShiftBuffer(capacity: 1000)
        buffer.addTitle("A")
        for _ in 0..<1000 { buffer.append(loudFrame()) }
        buffer.addTitle("B")
        let announced = buffer.liveTime
        for _ in 0..<4000 { buffer.append(loudFrame()) }
        XCTAssertFalse(buffer.postponeTitle(at: announced, to: announced - 5))
        XCTAssertTrue(buffer.postponeTitle(at: announced, to: announced + 40))
        XCTAssertEqual(buffer.title(at: announced + 39), "A")
        XCTAssertEqual(buffer.titles.last?.time, announced + 40)
        XCTAssertEqual(buffer.titles.last?.postponed, true)
        XCTAssertNotNil(buffer.moveTitle(at: announced + 40, to: announced + 30, located: true))   // später genau gefunden
        XCTAssertTrue(buffer.removeTitle(at: announced + 30))
        XCTAssertEqual(buffer.title(at: buffer.liveTime), "A")
        XCTAssertFalse(buffer.removeTitle(at: 0))
    }

    func testSongIsReachableOnlyWithinTheBuffer() {
        var progress = SongProgress(position: 60, duration: 200, start: 1000)
        XCTAssertEqual(progress.reachable, 0...200)
        progress.limit(to: 1030, 1100)                                   // eingestiegen bei 0:30, live bei 1:40
        XCTAssertEqual(progress.reachable, 30...100)
        progress.limit(to: 900, 1300)
        XCTAssertEqual(progress.reachable, 0...200)
        progress.limit(to: 1100, 1090)
        XCTAssertEqual(progress.reachable, 100...100)
    }

    func testSongPositionFollowsTheNearestMatch() {
        func track(_ title: String, _ duration: Double?) -> RecognizedTrack {
            RecognizedTrack(title: title, artist: nil, artworkURL: nil, appleMusicURL: nil, webURL: nil, shazamID: nil, duration: duration)
        }
        let song = track("A", 200)
        var positions = SongPositions()
        XCTAssertNil(positions.progress(of: song, at: 100))
        positions.add(ShazamMatch(track: song, offset: 30, skew: 0.01), window: 100)            // verstimmt: zählt nicht
        positions.add(ShazamMatch(track: track("B", nil), offset: 30, skew: 0), window: 100)    // Länge unbekannt
        XCTAssertNil(positions.progress(of: song, at: 100))
        XCTAssertNil(positions.progress(of: track("B", nil), at: 100))
        positions.add(ShazamMatch(track: song, offset: 30, skew: 0), window: 100)
        XCTAssertEqual(positions.progress(of: song, at: 120)?.position, 50)
        XCTAssertEqual(positions.progress(of: song, at: 120)?.duration, 200)
        XCTAssertNil(positions.progress(of: song, at: 60))                                      // vor dem Song
        XCTAssertNil(positions.progress(of: song, at: 300))                                     // danach
        positions.add(ShazamMatch(track: song, offset: 90, skew: 0), window: 140)               // der Sender hat 20 s gekürzt
        XCTAssertEqual(positions.progress(of: song, at: 145)?.position, 95)
        XCTAssertEqual(positions.progress(of: song, at: 110)?.position, 40)
    }

    func testPositionRecheckWaitsAndStops() {
        var check = PositionRecheck()
        XCTAssertFalse(check.isDue(song: 100, heard: 110, missing: true))   // Leiste fehlt: erst warten
        XCTAssertFalse(check.isDue(song: 100, heard: 115, missing: true))
        XCTAssertTrue(check.isDue(song: 100, heard: 120, missing: true))    // nach 10 s nachhören
        XCTAssertFalse(check.isDue(song: 100, heard: 130, missing: true))
        XCTAssertTrue(check.isDue(song: 100, heard: 140, missing: true))    // zweiter Versuch 20 s später
        XCTAssertFalse(check.isDue(song: 100, heard: 200, missing: true))   // dann nicht mehr
        XCTAssertFalse(check.isDue(song: 300, heard: 300, missing: false))  // nächster Song mit Leiste
        XCTAssertFalse(check.isDue(song: 300, heard: 400, missing: true))   // Leiste fehlt jetzt (nach Pause): wieder warten
        XCTAssertTrue(check.isDue(song: 300, heard: 410, missing: true))
    }

    func testSteadyDelayHoldsStillWhilePlaying() {
        var delay = SteadyDelay()
        let start = Date(timeIntervalSince1970: 0)
        func measure(_ value: Double, at t: Double, steady: Bool = true, jumped: Bool = false) -> Double? {
            delay.update(value, steady: steady, jumped: jumped, now: start.addingTimeInterval(t))
            return delay.value
        }
        XCTAssertEqual(measure(60, at: 0), 60)
        XCTAssertEqual(measure(61.8, at: 1), 60)                   // Schwankung
        XCTAssertEqual(measure(58.3, at: 2), 60)
        XCTAssertEqual(measure(55, at: 3), 60)                     // kurzer Ausreißer
        XCTAssertEqual(measure(60.5, at: 4), 60)
        XCTAssertEqual(measure(55, at: 5), 60)
        XCTAssertEqual(measure(55, at: 8), 55)                     // hält an
        XCTAssertEqual(measure(20, at: 9, jumped: true), 20)       // Werbung übersprungen
        XCTAssertEqual(measure(19.7, at: 10, steady: false), 19.7) // Puffern aus: läuft mit
    }

    func testMuteSilencesAdBlock() {
        let engine = makeEngine(.mute)
        engine.startPlayback(delay: 10_000)
        let frames = drain(engine)
        XCTAssertEqual(frames.count, 1200)
        XCTAssertEqual(frames.filter { $0.data[10] == 0 }.count, 400)
    }

    /// Es bleibt immer die ganze Länge erhalten, egal wo gehört wird; nur das Älteste fällt weg.
    func testBufferKeepsItsFullLengthWhereverYouListen() {
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .off, maxBuffer: 40)
        let d = 1152.0 / 44100
        let second = Int((1 / d).rounded(.up))
        engine.ingest(frames: Array(repeating: loudFrame(), count: 15 * second))
        engine.startPlayback(delay: 10)
        engine.ingest(frames: Array(repeating: loudFrame(), count: 20 * second))
        engine.goLive()                                     // bis Live vorgesprungen: Das Alte bleibt trotzdem
        engine.ingest(frames: Array(repeating: loudFrame(), count: second))
        var s = engine.snapshot()
        XCTAssertEqual(s.oldestTime, 0)
        engine.ingest(frames: Array(repeating: loudFrame(), count: 20 * second))
        s = engine.snapshot()
        XCTAssertEqual(s.liveTime - s.oldestTime, 40, accuracy: 8)
        XCTAssertEqual(s.capacity, 40)
    }

    /// Kleinerer Puffer im laufenden Betrieb: Der Rest fällt sofort weg, die Wiedergabe rückt an den Anfang.
    func testMaxBufferShrinksWhilePlaying() {
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .off, maxBuffer: 80)
        XCTAssertEqual(engine.snapshot().capacity, 80)
        let second = Int((44100.0 / 1152).rounded(.up))
        engine.ingest(frames: Array(repeating: loudFrame(), count: 35 * second))
        engine.startPlayback(delay: 30)
        engine.setMaxBuffer(40)
        XCTAssertEqual(engine.snapshot().delay ?? 0, 30, accuracy: 1)                    // passt noch, nichts springt
        engine.setMaxBuffer(20)
        let s = engine.snapshot()
        XCTAssertEqual(s.capacity, 20)
        XCTAssertEqual(s.bufferedDuration, 20, accuracy: 0.1)
        XCTAssertEqual(s.delay ?? 0, 20, accuracy: 0.1)
        XCTAssertFalse(engine.nextFrames(maxBytes: 4096, maxPackets: 4).isEmpty)
    }

    func testAudioRangeDoesNotMoveCursor() {
        let engine = makeEngine(.off)
        let d = 1152.0 / 44100
        XCTAssertEqual(engine.audio(from: 0, to: 99.5 * d).count, 100)
        XCTAssertNil(engine.snapshot().playTime)
    }

    func testSplitStreamTitle() {
        XCTAssertEqual(splitStreamTitle("Claude Debussy - Clair de lune").main, "Clair de lune")
        XCTAssertEqual(splitStreamTitle("Claude Debussy - Clair de lune").secondary, "Claude Debussy")
        XCTAssertNil(splitStreamTitle("Games Music").secondary)
    }

    func testStationProfileDecodesWithMissingFields() throws {
        let json = #"[{"id":"x","name":"X","streamURL":"https://example.com/s"}]"#
        let p = try JSONDecoder().decode([StationProfile].self, from: Data(json.utf8))
        XCTAssertFalse(p[0].isFavorite)
        // Bis 1.2.74 stand die Puffergröße bei jedem Sender: Solche Dateien bleiben lesbar.
        let old = #"[{"id":"x","name":"X","streamURL":"https://example.com/s","bufferCapacity":3600}]"#
        XCTAssertEqual(try JSONDecoder().decode([StationProfile].self, from: Data(old.utf8)), p)
    }

    func testEventsAreLogged() {
        let engine = makeEngine(.skip)
        let kinds = engine.drainEvents().map(\.event.kind)
        XCTAssertEqual(kinds, ["TITEL", "TITEL", "WERBUNG_ENDE", "TITEL"])
        XCTAssertTrue(engine.drainEvents().isEmpty)
    }
}

final class IdleStreamLimitTests: XCTestCase {
    func testExceededOnlyAfterFiveUninterruptedMinutes() {
        var limit = IdleStreamLimit()
        let t = Date(timeIntervalSince1970: 0)
        XCTAssertFalse(limit.isExceeded(idle: true, now: t))
        XCTAssertFalse(limit.isExceeded(idle: true, now: t + 299))
        XCTAssertTrue(limit.isExceeded(idle: true, now: t + 300))
        XCTAssertFalse(limit.isExceeded(idle: false, now: t + 301))
        XCTAssertFalse(limit.isExceeded(idle: true, now: t + 302))
        XCTAssertFalse(limit.isExceeded(idle: true, now: t + 601))
        XCTAssertTrue(limit.isExceeded(idle: true, now: t + 602))
    }
}

final class StationListTests: XCTestCase {
    private func dated(_ id: String, folder: String? = nil, added: Double? = nil) -> StationProfile {
        var s = StationProfile(id: id, name: id, streamURL: URL(string: "https://e.com/\(id)")!, folder: folder)
        s.added = added.map { Date(timeIntervalSince1970: $0) }
        return s
    }

    func testSortsStationsAndFolders() {
        let all = [dated("c", added: 5), dated("a", folder: "X", added: 9), dated("b", added: 7), dated("d", folder: "Y", added: 1), dated("e", added: 5)]
        let played = ["d": 3.0, "a": 2, "e": 4].mapValues { Date(timeIntervalSince1970: $0) }
        let listened = ["b": 60.0, "d": 600, "a": 300, "e": 60]
        func order(_ sort: StationSort) -> String { sort.sorted(all, lastPlayed: played, listened: listened).map(\.id).joined() }
        XCTAssertEqual(order(.name), "abcde")
        XCTAssertEqual(order(.added), "abced")            // gleiches Datum: nach Name
        XCTAssertEqual(order(.lastPlayed), "edabc")       // nie gespielte zuletzt
        XCTAssertEqual(order(.mostPlayed), "dabec")       // gleich lange: nach Name; nie gehörte zuletzt
        func folders(_ sort: StationSort) -> [String] { sort.sorted(folders: ["Y", "Leer", "X"], stations: all, lastPlayed: played, listened: listened) }
        XCTAssertEqual(folders(.name), ["Leer", "X", "Y"])
        XCTAssertEqual(folders(.added), ["X", "Y", "Leer"])
        XCTAssertEqual(folders(.lastPlayed), ["Y", "X", "Leer"])
        XCTAssertEqual(folders(.mostPlayed), ["Y", "X", "Leer"])
    }

    func testAddedDateIsFilledInAndRoundTrips() throws {
        let now = Date(timeIntervalSince1970: 1_790_000_000.7)
        let filled = [dated("neu"), dated("alt", added: 100), dated("bekannt")].datingAdded(from: [dated("bekannt", added: 200)], now: now)
        XCTAssertEqual(filled.map { $0.added?.timeIntervalSince1970 }, [1_790_000_000, 100, 200])
        let list = StationList(stations: filled, folders: [])
        XCTAssertEqual(try StationList(json: list.json()), list)
        XCTAssertTrue(String(decoding: try list.json(), as: UTF8.self).contains(#""added" : "1970-01-01T00:01:40Z""#))
        XCTAssertEqual(CloudJSON.encode(filled).flatMap { CloudJSON.decode([StationProfile].self, from: $0) }, filled)
        // Ein unlesbares Datum kostet nicht die ganze Liste.
        let odd = Data(#"[{"id":"x","name":"X","streamURL":"https://e.com","added":12}]"#.utf8)
        XCTAssertNil(try StationList(json: odd).stations[0].added)
    }

    func testReorderKeepsOtherStationsInPlace() {
        let all = ["a", "x", "b", "c"].map { StationProfile(id: $0, name: $0, streamURL: URL(string: "https://e.com")!) }
        XCTAssertEqual(all.reordered(["c", "a", "b"]).map(\.id), ["c", "x", "a", "b"])
        XCTAssertEqual(all.reordered(["a", "weg"]).map(\.id), ["a", "x", "b", "c"])
    }

    func testMovingNextToTarget() {
        let l = ["a", "b", "c"]
        XCTAssertEqual(l.moving("a", nextTo: "c", after: true), ["b", "c", "a"])
        XCTAssertEqual(l.moving("c", nextTo: "a", after: false), ["c", "a", "b"])
        XCTAssertEqual(l.moving("a", nextTo: "b", after: false), l)
        XCTAssertEqual(l.moving("a", nextTo: "weg", after: true), l)
    }

    func testSecureVariantOfStreamURL() {
        func v(_ s: String) -> String? { ICYStreamClient.secureVariant(of: URL(string: s)!)?.absoluteString }
        XCTAssertEqual(v("http://e.com/a?b=1"), "https://e.com/a?b=1")
        XCTAssertNil(v("http://e.com:8000/a"))
        XCTAssertNil(v("https://e.com/a"))
    }

    func testFavoriteDefaultsToFalseAndRoundTrips() throws {
        let old = try JSONDecoder().decode([StationProfile].self,
                                           from: Data(#"[{"id":"x","name":"X","streamURL":"https://example.com/s"}]"#.utf8))
        XCTAssertFalse(old[0].isFavorite)
        var s = klassikRadio
        s.isFavorite = true
        let back = try JSONDecoder().decode([StationProfile].self, from: JSONEncoder().encode([s]))
        XCTAssertTrue(back[0].isFavorite)
    }

    func testFolderRoundTrip() throws {
        var s = klassikRadio
        s.folder = "Favoriten"
        let data = try JSONEncoder().encode([s])
        XCTAssertEqual(try JSONDecoder().decode([StationProfile].self, from: data)[0].folder, "Favoriten")
    }
}

// MARK: iCloud-Abgleich der Bibliothek

@MainActor
final class LibrarySyncTests: XCTestCase {
    private func station(_ id: String, _ url: String) -> StationProfile {
        StationProfile(id: id, name: id, streamURL: URL(string: url)!)
    }
    private let t0 = Date(timeIntervalSince1970: 1_000)
    private let t1 = Date(timeIntervalSince1970: 2_000)

    func testEmptyEverywhereDoesNothing() {
        XCTAssertEqual(LibrarySync.decide(local: ([], []), localModified: nil, cloud: nil, now: t1), .keep)
    }

    func testFirstDeviceUploads() {
        let a = station("a", "http://a")
        XCTAssertEqual(LibrarySync.decide(local: ([a], []), localModified: nil, cloud: nil, now: t1),
                       .push(SyncedLibrary(stations: [a], folders: [], modified: t1)))
    }

    func testNewDeviceAdoptsCloud() {
        let cloud = SyncedLibrary(stations: [station("a", "http://a")], folders: ["F"], modified: t0)
        XCTAssertEqual(LibrarySync.decide(local: ([], []), localModified: nil, cloud: cloud, now: t1), .adopt(cloud))
    }

    func testFirstSyncMergesWithoutDuplicates() {
        let a = station("a", "http://a"), b = station("b", "http://b")
        let sameStreamOtherID = station("x", "http://a")
        let cloud = SyncedLibrary(stations: [a], folders: ["F"], modified: t0)
        let decision = LibrarySync.decide(local: ([sameStreamOtherID, b], ["G"]), localModified: nil, cloud: cloud, now: t1)
        XCTAssertEqual(decision, .merge(SyncedLibrary(stations: [a, b], folders: ["F", "G"], modified: t1)))
    }

    func testNewerSideWins() {
        let a = station("a", "http://a"), b = station("b", "http://b")
        let cloud = SyncedLibrary(stations: [a], folders: [], modified: t1)
        XCTAssertEqual(LibrarySync.decide(local: ([b], []), localModified: t0, cloud: cloud, now: t1), .adopt(cloud))
        let older = SyncedLibrary(stations: [a], folders: [], modified: t0)
        XCTAssertEqual(LibrarySync.decide(local: ([b], []), localModified: t1, cloud: older, now: t1),
                       .push(SyncedLibrary(stations: [b], folders: [], modified: t1)))
        XCTAssertEqual(LibrarySync.decide(local: ([a], []), localModified: t1, cloud: cloud, now: t1), .keep)
    }
}

// MARK: Updates von GitHub

final class UpdatesTests: XCTestCase {
    private func release(_ tag: String, assets: [String], prerelease: Bool = false) -> Data {
        let list = assets.map { #"{"name":"\#($0)","browser_download_url":"https://example.com/\#($0)"}"# }
        return Data(#"{"tag_name":"\#(tag)","html_url":"https://example.com/r","body":"notes","prerelease":\#(prerelease),"assets":[\#(list.joined(separator: ","))]}"#.utf8)
    }

    func testVersionsCompare() {
        XCTAssertLessThan(AppVersion("1.0.2")!, AppVersion("v1.1")!)
        XCTAssertEqual(AppVersion("1.1")!, AppVersion("1.1.0")!)
        XCTAssertNil(AppVersion("1.x"))
        // Mac-Releases ohne neue Versionsnummer hängen den Build an.
        XCTAssertLessThan(AppVersion("1.3.0")!, AppVersion("v1.3.0.93")!)
        XCTAssertLessThan(AppVersion("1.3.0.93")!, AppVersion("1.3.1")!)
    }

    func testNewerReleaseWithZipIsOffered() throws {
        let u = try Updates.available(in: release("v1.2.0", assets: ["SmartRadioPlayer-1.2.0.zip"]), current: AppVersion("1.1.0")!)
        XCTAssertEqual(u?.version, AppVersion("1.2.0"))
        XCTAssertEqual(u?.download.lastPathComponent, "SmartRadioPlayer-1.2.0.zip")
    }

    func testSameOlderPrereleaseOrWithoutZipIsIgnored() throws {
        let current = AppVersion("1.1.0")!
        XCTAssertNil(try Updates.available(in: release("v1.1.0", assets: ["SmartRadioPlayer-1.1.0.zip"]), current: current))
        XCTAssertNil(try Updates.available(in: release("v1.0.2", assets: ["SmartRadioPlayer-1.0.2.zip"]), current: current))
        XCTAssertNil(try Updates.available(in: release("v1.2.0", assets: ["SmartRadioPlayer-1.2.0.zip"], prerelease: true), current: current))
        XCTAssertNil(try Updates.available(in: release("v1.2.0", assets: ["Source.tar.gz"]), current: current))
    }

    func testOtherZipNameIsTakenWhenTheUsualOneIsMissing() throws {
        let u = try Updates.available(in: release("v1.2.0", assets: ["Source.tar.gz", "SmartRadioPlayer-mac.zip"]),
                                      current: AppVersion("1.1.0")!)
        XCTAssertEqual(u?.download.lastPathComponent, "SmartRadioPlayer-mac.zip")
        XCTAssertEqual(u?.notes, "notes")
    }

    /// Ein App-Ordner mit Info.plist, wie ihn `Bundle` liest.
    private func fakeApp(in dir: URL, name: String, id: String, version: String) throws -> URL {
        let app = dir.appendingPathComponent("\(name).app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleShortVersionString": version,
                                   "CFBundlePackageType": "APPL", "CFBundleExecutable": name]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        return app
    }

    private func zip(_ items: [URL], to file: URL) throws {
        let staging = file.deletingLastPathComponent().appendingPathComponent("staging-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        for item in items { try FileManager.default.copyItem(at: item, to: staging.appendingPathComponent(item.lastPathComponent)) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-c", "-k", staging.path, file.path]
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
    }

    func testUnpackFindsExactlyOneApp() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SRPUnpackTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("source")
        let app = try fakeApp(in: source, name: "SmartRadioPlayer", id: "com.example.radio", version: "1.2.0")
        let one = dir.appendingPathComponent("one.zip")
        try zip([app], to: one)
        let unpacked = try Updates.unpack(one, into: dir.appendingPathComponent("a"))
        XCTAssertEqual(unpacked.lastPathComponent, "SmartRadioPlayer.app")

        let other = try fakeApp(in: source, name: "Other", id: "com.example.other", version: "1.0")
        let two = dir.appendingPathComponent("two.zip")
        try zip([app, other], to: two)
        XCTAssertThrowsError(try Updates.unpack(two, into: dir.appendingPathComponent("b"))) {
            guard case UpdateError.unpack = $0 else { return XCTFail("erwartet: unpack, nicht \($0)") }
        }
    }

    func testVerifyRejectsOtherAppOtherVersionAndUnsignedRunningApp() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SRPVerifyTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let running = try fakeApp(in: dir.appendingPathComponent("old"), name: "SmartRadioPlayer", id: "com.example.radio", version: "1.1.0")
        let other = try fakeApp(in: dir.appendingPathComponent("x"), name: "Other", id: "com.example.other", version: "1.2.0")
        let wrong = try fakeApp(in: dir.appendingPathComponent("y"), name: "SmartRadioPlayer", id: "com.example.radio", version: "1.3.0")
        let right = try fakeApp(in: dir.appendingPathComponent("z"), name: "SmartRadioPlayer", id: "com.example.radio", version: "1.2.0")
        let version = AppVersion("1.2.0")
        XCTAssertThrowsError(try Updates.verify(other, like: running, version: version)) {
            guard case UpdateError.notThisApp = $0 else { return XCTFail("erwartet: notThisApp, nicht \($0)") }
        }
        XCTAssertThrowsError(try Updates.verify(wrong, like: running, version: version)) {
            guard case UpdateError.wrongVersion = $0 else { return XCTFail("erwartet: wrongVersion, nicht \($0)") }
        }
        // Die laufende App ist hier nicht signiert: Dann lässt sich das Update nicht prüfen und wird abgelehnt.
        XCTAssertThrowsError(try Updates.verify(right, like: running, version: version)) {
            guard case UpdateError.unsignedRunning = $0 else { return XCTFail("erwartet: unsignedRunning, nicht \($0)") }
        }
    }

    func testSwapScriptReplacesTheApp() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SRPUpdateTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let old = dir.appendingPathComponent("Applications/Smart Radio's.app")
        let new = dir.appendingPathComponent("download/New.app")
        for (app, text) in [(old, "old"), (new, "new")] {
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            try text.write(to: app.appendingPathComponent("v"), atomically: true, encoding: .utf8)
        }
        let p = try Updates.startSwap(old: old, new: new, pid: 999_999, cleanup: dir.appendingPathComponent("download"),
                                      relaunch: false)
        p.waitUntilExit()
        XCTAssertEqual(try String(contentsOf: old.appendingPathComponent("v"), encoding: .utf8), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("download").path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: old.deletingLastPathComponent().path), [old.lastPathComponent])
    }
}

final class AppleMusicPlaylistTests: XCTestCase {
    private func heard(_ ids: String) -> [AppleMusicPlaylist.Heard] {
        ids.enumerated().map { .init(id: String($1), date: Date(timeIntervalSince1970: Double($0))) }
    }

    /// Was schon dazukam, auch einzeln, kommt nicht noch einmal; alles andere schon, egal wann es lief.
    func testOnlySongsNotYetAdded() throws {
        XCTAssertEqual(AppleMusicPlaylist.new(heard("121343").reversed(), memory: nil), ["1", "2", "3", "4"])
        var memory = AppleMusicPlaylist.Memory(id: "p")
        memory.add(["3"], now: Date(timeIntervalSince1970: 100))
        memory.add(["3", "4"], now: Date(timeIntervalSince1970: 200))
        memory = try JSONDecoder().decode(AppleMusicPlaylist.Memory.self, from: JSONEncoder().encode(memory))
        XCTAssertEqual(memory.done, ["3", "4"])
        XCTAssertEqual(memory.lastUsed, Date(timeIntervalSince1970: 200))
        // 1 und 2 liefen vor dem letzten Mal, etwa weil Shazam sie erst danach erkannt hat.
        XCTAssertEqual(AppleMusicPlaylist.new(heard("121343"), memory: memory), ["1", "2"])
    }

    /// Derselbe Song steht unter anderer Nummer in der Playlist, oder zweimal im Verlauf.
    func testMissingComparesNumberAndName() {
        func entry(_ id: String, _ title: String?) -> AppleMusicPlaylist.Entry { .init(id: id, title: title, artist: "A") }
        let there = [entry("1", nil), entry("", "Waterloo")]
        let songs = [entry("1", "Eins"), entry("2", "waterloo"), entry("3", "Drei"), entry("4", "Drei"), entry("5", nil), entry("6", nil)]
        XCTAssertEqual(AppleMusicPlaylist.missing(songs, in: there), ["3", "5", "6"])
    }

    func testSongIDs() {
        let urls = ["https://music.apple.com/de/album/lied/100?i=1&itscg=30201&itsct=bglsk",
                    "https://music.apple.com/de/song/anderes/2",
                    "https://music.apple.com/us/album/lied/100?i=1",       // schon dabei
                    "https://music.apple.com/de/album/nur-album/100",
                    "https://www.shazam.com/track/3?i=3"].map { URL(string: $0)! }
        XCTAssertEqual(urls.compactMap(AppleMusicPlaylist.songID), ["1", "2", "1"])
    }

    /// Gespeichertes aus 1.2.28 gilt weiter.
    func testOldMemory() throws {
        let old = Data(#"{"id":"p.1","created":0,"added":["1"],"mark":5}"#.utf8)
        let memory = try JSONDecoder().decode(AppleMusicPlaylist.Memory.self, from: old)
        XCTAssertEqual(memory, .init(id: "p.1", lastUsed: Date(timeIntervalSinceReferenceDate: 5)))
        XCTAssertEqual(try JSONDecoder().decode(AppleMusicPlaylist.Memory.self, from: JSONEncoder().encode(memory)), memory)
        // Damals zählte die Zeit: einmal alles prüfen, was schon in der Playlist steht, bleibt weg.
        XCTAssertEqual(AppleMusicPlaylist.new(heard("12"), memory: memory), ["1", "2"])
    }

    func testBatches() {
        XCTAssertEqual(AppleMusicPlaylist.batches([]).count, 0)
        let groups = AppleMusicPlaylist.batches((0..<250).map(String.init))
        XCTAssertEqual(groups.map(\.count), [100, 100, 50])
        XCTAssertEqual(groups.flatMap { $0 }, (0..<250).map(String.init))
    }
}

final class BufferShareTests: XCTestCase {
    func testSharedInFiveMinuteSteps() {
        func shares(_ total: Double) -> [Double] { ([1] + BufferShare.stationCounts).map { BufferShare.minutes(of: total, stations: $0) } }
        XCTAssertEqual(shares(120), [120, 60, 40, 30])
        XCTAssertEqual(shares(60), [60, 30, 20, 15])
        XCTAssertEqual(shares(30), [30, 15, 10, 5])
    }

    /// Ein längerer Vorlauf als der Puffer würde nie voll.
    func testStartDelayFitsIntoShare() {
        XCTAssertEqual(BufferShare.startDelay(30, buffer: 120), 30)
        XCTAssertEqual(BufferShare.startDelay(30, buffer: 20), 10)
        XCTAssertEqual(BufferShare.startDelay(2, buffer: 10), 2)
    }
}

final class SpotifyLinkTests: XCTestCase {
    func testSearch() {
        XCTAssertEqual(spotifySearch(title: "Thunder/Rock? (feat. X & Y)", artist: "AC/DC")?.absoluteString,
                       "https://open.spotify.com/search/Thunder%2FRock%3F%20AC%2FDC")
        XCTAssertEqual(spotifySearch(title: "Für Elise (Live)", artist: nil)?.absoluteString,
                       "https://open.spotify.com/search/F%C3%BCr%20Elise%20%28Live%29")
        XCTAssertNil(spotifySearch(title: " ", artist: nil))
    }
}

final class SongStartTests: XCTestCase {
    private func tracker() -> AdSegmentTracker {
        AdSegmentTracker(profile: StationProfile(id: "t", name: "T", streamURL: URL(string: "http://t")!))
    }

    /// Beats Radio, „Seven Cities“: Der Gesang am Anfang klang nach Sprache und wurde übersprungen.
    func testSungIntroIsNotSkipped() {
        var t = tracker()
        _ = t.addDetected(start: 1028.3, end: 1037.3)
        t.musicHeard(from: 1028.4, to: 1045)
        XCTAssertEqual(t.segments, [])
        XCTAssertEqual(t.musicStart(after: 1027), 1027)
        _ = t.addDetected(start: 1030, end: 1041)                // erst danach gemeldet
        XCTAssertEqual(t.segments, [])
    }

    /// Echte Moderation vor dem Song bleibt, nur der Song selbst ist ausgenommen.
    func testTalkEndsWhereTheSongStarts() {
        var t = tracker()
        _ = t.addDetected(start: 396, end: 549)
        t.musicHeard(from: 546, to: 560)
        XCTAssertEqual(t.segments.map(\.start), [396])
        XCTAssertEqual(t.segments.map(\.end), [546])
        _ = t.addDetected(start: 555, end: 590)
        XCTAssertEqual(t.segments.last?.start, 560)
        XCTAssertEqual(t.segments.last?.end, 590)
        XCTAssertEqual(Set(t.segments.map(\.id)).count, t.segments.count)
    }

    /// „If“ wie im Protokoll: Der zweite Treffer bestätigt ab dem Beginn des ersten Ausschnitts, also noch vor dem Song.
    func testConfirmationDoesNotEatTheTalkBeforeTheSong() {
        var t = tracker()
        _ = t.addDetected(start: 2178, end: 2206.5, titleChanges: [2213.2])
        t.musicHeard(from: 2206.5, to: 2208)
        t.titleMoved(from: 2213.2, to: 2206.5)
        let song = RecognizedTrack(title: "If", artist: nil, artworkURL: nil, appleMusicURL: nil, webURL: nil, shazamID: "1", duration: 240)
        var follower = SongFollower()
        XCTAssertNotNil(follower.add(ShazamMatch(track: song, offset: -4.5, skew: 0), window: 2202, trusted: true))
        follower.begins(at: 2206.5)
        let since = follower.current!.musicSince
        XCTAssertEqual(since, 2206.5)
        t.musicHeard(from: since, to: 2213.5)
        XCTAssertEqual(t.segments.map { [$0.start, $0.end ?? -1] }, [[2178, 2206.5]])
        XCTAssertEqual(SkipPolicy.decide(time: 2190, segments: t.segments, liveTime: 2300, mode: .skip, margin: CutMargin(songEnd: 3, songStart: 3)), .jump(to: 2209.5))
        // Auch wer direkt zum Song springt („Weiter“), landet hinter dem Sicherheitsabstand.
        XCTAssertEqual(SkipPolicy.decide(time: 2206.5, segments: t.segments, liveTime: 2300, mode: .skip, margin: CutMargin(songEnd: 3, songStart: 3)), .jump(to: 2209.5))

        // Intro gekürzt: Der Song ist erst ab 2212 zu hören; später zählt der letzte Treffer.
        follower.begins(at: 2212)
        XCTAssertEqual(follower.current?.musicSince, 2212)
        _ = follower.add(ShazamMatch(track: song, offset: 18.5, skew: 0), window: 2225)
        XCTAssertEqual(follower.current?.musicSince, 2225)
    }

    func testMarginsForSongEndAndStartAreSeparate() {
        let ad = [AdSegment(id: 1, start: 100, end: 130, detectedAt: 100)]
        func decide(_ time: Double) -> PlaybackDecision {
            SkipPolicy.decide(time: time, segments: ad, liveTime: 300, mode: .skip, margin: CutMargin(songEnd: 1, songStart: 5))
        }
        XCTAssertEqual(decide(98.9), .play)
        XCTAssertEqual(decide(99), .jump(to: 135))
        XCTAssertEqual(decide(134.9), .jump(to: 135))
        XCTAssertEqual(decide(135), .play)
    }

    func testSuiteKeepsTheStationTitle() {
        for title in ["Michael Giacchino - Suite (Jurassic World / Film),Jurassic Park", "Klaus Badelt - Fluch der Karibik / Filmsuite",
                      "Joe Hisaishi - Chihiro-Suite (Chihiros Reise ins Zauberland / Film)", "Queen - Live Medley"] {
            XCTAssertTrue(isSuite(title), title)
        }
        for title in ["Wojciech Kilar - Love remembered (Dracula / Film )", "Johann Sebastian Bach - Suiten", ""] {
            XCTAssertFalse(isSuite(title), title)
        }
        let cover = URL(string: "https://example.com/cover.jpg")
        let part = RecognizedTrack(title: "He's a Pirate", artist: "Klaus Badelt", artworkURL: cover, appleMusicURL: nil,
                                   webURL: nil, shazamID: "1", duration: 90)
        let suite = part.asSuite(named: "Klaus Badelt - Fluch der Karibik / Filmsuite")
        XCTAssertEqual(suite.title, "Fluch der Karibik / Filmsuite")
        XCTAssertEqual(suite.artist, "Klaus Badelt")
        XCTAssertEqual(suite.artworkURL, cover)
        XCTAssertNil(suite.duration)
        XCTAssertTrue(suite.isSameSong(as: part))
    }

    func testAlbumIsShownOnlyWhenItSaysMoreThanTheTitle() {
        func track(_ album: String?) -> RecognizedTrack {
            RecognizedTrack(title: "Go Easy", artist: "Band", artworkURL: nil, appleMusicURL: nil, webURL: nil, shazamID: "1", album: album)
        }
        XCTAssertEqual(track("Blue Rooms").shownAlbum, "Blue Rooms")
        XCTAssertEqual(track("Single Life").shownAlbum, "Single Life")
        for album in [nil, "", "go easy", "Go Easy - Single", "Go Easy (feat. Someone) - Single"] { XCTAssertNil(track(album).shownAlbum) }
        var nameless = track("Blue Rooms")
        nameless.artist = nil
        XCTAssertNil(nameless.shownAlbum, "ohne Interpret stünde der Sender davor")
        XCTAssertNil(track("Blue Rooms").asSuite(named: "Band - Suite").album)
        XCTAssertNil(track("夜に駆ける").readable(for: "Band - Go Easy").album)
        XCTAssertEqual(track("Blue Rooms").readable(for: "Band - Go Easy").album, "Blue Rooms")
    }

    /// Ein Verlauf aus einer älteren Version kennt kein Album.
    func testTrackWithoutAlbumStillLoads() throws {
        let old = Data(#"{"title":"Go Easy","artist":"Band","duration":180}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(RecognizedTrack.self, from: old).album)
    }

    func testLengthFromShazamLink() {
        func length(_ link: String) -> Double? { RecognizedTrack.length(in: URL(string: link)) }
        XCTAssertEqual(length("https://www.shazam.com/track/583512/the-rhythm-of-the-horse?co=DE&offsetInMilliseconds=56619&trackLength=195480"), 195.48)
        XCTAssertNil(length("https://www.shazam.com/track/583512?co=DE"))
        XCTAssertNil(length("https://www.shazam.com/track/583512?trackLength=0"))
        XCTAssertNil(RecognizedTrack.length(in: nil))
    }

    func testForeignScriptUsesTheStationTitle() {
        func track(_ title: String, _ artist: String?) -> RecognizedTrack {
            RecognizedTrack(title: title, artist: artist, artworkURL: nil, appleMusicURL: URL(string: "https://music.apple.com/1"),
                            webURL: nil, shazamID: "7")
        }
        let station = "Stephen Warbeck - Shakespeare in Love (Thema / Film)"
        let japanese = track("恋に落ちたシェイクスピア - メイン・タイトル・テーマ", "カール・デイヴィス & ロイヤル・リヴァプール・フィルハーモニー管弦楽団")
        let shown = japanese.readable(for: station)
        XCTAssertEqual(shown.title, "Shakespeare in Love (Thema / Film)")
        XCTAssertEqual(shown.artist, "Stephen Warbeck")
        XCTAssertEqual(shown.appleMusicURL, japanese.appleMusicURL)
        XCTAssertTrue(shown.isSameSong(as: japanese))
        // Nur der Interpret ist fremd.
        XCTAssertEqual(track("Main Theme", "久石譲").readable(for: "Joe Hisaishi - Thema").title, "Main Theme")
        XCTAssertEqual(track("Main Theme", "久石譲").readable(for: "Joe Hisaishi - Thema").artist, "Joe Hisaishi")
        // Lateinische Titel und Sender mit eigener Schrift bleiben, wie sie sind.
        for (t, s) in [(track("Für Elise", "Dvořák"), station), (track("99", "Đặng Thái Sơn"), station), (japanese, "久石譲 - 菊次郎の夏")] {
            XCTAssertEqual(t.readable(for: s), t)
        }
    }

    /// Gemessen: „Apollo 13“ mit gekürztem Intro, gefunden bei 2053,3 s, gemeldet bei 2062,65 s, sonst 6,4 s Verspätung.
    func testGuessedOnsetFollowsTheUsualDelay() {
        XCTAssertEqual(SongOnset.refined(2053.3, announced: 2062.65, delay: 6.4), 2056.25, accuracy: 0.01)
        XCTAssertEqual(SongOnset.refined(2053.3, announced: 2062.65, delay: nil), 2053.3)
        XCTAssertEqual(SongOnset.refined(2053.3, announced: 2080, delay: 6.4), 2053.3)       // zu weit weg: passt nicht dazu
        XCTAssertEqual(SongOnset.refined(2053.3, announced: 2058, delay: 6.4), 2053.3)       // nie früher
    }

    func testOnset() async {
        // Zu hören ab 820 (der Song selbst begänne bei 805): Treffer, sobald 5,5 s davon im Ausschnitt liegen.
        var checks = 0
        let found = await SongOnset.find(from: 800, heard: 840, songStart: 805) { checks += 1; return $0 + 11.8 - 5.5 >= 820 }
        XCTAssertEqual(found, 820, accuracy: 3)
        XCTAssertLessThanOrEqual(checks, 6)
        // Gemessen auf Beats Radio („Drive“ nach der Werbung): Treffer ab dem Ausschnitt bei 1368,7.
        let drive = await SongOnset.find(from: 1290.5, heard: 1398, songStart: 1290.5) { $0 >= 1368.7 }
        XCTAssertEqual(drive, 1374, accuracy: 3)
        let whole = await SongOnset.find(from: 700, heard: 760, songStart: 730) { _ in true }
        XCTAssertEqual(whole, 730)
        let late = await SongOnset.find(from: 800, heard: 790, songStart: 780) { _ in true }
        XCTAssertEqual(late, 790)
    }
}

final class StationExportTests: XCTestCase {
    private func station(_ id: String, _ url: String, folder: String? = nil) -> StationProfile {
        StationProfile(id: id, name: "Sender \(id)", streamURL: URL(string: url)!, folder: folder)
    }

    func testExportAndImport() throws {
        let list = StationList(stations: [station("a", "http://a", folder: "F"), station("b", "https://b")], folders: ["F", "leer"])
        XCTAssertEqual(try StationList(json: list.json()), list)
        XCTAssertEqual(StationList(stations: [], folders: []).adding(list), list)
        // Auch die stations.json aus dem Programmordner geht.
        XCTAssertEqual(try StationList(json: JSONEncoder().encode(list.stations)).stations, list.stations)
        XCTAssertThrowsError(try StationList(json: Data(#"{"foo":1}"#.utf8)))
        XCTAssertThrowsError(try StationList(json: Data("kein JSON".utf8)))
    }

    /// Nichts wird ersetzt oder doppelt angelegt.
    func testImportOnlyAdds() {
        let mine = StationList(stations: [station("a", "http://a", folder: "Mein")], folders: ["Mein"])
        let other = StationList(stations: [station("a", "http://neu"), station("x", "http://a"),
                                           station("b", "http://b", folder: "G"), station("c", "http://b"),
                                           station("d", "file:///etc/passwd"), station("", "http://e")], folders: [])
        let merged = mine.adding(other)
        XCTAssertEqual(merged.stations.map(\.streamURL.absoluteString), ["http://a", "http://b", "http://e"])
        XCTAssertEqual(merged.stations[0], mine.stations[0])
        XCTAssertFalse(merged.stations[2].id.isEmpty)
        XCTAssertEqual(merged.folders, ["Mein", "G"])
    }
}

final class FavoriteAlertsTests: XCTestCase {
    private let session = UUID()
    private func song(_ title: String, _ time: Double, end: Double? = nil) -> FavoriteAlerts.Song {
        FavoriteAlerts.Song(name: SongName(title: title, artist: "Band"), time: time, end: end)
    }

    func testAnnouncesOnlyOnce() {
        var alerts = FavoriteAlerts()
        XCTAssertEqual(alerts.update(favorites: [song("A", 300)], now: 100, session: session), [song("A", 300)])
        XCTAssertEqual(alerts.update(favorites: [song("A", 300)], now: 101, session: session), [])
        // Anfang genauer bestimmt; anderer Song kommt dazu.
        XCTAssertEqual(alerts.update(favorites: [song("A", 285), song("B", 500)], now: 102, session: session), [song("B", 500)])
        // Nach einem Senderwechsel und zurück.
        XCTAssertEqual(alerts.update(favorites: [song("A", 300)], now: 100, session: UUID()), [song("A", 300)])
        XCTAssertEqual(alerts.update(favorites: [song("A", 285)], now: 103, session: session), [])
    }

    func testSameSongLaterIsNew() {
        var alerts = FavoriteAlerts()
        _ = alerts.update(favorites: [song("A", 300)], now: 100, session: session)
        XCTAssertEqual(alerts.update(favorites: [song("A", 300), song("A", 4000)], now: 3000, session: session), [song("A", 4000)])
    }

    /// Nahe an Live erkennt Shazam den Song erst, wenn er schon läuft.
    func testAnnouncesPlayingSongsButNotHeardOnes() {
        var alerts = FavoriteAlerts()
        let songs = [song("A", 50, end: 80), song("B", 80, end: 300), song("C", 300)]
        XCTAssertEqual(alerts.update(favorites: songs, now: 100, session: session), [songs[1], songs[2]])
        // Zurückgesprungen: Alle liegen wieder vor der Wiedergabe.
        XCTAssertEqual(alerts.update(favorites: songs, now: 10, session: session), [])
        XCTAssertEqual(alerts.update(favorites: [song("D", 500)], now: 510, session: session), [song("D", 500)])
    }

    func testIgnoresSongsJustLiked() {
        var alerts = FavoriteAlerts()
        let favorites = [song("A", 300), song("B", 500)]
        alerts.ignore(song("A", 0).name, in: favorites, session: session)
        // Ein anderer Lieblingssong, der schon im Puffer liegt, wird trotzdem gemeldet.
        XCTAssertEqual(alerts.update(favorites: favorites, now: 100, session: session), [song("B", 500)])
    }
}

final class SleepTimerTests: XCTestCase {
    func testStopsAfterTheMinutes() {
        let now = Date()
        let timer = SleepTimer(minutes: 15, now: now)
        XCTAssertEqual(timer.remaining(now: now.addingTimeInterval(600)), 300)
        XCTAssertEqual(timer.remaining(now: now.addingTimeInterval(1000)), 0)
    }

    func testFadesOutButNeverToSilence() {
        XCTAssertEqual(SleepTimer.volume(remaining: 300), 1)
        XCTAssertEqual(SleepTimer.volume(remaining: 10), 0.5)
        XCTAssertGreaterThan(SleepTimer.volume(remaining: 0), 0)
    }

    func testTextKeepsItsWidth() {
        XCTAssertEqual([3600, 3599, 545, 9, 0].map { SleepTimer.text(remaining: $0) }, ["60:00", "59:59", "09:05", "00:09", "00:00"])
    }
}

final class SkipListTests: XCTestCase {
    func testSameSongUnderSlightlyDifferentNames() {
        let song = SongName(title: "Déjà Vu (Remastered 2009)", artist: "Beyoncé & Jay-Z")
        XCTAssertTrue(song.isSameSong(as: SongName(title: "Deja vu", artist: "Beyonce")))
        XCTAssertFalse(song.isSameSong(as: SongName(title: "Deja vu", artist: "Olivia Rodrigo")))
        XCTAssertFalse(song.isSameSong(as: SongName(title: "Deja vu", artist: nil)))
        XCTAssertTrue(SongName(title: "A", artist: nil, shazamID: "1").isSameSong(as: SongName(title: "B", artist: "C", shazamID: "1")))
        XCTAssertTrue(SongName(title: "(1)", artist: nil).isSameSong(as: SongName(streamTitle: "(1)")))
    }

    func testLearnsAfterThreeSkips() throws {
        var list = SkipList()
        let song = SongName(streamTitle: "Beyonce - Deja Vu")
        list.skipped(song); list.skipped(song)
        XCTAssertFalse(list.blocks(song))
        list.skipped(song)
        XCTAssertTrue(list.blocks(song))
        XCTAssertEqual(list.entries.count, 1)
        let other = SongName(title: "Halo", artist: "Beyoncé")
        list.mark(other)
        XCTAssertTrue(list.blocks(other))
        XCTAssertEqual(list.blocked.map(\.song), [other, song])
        XCTAssertEqual(SkipList(entries: try JSONDecoder().decode([SkipList.Entry].self, from: JSONEncoder().encode(list.entries))), list)
        list.forget(song)
        XCTAssertFalse(list.blocks(song))
    }

    /// Länge und Links stehen nur bei unbeliebten Songs in der Liste und überstehen den Abgleich, auch mit älteren Versionen.
    func testDislikedSongsKeepLengthAndLinks() throws {
        func track(_ duration: Double) -> RecognizedTrack {
            RecognizedTrack(title: "Halo", artist: "Beyoncé", artworkURL: URL(string: "https://x/a.jpg"), appleMusicURL: URL(string: "https://x/halo"),
                            webURL: nil, shazamID: "1", duration: duration, album: "I Am")
        }
        func length(_ list: SkipList) -> Double? { list.entries.first?.track?.duration }
        let song = SongName(track(261))
        var list = SkipList()
        list.skipped(song, track: track(261)); list.skipped(song, track: track(261))
        XCTAssertNil(list.entries.first?.track)                 // noch nicht unbeliebt
        list.skipped(song, track: track(261))
        XCTAssertEqual(list.blocked.first?.track?.appleMusicURL, URL(string: "https://x/halo"))
        XCTAssertNil(list.blocked.first?.track?.artworkURL)
        XCTAssertEqual(SkipList(entries: try JSONDecoder().decode([SkipList.Entry].self, from: JSONEncoder().encode(list.entries))), list)

        // Ein Gerät mit älterer Version hat den Song ohne sie zurückgeschrieben, gleich alt oder neuer.
        var old = list
        old.entries[0].track = nil
        for changed in [0, 5] {
            old.entries[0].changed += changed
            XCTAssertEqual(length(list.merged(with: old)), 261)
            XCTAssertEqual(old.merged(with: list), list.merged(with: old))
        }

        // Nachgetragen wird nur, was fehlt; zwei Geräte einigen sich auf dasselbe.
        var (mac, phone) = (old, old)
        XCTAssertTrue(mac.learn(track(261)))
        XCTAssertFalse(mac.learn(track(100)))
        XCTAssertTrue(phone.learn(track(262)))
        XCTAssertEqual(mac.entries[0].changed, old.entries[0].changed)
        XCTAssertEqual(mac.merged(with: phone), phone.merged(with: mac))

        list.forget(song)
        XCTAssertNil(list.entries.first?.track)
    }

    func testEngineJumpsOverBlockedSong() throws {
        let d = loudFrame().duration
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .off)      // unabhängig von „Keine Musik“
        for title in ["A - 1", "B - 2", "C - 3"] {
            engine.ingest(title: title)
            engine.ingest(frames: Array(repeating: loudFrame(), count: 400))
        }
        let find = { BlockedSong.find(in: engine.snapshot().titleEvents) { $0.title != "A - 1" } }
        XCTAssertEqual(find().map(\.title), ["B - 2"])                       // das Ende von C ist noch offen
        engine.blockedSongs = find()
        XCTAssertEqual(engine.playableDuration(delay: 10_000), 800 * d, accuracy: 0.05)

        engine.startPlayback(delay: 10_000)
        XCTAssertEqual(engine.nextFrames(maxBytes: .max, maxPackets: 10_000).count, 800, accuracy: 1)
        XCTAssertEqual(engine.snapshot().jumps, 1)
        XCTAssertEqual(engine.snapshot().skippedCount, 0)                     // zählt nicht als „keine Musik“

        engine.seek(to: 900 * d)
        XCTAssertEqual(try XCTUnwrap(engine.playTime(before: 200 * d)), 300 * d, accuracy: 0.05)
        engine.skip(by: -200 * d)
        XCTAssertEqual(try XCTUnwrap(engine.snapshot().playTime), 300 * d, accuracy: 0.05)
        engine.blockedSongs = []
        engine.seek(to: 500 * d)
        _ = engine.nextFrames(maxBytes: .max, maxPackets: 1)
        XCTAssertEqual(try XCTUnwrap(engine.snapshot().playTime), 501 * d, accuracy: 0.05)
    }
}

final class EvenVolumeTests: XCTestCase {
    private func windows(_ from: Int, _ to: Int, lufs: Double, peak: Double = 1) -> [LoudnessMeter.Window] {
        (from..<to).map { LoudnessMeter.Window(start: Double($0), end: Double($0 + 1), power: pow(10, (lufs + 0.691) / 10), peak: peak) }
    }
    private func dB(_ gain: Float?) -> Double { 20 * log10(Double(gain ?? 0)) }

    func testGain() {
        XCTAssertNil(EvenVolume.gain(windows(0, 5, lufs: -8)))                               // zu kurz gemessen
        XCTAssertEqual(dB(EvenVolume.gain(windows(0, 20, lufs: -8))), -8, accuracy: 0.01)
        XCTAssertEqual(dB(EvenVolume.gain(windows(0, 20, lufs: -20, peak: 0.1))), 4, accuracy: 0.01)
        XCTAssertEqual(dB(EvenVolume.gain(windows(0, 20, lufs: -40, peak: 0.01))), 6, accuracy: 0.01)
        XCTAssertEqual(dB(EvenVolume.gain(windows(0, 20, lufs: -20))), 0, accuracy: 0.01)    // lauter hieße übersteuern
        XCTAssertEqual(dB(EvenVolume.gain(windows(0, 20, lufs: -8) + windows(20, 40, lufs: -50))), -8, accuracy: 0.01)
        XCTAssertNil(EvenVolume.gain(windows(0, 20, lufs: -120)))
    }

    func testRunningSongKeepsItsGain() {
        var even = EvenVolume()
        var s = EngineSnapshot()
        s.titleEvents = [TitleInfo(time: 0, title: "A", isAd: false), TitleInfo(time: 100, title: "B", isAd: false)]
        s.playTime = 50
        even.add(windows(0, 120, lufs: -10), until: 120)
        even.update(s)
        XCTAssertEqual(even.gains.map(\.start), [0, 100])
        XCTAssertEqual(dB(even.gains[1].gain), -6, accuracy: 0.01)

        // B wird lauter: zählt, solange B nicht läuft, danach nicht mehr.
        even.add(windows(120, 140, lufs: -6), until: 140)
        even.update(s)
        let before = even.gains[1].gain
        XCTAssertLessThan(dB(before), -8)
        s.playTime = 101
        even.update(s)
        even.add(windows(140, 200, lufs: -6), until: 200)
        even.update(s)
        XCTAssertEqual(even.gains[1].gain, before)
    }

    /// 1 kHz mit Vollausschlag auf einem Kanal ergibt nach der Norm rund −3 LUFS.
    func testMeterOnASine() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).aac")
        defer { try? FileManager.default.removeItem(at: url) }
        try {
            let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
                                                                   AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000])
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48000 * 5)!
            buffer.frameLength = buffer.frameCapacity
            for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = 0.5 * sin(Float(i) * 2 * .pi * 1000 / 48000) }
            try file.write(from: buffer)
        }()
        var parser = AudioFrameParser()
        let frames = parser.feed(try Data(contentsOf: url))
        XCTAssertGreaterThan(frames.count, 200)
        let w = try LoudnessMeter.measure(frames: frames, startTime: 10)
        XCTAssertEqual(w[0].start, 10)
        XCTAssertEqual(-0.691 + 10 * log10(w[2].power), -9.0, accuracy: 0.5)
        XCTAssertEqual(w[2].peak, 0.5, accuracy: 0.03)
    }

    func testEngineTagsFramesAndMP3GetsLouder() {
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .skip)
        for title in ["A - 1", "B - 2"] {
            engine.ingest(title: title)
            engine.ingest(frames: Array(repeating: loudFrame(), count: 100))
        }
        let b = engine.snapshot().titleEvents[1].time
        engine.setGains([SongGain(start: b, end: .infinity, gain: 0.5)], usual: 0.8)
        engine.startPlayback(delay: 10_000)
        let out = engine.nextFrames(maxBytes: .max, maxPackets: 200)
        XCTAssertEqual(out[10].gain, 0.8)
        XCTAssertEqual(out[150].gain, 0.5)
        XCTAssertEqual(loudFrame().scaled(by: 2).scaled(by: 0.5).data, loudFrame().data)
        XCTAssertNotEqual(loudFrame().scaled(by: 2).data, loudFrame().data)
    }
}

final class ListeningStatsTests: XCTestCase {
    func testDaysAndTotals() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 12))!
        func ago(_ days: Int) -> Date { calendar.date(byAdding: .day, value: -days, to: today)! }
        var stats = ListeningStats()
        stats.listened(100, station: "Alt", at: ago(40), calendar: calendar)
        stats.listened(60, station: "Jazz", at: ago(3), calendar: calendar)
        stats.listened(30, station: "Jazz", skipped: 20, at: today, calendar: calendar)
        stats.listened(200, station: "Pop", at: today, calendar: calendar)

        XCTAssertEqual(stats.daily.count, 2)                       // der alte Tag ging in „older“ auf
        XCTAssertEqual(stats.older.seconds, 100)
        let week = stats.recent(7, until: today, calendar: calendar)
        XCTAssertEqual(week.map(\.record.seconds), [0, 0, 0, 60, 0, 0, 230])
        let seven = stats.total(days: 7, until: today, calendar: calendar)
        XCTAssertEqual(seven.topStations.map(\.name), ["Pop", "Jazz"])
        XCTAssertEqual(seven.skipped, 20)
        let all = stats.total(days: nil, until: today, calendar: calendar)
        XCTAssertEqual(all.seconds, 390)
        XCTAssertEqual(try JSONDecoder().decode(ListeningStats.self, from: JSONEncoder().encode(stats)), stats)
    }

    /// Ist der Puffer voll, bleibt die Anzeige bei seiner Größe stehen, auch angehalten an der ältesten Stelle.
    func testFullBufferShowsItsSizeSteadily() {
        let engine = TimeShiftEngine(profile: klassikRadio, mode: .off, maxBuffer: 40)
        engine.ingest(frames: Array(repeating: loudFrame(), count: 1600))      // 41,8 s
        engine.startPlayback(delay: 60)
        for _ in 0 ..< 100 {
            engine.ingest(frames: Array(repeating: loudFrame(), count: 9))
            let s = engine.snapshot()
            XCTAssertGreaterThanOrEqual(s.bufferedDuration, 40 - 0.001)
            XCTAssertEqual(s.shownBuffered, 40)
            XCTAssertEqual(s.shownDelay(startDelay: 0), 40)
        }
    }

    /// Gepuffert und Abstand zu Live springen angehalten im selben Moment um; vor dem Start bleibt der Vorlauf glatt.
    func testBufferTimesChangeTogether() {
        var s = EngineSnapshot()
        s.capacity = 7200
        s.oldestTime = 7.3
        s.playTime = 41.9
        var differences = Set<Double>()
        for step in 0 ..< 200 {
            s.liveTime = 60.05 + Double(step) * 0.26
            differences.insert(s.shownBuffered - s.shownDelay(startDelay: 120))
            XCTAssertEqual(s.shownDelay(startDelay: 120), s.liveTime - 41.9, accuracy: 1.01)
        }
        XCTAssertEqual(differences.count, 1)
        s.playTime = nil
        for step in 0 ..< 400 {
            s.liveTime = 60.05 + Double(step) * 0.26
            XCTAssertEqual(s.shownDelay(startDelay: 120), min(120, s.shownBuffered))
        }
    }
}
