import XCTest

/// Oberfläche des iPads (wie auf dem Mac).
final class PadTests: ClickTest {
    /// Wie auf dem iPhone; hier stehen Sender und Song in der Player-Leiste.
    func testAsksBeforeSwitchingStations() {
        launch()
        let new = button(startingWith: "Funkelfunk")
        tap(new)
        see(app.alerts.staticTexts["Zu „Funkelfunk“ wechseln?"])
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
        tap(button("Sprache"))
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
        for (name, value) in [("Sender ist Favorit", "Aus"), ("Gefällt mir", "Ein"), ("Sprache:", "Spielen")] {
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
        tap(panelRow("Sprache: Überspringen"))
        tap(button("Stumm"))
        gone(button("Stumm"))
        waitValue(app.buttons.matching(NSPredicate(format: "label == 'Sprache:' AND value != ''")).firstMatch, "Stumm")
    }

    private func panelRow(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).allElementsBoundByIndex.last!
    }

    func testFilterListAndGrid() {
        launch()
        for layout in ["Liste", "Kacheln"] {
            tap(button("Weitere"))
            tap(button(layout))
            see(button(startingWith: "Funkelfunk"))
        }
        tap(button("Hinzufügen"))
        // So heißt auch der Reiter.
        tap(app.buttons.matching(NSPredicate(format: "label == 'Sender hinzufügen'")).allElementsBoundByIndex.last!)
        see(button("Manuell hinzufügen"))
        tap(button("Startseite"))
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
        tap(button("Hinzufügen"))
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
        enterStation("Mein Test", url: "ohne-http")
        XCTAssertFalse(add.isEnabled)
    }

    func testSearchResults() {
        launch("-screenshotTab", "add")
        let plus = app.buttons.matching(identifier: "plus.circle.fill")
        see(plus.firstMatch)
        let before = plus.count
        plus.firstMatch.tap()
        wait("hinzugefügt") { plus.count == before - 1 }
        tap(button("Aus deiner Liste entfernen"))      // eben erst hinzugefügt: ohne Rückfrage
        wait("wieder entfernt") { plus.count == before }
        tap(button("Suche leeren"))
        gone(text("Slow Piano Kettle"))
        picture("Suche leer")
        XCTAssertFalse(button("Suche leeren").exists)
    }

    func testHistoryAndStatistics() {
        launch("-screenshotTab", "history")
        tap(text("Zwischen den Wellen"))
        tap(button("Weitere"))
        picture("Weitere")
        tap(button("Statistik"))
        see(app.navigationBars["Statistik"])
        tap(button("30 Tage"))
        picture("Statistik")
        tap(app.navigationBars["Statistik"].buttons["Schließen"])
        gone(app.navigationBars["Statistik"])
    }

    /// Filter und „Weitere“ öffnen sich, egal wo man den Kreis trifft.
    func testRoundMenusReactEverywhere() {
        var missed: [String] = []
        for (tab, menus) in [("home", [("Hinzufügen", "Neuer Ordner"), ("Filter", "Favoriten"), ("Weitere", "Kacheln")]),
                             ("history", [("Filter", "Lieblingssongs"), ("Weitere", "Statistik")])] {
            launch("-screenshotTab", tab)
            for (name, entry) in menus {
                see(button(name))
                for (x, y) in [(0, 0), (-12, 0), (12, 0), (0, -12), (0, 12)] {
                    button(name).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: x, dy: y)).tap()
                    if button(entry).waitForExistence(timeout: 3) {
                        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.7)).tap()
                        gone(button(entry))
                    } else {
                        missed.append("\(tab) \(name) (\(x), \(y))")
                    }
                }
            }
        }
        XCTAssertEqual(missed, [])
    }

    func testLandscapeShowsEverything() {
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        launch()
        for name in ["backward.fill", "pause.fill", "forward.fill", "Zu Live springen", "Sender ist Favorit", "Gefällt mir",
                     "Sprache:", "AirPlay", "Sleep-Timer", "slider.horizontal.3"] {
            see(button(name))
            XCTAssertTrue(button(name).isHittable, name)
        }
    }
}
