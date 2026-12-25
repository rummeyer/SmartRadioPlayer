import Foundation

/// Hält die Wiedergabe nach einer Zeit an, mit leiser werdendem Ton.
public struct SleepTimer: Equatable, Sendable {
    /// Zur Auswahl stehende Minuten.
    public static let choices = [5, 10, 15, 30, 45, 60]

    private let deadline: Date

    public init(minutes: Int, now: Date = Date()) {
        deadline = now.addingTimeInterval(Double(minutes) * 60)
    }

    /// Sekunden bis zum Anhalten.
    public func remaining(now: Date = Date()) -> Double { max(0, deadline.timeIntervalSince(now)) }

    /// Faktor für die Lautstärke. Nie ganz stumm: Bei AirPlay setzte das die Ausgabe neu an.
    public static func volume(remaining: Double) -> Double { min(1, max(0.03, remaining / 20)) }

    /// Immer gleich breit („60:00“, „09:05“), damit die Knöpfe daneben stehen bleiben.
    public static func text(remaining: Double) -> String {
        let s = Int(max(0, remaining).rounded())
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
