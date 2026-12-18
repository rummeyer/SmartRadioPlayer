import Foundation

public enum SkipMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case off, mute, skip

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .off: "Aus"
        case .mute: "Stumm"
        case .skip: "Überspringen"
        }
    }
}

/// Ein erkannter Werbeblock in Streamzeit. `end == nil`: Block läuft noch.
public struct AdSegment: Identifiable, Equatable, Sendable {
    public let id: Int
    public var start: Double
    public var end: Double?
    public let title: String
    /// Streamzeit, zu der der Titelwechsel tatsächlich erkannt wurde (ohne Padding).
    public let detectedAt: Double

    public init(id: Int, start: Double, end: Double?, title: String, detectedAt: Double) {
        self.id = id
        self.start = start
        self.end = end
        self.title = title
        self.detectedAt = detectedAt
    }

    public func contains(_ time: Double) -> Bool {
        time >= start && (end.map { time < $0 } ?? true)
    }

    public func duration(liveTime: Double) -> Double {
        (end ?? liveTime) - start
    }
}

public struct TitleClassifier: @unchecked Sendable {
    private let regexes: [NSRegularExpression]
    public let emptyTitleIsAd: Bool

    public init(patterns: [String], emptyTitleIsAd: Bool) {
        regexes = patterns.compactMap { try? NSRegularExpression(pattern: $0) }
        self.emptyTitleIsAd = emptyTitleIsAd
    }

    public func isAd(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return emptyTitleIsAd }
        let range = NSRange(t.startIndex..., in: t)
        return regexes.contains { $0.firstMatch(in: t, range: range) != nil }
    }
}

public enum TrackerChange: Equatable, Sendable {
    case opened(AdSegment)
    case closed(AdSegment)
    case discarded(AdSegment, reason: String)
}

/// Macht aus Titelwechseln Werbeabschnitte (Start/Ende in Streamzeit).
public struct AdSegmentTracker {
    public let classifier: TitleClassifier
    public let minDuration: Double
    public let maxDuration: Double
    public let startPadding: Double
    public let endPadding: Double
    public private(set) var segments: [AdSegment] = []
    /// Exakte Titel, die als Werbung gelten (z. B. der `icy-name` des Streams).
    public var exactAdTitles: Set<String> = []
    private var nextID = 1
    private var suppressed = false
    /// Alles, was am Klang als „keine Musik“ erkannt wurde. Ein errechneter Songanfang kann zu früh liegen:
    /// Werden Abschnitte danach gekürzt, bleibt die Sprache trotzdem draußen (`restoreDetected`).
    private var detected: [ClosedRange<Double>] = []
    /// Bereiche, in denen Shazam einen Song gehört hat.
    private var confirmedMusic: [ClosedRange<Double>] = []
    /// Zuletzt am Klang erkannter Abschnitt (für `extendDetected`).
    private var lastDetectedID: Int?

    /// Markennamen des Senders (z. B. „Klassik Radio“, „SWR3“). Ein Titel, der die Marke nennt,
    /// ist kein Musiktitel, sondern Jingle, Slogan, Moderation oder Werbung.
    public var brandNames: Set<String> = []
    /// Ob der Sender schon echte Titel geschickt hat – erst dann gilt ein leerer Titel als „keine Musik“
    /// (sonst würde ein Sender ganz ohne Metadaten durchgehend stummgeschaltet).
    public private(set) var hasSeenSongTitle = false

    public func isAdTitle(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if exactAdTitles.contains(t) || classifier.isAd(title) { return true }
        if t.isEmpty { return hasSeenSongTitle }
        let lower = t.lowercased()
        let range = NSRange(t.startIndex..., in: t)
        if Self.generalNonMusic.contains(where: { $0.firstMatch(in: t, range: range) != nil }) { return true }
        return brandNames.contains { brand in
            lower.range(of: "\\b\(NSRegularExpression.escapedPattern(for: brand.lowercased()))\\b",
                        options: .regularExpression) != nil
        }
    }

