import AVFoundation
import AudioToolbox
import XCTest
@testable import SmartRadioCore

/// Ogg (Opus, FLAC) und FLAC am Stück werden zu AAC, das der übrige Weg schon kennt.
/// Die Testdaten entstehen hier aus einem Ton: keine Aufnahmen fremder Sender im Projekt.
final class TranscodeTests: XCTestCase {

    // MARK: Ogg

    func testOggPacketsAcrossPagesAndChunks() throws {
        let long = Data((0 ..< 700).map { UInt8($0 & 0xFF) })      // geht über eine Seite hinaus
        var ogg = OggWriter(serial: 7)
        ogg.add(Data("first".utf8), first: true)
        ogg.add(long, splitAt: 510)
        ogg.add(Data("last".utf8))
        var reader = OggReader()
        var packets: [OggPacket] = []
        // In kleinen Stücken, wie aus dem Netz.
        for chunk in ogg.data.chunked(17) { packets += try XCTUnwrap(reader.feed(chunk)) }
        XCTAssertEqual(packets.map(\.data), [Data("first".utf8), long, Data("last".utf8)])
        XCTAssertEqual(packets.map(\.isFirst), [true, false, false])
        XCTAssertEqual(Set(packets.map(\.serial)), [7])
    }

    func testOggSkipsDamagedPagesAndGivesUpOnOtherData() throws {
        var ogg = OggWriter(serial: 1)
        ogg.add(Data("a".utf8))
        ogg.add(Data("b".utf8))
        var bytes = [UInt8](ogg.data)
        bytes[bytes.count - 1] ^= 0xFF                              // letzte Seite kaputt
        var reader = OggReader()
        XCTAssertEqual(try XCTUnwrap(reader.feed(Data(bytes))).map(\.data), [Data("a".utf8)])

        var other = OggReader()
        XCTAssertNil(other.feed(Data(repeating: 0x42, count: OggReader.giveUpAfter + 10)))
    }

    func testCommentsGiveTheTitle() {
        var tags = Data("OpusTags".utf8)
        tags += Self.comments(["ARTIST=Nele Birnbaum", "title=Kaffee um drei"])
        let comments = OggCodec.opus.comments(in: tags)
        XCTAssertEqual(comments.flatMap(VorbisComments.title), "Nele Birnbaum - Kaffee um drei")
        XCTAssertEqual(VorbisComments.title(from: ["TITLE": "Schon beides - im Titel"]), "Schon beides - im Titel")
        XCTAssertNil(VorbisComments.title(from: [:]))
    }

    func testOggOpusBecomesAACWithTitlesPerSong() throws {
        let packets = try Self.opusPackets(seconds: 2)
        var ogg = OggWriter(serial: 1)
        for (song, serial) in [("Erster", UInt32(1)), ("Zweiter", 2)] {
            ogg.serial = serial
            ogg.add(Self.opusHead, first: true)
            ogg.add(Data("OpusTags".utf8) + Self.comments(["ARTIST=Band", "TITLE=\(song)"]))
            for packet in packets { ogg.add(packet) }
        }
        let outputs = try transcode(ogg.data)
        XCTAssertEqual(outputs.titles, ["Band - Erster", "Band - Zweiter"])
        // Der Titel des zweiten Songs steht hinter dem Audio des ersten.
        XCTAssertGreaterThan(outputs.durationBefore(title: 1), 1.5)
        XCTAssertEqual(outputs.frames.first?.header.sampleRate, 48000)
        XCTAssertEqual(outputs.frames.first?.header.channels, 2)
        XCTAssertEqual(outputs.duration, 4, accuracy: 0.2)
    }

    // MARK: FLAC

    func testFLACStreamBecomesAAC() throws {
        let flac = try Self.flacFile(seconds: 3)
        XCTAssertTrue(FLACReader.looksLikeFLAC(flac))
        let outputs = try transcode(flac)
        XCTAssertEqual(outputs.frames.first?.header.sampleRate, 44100)
        XCTAssertEqual(outputs.duration, 3, accuracy: 0.2)
        XCTAssertTrue(outputs.titles.isEmpty)
    }

