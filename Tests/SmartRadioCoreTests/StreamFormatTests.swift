import XCTest
@testable import SmartRadioCore

final class StreamFormatTests: XCTestCase {
    let base = URL(string: "https://example.com/radio/list.m3u")!

    func testSearchResultsNameHLS() throws {
        func station(_ codec: String, hls: Int?) throws -> RadioBrowserStation {
            let hlsField = hls.map { ",\"hls\":\($0)" } ?? ""
            let json = """
            {"stationuuid":"x","name":"X","url_resolved":"https://example.com/live","codec":"\(codec)","bitrate":128,\
            "favicon":"","country":"Germany","votes":0\(hlsField)}
            """
            return try JSONDecoder().decode(RadioBrowserStation.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try station("AAC", hls: 1).details, "AAC HLS · 128 kbit/s · Germany")
        XCTAssertEqual(try station("UNKNOWN", hls: 1).details, "HLS · 128 kbit/s · Germany")
        XCTAssertEqual(try station("MP3", hls: 0).details, "MP3 · 128 kbit/s · Germany")
        XCTAssertEqual(try station("", hls: nil).details, "? · 128 kbit/s · Germany")
    }

    func testFormatAndBitrateAreMeasured() throws {
        let mp3 = try XCTUnwrap(AudioFrame.silent(header: [0xFF, 0xFB, 0x90, 0x64]))      // 128 kbit/s
        var meter = StreamFormatMeter()
        meter.add(Array(repeating: mp3, count: Int(9 / mp3.duration)), source: nil)
        XCTAssertNil(meter.format)                                                       // noch zu wenig Audio
        meter.add(Array(repeating: mp3, count: Int(2 / mp3.duration)), source: nil)
        XCTAssertEqual(meter.format, StreamFormat(name: "MP3", bitrate: 128, sampleRate: 44100))
        meter.restart()
        XCTAssertEqual(meter.format?.name, "MP3")                                        // bleibt, bis neu gemessen ist

        // Umgerechnet (Ogg, FLAC) zählt das Original, nicht das AAC, das daraus wird.
        meter.add(Array(repeating: mp3, count: Int(70 / mp3.duration)), source: StreamSource(name: "FLAC", sampleRate: 96000, bytes: 70 * 903_000 / 8))
        XCTAssertEqual(meter.format?.text, "FLAC · 900 kbit/s · 96 kHz")

        // AAC nennt keine Bitrate: 372 Bytes je Frame sind bei 44,1 kHz etwa 128 kbit/s.
        let bytes = AudioFrame.adtsHeader(sampleRate: 44100, channels: 2, payload: 372) + [UInt8](repeating: 0x55, count: 372)
        let aac = AudioFrame(header: try XCTUnwrap(AudioFrameHeader(adts: bytes[...])), data: Data(bytes))
        meter = StreamFormatMeter()
        meter.add(Array(repeating: aac, count: 500), source: nil)
        XCTAssertEqual(meter.format, StreamFormat(name: "AAC", bitrate: 128, sampleRate: 44100))
    }

    func testBitrateRounding() {
        XCTAssertEqual([126.4, 191.8, 143, 903, 17, 65].map(StreamFormatMeter.rounded), [128, 192, 140, 900, 17, 64])
    }

    func testPlaylistsLeadToTheStream() {
        let m3u = Data("#EXTM3U\n#EXTINF:-1,Bayern 1\nhttps://dispatcher.example.com/br1/mp3\n".utf8)
        XCTAssertEqual(StreamPlaylist.read(m3u, base: base, complete: true), .stream(URL(string: "https://dispatcher.example.com/br1/mp3")!))
        let pls = Data("[playlist]\nNumberOfEntries=1\nFile1=http://stream.example.com:8000/live\nTitle1=X\n".utf8)
        XCTAssertEqual(StreamPlaylist.read(pls, base: base, complete: true), .stream(URL(string: "http://stream.example.com:8000/live")!))
        let relative = Data("live.mp3\n".utf8)
        XCTAssertEqual(StreamPlaylist.read(relative, base: base, complete: true), .notPlaylist)   // ohne #EXTM3U kein Hinweis auf eine Liste
        let hls = Data("#EXTM3U\n#EXT-X-TARGETDURATION:6\nseg1.aac\n".utf8)
        XCTAssertEqual(StreamPlaylist.read(hls, base: base, complete: true), .hls)
        XCTAssertEqual(StreamPlaylist.read(Data([0xFF, 0xFB, 0x90, 0x64]), base: base, complete: false), .notPlaylist)
        // Die letzte Zeile kann noch abgeschnitten sein.
        XCTAssertEqual(StreamPlaylist.read(Data("#EXTM3U\nhttps://exa".utf8), base: base, complete: false), .incomplete)
    }

    func testMasterAndMediaPlaylists() throws {
        let master = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=64000,CODECS="mp4a.40.5"
        low/index.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=192000,CODECS="mp4a.40.2"
        high/index.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=900000,CODECS="avc1.4d401f,mp4a.40.2"
        video/index.m3u8
        """
        guard case .master(let variants) = try HLSPlaylist.parse(master, base: base) else { return XCTFail() }
        XCTAssertEqual(variants.filter(\.isAudioOnly).max(by: { $0.bandwidth < $1.bandwidth })?.url.absoluteString,
                       "https://example.com/radio/high/index.m3u8")
        let media = """
        #EXTM3U
        #EXT-X-TARGETDURATION:6
        #EXT-X-MEDIA-SEQUENCE:100
        #EXTINF:5.97,
        a.aac
        #EXT-X-DISCONTINUITY
        #EXTINF:6.0,
        https://cdn.example.com/b.ts
        """
        guard case .media(let m) = try HLSPlaylist.parse(media, base: base) else { return XCTFail() }
        XCTAssertEqual(m.segments.map(\.sequence), [100, 101])
        XCTAssertEqual(m.segments[0].url.absoluteString, "https://example.com/radio/a.aac")
        XCTAssertFalse(m.encrypted || m.fragmentedMP4 || m.ended)
        guard case .media(let locked) = try HLSPlaylist.parse("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"k\"\n#EXTINF:6,\na.ts\n", base: base)
        else { return XCTFail() }
        XCTAssertTrue(locked.encrypted)
    }

    func testOddNumbersInAnHLSListDoNoHarm() throws {
        let base = URL(string: "https://example.com/a.m3u8")!
        guard case .media(let odd) = try HLSPlaylist.parse("""
        #EXTM3U
        #EXT-X-TARGETDURATION:1e30
        #EXT-X-MEDIA-SEQUENCE:9223372036854775807
        #EXTINF:inf,
        a.ts
        b.ts
        """, base: base) else { return XCTFail() }
        XCTAssertEqual(odd.segments.count, 2)
        guard case .media(let list) = try HLSPlaylist.parse("#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:10\na.ts\nb.ts\n", base: base) else { return XCTFail() }
        XCTAssertFalse(list.isRestarted(expecting: 12))      // alles geladen
        XCTAssertFalse(list.isRestarted(expecting: 14))      // Server hinkt hinterher
        XCTAssertTrue(list.isRestarted(expecting: 5000))
    }

    func testPackedAudioWithTitle() throws {
        let adts: [UInt8] = [0xFF, 0xF1, 0x50, 0x80, 0x02, 0x1F, 0xFC]
        let segment = Self.id3(artist: "Dunbar", title: "Sea") + Data(adts)
        var reader = HLSSegmentReader()
        let out = try reader.read(segment)
        XCTAssertEqual(out.titles, ["Dunbar - Sea"])
        XCTAssertEqual(out.audio, Data(adts))
        XCTAssertThrowsError(try reader.read(Data([0, 0, 0, 24]) + Data("ftypmp42".utf8)))
    }

    /// Ein Titel gilt ab der Stelle, an der er im Abschnitt steht, nicht erst ab dessen Ende.
    func testTitlesKeepTheirPlaceInTheSegment() throws {
        var packed = HLSSegmentReader()
        XCTAssertEqual(try packed.read(Self.id3(artist: "Dunbar", title: "Sea") + Data([1, 2])).events, [.title("Dunbar - Sea"), .audio(Data([1, 2]))])

        func packet(_ pid: Int, _ payload: [UInt8]) -> Data {
            let stuffing = 184 - payload.count
            var bytes: [UInt8] = [0x47, 0x40 | UInt8(pid >> 8), UInt8(pid & 0xFF), stuffing > 0 ? 0x30 : 0x10]
            if stuffing > 0 { bytes += [UInt8(stuffing - 1)] + (stuffing > 1 ? [0] + [UInt8](repeating: 0xFF, count: stuffing - 2) : []) }
            return Data(bytes + payload)
        }
        func pes(_ body: Data) -> [UInt8] { [0, 0, 1, 0xC0, 0, 0, 0x80, 0, 0] + body }
        let pat: [UInt8] = [0, 0, 0xB0, 13, 0, 1, 0xC1, 0, 0, 0, 1, 0xE1, 0, 0, 0, 0, 0]
        let pmt: [UInt8] = [0, 2, 0xB0, 23, 0, 1, 0xC1, 0, 0, 0xE1, 1, 0xF0, 0, 0x0F, 0xE1, 1, 0xF0, 0, 0x15, 0xE1, 2, 0xF0, 0, 0, 0, 0, 0]
        let tables = packet(0, pat) + packet(0x100, pmt)
        var reader = HLSSegmentReader()
        let out = try reader.read(tables + packet(0x101, pes(Data([1, 2]))) + packet(0x102, pes(Self.id3(artist: "A", title: "Eins")))
            + packet(0x101, pes(Data([3]))) + packet(0x102, pes(Self.id3(artist: "B", title: "Zwei"))) + packet(0x101, pes(Data([4]))))
        XCTAssertEqual(out.events, [.audio(Data([1, 2])), .title("A - Eins"), .audio(Data([3])), .title("B - Zwei"), .audio(Data([4]))])
        // Im nächsten Abschnitt nicht noch einmal.
        XCTAssertEqual(try reader.read(tables + packet(0x101, pes(Data([5])))).events, [.audio(Data([5]))])
    }

    func testTransportStreamAudio() throws {
        let audio = Data((0..<300).map { UInt8($0 % 251) })
        var reader = HLSSegmentReader()
        let out = try reader.read(Self.transportStream(audio: audio, streamType: 0x0F))
        XCTAssertEqual(out.audio, audio)
        var latm = HLSSegmentReader()
        XCTAssertThrowsError(try latm.read(Self.transportStream(audio: audio, streamType: 0x11)))
    }

    // MARK: Hilfen

    static func id3(artist: String, title: String) -> Data {
        func frame(_ id: String, _ text: String) -> Data {
            let body = Data([3]) + Data(text.utf8)
            let n = body.count
            return Data(id.utf8) + Data([UInt8(n >> 24), UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF), 0, 0]) + body
        }
        let frames = frame("TPE1", artist) + frame("TIT2", title)
        let n = frames.count
        return Data("ID3".utf8) + Data([3, 0, 0, UInt8(n >> 21 & 0x7F), UInt8(n >> 14 & 0x7F), UInt8(n >> 7 & 0x7F), UInt8(n & 0x7F)]) + frames
    }

    /// PAT, PMT mit einem Audio-Strom (PID 0x101) und dessen PES-Pakete.
    static func transportStream(audio: Data, streamType: UInt8) -> Data {
        func packet(pid: Int, start: Bool, _ payload: [UInt8]) -> [UInt8] {
            var p: [UInt8] = [0x47, UInt8((start ? 0x40 : 0) | pid >> 8), UInt8(pid & 0xFF)]
            let room = 184
            if payload.count < room {
                let stuffing = room - payload.count - 1
                p.append(0x30)
                p.append(UInt8(stuffing))
                if stuffing > 0 { p += [0x00] + Array(repeating: 0xFF, count: stuffing - 1) }
            } else {
                p.append(0x10)
            }
            return p + payload
        }
        let pat: [UInt8] = [0, 0x00, 0xB0, 13, 0, 1, 0xC1, 0, 0, 0, 1, 0xF0, 0x00, 0, 0, 0, 0]
        let pmt: [UInt8] = [0, 0x02, 0xB0, 18, 0, 1, 0xC1, 0, 0, 0xE1, 0x01, 0xF0, 0, streamType, 0xE1, 0x01, 0xF0, 0, 0, 0, 0, 0]
        let pes: [UInt8] = [0, 0, 1, 0xC0, 0, 0, 0x80, 0x00, 0] + Array(audio)
        var out = packet(pid: 0, start: true, pat) + packet(pid: 0x1000, start: true, pmt)
        var rest = pes[...], first = true
        while !rest.isEmpty {
            let chunk = Array(rest.prefix(184))
            rest = rest.dropFirst(chunk.count)
            out += packet(pid: 0x101, start: first, chunk)
            first = false
        }
        return Data(out)
    }
}
