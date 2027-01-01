import XCTest

/// Der große Player, auf iPhone und iPad gleich.
final class PlayerTests: ClickTest {
    /// Hinter dem Blatt hat das iPad dieselben Knöpfe noch einmal: Gemeint ist der, der oben liegt.
    private func top(_ name: String) -> XCUIElement {
        let all = app.buttons.matching(identifier: name)
        _ = all.firstMatch.waitForExistence(timeout: 8)
        let found = all.allElementsBoundByIndex
        return found.last(where: \.isHittable) ?? found.last ?? all.firstMatch
    }

    private func openPlayer(album: String? = nil) {
        if let album { launch("-demoAlbum", album) } else { launch() }
        tap(isPad ? button("Titel") : button(startingWith: "Papierflieger"))
        see(text("MP3 · 192 kbit/s · 44,1 kHz"))
    }

    func testOpensAndClosesFromTheBar() {
        openPlayer()
        swipeSheetAway()
        gone(text("MP3 · 192 kbit/s · 44,1 kHz"))
    }

    /// „Interpret — Album“ steht nur im großen Player.
    func testAlbumBehindTheArtist() {
        let withAlbum = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS ' — Papier und Wind'")).firstMatch
        openPlayer(album: "Papier und Wind")
        see(withAlbum)
        picture("Album")
        swipeSheetAway()
        gone(withAlbum)
    }

    func testPlayPauseAndSongs() {
        openPlayer()
        tap(top("pause.fill"))
        see(top("play.fill"))
        tap(top("play.fill"))
        see(top("pause.fill"))
        // Der Werbeblock dazwischen zählt nicht als Titel.
        tap(top("forward.fill"))
        see(text("Kaffee um drei"))
        tap(top("backward.fill"))
        wait("vorheriger Titel") { text("Papierflieger").exists || top("backward.fill").exists }
    }

    func testJumpsAndLive() {
        openPlayer()
        let live = top("Zu Live springen")
        let before = live.value as? String
        XCTAssertEqual(before, "15:30 hinter Live")
        tap(top("gobackward.30"))
        wait("30 s zurück") { top("Zu Live springen").value as? String != before }
        tap(top("goforward.30"))
        tap(top("Zu Live springen"))
        waitValue(top("Zu Live springen"), "Live")
        XCTAssertFalse(top("forward.fill").isEnabled)
        // In den Puffer tippen springt zurück.
        let bar = app.otherElements.matching(NSPredicate(format: "label == 'Puffer'")).allElementsBoundByIndex.last!
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        wait("in den Puffer") { (top("Zu Live springen").value as? String)?.hasSuffix("hinter Live") == true }
    }

    func testStarThumbAndMode() {
        openPlayer()
        picture("Player")
        for (name, first, second) in [("Sender ist Favorit", "Aus", "Ein"), ("Gefällt mir", "Ein", "Aus")] {
            tap(top(name))
            wait("\(name) \(first)") { top(name).value as? String == first }
            tap(top(name))
            wait("\(name) \(second)") { top(name).value as? String == second }
        }
        let mode = "Sprache:"
        XCTAssertEqual(top(mode).value as? String, "Überspringen")
        for next in ["Spielen", "Stumm", "Überspringen"] {
            tap(top(mode))
            wait("Modus \(next)") { top(mode).value as? String == next }
        }
    }

    func testBufferButton() {
        openPlayer()
        tap(top("Puffern anhalten"))
        see(button("Puffern fortsetzen"))
        tap(top("Puffern fortsetzen"))
        see(button("Puffern anhalten"))
    }

    func testSleepTimer() {
        openPlayer()
        tap(top("Sleep-Timer"))
        tap(button("15 min"))
        gone(button("15 min"))
        tap(top("Sleep-Timer"))
        tap(button("Ausschalten"))
        gone(button("Ausschalten"))
        tap(top("Sleep-Timer"))
        see(button("5 min"))
        XCTAssertFalse(button("Ausschalten").exists)
    }

    func testAirPlayAndMusicLinkCanBeTapped() {
        openPlayer()
        XCTAssertTrue(top("AirPlay").isHittable)
        XCTAssertTrue(top("music.note.list").isHittable)
        XCTAssertEqual(top("music.note.list").label, "In Apple Music öffnen")
    }

    /// Nichts darf sich überdecken oder aus dem Bild ragen.
    func testIconsAreSpreadOverTheWidth() {
        openPlayer()
        let row = ["Sprache:", "music.note.list", "AirPlay", "Sleep-Timer"].map { top($0).frame }
        for (left, right) in zip(row, row.dropFirst()) {
            XCTAssertLessThan(left.maxX, right.minX)
            XCTAssertEqual(left.midY, right.midY, accuracy: 6)
        }
        XCTAssertLessThanOrEqual(row.last!.maxX, app.windows.firstMatch.frame.maxX)
    }
}
