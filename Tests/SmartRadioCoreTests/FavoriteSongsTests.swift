import XCTest
@testable import SmartRadioCore

final class FavoriteSongsTests: XCTestCase {
    private let a = SongName(title: "Go Easy", artist: "Dua Lipa")
    private let b = SongName(title: "Flowers", artist: "Miley Cyrus")
    private func t(_ s: Double) -> Date { Date(timeIntervalSince1970: s) }

    /// Ein langer Verlauf gegen viele Lieblingssongs: dauerte mehrere Sekunden, in denen die App stand.
    func testManyComparisonsAreFast() {
        let liked = (0..<200).map { FavoriteSong(song: SongName(title: "Liked Song \($0) (Live)", artist: "Band \($0)"), track: nil, added: Date()) }
        let favorites = FavoriteSongs(songs: liked)
        let start = Date()
        let found = (0..<500).filter { favorites.contains(SongName(title: "Liked song \($0 * 2)", artist: "Band \($0 * 2)")) }
        let seconds = Date().timeIntervalSince(start)
        print("Vergleiche:", seconds)
        XCTAssertEqual(found.count, 100)
        XCTAssertLessThan(seconds, 1.5)
    }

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
        XCTAssertEqual(f.modified, t(1))
    }

    /// Shazam benennt hier einen alten Lieblingssong, während ein neuer vom anderen Gerät noch unterwegs ist: Der bleibt.
    func testLearnedNameDoesNotReplaceANewerListFromAnotherDevice() {
        var here = FavoriteSongs()
        here.toggle(a, track: nil, now: t(1))
        var cloud = here
        cloud.toggle(b, track: nil, now: t(2))
        XCTAssertTrue(here.learn(track(a.title, a.artist ?? "", "1")))
        XCTAssertEqual(FavoritesSync.decide(local: here, hasSynced: true, cloud: cloud, now: t(4)), .adopt(cloud))
    }

    private func track(_ title: String, _ artist: String, _ id: String) -> RecognizedTrack {
        RecognizedTrack(title: title, artist: artist, artworkURL: nil, appleMusicURL: nil, webURL: nil, shazamID: id)
    }

    /// Vor der Erkennung gemerkt: Der Daumen bleibt, auch wenn Shazam den Song anders nennt als der Sender.
    func testLikeSurvivesRecognitionUnderAnotherName() {
        let stream = SongName(streamTitle: "Bear McCreary - Elrond (Herr der Ringe: Die Ringe der Macht / Serie),Ringe der Macht")
        let found = track("Elrond Half-elven", "Bear McCreary", "2")
        var f = FavoriteSongs()
        f.toggle(b, track: nil, now: t(1))
        f.toggle(stream, track: nil, now: t(2))
        XCTAssertFalse(f.contains(SongName(found)))
        XCTAssertTrue(f.learn(found, streamTitle: stream))
        XCTAssertTrue(f.contains(SongName(found)))
        XCTAssertEqual(f.songs.map(\.song.title), ["Elrond Half-elven", "Flowers"])
        f.toggle(SongName(found), track: found, now: t(4))      // und lässt sich wieder abwählen
        XCTAssertEqual(f.songs.map(\.song), [b])
    }

    func testLikeOfASongAlreadyInTheListIsNotDoubled() {
        let found = track("Elrond Half-elven", "Bear McCreary", "2"), stream = SongName(title: "Elrond", artist: "Bear McCreary")
        var f = FavoriteSongs()
        f.toggle(SongName(found), track: found, now: t(1))
        f.toggle(stream, track: nil, now: t(2))
        XCTAssertTrue(f.learn(found, streamTitle: stream))
        XCTAssertEqual(f.songs.map(\.song), [SongName(found)])
    }

    /// Shazam berichtigt sich: Der eben gesetzte Daumen fällt weg und geht nicht auf den richtigen Song über; ein alter bleibt.
    func testCorrectedRecognitionDropsOnlyAFreshLike() {
        let wrong = track("Pirates of the Caribbean", "City of Prague", "3"), right = track("Griet's Theme", "Alexandre Desplat", "4")
        for (now, dropped) in [(t(600), true), (t(90_000), false)] {
            var f = FavoriteSongs()
            f.toggle(SongName(wrong), track: wrong, now: t(1))
            XCTAssertEqual(f.dropMistaken(SongName(wrong), now: now), dropped)
            XCTAssertFalse(f.learn(right, streamTitle: SongName(right)))
            XCTAssertEqual(f.songs.map(\.song), dropped ? [] : [SongName(wrong)])
            XCTAssertEqual(f.modified, dropped ? now : t(1))      // auch auf den anderen Geräten weg
        }
    }

    /// War der richtige Song schon vorher ein Lieblingssong, bleibt er es.
    func testCorrectedRecognitionKeepsAnEarlierLikeOfTheRightSong() {
        let wrong = track("Pirates of the Caribbean", "City of Prague", "3"), right = track("Griet's Theme", "Alexandre Desplat", "4")
        var f = FavoriteSongs()
        f.toggle(SongName(right), track: right, now: t(1))
        f.toggle(SongName(wrong), track: wrong, now: t(2))
        XCTAssertTrue(f.dropMistaken(SongName(wrong), now: t(60)))
        XCTAssertEqual(f.songs.map(\.song), [SongName(right)])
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

    func testSyncDecisionsWithoutHistory() {
        var local = FavoriteSongs()
        local.toggle(a, track: nil, now: t(1))
        var cloud = FavoriteSongs()
        cloud.toggle(a, track: nil, now: t(2))
        cloud.toggle(b, track: nil, now: t(3))
        // Noch nichts in iCloud: Eigenes hochladen, auch eine leere Liste, wenn schon einmal abgeglichen.
        XCTAssertEqual(FavoritesSync.decide(local: local, hasSynced: false, cloud: nil, now: t(5)), .push(local))
        XCTAssertEqual(FavoritesSync.decide(local: FavoriteSongs(), hasSynced: true, cloud: nil, now: t(5)), .push(FavoriteSongs()))
        // Erstes Mal: Leer hier oder alles schon in iCloud – dann einfach übernehmen, nichts zurückschreiben.
        XCTAssertEqual(FavoritesSync.decide(local: FavoriteSongs(), hasSynced: false, cloud: cloud, now: t(5)), .adopt(cloud))
        XCTAssertEqual(FavoritesSync.decide(local: local, hasSynced: false, cloud: cloud, now: t(5)), .adopt(cloud))
        // Gleich alt: nichts zu tun.
        var same = cloud
        same.modified = cloud.modified
        XCTAssertEqual(FavoritesSync.decide(local: same, hasSynced: true, cloud: cloud, now: t(5)), .keep)
    }

    /// Was hochgeladen wird, kommt genauso zurück, sonst hielte sich jedes Gerät für neuer. Ältere Versionen lesen dasselbe Format.
    func testCloudFormatKeepsTheTime() throws {
        let list = FavoriteSongs(songs: [FavoriteSong(song: SongName(title: "A", artist: "B"), track: nil, added: CloudJSON.now())], modified: CloudJSON.now())
        let data = try XCTUnwrap(CloudJSON.encode(list))
        XCTAssertEqual(CloudJSON.decode(FavoriteSongs.self, from: data), list)
        let old = #"{"songs":[],"modified":1700000000123}"#
        XCTAssertEqual(CloudJSON.decode(FavoriteSongs.self, from: Data(old.utf8))?.modified, Date(timeIntervalSince1970: 1_700_000_000.123))
        XCTAssertNil(CloudJSON.encode(String(repeating: "x", count: 1_000_001)))        // mehr nimmt iCloud nicht an
    }

    func testNoticeGoesOnceTheSongWasPlayed() {
        let song = FavoriteAlerts.Song(name: SongName(title: "A", artist: "B"), time: 100, end: 300)
        XCTAssertTrue(song.needsNotice(at: 50, shownWhilePlaying: false))
        XCTAssertFalse(song.needsNotice(at: 100, shownWhilePlaying: false))      // läuft
        XCTAssertTrue(song.needsNotice(at: 310, shownWhilePlaying: false))       // ausgelassen
        XCTAssertTrue(song.needsNotice(at: 200, shownWhilePlaying: true))
        XCTAssertFalse(song.needsNotice(at: 310, shownWhilePlaying: true))       // vorbei
        XCTAssertTrue(FavoriteAlerts.Song(name: song.name, time: 100).isPlaying(at: 9999))
    }
}

