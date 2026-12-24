import AudioToolbox
import Foundation

/// Was der Sender liefert, zum Anzeigen: „MP3 · 192 kbit/s“.
public struct StreamFormat: Equatable, Sendable {
    public let name: String
    /// kbit/s
    public let bitrate: Int

    public init(name: String, bitrate: Int) {
        self.name = name
        self.bitrate = bitrate
    }

    public var text: String { "\(name) · \(bitrate) kbit/s" }
}

/// Misst die Bitrate am Audio selbst: Bei AAC, Ogg und FLAC steht sie nirgends, und Angaben des Senders stimmen oft nicht.
struct StreamFormatMeter {
    /// Nach so vielen Sekunden Audio wird gemessen: bald etwas zeigen, später genauer. Danach bleibt der Wert stehen.
    private static let checkpoints = [10.0, 60.0]
    private static let usual = [16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]

    private(set) var format: StreamFormat?
    private var duration = 0.0
    private var bytes = 0
    private var measured = 0
    private var firstFrames: [AudioFrame] = []

    /// - Parameter source: Bei umgerechnetem Audio (Ogg, FLAC) Name und bisherige Bytes des Originals.
    mutating func add(_ frames: [AudioFrame], source: (name: String, bytes: Int)?) {
        guard measured < Self.checkpoints.count, !frames.isEmpty else { return }
        if firstFrames.count < 32 { firstFrames += frames.prefix(32 - firstFrames.count) }
        for frame in frames {
            duration += frame.duration
            // Der ADTS-Kopf ist nur Verpackung.
            bytes += frame.header.codec == .aac ? frame.payload.count : frame.data.count
        }
        guard duration >= Self.checkpoints[measured] else { return }
        while measured < Self.checkpoints.count, duration >= Self.checkpoints[measured] { measured += 1 }
        let rate = Double(source?.bytes ?? bytes) * 8 / duration / 1000
        format = StreamFormat(name: source?.name ?? Self.name(of: firstFrames), bitrate: Self.rounded(rate))
        if measured == Self.checkpoints.count { firstFrames = [] }
    }

    /// Neu verbunden: neu messen, bis dahin gilt der alte Wert.
    mutating func restart() {
        let known = format
        self = StreamFormatMeter()
        format = known
    }

    /// Auf die übliche Stufe, wenn eine nahe liegt (127 → 128), sonst auf Zehner.
    static func rounded(_ rate: Double) -> Int {
        if let near = usual.min(by: { abs(Double($0) - rate) < abs(Double($1) - rate) }), abs(Double(near) - rate) <= Double(near) * 0.05 {
            return near
        }
        return rate < 20 ? max(1, Int(rate.rounded())) : Int((rate / 10).rounded()) * 10
    }

    /// HE-AAC heißt wie in der Sendersuche „AAC+“.
    private static func name(of frames: [AudioFrame]) -> String {
        guard frames.first?.header.codec == .aac else { return "MP3" }
        let id = AACFormat(frames: frames)?.description.mFormatID
        return id == kAudioFormatMPEG4AAC_HE || id == kAudioFormatMPEG4AAC_HE_V2 ? "AAC+" : "AAC"
    }
}
