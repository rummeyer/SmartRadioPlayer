import XCTest
@testable import SmartRadioCore

/// Zwei Geräte an einem Store, ohne iCloud.
@MainActor
final class CloudSyncTests: XCTestCase {
    private final class Store: CloudStore {
        var values: [String: Any] = [:]
        var dictionaryRepresentation: [String: Any] { values }
        func data(forKey key: String) -> Data? { values[key] as? Data }
        func object(forKey key: String) -> Any? { values[key] }
        func set(_ value: Any?, forKey key: String) { values[key] = value }
        func synchronize() -> Bool { true }
        /// Wie iCloud, wenn ein anderes Gerät etwas geändert hat.
        func changed(_ reason: Int = NSUbiquitousKeyValueStoreServerChange) {
            NotificationCenter.default.post(name: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: self,
                                            userInfo: [NSUbiquitousKeyValueStoreChangeReasonKey: reason])
        }
    }

    private var suites: [String] = []
    private var folders: [URL] = []

    private func defaults() -> UserDefaults {
        suites.append("CloudSyncTests-\(UUID().uuidString)")
        return UserDefaults(suiteName: suites.last!)!
    }

    private func folder() -> URL {
        folders.append(FileManager.default.temporaryDirectory.appendingPathComponent("CloudSyncTests-\(UUID().uuidString)"))
        return folders.last!
    }

