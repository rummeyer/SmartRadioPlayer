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
        /// Vom Sender als Durchsage gekennzeichnet (`TrafficSignal`).
        var isAnnouncement = false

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
        /// Für sich allein könnte das auch Gesang sein; direkt an klarer Sprache ist es Lachen, Rufen oder ein gesungener
        /// Jingle (gemessen: Sprache 0,82 bei Gesang 0,70 mitten in einer Moderation).
        var mayBeSpeech: Bool { isSpeech || (speech >= 0.6 && speech > vocals) }
        /// Ein halber Satz am Anfang oder Ende einer Ansage. Zählt nur direkt neben erkannter Sprache.
        var isFaintSpeech: Bool { speech >= 0.35 && speech - vocals >= 0.2 }
    }

    /// Fenster, die zusammen ein Stück Sprache ergeben können.
    struct Passage {
        var windows: [Window]
        var range: ClosedRange<Double> { windows[0].start...windows[windows.count - 1].end }
        /// Deutlich mehr Sprache als Gesang. Gemessen auf zehn Sendern: Ansagen, Moderation und Werbung fast immer über 0,52,
        /// gerappte und gesungene Stellen von 6 bis 15 s, die nach Sprache klangen, höchstens 0,45.
        private var isClear: Bool { windows.reduce(0) { $0 + $1.speech - $1.vocals } >= 0.5 * Double(windows.count) }
        /// Mindestens 9 s von der ersten bis zur letzten klaren Sprache.
        var isLong: Bool {
            guard let first = windows.first(where: \.isSpeech), let last = windows.last(where: \.isSpeech) else { return false }
            return last.end - first.start >= 9 && isClear
        }
        var isAnnouncement: Bool { windows.contains(where: \.isAnnouncement) }
        /// Kurze Ansage zwischen zwei Songs („This is Beats Radio“).
        var isShortTalk: Bool {
            windows.count(where: \.isSpeech) >= 2 && isClear && SpeechDetector.isCertain(windows, in: range)
        }
        var counts: Bool { isLong || isShortTalk || isAnnouncement }
    }

    public static let windowDuration = 3.0

    public init() {}

    /// Klassifiziert MP3-Frames in Fenstern zu je 3 s. `startTime` ist die Streamzeit des ersten Frames.
    public func classify(frames: [AudioFrame], startTime: Double) throws -> [Window] {
        guard !frames.isEmpty else { return [] }
        return try frames.withTemporaryFile { url in
            let analyzer = try SNAudioFileAnalyzer(url: url)
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            request.windowDuration = CMTime(seconds: Self.windowDuration, preferredTimescale: 1000)
            request.overlapFactor = 0
            let collector = Collector(offset: startTime)
            try analyzer.add(request, withObserver: collector)
            analyzer.analyze()
            return collector.windows
        }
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

    /// Zusammenhängende Sprachabschnitte: Musikfetzen von einem Fenster (Jingle-Akzente) werden überbrückt. Ein Abschnitt,
    /// der bis ans Ende der Fenster reicht, ist noch nicht abgeschlossen: Er kommt in `pending`, sobald er lang genug ist.
    /// `openSince`: Ab hier müssen die Fenster aufgehoben werden.
    /// `announcements`: Durchsagen von Signal zu Signal; sie zählen immer und beginnen und enden genau dort.
    public static func speechRuns(_ windows: [Window], announcements: [ClosedRange<Double>] = [])
        -> (runs: [ClosedRange<Double>], pending: ClosedRange<Double>?, openSince: Double?) {
        let windows = mark(announcements, in: windows).sorted { $0.start < $1.start }
        var passages: [Passage] = []
        for w in windows where w.mayBeSpeech {
            if let last = passages.last, w.start - last.range.upperBound <= bridge {
                passages[passages.count - 1].windows.append(w)
            } else {
                passages.append(Passage(windows: [w]))
            }
        }
        let openSince = passages.last.flatMap { last in
            windows[windows.count - 1].end - last.range.upperBound <= bridge ? last.range.lowerBound : nil
        }
        var runs: [ClosedRange<Double>] = []
        for passage in passages where passage.counts {
            var (start, end) = (passage.range.lowerBound, passage.range.upperBound)
            if !passage.windows[0].isAnnouncement, let before = windows.last(where: { $0.start < start }), before.isFaintSpeech, start - before.end < 0.5,
               before.start >= runs.last?.upperBound ?? 0 { start = before.start }
            let last = passage.windows[passage.windows.count - 1]
            if !last.isAnnouncement, let after = windows.first(where: { $0.start > last.start }), after.isFaintSpeech,
               after.start - end < 0.5 { end = after.end }
            runs.append(start...end)
        }
        guard let openSince else { return (runs, nil, nil) }
        let last = passages.last?.counts == true ? runs.popLast() : nil
        // Das Fenster davor kann noch dazugehören.
        return (runs, passages.last.map { $0.isLong || $0.isAnnouncement } == true ? last : nil, openSince - windowDuration)
    }

    private static let bridge = 3.5

    /// Ersetzt die Fenster einer Durchsage durch ein einziges. Von angeschnittenen Fenstern bleibt der Rest nur, wenn er
    /// überwiegt: Sonst gälte die Wertung der Durchsage auch für den Song daneben.
    private static func mark(_ announcements: [ClosedRange<Double>], in windows: [Window]) -> [Window] {
        announcements.reduce(windows) { windows, range in
            var announcement = Window(start: range.lowerBound, duration: range.upperBound - range.lowerBound, speech: 1, music: 0)
            announcement.isAnnouncement = true
            return windows.compactMap { w in
                guard w.end > range.lowerBound, w.start < range.upperBound else { return w }
                let before = range.lowerBound - w.start, after = w.end - range.upperBound
                let rest = max(before, after)
                guard rest >= windowDuration / 2 else { return nil }
                return Window(start: before >= after ? w.start : range.upperBound, duration: rest,
                              speech: w.speech, music: w.music, vocals: w.vocals)
            } + [announcement]
        }
    }
}
