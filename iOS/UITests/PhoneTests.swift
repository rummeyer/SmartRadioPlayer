import XCTest

/// Reiter des iPhones: Sender, Hinzufügen, Verlauf, Keine Musik.
final class PhoneTests: ClickTest {
    /// Ein anderer Sender kostet den Puffer: Die App fragt erst. „Beide puffern“ schaltet die Einstellung ein.
    func testAsksBeforeSwitchingStations() {
        launch()
        let old = app.cells.buttons["Kupferwelle"].firstMatch, new = app.cells.buttons["Funkelfunk"].firstMatch
        tap(new)
        see(app.alerts.staticTexts["Zu „Funkelfunk“ wechseln?"])
        tap(app.alerts.buttons["Abbrechen"])
        gone(app.alerts.firstMatch)
        XCTAssertTrue(old.isSelected)
        tap(new)
        tap(app.alerts.buttons["Wechseln"])
        wait("gewechselt") { new.isSelected }

        launch()
        tap(new)
        tap(app.alerts.buttons["Beide puffern"])
        wait("gewechselt") { new.isSelected }
        wait("puffert weiter") { (old.value as? String)?.contains("Puffert weiter") == true }
        tap(old)        // zurück ohne Frage, der Puffer ist noch da
        wait("zurück") { old.isSelected }
        XCTAssertFalse(app.alerts.firstMatch.exists)

        tap(button("gearshape"))
        tap(button("Wiedergabe"))
        let toggle = app.switches["Mehrere Sender puffern"].firstMatch
        waitValue(toggle, "1")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -30, dy: 0)).tap()
        waitValue(toggle, "0")
    }

    override func setUpWithError() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "nur iPhone")
    }

    func testTabs() {
        launch()
        for (tab, title) in [("Hinzufügen", "Hinzufügen"), ("Verlauf", "Verlauf"), ("Keine Musik", "Keine Musik"), ("Sender", "Sender")] {
            tap(app.tabBars.buttons[tab])
            see(app.navigationBars[title])
        }
    }

    func testMiniPlayer() {
        launch()
        tap(button("Pause"))
        gone(button("Pause"))
        tap(button("Wiedergeben"))
        see(button("Pause"))
        tap(button("forward.fill"))
        see(button(startingWith: "Kaffee um drei"))
    }

    func testFavoritesFilterAndSwipe() {
        launch()
        tap(button("Favoriten"))
        gone(button("Funkelfunk"))
        see(button("Kupferwelle"))
        tap(button("Alle"))
        see(button("Funkelfunk"))
        button("Funkelfunk").swipeRight()
        tap(button("star"))
        waitValue(button("Funkelfunk"), "Favorit")
        menu(button("Funkelfunk"), "Aus Favoriten entfernen")
        wait("kein Favorit") { button("Funkelfunk").value as? String != "Favorit" }
    }

    func testFolders() {
        launch()
        tap(button("Zum Arbeiten, 2"))
        see(button("Station 6"))
        see(button("Station 7"))
        app.navigationBars.buttons.firstMatch.tap()
        menu(button("Funkelfunk"), "Verschieben nach", "Abends")
        see(button("Abends, 2"))
        gone(button("Funkelfunk"))
        menu(button("Kaktus & Klavier"), "Verschieben nach", "Neuer Ordner")
        let field = app.alerts.textFields.firstMatch
        see(field)
        field.typeText("Klavier")
        tap(app.alerts.buttons["Anlegen"])
        see(button("Klavier, 1"))
        button("Klavier, 1").swipeLeft()
        tap(button("Ordner löschen"))
        tap(app.alerts.buttons["Abbrechen"])
        see(button("Klavier, 1"))
        button("Klavier, 1").swipeLeft()
        tap(button("Ordner löschen"))
        tap(app.alerts.buttons["Ordner löschen"])
        gone(button("Klavier, 1"))
    }

    func testDeleteStation() {
        launch()
        see(button("Funkelfunk"))
        button("Funkelfunk").swipeLeft()
        tap(button("Löschen"))
        gone(button("Funkelfunk"))
    }

    func testEditMode() {
        launch()
        tap(button("Bearbeiten"))
        // Rotes Minus wie in Apples Apps; ein Ordner fragt nach, weil seine Sender mitgelöscht werden.
        func minus(_ row: XCUIElement) {
            see(row)
            row.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 28, dy: 0)).tap()
        }
        // iOS 26 stellt den Namen „Entfernen, “ voran.
        func row(_ name: String) -> XCUIElement {
            app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", name, "Entfernen, " + name)).firstMatch
        }
        // Erst wenn die Zeilen eingerückt sind: Ein zu früher Tipp träfe den Sender statt des Minus.
        see(button("Fertig"))
        see(app.images["minus.circle.fill"].firstMatch)
        sleep(1)
        minus(row("Funkelfunk"))
        tap(button("Löschen"))
        gone(row("Funkelfunk"))
        minus(row("Abends, 1"))
        tap(button("Ordner löschen"))
        tap(app.alerts.buttons["Ordner löschen"])
        gone(row("Abends, 1"))
        tap(button("Fertig"))
        see(button("Bearbeiten"))
    }

    func testAddByHand() {
        launch("-screenshotTab", "add")
        tap(button("plus"))
        let add = app.navigationBars["Manuell hinzufügen"].buttons["Hinzufügen"]
        see(add)
        XCTAssertFalse(add.isEnabled)
        tap(app.textFields["Name"])
        app.typeText("Mein Test")
        tap(app.textFields["Stream-URL"])
        app.typeText("https://example.com/test")
        tap(add)
        gone(add)
        tap(app.tabBars.buttons["Sender"])
        for _ in 0 ..< 12 where !(button("Mein Test").exists && button("Mein Test").isHittable) { app.swipeUp() }
        see(button("Mein Test"))
    }

    func testHistory() {
        launch("-screenshotTab", "history")
        see(text("Im Vorlauf"))
        menu(button(startingWith: "Kaffee um drei"), "Gefällt mir")
        tap(app.segmentedControls.buttons["Lieblingssongs"])
        gone(text("Im Vorlauf"))
        see(text("Noch keine Lieblingssongs"))      // gemerkt, aber noch nicht gespielt
        tap(app.segmentedControls.buttons["Alle"])
        tap(button(startingWith: "Zwischen den Wellen"))
        wait("springt hin") { button("Zwischen den Wellen, Arvid Moosgrün").exists }
        tap(button("Weitere"))
        see(button("Songs zur Playlist hinzufügen"))
        tap(button("Verlauf leeren"))
        see(text("Gespielte Titel erscheinen hier – mit Shazam-Infos, sobald erkannt."))
    }

    func testStatistics() {
        launch("-screenshotTab", "history")
        tap(button("Weitere"))
        tap(button("Statistik"))
        see(app.navigationBars["Statistik"])
        for period in ["30 Tage", "Gesamt", "7 Tage"] {
            tap(button(period))
            wait(period) { button(period).isSelected }
        }
        see(text("Kupferwelle"))
        tap(button("Löschen"))
        see(text("Das lässt sich nicht rückgängig machen."))
        tap(app.alerts.buttons["Löschen"])
        gone(text("Kupferwelle"))
        tap(button("Fertig"))
        gone(app.navigationBars["Statistik"])
    }

    func testNoMusic() {
        launch("-screenshotTab", "noMusic")
        see(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[c] 'Übersprungen ('")).firstMatch)
        see(text("Sprache erkannt"))
        see(text("Ereignisse"))
    }
}
