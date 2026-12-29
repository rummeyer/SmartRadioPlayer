import Foundation

public enum EngineEvent: Sendable {
    case title(String, streamTime: Double)
    /// Der Sender nennt als Titel nur seinen eigenen Namen (`icy-name`).
    case station(String, streamTime: Double)
    case segment(TrackerChange)
    case skipped(from: Double, to: Double, title: String)
    case note(String, streamTime: Double)

    public var kind: String {
        switch self {
        case .note: "INFO"
        case .title: "TITEL"
        case .station: "SENDER"
        case .segment(.opened): "WERBUNG_START"
        case .segment(.closed): "WERBUNG_ENDE"
        case .skipped: "SPRUNG"
        }
    }

    public var streamTime: Double {
        switch self {
        case .note(_, let t): t
        case .title(_, let t), .station(_, let t): t
        case .segment(.opened(let s)): s.detectedAt
        case .segment(.closed(let s)): s.end ?? s.detectedAt
        case .skipped(let from, _, _): from
        }
    }

    public var detail: String {
        switch self {
        case .note(let text, _):
            text
        case .title(let title, _), .station(let title, _):
            title
        case .segment(.opened(let s)):
            "#\(s.id) Sprache"
        case .segment(.closed(let s)):
            "#\(s.id) Dauer \(formatDuration(s.duration(liveTime: s.end ?? s.start)))"
        case .skipped(let from, let to, let title):
            "\(formatDuration(to - from)) übersprungen, weiter mit: \(title.isEmpty ? "?" : title)"
        }
    }
}

public struct LoggedEvent: Identifiable, Sendable {
    public let id = UUID()
    public let date: Date
    public let event: EngineEvent

    public init(date: Date, event: EngineEvent) {
        self.date = date
        self.event = event
    }
}

/// Ein Titelwechsel im Puffer, wie ihn die Oberfläche braucht.
public struct TitleInfo: Hashable, Identifiable, Sendable {
    public let time: Double
    public let title: String
    public let isAd: Bool
    /// Am Klang erkannt statt vom Sender gemeldet.
    public var recognized = false
    /// Wann der Sender den Titel gemeldet hat; `time` kann davor liegen (tatsächlicher Songanfang).
    public var announced = 0.0
    public var located = false
    public var postponed = false
    public var id: Double { time }
}

/// Ein Titel, der nur wenige Sekunden gilt (etwa ein falscher Shazam-Treffer zwischen zwei Teilen einer Filmsuite),
/// ist kein Song: Er kommt nicht in den Verlauf, und sein Bereich wird übersprungen.
public enum ShortPiece {
    public static let minimum = 5.0

    /// Der erste solche Titel mit dem Ende seines Bereichs. Der erste Titel im Puffer bleibt immer
    /// (davor fehlt der Anfang), ebenso der jüngste (er läuft noch) und Werbetitel.
    /// Zeigt der Sender danach seinen Namen, kann der Titel gleich wiederkommen (`TimeShiftBuffer.resumeTitle`):
    /// Bis `liveTime` so weit ist, bleibt er stehen.
    public static func first(in events: [TitleInfo], liveTime: Double = .infinity) -> (event: TitleInfo, end: Double)? {
        for (i, event) in events.enumerated() where i > 0 && i + 1 < events.count && !event.isAd {
            let end = events[i + 1].time
            if events[i + 1].isAd, liveTime - end <= TimeShiftEngine.interludeLimit { continue }
            if end - event.time < minimum { return (event, end) }
        }
        return nil
    }
}

public struct EngineSnapshot: Equatable, Sendable {
    public var titleEvents: [TitleInfo] = []
    public var liveTime = 0.0
    public var oldestTime = 0.0
    public var capacity = 0.0
    public var playTime: Double?
    public var isMuted = false
    /// Die Wiedergabe steht vor einem Abschnitt, dessen Ende noch nicht gepuffert ist; siehe `Wait`.
    public var isWaiting = false
    public var segments: [AdSegment] = []
    /// Übersprungene Abschnitte ohne Musik; jeder zählt einmal, auch wenn man zurückspult und ihn erneut überspringt.
    public var skippedCount = 0
    public var skippedSeconds = 0.0
    /// Alle Sprünge der Wiedergabe über solche Abschnitte, auch wiederholte.
    public var jumps = 0
    /// Was im Puffer übersprungen wird, ob schon gehört oder nicht, ältestes zuerst. Abschnitte, die sich
    /// überlappen oder aneinandergrenzen, sind eine Pause des Senders und zählen einmal.
    public var skips: [ClosedRange<Double>] {
        var merged: [ClosedRange<Double>] = []
        for s in segments.sorted(by: { $0.start < $1.start }) {
            let end = s.end ?? liveTime
            guard end > s.start else { continue }
            if let last = merged.last, s.start <= last.upperBound + 1 {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, end)
            } else {
                merged.append(s.start...end)
            }
        }
        return merged
    }
    public var skipsDuration: Double { skips.reduce(0) { $0 + $1.upperBound - $1.lowerBound } }

    public init() {}

    /// Abstand der Wiedergabe zum Live-Ende.
    public var delay: Double? { playTime.map { liveTime - $0 } }
    public var bufferedDuration: Double { liveTime - oldestTime }

    /// Abstand zu Live; vor dem Start der, mit dem die Wiedergabe jetzt begänne (`startDelay`, begrenzt durch das Gepufferte).
    public func delay(startDelay: Double) -> Double { delay ?? min(startDelay, bufferedDuration) }

    /// Volle Sekunden für die Anzeige. Wachsen beide (angehalten oder beim Auffüllen), springen sie im selben Moment um:
    /// Der Abstand ergibt sich aus dem Gepufferten.
    /// Ein voller Puffer bleibt bei seiner Größe stehen: Das Älteste fällt in Blöcken weg, dazwischen ist er kurz etwas länger.
    public var shownBuffered: Double { min(bufferedDuration + 0.001, capacity).rounded(.down) }
    public func shownDelay(startDelay: Double) -> Double {
        // Etwas Luft gegen Rundungsfehler, sonst wackelte ein glatter Abstand um eine Sekunde.
        let buffered = (bufferedDuration + 0.001).rounded(.down)
        return min(max(0, buffered - (bufferedDuration - delay(startDelay: startDelay) + 0.001).rounded(.down)), shownBuffered)
    }

    /// Bezugspunkt für "was gerade läuft": Wiedergabeposition, sonst Live.
    public var referenceTime: Double { playTime ?? liveTime }

    public var currentTitle: TitleInfo? {
        let t = referenceTime
        return titleEvents.last(where: { $0.time <= t })
    }
}

