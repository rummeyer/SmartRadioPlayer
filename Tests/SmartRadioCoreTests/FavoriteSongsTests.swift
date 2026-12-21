import XCTest
@testable import SmartRadioCore

final class FavoriteSongsTests: XCTestCase {
    private let a = SongName(title: "Go Easy", artist: "Dua Lipa")
    private let b = SongName(title: "Flowers", artist: "Miley Cyrus")
    private func t(_ s: Double) -> Date { Date(timeIntervalSince1970: s) }

    func testToggleAddsNewestFirstAndRemovesSameSong() {
        var f = FavoriteSongs()
        f.toggle(a, track: nil, now: t(1))
        f.toggle(b, track: nil, now: t(2))
        XCTAssertEqual(f.songs.map(\.song), [b, a])
        f.toggle(SongName(title: "go easy (Radio Edit)", artist: "DUA LIPA"), track: nil, now: t(3))   // derselbe Song
        XCTAssertEqual(f.songs.map(\.song), [b])
        XCTAssertEqual(f.modified, t(3))
    }

    func testLearnAddsCoverOnce() {
        var f = FavoriteSongs()
        f.toggle(a, track: nil, now: t(1))
        let track = RecognizedTrack(title: "Go Easy", artist: "Dua Lipa", artworkURL: URL(string: "https://x/a.jpg"),
                                    appleMusicURL: nil, webURL: nil, shazamID: "1")
        XCTAssertTrue(f.learn(track))
        XCTAssertEqual(f.songs.first?.track, track)
        XCTAssertFalse(f.learn(track))
    }

    func testSyncFirstTimeMergesBothSides() {
        var local = FavoriteSongs(), cloud = FavoriteSongs()
        local.toggle(a, track: nil, now: t(1))
        cloud.toggle(b, track: nil, now: t(2))
        guard case .merge(let merged) = FavoritesSync.decide(local: local, hasSynced: false, cloud: cloud, now: t(5)) else {
            return XCTFail("erwartet: merge")
        }
        XCTAssertEqual(merged.songs.map(\.song), [b, a])
    }

    func testSyncNewerWinsAndRemovalsStay() {
        var local = FavoriteSongs()
        local.toggle(a, track: nil, now: t(1))
        var cloud = local
        cloud.remove(a, now: t(2))                                     // auf dem anderen Gerät entfernt
        XCTAssertEqual(FavoritesSync.decide(local: local, hasSynced: true, cloud: cloud, now: t(5)), .adopt(cloud))
        local.toggle(b, track: nil, now: t(3))                         // hier danach etwas gemerkt
        XCTAssertEqual(FavoritesSync.decide(local: local, hasSynced: true, cloud: cloud, now: t(5)), .push(local))
        XCTAssertEqual(FavoritesSync.decide(local: FavoriteSongs(), hasSynced: false, cloud: nil, now: t(5)), .keep)
    }
}
