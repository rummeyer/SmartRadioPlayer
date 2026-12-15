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

/// Dekodiert AAC, rechnet die Lautstärke ein und kodiert wieder zu AAC-LC. Nur für AirPlay auf dem Mac nötig:
/// Dort ignoriert macOS die Lautstärke des Players, und anders als bei MP3 steht sie in AAC-Frames nicht an fester Stelle.
final class AACVolume {
    private let decoder: AVAudioConverter
    private let encoder: AVAudioConverter
    private let pcm: AVAudioFormat
    private var current: Float = 1

    init?(sample frames: [AudioFrame]) {
        guard let input = AACFormat(frames: frames)?.avFormat,
              let pcm = AVAudioFormat(standardFormatWithSampleRate: input.sampleRate, channels: min(2, input.channelCount)),
              let output = AVAudioFormat(settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: pcm.sampleRate,
                                                    AVNumberOfChannelsKey: pcm.channelCount]),
              let decoder = AVAudioConverter(from: input, to: pcm),
              let encoder = AVAudioConverter(from: pcm, to: output) else { return nil }
        encoder.bitRate = pcm.channelCount == 1 ? 128_000 : 256_000
        self.decoder = decoder
        self.encoder = encoder
        self.pcm = pcm
    }

    func process(_ frames: [AudioFrame], volume: Float) -> Data {
        guard let audio = decode(frames) else { return Data() }
        apply(volume, to: audio)
        return encode(audio)
    }

    func decode(_ frames: [AudioFrame]) -> AVAudioPCMBuffer? {
        let input = decoder.inputFormat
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
    private func apply(_ volume: Float, to audio: AVAudioPCMBuffer) {
        let count = Int(audio.frameLength)
        guard let channels = audio.floatChannelData, count > 0 else { return }
        let ramp = min(count, 1024)
        for c in 0..<Int(pcm.channelCount) {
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
    private static func run(_ converter: AVAudioConverter, input: AVAudioBuffer, into output: AVAudioBuffer) -> Bool {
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
