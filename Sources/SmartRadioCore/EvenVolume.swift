import AVFoundation
import Foundation

/// Misst, wie laut ein Stück Ton wirkt (Gewichtung nach ITU-R BS.1770: Bässe zählen weniger, Höhen mehr).
public enum LoudnessMeter {
    public struct Window: Equatable, Sendable {
        public let start: Double
        public let end: Double
        /// Mittlere gewichtete Leistung, über die Kanäle summiert.
        public let power: Double
        /// Höchster Ausschlag (1 = Vollaussteuerung).
        public let peak: Double

        public init(start: Double, end: Double, power: Double, peak: Double) {
            self.start = start
            self.end = end
            self.power = power
            self.peak = peak
        }
    }

    static let windowDuration = 1.0

    public static func measure(frames: [AudioFrame], startTime: Double) throws -> [Window] {
        guard !frames.isEmpty else { return [] }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smartradio-lv-\(UUID().uuidString).\(frames[0].header.codec.fileExtension)")
        try frames.reduce(into: Data()) { $0.append($1.data) }.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let length = AVAudioFrameCount(format.sampleRate * windowDuration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: length) else { return [] }
        var filters = (0..<Int(format.channelCount)).map { _ in Weighting(sampleRate: format.sampleRate) }
        var windows: [Window] = []
        var position = startTime
        while file.framePosition < file.length {
            try file.read(into: buffer, frameCount: length)
            let count = Int(buffer.frameLength)
            guard count > 0, let channels = buffer.floatChannelData else { break }
            var power = 0.0, peak: Float = 0
            for c in filters.indices {
                let samples = UnsafeBufferPointer(start: channels[c], count: count)
                power += filters[c].power(of: samples)
                for x in samples { peak = max(peak, abs(x)) }
            }
            let seconds = Double(count) / format.sampleRate
            windows.append(Window(start: position, end: position + seconds, power: power, peak: Double(peak)))
            position += seconds
        }
        return windows
    }

    private struct Weighting {
        private var shelf: Biquad, pass: Biquad

        init(sampleRate: Double) {
            // Anhebung der Höhen um 4 dB ab 1,5 kHz.
            let a = pow(10, 4.0 / 40), w = 2 * Double.pi * 1500 / sampleRate, c = cos(w)
            let alpha = sin(w) / 2 * 2.0.squareRoot(), r = 2 * a.squareRoot() * alpha
            shelf = Biquad(b0: a * ((a + 1) + (a - 1) * c + r), b1: -2 * a * ((a - 1) + (a + 1) * c),
                           b2: a * ((a + 1) + (a - 1) * c - r), a0: (a + 1) - (a - 1) * c + r,
                           a1: 2 * ((a - 1) - (a + 1) * c), a2: (a + 1) - (a - 1) * c - r)
            // Hochpass bei 38 Hz, Güte 0,5.
            let v = 2 * Double.pi * 38 / sampleRate, d = cos(v), beta = sin(v)
            pass = Biquad(b0: (1 + d) / 2, b1: -(1 + d), b2: (1 + d) / 2, a0: 1 + beta, a1: -2 * d, a2: 1 - beta)
        }

        mutating func power(of samples: UnsafeBufferPointer<Float>) -> Double {
            var sum = 0.0
            for x in samples {
                let y = pass.next(shelf.next(Double(x)))
                sum += y * y
            }
            return sum / Double(samples.count)
        }
    }

    private struct Biquad {
        private let b0, b1, b2, a1, a2: Double
        private var z1 = 0.0, z2 = 0.0

        init(b0: Double, b1: Double, b2: Double, a0: Double, a1: Double, a2: Double) {
            (self.b0, self.b1, self.b2, self.a1, self.a2) = (b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0)
        }

        mutating func next(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }
}

/// Lautstärke eines Songs im Puffer (linearer Faktor).
public struct SongGain: Equatable, Sendable {
    public let start: Double
    public let end: Double
    public let gain: Float

    public init(start: Double, end: Double, gain: Float) {
        self.start = start
        self.end = end
        self.gain = gain
    }
}

/// Bringt alle Songs auf dieselbe Lautheit. Je Song ein fester Faktor: Leise und laute Stellen darin bleiben, wie sie sind.
public struct EvenVolume: Sendable {
    /// Ziel in LUFS, wie bei Apple Music.
    static let target = -16.0
    private static let range = -12.0...6.0
    /// So viel muss gemessen sein, bevor ein Song seinen Faktor bekommt.
    static let minimum = 10.0

    public private(set) var measuredUntil = 0.0
    public private(set) var gains: [SongGain] = []
    private var windows: [LoudnessMeter.Window] = []

    public init() {}

    public mutating func add(_ new: [LoudnessMeter.Window], until: Double) {
        windows += new
        measuredUntil = until
    }

    /// Für Stellen ohne eigenen Faktor: was bei diesem Sender üblich ist.
    public var usual: Float {
        let recent = gains.suffix(9).map(\.gain).sorted()
        return recent.isEmpty ? 1 : recent[recent.count / 2]
    }

    /// Der Song bei `playTime` behält seinen Faktor: Mitten im Song ändert sich nichts.
    public mutating func update(_ s: EngineSnapshot) {
        windows.removeAll { $0.end < s.oldestTime }
        let running = s.playTime.flatMap { now in gains.last { $0.start <= now && now < $0.end } }
        gains = s.titleEvents.enumerated().compactMap { i, event in
            guard !event.isAd else { return nil }
            let end = i + 1 < s.titleEvents.count ? s.titleEvents[i + 1].time : .infinity
            if let now = s.playTime, let running, event.time <= now, now < end {
                return SongGain(start: event.time, end: end, gain: running.gain)
            }
            let song = windows.filter { w in
                w.start >= event.time && w.end <= end && !s.segments.contains { w.start < ($0.end ?? .infinity) && w.end > $0.start }
            }
            return Self.gain(song).map { SongGain(start: event.time, end: end, gain: $0) }
        }
    }

    static func gain(_ windows: [LoudnessMeter.Window]) -> Float? {
        guard windows.reduce(0, { $0 + $1.end - $1.start }) >= minimum else { return nil }
        func mean(_ w: [LoudnessMeter.Window]) -> Double { w.isEmpty ? 0 : w.reduce(0) { $0 + $1.power } / Double(w.count) }
        // Leise Stellen und Pausen bestimmen nicht, wie laut ein Song wirkt: alles 10 dB unter dem Mittel zählt nicht.
        let threshold = mean(windows) / 10
        let power = mean(windows.filter { $0.power >= threshold })
        guard power > 1e-7, let peak = windows.map(\.peak).max(), peak > 0 else { return nil }
        let change = target - (-0.691 + 10 * log10(power))
        // Lauter nur, soweit nichts übersteuert.
        let room = max(0, 20 * log10(0.9 / peak))
        return Float(pow(10, min(max(change, range.lowerBound), range.upperBound, room) / 20))
    }
}
