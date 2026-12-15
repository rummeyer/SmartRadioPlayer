import Foundation

public struct TitleEvent: Equatable, Sendable {
    public let time: Double
    public let title: String
    /// Nicht vom Sender, sondern am Klang erkannt (Shazam).
    public var recognized = false
}

/// Puffer der zuletzt empfangenen MP3-Frames. Zeiten sind "Streamzeit" in Sekunden
/// seit Aufnahmebeginn, berechnet aus den Frame-Dauern (nicht aus der Uhr).
/// Frames werden über einen absoluten, monoton steigenden Index adressiert.
public struct TimeShiftBuffer {
    /// Wie weit hinter dem Bezugspunkt (Wiedergabeposition, sonst Live) Audio erhalten bleibt.
    /// Insgesamt hält der Puffer höchstens das Doppelte: gleich viel zurück wie Vorlauf nach vorn.
    public let capacity: TimeInterval
    private var frames: [AudioFrame] = []
    private var starts: [Double] = []
    public private(set) var baseIndex = 0
    public private(set) var liveTime: Double = 0
    public private(set) var titles: [TitleEvent] = []

    public init(capacity: TimeInterval) {
        self.capacity = capacity
    }

    public var oldestTime: Double { starts.first ?? liveTime }
    public var endIndex: Int { baseIndex + frames.count }
    public var bufferedDuration: Double { liveTime - oldestTime }
    public var format: AudioFrameHeader? { frames.last?.header }
    /// Größte Spanne, die der Puffer je hält.
    public var maxSpan: TimeInterval { capacity * 2 }
    /// Bezugspunkt fürs Entfernen alter Frames (Wiedergabeposition); `nil` = Live.
    public var anchor: Double?

    public mutating func append(_ frame: AudioFrame) {
        starts.append(liveTime)
        frames.append(frame)
        liveTime += frame.duration
        evictIfNeeded()
    }

    public mutating func addTitle(_ title: String) {
        titles.append(TitleEvent(time: liveTime, title: title))
    }

    /// Nachträglich erkannter Titel ab `time`.
    public mutating func insertRecognizedTitle(_ title: String, at time: Double) {
        let i = titles.firstIndex { $0.time > time } ?? titles.count
        titles.insert(TitleEvent(time: time, title: title, recognized: true), at: i)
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

    /// Entfernt Audio, das mehr als `capacity` vor dem Bezugspunkt liegt – aber nie mehr als `maxSpan` hinter Live.
    private mutating func evictIfNeeded() {
        let reference = min(anchor ?? liveTime, liveTime)
        let cutoff = max(reference - capacity, liveTime - maxSpan)
        guard let first = starts.first, first < cutoff else { return }
        let drop = lowerBound(starts, cutoff)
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
