import Foundation

extension AudioFrame {
    /// Frame mit geänderter Lautstärke (linear; über 1 lauter), ohne zu dekodieren: ändert `global_gain` in der
    /// Seiteninformation, in Schritten von 1,5 dB. Nötig für AirPlay, weil macOS `AVPlayer.volume` dort ignoriert.
    public func scaled(by volume: Float) -> AudioFrame {
        guard volume > 0 else { return silenced() }
        let steps = Int((-4 * log2(Double(volume))).rounded())
        // AAC lässt sich so nicht regeln, siehe `StreamMixer`.
        guard steps != 0, header.codec == .mp3 else { return self }

        var bytes = [UInt8](data)
        let mpeg1 = header.mpegVersion == 1
        let mono = header.channels == 1
        let hasCRC = bytes[1] & 0x01 == 0
        let sideStart = hasCRC ? 6 : 4
        let sideLength = mpeg1 ? (mono ? 17 : 32) : (mono ? 9 : 17)
        guard bytes.count >= sideStart + sideLength else { return self }

        // Bitposition des ersten Granulats; darin folgt global_gain auf part2_3_length (12) und big_values (9).
        let firstGranule = mpeg1 ? (mono ? 18 : 20) : (mono ? 9 : 10)
        let granuleBits = mpeg1 ? 59 : 63
        for i in 0..<(header.channels * (mpeg1 ? 2 : 1)) {
            let bit = sideStart * 8 + firstGranule + i * granuleBits + 21
            let shift = 8 - bit % 8
            let word = Int(bytes[bit / 8]) << 8 | Int(bytes[bit / 8 + 1])
            let gain = min(255, max(0, (word >> shift) & 0xFF - steps))
            let changed = word & ~(0xFF << shift) | gain << shift
            bytes[bit / 8] = UInt8(changed >> 8)
            bytes[bit / 8 + 1] = UInt8(changed & 0xFF)
        }
        if hasCRC {
            let crc = Self.crc16(bytes[2..<4] + bytes[sideStart..<sideStart + sideLength])
            bytes[4] = UInt8(crc >> 8)
            bytes[5] = UInt8(crc & 0xFF)
        }
        return AudioFrame(header: header, data: Data(bytes))
    }

    /// CRC-16 der MPEG-Audio-Frames (Polynom 0x8005, Startwert 0xFFFF).
    static func crc16(_ bytes: ArraySlice<UInt8>) -> UInt16 {
        bytes.reduce(0xFFFF) { crc, byte in
            (0..<8).reduce(crc ^ UInt16(byte) << 8) { c, _ in c & 0x8000 != 0 ? c << 1 ^ 0x8005 : c << 1 }
        }
    }
}
