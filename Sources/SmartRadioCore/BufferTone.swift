import Foundation

/// Kurzer, leiser Ton: Die Musik steht, weil nachgepuffert wird, nicht weil etwas kaputt ist.
/// Er kommt als Frames in den Strom selbst und ist so überall zu hören, wo die Musik spielt, auch über AirPlay.
enum BufferTone {
    static let duration = 0.4
    /// Oft genug, um zu wissen, dass es weitergeht, ohne zu stören.
    static let interval = 15.0
    static let frequency = 600.0
    /// Rund 14 dB unter Vollaussteuerung: leiser als Musik, aber auch am Lautsprecher des iPhones zu hören.
    static let peak = 0.2

    /// Der Ton im Format des Senders; leer, wenn es dafür keinen gibt (AAC mit mehr als zwei Kanälen).
    static func frames(like frame: AudioFrame) -> [AudioFrame] {
        frame.header.codec == .aac ? aac(frame.header) : mp3(frame)
    }

    /// Weicher Anfang und weiches Ende, sonst knackte er. `position`: 0 bis 1.
    private static func envelope(_ position: Double) -> Double { pow(sin(.pi * min(1, max(0, position))), 2) }

    private static func aac(_ header: AudioFrameHeader) -> [AudioFrame] {
        guard header.channels <= 2, let encoder = AACEncoder(rate: Double(header.sampleRate), channels: header.channels),
              Int(encoder.outputRate) == header.sampleRate else { return [] }
        let count = Int(duration * Double(header.sampleRate))
        let samples = (0..<count).flatMap { i in
            let value = peak * envelope(Double(i) / Double(count)) * sin(2 * .pi * frequency * Double(i) / Double(header.sampleRate))
            return Array(repeating: Float(value), count: header.channels)
        }
        let bytes = [UInt8](encoder.encode(samples) + encoder.finish())
        var frames: [AudioFrame] = []
        var i = 0
        while i + 7 <= bytes.count, let next = AudioFrameHeader(adts: bytes[i..<i + 7]), i + next.frameLength <= bytes.count {
            frames.append(AudioFrame(header: next, data: Data(bytes[i..<i + next.frameLength])))
            i += next.frameLength
        }
        return frames
    }

    /// Einen MP3-Encoder hat das System nicht. Für einen einzelnen Ton reicht je Granulat (576 Samples) ein Spektralwert ±1,
    /// dessen Lautstärke `global_gain` in Schritten von 1,5 dB bestimmt.
    private static func mp3(_ frame: AudioFrame) -> [AudioFrame] {
        let header = frame.header
        let mpeg1 = header.mpegVersion == 1
        let granules = mpeg1 ? 2 : 1
        let count = Int((duration / header.duration).rounded(.up))
        // Jeder sechste Wert ergibt mit dem Vorzeichenwechsel unten einen klaren Ton mit leisen Nebentönen dicht daneben, andere schweben (gemessen).
        let width = Double(header.sampleRate) / 1152
        let line = stride(from: 5, to: 576, by: 6)
            .min { abs((Double($0) + 0.5) * width - frequency) < abs((Double($1) + 0.5) * width - frequency) }!

        return (0..<count).compactMap { index in
            var side = Bits(), main = Bits()
            side.add(0, mpeg1 ? 9 : 8)                                                   // Hauptdaten gleich dahinter
            side.add(0, mpeg1 ? (header.channels == 1 ? 5 + 4 : 3 + 8) : header.channels)
            for granule in 0..<granules {
                let step = index * granules + granule
                let level = envelope((Double(step) + 0.5) / Double(count * granules))
                let gain = Int((loudest + 4 * log2(max(level, 0.001))).rounded())
                // Ein gleichmäßiger Ton wechselt nach je zwei Granulaten das Vorzeichen.
                let isNegative = step % 4 == 1 || step % 4 == 2
                for _ in 0..<header.channels {
                    let start = main.count
                    for pair in 0...line / 2 {                                           // Huffman-Tabelle 1
                        if pair < line / 2 { main.add(1, 1) } else if line % 2 == 0 { main.add(0b01, 2) } else { main.add(0b001, 3) }
                    }
                    main.add(isNegative ? 1 : 0, 1)
                    side.add(main.count - start, 12)
                    side.add(line / 2 + 1, 9)
                    side.add(gain, 8)
                    side.add(0, mpeg1 ? 4 + 1 : 9 + 1)
                    for _ in 0..<3 { side.add(1, 5) }                                    // überall Tabelle 1
                    side.add(0, mpeg1 ? 4 + 3 + 3 : 4 + 3 + 2)
                }
            }
            var bytes = [UInt8](frame.silenced().data)
            bytes[3] &= 0xCF                                                             // beide Kanäle einzeln, nicht Mitte/Seite
            let content = side.bytes + main.bytes
            guard bytes.count >= 4 + content.count else { return nil }
            bytes.replaceSubrange(4..<4 + content.count, with: content)
            return AudioFrame(header: header, data: Data(bytes))
        }
    }

    /// `global_gain` für `peak` (gemessen am dekodierten Ton).
    private static let loudest = 201.0

    private struct Bits {
        private var values: [UInt8] = []
        var count: Int { values.count }

        mutating func add(_ value: Int, _ length: Int) {
            for i in stride(from: length - 1, through: 0, by: -1) { values.append(UInt8(value >> i & 1)) }
        }

        var bytes: [UInt8] {
            stride(from: 0, to: values.count, by: 8).map { start in
                (0..<8).reduce(UInt8(0)) { $0 << 1 | (start + $1 < values.count ? values[start + $1] : 0) }
            }
        }
    }
}