/// Ein Schnitt; `fade`: Dauer des Übergangs.
private struct Cut {
    let start, end, fade: Double
}

/// Ein Übergang mit Überlappung: Ab `to` läuft der nächste Song, darunter `length` Sekunden lang der vorige ab `from`.
private struct Crossing {
    let from, to, length: Double
}

/// Beim Überspringen kommt eine Pause des Senders, deren Ende noch nicht gepuffert ist: Die Wiedergabe bleibt stehen,
/// bis dahinter genug Musik liegt. So lange liefert die Engine Stille; ohne laufenden Ton hielte iOS die App im
/// Hintergrund an, und sie ginge nie von selbst weiter.
/// Auch vor dem ersten Start, siehe `beginInitialWait`: Dann gibt es noch keine Wiedergabestelle.
private struct Wait {
    /// Hier steht die Wiedergabe (Streamzeit).
    var start: Double
    /// Gelieferte Stille, die der Player noch zurückgeben kann.
    var silence = 0.0
    /// Mit Piepton beginnt sie damit, und alle `BufferTone.interval` Sekunden kommt er wieder. Gibt der Player davon etwas
    /// zurück, kommt es noch einmal: Nach jedem Neuansetzen verwirft er meist die erste halbe Sekunde.
    var tone: [AudioFrame] = []
    /// Weiter, auch wenn der Vorlauf noch nicht reicht.
    var isCutShort = false
    /// Hier ging es weiter; nil, solange sie steht.
    var end: Double?
    /// Der Puffer ist leer gespielt, weil nichts mehr ankommt. Sobald wieder etwas da ist, geht es weiter.
    var isStarved = false
}

/// Herzstück: nimmt Frames und Titel vom Stream entgegen, verwaltet den Wiedergabecursor
/// und liefert dem Player die nächsten Frames – mit übersprungener oder stummgeschalteter Werbung.
/// Thread-sicher: Netzwerk-, Audio- und UI-Thread greifen gleichzeitig zu.
public final class TimeShiftEngine: @unchecked Sendable {
    public let profile: StationProfile
    private let lock = NSLock()
    private var buffer: TimeShiftBuffer
    private var tracker: AdSegmentTracker
    /// Schon geprüfte Titel: `snapshot` fragt viermal je Sekunde nach allen im Puffer.
    private var adTitles: [String: Bool] = [:]
    private var cursor: Int?
    private var muted = false
    private var modeValue: SkipMode
    private var wait: Wait?
    private var waitTargetValue = 60.0
    private var waitSoundValue = BufferSound.off
    private var refillsValue = false
    /// Ab dieser Streamzeit darf aufgefüllt werden: nicht gleich nach dem Start, einem Sprung oder „Abspielen“.
    private var refillsFrom = 0.0
    private var cutMarginValue = CutMargin()
    private var fadeValue = 0.0
    private var overlapsValue = false
    private var crossings: [Crossing] = []
    private var blockedValue: [BlockedSong] = []
    private var announcedBlocks: Set<Double> = []
    private var gains: [SongGain] = []
    private var usualGain: Float = 1
    private var skippedCount = 0
    private var skippedSeconds = 0.0
    private var skippedRanges: [ClosedRange<Double>] = []
    private var jumps = 0
    private var pendingEvents: [LoggedEvent] = []

    /// `maxBuffer`: So viele Sekunden hält der Puffer (2 h: gemessen ≈ 200 MB RAM bei 128 kbit/s, 255 bei 192, 450 bei 320).
    public init(profile: StationProfile, mode: SkipMode = .skip, maxBuffer: TimeInterval = 7200) {
        self.profile = profile
        self.modeValue = mode
        buffer = TimeShiftBuffer(capacity: maxBuffer)
        tracker = AdSegmentTracker(profile: profile)
    }

