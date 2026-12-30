import XCTest
@testable import SmartRadioCore

/// Treffer der Sendersuche und die Reihenfolge der Liste.
final class StationSearchTests: XCTestCase {
    private func hit(_ codec: String, url: String = "http://example.com/live", bitrate: Int = 128, hls: Int = 0) throws -> RadioBrowserStation {
        let json = """
        {"stationuuid":"42","name":" Test FM ","url_resolved":"\(url)","codec":"\(codec)","bitrate":\(bitrate),
         "favicon":"http://example.com/logo.png","country":"Germany","votes":7,"hls":\(hls),"unbekannt":true}
        """
        return try JSONDecoder().decode(RadioBrowserStation.self, from: Data(json.utf8))
    }

    func testOffersOnlyWhatThePlayerCanPlay() throws {
        for codec in ["MP3", "AAC", "AAC+", "OGG", "OPUS", "FLAC", "UNKNOWN", ""] { XCTAssertTrue(try hit(codec).isSupported, codec) }
        XCTAssertFalse(try hit("AAC,H.264").isSupported)
        XCTAssertFalse(try hit("MP3", url: "").isSupported)
    }

    func testLongNamesBreakAtTheDashOrBeforeTheBracket() {
        XCTAssertEqual(nameInTwoLines("Paper Lanterns (Extended Midnight Mix)"), "Paper Lanterns\n(Extended Midnight Mix)")
        XCTAssertEqual(nameInTwoLines("The Velvet Otters feat. Marlow Finch"), "The Velvet Otters\nfeat. Marlow Finch")
        XCTAssertNil(nameInTwoLines("(Untitled)"))
        XCTAssertEqual(nameInTwoLines("Klassik Radio - Klassik am Morgen"), "Klassik Radio -\nKlassik am Morgen")
        XCTAssertEqual(nameInTwoLines("SWR – Kultur – Das ganze Programm"), "SWR – Kultur –\nDas ganze Programm")
        XCTAssertNil(nameInTwoLines("Mitteldeutscher Rundfunk Klassik-Radio"))
    }

    func testDetailsNameFormatBitrateAndCountry() throws {
        XCTAssertEqual(try hit("MP3").details, "MP3 · 128 kbit/s · Germany")
        XCTAssertEqual(try hit("AAC", bitrate: 0, hls: 1).details, "AAC HLS · Germany")
        XCTAssertEqual(try hit("UNKNOWN", bitrate: 0).details, "? · Germany")
        XCTAssertEqual(try hit("", bitrate: 0, hls: 1).details, "HLS · Germany")
    }

    func testHitBecomesAStation() throws {
        let station = try XCTUnwrap(hit("MP3").makeProfile(folder: "Pop"))
        XCTAssertEqual(station.id, "rb-42")
        XCTAssertEqual(station.name, "Test FM")
        XCTAssertEqual(station.folder, "Pop")
        XCTAssertEqual(station.artworkURL?.absoluteString, "https://example.com/logo.png")      // iOS lädt Bilder nur verschlüsselt
        XCTAssertNil(try hit("MP3", url: "").makeProfile(folder: nil))
    }

    private func station(_ id: String, delays: [Double]? = nil, url: String? = nil) -> StationProfile {
        var station = StationProfile(id: id, name: id, streamURL: URL(string: url ?? "http://example.com/\(id)")!)
        station.titleDelays = delays
        return station
    }

    func testReorderingLeavesTheOthersInPlace() {
        let list = ["a", "x", "b", "c"].map { station($0) }
        XCTAssertEqual(list.reordered(["c", "a", "b"]).map(\.id), ["c", "x", "a", "b"])
        XCTAssertEqual(list.reordered(["c", "weg"]).map(\.id), ["a", "x", "b", "c"])
    }

    func testMovingNextToAnotherStation() {
        let ids = ["a", "b", "c"]
        XCTAssertEqual(ids.moving("c", nextTo: "a", after: false), ["c", "a", "b"])
        XCTAssertEqual(ids.moving("a", nextTo: "b", after: true), ["b", "a", "c"])
        XCTAssertEqual(ids.moving("a", nextTo: "a", after: true), ids)
        XCTAssertEqual(ids.moving("a", nextTo: "weg", after: true), ids)
        XCTAssertEqual(ids.moving("weg", nextTo: "a", after: true), ids)
    }

    func testLearnedDelaysStayWithTheSameStream() {
        let known = [station("a", delays: [3]), station("b", delays: [4]), station("c", delays: [5])]
        let new = [station("a"), station("b", url: "http://example.com/neu"), station("c", delays: [9])]
        XCTAssertEqual(new.keepingTitleDelays(from: known).map(\.titleDelays), [[3], nil, [9]])
    }

    func testOldStationFilesStayReadable() throws {
        let json = #"{"id":"a","name":"A","streamURL":"http://example.com/a"}"#
        let station = try JSONDecoder().decode(StationProfile.self, from: Data(json.utf8))
        XCTAssertFalse(station.isFavorite)
        XCTAssertNil(station.folder)
    }

    /// Der Haken gilt nur, solange der Sender in der Liste steht: Nach dem Löschen lässt er sich wieder hinzufügen.
    func testDeletedStationCanBeAddedAgain() throws {
        let result = try hit("MP3")
        XCTAssertNil(result.station(in: []))
        var stations = [try XCTUnwrap(result.makeProfile(folder: nil))]
        XCTAssertNotNil(result.station(in: stations))
        stations[0].id = "custom"                                // von Hand mit derselben Adresse angelegt
        XCTAssertNotNil(result.station(in: stations))
        stations.removeAll()
        XCTAssertNil(result.station(in: stations))
    }
}