final class SongSortTests: XCTestCase {
    func testSortsLikeAppleMusic() {
        let songs = [SongName(title: "b", artist: "Zoe"), SongName(title: "C", artist: nil), SongName(title: "a", artist: "anna"),
                     SongName(title: "D", artist: "Anna")]
        func titles(_ sort: SongSort, _ played: [(song: SongName, date: Date)] = []) -> [String] {
            sort.sorted(songs, name: { $0 }, played: { played }).map(\.title)
        }
        XCTAssertEqual(titles(.added), ["b", "C", "a", "D"])
        XCTAssertEqual(titles(.title), ["a", "b", "C", "D"])
        XCTAssertEqual(titles(.artist).last, "C", "ohne Interpret ans Ende")
        XCTAssertEqual(titles(.artist)[2], "b")
        // Der neueste zählt; nie Gespieltes bleibt in der bisherigen Folge am Ende.
        let played = [(song: SongName(title: "B (Live)", artist: "Zoe"), date: Date(timeIntervalSince1970: 10)),
                      (song: SongName(title: "D", artist: "Anna feat. Zoe"), date: Date(timeIntervalSince1970: 20)),
                      (song: SongName(title: "b", artist: "Zoe"), date: Date(timeIntervalSince1970: 30)),
                      (song: SongName(title: "a", artist: "Jemand anderes"), date: Date(timeIntervalSince1970: 40))]
        XCTAssertEqual(titles(.lastPlayed, played), ["b", "D", "C", "a"])
    }

    func testLastPlayedFindsTheSongByItsShazamID() {
        let songs = [SongName(title: "Eins", artist: "A"), SongName(title: "Zwei", artist: "B", shazamID: "7")]
        let played = [(song: SongName(title: "Two", artist: "B", shazamID: "7"), date: Date())]
        XCTAssertEqual(SongSort.lastPlayed.sorted(songs, name: { $0 }, played: { played }).map(\.title), ["Zwei", "Eins"])
    }
}
