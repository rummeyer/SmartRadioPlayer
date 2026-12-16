import Foundation

/// Abstand zu Live für die Anzeige. Während der Wiedergabe füllt sich der Puffer so schnell, wie er gespielt wird:
/// Der Abstand bleibt gleich. Audio trifft aber in Schüben ein – kleine Schwankungen werden deshalb nicht gezeigt,
/// Sprünge (übersprungene Werbung, Spulen) sofort, alles andere erst, wenn es anhält.
public struct SteadyDelay: Sendable {
    public static let tolerance = 2.0
    public static let settling = 3.0

    public private(set) var value: Double?
    private var offSince: Date?

    public init() {}

    /// `steady`: Es wird gespielt und gepuffert. `jumped`: Seit der letzten Messung wurde gesprungen.
    public mutating func update(_ measured: Double, steady: Bool, jumped: Bool, now: Date = Date()) {
        guard steady, !jumped, let value else { return adopt(measured) }
        guard abs(measured - value) > Self.tolerance else { offSince = nil; return }
        guard let since = offSince else { offSince = now; return }
        if now.timeIntervalSince(since) >= Self.settling { adopt(measured) }
    }

    private mutating func adopt(_ measured: Double) {
        value = measured
        offSince = nil
    }
}