    /// Wirkt sofort. Liegt die Wiedergabe weiter zurück, als der kleinere Puffer reicht, rückt sie an dessen Anfang.
    public func setMaxBuffer(_ seconds: TimeInterval) {
        lock.withLock {
            buffer.setCapacity(seconds)
            tracker.prune(before: buffer.oldestTime)
            if let c = cursor, c < buffer.baseIndex { cursor = buffer.baseIndex }
        }
    }

    public var mode: SkipMode {
        get { lock.withLock { modeValue } }
        set { lock.withLock { modeValue = newValue } }
    }

    /// Bei einer übersprungenen Pause den Vorlauf auffüllen, wenn dahinter weniger als die Hälfte bleibt.
    /// Aus, solange nichts nachkommt.
    public var refillsAtBreaks: Bool {
        get { lock.withLock { refillsValue } }
        set { lock.withLock { refillsValue = newValue } }
    }

    /// Was zu hören ist, solange die Wiedergabe steht, um nachzupuffern. Sound nur mit `overlaps`, sonst der Piepton.
    public var waitSound: BufferSound {
        get { lock.withLock { waitSoundValue } }
        set { lock.withLock { waitSoundValue = newValue } }
    }

    /// So viel Musik muss nach einer Pause gepuffert sein, bevor es weitergeht (siehe `Wait`).
    public var waitTarget: Double {
        get { lock.withLock { waitTargetValue } }
        set { lock.withLock { waitTargetValue = newValue } }
    }

    /// Sicherheitsabstand vor und nach jedem Abschnitt ohne Musik (Sekunden); wirkt auch auf schon erkannte.
    public var cutMargin: CutMargin {
        get { lock.withLock { cutMarginValue } }
        set { lock.withLock { cutMarginValue = newValue } }
    }

    /// So viele Sekunden dauert der Übergang an jedem Schnitt; 0 schneidet hart. Mit `overlaps` überlappen sich die
    /// Songs, sonst (und wenn der nächste noch nicht gepuffert ist) wird aus- und danach wieder eingeblendet.
    /// Wechselt der Sender selbst von Song zu Song, bleibt der Ton, wie er ist.
    public var fade: Double {
        get { lock.withLock { fadeValue } }
        set { lock.withLock { fadeValue = newValue } }
    }

    /// Kann die Ausgabe zwei Songs mischen (`AudioFrame.underneath`)?
    public var overlaps: Bool {
        get { lock.withLock { overlapsValue } }
        set { lock.withLock { overlapsValue = newValue } }
    }

    /// Songs, die nie wieder laufen sollen. Übersprungen wird, sobald ihr Ende gepuffert ist.
    public var blockedSongs: [BlockedSong] {
        get { lock.withLock { blockedValue } }
        set { lock.withLock { blockedValue = newValue } }
    }

    /// Lautstärke je Song; `usual` gilt überall sonst.
    public func setGains(_ songs: [SongGain], usual: Float) {
        lock.withLock {
            gains = songs
            usualGain = usual
        }
    }

    public var format: AudioFrameHeader? { lock.withLock { buffer.format } }
    public var isPlaybackActive: Bool { lock.withLock { cursor != nil } }

    // MARK: Eingang (Netzwerk-Thread)

    public func ingest(frames: [AudioFrame]) {
        guard !frames.isEmpty else { return }
        lock.withLock {
            for frame in frames { buffer.append(frame) }
            tracker.prune(before: buffer.oldestTime)
            if let c = cursor, c < buffer.baseIndex { cursor = buffer.baseIndex }
        }
    }

    public func ingest(title: String) {
        lock.withLock {
            let t = buffer.liveTime
            if !buffer.resumeTitle(title, within: Self.interludeLimit, isInterlude: isAd) { buffer.addTitle(title) }
            tracker.extendDetected(to: t)
            tracker.titleChanged(title)
            emit([stationNames.contains(title.trimmingCharacters(in: .whitespacesAndNewlines))
                  ? .station(title, streamTime: t) : .title(title, streamTime: t)])
        }
    }

    /// Namen, unter denen sich der Sender meldet: Kommt einer als Titel, steht im Protokoll „Sender“.
    private var stationNames: Set<String> = []

    /// Exakter Titel, der kein Songname ist (z. B. `icy-name`).
    public func addExactAdTitle(_ title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        lock.withLock {
            _ = tracker.exactAdTitles.insert(t)
            stationNames.insert(t)
            adTitles.removeAll()
            if let brand = AdSegmentTracker.brand(from: t) { tracker.brandNames.insert(brand) }
        }
    }

