import Foundation

/// Merkt sich, welche Stellen des Puffers ein Sprung nach vorn ausgelassen hat. Songs, die ganz darin liegen,
/// wurden nie gehört und bleiben wählbar. Gemerkt sind Streamzeiten, nicht Titel: Deren Anfang kann sich noch verschieben.
public struct PassedOver: Sendable {
    private var ranges: [ClosedRange<Double>] = []
    /// Ein Sprung landet auf dem Frame vor dem Ziel.
    private static let tolerance = 0.5

    public init() {}

    public mutating func jumped(from: Double, to: Double) {
        if to > from { ranges.append(from...to) }
    }

    /// Hier wurde zugehört: gilt nicht mehr als ausgelassen.
    public mutating func heard(_ heard: ClosedRange<Double>) {
        ranges = ranges.flatMap { range -> [ClosedRange<Double>] in
            guard range.overlaps(heard) else { return [range] }
            var rest: [ClosedRange<Double>] = []
            if range.lowerBound < heard.lowerBound { rest.append(range.lowerBound...heard.lowerBound) }
            if heard.upperBound < range.upperBound { rest.append(heard.upperBound...range.upperBound) }
            return rest
        }
    }

    /// Songs, die ganz ausgelassen wurden und deren Anfang noch im Puffer liegt.
    public func songs(in events: [TitleInfo], oldestTime: Double) -> [TitleInfo] {
        zip(events, events.dropFirst()).compactMap { event, next in
            guard !event.isAd, event.time >= oldestTime, ranges.contains(where: {
                event.time >= $0.lowerBound && next.time <= $0.upperBound + Self.tolerance
            }) else { return nil }
            return event
        }
    }
}

/// Wohin ein gerade gehörter Song im Verlauf gehört (neueste zuerst): unter alle, die im Stream nach ihm kamen.
/// `nil` steht für Einträge anderer Sender oder früherer Sitzungen; ihre Streamzeiten sind nicht vergleichbar.
public func streamPosition(of time: Double, newestFirst times: [Double?]) -> Int {
    (times.lastIndex { $0.map { $0 > time } ?? false } ?? -1) + 1
}