    /// Senderübergreifende Muster für Titel ohne Musik: Dekor-Titel wie „*** Verkehr“, Jingles,
    /// Nachrichten, Verkehr, Wetter.
    static let generalNonMusic: [NSRegularExpression] = [
        #"^\s*\*"#, #"(?i)\bjingles?\b"#, #"(?i)^(nachrichten|news|verkehr|wetter|traffic|weather)\b"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    /// Marke aus einem Namen ableiten: Teil vor „ - “ bzw. „ | “, mindestens 3 Zeichen.
    public static func brand(from name: String) -> String? {
        let part = name.components(separatedBy: " - ").first?
            .components(separatedBy: " | ").first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Allgemeine Wörter taugen nicht als Marke – sie kämen auch in Songtiteln vor.
        let generic: Set<String> = ["radio", "live", "stream", "music", "musik", "unspecified", "unspecified name",
                                    "no name", "icecast", "shoutcast", "mp3", "aac", "webradio", "internet radio"]
        guard part.count >= 3, !generic.contains(part.lowercased()) else { return nil }
        return part
    }

    public init(profile: StationProfile) {
        classifier = TitleClassifier(patterns: profile.adTitlePatterns, emptyTitleIsAd: profile.emptyTitleIsAd)
        if let brand = Self.brand(from: profile.name) { brandNames.insert(brand) }
        minDuration = profile.minAdDuration
        maxDuration = profile.maxAdDuration
        startPadding = profile.startPadding
        endPadding = profile.endPadding
    }

    private var openIndex: Int? { segments.lastIndex(where: { $0.end == nil }) }

    public mutating func titleChanged(_ title: String, at time: Double) -> [TrackerChange] {
        let isNonMusic = isAdTitle(title)
        if !isNonMusic { hasSeenSongTitle = true }
        if isNonMusic {
            guard openIndex == nil, !suppressed else { return [] }
            let segment = AdSegment(id: nextID, start: max(0, time - startPadding), end: nil,
                                    title: title, detectedAt: time)
            nextID += 1
            segments.append(segment)
            return [.opened(segment)]
        }
        suppressed = false
        guard let i = openIndex else { return [] }
        if time - segments[i].detectedAt < minDuration {
            let s = segments.remove(at: i)
            restoreDetected()
            return [.discarded(s, reason: "kürzer als \(Int(minDuration)) s")]
        }
        segments[i].end = time + endPadding
        return [.closed(segments[i])]
    }

    /// Fügt einen am Klang erkannten, abgeschlossenen Abschnitt ohne Musik hinzu (z. B. Moderation).
    /// Liegt er komplett in einem bekannten Abschnitt, passiert nichts.
    /// `titleChanges`: Zeiten der schon bekannten Titelwechsel, siehe `titleGap`.
    /// Beginnt er wie ein schon erkannter, wächst dieser nur: Lange Sprache wird gemeldet, während sie noch läuft.
    public mutating func addDetected(start: Double, end: Double, title: String,
                                     titleChanges: [Double] = []) -> [TrackerChange] {
        Self.subtract(confirmedMusic, from: start...max(start, end)).flatMap {
            addSpeech(start: $0.lowerBound, end: $0.upperBound, title: title, titleChanges: titleChanges)
        }
    }

    /// Hier lief nachweislich ein Song (Shazam hat ihn davor und danach an passender Stelle gehört): Was dort nach
    /// Sprache klang, war Gesang. Song und „keine Musik“ überschneiden sich nie.
    public mutating func musicHeard(from start: Double, to end: Double) {
        guard end > start else { return }
        if let last = confirmedMusic.last, start <= last.upperBound + 0.5, end >= last.lowerBound {
            confirmedMusic[confirmedMusic.count - 1] = min(start, last.lowerBound)...max(end, last.upperBound)
        } else {
            confirmedMusic.append(start...end)
        }
        detected = detected.flatMap { Self.subtract(confirmedMusic, from: $0) }
        segments = segments.flatMap { segment -> [AdSegment] in
            guard segment.title == Self.speechTitle, let end = segment.end else { return [segment] }
            return Self.subtract(confirmedMusic, from: segment.start...end).enumerated().map { i, rest in
                if i > 0 { nextID += 1 }
                return AdSegment(id: i == 0 ? segment.id : nextID - 1, start: rest.lowerBound, end: rest.upperBound,
                                 title: segment.title, detectedAt: rest.lowerBound)
            }
        }
    }

    static let speechTitle = "Sprache"

    /// Was von `range` außerhalb von `music` übrig bleibt; Reste unter 2 s sind nur Ungenauigkeit.
    static func subtract(_ music: [ClosedRange<Double>], from range: ClosedRange<Double>) -> [ClosedRange<Double>] {
        var rest = [range], cut = false
        for m in music where m.lowerBound < range.upperBound && m.upperBound > range.lowerBound {
            cut = true
            rest = rest.flatMap { r -> [ClosedRange<Double>] in
                guard m.lowerBound < r.upperBound, m.upperBound > r.lowerBound else { return [r] }
                var parts: [ClosedRange<Double>] = []
                if m.lowerBound > r.lowerBound { parts.append(r.lowerBound...m.lowerBound) }
                if m.upperBound < r.upperBound { parts.append(m.upperBound...r.upperBound) }
                return parts
            }
        }
        return cut ? rest.filter { $0.upperBound - $0.lowerBound >= 2 } : rest
    }

    private mutating func addSpeech(start: Double, end detectedEnd: Double, title: String,
                                    titleChanges: [Double]) -> [TrackerChange] {
        let end = titleChanges.first { $0 > detectedEnd && $0 <= detectedEnd + Self.titleGap } ?? detectedEnd
        guard end > start else { return [] }
        detected.removeAll { $0.lowerBound == start && $0.upperBound <= detectedEnd }
        detected.append(start...max(start, detectedEnd))
        if let i = segments.firstIndex(where: { $0.id == lastDetectedID && $0.start == start }), let old = segments[i].end {
            segments[i].end = max(old, end)
            return []
        }
        guard !segments.contains(where: { $0.start <= start && ($0.end ?? .infinity) >= end }) else { return [] }
        let segment = AdSegment(id: nextID, start: start, end: end, title: title, detectedAt: start)
        lastDetectedID = segment.id
        nextID += 1
        segments.append(segment)
        segments.sort { $0.start < $1.start }
        return [.closed(segment)]
    }

    /// Kommt so kurz nach erkannter Sprache ein neuer Titel, beginnt erst dort der Song; dazwischen liegt
    /// meist noch ein Jingle. In Protokollen lagen diese Titelwechsel 0–7 s hinter der Sprache, andere erst ab 100 s.
    static let titleGap = 10.0

    /// Titelwechsel bei `time`: den gerade erkannten Sprachabschnitt bis dorthin verlängern.
    public mutating func extendDetected(to time: Double) {
        guard let i = segments.firstIndex(where: { $0.id == lastDetectedID }), let end = segments[i].end,
              time > end, time <= end + Self.titleGap else { return }
        segments[i].end = time
    }

    /// Der Song, dessen Titel bei `time` gemeldet wurde, begann schon bei `start`: Abschnitte, die erst
    /// mit der Meldung endeten, entsprechend kürzen.
    public mutating func titleMoved(from time: Double, to start: Double) {
        for i in segments.indices {
            guard let end = segments[i].end, start > segments[i].start else { continue }
            if end == time { segments[i].end = start }
            else if end == time + endPadding { segments[i].end = start + endPadding }
        }
        extendDetected(to: start)
        restoreDetected()
    }

    /// Erkannte Sprache, die kein Abschnitt mehr abdeckt, wieder eintragen.
    private mutating func restoreDetected() {
        for range in detected where !segments.contains(where: {
            $0.start <= range.lowerBound && ($0.end ?? .infinity) >= range.upperBound
        }) {
            segments.append(AdSegment(id: nextID, start: range.lowerBound, end: range.upperBound,
                                      title: "Sprache", detectedAt: range.lowerBound))
            nextID += 1
        }
        segments.sort { $0.start < $1.start }
    }

    /// Wo nach einem errechneten Songende wirklich Musik beginnt: hinter der Sprache, die dort oder kurz danach kommt.
    public func musicStart(after time: Double) -> Double {
        var start = time
        for range in detected.sorted(by: { $0.lowerBound < $1.lowerBound })
        where range.upperBound > start && range.lowerBound <= start + SpeechDetector.leadIn { start = range.upperBound }
        return start
    }

    /// Beendet den offenen Block von außen (z. B. weil Shazam Musik erkennt, der Sender aber den
    /// Titel nach einem Pre-Roll nicht zurücksetzt). Bis zum nächsten Nicht-Werbetitel kein neuer Block.
    public mutating func forceClose(at time: Double) -> [TrackerChange] {
        guard let i = openIndex else { return [] }
        suppressed = true
        if time - segments[i].detectedAt < minDuration {
            let s = segments.remove(at: i)
            restoreDetected()
            return [.discarded(s, reason: "Musik erkannt")]
        }
        segments[i].end = time
        let closed = segments[i]
        restoreDetected()
        return [.closed(closed)]
    }

    /// Verwirft offene Blöcke, die unplausibel lang werden (bis zum nächsten Nicht-Werbetitel).
    public mutating func update(liveTime: Double) -> [TrackerChange] {
        guard let i = openIndex, liveTime - segments[i].detectedAt > maxDuration else { return [] }
        suppressed = true
        let s = segments.remove(at: i)
        return [.discarded(s, reason: "länger als \(Int(maxDuration / 60)) min")]
    }

    public mutating func prune(before time: Double) {
        segments.removeAll { ($0.end ?? .infinity) < time }
        detected.removeAll { $0.upperBound < time }
        confirmedMusic.removeAll { $0.upperBound < time }
    }
}

public enum PlaybackDecision: Equatable, Sendable {
    case play
    case mute
    case jump(to: Double)
}

/// Sicherheitsabstand in Sekunden, um den jeder Abschnitt ohne Musik verlängert wird.
public struct CutMargin: Equatable, Sendable {
    /// Davor: So viel vom Ende des vorigen Songs entfällt.
    public var songEnd: Double
    /// Danach: So viel vom Anfang des nächsten Songs entfällt, etwa ein Jingle über dem Intro.
    public var songStart: Double

