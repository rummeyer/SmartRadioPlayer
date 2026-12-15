import Foundation

/// Begrenzt, wie lange der Stream weiterläuft, ohne dass jemand zuhört (iPhone: pausiert im Hintergrund).
public struct IdleStreamLimit: Sendable {
    public let limit: TimeInterval
    private var idleSince: Date?

    public init(limit: TimeInterval = 5 * 60) {
        self.limit = limit
    }

    /// Regelmäßig aufrufen; wahr, sobald `idle` ununterbrochen mindestens `limit` Sekunden galt.
    public mutating func isExceeded(idle: Bool, now: Date = Date()) -> Bool {
        guard idle else {
            idleSince = nil
            return false
        }
        let since = idleSince ?? now
        idleSince = since
        return now.timeIntervalSince(since) >= limit
    }
}
