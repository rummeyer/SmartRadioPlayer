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

        public init(start: Double, duration: Double, speech: Double, music: Double) {
            self.start = start
            self.duration = duration
            self.speech = speech
            self.music = music
        }

        public var end: Double { start + duration }
        /// Sprache klar erkannt. Moderation und Werbung laufen oft über einem Musikbett, daher zählt
        /// eine hohe Sprach-Sicherheit auch bei Musik im Hintergrund; in Songs (auch mit Gesang)
        /// lag „speech“ in Messungen nie über 0,45.
        public var isSpeech: Bool { speech >= 0.6 || (speech >= 0.5 && music < 0.5) }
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
                                  speech: confidence("speech"), music: confidence("music")))
        }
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