    /// Musik erkannt, obwohl der Sender keinen Titel oder noch seinen Werbetitel zeigt: beendet den laufenden Werbeblock bei `time`
    /// und trägt den Song dort als Titel ein. Ergebnis: Streamzeit des neuen Titels;
    /// `nil`, wenn dort inzwischen ein richtiger Titel steht – außer mit `newSong`: Dann ist sicher, dass
    /// der Titel des Senders zum vorigen Song gehört.
    public func musicRecognized(_ title: String, at time: Double, newSong: Bool = false) -> Double? {
        lock.withLock { () -> Double? in
            var start = time
            if let current = buffer.titles.last(where: { $0.time <= time }) ?? buffer.titles.first {
                guard newSong || isAd(current) || (current.recognized && current.title != title) else { return nil }
                // Genau auf dem Werbetitel läge der neue Titel vor oder hinter ihm, je nach Suche.
                start = max(time, current.time + 0.01)
                if let next = buffer.titles.first(where: { $0.time > current.time }), next.time <= start { return nil }
            }
            if tracker.segments.contains(where: { $0.end == nil && $0.contains(start) }) {
                emit(tracker.forceClose(at: start).map(EngineEvent.segment))
            }
            buffer.insertRecognizedTitle(title, at: start)
            return start
        }
    }

    /// Verlegt einen gemeldeten Titel an den Songanfang. `located`: Dort wurde der Song auch gehört.
    /// Ergebnis: Zeiten der dabei zusammengefassten, am Klang erkannten Titel; `nil`, wenn nichts geändert wurde.
    public func moveTitle(at time: Double, to start: Double, located: Bool, replacing: Bool = false) -> [Double]? {
        lock.withLock { () -> [Double]? in
            guard start >= buffer.oldestTime,
                  let absorbed = buffer.moveTitle(at: time, to: start, located: located, replacing: replacing) else { return nil }
            if located, let announced = buffer.titles.first(where: { $0.time == start })?.announced {
                // Abschnitte enden an der Meldung, auch wenn der Titel inzwischen schon einmal verlegt wurde.
                tracker.titleMoved(from: announced, to: start)
            }
            return absorbed
        }
    }

    /// Siehe `TimeShiftBuffer.postponeTitle`.
    public func postponeTitle(at time: Double, to start: Double) -> Bool {
        lock.withLock { buffer.postponeTitle(at: time, to: start) }
    }

    public func removeTitle(at time: Double) -> Bool { lock.withLock { buffer.removeTitle(at: time) } }

    /// So lange darf eine Einblendung mitten im Song dauern, damit der Titel danach als derselbe Song gilt.
    static let interludeLimit = 30.0

    private func isAd(_ event: TitleEvent) -> Bool {
        guard !event.recognized, !event.title.isEmpty else { return !event.recognized && tracker.isAdTitle(event.title) }
        if let known = adTitles[event.title] { return known }
        let isAd = tracker.isAdTitle(event.title)
        adTitles[event.title] = isAd
        return isAd
    }

    /// Am Klang erkannter Abschnitt ohne Musik (Streamzeiten).
    /// `ongoing`, `certain`: siehe `AdSegmentTracker.addDetected`.
    public func addSpeechSegment(start: Double, end: Double, ongoing: Bool = false, certain: Bool = false) {
        lock.withLock {
            emit(tracker.addDetected(start: start, end: end,
                                     titleChanges: buffer.titles.map(\.time),
                                     songs: buffer.titles.filter { !isAd($0) }.map(\.time), ongoing: ongoing, certain: certain).map(EngineEvent.segment))
        }
    }

    /// Das Ergebnis der Nachprüfung, siehe `SpeechRecheck`.
    public func apply(_ result: SpeechRecheck.Result) {
        lock.withLock {
            let songs = buffer.titles.filter { !isAd($0) }.map(\.time)
            for section in result.talk {
                emit(tracker.addRechecked(start: section.range.lowerBound, end: section.range.upperBound, titleChanges: buffer.titles.map(\.time),
                                          songs: songs, certain: section.isCertain).map(EngineEvent.segment))
            }
            for correction in result.corrections { tracker.correct(correction.own, to: correction.talk) }
        }
    }

    /// Zu kurzer Songteil: genau dieser Bereich gilt als „keine Musik“, ohne bis zum nächsten Titelwechsel zu wachsen.
    public func addNoMusic(start: Double, end: Double) {
        lock.withLock {
            emit(tracker.addDetected(start: start, end: end).map(EngineEvent.segment))
        }
    }

    /// Siehe `AdSegmentTracker.musicHeard`.
    public func musicHeard(from start: Double, to end: Double) { lock.withLock { tracker.musicHeard(from: start, to: end) } }

    /// Siehe `AdSegmentTracker.musicStart`.
    public func musicStart(after time: Double) -> Double { lock.withLock { tracker.musicStart(after: time) } }

    /// Die jüngsten Frames, um das Format des Stroms zu bestimmen.
    public func recentFrames(_ count: Int = 32) -> [AudioFrame] {
        lock.withLock { (max(buffer.baseIndex, buffer.endIndex - count)..<buffer.endIndex).compactMap { buffer.frame(at: $0) } }
    }

    public func note(_ text: String) {
        lock.withLock { emit([.note(text, streamTime: buffer.liveTime)]) }
    }

    /// Kopie der Frames zwischen zwei Streamzeiten (für Shazam), ohne den Cursor zu bewegen.
    public func audio(from start: Double, to end: Double) -> [AudioFrame] {
        lock.withLock { () -> [AudioFrame] in
            let a = buffer.index(atOrAfter: start)
            let b = buffer.index(atOrAfter: end)
            guard a < b else { return [] }
            return (a..<b).compactMap { buffer.frame(at: $0) }
        }
    }

    // MARK: Steuerung (UI)

