import AudioToolbox
import AVFoundation
import Foundation

/// Formatbeschreibung eines AAC-Stroms für Apples Decoder. Ob HE-AAC (SBR, PS) drinsteckt, verrät nicht der
/// ADTS-Kopf, sondern erst der Inhalt – deshalb liest der System-Parser ein paar Frames.
struct AACFormat {
    let description: AudioStreamBasicDescription
    let cookie: Data?

    init?(frames: [AudioFrame]) {
        guard frames.first?.header.codec == .aac else { return nil }
        var stream: AudioFileStreamID?
        guard AudioFileStreamOpen(nil, { _, _, _, _ in }, { _, _, _, _, _ in }, kAudioFileAAC_ADTSType, &stream) == noErr,
              let stream else { return nil }
        defer { AudioFileStreamClose(stream) }
        let data = frames.prefix(32).reduce(into: Data()) { $0.append($1.data) }
        _ = data.withUnsafeBytes { AudioFileStreamParseBytes(stream, UInt32($0.count), $0.baseAddress, []) }

        func property(_ id: AudioFileStreamPropertyID) -> Data? {
            var size: UInt32 = 0
            guard AudioFileStreamGetPropertyInfo(stream, id, &size, nil) == noErr, size > 0 else { return nil }
            var value = Data(count: Int(size))
            let status = value.withUnsafeMutableBytes { AudioFileStreamGetProperty(stream, id, &size, $0.baseAddress!) }
            return status == noErr ? value.prefix(Int(size)) : nil
        }
        // Die Liste beginnt mit dem besten Format (HE-AAC v2, HE-AAC, LC).
        if let list = property(kAudioFileStreamProperty_FormatList), list.count >= MemoryLayout<AudioFormatListItem>.size {
            description = list.withUnsafeBytes { $0.loadUnaligned(as: AudioFormatListItem.self) }.mASBD
        } else if let single = property(kAudioFileStreamProperty_DataFormat) {
            description = single.withUnsafeBytes { $0.loadUnaligned(as: AudioStreamBasicDescription.self) }
        } else {
            return nil
        }
        cookie = property(kAudioFileStreamProperty_MagicCookieData)
    }

    var avFormat: AVAudioFormat? {
        var d = description
        let format = AVAudioFormat(streamDescription: &d)
        if let cookie { format?.magicCookie = cookie }
        return format
    }
}

extension AudioFrame {
    /// Formatbeschreibung für Apples Decoder.
    static func avFormat(of frames: [AudioFrame]) -> AVAudioFormat? {
        guard let header = frames.first?.header else { return nil }
        if header.codec == .aac { return AACFormat(frames: frames)?.avFormat }
        var mp3 = AudioStreamBasicDescription(
            mSampleRate: Float64(header.sampleRate), mFormatID: kAudioFormatMPEGLayer3, mFormatFlags: 0, mBytesPerPacket: 0,
            mFramesPerPacket: UInt32(header.samplesPerFrame), mBytesPerFrame: 0, mChannelsPerFrame: UInt32(header.channels),
            mBitsPerChannel: 0, mReserved: 0)
        return AVAudioFormat(streamDescription: &mp3)
    }
}

/// Dekodiert den Strom, rechnet die Lautstärke ein, mischt beim Überblenden zwei Songs und kodiert zu AAC-LC. Nötig für
/// AirPlay auf dem Mac (dort ignoriert macOS die Lautstärke des Players, und anders als bei MP3 steht sie in AAC-Frames
/// nicht an fester Stelle), für gleichmäßige Lautstärke bei AAC, fürs Überblenden und für den Sound beim Nachpuffern.
final class StreamMixer {
    private let input: AVAudioFormat
    private var decoder: AVAudioConverter
    private let encoder: AVAudioConverter
    private let pcm: AVAudioFormat
    private var current: Float = 1
    /// Während des Überblendens: Decoder und Lautstärke des Songs, der ausklingt.
    private var last: (decoder: AVAudioConverter, volume: Float)?
    private lazy var loop = BufferLoop(format: pcm)
    private var usesLoop = false

