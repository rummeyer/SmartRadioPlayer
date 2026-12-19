import AVFoundation
import Foundation
import SoundAnalysis

/// Unterscheidet Musik von Sprache (Moderation, Nachrichten, Werbung) direkt auf dem Mac –
/// mit Apples eingebautem Klangklassifikator (SoundAnalysis), ohne Server.
/// Analysiert wird der Puffer kurz hinter Live, also lange bevor die Stelle zu hören ist.
public final class SpeechDetector: @unchecked Sendable {
    public struct Window: Sendable, Equatable {
        public let start: Double
        public let duration: Double
        public let speech: Double
        public let music: Double
        /// Gesang oder Rap, der höhere Wert.
        public let vocals: Double

        public init(start: Double, duration: Double, speech: Double, music: Double, vocals: Double = 0) {
            self.start = start
            self.duration = duration
            self.speech = speech
            self.music = music
            self.vocals = vocals
        }

        public var end: Double { start + duration }
        /// Sprache klar erkannt. Moderation und Werbung laufen oft über einem Musikbett, daher zählt
        /// eine hohe Sprach-Sicherheit auch bei Musik im Hintergrund; in Songs (auch mit Gesang)
        /// lag „speech“ in Messungen höchstens bei 0,64. Geht es so hoch, war auch „singing“ hoch (0,61 bei 0,68),
        /// in Werbung dagegen blieb es unter 0,36.
        public var isSpeech: Bool { (speech >= 0.6 || (speech >= 0.5 && music < 0.5)) && speech - vocals >= 0.3 }
    }

    public static let windowDuration = 3.0

    public init() {}

    /// Klassifiziert MP3-Frames in Fenstern zu je 3 s. `startTime` ist die Streamzeit des ersten Frames.
    public func classify(frames: [AudioFrame], startTime: Double) throws -> [Window] {
        guard !frames.isEmpty else { return [] }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("smartradio-sa-\(UUID().uuidString).\(frames[0].header.codec.fileExtension)")
        var data = Data()
        for frame in frames { data.append(frame.data) }
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let analyzer = try SNAudioFileAnalyzer(url: url)
        let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
        request.windowDuration = CMTime(seconds: Self.windowDuration, preferredTimescale: 1000)
        request.overlapFactor = 0
        let collector = Collector(offset: startTime)
        try analyzer.add(request, withObserver: collector)
        analyzer.analyze()
        return collector.windows
    }

    private final class Collector: NSObject, SNResultsObserving, @unchecked Sendable {
        let offset: Double
        var windows: [Window] = []

        init(offset: Double) { self.offset = offset }

        func request(_ request: SNRequest, didProduce result: SNResult) {
            guard let r = result as? SNClassificationResult else { return }
            func confidence(_ id: String) -> Double { r.classification(forIdentifier: id)?.confidence ?? 0 }
            windows.append(Window(start: offset + r.timeRange.start.seconds, duration: r.timeRange.duration.seconds,
                                  speech: confidence("speech"), music: confidence("music"),
                                  vocals: max(confidence("singing"), confidence("choir_singing"), confidence("rapping"))))
        }
    }

    /// Wird in diesem Ausschnitt überwiegend geredet? Dann ist ein Treffer von Shazam nur das Musikbett.
    public static func isTalk(_ windows: [Window]) -> Bool {
        !windows.isEmpty && windows.filter(\.isSpeech).count * 2 >= windows.count
    }

    /// Eindeutig Sprache und kein Gesang: hohe Sicherheit im Mittel des ganzen Abschnitts.
    public static func isCertain(_ windows: [Window], in range: ClosedRange<Double>) -> Bool {
        let speech = windows.filter { $0.start >= range.lowerBound && $0.end <= range.upperBound + 0.1 }.map(\.speech)
        return !speech.isEmpty && speech.reduce(0, +) / Double(speech.count) >= 0.7
    }

    /// So bald nach einem errechneten Songende muss Sprache beginnen, um zum Übergang zu gehören;
    /// davor liegt oft noch ein Jingle oder der Ausklang.
    public static let leadIn = 12.0

    /// Sprache am Übergang zweier Songs. `boundary` ist nur errechnet (Ende des vorigen Songs): Folgt dort Moderation
    /// oder Werbung, beginnt der nächste Song erst danach. Anders als mitten im Song zählt hier auch kurze Sprache,
    /// und Musikbetten bis 8 s trennen nicht. `open`: Die Sprache kann noch weitergehen.
    public static func transition(_ windows: [Window], at boundary: Double) -> (block: ClosedRange<Double>?, open: Bool) {
        let windows = windows.filter { $0.end > boundary }.sorted { $0.start < $1.start }
        guard let analyzed = windows.last?.end else { return (nil, true) }
        var first: Double?, last = boundary, count = 0, clear = false
        for w in windows where w.isSpeech {
            guard w.start <= (first == nil ? boundary + leadIn : last + 8) else { break }
            if first == nil { first = max(w.start, boundary) }
            last = w.end
            count += 1
            clear = clear || w.music < 0.5
        }
        let open = analyzed < last + 8
        guard let first else { return (nil, analyzed < boundary + leadIn + windowDuration) }
        // Gesang klingt einzelne Fenster lang wie Sprache (gemessen: 0,64 bei Musik 0,66): Eines allein zählt nur ohne Musik.
        guard clear || count >= 2 else { return (nil, open) }
        // Was zwischen Songende und Sprache liegt, ist höchstens ein Ausklang.
        return ((first - boundary <= 5 ? boundary : first)...last, open)
    }

    /// Zusammenhängende Sprachabschnitte: kurze Musikfetzen (Jingle-Akzente) bis `bridge` Sekunden
    /// werden überbrückt, Abschnitte unter `minDuration` verworfen. Ein Abschnitt, der bis ans Ende
    /// der Fenster reicht, ist noch nicht abgeschlossen und wird nicht geliefert.
    public static func speechRuns(_ windows: [Window], minDuration: Double = 9, bridge: Double = 3.5)
        -> (runs: [ClosedRange<Double>], pendingStart: Double?) {
        var runs: [ClosedRange<Double>] = []
        var start: Double?
        var lastSpeechEnd: Double?
        for w in windows.sorted(by: { $0.start < $1.start }) {
            if w.isSpeech {
                if start == nil { start = w.start }
                lastSpeechEnd = w.end
            } else if let s = start, let e = lastSpeechEnd, w.end - e > bridge {
                if e - s >= minDuration { runs.append(s...e) }
                start = nil
                lastSpeechEnd = nil
            }
        }
        if let s = start, let e = lastSpeechEnd, let last = windows.map(\.end).max(), last - e > bridge {
            if e - s >= minDuration { runs.append(s...e) }
            return (runs, nil)
        }
        return (runs, start)
    }
}
