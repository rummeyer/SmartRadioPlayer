import Foundation

public enum SkipMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case off, mute, skip

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .off: "Spielen"   // alles spielen, auch Werbung und Moderation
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
    /// Streamzeit, zu der der Titelwechsel tatsächlich erkannt wurde (ohne Padding).
    public let detectedAt: Double

    public init(id: Int, start: Double, end: Double?, detectedAt: Double) {
        self.id = id
        self.start = start
        self.end = end
        self.detectedAt = detectedAt
    }

    public func contains(_ time: Double) -> Bool {
        time >= start && (end.map { time < $0 } ?? true)
    }

    public func duration(liveTime: Double) -> Double {
        (end ?? liveTime) - start
    }
}

public enum TrackerChange: Equatable, Sendable {
    case opened(AdSegment)
    case closed(AdSegment)
}

/// Sammelt die Abschnitte ohne Musik (Start/Ende in Streamzeit).
public struct AdSegmentTracker {
    /// Länger bleibt ein offener Abschnitt nicht stumm (Wortsendung).
    static let maxDuration = 480.0
    public private(set) var segments: [AdSegment] = []
    /// Exakte Titel, die als Werbung gelten (z. B. der `icy-name` des Streams).
    public var exactAdTitles: Set<String> = []
    private var nextID = 1
    /// Bis hierhin ist der offene Abschnitt am Klang geprüft.
    private var openUntil = 0.0
    /// Eindeutige Sprache: Auch ein von Shazam erkannter Song (Musikbett einer Werbung) macht sie nicht zu Musik.
    private var certain: [ClosedRange<Double>] = []
    /// Alles, was am Klang als „keine Musik“ erkannt wurde. Ein errechneter Songanfang kann zu früh liegen:
    /// Werden Abschnitte danach gekürzt, bleibt die Sprache trotzdem draußen (`restoreDetected`).
    private var detected: [ClosedRange<Double>] = []
    /// Bereiche, in denen Shazam einen Song gehört hat.
    private var confirmedMusic: [ClosedRange<Double>] = []
    /// Zuletzt am Klang erkannter Abschnitt (für `extendDetected`).
    private var lastDetectedID: Int?

    /// Markennamen des Senders (z. B. „Klassik Radio“, „SWR3“). Ein Titel, der die Marke nennt, ist kein Songname.
    public var brandNames: Set<String> = []
    /// Ob der Sender schon echte Titel geschickt hat – erst dann gilt ein leerer Titel als „keine Musik“
    /// (sonst würde ein Sender ganz ohne Metadaten durchgehend stummgeschaltet).
    public private(set) var hasSeenSongTitle = false