    func testOggFLACBecomesAAC() throws {
        let flac = [UInt8](try Self.flacFile(seconds: 2))
        // Kopf von FLAC am Stück: „fLaC“ und Blöcke; der STREAMINFO-Block kommt ins erste Ogg-Paket.
        var i = 4, streamInfo = Data()
        while true {
            let last = flac[i] & 0x80 != 0, length = Int(flac[i + 1]) << 16 | Int(flac[i + 2]) << 8 | Int(flac[i + 3])
            if flac[i] & 0x7F == 0 { streamInfo = Data(flac[i ..< i + 4 + length]) }
            i += 4 + length
            if last { break }
        }
        var frames: [Data] = []
        var start = i, next = i + 16
        while next + 16 <= flac.count {
            if FLACReader.headerLength(flac, at: next) != nil, FLACReader.crc16(flac, start, next) == 0 {
                frames.append(Data(flac[start ..< next])); start = next; next += 16
            } else { next += 1 }
        }
        frames.append(Data(flac[start...]))
        var ogg = OggWriter(serial: 3)
        var first = Data([0x7F]) + Data("FLAC".utf8) + Data([1, 0, 0, 1]) + Data("fLaC".utf8) + streamInfo
        first[13] = 0x00                                            // dort ist STREAMINFO nicht der letzte Block
        ogg.add(first, first: true)
        ogg.add(Data([0x84, 0, 0, UInt8(Self.comments(["TITLE=Im Ogg"]).count)]) + Self.comments(["TITLE=Im Ogg"]))
        for frame in frames { ogg.add(frame) }
        let outputs = try transcode(ogg.data)
        XCTAssertEqual(outputs.titles, ["Im Ogg"])
        XCTAssertEqual(outputs.duration, 2, accuracy: 0.2)
    }

    func testFLACFrameHeaderNeedsItsChecksum() throws {
        let flac = [UInt8](try Self.flacFile(seconds: 1))
        let start = try XCTUnwrap((0 ..< flac.count - 16).first { FLACReader.headerLength(flac, at: $0) != nil })
        var broken = flac
        broken[start + 2] ^= 0x10
        XCTAssertNil(FLACReader.headerLength(broken, at: start))
    }

    // MARK: Anderes

    func testOtherFormatsAreLeftAloneOrRefused() throws {
        XCTAssertNil(StreamTranscoder.make(for: Data([0xFF, 0xFB, 0x90, 0x00])))       // MP3
        XCTAssertNil(StreamTranscoder.make(for: Data([0xFF, 0xF1, 0x50, 0x80])))       // AAC
        var video = OggWriter(serial: 9)
        video.add(Data([0x80]) + Data("theora".utf8) + Data(repeating: 0, count: 30), first: true)
        let transcoder = try XCTUnwrap(StreamTranscoder.make(for: video.data))
        XCTAssertEqual(transcoder.feed(video.data), [.unsupported("Ogg Theora (Video)")])
    }

    func testPagesForADecoderReadBackAsThePacket() {
        var sequence: UInt32 = 0
        let small = Data((0 ..< 30).map { UInt8($0) })
        let large = Data((0 ..< 70000).map { UInt8(truncatingIfNeeded: $0 * 7) })
        let pages = OggReader.pages(for: small, sequence: &sequence, first: true)
            + OggReader.pages(for: large, sequence: &sequence, first: false)
        XCTAssertEqual(sequence, 3)   // das große Paket braucht zwei Seiten
        var reader = OggReader()
        let packets = reader.feed(pages)
        XCTAssertEqual(packets?.map(\.data), [small, large])
        XCTAssertEqual(packets?.map(\.isFirst), [true, false])
    }

