@testable import SmartRadioCore
import XCTest

/// „Vor“ und „Zurück“ gehen von Song zu Song.
final class SongJumpTests: XCTestCase {
    private func snapshot(at now: Double, _ titles: [(Double, String)], talk: [(Double, Double?)] = [], oldest: Double = 0) -> EngineSnapshot {
        var s = EngineSnapshot()
        s.oldestTime = oldest
        s.liveTime = 1000
        s.playTime = now
        s.titleEvents = titles.map { TitleInfo(time: $0.0, title: $0.1, isAd: $0.1 == "Werbung") }
        s.segments = talk.enumerated().map { AdSegment(id: $0, start: $1.0, end: $1.1, detectedAt: $1.0) }
        return s
    }
    private let none: (TitleInfo) -> Bool = { _ in false }
    private let songs = [(100.0, "A"), (300, "Werbung"), (360, "B"), (600, "C")]

    func testBackRestartsTheSongAndThenGoesToThePreviousOne() {
        XCTAssertEqual(snapshot(at: 400, songs).previousSong(skipping: none), 360)
        XCTAssertEqual(snapshot(at: 365, songs).previousSong(skipping: none), 100, "über die Werbung hinweg")
        XCTAssertEqual(snapshot(at: 330, songs).previousSong(skipping: none), 100, "aus der Werbung heraus zum Song davor")
    }

    /// Früher ging es dann an den Pufferanfang, wo auch Werbung laufen kann.
    func testBackNeverGoesToTheStartOfTheBuffer() {
        XCTAssertEqual(snapshot(at: 105, songs).previousSong(skipping: none), 100)
        XCTAssertNil(snapshot(at: 100.5, songs).previousSong(skipping: none))
        XCTAssertNil(snapshot(at: 50, songs).previousSong(skipping: none))
    }

    func testJumpsLandWhereTheMusicStarts() {
        let talk: [(Double, Double?)] = [(290, 372), (590, 615)]
        XCTAssertEqual(snapshot(at: 200, songs, talk: talk).nextSong(skipping: none), 372)
        XCTAssertEqual(snapshot(at: 450, songs, talk: talk).nextSong(skipping: none), 615)
        XCTAssertEqual(snapshot(at: 620, songs, talk: talk).previousSong(skipping: none), 372)
    }

    func testTitlesWithoutMusicDoNotCount() {
        XCTAssertEqual(snapshot(at: 200, songs, talk: [(290, 601)]).nextSong(skipping: none), 601)
        XCTAssertNil(snapshot(at: 450, songs, talk: [(590, nil)]).nextSong(skipping: none), "C besteht bisher nur aus Sprache")
        XCTAssertEqual(snapshot(at: 200, songs) .nextSong { $0.title == "B" }, 600)
        XCTAssertEqual(snapshot(at: 605, songs).previousSong { $0.title == "B" }, 100)
    }

    /// Vom vorherigen Song ist nur noch das Ende im Puffer: Es beginnt dort, wo der Puffer beginnt.
    func testPreviousSongPartlyDropped() {
        XCTAssertEqual(snapshot(at: 365, songs, oldest: 250).previousSong(skipping: none), 250)
        XCTAssertEqual(snapshot(at: 365, songs, oldest: 320).previousSong(skipping: none), 360)
    }
}