    /// Kein Songname. Übersprungen wird deswegen nichts, siehe `titleChanged`.
    public func isAdTitle(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if exactAdTitles.contains(t) { return true }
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
    /// Werbung, Nachrichten, Verkehr, Wetter.
    static let generalNonMusic: [NSRegularExpression] = [
        #"^\s*\*"#, #"(?i)\b(jingles?|werbung)\b"#, #"(?i)^(commercials?|advertisement)$"#,
        #"(?i)^(nachrichten|news|verkehr|wetter|traffic|weather)\b"#,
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
        if let brand = Self.brand(from: profile.name) { brandNames.insert(brand) }
    }

    private var openIndex: Int? { segments.lastIndex(where: { $0.end == nil }) }

    /// Ein Titel sagt nur, wie ein Song heißt. Ob gerade Musik läuft, entscheidet allein der Klang: Der Sendername steht
    /// oft auch über Musik (gemessen: die ersten 20 s jeder Verbindung), und Werbung läuft auch unter Songtiteln.
    public mutating func titleChanged(_ title: String) {
        if !isAdTitle(title) { hasSeenSongTitle = true }
    }

    /// Fügt einen am Klang erkannten, abgeschlossenen Abschnitt ohne Musik hinzu (z. B. Moderation).
    /// Liegt er komplett in einem bekannten Abschnitt, passiert nichts.
    /// `titleChanges`: Zeiten der schon bekannten Titelwechsel, siehe `titleGap`.
    /// Beginnt er wie ein schon erkannter, wächst dieser nur: Lange Sprache wird gemeldet, während sie noch läuft.
    /// `ongoing`: Sie geht noch weiter; der Abschnitt bleibt offen (stumm), bis das Ende bekannt ist.
    /// `certain`: eindeutig Sprache, auch wenn Shazam darunter Musik erkennt.
    /// `songs`: Anfänge der schon bekannten Songs, siehe `bridgeBreak`.
    public mutating func addDetected(start: Double, end: Double, titleChanges: [Double] = [], songs: [Double] = [],
                                     ongoing: Bool = false, certain isCertain: Bool = false) -> [TrackerChange] {
        let range = start...max(start, end)
        defer { bridgeBreak(before: range, songs: songs) }
        if isCertain {
            certain.removeAll { $0.lowerBound == start && $0.upperBound <= end }
            certain.append(range)
            confirmedMusic = confirmedMusic.flatMap { Self.subtract([range], from: $0) }
            // Vorher galt der Anfang noch als Musik, der offene Abschnitt begann also später. Der neue deckt ihn ab;
            // bliebe er stehen, schlösse ihn niemand mehr, und alles danach wäre stumm.
            segments.removeAll { $0.end == nil && $0.start > start && $0.start <= end }
        }
        return Self.subtract(confirmedMusic, from: range).flatMap {
            // Endlos lange nicht stumm bleiben (Wortsendung): Dann gilt nur, was schon geprüft ist.
            addSpeech(start: $0.lowerBound, end: $0.upperBound, titleChanges: titleChanges,
                      ongoing: ongoing && $0.upperBound == range.upperBound && end - start < Self.maxDuration)
        }
    }

    /// Beim Nachprüfen gefunden, also weit hinter Live. Überschneidet es sich mit einem bekannten Abschnitt, wächst dieser:
    /// Zweimal dieselbe Stelle zählt nicht doppelt.
    public mutating func addRechecked(start: Double, end: Double, titleChanges: [Double] = [], songs: [Double] = [],
                                      certain isCertain: Bool = false) -> [TrackerChange] {
        // Der jüngste Abschnitt am Live-Ende kann noch wachsen.
        let last = lastDetectedID
        defer { lastDetectedID = last }
        guard let i = segments.firstIndex(where: { $0.start < end && ($0.end ?? .infinity) > start }) else {
            return addDetected(start: start, end: end, titleChanges: titleChanges, songs: songs, certain: isCertain)
        }
        guard let known = segments[i].end else { return [] }
        if isCertain {
            certain.append(start...end)
            confirmedMusic = confirmedMusic.flatMap { Self.subtract([start...end], from: $0) }
        }
        for rest in Self.subtract(confirmedMusic, from: start...end) where rest.lowerBound < known && rest.upperBound > segments[i].start {
            detected.append(rest)
            segments[i].start = min(segments[i].start, rest.lowerBound)
            segments[i].end = max(segments[i].end ?? known, rest.upperBound)
        }
        return []
    }

    /// Das eigene Netz hielt `own` für Sprache, nach Apple ist es nur `talk` (`nil`: nichts davon). Nur Grenzen, die noch genau
    /// so stehen, ändern sich: Alle anderen haben inzwischen Shazam oder ein Titelwechsel gesetzt.
    public mutating func correct(_ own: ClosedRange<Double>, to talk: ClosedRange<Double>?) {
        detected.removeAll { $0 == own }
        certain.removeAll { $0 == own }
        guard let talk else {
            segments.removeAll { $0.start == own.lowerBound && $0.end == own.upperBound }
            return
        }
        detected.append(talk)
        for i in segments.indices {
            if segments[i].start == own.lowerBound { segments[i].start = talk.lowerBound }
            if segments[i].end == own.upperBound { segments[i].end = talk.upperBound }
        }
        // Hatte Shazam die andere Grenze schon verschoben, bleibt davon nichts übrig.
        segments.removeAll { ($0.end ?? .infinity) <= $0.start }
    }

    /// Hier lief nachweislich ein Song (Shazam hat ihn davor und danach an passender Stelle gehört): Was dort nach
    /// Sprache klang, war Gesang. Song und „keine Musik“ überschneiden sich nie.
    public mutating func musicHeard(from start: Double, to end: Double) {
        guard end > start else { return }
        for part in Self.subtract(certain, from: start...end) { confirmMusic(from: part.lowerBound, to: part.upperBound) }
    }

    private mutating func confirmMusic(from start: Double, to end: Double) {
        if let last = confirmedMusic.last, start <= last.upperBound + 0.5, end >= last.lowerBound {
            confirmedMusic[confirmedMusic.count - 1] = min(start, last.lowerBound)...max(end, last.upperBound)
        } else {
            confirmedMusic.append(start...end)
        }
        detected = detected.flatMap { Self.subtract(confirmedMusic, from: $0) }
        segments = segments.flatMap { segment -> [AdSegment] in
            // Beim offenen Abschnitt zählt nur, was schon geprüft ist.
            let end = segment.end ?? max(openUntil, segment.start)
            if segment.end == nil, !confirmedMusic.contains(where: { $0.lowerBound < end && $0.upperBound > segment.start }) {
                return [segment]
            }
            return Self.subtract(confirmedMusic, from: segment.start...end).enumerated().map { i, rest in
                if i > 0 { nextID += 1 }
                return AdSegment(id: i == 0 ? segment.id : nextID - 1, start: rest.lowerBound, end: rest.upperBound, detectedAt: rest.lowerBound)
            }
        }
    }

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

    /// Kürzer ist kein Song: Musik zwischen zwei Sprachabschnitten ist dann ein Werbespot ohne Text oder ein Jingle
    /// (gemessen: 27 s Klavier und Gesang mitten im Werbeblock).
    static let shortestSong = 40.0

    /// Der Block läuft vom vorigen Sprachabschnitt bis zu diesem durch, sofern dazwischen weder Shazam einen Song
    /// gehört hat noch einer beginnt. Beide müssen lang genug sein, um selbst zu zählen.
    private mutating func bridgeBreak(before range: ClosedRange<Double>, songs: [Double]) {
        guard range.upperBound - range.lowerBound >= 9,
              segments.contains(where: { $0.start == range.lowerBound }),
              let i = segments.lastIndex(where: { ($0.end ?? .infinity) < range.lowerBound }),
              let end = segments[i].end, end - segments[i].start >= 9, range.lowerBound - end <= Self.shortestSong else { return }
        let gap = end...range.lowerBound
        guard !confirmedMusic.contains(where: { $0.lowerBound < gap.upperBound && $0.upperBound > gap.lowerBound }),
              !songs.contains(where: { $0 >= gap.lowerBound - 1 && $0 < gap.upperBound }) else { return }
        segments[i].end = gap.upperBound
        detected.append(gap)
    }

    private mutating func addSpeech(start: Double, end detectedEnd: Double, titleChanges: [Double], ongoing: Bool) -> [TrackerChange] {
        let end = ongoing ? detectedEnd : titleChanges.first { $0 > detectedEnd && $0 <= detectedEnd + Self.titleGap } ?? detectedEnd
        guard end > start else { return [] }
        detected.removeAll { $0.lowerBound == start && $0.upperBound <= detectedEnd }
        detected.append(start...max(start, detectedEnd))
        if ongoing { openUntil = detectedEnd }
        // Der eigene offene Abschnitt zählt auch, wenn inzwischen ein anderer dazukam (z. B. die Lücke zwischen
        // zwei Songs, die eine Sekunde früher beginnt): Sonst bliebe er offen und alles danach stumm.
        if let i = segments.firstIndex(where: { $0.start == start && ($0.id == lastDetectedID || $0.end == nil) }) {
            let wasOpen = segments[i].end == nil
            segments[i].end = ongoing ? nil : max(segments[i].end ?? end, end)
            return wasOpen && !ongoing ? [.closed(segments[i])] : []
        }
        guard !segments.contains(where: { $0.start <= start && ($0.end ?? .infinity) >= end }) else { return [] }
        let segment = AdSegment(id: nextID, start: start, end: ongoing ? nil : end, detectedAt: start)
        lastDetectedID = segment.id
        nextID += 1
        segments.append(segment)
        segments.sort { $0.start < $1.start }
        return [ongoing ? .opened(segment) : .closed(segment)]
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
        }
        extendDetected(to: start)
        restoreDetected()
    }

