import AudioToolbox
import Foundation

public enum AudioQueuePlayerError: Error, CustomStringConvertible {
    case status(String, OSStatus)

    public var description: String {
        switch self {
        case .status(let call, let status): "\(call) fehlgeschlagen (OSStatus \(status))"
        }
    }
}

/// Spielt MP3- und AAC-Frames direkt über eine AudioQueue ab (Dekodierung durch macOS).
/// Die Frames holt sich der Player per `source` – dort entscheidet die Engine über Sprünge und Stille.
/// Kleine Puffer (4 × 8 KB ≈ 1,3 s bei 192 kbit/s) halten die Reaktionszeit beim Springen gering.
public final class AudioQueuePlayer: @unchecked Sendable {
    public typealias Source = (_ maxBytes: Int, _ maxPackets: Int) -> [AudioFrame]

    private let source: Source
    private let stateQueue = DispatchQueue(label: "AudioQueuePlayer")
    private let bufferSize: Int
    private let bufferCount: Int
    private let maxPackets = 64
    private var queue: AudioQueueRef?
    private var format: AudioFrameHeader?
    private var freeBuffers: [AudioQueueBufferRef] = []
    private var timer: DispatchSourceTimer?
    private var running = false
    private var volume: Float = 1

    public func setVolume(_ value: Float) {
        stateQueue.async { [self] in
            volume = value
            if let q = queue { AudioQueueSetParameter(q, kAudioQueueParam_Volume, value) }
        }
    }

    public init(bufferSize: Int = 8192, bufferCount: Int = 4, source: @escaping Source) {
        self.bufferSize = bufferSize
        self.bufferCount = bufferCount
        self.source = source
    }

    deinit {
        if let q = queue {
            AudioQueueStop(q, true)
            AudioQueueDispose(q, true)
        }
    }

    public var isRunning: Bool { stateQueue.sync { running } }

    /// `sample`: ein paar Frames aus dem Puffer, an denen sich das genaue AAC-Format erkennen lässt.
    public func start(format header: AudioFrameHeader, sample: [AudioFrame] = []) throws {
        try stateQueue.sync {
            if let f = format, f.sampleRate != header.sampleRate || f.channels != header.channels || f.codec != header.codec {
                dispose()
            }
            if queue == nil { try create(header, sample: sample) }
            running = true
            fill()
            let status = AudioQueueStart(queue!, nil)
            guard status == noErr else {
                running = false
                throw AudioQueuePlayerError.status("AudioQueueStart", status)
            }
            startTimer()
        }
    }

    public func pause() {
        stateQueue.sync {
            running = false
            timer?.cancel()
            timer = nil
            if let q = queue { AudioQueuePause(q) }
        }
    }

    public func stop() {
        stateQueue.sync {
            running = false
            timer?.cancel()
            timer = nil
            dispose()
        }
    }

    // MARK: intern (nur auf stateQueue)

    private func create(_ h: AudioFrameHeader, sample: [AudioFrame]) throws {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Float64(h.sampleRate), mFormatID: kAudioFormatMPEGLayer3, mFormatFlags: 0,
            mBytesPerPacket: 0, mFramesPerPacket: UInt32(h.samplesPerFrame), mBytesPerFrame: 0,
            mChannelsPerFrame: UInt32(h.channels), mBitsPerChannel: 0, mReserved: 0)
        var cookie: Data?
        if h.codec == .aac {
            guard let aac = AACFormat(frames: sample) else {
                throw AudioQueuePlayerError.status("AAC-Format", kAudioFormatUnsupportedDataFormatError)
            }
            asbd = aac.description
            cookie = aac.cookie
        }
        var newQueue: AudioQueueRef?
        var status = AudioQueueNewOutput(&asbd, playerOutputCallback, Unmanaged.passUnretained(self).toOpaque(),
                                         nil, nil, 0, &newQueue)
        guard status == noErr, let q = newQueue else { throw AudioQueuePlayerError.status("AudioQueueNewOutput", status) }
        if let cookie {
            _ = cookie.withUnsafeBytes { AudioQueueSetProperty(q, kAudioQueueProperty_MagicCookie, $0.baseAddress!, UInt32($0.count)) }
        }
        for _ in 0..<bufferCount {
            var buffer: AudioQueueBufferRef?
            status = AudioQueueAllocateBufferWithPacketDescriptions(q, UInt32(bufferSize), UInt32(maxPackets), &buffer)
            guard status == noErr, let b = buffer else {
                AudioQueueDispose(q, true)
                throw AudioQueuePlayerError.status("AudioQueueAllocateBuffer", status)
            }
            freeBuffers.append(b)
        }
        AudioQueueSetParameter(q, kAudioQueueParam_Volume, volume)
        queue = q
        format = h
    }

    private func dispose() {
        if let q = queue {
            AudioQueueStop(q, true)
            AudioQueueDispose(q, true)
        }
        queue = nil
        format = nil
        freeBuffers.removeAll()
    }

    private func startTimer() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: stateQueue)
        t.schedule(deadline: .now() + 0.1, repeating: 0.1)
        t.setEventHandler { [weak self] in self?.fill() }
        t.resume()
        timer = t
    }

    /// Füllt freie Puffer, solange die Engine Frames liefert (am Live-Ende evtl. keine → später erneut).
    private func fill() {
        guard running, let q = queue else { return }
        while let buffer = freeBuffers.last {
            let frames = source(bufferSize, maxPackets).map { $0.scaled(by: $0.gain) }
            guard !frames.isEmpty, let descriptions = buffer.pointee.mPacketDescriptions else { break }
            var offset = 0
            for (i, frame) in frames.enumerated() {
                let payload = frame.payload
                payload.withUnsafeBytes { raw in
                    buffer.pointee.mAudioData.advanced(by: offset)
                        .copyMemory(from: raw.baseAddress!, byteCount: raw.count)
                }
                descriptions[i] = AudioStreamPacketDescription(
                    mStartOffset: Int64(offset), mVariableFramesInPacket: 0, mDataByteSize: UInt32(payload.count))
                offset += payload.count
            }
            buffer.pointee.mAudioDataByteSize = UInt32(offset)
            buffer.pointee.mPacketDescriptionCount = UInt32(frames.count)
            AudioQueueEnqueueBuffer(q, buffer, 0, nil)
            freeBuffers.removeLast()
        }
    }

    fileprivate func bufferFinished(_ buffer: AudioQueueBufferRef, of aq: AudioQueueRef) {
        // Nie im AudioQueue-Thread blockieren – Zustand nur auf der eigenen Queue ändern.
        stateQueue.async { [self] in
            guard aq == queue else { return }
            freeBuffers.append(buffer)
            fill()
        }
    }
}

private func playerOutputCallback(_ userData: UnsafeMutableRawPointer?, _ aq: AudioQueueRef,
                                  _ buffer: AudioQueueBufferRef) {
    guard let userData else { return }
    Unmanaged<AudioQueuePlayer>.fromOpaque(userData).takeUnretainedValue().bufferFinished(buffer, of: aq)
}
