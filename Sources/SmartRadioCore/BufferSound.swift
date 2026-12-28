import AVFoundation
import Foundation

/// Was zu hören ist, während die Musik steht, weil nachgepuffert wird.
public enum BufferSound: String, CaseIterable, Sendable {
    case off, beep, sound

    /// Die gespeicherte Wahl, normal `sound`. `beeps`: der Schalter bis Build 124, falls ihn jemand benutzt hat.
    public static func chosen(_ stored: String?, beeps: Bool?) -> BufferSound {
        stored.flatMap(BufferSound.init) ?? beeps.map { $0 ? .beep : .off } ?? .sound
    }
}

/// Kurze Musik in Endlosschleife beim Nachpuffern (Resources/BufferLoop.m4a, das Original liegt als WAV daneben).
/// `StreamMixer` mischt sie in den Strom: So ist sie wie `BufferTone` überall zu hören, wo der Sender spielt, auch über AirPlay.
final class BufferLoop {
    static var file = Bundle.main.url(forResource: "BufferLoop", withExtension: "m4a")
    /// Beginnt kurz nach dem letzten Ton des Senders.
    static let delay = 0.3
    /// Sekunden zum Ein- und Ausblenden: Ausgeblendet wird unter der Musik, die wieder einsetzt.
    static let fade = 0.5

    private let audio: AVAudioPCMBuffer
    /// Nächstes Sample; nil, solange nichts spielt.
    private var position: Int?
    private var level: Float = 0

    init?(format: AVAudioFormat) {
        guard let url = Self.file, let file = try? AVAudioFile(forReading: url), file.length > 0,
              let once = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: once)) != nil, let audio = Self.convert(once, to: format) else { return nil }
        self.audio = audio
    }

    /// Dreimal hintereinander umgerechnet, behalten wird die Mitte: Dort weiß der Konverter an beiden Enden, wie es weitergeht.
    private static func convert(_ once: AVAudioPCMBuffer, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let count = Int(once.frameLength), length = Int((Double(count) * format.sampleRate / once.format.sampleRate).rounded())
        guard let thrice = AVAudioPCMBuffer(pcmFormat: once.format, frameCapacity: AVAudioFrameCount(3 * count)),
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(3 * length + 64)),
              let middle = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(length)),
              let converter = AVAudioConverter(from: once.format, to: format) else { return nil }
        thrice.frameLength = thrice.frameCapacity
        for c in 0..<Int(once.format.channelCount) {
            for i in 0..<3 * count { thrice.floatChannelData![c][i] = once.floatChannelData![c][i % count] }
        }
        guard StreamMixer.run(converter, input: thrice, into: out), Int(out.frameLength) >= 2 * length else { return nil }
        middle.frameLength = middle.frameCapacity
        for c in 0..<Int(format.channelCount) {
            for i in 0..<length { middle.floatChannelData![c][i] = out.floatChannelData![c][length + i] }
        }
        return middle
    }

    /// `time`: Stelle, ab der sie einsetzt, falls sie noch nicht läuft; nil: ausblenden.
    func add(to target: AVAudioPCMBuffer, from time: Double?, volume: Float) {
        let length = Int(audio.frameLength), step = Float(1 / (Self.fade * target.format.sampleRate))
        if position == nil, let time { position = Int(time * target.format.sampleRate) % length }
        guard var p = position else { return }
        for i in 0..<Int(target.frameLength) {
            level = time == nil ? max(0, level - step) : min(1, level + step)
            for c in 0..<Int(target.format.channelCount) {
                target.floatChannelData![c][i] = max(-1, min(1, target.floatChannelData![c][i] + audio.floatChannelData![c][p] * level * volume))
            }
            p = (p + 1) % length
        }
        position = time == nil && level == 0 ? nil : p
    }
}