    public func seek(to time: Double) {
        lock.withLock {
            guard cursor != nil else { return }
            let target = min(max(buffer.oldestTime, time), buffer.liveTime)
            place(at: target)
            // Nicht der Frame, in dem die Stelle liegt: Er beginnt knapp davor, und bis der Player wieder Ton holt, stünde dort der vorige Song.
            cursor = buffer.index(atOrAfter: target)
        }
    }

    /// Setzt die Wiedergabe an eine Stelle, die jemand gewählt hat.
    private func place(at time: Double) {
        wait = nil
        crossings = []
        cursor = buffer.index(containing: time)
        refillsFrom = time + 10
    }

    /// `continuing`: Der Player läuft schon und spielt den Ton beim Puffern; die Musik schließt ohne neues Ansetzen daran an.
    public func startPlayback(delay: TimeInterval, continuing: Bool = false) {
        lock.withLock {
            let initial = cursor == nil && continuing ? wait : nil
            place(at: max(buffer.oldestTime, buffer.liveTime - delay))
            if var initial, let start = cursor.flatMap(buffer.time(at:)) {
                (initial.start, initial.end) = (start, start)
                wait = initial
            }
        }
    }

    /// Vor dem ersten Start: `nextFrames` liefert den Ton beim Puffern, bis `startPlayback` kommt.
    public func beginInitialWait() {
        lock.withLock {
            guard cursor == nil, let last = buffer.frame(at: buffer.endIndex - 1) else { return }
            wait = Wait(start: 0, tone: tone(like: last))
        }
    }

    public func endInitialWait() {
        lock.withLock { if cursor == nil { wait = nil } }
    }

    /// Wie viele Sekunden zu hören wären, begänne die Wiedergabe jetzt `delay` hinter Live.
    /// Beim Überspringen zählen Abschnitte ohne Musik nicht mit.
    public func playableDuration(delay: TimeInterval) -> TimeInterval {
        lock.withLock { playable(from: max(buffer.oldestTime, buffer.liveTime - delay)) }
    }

    /// Ob `delay` hinter Live genug Musik liegt, um zu beginnen. Läuft live gerade eine Pause und ist die Zeit schon
    /// gepuffert, reicht weniger: Mehr wird es erst nach der Pause, und bis dahin wäre die Musik davor vorbei.
    public func canStart(delay: TimeInterval, minimum: TimeInterval) -> Bool {
        lock.withLock {
            let music = playable(from: max(buffer.oldestTime, buffer.liveTime - delay))
            if music >= minimum - 0.1 { return true }
            guard buffer.bufferedDuration >= delay - 0.1 else { return false }
            // Bei kurzem Vorlauf ließe schon eine Ansage darin nie genug übrig.
            return music >= (isBreakAtLive ? Self.shortestStart : min(minimum, delay / 2))
        }
    }

    /// Weniger Musik vor einer Pause lohnt den Anfang nicht.
    static let shortestStart = 10.0

    /// Am Live-Ende läuft gerade keine Musik, und sie würde übersprungen.
    public var isWithoutMusicAtLive: Bool { lock.withLock { isBreakAtLive } }

    private var isBreakAtLive: Bool { gaps(leavingOut: { _ in true }).contains { $0.start <= buffer.liveTime && $0.end > buffer.liveTime } }

    /// Wie viele Sekunden ab der Wiedergabestelle zu hören sind, so weit gepuffert ist.
    public var playableAhead: TimeInterval {
        lock.withLock { cursor.flatMap(buffer.time(at:)).map(playable) ?? 0 }
    }

    private func playable(from start: Double) -> Double {
        let live = buffer.liveTime
        var playable = 0.0
        var position = start
        for gap in gaps(leavingOut: { _ in true }).sorted(by: { $0.start < $1.start }) {
            playable += max(0, min(live, gap.start) - position)
            position = max(position, gap.end)
        }
        return playable + max(0, live - position)
    }

    /// Nicht länger auf den Vorlauf warten: weiter mit der Musik, die schon da ist.
    public func endWait() {
        lock.withLock {
            wait?.isCutShort = true
            if let t = cursor.flatMap(buffer.time(at:)) { refillsFrom = t + 60 }
        }
    }

    /// Nimmt ausgelieferten, aber ungehörten Ton zurück. Dazwischen übersprungene Abschnitte zählen nicht:
    /// Sie wurden nie ausgeliefert.
    public func seek(by delta: TimeInterval) {
        lock.withLock {
            if cursor == nil, let silence = wait?.silence { wait?.silence = max(0, silence + delta) }
            guard let target = target(byDelivered: delta) else { return }
            if let current = wait, let t = cursor.flatMap(buffer.time(at:)) {
                // Zuerst kommt der Ton seit der Pause zurück, dann ihre Stille.
                let silence = max(0, -delta - (current.end.map { t - $0 } ?? 0))
                if silence > current.silence { wait = nil } else { wait?.silence -= silence }
            }
            cursor = buffer.index(containing: target)
        }
    }