    func testVorbisHeadersComeBackFromTheCookie() {
        let headers = [Data(repeating: 1, count: 30), Data(repeating: 3, count: 300), Data(repeating: 5, count: 40)]
        var cookie = Data([2, 30, 255, 45])
        for header in headers { cookie += header }
        XCTAssertEqual(VorbisDecoder.headers(in: cookie), headers)
        XCTAssertNil(VorbisDecoder.headers(in: Data([2, 30])))
        // Keine gültigen Vorbis-Köpfe: kein Decoder statt eines Absturzes.
        var f = AudioStreamBasicDescription()
        f.mFormatID = OggCodec.vorbisFormat
        f.mSampleRate = 44100
        f.mChannelsPerFrame = 2
        XCTAssertNil(VorbisDecoder(CodecSetup(format: f, cookie: cookie)))
    }

    func testContinuationWithoutItsStartIsDropped() throws {
        let a = Data(repeating: 1, count: 40), b = Data(repeating: 2, count: 600), c = Data(repeating: 3, count: 50)
        var ogg = OggWriter(serial: 1)
        ogg.add(a, first: true)
        ogg.add(b, splitAt: 510)
        ogg.add(c)
        // Die Seite mit dem Anfang von b geht verloren.
        let starts = (0 ..< ogg.data.count - 3).filter { ogg.data[$0 ..< $0 + 4] == Data("OggS".utf8) }
        var damaged = ogg.data
        damaged.removeSubrange(starts[1] ..< starts[2])
        var reader = OggReader()
        XCTAssertEqual(reader.feed(damaged)?.map(\.data), [a, c])
    }

