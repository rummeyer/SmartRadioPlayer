import Foundation

public struct TitleEvent: Equatable, Sendable {
    public let time: Double
    public let title: String
    /// Nicht vom Sender, sondern am Klang erkannt (Shazam).
    public var recognized = false
    /// Streamzeit, zu der der Sender den Titel gemeldet hat – oft erst lange nach dem Songanfang.
    public var announced: Double
    /// `time` ist der tatsächliche Songanfang (per Shazam bestimmt), nicht nur die Meldung.
    public var located = false
    /// Nach hinten verlegt, weil zu dieser Zeit noch der vorige Song lief (`postponeTitle`).
    public var postponed = false

    public init(time: Double, title: String, recognized: Bool = false, announced: Double? = nil, located: Bool = false) {
        self.time = time
        self.title = title
        self.recognized = recognized
        self.announced = announced ?? time
        self.located = located
    }
}

/// Puffer der zuletzt empfangenen MP3-Frames. Zeiten sind "Streamzeit" in Sekunden
/// seit Beginn des Pufferns, berechnet aus den Frame-Dauern (nicht aus der Uhr).
/// Frames werden über einen absoluten, monoton steigenden Index adressiert.
public struct TimeShiftBuffer {
    /// So viele Sekunden hinter Live bleiben erhalten; kommt Neues dazu, fällt das Älteste weg.
    public private(set) var capacity: TimeInterval
    private var frames: [AudioFrame] = []
    private var starts: [Double] = []
    public private(set) var baseIndex = 0
    public private(set) var liveTime: Double = 0
    public private(set) var titles: [TitleEvent] = []

    public init(capacity: TimeInterval) {
        self.capacity = capacity
    }

    /// Ändert die Größe im laufenden Betrieb; was nicht mehr hineinpasst, fällt sofort weg.
    public mutating func setCapacity(_ new: TimeInterval) {
        capacity = new
        evictIfNeeded()
    }

    public var oldestTime: Double { starts.first ?? liveTime }
    public var endIndex: Int { baseIndex + frames.count }
    public var bufferedDuration: Double { liveTime - oldestTime }
    public var format: AudioFrameHeader? { frames.last?.header }

    public mutating func append(_ frame: AudioFrame) {
        starts.append(liveTime)
        frames.append(frame)
        liveTime += frame.duration
        evictIfNeeded()
    }

    public mutating func addTitle(_ title: String) {
        titles.append(TitleEvent(time: liveTime, title: title))
    }

    /// Der Sender blendet mitten im Song kurz etwas anderes ein, meist seinen Namen, und meldet dann wieder `title`:
    /// Liegt zwischen beiden nur so eine Einblendung (`isInterlude`) und begann sie vor höchstens `within` Sekunden,
    /// läuft der Song einfach weiter. Die Einblendung entfällt; Ergebnis `true`, dann kommt `title` nicht noch einmal dazu.
    /// Nach jedem Verbindungsaufbau meldet der Sender den laufenden Titel noch einmal: Auch das ist kein neuer Song.
    public mutating func resumeTitle(_ title: String, within: Double, isInterlude: (TitleEvent) -> Bool) -> Bool {
        if let last = titles.last, !last.recognized, last.title == title { return true }
        guard let song = titles.lastIndex(where: { !isInterlude($0) }), song < titles.count - 1,
              titles[song].title == title, liveTime - titles[song + 1].time <= within else {
            return resumeAfterFlash(title, isInterlude: isInterlude)
        }
        titles.removeSubrange((song + 1)...)
        return true
    }

    /// So lange gilt ein anderer Titel mitten im Song noch als Einblendung (Eigenwerbung des Senders meist 30 s).
    static let flashLimit = 40.0

    /// Auch was nicht nach dem Sender klingt („YouTube … -> subscribe“), ist eine Einblendung, wenn kurz darauf wieder
    /// derselbe Song gemeldet wird. Nicht, wenn Shazam darin einen Song erkannt hat.
    private mutating func resumeAfterFlash(_ title: String, isInterlude: (TitleEvent) -> Bool) -> Bool {
        guard let song = titles.lastIndex(where: { $0.title == title }), song < titles.count - 1, !isInterlude(titles[song]),
              liveTime - titles[song + 1].time <= Self.flashLimit,
              !titles[(song + 1)...].contains(where: { $0.recognized || $0.located }) else { return false }
        titles.removeSubrange((song + 1)...)
        return true
    }

