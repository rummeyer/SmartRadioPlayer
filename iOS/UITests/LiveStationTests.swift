import Network
import XCTest

/// Ein echter Ablauf ohne erfundene Daten: Sender anlegen, puffern, abspielen, löschen.
/// Den Sender spielt der Test selbst: Er schickt stille MP3-Frames und Titel, erst viel auf einmal, dann in Echtzeit.
final class LiveStationTests: ClickTest {
    private var station: SilentStation!

    override func setUpWithError() throws { station = try SilentStation() }
    override func tearDown() {
        station.stop()
        super.tearDown()
    }

    /// Legt den Sender an und öffnet den großen Player, sobald er spielt. Ergebnis: die Taste „Zu Live springen“ und „Pause“.
    private func playTestStation() -> (live: XCUIElement, pause: XCUIElement) {
        launch(demo: false, "-clearHistoryOnLaunch", "<true/>", "-playOnLaunch", "<false/>")
        if isPad {
            tap(button("Sender hinzufügen"))
            tap(button("Manuell hinzufügen"))
            enterStation("Teststation", url: station.url)
            tap(button("Hinzufügen & abspielen"))
            app.typeText("\n")
            tap(button("Startseite"))
        } else {
            tap(app.tabBars.buttons["Hinzufügen"])
            tap(button("plus"))
            enterStation("Teststation", url: station.url)
            tap(app.navigationBars["Manuell hinzufügen"].buttons["Hinzufügen"])
            tap(app.tabBars.buttons["Sender"])
            tap(button("Teststation"))
        }
        // Zwei Minuten sind sofort gepuffert: Die Wiedergabe beginnt von selbst, zwei Minuten hinter Live.
        if !isPad {
            wait("Titel im Mini-Player", timeout: 20) { button(startingWith: "Song ").exists }
            see(app.buttons.matching(identifier: "pause.fill").firstMatch, timeout: 20)
            sleep(2)      // der Mini-Player schiebt sich gerade erst herein; ein Tipp in diesem Moment geht ins Leere
            button(startingWith: "Song ").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        let pause = app.buttons.matching(identifier: "pause.fill").firstMatch
        see(pause, timeout: 20)
        let live = button("Zu Live springen")
        see(live)      // die Pause-Taste hat schon der Mini-Player, der große Player öffnet sich erst
        wait("Vorlauf") { (live.value as? String)?.hasSuffix("hinter Live") == true }
        see(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Song '")).firstMatch)
        return (live, pause)
    }

    private func deleteTestStation() {
        if isPad {
            menu(button(startingWith: "Teststation"), "Löschen …")
            tap(button("Löschen"))
        } else {
            swipeSheetAway()
            let row = app.cells.buttons["Teststation"].firstMatch
            see(row)
            row.swipeLeft()
            tap(button("Löschen"))
        }
        gone(isPad ? button(startingWith: "Teststation") : app.cells.buttons["Teststation"].firstMatch)
    }

    /// Die Pufferleiste lässt sich ziehen: Gesprungen wird beim Loslassen, höchstens bis zum Anfang des Puffers.
    func testBufferBarCanBeDragged() {
        let (live, _) = playTestStation()
        let bar = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Puffer'")).firstMatch
        see(bar)
        func delay() -> Int {
            let parts = (live.value as? String ?? "").split(separator: " ").first?.split(separator: ":").compactMap { Int($0) } ?? []
            return parts.reduce(0) { $0 * 60 + $1 }
        }
        func point(_ x: Double) -> XCUICoordinate { bar.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)) }
        let before = delay()
        // Zwei Stunden breit: Schon ein Stück nach links liegt vor dem Anfang des Puffers.
        // Nicht ganz rechts: Auf dem iPad liegt dort die Ecke, an der man das Fenster verkleinert.
        point(0.9).press(forDuration: 0.1, thenDragTo: point(0.5), withVelocity: .slow, thenHoldForDuration: 0.5)
        wait("Anfang des Puffers: \(delay()) statt \(before)") { delay() > before }
        let oldest = delay()
        XCTAssertLessThan(oldest, 10 * 60)
        point(0.9).press(forDuration: 0.1, thenDragTo: point(0.995), withVelocity: .slow, thenHoldForDuration: 0.5)
        wait("näher an Live: \(delay()) statt \(oldest)") { delay() < oldest - 30 }
        if !isPad { see(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Song '")).firstMatch) }      // das Blatt ist noch offen
        deleteTestStation()
    }

    /// Hat iOS die App beendet, sagt sie beim nächsten Öffnen kurz, dass der Puffer neu beginnt.
    func testLostBufferIsMentionedAfterRelaunch() throws {
        try XCTSkipIf(isPad, "nur iPhone")
        _ = playTestStation()
        sleep(12)      // der Puffer wird alle zehn Sekunden vermerkt
        app.terminate()
        app.launch()
        see(app.staticTexts["Die App wurde beendet. Der Puffer beginnt neu."], timeout: 10)
        wait("Hinweis verschwindet", timeout: 15) { !self.app.staticTexts["Die App wurde beendet. Der Puffer beginnt neu."].exists }
        deleteTestStation()
    }

    /// Von Hand angehalten bleibt das Puffern aus: Am Ende des Puffers hält die Wiedergabe an, „Abspielen“ schaltet es wieder ein.
    func testStoppedBufferingStaysOff() {
        let (_, pause) = playTestStation()
        tap(button("Puffern anhalten"))
        see(button("Puffern fortsetzen"))
        for _ in 0 ..< 6 { app.buttons["goforward.30"].firstMatch.tap() }
        see(app.buttons["play.fill"].firstMatch, timeout: 30)
        sleep(3)
        see(button("Puffern fortsetzen"))
        app.buttons["play.fill"].firstMatch.tap()
        see(pause)
        see(button("Puffern anhalten"))
        deleteTestStation()
    }

    func testAddBufferPlayAndDelete() {
        let (live, pause) = playTestStation()

        // Angehalten wächst der Vorlauf weiter.
        func delay() -> Int {
            let parts = (live.value as? String ?? "").split(separator: " ").first?.split(separator: ":").compactMap { Int($0) } ?? []
            return parts.reduce(0) { $0 * 60 + $1 }
        }
        pause.tap()
        see(app.buttons["play.fill"].firstMatch)
        let paused = delay()
        wait("Vorlauf wächst", timeout: 15) { delay() >= paused + 3 }
        app.buttons["play.fill"].firstMatch.tap()
        see(pause)
        let playing = delay()
        sleep(4)
        XCTAssertEqual(delay(), playing, accuracy: 2, "Während der Wiedergabe bleibt der Abstand gleich")
        app.buttons["gobackward.30"].firstMatch.tap()
        wait("30 s zurück") { delay() >= playing + 20 }

        // Im Hintergrund spielt sie weiter.
        XCUIDevice.shared.press(.home)
        sleep(3)
        app.activate()
        see(pause)
        sleep(1)

        deleteTestStation()
    }

    /// „Gespielt“ folgt dem Stream: Ein übersprungener Song steht sofort zwischen seinen Nachbarn, nur einmal, auch wenn er später läuft.
    /// „Im Vorlauf“ zeigt nur, was noch kommt und nicht schon unter „Gespielt“ steht.
    /// Nah an Live steht der Song, der läuft und noch gepuffert wird, in beiden Listen.
    func testHistoryFollowsStream() {
        _ = playTestStation()
        if !isPad { swipeSheetAway() }
        tap(isPad ? button("Wiedergabeverlauf") : app.tabBars.buttons["Verlauf"])
        see(text("Im Vorlauf"), timeout: 20)
        /// Songnummern unter „Im Vorlauf“ und „Gespielt“, von oben nach unten. Alles aus einem einzigen Abbild: Einzeln
        /// gelesen, verrutschen die Zeilen dazwischen, und wiederverwendete Zellen liefern noch ihren alten Text.
        func songs() -> (ahead: [Int], played: [Int]) {
            guard let screen = try? app.snapshot() else { return ([], []) }
            func all(in element: any XCUIElementSnapshot) -> [any XCUIElementSnapshot] { [element] + element.children.flatMap(all) }
            let elements = all(in: screen)
            guard let border = elements.first(where: { $0.label.lowercased() == "gespielt" })?.frame.minY else { return ([], []) }
            let rows = elements.filter { $0.elementType == .cell }.compactMap { cell -> (y: CGFloat, song: Int)? in
                guard let name = all(in: cell).first(where: { $0.label.hasPrefix("Song ") })?.label,
                      let song = Int(name.dropFirst(5).prefix { $0.isNumber }) else { return nil }
                return (cell.frame.minY, song)
            }.sorted { $0.y < $1.y }
            return (rows.filter { $0.y < border }.map(\.song), rows.filter { $0.y > border }.map(\.song))
        }
        func jump(_ song: Int) {
            app.cells.containing(NSPredicate(format: "label BEGINSWITH 'Song \(song)'")).firstMatch.tap()
        }
        wait("erster Song", timeout: 15) { songs().played.count == 1 && songs().ahead.count >= 2 }
        let first = songs().played[0]
        jump(first + 2)
        wait("übersprungener Song rückt gleich mit", timeout: 15) { songs().played == [first + 2, first + 1, first] }
        wait("übersprungener Song nicht mehr im Vorlauf") { !songs().ahead.contains(first + 1) }
        jump(first)
        // Der erste läuft wieder: Der danach bleibt unter „Gespielt“ und kommt nicht noch einmal in den Vorlauf.
        sleep(3)
        // Kommt beim Lesen gerade ein Song dazu, verrutschen die Zeilen: dann noch einmal.
        wait("nicht noch einmal im Vorlauf") {
            let (ahead, played) = songs()
            return !ahead.isEmpty && !ahead.contains(first + 1) && played == [first + 2, first + 1, first]
        }
        jump(first + 1)
        wait("dieselbe Folge", timeout: 15) { songs().played == [first + 2, first + 1, first] }
        picture("Reihenfolge")
        // Alle 40 s beginnt ein neuer Song; fällt das gerade dazwischen, zum nächsten springen.
        for _ in 0 ..< 3 {
            let (ahead, played) = songs()
            guard let live = ahead.max(), !played.contains(live) else { break }
            jump(live)
            sleep(3)
        }
        // Was läuft und noch gepuffert wird, steht in beiden Listen, alles andere Gespielte nur unter „Gespielt“.
        wait("in beiden Listen", timeout: 25) {      // beginnt gerade ein neuer Song, dauert es bis Live
            let (ahead, played) = songs()
            if let live = ahead.max(), !played.contains(live) { jump(live); return false }      // inzwischen begann der nächste
            return ahead.last == played.first && played == played.sorted(by: >) && Set(ahead).intersection(played).count == 1
        }
        picture("In beiden Listen")
        tap(isPad ? button("Startseite") : app.tabBars.buttons["Sender"])
        deleteTestStation()      // sonst fände der nächste Test zwei
    }

    /// Der allererste Song: Solange er noch gepuffert wird, steht er unter „Im Vorlauf“ und „Gespielt“. Kommen danach
    /// Nachrichten, steht er nur noch unter „Gespielt“, und im Vorlauf steht „Sprache“.
    func testFirstSongIsInBothListsWhileBuffering() throws {
        try XCTSkipIf(isPad, "nur iPhone")
        station.newsAfter = 200
        _ = playTestStation()
        swipeSheetAway()
        tap(app.tabBars.buttons["Verlauf"])
        let rows = app.cells.containing(NSPredicate(format: "label BEGINSWITH 'Song 1'"))
        see(text("Im Vorlauf"), timeout: 20)
        wait("in beiden Listen") { rows.count == 2 }
        picture("Erster Song wird gepuffert")
        // „Sprache“ heißt auch der Tab: nur in der Liste suchen.
        see(app.cells.containing(NSPredicate(format: "label BEGINSWITH 'Sprache'")).firstMatch, timeout: 90)
        see(text("Im Vorlauf"))
        XCTAssertEqual(rows.count, 1)
        picture("Erster Song fertig gepuffert")
        tap(app.tabBars.buttons["Sender"])
        deleteTestStation()
    }

    /// Die Zeit in der Mitteilung zählt herunter, ohne neues Banner; eine weggewischte Mitteilung kommt nicht wieder.
    func testNotificationCountsDownSilently() throws {
        try XCTSkipIf(isPad, "nur iPhone")
        launch(demo: false)
        openSettings()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        tap(button("Musik"))
        see(app.switches["Mitteilung senden"])
        app.switches["Mitteilung senden"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -30, dy: 0)).tap()
        let allow = system.alerts.buttons.matching(NSPredicate(format: "label IN {'Allow', 'Erlauben'}")).firstMatch
        see(allow)
        sleep(1)      // schiebt sich noch herein; ein Tipp in diesem Moment geht ins Leere
        allow.tap()
        gone(allow)
        sleep(8)      // das Beispiel zeigt sich und geht wieder
        app.terminate()
        extraArguments = ["-testFavorite", "Testband - Song 4"]
        _ = playTestStation()
        func notice(_ time: String) -> XCUIElement {
            system.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Lieblingssong \(time) auf Teststation")).firstMatch
        }
        see(notice("in etwa 2 min"), timeout: 30)
        XCUIDevice.shared.press(.home)
        let any = system.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Lieblingssong '")).firstMatch
        gone(any, timeout: 15)
        let screen = system.coordinate(withNormalizedOffset: .zero)
        let size = system.frame.size
        func openNotifications() {
            screen.withOffset(CGVector(dx: 60, dy: 2)).press(forDuration: 0.05, thenDragTo: screen.withOffset(CGVector(dx: 60, dy: size.height * 0.8)))
        }
        openNotifications()
        see(any)
        // Meist ist der Song noch zwei Minuten weg, dann bringt ihn Weiterschalten näher. Sonst hat sie schon von selbst heruntergezählt.
        if notice("in etwa 2 min").exists { tap(system.buttons["Nächster Titel"].firstMatch) }
        see(notice("in etwa 1 min"))
        picture("Mitteilung zählt herunter")
        XCTAssertFalse(notice("in etwa 2 min").exists)
        // Wegwischen: Auch wenn sich die Zeit wieder ändert, bleibt sie weg.
        let row = any.frame
        screen.withOffset(CGVector(dx: row.maxX - 20, dy: row.midY)).press(forDuration: 0.05, thenDragTo: screen.withOffset(CGVector(dx: row.minX - 10, dy: row.midY)))
        let clear = system.buttons.matching(NSPredicate(format: "label IN {'Clear', 'Löschen', 'Entfernen'}")).firstMatch
        if clear.waitForExistence(timeout: 2) { clear.tap() }
        gone(any)
        XCUIDevice.shared.press(.home)
        app.activate()
        tap(button("Nächster Titel"))
        tap(button("goforward.30"))
        XCUIDevice.shared.press(.home)
        sleep(2)
        openNotifications()
        sleep(2)
        XCTAssertFalse(any.exists, "weggewischt und wieder da")
        XCUIDevice.shared.press(.home)
        app.activate()
        see(app.buttons.matching(identifier: "pause.fill").firstMatch)
        deleteTestStation()
    }

    /// Während ein Sender spielt, darf kein Tipp ins offene ⋯-Menü verloren gehen, egal wann er kommt.
    func testMoreMenuKeepsEveryTap() {
        _ = playTestStation()
        if !isPad { swipeSheetAway() }
        tap(isPad ? button("Wiedergabeverlauf") : app.tabBars.buttons["Verlauf"])
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard").coordinate(withNormalizedOffset: .zero)
        let title = app.navigationBars["Statistik"]
        var missed: [Int] = []
        for i in 0 ..< 12 {
            tap(button("Weitere"))
            let entry = button("Statistik")
            see(entry)
            usleep(600_000 + UInt32(i) * 70_000)
            screen.withOffset(CGVector(dx: entry.frame.midX, dy: entry.frame.midY)).press(forDuration: i % 2 == 0 ? 0.05 : 0.3)
            if !title.waitForExistence(timeout: 4) {
                missed.append(i)
                if entry.exists { tap(entry) } else { continue }
                see(title)
            }
            tap(title.buttons["Schließen"])
            gone(title)
        }
        XCTAssertEqual(missed, [])
        tap(isPad ? button("Startseite") : app.tabBars.buttons["Sender"])
        deleteTestStation()
    }

    private let names = ["Eins", "Zwei", "Drei", "Vier"]

    private func row(_ name: String) -> XCUIElement { app.cells.buttons[name].firstMatch }

    /// Vier Sender anlegen, von denen drei puffern dürfen.
    private func addFourStations() {
        launch(demo: false, "-clearHistoryOnLaunch", "<true/>", "-playOnLaunch", "<false/>", "-buffersPrevious", "<true/>", "-bufferedStations", "3")
        tap(app.tabBars.buttons["Hinzufügen"])
        for name in names {
            tap(button("plus"))
            enterStation(name, url: station.url + name)
            tap(app.navigationBars["Manuell hinzufügen"].buttons["Hinzufügen"])
            gone(app.navigationBars["Manuell hinzufügen"])
        }
        tap(app.tabBars.buttons["Sender"])
    }

    /// `losing`: Sender, dessen Puffer der Wechsel kostet. Danach fragt die App erst. `stopped`: Das Puffern ist und bleibt aus.
    private func choose(_ name: String, losing lost: String? = nil, buffering others: [String], connected: Int, stopped: Bool = false) {
        tap(row(name))
        if let lost {
            see(app.alerts.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Der Puffer von „\(lost)“")).firstMatch)
            picture("Frage vor \(name)")
            tap(app.alerts.buttons["Wechseln"])
        }
        wait("\(name) gewählt") { self.row(name).isSelected }
        XCTAssertFalse(app.alerts.firstMatch.exists)
        wait("\(others) puffern weiter") {
            self.names.allSatisfy { ((self.row($0).value as? String)?.contains("Puffert weiter") == true) == others.contains($0) }
        }
        let open = stopped ? [] : ([name] + others).map { "/live" + $0 }.sorted()
        wait("Verbindungen: \(station.connected), offen \(station.open)", timeout: 15) {
            self.station.open.sorted() == open && self.station.connected.count == connected
        }
    }

    private func deleteFourStations() {
        for name in names {
            row(name).swipeLeft()
            tap(button("Löschen"))
            gone(row(name))
        }
    }

    /// Drei Sender dürfen puffern: Beim vierten hört der auf, der am längsten nicht lief. Zurück geht es ohne neue Verbindung.
    func testBuffersThreeStations() throws {
        try XCTSkipIf(isPad, "nur iPhone")
        addFourStations()
        choose("Eins", buffering: [], connected: 1)
        choose("Zwei", buffering: ["Eins"], connected: 2)
        choose("Drei", buffering: ["Eins", "Zwei"], connected: 3)
        tap(row("Vier"))
        tap(app.alerts.buttons["Abbrechen"])
        XCTAssertTrue(row("Drei").isSelected)
        choose("Vier", losing: "Eins", buffering: ["Zwei", "Drei"], connected: 4)
        choose("Zwei", buffering: ["Drei", "Vier"], connected: 4)
        choose("Eins", losing: "Drei", buffering: ["Vier", "Zwei"], connected: 5)
        deleteFourStations()
    }

    /// Pausiert und die App verlassen: Nach 30 s endet das Puffern, beim Öffnen geht es weiter.
    func testOpeningAfterAPauseBuffersAgain() {
        let (_, pause) = playTestStation()
        pause.tap()
        see(app.buttons["play.fill"].firstMatch)
        XCUIDevice.shared.press(.home)
        wait("Puffern endet im Hintergrund", timeout: 45) { station.open.isEmpty }
        sleep(4)      // noch wach, aber ohne Änderung, die etwas anstieße
        app.activate()
        see(button("Puffern anhalten"))
        wait("neu verbunden") { !station.open.isEmpty }
        deleteTestStation()
    }

    /// Wer die App beim Puffern verlässt: Sie puffert mit Stille weiter und spielt erst, wenn die eingestellte Zeit da ist.
    func testKeepsBufferingInTheBackground() throws {
        try XCTSkipIf(isPad, "nur iPhone")
        launch(demo: false, "-clearHistoryOnLaunch", "<true/>", "-playOnLaunch", "<false/>", "-initialBufferMinutes", "4", "-bufferSound", "off")
        tap(app.tabBars.buttons["Hinzufügen"])
        tap(button("plus"))
        enterStation("Teststation", url: station.url)
        tap(app.navigationBars["Manuell hinzufügen"].buttons["Hinzufügen"])
        tap(app.tabBars.buttons["Sender"])
        tap(button("Teststation"))
        // 140 s sind sofort da, der Rest kommt in Echtzeit: Voll sind die vier Minuten nach 100 s.
        let waiting = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'von 4:00'")).firstMatch
        see(waiting, timeout: 20)
        // Schon beim Puffern „Pause“, auch auf dem Sperrbildschirm. „Abspielen“ wartet wieder, statt früher zu beginnen.
        let pause = app.buttons.matching(identifier: "pause.fill").firstMatch
        let play = app.buttons.matching(identifier: "play.fill").firstMatch
        see(pause)
        pause.tap()
        see(play)
        play.tap()
        see(pause)
        see(waiting)
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        sleep(2)
        XCUIDevice.shared.press(.home)
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        see(system.buttons["Anhalten"].firstMatch)      // so heißt dort die Pause-Taste
        app.activate()
        see(waiting)
        let connected = station.connected.count
        XCUIDevice.shared.press(.home)
        sleep(42)      // länger als die 30 s, die iOS einer stillen App lässt
        XCTAssertEqual(station.connected.count, connected, "neu verbunden")
        XCTAssertEqual(station.open.count, 1, "Puffern angehalten")
        app.activate()
        see(waiting)
        picture("Puffert")
        // Der Start selbst kommt auch im Hintergrund.
        XCUIDevice.shared.press(.home)
        sleep(65)
        app.activate()
        see(pause)
        gone(waiting)
        XCTAssertEqual(station.connected.count, connected)
        let row = app.cells.buttons["Teststation"].firstMatch
        row.swipeLeft()
        tap(button("Löschen"))
        gone(row)
    }

    /// Bei angehaltenem Puffern behalten alle Sender ihren Puffer: kein Hinweis, keine neue Verbindung, es spielt aus dem Puffer.
    /// Erst ein Sender ohne Puffer schaltet es wieder ein, für alle.
    func testSwitchingKeepsStoppedBuffers() throws {
        try XCTSkipIf(isPad, "nur iPhone")
        addFourStations()
        let pause = app.buttons.matching(identifier: "pause.fill").firstMatch
        choose("Eins", buffering: [], connected: 1)
        see(pause, timeout: 20)
        choose("Zwei", buffering: ["Eins"], connected: 2)
        see(pause, timeout: 20)
        choose("Drei", buffering: ["Eins", "Zwei"], connected: 3)
        see(pause, timeout: 20)
        sleep(2)      // der Mini-Player schiebt sich gerade erst herein
        func openPlayer() { button(startingWith: "Song ").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        openPlayer()
        tap(button("Puffern anhalten"))
        see(button("Puffern fortsetzen"))
        swipeSheetAway()
        wait("keine Verbindung mehr offen: \(station.open)", timeout: 15) { self.station.open.isEmpty }
        choose("Zwei", buffering: [], connected: 3, stopped: true)
        see(pause)
        choose("Eins", buffering: [], connected: 3, stopped: true)
        see(pause)
        openPlayer()
        see(button("Puffern fortsetzen"))
        let live = button("Zu Live springen")
        wait("spielt aus dem Puffer: \(live.value ?? "")") { (live.value as? String)?.hasPrefix("1:") == true || (live.value as? String)?.hasPrefix("2:") == true }
        swipeSheetAway()
        // Drei haben noch einen Puffer, der vierte kostet den am längsten nicht gehörten; die anderen puffern wieder mit.
        choose("Vier", losing: "Drei", buffering: ["Zwei", "Eins"], connected: 6)
        choose("Zwei", buffering: ["Eins", "Vier"], connected: 6)
        deleteFourStations()
    }

    /// Kein Sender hinter der Adresse: Die App bleibt bedienbar und versucht es weiter.
    func testUnreachableStation() {
        station.stop()
        launch(demo: false, "-clearHistoryOnLaunch", "<true/>", "-playOnLaunch", "<false/>")
        tap(isPad ? button("Sender hinzufügen") : app.tabBars.buttons["Hinzufügen"])
        tap(button(isPad ? "Manuell hinzufügen" : "plus"))
        enterStation("Tot", url: "http://127.0.0.1:9/tot")
        tap(isPad ? button("Hinzufügen & abspielen") : app.navigationBars["Manuell hinzufügen"].buttons["Hinzufügen"])
        if isPad { app.typeText("\n") }
        tap(isPad ? button("Startseite") : app.tabBars.buttons["Sender"])
        let tile = isPad ? button(startingWith: "Tot") : app.cells.buttons["Tot"].firstMatch     // nicht der Mini-Player
        see(tile)
        sleep(3)
        XCTAssertEqual(app.state, .runningForeground)
        if isPad {
            menu(tile, "Löschen …")
            tap(button("Löschen"))
        } else {
            tile.swipeLeft()
            tap(button("Löschen"))
        }
        gone(tile)
    }
}

/// Sender auf 127.0.0.1 mit stillen MP3-Frames (128 kbit/s, 44,1 kHz) und einem neuen Titel alle 40 s.
private final class SilentStation: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "SilentStation")
    private var connections: [NWConnection] = []
    private var requested: [String] = []
    private var closed: [String] = []
    /// Nur ein einziger Song, und nach so vielen Sekunden Nachrichten; `nil`: alle 40 s ein neuer Song.
    var newsAfter: Int?
    private static let block = 417 * 38      // knapp 1 s Audio zwischen zwei Titelblöcken
    private static let blockDuration = 38 * 1152 / 44100.0

    var url: String { "http://127.0.0.1:\(listener.port!.rawValue)/live" }

    /// Alle bisher abgerufenen Pfade, und die davon noch laufenden.
    var connected: [String] { queue.sync { requested } }
    var open: [String] {
        queue.sync { closed.reduce(into: requested) { left, path in left.firstIndex(of: path).map { _ = left.remove(at: $0) } } }
    }

    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success else { throw URLError(.cannotConnectToHost) }
    }