    /// Wie `target(by:)` für Ausgeliefertes; Stille aus einer Wartezeit hat keine eigene Stelle im Puffer.
    private func target(byDelivered delta: TimeInterval) -> Double? {
        guard let c = cursor, let t = buffer.time(at: c) else { return nil }
        let isSkipped = { (s: AdSegment) in (s.end ?? .infinity) + self.cutMarginValue.songStart <= self.buffer.liveTime - SkipPolicy.safetyMargin }
        // Beim Überblenden fing der nächste Song schon vor dem Ende des vorigen an.
        let gaps = gaps(leavingOut: isSkipped) + crossings.map { (start: $0.from, end: $0.to) }
        guard let wait, delta < 0 else { return target(by: delta, gaps: gaps) }
        let played = wait.end.map { t - $0 } ?? 0
        if -delta <= played { return target(by: delta, gaps: gaps) }
        let rest = -delta - played - wait.silence
        guard rest > 0 else { return max(buffer.oldestTime, wait.end ?? wait.start) }
        return max(buffer.oldestTime, SkipPolicy.move(from: wait.start, by: -rest, gaps: gaps))
    }

    /// „30 s vor/zurück“: Beim Überspringen zählt nur Musik. Sonst landete ein Sprung in einem Abschnitt ohne Musik
    /// und es ginge gleich wieder an dessen Ende.
    public func skip(by delta: TimeInterval) { move(by: delta) { _ in true } }

    private func move(by delta: TimeInterval, leavingOut isLeftOut: (AdSegment) -> Bool) {
        lock.withLock {
            guard let target = target(by: delta, gaps: gaps(leavingOut: isLeftOut)) else { return }
            place(at: target)
        }
    }

    /// Stelle `seconds` vor dem Cursor, ohne ihn zu bewegen: was zu hören ist, wenn so viel noch ungehört ist.
    public func playTime(before seconds: TimeInterval) -> Double? {
        lock.withLock { target(byDelivered: -seconds) }
    }

    private func target(by delta: TimeInterval, gaps: [(start: Double, end: Double)]) -> Double? {
        guard let c = cursor, let t = buffer.time(at: c) else { return nil }
        return min(max(buffer.oldestTime, SkipPolicy.move(from: t, by: delta, gaps: gaps)), buffer.liveTime)
    }

    /// Was die Wiedergabe auslässt: Abschnitte ohne Musik samt Sicherheitsabstand und gesperrte Songs.
    private func gaps(leavingOut isLeftOut: (AdSegment) -> Bool) -> [(start: Double, end: Double)] {
        (modeValue == .skip ? noMusic(leavingOut: isLeftOut) : []) + blockedValue.filter(canSkip).map { (start: $0.start, end: $0.end) }
    }

    private func noMusic(leavingOut isLeftOut: (AdSegment) -> Bool) -> [(start: Double, end: Double)] {
        tracker.segments.filter(isLeftOut).map {
            (start: $0.start - cutMarginValue.songEnd, end: ($0.end ?? .infinity) + cutMarginValue.songStart)
        }
    }

    /// Alle Stellen, um die herum geblendet wird: was wegfällt und was stumm bleibt. `fade`: wie lange, bei kurzer
    /// Musik zwischen zwei Schnitten höchstens deren halbe Dauer.
    private var cuts: [Cut] {
        guard fadeValue > 0 else { return [] }
        let all = SkipPolicy.merge(gaps(leavingOut: { _ in true }) + (modeValue == .mute ? noMusic(leavingOut: { _ in true }) : []))
        return all.indices.map { i in
            let before = i > 0 ? all[i].start - all[i - 1].end : .infinity
            let after = i + 1 < all.count ? all[i + 1].start - all[i].end : .infinity
            return Cut(start: all[i].start, end: all[i].end, fade: min(fadeValue, before / 2, after / 2))
        }
    }

    /// Anteil der Lautstärke in der Mitte eines Frames: fällt auf einen Schnitt zu ab und steigt danach wieder an.
    private func fadeLevel(at middle: Double, cuts: [Cut]) -> Float {
        cuts.reduce(1) { level, cut in
            let distance = middle < cut.start ? cut.start - middle : middle > cut.end ? middle - cut.end : 0
            return min(level, Float(distance / cut.fade))
        }
    }

    /// Der Übergang, der bei `time` beginnt, wenn der nächste Song schon weit genug gepuffert ist und nicht erst
    /// aufgefüllt werden soll. Wer mitten in die letzten Sekunden springt, hört sie wie gewohnt ausgeblendet.
    private func crossing(at time: Double, cuts: [Cut]) -> Crossing? {
        guard overlapsValue, modeValue != .mute,
              let cut = cuts.first(where: { time >= $0.start - $0.fade && time < min($0.start, $0.start - $0.fade + 0.1) }),
              cut.fade >= 0.5, cut.end + cut.fade <= buffer.liveTime - SkipPolicy.safetyMargin, !needsRefill(at: time),
              let to = buffer.time(at: buffer.index(atOrAfter: cut.end)) else { return nil }
        return Crossing(from: time, to: to, length: cut.start - time)
    }

    /// Der nächste Song beginnt, der vorige klingt darunter aus.
    private func begin(_ crossing: Crossing) {
        crossings = crossings.filter { $0.to != crossing.to }.suffix(4) + [crossing]
        let end = crossing.from + crossing.length
        if modeValue == .skip {
            for gap in noMusic(leavingOut: { _ in true }) where gap.end > end && gap.start < crossing.to { countSkip(from: gap.start, to: gap.end) }
        }
        for song in blockedValue where song.end > end && song.start < crossing.to { noteBlocked(song, at: song.start) }
    }