    /// Nachträglich erkannter Titel ab `time`.
    public mutating func insertRecognizedTitle(_ title: String, at time: Double) {
        let i = titles.firstIndex { $0.time > time } ?? titles.count
        titles.insert(TitleEvent(time: time, title: title, recognized: true), at: i)
    }

    /// Verlegt den vom Sender gemeldeten Titel bei `time` nach `start`. Am Klang erkannte Titel, die damit
    /// denselben Song bezeichnen, gehen in ihm auf (Ergebnis: deren Zeiten). `nil`, wenn der Platz nicht passt.
    /// `replacing`: auch ein gemeldeter Titel genau bei `start` entfällt, weil er zum vorigen Song gehörte.
    public mutating func moveTitle(at time: Double, to start: Double, located: Bool, replacing: Bool = false) -> [Double]? {
        guard let i = titles.firstIndex(where: { $0.time == time && !$0.recognized }) else { return nil }
        let absorbed = titles[..<i].filter { $0.recognized && $0.time >= start - 5 || replacing && $0.time == start }.map(\.time)
        var rest = titles
        let old = rest.remove(at: i)
        rest.removeAll { absorbed.contains($0.time) }
        let place = i - absorbed.count
        guard place == 0 || rest[place - 1].time < start,
              place == rest.count || rest[place].time > start else { return nil }
        rest.insert(TitleEvent(time: start, title: old.title, announced: old.announced, located: located), at: place)
        titles = rest
        return absorbed
    }

    /// Bei `time` lief noch der vorige Song: Der Titel beginnt frühestens bei `start`. Falsch, wenn der Platz nicht passt.
    public mutating func postponeTitle(at time: Double, to start: Double) -> Bool {
        guard let i = titles.firstIndex(where: { $0.time == time }), start > time, start <= liveTime,
              i + 1 == titles.count || titles[i + 1].time > start else { return false }
        let old = titles[i]
        titles[i] = TitleEvent(time: start, title: old.title, recognized: old.recognized,
                               announced: max(old.announced, start), located: true)
        titles[i].postponed = true
        return true
    }

    /// Entfernt einen Titel, der nur den vorigen fortsetzt. Der erste bleibt immer.
    public mutating func removeTitle(at time: Double) -> Bool {
        guard let i = titles.firstIndex(where: { $0.time == time }), i > 0 else { return false }
        titles.remove(at: i)
        return true
    }

    public func frame(at index: Int) -> AudioFrame? {
        let i = index - baseIndex
        return frames.indices.contains(i) ? frames[i] : nil
    }

    public func time(at index: Int) -> Double? {
        let i = index - baseIndex
        if starts.indices.contains(i) { return starts[i] }
        return i == frames.count ? liveTime : nil
    }

    /// Index des Frames, in dem `time` liegt (bzw. `endIndex` am Live-Ende).
    public func index(containing time: Double) -> Int {
        if time >= liveTime { return endIndex }
        return baseIndex + max(0, upperBound(starts, time) - 1)
    }

    /// Erster Frame, der bei oder nach `time` beginnt.
    public func index(atOrAfter time: Double) -> Int {
        baseIndex + lowerBound(starts, time)
    }

    public func title(at time: Double) -> String? {
        titles.last(where: { $0.time <= time })?.title
    }

    /// Entfernt Audio, das mehr als `capacity` hinter Live liegt.
    private mutating func evictIfNeeded() {
        let cutoff = liveTime - capacity
        guard let first = starts.first, first < cutoff else { return }
        // Der Frame, in dem die Grenze liegt, bleibt: Ein voller Puffer ist nie kürzer als `capacity`.
        let drop = upperBound(starts, cutoff) - 1
        guard drop >= 256 else { return }          // in Blöcken entfernen
        frames.removeFirst(drop)
        starts.removeFirst(drop)
        baseIndex += drop
        let oldest = oldestTime
        if let keep = titles.lastIndex(where: { $0.time <= oldest }), keep > 0 {
            titles.removeFirst(keep)
        }
    }
}

func lowerBound(_ a: [Double], _ x: Double) -> Int {
    var lo = 0, hi = a.count
    while lo < hi {
        let mid = (lo + hi) / 2
        if a[mid] < x { lo = mid + 1 } else { hi = mid }
    }
    return lo
}

func upperBound(_ a: [Double], _ x: Double) -> Int {
    var lo = 0, hi = a.count
    while lo < hi {
        let mid = (lo + hi) / 2
        if a[mid] <= x { lo = mid + 1 } else { hi = mid }
    }
    return lo
}