    init?(sample frames: [AudioFrame]) {
        guard let input = AudioFrame.avFormat(of: frames),
              let pcm = AVAudioFormat(standardFormatWithSampleRate: input.sampleRate, channels: min(2, input.channelCount)),
              let output = AVAudioFormat(settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: pcm.sampleRate,
                                                    AVNumberOfChannelsKey: pcm.channelCount]),
              let decoder = AVAudioConverter(from: input, to: pcm),
              let encoder = AVAudioConverter(from: pcm, to: output) else { return nil }
        // Bei niedrigen Abtastraten erlaubt der Encoder weniger; mehr verlangt, gäbe er gar nichts heraus.
        let highest = encoder.applicableEncodeBitRates?.map(\.intValue).max() ?? .max
        encoder.bitRate = min(pcm.channelCount == 1 ? 128_000 : 256_000, highest)
        self.input = input
        self.decoder = decoder
        self.encoder = encoder
        self.pcm = pcm
    }

    /// `volume` gilt zusätzlich zur Lautstärke der Frames.
    func process(_ frames: [AudioFrame], volume: Float) -> Data {
        var data = Data()
        var rest = frames[...]
        while let first = rest.first {
            if first.underneath.isEmpty {
                last = nil
                let same = rest.prefix { $0.gain == first.gain && $0.underneath.isEmpty && ($0.loopTime == nil) == (first.loopTime == nil) }
                rest = rest.dropFirst(same.count)
                guard let audio = decode(Array(same)) else { continue }
                Self.apply(volume * first.gain, from: &current, to: audio)
                if first.loopTime != nil { usesLoop = true }
                if usesLoop { loop?.add(to: audio, from: first.loopTime, volume: volume) }
                data += encode(audio)
            } else {
                rest = rest.dropFirst()
                data += mix(first, volume: volume)
            }
        }
        return data
    }

    /// Der vorige Song läuft in seinem Decoder weiter, der nächste beginnt in einem neuen: Dessen erste Frames sind noch
    /// unvollständig, aber auch noch fast stumm.
    private func mix(_ frame: AudioFrame, volume: Float) -> Data {
        if last == nil {
            guard let fresh = AVAudioConverter(from: input, to: pcm) else { return Data() }
            last = (decoder, current)
            decoder = fresh
            current = 0
        }
        guard let next = decode([frame]), let gain = frame.underneath.first?.gain,
              let ending = decode(frame.underneath, with: last!.decoder) else { return Data() }
        Self.apply(volume * frame.gain, from: &current, to: next)
        Self.apply(volume * gain, from: &last!.volume, to: ending)
        // Ein frischer Decoder gibt anfangs weniger heraus: Dann fehlt es vorn. So bleibt der Strom gleich lang.
        let count = max(next.frameLength, ending.frameLength)
        guard count > 0, let sum = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: count) else { return Data() }
        sum.frameLength = count
        let missing = Int(count - next.frameLength)
        for c in 0..<Int(pcm.channelCount) {
            for i in 0..<Int(count) {
                let a = i >= missing ? next.floatChannelData![c][i - missing] : 0
                let b = i < Int(ending.frameLength) ? ending.floatChannelData![c][i] : 0
                sum.floatChannelData![c][i] = max(-1, min(1, a + b))
            }
        }
        if usesLoop { loop?.add(to: sum, from: nil, volume: volume) }
        return encode(sum)
    }

    func decode(_ frames: [AudioFrame]) -> AVAudioPCMBuffer? { decode(frames, with: decoder) }

    private func decode(_ frames: [AudioFrame], with decoder: AVAudioConverter) -> AVAudioPCMBuffer? {
        let payloads = frames.map(\.payload)
        guard !payloads.isEmpty, let largest = payloads.map(\.count).max() else { return nil }
        let packets = AVAudioCompressedBuffer(format: input, packetCapacity: AVAudioPacketCount(payloads.count),
                                              maximumPacketSize: largest)
        var offset = 0
        for (i, payload) in payloads.enumerated() {
            payload.copyBytes(to: packets.data.advanced(by: offset).assumingMemoryBound(to: UInt8.self), count: payload.count)
            packets.packetDescriptions![i] = AudioStreamPacketDescription(
                mStartOffset: Int64(offset), mVariableFramesInPacket: 0, mDataByteSize: UInt32(payload.count))
            offset += payload.count
        }
        packets.byteLength = UInt32(offset)
        packets.packetCount = AVAudioPacketCount(payloads.count)
        let perPacket = max(1024, input.streamDescription.pointee.mFramesPerPacket)
        guard let out = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: perPacket * UInt32(payloads.count + 4)) else { return nil }
        return Self.run(decoder, input: packets, into: out) ? out : nil
    }

    /// Neue Lautstärke über den ersten Abschnitt einblenden, damit nichts knackt.
    private static func apply(_ volume: Float, from current: inout Float, to audio: AVAudioPCMBuffer) {
        let count = Int(audio.frameLength)
        guard let channels = audio.floatChannelData, count > 0 else { return }
        let ramp = min(count, 1024)
        for c in 0..<Int(audio.format.channelCount) {
            for i in 0..<count {
                channels[c][i] *= i < ramp ? current + (volume - current) * Float(i) / Float(ramp) : volume
            }
        }
        current = volume
    }

    private func encode(_ audio: AVAudioPCMBuffer) -> Data {
        let out = AVAudioCompressedBuffer(format: encoder.outputFormat, packetCapacity: audio.frameLength / 1024 + 4,
                                          maximumPacketSize: max(1536, encoder.maximumOutputPacketSize))
        guard Self.run(encoder, input: audio, into: out), let packets = out.packetDescriptions else { return Data() }
        var data = Data()
        for i in 0..<Int(out.packetCount) {
            let size = Int(packets[i].mDataByteSize)
            data.append(contentsOf: AudioFrame.adtsHeader(sampleRate: Int(pcm.sampleRate), channels: Int(pcm.channelCount), payload: size))
            data.append(Data(bytes: out.data.advanced(by: Int(packets[i].mStartOffset)), count: size))
        }
        return data
    }

    /// Einen Puffer umwandeln; der Konverter behält seinen Zustand für den nächsten.
    static func run(_ converter: AVAudioConverter, input: AVAudioBuffer, into output: AVAudioBuffer) -> Bool {
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, state in
            if consumed {
                state.pointee = .noDataNow
                return nil
            }
            consumed = true
            state.pointee = .haveData
            return input
        }
        return status != .error
    }
}