    /// Mischt den Frame bei `time` mit dem Ende des vorigen Songs; beide zusammen bleiben gleich laut.
    private func mix(_ frame: inout AudioFrame, at time: Double, _ crossing: Crossing) {
        let position = (time - crossing.to + frame.duration / 2) / crossing.length * .pi / 2
        frame.gain *= Float(sin(position))
        let earlier = crossing.from + time - crossing.to
        guard var last = buffer.frame(at: buffer.index(containing: earlier + frame.duration / 2)) else { return }
        last.gain = gain(at: earlier) * Float(cos(position))
        frame.underneath = [last]
    }

    private func gain(at time: Double) -> Float { gains.first { time >= $0.start && time < $0.end }?.gain ?? usualGain }

    private func noteBlocked(_ song: BlockedSong, at time: Double) {
        jumps += 1
        if announcedBlocks.insert(song.end).inserted {
            emit([.note(String(localized: "Gefällt mir nicht: \(song.title) übersprungen"), streamTime: time)])
        }
    }

    private func canSkip(_ song: BlockedSong) -> Bool { song.end <= buffer.liveTime - SkipPolicy.safetyMargin }

    public func goLive(margin: TimeInterval = 2) {
        lock.withLock {
            guard cursor != nil else { return }
            place(at: max(buffer.oldestTime, buffer.liveTime - margin))
        }
    }

    // MARK: Ausgang (Audio-Thread)

    /// Stille, wenn der Puffer leer gespielt ist: Bekäme der Player gar nichts mehr, hielte iOS die App im Hintergrund an,
    /// und das Radio bliebe stumm, auch wenn das Netz zurückkommt. Die Wiedergabestelle bleibt, wo sie ist.
    public func silenceAtLiveEnd(seconds: Double) -> [AudioFrame] {
        lock.withLock {
            guard let c = cursor, c >= buffer.endIndex, let last = buffer.frame(at: buffer.endIndex - 1), last.duration > 0 else { return [] }
            if wait?.isStarved != true || wait?.end != nil {
                wait = Wait(start: buffer.liveTime)
                wait?.isStarved = true
            }
            let count = Int((seconds / last.duration).rounded(.up))
            wait?.silence += Double(count) * last.duration
            return Array(repeating: last.silenced(), count: count)
        }
    }

    public func nextFrames(maxBytes: Int, maxPackets: Int) -> [AudioFrame] {
        lock.withLock { () -> [AudioFrame] in
            guard var c = cursor else {
                return buffer.frame(at: buffer.endIndex - 1).map { waitFrames(like: $0, maxBytes: maxBytes, maxPackets: maxPackets) } ?? []
            }
            var out: [AudioFrame] = []
            var bytes = 0
            var tries = 0
            if let current = wait, current.end == nil, !isWaitOver(current, at: c), let frame = buffer.frame(at: c) {
                return waitFrames(like: frame, maxBytes: maxBytes, maxPackets: maxPackets)
            }
            let cuts = self.cuts
            while out.count < maxPackets, var frame = buffer.frame(at: c), let t = buffer.time(at: c) {
                if bytes + frame.data.count > maxBytes { break }
                if tries < 8, let crossing = crossing(at: t, cuts: cuts) {
                    tries += 1
                    begin(crossing)
                    c = buffer.index(atOrAfter: crossing.to)
                    continue
                }
                if let song = blockedValue.first(where: { t >= $0.start && t < $0.end }), canSkip(song), tries < 8 {
                    let next = buffer.index(atOrAfter: song.end)
                    if next > c, next < buffer.endIndex {
                        tries += 1
                        noteBlocked(song, at: t)
                        c = next
                        continue
                    }
                }
                let decision = SkipPolicy.decide(time: t, segments: tracker.segments, liveTime: buffer.liveTime,
                                                 mode: modeValue, margin: cutMarginValue)
                if modeValue == .skip, decision == .mute {
                    // Nicht weiterrücken, sonst käme die Wiedergabe mit kaum Vorlauf aus der Pause.
                    if wait == nil || wait?.end != nil || wait?.isStarved == true { wait = Wait(start: t, tone: tone(like: frame)) }
                    wait?.isCutShort = false
                    muted = false
                    break
                }
                if case .jump(let target) = decision, tries < 8 {
                    let next = buffer.index(atOrAfter: target)
                    if next > c, next < buffer.endIndex {
                        if needsRefill(at: t) {
                            wait = Wait(start: t, tone: tone(like: frame))
                            muted = false
                            break
                        }
                        tries += 1
                        countSkip(from: t, to: buffer.time(at: next) ?? target)
                        c = next
                        continue
                    }
                }
                if wait != nil, wait?.end == nil { wait?.end = t }
                if decision == .play {
                    frame.gain = gain(at: t)
                    if let crossing = crossings.last(where: { t >= $0.to && t < $0.to + $0.length }) {
                        mix(&frame, at: t, crossing)
                    } else if !cuts.isEmpty { frame.gain *= fadeLevel(at: t + frame.duration / 2, cuts: cuts) }
                    out.append(frame)
                    muted = false
                } else {
                    out.append(frame.silenced())
                    muted = true
                }
                bytes += frame.data.count
                c += 1
            }
            cursor = c
            return out
        }
    }