    func testDecoderStaysWhenOnlyTheCommentsChange() throws {
        let id = Data([1]) + Data("vorbis".utf8) + Data([0, 0, 0, 0, 2, 0x44, 0xAC, 0, 0]) + Data(repeating: 0, count: 14)
        let setup = Data([5]) + Data("vorbis".utf8) + Data(repeating: 7, count: 20)
        func comment(_ title: String) -> Data { Data([3]) + Data("vorbis".utf8) + Self.comments(["TITLE=\(title)"]) }
        let first = try XCTUnwrap(OggCodec.vorbis.setup(from: [id, comment("Eins"), setup]))
        let second = try XCTUnwrap(OggCodec.vorbis.setup(from: [id, comment("Zwei"), setup]))
        XCTAssertNotEqual(first.cookie, second.cookie)
        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first, try XCTUnwrap(OggCodec.vorbis.setup(from: [id, comment("Eins"), setup + Data([9])])))
    }

    func testDamagedFLACFrameCostsOnlyThatFrame() throws {
        var flac = try Self.flacFile(seconds: 3)
        flac[flac.count / 2] ^= 0x5A
        let outputs = try transcode(flac)
        XCTAssertEqual(outputs.duration, 3, accuracy: 0.3)
    }

    func testEncoderHandsOverItsRestWhenFinished() throws {
        let encoder = try XCTUnwrap(AACEncoder(rate: 44100, channels: 2))
        let tone = (0 ..< 3000).map { Float(sin(Double($0 / 2) * 0.05)) * 0.3 }   // 1500 Frames
        var parser = AudioFrameParser()
        let before = parser.feed(encoder.encode(tone)).count
        let after = parser.feed(encoder.finish()).count
        XCTAssertGreaterThan(after, 0)
        XCTAssertGreaterThanOrEqual((before + after) * 1024, 1500)
        XCTAssertTrue(encoder.finish().isEmpty)
    }

    func testStationSwitchingToAnUnknownCodecIsReported() throws {
        var ogg = OggWriter(serial: 1)
        ogg.add(Self.opusHead, first: true)
        ogg.add(Data("OpusTags".utf8) + Self.comments([]))
        for packet in try Self.opusPackets(seconds: 1) { ogg.add(packet) }
        ogg.serial = 2
        ogg.add(Data("Speex   ".utf8) + Data(repeating: 0, count: 72), first: true)
        for _ in 0 ..< 250 { ogg.add(Data(repeating: 1, count: 20)) }
        let transcoder = try XCTUnwrap(StreamTranscoder.make(for: ogg.data))
        let outputs = ogg.data.chunked(4096).flatMap { transcoder.feed($0) }
        XCTAssertEqual(outputs.last, .unsupported("Ogg Speex"))
        XCTAssertTrue(outputs.contains { if case .audio = $0 { true } else { false } })
    }

    func testSurroundIsNamedInTheMessage() throws {
        var head = [UInt8](Self.opusHead)
        head[9] = 6
        head[18] = 1   // Kanalbelegung 1 (Surround) braucht noch eine Tabelle
        var ogg = OggWriter(serial: 1)
        ogg.add(Data(head) + Data([4, 2, 0, 4, 1, 2, 3, 5]), first: true)
        ogg.add(Data("OpusTags".utf8) + Self.comments([]))
        let transcoder = try XCTUnwrap(StreamTranscoder.make(for: ogg.data))
        XCTAssertEqual(transcoder.feed(ogg.data), [.unsupported("Opus Surround (6 Kanäle)")])
    }

    func testSearchOffersOggAndFLAC() throws {
        func station(_ codec: String) throws -> RadioBrowserStation {
            try JSONDecoder().decode(RadioBrowserStation.self, from: Data("""
            {"stationuuid":"x","name":"n","url_resolved":"https://example.com/s","codec":"\(codec)","bitrate":0,
             "favicon":"","country":"","votes":0}
            """.utf8))
        }
        for codec in ["OGG", "OPUS", "FLAC", "VORBIS", "MP3", "AAC+"] { XCTAssertTrue(try station(codec).isSupported, codec) }
        XCTAssertFalse(try station("AAC,H.264").isSupported)
    }

    // MARK: Hilfen

    private struct Result {
        var outputs: [StreamTranscoder.Output]
        var frames: [AudioFrame] { framesBefore(outputs.count) }
        var titles: [String] { outputs.compactMap { if case .title(let t) = $0 { t } else { nil } } }
        var duration: Double { frames.reduce(0) { $0 + $1.duration } }
        func durationBefore(title n: Int) -> Double {
            var seen = -1
            let index = outputs.firstIndex { if case .title = $0 { seen += 1; return seen == n }; return false } ?? outputs.count
            return framesBefore(index).reduce(0) { $0 + $1.duration }
        }
        private func framesBefore(_ end: Int) -> [AudioFrame] {
            var parser = AudioFrameParser()
            var frames: [AudioFrame] = []
            for case .audio(let d) in outputs.prefix(end) { frames += parser.feed(d) }
            return frames
        }
    }

    private func transcode(_ data: Data) throws -> Result {
        let transcoder = try XCTUnwrap(StreamTranscoder.make(for: data))
        var outputs: [StreamTranscoder.Output] = []
        for chunk in data.chunked(4096) { outputs += transcoder.feed(chunk) }
        XCTAssertFalse(outputs.contains { if case .unsupported = $0 { true } else { false } }, "\(outputs)")
        return Result(outputs: outputs)
    }

    static func comments(_ entries: [String]) -> Data {
        func le(_ n: Int) -> Data { Data([UInt8(n & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n >> 16 & 0xFF), UInt8(n >> 24)]) }
        var d = le(4) + Data("test".utf8) + le(entries.count)
        for e in entries { d += le(e.utf8.count) + Data(e.utf8) }
        return d
    }

    /// OpusHead: Version 1, Stereo, 312 Vorlauf-Samples, 48 kHz, keine Verstärkung, Mapping 0.
    static let opusHead = Data("OpusHead".utf8) + Data([1, 2, 0x38, 0x01, 0x80, 0xBB, 0, 0, 0, 0, 0])

    static func tone(rate: Double, seconds: Double) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let n = AVAudioFrameCount(rate * seconds)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n)!
        buffer.frameLength = n
        for i in 0 ..< Int(n) {
            let t = Double(i) / rate
            buffer.floatChannelData![0][i] = Float(0.3 * sin(2 * .pi * 440 * t))
            buffer.floatChannelData![1][i] = Float(0.3 * sin(2 * .pi * 660 * t))
        }
        return buffer
    }

    static func flacFile(seconds: Double) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("transcode-\(UUID()).flac")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: 44100,
                                                                    AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16])
            try file.write(from: tone(rate: 44100, seconds: seconds))
        }
        return try Data(contentsOf: url)
    }

    /// Ton als Opus-Pakete zu 20 ms, mit dem Encoder des Systems.
    static func opusPackets(seconds: Double) throws -> [Data] {
        let pcm = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 2, interleaved: true)!
        var out = AudioStreamBasicDescription()
        out.mFormatID = kAudioFormatOpus
        out.mSampleRate = 48000
        out.mChannelsPerFrame = 2
        out.mFramesPerPacket = 960
        let opus = try XCTUnwrap(AVAudioFormat(streamDescription: &out))
        let converter = try XCTUnwrap(AVAudioConverter(from: pcm, to: opus))
        let source = tone(rate: 48000, seconds: seconds)
        let interleaved = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: source.frameLength)!
        interleaved.frameLength = source.frameLength
        for i in 0 ..< Int(source.frameLength) {
            interleaved.floatChannelData![0][2 * i] = source.floatChannelData![0][i]
            interleaved.floatChannelData![0][2 * i + 1] = source.floatChannelData![1][i]
        }
        var given = false
        var packets: [Data] = []
        while true {
            let buffer = AVAudioCompressedBuffer(format: opus, packetCapacity: 16, maximumPacketSize: 1500)
            var error: NSError?
            let status = converter.convert(to: buffer, error: &error) { _, state in
                if given { state.pointee = .endOfStream; return nil }
                given = true
                state.pointee = .haveData
                return interleaved
            }
            for k in 0 ..< Int(buffer.packetCount) {
                let d = buffer.packetDescriptions![k]
                packets.append(Data(bytes: buffer.data + Int(d.mStartOffset), count: Int(d.mDataByteSize)))
            }
            if status != .haveData { break }
        }
        XCTAssertGreaterThan(packets.count, Int(seconds * 40))
        return packets
    }
}

