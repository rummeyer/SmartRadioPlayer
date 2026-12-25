import XCTest

/// Oberfläche des iPads (wie auf dem Mac).
final class PadTests: ClickTest {
    /// Wie auf dem iPhone; hier stehen Sender und Song in der Player-Leiste.
    func testAsksBeforeSwitchingStations() {
        launch()
        let new = button(startingWith: "Funkelfunk")
        tap(new)
        see(app.alerts.staticTexts["Zu „Funkelfunk“ wechseln?"])
        see(app.alerts.buttons["Beide puffern"])
        tap(app.alerts.buttons["Abbrechen"])
        gone(app.alerts.firstMatch)
        see(text("Papierflieger"))
        tap(new)
        tap(app.alerts.buttons["Wechseln"])
        gone(text("Papierflieger"))
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    override func setUpWithError() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "nur iPad")
    }

    func testTabs() {
        launch()
        tap(button("Sender hinzufügen"))
        see(button("Manuell hinzufügen"))
        tap(button("Wiedergabeverlauf"))
        see(text("Im Vorlauf"))
        tap(button("Keine Musik"))
        see(text("Ereignisse"))
        tap(button("Startseite"))
        see(text("Meine Sender"))
    }

    func testPlayerBar() {
        launch()
        tap(button("pause.fill"))
        tap(button("play.fill"))
        see(button("pause.fill"))
        tap(button("forward.fill"))
        see(text("Kaffee um drei"))
        for (name, value) in [("Sender ist Favorit", "Aus"), ("Gefällt mir", "Ein"), ("Wenn keine Musik läuft", "Abspielen")] {
            tap(button(name))
            waitValue(button(name), value)
        }
        tap(button("Zu Live springen"))
        waitValue(button("Zu Live springen"), "Live")
        tap(button("Sleep-Timer"))
        tap(button("30 min"))
        gone(button("30 min"))
    }

    func testQuickSettings() {
        launch()
        tap(button("slider.horizontal.3"))
        tap(button("Wenn keine Musik läuft, Vorwärts").exists ? button("Wenn keine Musik läuft, Vorwärts") : panelRow("Wenn keine Musik läuft"))
        tap(button("Stumm"))
        gone(button("Stumm"))
        waitValue(app.buttons.matching(NSPredicate(format: "label == 'Wenn keine Musik läuft' AND value != ''")).firstMatch, "Stumm")
    }

    /// Die Zeile der Tafel heißt wie das Megafon, hat aber keinen Wert.
    private func panelRow(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).allElementsBoundByIndex.last!
    }

    func testFilterListAndGrid() {
        launch()
        tap(button("list.bullet"))
        see(button(startingWith: "Funkelfunk"))
        tap(button("square.grid.2x2"))
        tap(button("Filter"))
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Favoriten'")).firstMatch)
        gone(button(startingWith: "Funkelfunk"))
        see(button(startingWith: "Kupferwelle"))
        tap(button("Filter"))
        tap(button("Alle Sender"))
        see(button(startingWith: "Funkelfunk"))
    }

    func testFolders() {
        launch()
        tap(button("Zum Arbeiten, 2 Sender"))
        see(button(startingWith: "Station 6"))
        tap(app.buttons["pencil"].firstMatch)
        let field = app.alerts.textFields.firstMatch
        see(field)
        field.typeText(" neu")
        tap(app.alerts.buttons["Umbenennen"])
        see(text("Zum Arbeiten neu"))
        app.buttons.matching(NSPredicate(format: "label == 'Startseite'")).allElementsBoundByIndex.last!.tap()
        tap(button("Neuer Ordner"))
        see(field)
        field.typeText("Klavier")
        tap(app.alerts.buttons["Anlegen"])
        see(button(startingWith: "Klavier, "))
        menu(button(startingWith: "Klavier, "), "Ordner löschen …")
        tap(button("Ordner löschen"))
        gone(button(startingWith: "Klavier, "))
    }

    func testEditAndDeleteStation() {
        launch()
        menu(button(startingWith: "Funkelfunk"), "Bearbeiten …")
        see(app.textFields.firstMatch)
        tap(button("Abbrechen"))
        menu(button(startingWith: "Funkelfunk"), "Löschen …")
        tap(button("Löschen"))
        gone(button(startingWith: "Funkelfunk"))
    }

    func testAddByHand() {
        launch()
        tap(button("Sender hinzufügen"))
        tap(button("Manuell hinzufügen"))
        let add = button("Hinzufügen & abspielen")
        see(add)
        XCTAssertFalse(add.isEnabled)
        tap(app.textFields["Name des Senders"])
        app.typeText("Mein Test")
        tap(app.textFields["Stream-URL (MP3, AAC, Ogg, FLAC)"])
        app.typeText("ohne-http")
        XCTAssertFalse(add.isEnabled)
    }

    func testSearchResults() {
        launch("-screenshotTab", "add")
        let plus = app.buttons.matching(identifier: "plus.circle.fill")
        see(plus.firstMatch)
        let before = plus.count
        plus.firstMatch.tap()
        wait("hinzugefügt") { plus.count == before - 1 }
    }

    func testHistoryAndStatistics() {
        launch("-screenshotTab", "history")
        tap(text("Zwischen den Wellen"))
        tap(button("Statistik"))
        see(app.navigationBars["Statistik"])
        tap(button("30 Tage"))
        tap(button("Fertig"))
        gone(app.navigationBars["Statistik"])
    }

    func testLandscapeShowsEverything() {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        launch()
        for name in ["backward.fill", "pause.fill", "forward.fill", "Zu Live springen", "Sender ist Favorit", "Gefällt mir",
                     "Wenn keine Musik läuft", "AirPlay", "Sleep-Timer", "slider.horizontal.3"] {
            see(button(name))
            XCTAssertTrue(button(name).isHittable, name)
        }
    }
}