    /// Stille mit dem gewählten Ton, solange die Wiedergabe wartet.
    private func waitFrames(like frame: AudioFrame, maxBytes: Int, maxPackets: Int) -> [AudioFrame] {
        guard let current = wait, frame.duration > 0 else { return [] }
        let count = min(maxPackets, maxBytes / max(1, frame.data.count, current.tone.map(\.data.count).max() ?? 0))
        let first = Int((current.silence / frame.duration).rounded())
        let silent = frame.silenced(), period = max(1, Int(BufferTone.interval / frame.duration))
        wait?.silence += Double(count) * frame.duration
        return (first..<first + count).map { position in
            // Der Sound braucht eine Ausgabe, die mischen kann.
            if waitSoundValue == .sound, overlapsValue {
                var frame = silent
                let time = Double(position) * frame.duration - BufferLoop.delay
                if time >= 0 { frame.loopTime = time }
                return frame
            }
            let i = position % period
            return waitSoundValue != .off && i < current.tone.count ? current.tone[i] : silent
        }
    }

    private func tone(like frame: AudioFrame) -> [AudioFrame] {
        // Kurz nach dem letzten Ton der Musik.
        return Array(repeating: frame.silenced(), count: Int(0.3 / frame.duration)) + BufferTone.frames(like: frame)
    }

    /// Die Pause ließe sich überspringen, danach bliebe aber weniger als der halbe Vorlauf. Besser jetzt auffüllen
    /// als mitten in der nächsten Pause stehen, die dann nicht mehr ganz im Puffer liegt.
    private func needsRefill(at time: Double) -> Bool {
        refillsValue && (wait == nil || wait?.end != nil || wait?.isStarved == true) && time >= refillsFrom && playable(from: time) < waitTargetValue / 2
    }

    /// Es geht weiter, sobald hinter der Pause genug Musik liegt – oder wenn sich herausstellt, dass es keine war.
    private func isWaitOver(_ wait: Wait, at index: Int) -> Bool {
        guard modeValue == .skip, !wait.isCutShort, !wait.isStarved, let t = buffer.time(at: index) else { return true }
        let decision = SkipPolicy.decide(time: t, segments: tracker.segments, liveTime: buffer.liveTime, mode: .skip, margin: cutMarginValue)
        return decision == .play || playable(from: t) >= waitTargetValue - 0.1
    }

    /// Zählt nur, was noch nicht übersprungen wurde. Grenzt ein Sprung an einen früheren, ist es derselbe Abschnitt.
    private func countSkip(from start: Double, to end: Double) {
        jumps += 1
        let known = skippedRanges.filter { $0.upperBound >= start - 1 && $0.lowerBound <= end + 1 }
        let covered = known.reduce(0) { $0 + max(0, min(end, $1.upperBound) - max(start, $1.lowerBound)) }
        skippedSeconds += max(0, end - start - covered)
        if known.isEmpty {
            skippedCount += 1
            // Was danach zu hören ist; ein Werbetitel sagt darüber nichts.
            let next = buffer.titles.last { $0.time <= end + 1 }
            emit([.skipped(from: start, to: end, title: next.map { isAd($0) ? "" : $0.title } ?? "")])
        }
        skippedRanges.removeAll { known.contains($0) }
        skippedRanges.append((known.map(\.lowerBound) + [start]).min()!...(known.map(\.upperBound) + [end]).max()!)
    }

    // MARK: Zustand

    public func snapshot() -> EngineSnapshot {
        lock.withLock { () -> EngineSnapshot in
            var s = EngineSnapshot()
            s.liveTime = buffer.liveTime
            s.oldestTime = buffer.oldestTime
            s.capacity = buffer.capacity
            if let c = cursor {
                let t = buffer.time(at: c) ?? buffer.liveTime
                s.playTime = t
            }
            s.titleEvents = buffer.titles.map { TitleInfo(time: $0.time, title: $0.title, isAd: isAd($0), recognized: $0.recognized,
                                                           announced: $0.announced, located: $0.located, postponed: $0.postponed) }
            s.isMuted = muted && cursor != nil
            s.isWaiting = cursor != nil && wait != nil && wait?.end == nil && wait?.isStarved != true
            s.segments = tracker.segments
            s.skippedCount = skippedCount
            s.skippedSeconds = skippedSeconds
            s.jumps = jumps
            return s
        }
    }

    public func drainEvents() -> [LoggedEvent] {
        lock.withLock { () -> [LoggedEvent] in
            defer { pendingEvents.removeAll() }
            return pendingEvents
        }
    }

    private func emit(_ events: [EngineEvent]) {
        let now = Date()
        pendingEvents += events.map { LoggedEvent(date: now, event: $0) }
    }
}

public func formatDuration(_ seconds: Double) -> String {
    let s = Int(max(0, seconds).rounded())
    if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) }
    return String(format: "%d:%02d", s / 60, s % 60)
}
