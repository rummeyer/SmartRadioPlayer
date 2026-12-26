import AudioToolbox
import Foundation

/// Rückgabe der Eingabe-Callbacks, wenn gerade nichts mehr da ist. Nicht `noErr`: Das hieße „Ende“,
/// und der Encoder würde seinen Rest auffüllen und abschließen.
private let waitForMore: OSStatus = 0x6D6F_7265   // „more“

private func floatFormat(rate: Double, channels: Int) -> AudioStreamBasicDescription {
    AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
                                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1,
                                mBytesPerFrame: UInt32(4 * channels), mChannelsPerFrame: UInt32(channels),
                                mBitsPerChannel: 32, mReserved: 0)
}

/// Macht aus Paketen von Opus oder FLAC PCM (Float, verschachtelt) – mit dem Decoder des Systems.
final class PacketDecoder {
    let setup: CodecSetup
    private let converter: AudioConverterRef
    private let channels: Int
    /// Das Paket, das der Konverter gerade liest; muss bis zum nächsten Rückruf gültig bleiben.
    private var packet: UnsafeMutableRawPointer?
    private var packetSize = 0
    private var pending = false
    private let description = UnsafeMutablePointer<AudioStreamPacketDescription>.allocate(capacity: 1)

    init?(_ setup: CodecSetup) {
        self.setup = setup
        channels = setup.channels
        guard (1 ... 2).contains(channels) else { return nil }   // Surround: siehe StreamTranscoder.failure
        var input = setup.format
        var output = floatFormat(rate: setup.sampleRate, channels: channels)
        var ref: AudioConverterRef?
        guard AudioConverterNew(&input, &output, &ref) == noErr, let ref else { return nil }
        converter = ref
        if !setup.cookie.isEmpty {
            let status = setup.cookie.withUnsafeBytes {
                AudioConverterSetProperty(ref, kAudioConverterDecompressionMagicCookie, UInt32($0.count), $0.baseAddress!)
            }
            guard status == noErr else {
                AudioConverterDispose(ref)
                return nil
            }
        }
    }

    deinit {
        AudioConverterDispose(converter)
        packet?.deallocate()
        description.deallocate()
    }

    /// Ein Paket hinein, die Samples heraus (manche Decoder geben erst beim nächsten Paket etwas zurück).
    func decode(_ data: Data) -> [Float] {
        packet?.deallocate()
        packet = UnsafeMutableRawPointer.allocate(byteCount: max(1, data.count), alignment: 16)
        data.withUnsafeBytes { packet!.copyMemory(from: $0.baseAddress!, byteCount: data.count) }
        packetSize = data.count
        pending = true
        var samples: [Float] = []
        let capacity = 16384
        var buffer = [Float](repeating: 0, count: capacity * channels)
        while true {
            var frames = UInt32(capacity)
            let status = buffer.withUnsafeMutableBytes { raw -> OSStatus in
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                    mNumberChannels: UInt32(channels), mDataByteSize: UInt32(raw.count), mData: raw.baseAddress))
                return AudioConverterFillComplexBuffer(converter, { _, count, data, descriptions, user in
                    let me = Unmanaged<PacketDecoder>.fromOpaque(user!).takeUnretainedValue()
                    guard me.pending else {
                        count.pointee = 0
                        return waitForMore
                    }
                    me.pending = false
                    data.pointee.mNumberBuffers = 1
                    data.pointee.mBuffers.mData = me.packet
                    data.pointee.mBuffers.mDataByteSize = UInt32(me.packetSize)
                    data.pointee.mBuffers.mNumberChannels = UInt32(me.channels)
                    me.description.pointee = AudioStreamPacketDescription(
                        mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(me.packetSize))
                    descriptions?.pointee = me.description
                    count.pointee = 1
                    return noErr
                }, Unmanaged.passUnretained(self).toOpaque(), &frames, &list, nil)
            }
            samples += buffer.prefix(Int(frames) * channels)
            if frames < UInt32(capacity) || (status != noErr && status != waitForMore) { break }
        }
        return samples
    }
}

/// Macht aus PCM AAC-LC mit ADTS-Kopf, so wie ein AAC-Sender ihn schickt – mit dem Encoder des Systems.
final class AACEncoder {
    let inputRate: Double
    let channels: Int
    let outputRate: Double
    private let converter: AudioConverterRef
    private let maxPacketSize: Int
    private var input: UnsafeMutablePointer<Float>?
    private var inputFrames = 0
    private var inputOffset = 0
    /// Beim Abschließen: „Ende“ statt „mehr“, damit der Encoder seinen Rest herausgibt.
    private var ending = false

    /// Raten über 48 kHz (88,2 und 96 kHz bei FLAC) und ungewöhnliche werden umgerechnet.
    static func outputRate(for rate: Double) -> Double {
        if rate == 88200 { return 44100 }
        if rate > 48000 || !AudioFrameHeader.adtsSampleRates.contains(Int(rate)) { return 48000 }
        return rate
    }