    override func tearDown() async throws {
        for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) }
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
    }

    private func station(_ id: String, added: Date? = Date(timeIntervalSince1970: 1_790_000_000)) -> StationProfile {
        var station = StationProfile(id: id, name: id, streamURL: URL(string: "http://example.com/\(id)")!)
        station.added = added
        return station
    }

    func testLibraryReachesTheOtherDevice() {
        let store = Store()
        let (macFolder, padFolder) = (folder(), folder())
        var received: [SyncedLibrary] = []
        let mac = LibrarySync(store: store, defaults: defaults(), directory: macFolder) { _ in XCTFail("Eigenes kommt nicht zurück") }
        let pad = LibrarySync(store: store, defaults: defaults(), directory: padFolder) { received.append($0) }
        mac.start()
        XCTAssertTrue(store.values.isEmpty)      // eine leere Liste lädt niemand hoch

        StationProfile.saveLibrary(stations: [station("a")], folders: ["F"], in: macFolder)
        mac.libraryDidChange(stations: [station("a")], folders: ["F"])
        store.changed()
        XCTAssertEqual(received.map(\.stations), [[station("a")]])
        let saved = StationProfile.loadLibrary(from: padFolder)
        XCTAssertEqual(saved.stations, [station("a")])
        XCTAssertEqual(saved.folders, ["F"])
        store.changed()      // nichts Neues
        XCTAssertEqual(received.count, 1)
        withExtendedLifetime(pad) {}
    }

    func testFirstSyncKeepsTheStationsOfBothDevices() {
        let store = Store()
        // Von einer älteren App-Version hochgeladen, ohne „Hinzugefügt am“: Auch in der iCloud wird es nachgetragen.
        store.values["library"] = CloudJSON.encode(SyncedLibrary(stations: [station("a", added: nil)], folders: [], modified: CloudJSON.now()))
        let folder = folder()
        StationProfile.saveLibrary(stations: [station("b")], folders: ["F"], in: folder)
        var received: SyncedLibrary?
        let sync = LibrarySync(store: store, defaults: defaults(), directory: folder) { received = $0 }
        sync.start()
        XCTAssertEqual(received?.stations.map(\.id), ["a", "b"])
        let cloud = store.data(forKey: "library").flatMap { CloudJSON.decode(SyncedLibrary.self, from: $0) }
        XCTAssertEqual(cloud, received)
        XCTAssertFalse(cloud?.stations.contains { $0.added == nil } ?? true)
    }

    /// Neues Gerät: Der erste Sender kommt dazu, bevor die Daten aus der iCloud da sind. Er darf die Liste der anderen nicht ersetzen.
    func testStationAddedBeforeTheFirstCloudDataIsMerged() {
        let store = Store()
        let folder = folder()
        var received: SyncedLibrary?
        let sync = LibrarySync(store: store, defaults: defaults(), directory: folder) { received = $0 }
        sync.start()
        StationProfile.saveLibrary(stations: [station("neu")], folders: [], in: folder)
        sync.libraryDidChange(stations: [station("neu")], folders: [])
        let older = CloudJSON.now().addingTimeInterval(-86400)
        store.values["library"] = CloudJSON.encode(SyncedLibrary(stations: [station("a"), station("b")], folders: ["F"], modified: older))
        store.changed(NSUbiquitousKeyValueStoreInitialSyncChange)
        XCTAssertEqual(received?.stations.map(\.id), ["a", "b", "neu"])
        XCTAssertEqual(received?.folders, ["F"])
        let cloud = store.data(forKey: "library").flatMap { CloudJSON.decode(SyncedLibrary.self, from: $0) }
        XCTAssertEqual(cloud, received)
    }

    /// Eine beschädigte Datei sieht leer aus. Sie bleibt liegen, und die Sender kommen aus der iCloud zurück.
    func testDamagedLibraryComesBackFromTheCloud() throws {
        let store = Store(), folder = folder()
        var received: SyncedLibrary?
        let sync = LibrarySync(store: store, defaults: defaults(), directory: folder) { received = $0 }
        StationProfile.saveLibrary(stations: [station("a"), station("b")], folders: [], in: folder)
        sync.libraryDidChange(stations: [station("a"), station("b")], folders: [])
        let file = folder.appendingPathComponent("stations.json")
        try Data("[{\"id\": \"a\"".utf8).write(to: file)
        sync.start()
        XCTAssertEqual(received?.stations.map(\.id), ["a", "b"])
        XCTAssertEqual(StationProfile.loadLibrary(from: folder).stations.map(\.id), ["a", "b"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path + ".bad"))
    }

    /// Erst nach dem ersten Daumen bei iCloud angemeldet: Die Songs der anderen Geräte kommen dazu, statt zu verschwinden.
    func testSongLikedBeforeTheFirstCloudDataIsMerged() {
        let store = Store()
        var songs = FavoriteSongs()
        let sync = FavoritesSync(store: store, defaults: defaults(), local: { songs }) { songs = $0 }
        let (a, b) = (SongName(title: "A", artist: "Band"), SongName(title: "B", artist: "Band"))
        songs.toggle(a, track: nil, now: CloudJSON.now())
        sync.didChange(songs)
        var other = FavoriteSongs()
        other.toggle(b, track: nil, now: CloudJSON.now().addingTimeInterval(-86400))
        store.values["favoriteSongs"] = CloudJSON.encode(other)
        store.changed(NSUbiquitousKeyValueStoreInitialSyncChange)
        XCTAssertTrue(songs.contains(a) && songs.contains(b))
        let cloud = store.data(forKey: "favoriteSongs").flatMap { CloudJSON.decode(FavoriteSongs.self, from: $0) }
        XCTAssertEqual(cloud?.songs.count, 2)
    }

    /// Vor dem ersten Abgleich angelegte Sender lädt der erste Start hoch.
    func testExistingLibraryIsUploadedOnStart() {
        let store = Store()
        let folder = folder()
        StationProfile.saveLibrary(stations: [station("a")], folders: [], in: folder)
        LibrarySync(store: store, defaults: defaults(), directory: folder) { _ in }.start()
        XCTAssertNotNil(store.data(forKey: "library"))
    }

    func testFavoritesReachTheOtherDeviceAndMergeTheFirstTime() {
        let store = Store()
        var macSongs = FavoriteSongs(), padSongs = FavoriteSongs()
        let mac = FavoritesSync(store: store, defaults: defaults(), local: { macSongs }) { macSongs = $0 }
        let pad = FavoritesSync(store: store, defaults: defaults(), local: { padSongs }) { padSongs = $0 }
        let (a, b) = (SongName(title: "A", artist: "Band"), SongName(title: "B", artist: "Band"))
        macSongs.toggle(a, track: nil, now: Date(timeIntervalSince1970: 1000))
        padSongs.toggle(b, track: nil, now: Date(timeIntervalSince1970: 2000))
        mac.start()
        pad.start()
        XCTAssertTrue(padSongs.contains(a) && padSongs.contains(b))
        store.changed()
        XCTAssertTrue(macSongs.contains(a) && macSongs.contains(b))

        macSongs.remove(a, now: CloudJSON.now().addingTimeInterval(1))
        mac.didChange(macSongs)
        store.changed()
        XCTAssertFalse(padSongs.contains(a))
        XCTAssertTrue(padSongs.contains(b))
    }

    func testStatisticsAddUpAndClearEverywhere() {
        let store = Store()
        var cleared = 0
        let mac = StatsSync(store: store, defaults: defaults(), onReset: { XCTFail("Löscht selbst") }, onChange: {})
        let pad = StatsSync(store: store, defaults: defaults(), onReset: { cleared += 1 }, onChange: {})
        var stats = ListeningStats()
        stats.listened(60, station: "SWR3")
        mac.didChange(stats)
        pad.didChange(stats)
        store.changed()
        XCTAssertEqual(mac.others.count, 1)      // nur die andere, nicht die eigene
        XCTAssertEqual(pad.others.first?.total(days: nil).seconds, 60)

        mac.reset(ListeningStats())
        XCTAssertTrue(mac.others.isEmpty)
        store.changed()
        XCTAssertEqual(cleared, 1)
        XCTAssertTrue(mac.others.isEmpty)        // das andere Gerät hat seine alte Statistik noch nicht ersetzt
        store.changed()
        XCTAssertEqual(cleared, 1)               // nur einmal löschen
        pad.didChange(ListeningStats())
        store.changed()
        XCTAssertEqual(mac.others.count, 1)
    }

    /// Ein Gerät mit seiner Liste, wie der Player sie hält.
    @MainActor private final class Device {
        var list = SkipList()
        var received = 0
        private(set) var sync: SkipListSync!

        init(_ store: Store) {
            sync = SkipListSync(store: store, local: { [weak self] in self?.list ?? SkipList() }) { [weak self] in
                self?.list = $0
                self?.received += 1
            }
        }

        func change(_ edit: (inout SkipList) -> Void) {
            edit(&list)
            sync.reconcile()
        }
    }

    func testDislikedSongsMeetOnBothDevices() {
        let store = Store()
        let mac = Device(store), phone = Device(store)
        let one = SongName(title: "Eins", artist: "A"), two = SongName(title: "Zwei", artist: "B"), three = SongName(title: "Drei", artist: "C")
        // Beide haben schon Songs, bevor sie sich das erste Mal sehen.
        mac.list.mark(one)
        phone.list.mark(two)
        mac.sync.start()
        phone.sync.start()
        store.changed()
        XCTAssertEqual(mac.list, phone.list)
        XCTAssertEqual(Set(mac.list.blocked.map(\.song)), [one, two])

        // Beide ändern gleichzeitig etwas: Nichts geht verloren.
        mac.list.forget(one)
        phone.list.mark(three)
        mac.sync.reconcile()
        phone.sync.reconcile()
        store.changed()
        XCTAssertEqual(mac.list, phone.list)
        XCTAssertEqual(Set(phone.list.blocked.map(\.song)), [two, three])

        // Danach ist Ruhe.
        let received = (mac.received, phone.received)
        store.changed()
        store.changed()
        XCTAssertEqual(mac.received, received.0)
        XCTAssertEqual(phone.received, received.1)
    }

    /// Titel ohne Buchstaben („÷“, kaputte Umlaute) dürfen sich beim Abgleich nicht vermehren.
    func testTitlesWithoutLettersStayOneEntry() {
        let store = Store()
        let mac = Device(store), phone = Device(store)
        for title in ["???", "÷"] {
            for device in [mac, phone] {
                device.change { $0.skipped(SongName(title: title, artist: "A")) }
                store.changed()
            }
        }
        for i in 1...5 { mac.change { $0.skipped(SongName(title: "Lied \(i)", artist: "B")) } }
        store.changed()
        XCTAssertEqual(mac.list.entries.count, 7)
        XCTAssertEqual(mac.list, phone.list)
        XCTAssertFalse(SongName(title: "???", artist: "A").isSameSong(as: SongName(title: "÷", artist: "A")))
        mac.change { $0.skipped(SongName(title: "÷", artist: "A")) }
        XCTAssertTrue(mac.list.blocks(SongName(title: "÷", artist: "A")))
    }

    func testSkipsOnTwoDevicesAddUp() {
        let store = Store()
        let mac = Device(store), phone = Device(store)
        let song = SongName(title: "Lied", artist: "A")
        mac.change { $0.skipped(song) }
        store.changed()
        phone.change { $0.skipped(SongName(title: "Lied (Remix)", artist: "A & B")) }
        store.changed()
        XCTAssertFalse(mac.list.blocks(song))
        mac.change { $0.skipped(song) }
        store.changed()
        XCTAssertTrue(phone.list.blocks(song))
        XCTAssertEqual(phone.list.entries.count, 1)
    }

    /// Das Gerät, dessen Uhr nachgeht, darf einen Song trotzdem zurückholen.
    func testPlayAgainWinsDespiteAWrongClock() {
        let store = Store()
        let mac = Device(store), phone = Device(store)
        let song = SongName(title: "Lied", artist: "A")
        mac.change { $0.mark(song, now: Date(timeIntervalSinceNow: 3600)) }
        store.changed()
        phone.change { $0.forget(song) }
        store.changed()
        XCTAssertFalse(mac.list.blocks(song))
        XCTAssertFalse(phone.list.blocks(song))
    }

    func testUnreadableSkipListInTheCloudIsKept() {
        let store = Store()
        store.values["skipList"] = Data("neuer".utf8)
        let mac = Device(store)
        mac.change { $0.mark(SongName(title: "Lied", artist: "A")) }
        XCTAssertEqual(store.values["skipList"] as? Data, Data("neuer".utf8))
        XCTAssertEqual(mac.list.blocked.count, 1)
    }

    /// Einträge aus 1.2: ohne Zeitpunkt. Was auf einem Gerät galt, gilt weiter; volle Listen dürfen nicht hängen.
    func testOldAndFullSkipLists() throws {
        func old(_ range: Range<Int>, marked: Bool) throws -> SkipList {
            let json = range.map { #"{"song":{"title":"Lied \#($0)","artist":"A"},"marked":\#(marked),"skips":1}"# }.joined(separator: ",")
            return SkipList(entries: try JSONDecoder().decode([SkipList.Entry].self, from: Data("[\(json)]".utf8)))
        }
        let mac = try old(0..<1000, marked: false), phone = try old(500..<1500, marked: true)
        let start = Date()
        let merged = mac.merged(with: phone)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        XCTAssertEqual(merged, phone.merged(with: mac))
        XCTAssertEqual(merged.entries.count, 1000)
        XCTAssertEqual(merged.blocked.count, 1000)      // die nur einmal weggedrückten müssen zuerst weichen
    }

    /// Ohne das Objekt darf keine Meldung mehr ankommen.
    func testNoCallsAfterTheSyncIsGone() {
        let store = Store()
        var changes = 0
        var sync: StatsSync? = StatsSync(store: store, defaults: defaults(), onReset: {}, onChange: { changes += 1 })
        sync?.start()
        XCTAssertEqual(changes, 1)
        sync = nil
        store.changed()
        XCTAssertEqual(changes, 1)
    }
}
