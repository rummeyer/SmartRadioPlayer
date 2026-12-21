import Foundation

/// Was gehört wurde: je Tag die Zeit pro Sender. Jedes Gerät führt seine eigene; `StatsSync` zählt die der anderen dazu.
public struct ListeningStats: Codable, Equatable, Sendable {
    public struct Record: Codable, Equatable, Sendable {
        /// Sekunden je Sendername.
        public var stations: [String: Double] = [:]
        /// Übersprungene Sekunden ohne Musik.
        public var skipped = 0.0

        public init() {}

        public var seconds: Double { stations.values.reduce(0, +) }

        /// Die meistgehörten zuerst, bei Gleichstand nach Namen.
        public var topStations: [(name: String, seconds: Double)] {
            stations.map { (name: $0.key, seconds: $0.value) }
                .sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.name < $1.name }
        }

        mutating func add(_ other: Record) {
            stations.merge(other.stations, uniquingKeysWith: +)
            skipped += other.skipped
        }
    }

    /// So viele Tage bleiben einzeln; ältere gehen in `older` auf.
    public static let days = 30

    /// Nach Tag, als „2026-12-19“.
    public private(set) var daily: [String: Record] = [:]
    public private(set) var older = Record()

    public init() {}

    public var isEmpty: Bool { daily.isEmpty && older.seconds == 0 }

    static func key(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public mutating func listened(_ seconds: Double, station: String, skipped: Double = 0,
                                  at date: Date = Date(), calendar: Calendar = .current) {
        change(date, calendar) {
            $0.stations[station, default: 0] += seconds
            $0.skipped += skipped
        }
    }

    private mutating func change(_ date: Date, _ calendar: Calendar, _ edit: (inout Record) -> Void) {
        let today = Self.key(date, calendar)
        if daily[today] == nil, let first = calendar.date(byAdding: .day, value: 1 - Self.days, to: date) {
            let oldest = Self.key(first, calendar)
            for day in daily.keys.filter({ $0 < oldest }) { older.add(daily.removeValue(forKey: day) ?? Record()) }
        }
        edit(&daily[today, default: Record()])
    }

    /// Zusammen mit denen anderer Geräte: Zeiten je Tag und Sender addiert.
    public func adding(_ others: [ListeningStats]) -> ListeningStats {
        var all = self
        for other in others {
            for (day, record) in other.daily { all.daily[day, default: Record()].add(record) }
            all.older.add(other.older)
        }
        return all
    }

    /// Die letzten `days` Tage samt heute, ältester zuerst; Tage ohne Radio sind leer.
    public func recent(_ days: Int, until date: Date = Date(), calendar: Calendar = .current) -> [(day: Date, record: Record)] {
        (0..<days).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: calendar.startOfDay(for: date))
                .map { ($0, daily[Self.key($0, calendar)] ?? Record()) }
        }
    }

    /// Zusammen über die letzten `days` Tage, `nil`: alles.
    public func total(days: Int?, until date: Date = Date(), calendar: Calendar = .current) -> Record {
        var total = Record()
        if let days {
            for (_, record) in recent(days, until: date, calendar: calendar) { total.add(record) }
        } else {
            total = older
            for record in daily.values { total.add(record) }
        }
        return total
    }
}
