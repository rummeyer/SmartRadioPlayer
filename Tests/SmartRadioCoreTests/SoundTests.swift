import Accelerate
import AVFoundation
import XCTest
@testable import SmartRadioCore

/// Der ganze Weg vom Strom bis zum Ergebnis: echter Ton, als AAC verpackt wie beim Sender, in Frames zerlegt und erkannt.
final class SoundTests: XCTestCase {
    private var folder = URL(fileURLWithPath: NSTemporaryDirectory())

    override func setUpWithError() throws {
        folder = folder.appendingPathComponent("sound-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, tool)
    }

    private func frames(of file: URL) throws -> [AudioFrame] {
        let aac = folder.appendingPathComponent("sound.aac")
        try run("/usr/bin/afconvert", ["-f", "adts", "-d", "aac@44100", "-c", "2", "-b", "128000", file.path, aac.path])
        var parser = AudioFrameParser()
        return try parser.feed(Data(contentsOf: aac))
    }

    private func write(_ seconds: Double, _ value: (Double) -> Double) throws -> URL {
        let rate = 44100.0
        let url = folder.appendingPathComponent("sound.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * rate)))
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = Float(value(Double(i) / rate)) }
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return url
    }

    /// Die Erkennung hört auf den Klang, nicht auf Wörter: Die Sprache spielt keine Rolle.
    func testTalkIsFoundInGermanAndEnglish() throws {
        for (voice, text) in [
            ("Anna", "Hier sind die Nachrichten. Der Bundestag hat heute über den neuen Haushalt beraten. Die Beratungen dauern bis in den Abend. Und nun das Wetter: Morgen wird es wolkig, im Süden regnet es."),
            ("Samantha", "Here is the news. Parliament has debated the new budget today. The session will last until the evening. And now the weather: tomorrow will be cloudy, with some rain in the south."),
        ] {
            let spoken = folder.appendingPathComponent("\(voice).aiff")
            try run("/usr/bin/say", ["-v", voice, "-o", spoken.path, text])
            let frames = try frames(of: spoken)
            let length = frames.reduce(0) { $0 + $1.duration }
            // Mit Apples Erkennung und mit dem eigenen Netz, das im Hintergrund einspringt.
            for windows in try [SpeechDetector().classify(frames: frames, startTime: 100),
                                SpeechDetector(appleIsBlocked: true).classify(frames: frames, startTime: 100)] {
                XCTAssertGreaterThanOrEqual(windows.count, 3, voice)
                XCTAssertEqual(windows.first?.start ?? 0, 100, accuracy: 0.1)
                XCTAssertTrue(SpeechDetector.isTalk(windows), voice)
                var timeline = SpeechTimeline()
                let section = try XCTUnwrap(timeline.add(windows, signals: [], until: 100 + length).first, voice)
                XCTAssertEqual(section.range.lowerBound, 100, accuracy: 0.1)
                XCTAssertTrue(section.isCertain, voice)
            }
            for detector in [SpeechDetector(), SpeechDetector(appleIsBlocked: true)] {
                let shifted = detector.shifted(frames: frames, startTime: 100)
                XCTAssertEqual(shifted.count, 3)
                for (i, track) in shifted.enumerated() {
                    XCTAssertGreaterThanOrEqual(track.count, 2, voice)
                    for (j, window) in track.enumerated() {
                        XCTAssertEqual(window.start, 100 + 0.75 * Double(i + 1) + 3 * Double(j), accuracy: 0.1)
                    }
                    XCTAssertTrue(SpeechDetector.isTalk(track), voice)
                }
            }
        }
    }

    /// Akkorde mit Anschlag: keine Sprache, kein Signal.
    func testMusicIsNoTalk() throws {
        let chords = [[261.6, 329.6, 392.0], [220.0, 261.6, 329.6], [174.6, 220.0, 261.6], [196.0, 246.9, 293.7]]
        let frames = try frames(of: write(24) { t in
            let beat = t.truncatingRemainder(dividingBy: 0.5)
            return chords[Int(t / 2) % 4].reduce(0) { $0 + 0.12 * exp(-3 * beat) * (sin(2 * .pi * $1 * t) + 0.4 * sin(4 * .pi * $1 * t)) }
        })
        for windows in try [SpeechDetector().classify(frames: frames, startTime: 0), SpeechDetector(appleIsBlocked: true).classify(frames: frames, startTime: 0)] {
            XCTAssertFalse(windows.isEmpty)
            XCTAssertTrue(SpeechDetector.speechRuns(windows).runs.isEmpty)
        }
        XCTAssertTrue(try TrafficSignal.find(in: frames, startTime: 0).isEmpty)
    }

    func testTrafficSignalSurvivesTheStream() throws {
        let frames = try frames(of: write(15) { t in
            let bed = 0.2 * sin(2 * .pi * 180 * t) + 0.1 * sin(2 * .pi * 910 * t)
            return (3...4.3).contains(t) || (11...11.6).contains(t) ? bed + 0.05 * sin(2 * .pi * 2350 * t + sin(2 * .pi * 123 * t)) : bed
        })
        let found = try TrafficSignal.find(in: frames, startTime: 50)
        XCTAssertEqual(found.map(\.kind), [.start, .end])
        let announcement = try XCTUnwrap(TrafficSignal.announcements(found).first)
        XCTAssertEqual(announcement.lowerBound, 53, accuracy: 0.2)
        XCTAssertEqual(announcement.upperBound, 61.6, accuracy: 0.2)
    }

    func testOwnNetStepsInWhenAppleIsBlocked() throws {
        let frames = try frames(of: write(60) { 0.3 * sin(2 * .pi * 440 * $0) })
        XCTAssertFalse(try SpeechDetector().analyze(frames: frames, startTime: 0).usedOwnNet)
        let start = Date()
        let analysis = try SpeechDetector(appleIsBlocked: true).analyze(frames: frames, startTime: 0)
        print("60 s Ton in", Date().timeIntervalSince(start), "s")
        XCTAssertTrue(analysis.usedOwnNet)
        XCTAssertEqual(analysis.windows.count, 20, accuracy: 1)
    }

    func testDisagreementsAreReported() {
        func windows(_ speech: [Double]) -> [SpeechDetector.Window] {
            speech.enumerated().map { .init(start: Double($0) * 3, duration: 3, speech: $1, music: 0.1) }
        }
        XCTAssertTrue(SpeechDetector.disagreements(apple: windows([0.9, 0.9, 0.1]), own: windows([0.9, 0.1, 0.1])).isEmpty)
        XCTAssertEqual(SpeechDetector.disagreements(apple: windows([0.1, 0.9, 0.9]), own: windows([0.1, 0.2, 0.2])),
                       ["Spracherkennung uneinig 3–9: Apple 0.90/0.10/0.00, eigene 0.20/0.10/0.00"])
    }

    /// Ohne gültige Gewichte gäbe es im Hintergrund keine Erkennung.
    func testPackedWeights() {
        XCTAssertNil(SpeechNet(packed: Data()))
        XCTAssertNil(SpeechNet(packed: Data(count: 100)))
        XCTAssertEqual(SpeechNet.standard.classify([Float](repeating: 0, count: SpeechNet.steps * SpeechNet.bands)[...]).count, 3)
    }

    func testNothingToAnalyze() throws {
        XCTAssertTrue(try SpeechDetector().classify(frames: [], startTime: 0).isEmpty)
        XCTAssertTrue(try TrafficSignal.find(in: [AudioFrame](), startTime: 0).isEmpty)
    }

    /// Der ganze Weg der Nachprüfung mit echter Sprache: Das eigene Netz meldete zu viel und etwas Falsches, eine Ansage gar nicht.
    func testRecheckWithRealTalk() throws {
        let spoken = folder.appendingPathComponent("talk.aiff")
        try run("/usr/bin/say", ["-v", "Samantha", "-o", spoken.path, String(repeating: "Here is the news. Parliament has debated the new budget today. ", count: 4)])
        let talk = try frames(of: spoken), music = try frames(of: write(60) { t in
            [220.0, 277.2, 329.6].reduce(0) { $0 + 0.15 * sin(2 * .pi * $1 * t) } * (0.6 + 0.4 * sin(2 * .pi * 2 * t))
        })
        let engine = TimeShiftEngine(profile: StationProfile(id: "x", name: "X", streamURL: URL(string: "https://example.com")!))
        for part in [music, talk, music, talk, music] { engine.ingest(frames: part) }
        let length = talk.reduce(0) { $0 + $1.duration }
        let first = 60...(60 + length), second = (120 + length)...(120 + 2 * length)

        var recheck = SpeechRecheck()
        recheck.add(9...(180 + 2 * length))
        for range in [(first.lowerBound - 9)...(first.upperBound + 9), 15.0...30] {
            engine.addSpeechSegment(start: range.lowerBound, end: range.upperBound)
            recheck.add(.init(range: range, isFromOwnNet: true))
        }
        let detector = SpeechDetector()
        while let piece = recheck.next(playTime: nil, oldestTime: 0, liveTime: engine.snapshot().liveTime) {
            let grids = try XCTUnwrap(detector.appleGrids(frames: engine.audio(from: piece.audioStart, to: piece.end), startTime: piece.audioStart))
            XCTAssertEqual(grids.count, 4)
            engine.apply(recheck.add(grids, for: piece))
        }
        let segments = engine.snapshot().segments
        XCTAssertEqual(segments.count, 2)
        for (segment, expected) in zip(segments, [first, second]) {
            XCTAssertEqual(segment.start, expected.lowerBound, accuracy: 4)
            XCTAssertEqual(segment.end ?? 0, expected.upperBound, accuracy: 4)
        }
        XCTAssertNil(SpeechDetector(appleIsBlocked: true).appleGrids(frames: talk, startTime: 0))
    }

    /// Der Ton klingt in jedem Format der Sender gleich: zweimal kurz ein klarer Ton um 670 Hz.
    func testBufferToneInEveryFormat() throws {
        let mp3: [[UInt8]] = [[0xFF, 0xFB, 0x90, 0x64], [0xFF, 0xFB, 0x94, 0x04], [0xFF, 0xFB, 0x98, 0xC4], [0xFF, 0xFA, 0x90, 0xC4],
                              [0xFF, 0xF3, 0x80, 0x64], [0xFF, 0xF3, 0x84, 0xC4], [0xFF, 0xF3, 0x88, 0x04]]
        var samples = mp3.compactMap(AudioFrame.silent(header:))
        for (rate, channels) in [(44100, 2), (48000, 1), (22050, 2), (24000, 1)] {
            let bytes = AudioFrame.adtsHeader(sampleRate: rate, channels: channels, payload: 9) + [UInt8](repeating: 0, count: 9)
            samples.append(AudioFrame(header: try XCTUnwrap(AudioFrameHeader(adts: bytes[...])), data: Data(bytes)))
        }
        XCTAssertEqual(samples.count, 11)
        for sample in samples {
            let name = "\(sample.header.codec) \(sample.header.sampleRate) Hz, \(sample.header.channels) Kanäle"
            let tone = BufferTone.frames(like: sample)
            XCTAssertEqual(tone.reduce(0) { $0 + $1.duration }, BufferTone.duration, accuracy: 0.13, name)
            let quiet = Array(repeating: sample.silenced(), count: 10)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(sample.header.codec.fileExtension)")
            defer { try? FileManager.default.removeItem(at: url) }
            try (quiet + tone + quiet).reduce(into: Data()) { $0 += $1.data }.write(to: url)
            let file = try AVAudioFile(forReading: url)
            let audio = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length + 8192)))
            try file.read(into: audio)
            let rate = file.processingFormat.sampleRate
            for channel in 0..<Int(file.processingFormat.channelCount) {
                let x = (0..<Int(audio.frameLength)).map { Double(audio.floatChannelData![channel][$0]) }
                let peak = x.map(abs).max() ?? 0
                let size = 65536
                let setup = try XCTUnwrap(vDSP_DFT_zop_CreateSetupD(nil, vDSP_Length(size), .FORWARD))
                defer { vDSP_DFT_DestroySetupD(setup) }
                let none = [Double](repeating: 0, count: size)
                var re = none, im = none
                vDSP_DFT_ExecuteD(setup, Array((x + none).prefix(size)), none, &re, &im)
                let spectrum = (1..<size / 2).map { (f: Double($0) * rate / Double(size), p: re[$0] * re[$0] + im[$0] * im[$0]) }
                let best = spectrum.max { $0.p < $1.p }!
                let near = spectrum.filter { abs($0.f - best.f) <= 150 }.reduce(0) { $0 + $1.p }
                let purity = near / spectrum.reduce(0) { $0 + $1.p }
                XCTAssertEqual(peak, BufferTone.peak, accuracy: 0.12, name)
                XCTAssertEqual(best.f, BufferTone.frequency, accuracy: 130, name)
                XCTAssertGreaterThan(purity, 0.95, name)
                // Je 10 ms der lauteste Wert: zwei Töne mit einer leisen Stelle dazwischen.
                let step = Int(rate / 100)
                let loud = stride(from: 0, to: x.count - step, by: step).map { x[$0..<$0 + step].reduce(0) { max($0, abs($1)) } }
                let first = try XCTUnwrap(loud.firstIndex { $0 > peak / 2 }), last = try XCTUnwrap(loud.lastIndex { $0 > peak / 2 })
                XCTAssertEqual(Double(last - first) / 100, 0.17, accuracy: 0.05, name)
                XCTAssertLessThan(loud[first...last].min() ?? 1, peak / 4, name)
            }
        }
    }

    /// Mit Überblenden, gleichmäßiger Lautstärke oder auf dem Mac über AirPlay wird der Strom umgerechnet: Der Ton bleibt darin
    /// so laut, mitten zwischen Musik und Stille und auch bei HE-AAC.
    func testBufferToneSurvivesConversion() throws {
        let music = try write(4) { 0.3 * sin(2 * .pi * 1500 * $0) }
        var streams = [("AAC", try frames(of: music))]
        for kind in ["aach", "aacp"] {
            let file = folder.appendingPathComponent("\(kind).aac")
            try run("/usr/bin/afconvert", ["-f", "adts", "-d", "\(kind)@44100", "-c", "2", "-b", kind == "aach" ? "64000" : "32000", music.path, file.path])
            var parser = AudioFrameParser()
            streams.append((kind, try parser.feed(Data(contentsOf: file))))
        }
        let empty = AudioFrame(header: AudioFrameHeader(0xFF, 0xFB, 0x90, 0x64)!, data: AudioFrame.silent(header: [0xFF, 0xFB, 0x90, 0x64])!.data)
        streams.append(("MP3", Array(repeating: empty, count: 150)))
        for (name, stream) in streams {
            let quiet = Array(repeating: stream[60].silenced(), count: 30)
            let tone = BufferTone.frames(like: stream[60])
            XCTAssertFalse(tone.isEmpty, name)
            let mixer = try XCTUnwrap(StreamMixer(sample: stream), name)
            var parser = AudioFrameParser()
            let out = parser.feed(mixer.process(Array(stream[..<60]), volume: 1) + mixer.process(quiet, volume: 1)
                + mixer.process(tone, volume: 1) + mixer.process(quiet, volume: 1))
            let audio = try XCTUnwrap(try XCTUnwrap(StreamMixer(sample: out)).decode(out))
            let x = (0..<Int(audio.frameLength)).map { abs(audio.floatChannelData![0][$0]) }
            let musicEnd = Int(60 * stream[0].duration * audio.format.sampleRate)
            let peak = x.dropFirst(musicEnd + Int(0.3 * audio.format.sampleRate)).max() ?? 0
            XCTAssertEqual(Double(peak), BufferTone.peak, accuracy: 0.15, name)
        }
    }

    /// Musik beim Nachpuffern, am dekodierten Ton: gleichmäßig über das Ende der Schleife hinweg, danach blendet sie aus.
    func testLoopWhileBuffering() throws {
        BufferLoop.file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Resources/BufferLoop.m4a").standardizedFileURL
        defer { BufferLoop.file = nil }
        let original = try AVAudioFile(forReading: XCTUnwrap(BufferLoop.file))
        XCTAssertEqual(original.length, 384_000)
        let mp3 = try XCTUnwrap(AudioFrame.silent(header: [0xFF, 0xFB, 0x90, 0x64]))
        let slow = try XCTUnwrap(AudioFrame.silent(header: [0xFF, 0xF3, 0x84, 0xC4]))
        for (name, frame) in [("MP3", mp3), ("MP3 24 kHz mono", slow), ("AAC", try frames(of: write(1) { _ in 0 })[20].silenced())] {
            let d = frame.duration, count = Int(20 / d)
            var stream = (0..<count).map { i in
                var next = frame
                next.loopTime = Double(i) * d
                return next
            }
            stream += Array(repeating: frame, count: Int(3 / d))
            let mixer = try XCTUnwrap(StreamMixer(sample: Array(repeating: frame, count: 40)), name)
            var parser = AudioFrameParser(), data = Data()
            for i in stride(from: 0, to: stream.count, by: 7) { data += mixer.process(Array(stream[i..<min(i + 7, stream.count)]), volume: 1) }
            let out = parser.feed(data)
            XCTAssertEqual(out.reduce(0) { $0 + $1.duration }, 23, accuracy: 0.3, name)
            let audio = try XCTUnwrap(try XCTUnwrap(StreamMixer(sample: out)).decode(out))
            let rate = audio.format.sampleRate, x = UnsafeBufferPointer(start: audio.floatChannelData![0], count: Int(audio.frameLength))
            func loudness(_ from: Double, _ seconds: Double) -> Double {
                let part = x[Int(from * rate)..<Int((from + seconds) * rate)]
                return Double(part.reduce(0) { $0 + $1 * $1 } / Float(part.count)).squareRoot()
            }
            XCTAssertEqual(loudness(2, 8), 0.105, accuracy: 0.02, name)
            XCTAssertEqual(loudness(10, 8), loudness(2, 8), accuracy: 0.002, name)
            // Zweimal dieselbe Schleife, 8 s versetzt: Sie läuft genau rund.
            let from = Int(7.5 * rate), shift = Int(8 * rate)
            let difference = (0..<Int(rate)).reduce(Float(0)) { max($0, abs(x[from + $1] - x[from + $1 + shift])) }
            XCTAssertLessThan(difference, 0.05, name)
            XCTAssertLessThan(loudness(21.2, 1), 0.001, name)
        }
    }

    /// Überblenden: Jeder Frame hat eine andere Lautstärke, auch einzeln umgerechnet geht nichts verloren.
    func testAACKeepsItsLengthWhenEveryFrameChanges() throws {
        let sine = try frames(of: write(4) { 0.5 * sin(2 * .pi * 440 * $0) })
        let volume = try XCTUnwrap(StreamMixer(sample: sine))
        var parser = AudioFrameParser()
        var data = Data()
        for (i, frame) in sine.enumerated() { data += volume.process([frame], volume: 1 - Float(i) / Float(sine.count)) }
        let faded = parser.feed(data)
        XCTAssertEqual(Double(faded.count), Double(sine.count), accuracy: 6)
        let audio = try XCTUnwrap(try XCTUnwrap(StreamMixer(sample: faded)).decode(faded))
        let count = Int(audio.frameLength)
        func peak(_ range: Range<Int>) -> Float { range.reduce(Float(0)) { max($0, abs(audio.floatChannelData![0][$1])) } }
        XCTAssertEqual(peak(count / 2 - 2000..<count / 2 + 2000) / peak(count / 8 - 2000..<count / 8 + 2000), 0.5 / 0.875, accuracy: 0.06)
    }

    /// Überblenden am dekodierten Ton: Der erste Song wird leiser, der zweite lauter, ohne Lücke, und nichts verrutscht.
    func testTwoSongsAreMixed() throws {
        let first = try frames(of: write(6) { 0.4 * sin(2 * .pi * 440 * $0) })
        let second = try frames(of: write(6) { 0.4 * sin(2 * .pi * 1500 * $0) })
        // MP3 aus zwei Frames des Tons beim Nachpuffern: Einen MP3-Encoder hat das System nicht.
        let empty = AudioFrame(header: AudioFrameHeader(0xFF, 0xFB, 0xB0, 0x00)!, data: Data([0xFF, 0xFB, 0xB0, 0x00] + [UInt8](repeating: 0, count: 622)))
        let tone = BufferTone.frames(like: empty) { _ in 1 }
        let mp3 = (0..<220).map { tone[4 + $0 % 2] }
        for (name, a, b) in [("AAC", first, second), ("MP3", mp3, mp3)] {
            let count = 80, before = 120, after = 60
            var stream = Array(a[..<before])
            for i in 0..<count {
                let x = (Float(i) + 0.5) / Float(count) * .pi / 2
                var frame = b[i], last = a[before + i]
                frame.gain = sin(x)
                last.gain = cos(x)
                frame.underneath = [last]
                stream.append(frame)
            }
            stream += b[count..<count + after]
            let mixer = try XCTUnwrap(StreamMixer(sample: a))
            var parser = AudioFrameParser()
            var data = Data()
            for i in stride(from: 0, to: stream.count, by: 7) { data += mixer.process(Array(stream[i..<min(i + 7, stream.count)]), volume: 1) }
            let out = parser.feed(data)
            let duration = stream.reduce(0) { $0 + $1.duration }
            XCTAssertEqual(out.reduce(0) { $0 + $1.duration }, duration, accuracy: 0.15, name)
            let audio = try XCTUnwrap(try XCTUnwrap(StreamMixer(sample: out)).decode(out))
            let samples = UnsafeBufferPointer(start: audio.floatChannelData![0], count: Int(audio.frameLength))
            func level(_ frequency: Double, at time: Double) -> Double {
                let start = Int(time * 44100), range = start..<start + 4410
                let (re, im) = range.reduce((0.0, 0.0)) { sum, i in
                    let w = 2 * .pi * frequency * Double(i) / 44100
                    return (sum.0 + Double(samples[i]) * cos(w), sum.1 + Double(samples[i]) * sin(w))
                }
                return 2 * (re * re + im * im).squareRoot() / Double(range.count)
            }
            func loudness(at time: Double) -> Float {
                let start = Int(time * 44100)
                return ((start..<start + 2205).reduce(Float(0)) { $0 + samples[$1] * samples[$1] } / 2205).squareRoot()
            }
            let d = a[0].duration, start = Double(before) * d, length = Double(count) * d
            let usual = loudness(at: 1)
            for time in stride(from: 0.5, to: duration - 0.5, by: 0.05) {
                XCTAssertGreaterThan(loudness(at: time), usual * 0.8, "\(name): Lücke bei \(time)")
            }
            guard name == "AAC" else { continue }
            XCTAssertEqual(level(440, at: start - 0.5), 0.4, accuracy: 0.03)
            XCTAssertLessThan(level(1500, at: start - 0.5), 0.01)
            XCTAssertEqual(level(440, at: start + length / 2), 0.28, accuracy: 0.04)
            XCTAssertEqual(level(1500, at: start + length / 2), 0.28, accuracy: 0.04)
            XCTAssertLessThan(level(440, at: start + length + 0.3), 0.01)
            XCTAssertEqual(level(1500, at: start + length + 0.3), 0.4, accuracy: 0.03)
        }
    }

    /// Verbindet sich jemand mitten in der Wiedergabe neu, kommt nur zurück, was noch niemand gehört hat – nicht alles seit dem Start.
    func testReconnectReturnsOnlyWhatNobodyHeard() throws {
        let frame = AudioFrame(header: AudioFrameHeader(0xFF, 0xFB, 0xB0, 0x00)!, data: Data([0xFF, 0xFB, 0xB0, 0x00] + [UInt8](repeating: 0, count: 622)))
        let output = AVPlayerOutput { _, _ in Array(repeating: frame, count: 20) }
        let discarded = Collected<Double>()
        output.onDiscarded = { discarded.add($0) }
        output.setVolume(0)
        _ = try output.start(codec: .mp3, sample: [frame])
        defer { output.stop() }
        let end = Date().addingTimeInterval(20)
        while output.server.served - output.unheard < 6, Date() < end { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1)) }
        let served = output.server.served
        XCTAssertGreaterThan(served, 6)
        let before = discarded.values.count
        let task = URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:\(try output.server.start())/again.mp3")!)
        task.resume()
        while discarded.values.count == before, Date() < end { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05)) }
        XCTAssertEqual(discarded.values.count, before + 1)
        XCTAssertLessThan(discarded.values.last ?? .infinity, 5)
        task.cancel()
    }

    /// Überblenden bei einem MP3-Sender mit dem echten Player (ohne Ton): Er bekommt AAC und spielt über den Schnitt hinweg.
    func testPlayerPlaysAcrossAnOverlap() throws {
        let frame = AudioFrame(header: AudioFrameHeader(0xFF, 0xFB, 0xB0, 0x00)!, data: Data([0xFF, 0xFB, 0xB0, 0x00] + [UInt8](repeating: 0, count: 622)))
        let engine = TimeShiftEngine(profile: StationProfile(id: "test", name: "Test", streamURL: URL(string: "http://localhost")!), mode: .skip)
        engine.ingest(frames: Array(repeating: frame, count: 2000))
        engine.addNoMusic(start: 3, end: 20)
        engine.fade = 1
        engine.startPlayback(delay: 10_000)
        let output = AVPlayerOutput { engine.nextFrames(maxBytes: $0, maxPackets: $1) }
        output.onDiscarded = { engine.seek(by: -$0) }
        output.setVolume(0)
        output.server.setMixes(true)
        engine.overlaps = try output.start(codec: .mp3, sample: engine.recentFrames())
        XCTAssertTrue(engine.overlaps)
        defer { output.stop() }
        let started = Date()
        var heard = 0.0
        while heard < 23, Date().timeIntervalSince(started) < 20 {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            XCTAssertFalse(output.checkFailed())
            guard Date().timeIntervalSince(started) > 1 else { continue }       // erst steht die Stelle noch nicht fest
            let now = engine.playTime(before: output.unheard) ?? 0
            XCTAssertFalse((2.2..<19.9).contains(now), "\(now)")       // nie in dem, was wegfällt
            XCTAssertGreaterThan(now, heard - 0.3)
            // Was die Probe-Verbindung des Players bekam, kommt noch einmal: Vom Anfang fehlt nichts.
            if heard == 0 { XCTAssertLessThan(now, Date().timeIntervalSince(started) + 0.2) }
            heard = max(heard, now)
        }
        // 2 s bis zum Übergang, 3 s danach: in Echtzeit gespielt, nicht nur abgeholt.
        XCTAssertGreaterThan(Date().timeIntervalSince(started), 4.5)
        XCTAssertGreaterThanOrEqual(heard, 23)
    }

    /// AirPlay auf dem Mac: Die Lautstärke wird in den AAC-Strom eingerechnet.
    func testVolumeIsAppliedToAAC() throws {
        let sine = try frames(of: write(4) { 0.5 * sin(2 * .pi * 440 * $0) })
        func level(_ frames: [AudioFrame]) throws -> Float {
            let audio = try XCTUnwrap(try XCTUnwrap(StreamMixer(sample: frames)).decode(frames))
            let middle = Int(audio.frameLength) / 4..<Int(audio.frameLength) * 3 / 4
            return (middle.reduce(Float(0)) { $0 + pow(audio.floatChannelData![0][$1], 2) } / Float(middle.count)).squareRoot()
        }
        let original = try level(sine)
        for volume in [Float(1), 0.5] {
            var parser = AudioFrameParser()
            let changed = parser.feed(try XCTUnwrap(StreamMixer(sample: sine)).process(sine, volume: volume))
            XCTAssertGreaterThan(changed.count, 150)
            XCTAssertEqual(try level(changed) / original, volume, accuracy: 0.03)
        }
        XCTAssertNil(StreamMixer(sample: []))
    }

    func testLogIsAppendedAsTable() throws {
        let logger = EventLogger(stationID: "test", directory: folder)
        logger.write([])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        for time in [1.0, 2.5] { logger.write([LoggedEvent(date: Date(), event: .note("Hinweis", streamTime: time))]) }
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map { $0.split(separator: "\t").dropFirst().joined(separator: "|") }
        XCTAssertEqual(lines, ["ereignis|streamzeit|detail", "INFO|1.00|Hinweis", "INFO|2.50|Hinweis"])
    }
}
