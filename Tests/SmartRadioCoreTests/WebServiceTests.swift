import XCTest
@testable import SmartRadioCore

/// GitHub, radio-browser.info und Apple Music, ohne Netz.
final class WebServiceTests: XCTestCase {
    /// Beantwortet jede Anfrage einer Sitzung selbst.
    private final class Stub: URLProtocol {
        nonisolated(unsafe) static var answer: (URLRequest) -> (status: Int, body: Data) = { _ in (404, Data()) }
        nonisolated(unsafe) static var requests: [URLRequest] = []

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            Self.requests.append(request)
            let (status, body) = Self.answer(request)
            // Negativ: keine Antwort, sondern dieser `URLError`.
            if status < 0 { return client!.urlProtocol(self, didFailWithError: URLError(.init(rawValue: status))) }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!,
                                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    private func session(_ answer: @escaping (URLRequest) -> (status: Int, body: Data)) -> URLSession {
        Stub.requests = []
        Stub.answer = answer
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        return URLSession(configuration: config)
    }

    // MARK: Sendersuche

    func testStationSearchAsksForTheNameAndTheMostPopular() async throws {
        let station = #"{"stationuuid":"u","name":" Test FM ","url_resolved":"https://example.com/live","codec":"MP3","bitrate":128,"favicon":"http://example.com/a.png","country":"Germany","votes":3,"hls":0}"#
        let found = try await RadioBrowser.search("Jazz & Soul", limit: 5, session: session { _ in (200, Data("[\(station)]".utf8)) })
        XCTAssertEqual(found.map(\.id), ["u"])
        let items = URLComponents(url: try XCTUnwrap(Stub.requests.first?.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value) }),
                       ["name": "Jazz & Soul", "limit": "5", "hidebroken": "true", "order": "votes", "reverse": "true"])
        let profile = found[0].makeProfile(folder: "F")
        XCTAssertEqual(profile?.name, "Test FM")
        XCTAssertEqual(profile?.artworkURL?.absoluteString, "https://example.com/a.png")
        XCTAssertEqual(profile?.folder, "F")
    }

    /// Ist ein Server des Verzeichnisses nicht erreichbar, springt ein anderer ein und bleibt es für die nächste Suche.
    func testStationSearchFallsBackToAnotherServer() async throws {
        let all = "all.api.radio-browser.info", a = "a.api.radio-browser.info", b = "b.api.radio-browser.info"
        let list = Data(#"[{"name":"\#(a)"},{"name":"\#(b)"},{"name":"\#(b)"},{"name":"example.com"}]"#.utf8)
        func start(with name: String) { RadioBrowser.server.withLock { $0 = name } }
        defer { start(with: "de1.api.radio-browser.info") }
        func hosts() -> [String?] { Stub.requests.map { $0.url?.host } }

        for failure in [500, URLError.Code.timedOut.rawValue, URLError.Code.cannotFindHost.rawValue] {
            start(with: a)
            let web = session { $0.url?.host == all ? (200, list) : $0.url?.host == a ? (failure, Data()) : (200, Data("[]".utf8)) }
            _ = try await RadioBrowser.search("Jazz", session: web)
            XCTAssertEqual(hosts(), [a, all, b])
            _ = try await RadioBrowser.search("Soul", session: web)
            XCTAssertEqual(hosts(), [a, all, b, b])
        }

        // Ohne Serverliste die bekannten Server.
        start(with: a)
        _ = try await RadioBrowser.search("Jazz", session: session { [a, all].contains($0.url?.host) ? (500, Data()) : (200, Data("[]".utf8)) })
        XCTAssertEqual(hosts().count, 3)
        XCTAssertTrue(["de1", "fi1", "at1"].contains { hosts().last == "\($0).api.radio-browser.info" })

        // Antwortet keiner, kommt der Fehler an; ohne Internet sofort.
        for (failure, expected) in [(URLError.Code.timedOut, [a, all, b]), (.notConnectedToInternet, [a])] {
            start(with: a)
            do {
                _ = try await RadioBrowser.search("Jazz", session: session { $0.url?.host == all ? (200, list) : (failure.rawValue, Data()) })
                XCTFail("kein Fehler")
            } catch { XCTAssertEqual((error as? URLError)?.code, failure) }
            XCTAssertEqual(hosts(), expected)
        }
    }

    // MARK: Updates

    #if os(macOS)
    private let current = AppVersion("1.0.0")!

    func testUpdateCheck() async throws {
        let release = #"{"tag_name":"v1.1.0","assets":[{"name":"SmartRadioPlayer-1.1.0.zip","browser_download_url":"https://example.com/a.zip"}]}"#
        let update = try await Updates.check(current: current, session: session { _ in (200, Data(release.utf8)) })
        XCTAssertEqual(update?.version, AppVersion("1.1.0"))
        XCTAssertEqual(Stub.requests.map(\.url), [Updates.latestRelease])
        let none = try await Updates.check(current: current, session: session { _ in (404, Data()) })
        XCTAssertNil(none)      // noch kein Release
        do {
            _ = try await Updates.check(current: current, session: session { _ in (500, Data()) })
            XCTFail("kein Fehler")
        } catch { XCTAssertEqual(error as? UpdateError, .server(500)) }
    }

    func testFailedDownloadLeavesNothingBehind() async throws {
        let update = AvailableUpdate(version: current, download: URL(string: "https://example.com/a.zip")!, page: Updates.releasesPage, notes: "")
        func folders() throws -> Set<String> {
            Set(try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { $0.hasPrefix("SmartRadioPlayer-update-") })
        }
        let before = try folders()
        for (status, expected) in [(500, UpdateError.server(500)), (200, .unpack)] {
            do {
                _ = try await Updates.download(update, like: Bundle.main.bundleURL, session: session { _ in (status, Data("kein Zip".utf8)) })
                XCTFail("kein Fehler")
            } catch { XCTAssertEqual(error as? UpdateError, expected) }
        }
        XCTAssertEqual(try folders(), before)
    }

    func testUpdateNeedsAWritableFolder() {
        let app = URL(fileURLWithPath: "/System/Test.app")
        XCTAssertThrowsError(try Updates.startSwap(old: app, new: app, pid: 1, cleanup: nil)) {
            XCTAssertEqual($0 as? UpdateError, .notWritable("/System"))
        }
        let errors: [UpdateError] = [.server(500), .unpack, .notThisApp, .wrongVersion, .unsignedRunning, .badSignature, .notWritable("/System")]
        XCTAssertEqual(Set(errors.compactMap(\.errorDescription)).count, errors.count)      // jeder Fehler sagt etwas Eigenes
    }
    #endif

    // MARK: Apple Music

    /// Eine Mediathek mit einer Playlist, soweit die App sie nutzt.
    private actor Library {
        struct Playlist { var name: String; var songs: [String] }
        var playlists: [String: Playlist] = [:]
        var catalog: Set<String>
        var posts = 0
        /// Ab der wievielten Änderung Apple ablehnt.
        var failsFrom = Int.max

        init(catalog: some Sequence<String>) { self.catalog = Set(catalog) }

        func add(_ id: String, _ name: String, songs: [String]) { playlists[id] = Playlist(name: name, songs: songs) }
        func delete(_ id: String) { playlists[id] = nil }
        func fail(from post: Int) { failsFrom = post }

        func answer(_ request: URLRequest) throws -> (data: Data, status: Int) {
            let url = request.url!
            let path = url.pathComponents.dropFirst(2).joined(separator: "/")      // ohne „/v1“
            func list(_ items: [[String: Any]], next: String? = nil) throws -> (Data, Int) {
                var body: [String: Any] = ["data": items]
                body["next"] = next
                return (try JSONSerialization.data(withJSONObject: body), 200)
            }
            func song(_ id: String) -> [String: Any] {
                ["id": id, "attributes": ["name": "Song \(id)", "artistName": "Band", "playParams": ["catalogId": id]]]
            }
            if request.httpMethod == "POST" {
                posts += 1
                if posts >= failsFrom { return (Data(), 500) }
                let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any] ?? [:]
                func ids(_ tracks: Any?) -> [String] { ((tracks as? [String: Any])?["data"] as? [[String: String]] ?? []).compactMap { $0["id"] } }
                if path == "me/library/playlists" {
                    let name = (body["attributes"] as? [String: String])?["name"] ?? ""
                    add("p.neu", name, songs: ids((body["relationships"] as? [String: Any])?["tracks"]))
                    return try list([["id": "p.neu"]])
                }
                playlists[url.pathComponents[5]]?.songs += ids(body)
                return (Data(), 204)
            }
            if path == "catalog/de/songs" {
                let ids = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "ids" }?.value ?? ""
                return try list(ids.split(separator: ",").map(String.init).filter(catalog.contains).map(song))
            }
            if path == "me/library/playlists" {
                // Zwei Seiten: erst eine fremde, die man nicht ändern kann.
                if url.query?.contains("offset") != true {
                    return try list([["id": "p.fremd", "attributes": ["name": "Radio", "canEdit": false]]], next: "/v1/me/library/playlists?offset=1")
                }
                return try list(playlists.map { ["id": $0.key, "attributes": ["name": $0.value.name, "canEdit": true]] })
            }
            guard let playlist = playlists[url.pathComponents[5]] else { return (Data(), 404) }
            if path.hasSuffix("/tracks") { return playlist.songs.isEmpty ? (Data(), 404) : try list(playlist.songs.map(song)) }
            return try list([["id": url.pathComponents[5]]])
        }
    }

    private func with<Result>(_ library: Library, _ body: () async throws -> Result) async throws -> Result {
        try await AppleMusicPlaylist.$server.withValue(.init(checkAccess: {}, country: { "de" }, respond: { try await library.answer($0) })) {
            try await body()
        }
    }

    private func heard(_ ids: [String]) -> [AppleMusicPlaylist.Heard] {
        ids.enumerated().map { .init(id: $1, date: Date(timeIntervalSince1970: Double($0))) }
    }

    /// Nachsehen und gleich hinzufügen, wie nach der Antwort „Hinzufügen“.
    private func addAll(_ songs: [AppleMusicPlaylist.Heard], names: [String], memory: AppleMusicPlaylist.Memory?) async throws -> AppleMusicPlaylist.Outcome {
        try await AppleMusicPlaylist.add(AppleMusicPlaylist.plan(songs: songs, names: names, description: "", memory: memory))
    }

    func testPlaylistPlanCountsWithoutChangingAnything() async throws {
        let library = Library(catalog: ["1", "2", "3"])
        await library.add("p.alt", "Radio", songs: ["1"])
        try await with(library) {
            // „1“ steht schon darin, „9“ gibt es nicht.
            let plan = try await AppleMusicPlaylist.plan(songs: heard(["1", "2", "3", "9"]), names: ["Radio"], description: "", memory: nil)
            XCTAssertEqual(plan.count, 2)
            let posts = await library.posts
            XCTAssertEqual(posts, 0)
            let outcome = try await AppleMusicPlaylist.add(plan)
            XCTAssertEqual(outcome.added, 2)
            XCTAssertEqual(outcome.unavailable, 1)
            let nothing = try await AppleMusicPlaylist.plan(songs: heard(["1", "2", "3"]), names: ["Radio"], description: "", memory: outcome.memory)
            XCTAssertEqual(nothing.count, 0)
        }
    }

    func testSongIsAddedAgainOnlyWhenAsked() async throws {
        let library = Library(catalog: ["1"])
        await library.add("p.alt", "Radio", songs: ["1"])
        try await with(library) {
            let first = try await AppleMusicPlaylist.add(song: "1", names: ["Radio"], description: "", memory: nil)
            XCTAssertFalse(first.added)
            var songs = await library.playlists["p.alt"]?.songs
            XCTAssertEqual(songs, ["1"])
            let again = try await AppleMusicPlaylist.add(song: "1", again: true, names: ["Radio"], description: "", memory: first.memory)
            XCTAssertTrue(again.added)
            songs = await library.playlists["p.alt"]?.songs
            XCTAssertEqual(songs, ["1", "1"])
        }
    }

    func testPlaylistIsCreatedOnceAndThenOnlyGrows() async throws {
        let library = Library(catalog: ["1", "2", "3"])
        try await with(library) {
            let first = try await addAll(heard(["1", "2", "1", "9"]), names: ["Radio"], memory: nil)
            XCTAssertEqual(first.added, 2)
            XCTAssertEqual(first.unavailable, 1)
            let songs = await library.playlists["p.neu"]?.songs
            XCTAssertEqual(songs, ["1", "2"])

            let again = try await addAll(heard(["1", "2"]), names: ["Radio"], memory: first.memory)
            XCTAssertEqual(again.added, 0)
            let more = try await addAll(heard(["1", "2", "3"]), names: ["Radio"], memory: again.memory)
            XCTAssertEqual(more.added, 1)
            let all = await library.playlists
            XCTAssertEqual(all.count, 1)
            XCTAssertEqual(all["p.neu"]?.songs, ["1", "2", "3"])
        }
    }

    func testPlaylistOfAnotherDeviceIsFoundByName() async throws {
        let library = Library(catalog: ["1", "2"])
        await library.add("p.alt", "My Radio Songs", songs: ["1"])
        try await with(library) {
            let outcome = try await addAll(heard(["1", "2"]), names: ["Radio", "My Radio Songs"], memory: nil)
            XCTAssertEqual(outcome.memory?.id, "p.alt")
            XCTAssertEqual(outcome.added, 1)      // „1“ steht schon darin
            // Gelöscht, und das letzte Hinzufügen ist lange her: neu anlegen.
            await library.delete("p.alt")
            let new = try await AppleMusicPlaylist.add(song: "1", names: ["Radio"], description: "",
                                                       memory: .init(id: "p.alt", lastUsed: Date(timeIntervalSinceNow: -3600)))
            XCTAssertEqual(new.memory.id, "p.neu")
            XCTAssertTrue(new.added)
            let twice = try await AppleMusicPlaylist.add(song: "1", names: ["Radio"], description: "", memory: new.memory)
            XCTAssertFalse(twice.added)
        }
    }

    /// Alles andere ist schon in der Playlist, und der eine neue Song ist hier nicht zu haben: kein Fehler, und er wird nicht wieder gesucht.
    func testOnlyNewSongIsUnavailable() async throws {
        let library = Library(catalog: ["1"])
        try await with(library) {
            let first = try await addAll(heard(["1"]), names: ["Radio"], memory: nil)
            let second = try await addAll(heard(["1", "x"]), names: ["Radio"], memory: first.memory)
            XCTAssertEqual(second.added, 0)
            XCTAssertEqual(second.unavailable, 1)
            let third = try await addAll(heard(["1", "x"]), names: ["Radio"], memory: second.memory)
            XCTAssertEqual(third.unavailable, 0)
        }
    }

    func testSearchKeepsSpecialCharacters() {
        let url = RadioBrowser.searchURL("Radio+ R&B 90s", limit: 60, server: "de1.api.radio-browser.info").absoluteString
        XCTAssertTrue(url.contains("name=Radio%2B%20R%26B%2090s&"), url)
    }

    func testPlaylistErrors() async throws {
        let library = Library(catalog: (0..<150).map(String.init))
        try await with(library) {
            for single in [true, false] {
                do {
                    if single {
                        _ = try await AppleMusicPlaylist.add(song: "x", names: ["Radio"], description: "", memory: nil)
                    } else {
                        _ = try await addAll(heard(["x"]), names: ["Radio"], memory: nil)
                    }
                    XCTFail("kein Fehler")
                } catch { XCTAssertEqual(error as? AppleMusicPlaylist.Failure, .noSongs) }
            }
            // Nach den ersten 100 antwortet Apple nicht mehr: Die übrigen kommen beim nächsten Mal.
            await library.fail(from: 2)
            let all = heard((0..<150).map(String.init))
            let part = try await addAll(all, names: ["Radio"], memory: nil)
            XCTAssertEqual(part.added, 100)
            XCTAssertFalse(part.complete)
            await library.fail(from: .max)
            let rest = try await addAll(all, names: ["Radio"], memory: part.memory)
            XCTAssertEqual(rest.added, 50)
            XCTAssertTrue(rest.complete)
        }
    }
}
