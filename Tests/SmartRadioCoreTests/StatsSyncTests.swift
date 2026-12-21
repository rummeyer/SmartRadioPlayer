import XCTest
@testable import SmartRadioCore

final class StatsSyncTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)
    private func date(_ day: Int) -> Date { DateComponents(calendar: calendar, year: 2026, month: 12, day: day, hour: 12).date! }

    func testDevicesAddUpPerDayAndStation() {
        var mac = ListeningStats(), pad = ListeningStats()
        mac.listened(600, station: "SWR3", at: date(20), calendar: calendar)
        pad.listened(300, station: "SWR3", skipped: 30, at: date(20), calendar: calendar)
        pad.listened(120, station: "FFH", at: date(21), calendar: calendar)
        let all = mac.adding([pad])
        let total = all.total(days: 7, until: date(21), calendar: calendar)
        XCTAssertEqual(total.seconds, 1020)
        XCTAssertEqual(total.skipped, 30)
        XCTAssertEqual(total.topStations.first?.name, "SWR3")
        XCTAssertEqual(all.recent(1, until: date(21), calendar: calendar).first?.record.seconds, 120)
        XCTAssertEqual(mac.total(days: nil).seconds, 600)   // die eigene bleibt unverändert
    }

    func testOtherDevicesCountOnlyAfterTheyClearedForTheLastReset() throws {
        var stats = ListeningStats()
        stats.listened(60, station: "SWR3")
        func payload(_ reset: Date?) throws -> Data { try JSONEncoder().encode(StatsSync.Payload(stats: stats, reset: reset)) }
        let resetAt = Date(timeIntervalSince1970: 1_000_000)
        let values: [String: Any] = [
            "stats.own": try payload(nil),
            "stats.done": try payload(resetAt),
            "stats.behind": try payload(Date(timeIntervalSince1970: 500)),
            "stats.never": try payload(nil),
            "statsReset": resetAt.timeIntervalSince1970,
            "favoriteSongs": Data(),
            "stats.broken": Data([1, 2, 3]),
        ]
        XCTAssertEqual(StatsSync.others(in: values, except: "stats.own", resetAt: resetAt.timeIntervalSince1970).count, 1)
        // Ohne Löschung zählen alle anderen.
        XCTAssertEqual(StatsSync.others(in: values, except: "stats.own", resetAt: nil).count, 3)
    }
}