    /// Erkannte Sprache, die kein Abschnitt mehr abdeckt, wieder eintragen.
    private mutating func restoreDetected() {
        for range in detected where !segments.contains(where: {
            $0.start <= range.lowerBound && ($0.end ?? .infinity) >= range.upperBound
        }) {
            segments.append(AdSegment(id: nextID, start: range.lowerBound, end: range.upperBound, detectedAt: range.lowerBound))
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

    /// Beendet den offenen Abschnitt, weil Shazam dort Musik ohne Sprache erkannt hat.
    public mutating func forceClose(at time: Double) -> [TrackerChange] {
        guard let i = openIndex else { return [] }
        segments[i].end = max(time, segments[i].start)
        let closed = segments[i]
        restoreDetected()
        return [.closed(closed)]
    }

    public mutating func prune(before time: Double) {
        segments.removeAll { ($0.end ?? .infinity) < time }
        detected.removeAll { $0.upperBound < time }
        confirmedMusic.removeAll { $0.upperBound < time }
        certain.removeAll { $0.upperBound < time }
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
    /// Mindestabstand des Sprungziels zum Live-Ende.
    static let safetyMargin = 1.5

    /// - Überspringen: Ist das Ende des Blocks bereits gepuffert, direkt dorthin springen,
    ///   sonst stumm warten, bis das Ende eintrifft (dann Sprung).
    /// - Stumm: im Block stummschalten.
    public static func decide(time: Double, segments: [AdSegment], liveTime: Double,
                              mode: SkipMode, margin: CutMargin = CutMargin()) -> PlaybackDecision {
        guard mode != .off, let segment = segments.first(where: {
            time >= $0.start - margin.songEnd && time < ($0.end ?? .infinity) + margin.songStart
        }) else { return .play }
        if mode == .skip, let end = segment.end.map({ $0 + margin.songStart }), end <= liveTime - safetyMargin {
            return .jump(to: end)
        }
        return .mute
    }

    /// Fasst überlappende Lücken zusammen, sonst zählte eine in der anderen als Musik dazwischen.
    static func merge(_ gaps: [(start: Double, end: Double)]) -> [(start: Double, end: Double)] {
        gaps.sorted { $0.start < $1.start }.reduce(into: []) { merged, gap in
            if let last = merged.last, gap.start <= last.end {
                merged[merged.count - 1].end = max(last.end, gap.end)
            } else {
                merged.append(gap)
            }
        }
    }

    /// Stelle, die `delta` Sekunden von `time` entfernt liegt, wenn die `gaps` nicht mitzählen.
    static func move(from time: Double, by delta: Double, gaps: [(start: Double, end: Double)]) -> Double {
        let merged = merge(gaps)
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