    func stop() {
        listener.cancel()
        queue.async { [self] in connections.forEach { $0.cancel() } }
    }

    private func accept(_ connection: NWConnection) {
        connections.append(connection)
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] request, _, _, _ in
            let words = String(decoding: request ?? Data(), as: UTF8.self).split(separator: " ")
            let path = words.first == "GET" ? String(words[1]) : nil
            if let path { self?.requested.append(path) }
            let head = "HTTP/1.1 200 OK\r\nContent-Type: audio/mpeg\r\nicy-name: Teststation\r\nicy-metaint: \(Self.block)\r\n\r\n"
            connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
            self?.send(on: connection, path: path, from: 0, start: Date())
        }
    }

    private func send(on connection: NWConnection, path: String?, from index: Int, start: Date) {
        let frame = Data([0xFF, 0xFB, 0x90, 0x64]) + Data(count: 413)
        let audio = (0 ..< 38).reduce(into: Data()) { data, _ in data += frame }
        // 140 s Vorrat, dann Echtzeit: mehr als die kürzeste Pufferzeit.
        let due = Int((Date().timeIntervalSince(start) + 140) / Self.blockDuration)
        var data = Data()
        for i in index ..< max(index, due) {
            let name = newsAfter.map { i < $0 ? "Testband - Song 1" : "Nachrichten" } ?? "Testband - Song \(i / 40 + 1)"
            var title = Data("StreamTitle='\(name)';".utf8)
            title += Data(count: (16 - title.count % 16) % 16)
            data += audio + Data([UInt8(title.count / 16)]) + title
        }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard error == nil else {
                if let path { self?.closed.append(path) }
                return
            }
            self?.queue.asyncAfter(deadline: .now() + 0.5) { self?.send(on: connection, path: path, from: max(index, due), start: start) }
        })
    }
}