    init?(rate: Double, channels: Int) {
        inputRate = rate
        self.channels = channels
        outputRate = Self.outputRate(for: rate)
        var input = floatFormat(rate: rate, channels: channels)
        var output = AudioStreamBasicDescription()
        output.mFormatID = kAudioFormatMPEG4AAC
        output.mSampleRate = outputRate
        output.mChannelsPerFrame = UInt32(channels)
        output.mFramesPerPacket = 1024
        var ref: AudioConverterRef?
        guard AudioConverterNew(&input, &output, &ref) == noErr, let ref else { return nil }
        converter = ref
        // Reichlich, damit beim erneuten Kodieren kaum etwas verloren geht.
        // Bei niedrigen Abtastraten erlaubt der Encoder weniger; mehr verlangt, gäbe er gar nichts heraus.
        var bitrate = min(channels == 1 ? 128_000 : 256_000, Self.highestBitrate(of: ref) ?? .max)
        AudioConverterSetProperty(ref, kAudioConverterEncodeBitRate, UInt32(MemoryLayout<UInt32>.size), &bitrate)
        var size: UInt32 = 0
        var propertySize = UInt32(MemoryLayout<UInt32>.size)
        AudioConverterGetProperty(ref, kAudioConverterPropertyMaximumOutputPacketSize, &propertySize, &size)
        maxPacketSize = max(Int(size), 2048)
    }

    private static func highestBitrate(of converter: AudioConverterRef) -> UInt32? {
        var size: UInt32 = 0
        guard AudioConverterGetPropertyInfo(converter, kAudioConverterApplicableEncodeBitRates, &size, nil) == noErr, size > 0 else { return nil }
        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: Int(size) / MemoryLayout<AudioValueRange>.stride)
        guard AudioConverterGetProperty(converter, kAudioConverterApplicableEncodeBitRates, &size, &ranges) == noErr else { return nil }
        return ranges.map(\.mMaximum).max().map { UInt32($0) }
    }

    deinit {
        AudioConverterDispose(converter)
        input?.deallocate()
    }

    /// PCM hinein, fertige ADTS-Frames heraus; was für einen ganzen Frame noch fehlt, behält der Encoder.
    func encode(_ samples: [Float]) -> Data {
        guard !samples.isEmpty else { return Data() }
        input?.deallocate()
        let pointer = UnsafeMutablePointer<Float>.allocate(capacity: samples.count)
        pointer.initialize(from: samples, count: samples.count)
        input = pointer
        inputFrames = samples.count / channels
        inputOffset = 0
        return drain()
    }

    /// Gibt die Samples heraus, die noch auf einen ganzen Frame warten; danach ist der Encoder fertig.
    func finish() -> Data {
        guard !ending else { return Data() }
        ending = true
        inputFrames = 0
        inputOffset = 0
        return drain()
    }

    private func drain() -> Data {
        var result = Data()
        let packets = 8
        var buffer = [UInt8](repeating: 0, count: maxPacketSize * packets)
        var descriptions = [AudioStreamPacketDescription](repeating: AudioStreamPacketDescription(), count: packets)
        while true {
            var count = UInt32(packets)
            let status = buffer.withUnsafeMutableBytes { raw -> OSStatus in
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                    mNumberChannels: UInt32(channels), mDataByteSize: UInt32(raw.count), mData: raw.baseAddress))
                return AudioConverterFillComplexBuffer(converter, { _, count, data, _, user in
                    let me = Unmanaged<AACEncoder>.fromOpaque(user!).takeUnretainedValue()
                    let left = me.inputFrames - me.inputOffset
                    guard left > 0, let input = me.input else {
                        count.pointee = 0
                        return me.ending ? noErr : waitForMore
                    }
                    let frames = min(left, Int(count.pointee))
                    data.pointee.mNumberBuffers = 1
                    data.pointee.mBuffers.mData = UnsafeMutableRawPointer(input + me.inputOffset * me.channels)
                    data.pointee.mBuffers.mDataByteSize = UInt32(frames * me.channels * 4)
                    data.pointee.mBuffers.mNumberChannels = UInt32(me.channels)
                    me.inputOffset += frames
                    count.pointee = UInt32(frames)
                    return noErr
                }, Unmanaged.passUnretained(self).toOpaque(), &count, &list, &descriptions)
            }
            for d in descriptions.prefix(Int(count)) {
                let start = Int(d.mStartOffset), size = Int(d.mDataByteSize)
                result += AudioFrame.adtsHeader(sampleRate: Int(outputRate), channels: channels, payload: size)
                result.append(contentsOf: buffer[start ..< start + size])
            }
            if count == 0 || (status != noErr && status != waitForMore) { break }
        }
        return result
    }
}