    public init(songEnd: Double = 0, songStart: Double = 0) {
        self.songEnd = songEnd
        self.songStart = songStart
    }
}

public enum SkipPolicy {
    /// - Überspringen: Ist das Ende des Blocks bereits gepuffert, direkt dorthin springen,
    ///   sonst stumm warten, bis das Ende eintrifft (dann Sprung).
    /// - Stumm: im Block stummschalten.
    public static func decide(time: Double, segments: [AdSegment], liveTime: Double,
                              mode: SkipMode, safetyMargin: Double = 1.5, margin: CutMargin = CutMargin()) -> PlaybackDecision {
        guard mode != .off, let segment = segments.first(where: {
            time >= $0.start - margin.songEnd && time < ($0.end ?? .infinity) + margin.songStart
        }) else { return .play }
        if mode == .skip, let end = segment.end.map({ $0 + margin.songStart }), end <= liveTime - safetyMargin {
            return .jump(to: end)
        }
        return .mute
    }

    /// Stelle, die `delta` Sekunden von `time` entfernt liegt, wenn die `gaps` nicht mitzählen.
    static func move(from time: Double, by delta: Double, gaps: [(start: Double, end: Double)]) -> Double {
        // Überlappende Lücken zusammenfassen, sonst zählte eine in der anderen als Musik dazwischen.
        var merged: [(start: Double, end: Double)] = []
        for gap in gaps.sorted(by: { $0.start < $1.start }) {
            if let last = merged.last, gap.start <= last.end {
                merged[merged.count - 1].end = max(last.end, gap.end)
            } else {
                merged.append(gap)
            }
        }
        var position = time
        var rest = abs(delta)
        if delta < 0 {
            for gap in merged.reversed() where gap.start < position {
                let music = max(0, position - gap.end)
                if music >= rest { break }
                rest -= music
                position = gap.start
            }
            return position - rest
        }
        for gap in merged where gap.end > position {
            let music = max(0, gap.start - position)
            if music > rest { break }
            rest -= music
            position = gap.end
        }
        return position + rest
    }
}
