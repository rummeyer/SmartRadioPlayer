import Foundation

/// Mehrere Sender teilen sich den Puffer: Zusammen brauchen sie nicht mehr Speicher als einer allein.
public enum BufferShare {
    /// Mehr lohnt nicht: Schon bei fünf bleiben von 2 Stunden nur 20 Minuten für jeden.
    public static let stationCounts = 2...5

    /// Minuten für jeden Sender, abgerundet auf volle 10.
    public static func minutes(of total: Double, stations: Int) -> Double {
        guard stations > 1 else { return total }
        return max(10, (total / Double(stations) / 10).rounded(.down) * 10)
    }

    /// Vorlauf beim Start: höchstens der halbe Puffer. Sonst wäre er nie voll genug, und zurück ginge es gar nicht.
    public static func startDelay(_ wanted: Double, buffer: Double) -> Double { min(wanted, buffer / 2) }
}
