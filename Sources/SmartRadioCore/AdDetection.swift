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

    public func isAdTitle(_ title: String) -> Bool {
        exactAdTitles.contains(title.trimmingCharacters(in: .whitespacesAndNewlines)) || classifier.isAd(title)
    }

    public init(profile: StationProfile) {
        classifier = TitleClassifier(patterns: profile.adTitlePatterns, emptyTitleIsAd: profile.emptyTitleIsAd)
        minDuration = profile.minAdDuration
        maxDuration = profile.maxAdDuration
        startPadding = profile.startPadding
        endPadding = profile.endPadding
    }

    private var openIndex: Int? { segments.lastIndex(where: { $0.end == nil }) }

    public mutating func titleChanged(_ title: String, at time: Double) -> [TrackerChange] {
        if isAdTitle(title) {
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
            return [.discarded(s, reason: "kürzer als \(Int(minDuration)) s")]
        }
        segments[i].end = time + endPadding
        return [.closed(segments[i])]
    }

    /// Beendet den offenen Block von außen (z. B. weil Shazam Musik erkennt, der Sender aber den
    /// Titel nach einem Pre-Roll nicht zurücksetzt). Bis zum nächsten Nicht-Werbetitel kein neuer Block.
    public mutating func forceClose(at time: Double) -> [TrackerChange] {
        guard let i = openIndex else { return [] }
        suppressed = true
        if time - segments[i].detectedAt < minDuration {
            let s = segments.remove(at: i)
            return [.discarded(s, reason: "Musik erkannt")]
        }
        segments[i].end = time
        return [.closed(segments[i])]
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
    }
}

public enum PlaybackDecision: Equatable, Sendable {
    case play
    case mute
    case jump(to: Double)
}

public enum SkipPolicy {
    /// - Überspringen: Ist das Ende des Blocks bereits gepuffert, direkt dorthin springen,
    ///   sonst stumm warten, bis das Ende eintrifft (dann Sprung).
    /// - Stumm: im Block stummschalten.
    public static func decide(time: Double, segments: [AdSegment], liveTime: Double,
                              mode: SkipMode, safetyMargin: Double = 1.5) -> PlaybackDecision {
        guard mode != .off, let segment = segments.first(where: { $0.contains(time) }) else { return .play }
        if mode == .skip, let end = segment.end, end <= liveTime - safetyMargin {
            return .jump(to: end)
        }
        return .mute
    }
}
