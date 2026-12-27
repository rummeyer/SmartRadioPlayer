import Foundation

/// Macht aus Ogg (Opus, Vorbis, FLAC) und FLAC am Stück AAC mit ADTS-Kopf. Der Rest der App – Puffer, Erkennung,
/// Shazam, Ausgabe – sieht so nur MP3 und AAC wie bisher und bleibt unberührt. Die Titel kommen bei Ogg aus den
/// Kommentaren, die der Sender mit jedem neuen Song schickt („chained Ogg“).
/// Nicht threadsicher: Alles kommt von der Warteschlange des Streams.
final class StreamTranscoder {
    enum Output: Equatable {
        case audio(Data)
        case title(String)
        /// Kein Format, das die App abspielen kann; ein neuer Versuch hilft nicht.
        case unsupported(String)
    }

    private enum Container {
        case ogg(OggReader)
        case flac(FLACReader)
    }

    private var container: Container
    private var decoder: AudioPacketDecoder?
    private var encoder: AACEncoder?
    /// Der Audiostrom im Ogg, dem gerade gefolgt wird, mit seinen Köpfen, solange sie noch nicht vollständig sind.
    private var serial: UInt32?
    private var codec: OggCodec?
    private var headers: [Data] = []
    private var readingHeaders = false
    private var failed = false
    /// Audiopakete des Originals bisher, ohne Köpfe und Kommentare.
    private(set) var audioBytes = 0
    /// Pakete fremder Ströme in Folge, seit zuletzt eines des gespielten kam; viele heißen: Der Sender ist zu einem
    /// Codec gewechselt, den die App nicht kennt.
    private var strayPackets = 0
    private var unknownCodec: String?
    private static let strayLimit = 200
    /// Größer ist kein Audiopaket (auch kein FLAC-Frame mit 24 Bit); die Decoder bekommen so nichts Absurdes.
    private static let maxAudioPacket = 512 * 1024

    /// Zuständig, wenn die Daten so beginnen; sonst `nil` (MP3, AAC und alles andere wie bisher).
    static func make(for head: Data) -> StreamTranscoder? {
        if OggReader.looksLikeOgg(head) { return StreamTranscoder(.ogg(OggReader())) }
        if FLACReader.looksLikeFLAC(head) { return StreamTranscoder(.flac(FLACReader())) }
        return nil
    }

    private init(_ container: Container) { self.container = container }

    var formatName: String {
        if let codec { return codec.name }
        if case .flac = container { return "FLAC" }
        return "Ogg"
    }

    var sampleRate: Int { Int(decoder?.setup.sampleRate ?? 0) }

    func feed(_ data: Data) -> [Output] {
        guard !failed else { return [] }
        var out: [Output] = []
        switch container {
        case .ogg(var reader):
            let packets = reader.feed(data)
            container = .ogg(reader)
            guard let packets else { return fail("Ogg") }
            for packet in packets {
                out += handle(packet)
                if failed { break }
            }
        case .flac(var reader):
            let events = reader.feed(data)
            container = .flac(reader)
            guard let events else { return fail("FLAC") }
            for event in events {
                switch event {
                case .setup(let setup):
                    guard let flushed = use(setup) else { return merged(out + fail(failure("FLAC", setup))) }
                    out += flushed
                case .title(let title): out.append(.title(title))
                case .frame(let frame): out += decode(frame)
                }
            }
        }
        return merged(out)
    }

    private func handle(_ packet: OggPacket) -> [Output] {
        if packet.isFirst {
            // Ein neuer logischer Strom: meist der nächste Song. Andere Ströme daneben (Skeleton, Video) bleiben außen vor.
            guard let found = OggCodec.identify(packet.data) else {
                if isSkeleton(packet.data) { return [] }
                if serial == nil { return fail(OggCodec.describe(packet.data)) }
                unknownCodec = OggCodec.describe(packet.data)
                return []
            }
            strayPackets = 0
            unknownCodec = nil
            serial = packet.serial
            codec = found
            headers = [packet.data]
            readingHeaders = true
            return []
        }
        guard packet.serial == serial, let codec else {
            // Daneben laufen andere Ströme (Video, Skeleton); bleibt der gespielte aber ganz aus, ist er zu Ende.
            strayPackets += 1
            if strayPackets > Self.strayLimit, let unknownCodec { return fail(unknownCodec) }
            return []
        }
        strayPackets = 0
        guard readingHeaders else { return decode(packet.data) }
        // Noch Köpfe? Bei FLAC ohne Angabe ihrer Zahl: bis zum ersten Frame (beginnt mit 0xFF).
        let isAudio = codec.headerPackets.map { headers.count > $0 } ?? (packet.data.first == 0xFF)
        if isAudio { return start(codec) + decode(packet.data) }
        headers.append(packet.data)
        var out: [Output] = []
        if let comments = codec.comments(in: packet.data), let title = VorbisComments.title(from: comments) {
            out.append(.title(title))
        }
        if let needed = codec.headerPackets, headers.count == needed + 1 { out += start(codec) }
        return out
    }

    private func isSkeleton(_ packet: Data) -> Bool { packet.starts(with: Array("fishead".utf8)) }

    private func start(_ codec: OggCodec) -> [Output] {
        readingHeaders = false
        guard let setup = codec.setup(from: headers) else { return fail(codec.name) }
        return use(setup) ?? fail(failure(codec.name, setup))
    }

    /// Decoder und Encoder für dieses Format; bleibt es gleich, laufen die alten weiter (Songwechsel ohne Knacken).
    /// Gibt aus, was der alte Encoder noch hatte; `nil`, wenn das Format nicht geht.
    private func use(_ setup: CodecSetup) -> [Output]? {
        if decoder?.setup != setup {
            guard let fresh = Self.decoder(for: setup) else { return nil }
            decoder = fresh
        }
        var out: [Output] = []
        if encoder?.inputRate != setup.sampleRate || encoder?.channels != setup.channels {
            guard let fresh = AACEncoder(rate: setup.sampleRate, channels: setup.channels) else { return nil }
            if let rest = encoder?.finish(), !rest.isEmpty { out.append(.audio(rest)) }
            encoder = fresh
        }
        return out
    }

    /// Für die Meldung: Surround nennt die App beim Namen, sonst wäre „FLAC nicht unterstützt“ falsch.
    private func failure(_ name: String, _ setup: CodecSetup) -> String {
        setup.channels > 2 ? String(localized: "\(name) Surround (\(setup.channels) Kanäle)") : name
    }

    /// Vorbis immer mit stb_vorbis (iOS kann es nicht selbst), alles andere mit dem System.
    private static func decoder(for setup: CodecSetup) -> AudioPacketDecoder? {
        setup.format.mFormatID == OggCodec.vorbisFormat ? VorbisDecoder(setup) : PacketDecoder(setup)
    }

    private func decode(_ packet: Data) -> [Output] {
        guard let decoder, let encoder, packet.count <= Self.maxAudioPacket else { return [] }
        audioBytes += packet.count
        let aac = encoder.encode(decoder.decode(packet))
        return aac.isEmpty ? [] : [.audio(aac)]
    }

    private func fail(_ format: String) -> [Output] {
        failed = true
        return [.unsupported(format)]
    }

    /// Audio am Stück zusammenfassen; Titel bleiben an ihrer Stelle dazwischen.
    private func merged(_ outputs: [Output]) -> [Output] {
        var result: [Output] = []
        for output in outputs {
            if case .audio(let more) = output, case .audio(let before)? = result.last {
                result[result.count - 1] = .audio(before + more)
            } else {
                result.append(output)
            }
        }
        return result
    }
}
