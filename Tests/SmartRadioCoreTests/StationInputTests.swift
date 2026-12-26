import XCTest
@testable import SmartRadioCore

/// Von Hand eingetragene Sender, späte Meldungen und andere kleine Regeln.
final class StationInputTests: XCTestCase {
    func testStationByHandNeedsANameAndAWebAddress() throws {
        let station = try XCTUnwrap(StationProfile(name: " Test ", stream: " https://example.com/live ", artwork: "", folder: "F"))
        XCTAssertEqual(station.name, "Test")
        XCTAssertEqual(station.streamURL.absoluteString, "https://example.com/live")
        XCTAssertNil(station.artworkURL)
        XCTAssertEqual(station.folder, "F")
        XCTAssertNil(StationProfile(name: "  ", stream: "https://example.com", artwork: ""))
        for address in ["", "   ", "foo", "example.com/live", "ftp://example.com/a", "http://"] {
            XCTAssertNil(StationProfile(name: "Test", stream: address, artwork: ""), address)
        }
        XCTAssertEqual(StationProfile(name: "T", stream: "HTTP://1.2.3.4:8000/a", artwork: "http://example.com/a.png")?.artworkURL?.path, "/a.png")
    }

    func testFavoritesComeFirst() {
        func station(_ id: String, _ favorite: Bool) -> StationProfile {
            StationProfile(id: id, name: id, streamURL: URL(string: "http://example.com")!, isFavorite: favorite)
        }
        XCTAssertEqual([station("a", false), station("b", true), station("c", false), station("d", true)].favoritesFirst.map(\.id), ["b", "d", "a", "c"])
    }

    func testLargeArtwork() {
        func large(_ url: String) -> String { URL(string: url)!.largeArtwork.absoluteString }
        XCTAssertEqual(large("https://is1.mzstatic.com/image/a.jpg/400x400cc.jpg"), "https://is1.mzstatic.com/image/a.jpg/1200x1200bb.jpg")
        XCTAssertEqual(large("https://cdn-radiotime-logos.tunein.com/s1q.png"), "https://cdn-radiotime-logos.tunein.com/s1g.png")
        XCTAssertEqual(large("https://example.com/q.png"), "https://example.com/q.png")
    }

    private func track(_ title: String) -> RecognizedTrack {
        RecognizedTrack(title: title, artist: "Band", artworkURL: nil, appleMusicURL: nil, webURL: nil, shazamID: title)
    }

    func testShazamTitleMatchesTheStationTitle() {
        XCTAssertTrue(track("One Day (Reprise)").matches("BAND - ONE DAY"))
        XCTAssertFalse(track("One Day").matches("Band - Another"))
    }

    func testLateAnnouncements() {
        func title(_ time: Double, _ name: String, recognized: Bool = false) -> TitleInfo {
            TitleInfo(time: time, title: name, isAd: false, recognized: recognized, announced: time)
        }
        let heard = title(100, "Song", recognized: true), announced = title(130, "Band - Song")
        XCTAssertTrue([heard, announced].isLateAnnouncement(announced, recognized: [100: track("Song")]))
        XCTAssertFalse([heard, announced].isLateAnnouncement(announced, recognized: [100: track("Anderer")]))
        let muchLater = title(200, "Band - Song")
        XCTAssertFalse([heard, muchLater].isLateAnnouncement(muchLater, recognized: [100: track("Song")]))
        XCTAssertFalse([announced].isLateAnnouncement(announced, recognized: [:]))      // nichts davor
        // Beim Einschalten stand noch der vorige Titel da.
        let old = title(100, "Band - Voriger")
        XCTAssertTrue([old, announced].isLateAnnouncement(announced, recognized: [100: track("Song")]))
        XCTAssertFalse([old, announced].isLateAnnouncement(announced, recognized: [100: track("Voriger")]))
    }

    func testEndOfASongIsFoundToAFewSeconds() async {
        var checks = 0
        let end = await SongOnset.lastHeard(from: 100, to: 400) { checks += 1; return $0 <= 273 }
        XCTAssertLessThanOrEqual(end, 273)
        XCTAssertGreaterThan(end, 273 - SongFollower.shortInterval)
        XCTAssertLessThan(checks, 10)
        let same = await SongOnset.lastHeard(from: 100, to: 100) { _ in XCTFail("nichts zu prüfen"); return true }
        XCTAssertEqual(same, 100)
    }
}
