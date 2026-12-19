import Foundation

/// Hält die Wiedergabe nach einer Zeit oder am Ende des Songs an, mit leiser werdendem Ton.
public struct SleepTimer: Equatable, Sendable {
    public enum Goal: Hashable, Sendable {
        case minutes(Int)
        case endOfSong
    }

    public let goal: Goal
    /// Bei „Ende des Songs“ die Notbremse, falls der Sender nie einen neuen Titel schickt.
    private let deadline: Date
    /// Bis hierhin (Streamzeit) ist geprüft, ob ein Song zu Ende ging.
    private var checkedUntil: Double?

    /// Ein Sprung an einen Songanfang landet knapp davor: Dieser Anfang ist nicht das Ende.
    private static let tolerance = 3.0
    private static let longestSong = 60.0 * 60

    public init(goal: Goal, now: Date = Date()) {
        self.goal = goal
        deadline = switch goal {
        case .minutes(let minutes): now.addingTimeInterval(Double(minutes) * 60)
        case .endOfSong: now.addingTimeInterval(Self.longestSong)
        }
    }

    /// Nach Sprung oder Senderwechsel zählt der Song, der dann läuft.
    public mutating func jumped() { checkedUntil = nil }

    /// Sekunden bis zum Anhalten; `nil`, solange das Ende des Songs noch nicht gepuffert ist.
    /// - Parameter heard: hörbare Stelle, `nil` ohne Wiedergabe.
    public mutating func remaining(heard: Double?, in snapshot: EngineSnapshot, now: Date = Date()) -> Double? {
        let time = deadline.timeIntervalSince(now)
        guard goal == .endOfSong, time > 0 else { return max(0, time) }
        guard let heard else { return nil }
        guard let from = checkedUntil else {
            checkedUntil = heard + Self.tolerance
            return nil
        }
        let music = snapshot.titleEvents.last { $0.time <= from }?.isAd != true
            && !snapshot.segments.contains { $0.contains(from) }
        let end = music ? (snapshot.titleEvents.map(\.time) + snapshot.segments.map(\.start)).filter { $0 > from }.min() : nil
        if let end, end <= heard { return 0 }
        checkedUntil = max(from, heard)
        return end.map { $0 - heard }
    }

    /// Faktor für die Lautstärke. Nie ganz stumm: Bei AirPlay setzte das die Ausgabe neu an.
    public func volume(remaining: Double?) -> Double {
        guard let remaining else { return 1 }
        let fade = goal == .endOfSong ? 4.0 : 20
        return min(1, max(0.03, remaining / fade))
    }
}