/// Schreibt Ogg-Seiten: ein Paket pro Seite, auf Wunsch über zwei Seiten verteilt.
private struct OggWriter {
    var serial: UInt32
    private(set) var data = Data()
    private var sequence: UInt32 = 0

    init(serial: UInt32) { self.serial = serial }

    mutating func add(_ packet: Data, first: Bool = false, splitAt: Int? = nil) {
        guard let split = splitAt else { return page(packet, flags: first ? 2 : 0, ends: true) }
        page(packet.prefix(split), flags: first ? 2 : 0, ends: false)
        page(packet.dropFirst(split), flags: 1, ends: true)
    }

    /// `ends`: Das Paket endet auf dieser Seite. Ein Stück, das weitergeht, braucht volle 255er-Segmente.
    private mutating func page(_ body: Data, flags: UInt8, ends: Bool) {
        var lacing: [UInt8] = []
        var n = body.count
        while n >= 255 { lacing.append(255); n -= 255 }
        if ends { lacing.append(UInt8(n)) } else { precondition(n == 0, "Stück muss ein Vielfaches von 255 sein") }
        func le(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24)] }
        var bytes: [UInt8] = Array("OggS".utf8) + [0, flags] + [UInt8](repeating: 0, count: 8)
        bytes += le(serial) + le(sequence) + [0, 0, 0, 0] + [UInt8(lacing.count)] + lacing + [UInt8](body)
        let crc = OggReader.checksum(bytes)
        bytes[22 ..< 26] = ArraySlice(le(crc))
        data.append(contentsOf: bytes)
        sequence += 1
    }
}

private extension Data {
    func chunked(_ size: Int) -> [Data] {
        stride(from: 0, to: count, by: size).map { Data(self[startIndex + $0 ..< startIndex + Swift.min($0 + size, count)]) }
    }
}
