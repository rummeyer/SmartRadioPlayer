import AVFoundation
import Foundation

/// Kurzer, sehr leiser Ton: Die Musik steht, weil nachgepuffert wird, nicht weil etwas kaputt ist.
public final class BufferTone {
    static let duration = 0.25
    /// Rund 24 dB unter Vollaussteuerung, also deutlich leiser als Musik.
    static let peak = 0.06
    private static let sampleRate = 44100

    private var player: AVAudioPlayer?

    public init() {}

    public func play(volume: Float) {
        guard volume > 0 else { return }
        if player == nil { player = try? AVAudioPlayer(data: Self.wave) }
        player?.volume = volume
        player?.currentTime = 0
        player?.play()
    }

    /// Sinus mit weichem Anfang und Ende, sonst knackte er; WAV, mono, 16 Bit.
    static let wave: Data = {
        let count = Int(duration * Double(sampleRate))
        let samples = (0..<count).map { i -> Int16 in
            let envelope = pow(sin(.pi * Double(i) / Double(count - 1)), 2)
            return Int16(peak * envelope * sin(2 * .pi * 660 * Double(i) / Double(sampleRate)) * 32767)
        }
        var data = Data()
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data += Data("RIFF".utf8); add(UInt32(36 + count * 2)); data += Data("WAVEfmt ".utf8)
        add(UInt32(16)); add(UInt16(1)); add(UInt16(1)); add(UInt32(sampleRate)); add(UInt32(sampleRate * 2)); add(UInt16(2)); add(UInt16(16))
        data += Data("data".utf8); add(UInt32(count * 2))
        samples.forEach { add($0) }
        return data
    }()
}
