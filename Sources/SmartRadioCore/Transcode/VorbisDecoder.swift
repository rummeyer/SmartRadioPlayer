import CStbVorbis
import Foundation

/// Ein Decoder für die Pakete eines Codecs: Paket hinein, PCM (Float, verschachtelt) heraus.
protocol AudioPacketDecoder: AnyObject {
    var setup: CodecSetup { get }
    func decode(_ data: Data) -> [Float]
}

extension PacketDecoder: AudioPacketDecoder {}

/// Vorbis mit stb_vorbis statt mit dem System: iOS hat keinen Vorbis-Decoder, und so klingt es überall gleich.
/// stb_vorbis liest Ogg-Seiten, also kommt jedes Paket auf eine eigene, gültige Seite.
final class VorbisDecoder: AudioPacketDecoder {
    let setup: CodecSetup
    private let vorbis: OpaquePointer
    private let channels: Int
    private var sequence: UInt32 = 0
    private let capacity = 8192   // Frames je Paket: höchstens die halbe Blockgröße (bis 8192)
    private var buffer: [Float]

    init?(_ setup: CodecSetup) {
        guard (1 ... 2).contains(setup.channels), let headers = Self.headers(in: setup.cookie) else { return nil }
        var pages = Data()
        for (i, header) in headers.enumerated() { pages += OggReader.pages(for: header, sequence: &sequence, first: i == 0) }
        guard let opened = pages.withUnsafeBytes({ raw in
            srp_vorbis_open(raw.bindMemory(to: UInt8.self).baseAddress, Int32(raw.count))
        }) else { return nil }
        guard Int(srp_vorbis_channels(opened)) == setup.channels else {
            srp_vorbis_close(opened)
            return nil
        }
        vorbis = opened
        self.setup = setup
        channels = setup.channels
        buffer = [Float](repeating: 0, count: capacity * channels)
    }

    deinit { srp_vorbis_close(vorbis) }

    func decode(_ data: Data) -> [Float] {
        let pages = OggReader.pages(for: data, sequence: &sequence, first: false)
        var samples: [Float] = []
        var offset = 0
        while offset < pages.count {
            var frames: Int32 = 0
            let used = pages.withUnsafeBytes { raw in
                buffer.withUnsafeMutableBufferPointer { out in
                    srp_vorbis_decode(vorbis, raw.bindMemory(to: UInt8.self).baseAddress! + offset, Int32(raw.count - offset),
                                      out.baseAddress, Int32(capacity), &frames)
                }
            }
            samples += buffer.prefix(Int(frames) * channels)
            guard used > 0 else { break }
            offset += Int(used)
        }
        return samples
    }

    /// Die drei Köpfe aus dem Cookie (Xiph-Schnürung: Anzahl − 1, Längen der ersten beiden, dann die Köpfe).
    static func headers(in cookie: Data) -> [Data]? {
        let b = [UInt8](cookie)
        guard b.first == 2 else { return nil }
        var i = 1
        var lengths: [Int] = []
        for _ in 0 ..< 2 {
            var n = 0
            while i < b.count, b[i] == 255 { n += 255; i += 1 }
            guard i < b.count else { return nil }
            n += Int(b[i]); i += 1
            lengths.append(n)
        }
        guard i + lengths[0] + lengths[1] < b.count else { return nil }
        let first = Data(b[i ..< i + lengths[0]])
        let second = Data(b[i + lengths[0] ..< i + lengths[0] + lengths[1]])
        let third = Data(b[(i + lengths[0] + lengths[1])...])
        return [first, second, third]
    }
}
