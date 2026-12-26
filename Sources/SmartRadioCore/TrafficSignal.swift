import AVFoundation
import Foundation

/// Der „Hinz-Triller“ des Verkehrsfunks: 2350 Hz, mit 123 Hz moduliert, lang vor und kurz nach einer Durchsage. Er liegt
/// oft leise unter Sprache oder Jingle, hat aber ein eindeutiges Muster: eine Linie bei 2350 Hz und im Abstand von 123 Hz
/// je eine schwächere daneben, dazwischen nichts. Gemessen auf SWR1 und SWR3 (1,3–1,4 s und 0,65–0,7 s).
public struct TrafficSignal: Equatable, Sendable {
    public enum Kind: Sendable { case start, end }

    public let kind: Kind
    public let range: ClosedRange<Double>

    public init(_ kind: Kind, _ range: ClosedRange<Double>) {
        self.kind = kind
        self.range = range
    }

    /// So viel Audio vor einem neuen Stück noch einmal ansehen, sonst ginge ein Signal an der Grenze verloren.
    public static let overlap = 2.0
    /// Liegen zwei Signale weiter auseinander, gehören sie nicht zusammen.
    static let longestWait = 120.0

    /// Vollständige Signale in diesen Frames. `startTime` ist die Streamzeit des ersten.
    public static func find(in frames: [AudioFrame], startTime: Double) throws -> [TrafficSignal] {
        guard !frames.isEmpty else { return [] }
        let (samples, sampleRate) = try frames.decoded()
        return find(in: samples, sampleRate: sampleRate, startTime: startTime)
    }

    static func find(in samples: [Float], sampleRate: Double, startTime: Double) -> [TrafficSignal] {
        let length = Int(sampleRate * 0.1), step = length / 2
        guard samples.count >= length else { return [] }
        let window = (0..<length).map { 0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(length)) }
        var part = [Double](repeating: 0, count: length)
        /// Stärke einer Frequenz (Goertzel).
        func power(_ frequency: Double) -> Double {
            let c = 2 * cos(2 * .pi * frequency / sampleRate)
            var (a, b) = (0.0, 0.0)
            for value in part { (a, b) = (value + c * a - b, a) }
            return a * a + b * b - c * a * b
        }
        func matches() -> Bool {
            let middle = power(2350)
            guard middle > 1e-3 else { return false }
            let low = power(2227), high = power(2473)
            guard min(low, high) > 0.1 * middle, max(low, high) < 0.8 * middle else { return false }
            let gaps = [2165.5, 2288.5, 2411.5, 2534.5].reduce(0) { $0 + power($1) } / 4
            return min(low, high) > 15 * gaps
        }
        var hits: [Int] = []
        for (index, start) in stride(from: 0, through: samples.count - length, by: step).enumerated() {
            for i in 0..<length { part[i] = Double(samples[start + i]) * window[i] }
            if matches() { hits.append(index) }
        }
        let seconds = Double(step) / sampleRate
        let total = Double(samples.count) / sampleRate
        var groups: [[Int]] = []
        for hit in hits {
            // Sprache darüber verdeckt das Signal höchstens ganz kurz.
            if let last = groups.last?.last, hit - last <= 4 { groups[groups.count - 1].append(hit) } else { groups.append([hit]) }
        }
        return groups.compactMap { group in
            let from = Double(group[0]) * seconds, to = Double(group[group.count - 1]) * seconds + 0.1
            // In Musik passen einzelne Fenster zufällig, nie so viele am Stück. Am Rand ist es vielleicht nur ein Stück davon.
            guard group.count * 4 >= (group[group.count - 1] - group[0] + 1) * 3, to - from >= 0.4, to - from <= 2,
                  to < total - 0.2, from > 0.1 || startTime == 0 else { return nil }
            return TrafficSignal(to - from >= 0.9 ? .start : .end, startTime + from...startTime + to)
        }
    }

    /// Durchsagen von Signal zu Signal. Solange das Ende aussteht, zählt nur das erste Signal und was danach wirklich nach
    /// Sprache klingt: Käme das zweite nie an, fehlte sonst der Anfang des nächsten Songs.
    static func announcements(_ signals: [TrafficSignal]) -> [ClosedRange<Double>] {
        let signals = signals.sorted { $0.range.lowerBound < $1.range.lowerBound }
        return signals.indices.compactMap { i in
            guard signals[i].kind == .start else { return nil }
            let start = signals[i].range
            guard let next = signals.dropFirst(i + 1).first, next.kind == .end,
                  next.range.upperBound - start.lowerBound <= longestWait else { return start }
            return start.lowerBound...next.range.upperBound
        }
    }
}

extension [AudioFrame] {
    /// Apples Klangerkennung und Decoder lesen hier nur Dateien.
    func withTemporaryFile<Result>(_ body: (URL) throws -> Result) throws -> Result {
        let url = try writeTemporaryFile()
        defer { try? FileManager.default.removeItem(at: url) }
        return try body(url)
    }

    /// Wer sie anlegt, löscht sie auch.
    func writeTemporaryFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smartradio-\(UUID().uuidString).\(self[0].header.codec.fileExtension)")
        try reduce(into: Data()) { $0.append($1.data) }.write(to: url)
        return url
    }

    /// Alle Abtastwerte, die Kanäle zusammengezählt.
    func decoded() throws -> (samples: [Float], sampleRate: Double) {
        try withTemporaryFile { try Self.decode($0) }
    }

    static func decode(_ url: URL) throws -> (samples: [Float], sampleRate: Double) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1 << 16) else { return ([], format.sampleRate) }
        var samples: [Float] = []
        samples.reserveCapacity(Int(file.length))
        while file.framePosition < file.length {
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
            for i in 0..<Int(buffer.frameLength) {
                samples.append((0..<Int(format.channelCount)).reduce(0) { $0 + channels[$1][i] })
            }
        }
        return (samples, format.sampleRate)
    }
}
