import XCTest

/// Reiter des iPhones: Sender, Hinzufügen, Verlauf, Sprache.
final class PhoneTests: ClickTest {
    /// Ein anderer Sender kostet den Puffer: Die App fragt erst.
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

        // Mit „Mehrere Sender puffern“ geht nichts verloren: Die App fragt nicht.
        launch()
        switchSeveralStations()
        tap(new)
        wait("gewechselt") { new.isSelected }
        wait("puffert weiter") { (old.value as? String)?.contains("Puffert weiter") == true }
        tap(old)        // zurück, der Puffer ist noch da
        wait("zurück") { old.isSelected }
        XCTAssertFalse(app.alerts.firstMatch.exists)
        switchSeveralStations()
    }

    private func switchSeveralStations() {
        tap(button("gearshape"))
        tap(button("Wiedergabe"))
        toggle("Mehrere Sender puffern")
        tap(button("Schließen"))
        gone(button("Schließen"))
    }

    override func setUpWithError() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad, "nur iPhone")
    }

    func testTabs() {
        launch()
        for (tab, title) in [("Hinzufügen", "Hinzufügen"), ("Verlauf", "Verlauf"), ("Sprache", "Sprache"), ("Sender", "Sender")] {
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
        choose("Filter", "Favoriten")
        gone(button("Funkelfunk"))
        see(button("Kupferwelle"))
        choose("Filter", "Alle Sender")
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
        picture("Wischen, Ordner")
        tap(button("Ordner löschen"))
        tap(app.alerts.buttons["Abbrechen"])
        see(button("Klavier, 1"))
        button("Klavier, 1").swipeLeft()
        tap(button("Ordner löschen"))
        tap(app.alerts.buttons["Ordner löschen"])
        gone(button("Klavier, 1"))
    }

    /// Leere Listen sehen überall gleich aus.
    func testEmptyLists() {
        launch(demo: false, "-testEmptyLibrary", "<true/>", "-clearHistoryOnLaunch", "<true/>", "-playOnLaunch", "<false/>", "-recentSearches", "")
        see(text("Noch keine Sender"))
        picture("Leer, Sender")
        tap(app.tabBars.buttons["Verlauf"])
        see(text("Noch nichts gespielt"))
        gone(text("Gespielt"))
        picture("Leer, Verlauf")
        tap(app.tabBars.buttons["Sprache"])
        sleep(1)
        picture("Leer, Sprache")
        tap(app.tabBars.buttons["Hinzufügen"])
        see(text("Sender suchen"))
        tap(app.searchFields.firstMatch)
        app.searchFields.firstMatch.typeText("qzxjwvkqqq\n")      // fragt das echte Verzeichnis
        see(text("Keine Sender gefunden"), timeout: 20)
        picture("Leer, Suche")
    }

    func testDeleteStation() {
        launch()
        see(button("Funkelfunk"))
        button("Funkelfunk").swipeLeft()
        picture("Wischen, Sender")
        // iOS 18 zeigte nach dem Löschen falsche Zeilen: eine doppelt, eine fehlte.
        let others = app.cells.buttons.allElementsBoundByIndex.map(\.label).filter { !$0.hasPrefix("Funkelfunk") && $0 != "Löschen" }
        tap(button("Löschen"))
        gone(button("Funkelfunk"))
        sleep(1)
        let left = app.cells.buttons.allElementsBoundByIndex.map(\.label)
        for name in others { XCTAssertEqual(left.filter { $0 == name }.count, others.filter { $0 == name }.count, name) }
        picture("Nach dem Löschen")
    }

    /// Kacheln, nach Name sortiert und wieder zurück; über „+“ ein neuer Ordner.
    func testTilesSortAndNewFolder() {
        launch(sorts: true)
        let quiet = button("Zum Arbeiten, 2"), evening = button("Abends, 1")
        chooseOrder("Darstellung", "Letztes Abspieldatum")
        // „Zum Arbeiten“ enthält einen gespielten Sender, „Abends“ keinen.
        wait("Ordner nach Abspieldatum") { quiet.frame.minY < evening.frame.minY }
        wait("Sender nach Abspieldatum") { button("Kupferwelle").exists && button("Kupferwelle").frame.minY < button("Funkelfunk").frame.minY }
        chooseOrder("Darstellung", "Hinzugefügt am")
        wait("Ordner nach Datum") { evening.frame.minY < quiet.frame.minY }
        wait("Sender nach Datum") { button("Honigwabe").exists && button("Honigwabe").frame.minY < button("Glühwürmchen").frame.minY }
        // In der Statistik der Vorführung steht Papiermond vorn, obwohl Kupferwelle zuletzt lief.
        chooseOrder("Darstellung", "Am meisten gehört")
        wait("meistgehörte zuerst") { button("Papiermond").exists && button("Kupferwelle").exists && button("Papiermond").frame.minY < button("Kupferwelle").frame.minY }
        picture("Am meisten gehört")
        chooseOrder("Darstellung", "Name")
        wait("nach Name") { button("Blaue Stunde").exists && button("Blaue Stunde").frame.minY < button("Discokugel").frame.minY }
        choose("Darstellung", "Kacheln")
        wait("nebeneinander") { button("Funkelfunk").frame.width < 200 }
        picture("Kacheln")
        menu(button("Funkelfunk"), "Als Favorit markieren")
        waitValue(button("Funkelfunk"), "Favorit")
        tap(button("Zum Arbeiten"))
        see(button("Station 6"))
        app.navigationBars.buttons.firstMatch.tap()
        choose("Hinzufügen", "Neuer Ordner")
        let field = app.alerts.textFields.firstMatch
        see(field)
        field.typeText("Klavier")
        tap(app.alerts.buttons["Anlegen"])
        see(button("Klavier"))
        choose("Darstellung", "Liste")
        see(button("Klavier, 0"))
        picture("Liste")
        choose("Hinzufügen", "Sender hinzufügen")
        see(app.navigationBars["Hinzufügen"])
    }

    /// Menü oben in der Leiste öffnen und einen Eintrag wählen.
    /// Im Untermenü „Sortieren nach“.
    private func chooseOrder(_ name: String, _ order: String) {
        choose(name, "Sortieren nach")
        sleep(1)
        picture("Sortieren nach")
        tap(button(order))
    }

    private func choose(_ name: String, _ entry: String) {
        tap(app.navigationBars.buttons[name].firstMatch)
        picture(name)
        tap(button(entry))
    }

    func testSearchResultCanBeRemovedAgain() {
        launch("-screenshotTab", "add")
        let remove = button("Aus deiner Liste entfernen")
        see(text("Slow Piano Kettle"))
        XCTAssertFalse(remove.exists)
        let plus = app.cells.buttons.matching(NSPredicate(format: "label == 'Hinzufügen'"))
        let before = plus.count
        plus.firstMatch.tap()
        see(remove)
        XCTAssertEqual(plus.count, before - 1)
        picture("Hinzugefügt")
        tap(remove)
        gone(remove)
        XCTAssertEqual(plus.count, before)
    }

    func testClearingTheSearchEmptiesTheResults() {
        launch("-screenshotTab", "add", "-recentSearches", "")
        see(text("Slow Piano Kettle"))
        tap(app.searchFields.firstMatch.buttons.firstMatch)      // das X
        gone(text("Slow Piano Kettle"))
        see(text("Sender suchen"))
    }

    /// Sucht beim Tippen, ohne Eingabetaste (fragt das echte Verzeichnis).
    func testSearchWhileTyping() {
        launch("-screenshotTab", "add", "-recentSearches", "")
        let field = app.searchFields.firstMatch
        tap(field.buttons.firstMatch)
        gone(text("Slow Piano Kettle"))
        tap(field)
        field.typeText("klassik radio")
        let hit = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'klassik radio'")).firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 20))
        picture("Beim Tippen")
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12))      // bleibt „k“
        see(text("Sender suchen"))
    }

    /// Ein hinzugefügter Treffer merkt sich die Suche; sie lässt sich wieder aufrufen und löschen.
    func testRecentSearches() {
        launch("-screenshotTab", "add", "-recentSearches", "jazz")
        tap(app.cells.buttons.matching(NSPredicate(format: "label == 'Hinzufügen'")).firstMatch)
        see(button("Aus deiner Liste entfernen"))
        let clear = app.searchFields.firstMatch.buttons.firstMatch
        tap(clear)
        let term = app.cells.buttons["piano"].firstMatch
        see(term)
        picture("Zuletzt gesucht")
        tap(term)                                       // fragt das echte Verzeichnis
        XCTAssertTrue(app.cells.buttons["Hinzufügen"].firstMatch.waitForExistence(timeout: 20))
        // Auch ein einzelnes Zeichen, mit der Eingabetaste gesucht, lässt sich wieder aufrufen.
        tap(clear)
        tap(app.searchFields.firstMatch)
        app.searchFields.firstMatch.typeText("x\n")
        XCTAssertTrue(app.cells.buttons["Hinzufügen"].firstMatch.waitForExistence(timeout: 20))
        tap(clear)
        tap(app.cells.buttons["x"].firstMatch)
        XCTAssertTrue(app.cells.buttons["Hinzufügen"].firstMatch.waitForExistence(timeout: 20))
        tap(clear)
        app.cells.buttons["x"].firstMatch.swipeLeft()
        picture("Wischen, Suchanfrage")
        tap(app.buttons.matching(NSPredicate(format: "label == 'Löschen'")).firstMatch)
        gone(app.cells.buttons["x"].firstMatch)
        see(term)
        see(app.cells.buttons["jazz"].firstMatch)
        tap(button("Letzte Suchanfragen löschen"))
        gone(term)
        see(text("Sender suchen"))
    }

    func testAddByHand() {
        launch("-screenshotTab", "add")
        tap(button("plus"))
        let add = app.navigationBars["Manuell hinzufügen"].buttons["Hinzufügen"]
        see(add)
        picture("Manuell hinzufügen, leer")
        tap(app.navigationBars["Manuell hinzufügen"].buttons["Schließen"])
        gone(add)
        tap(button("plus"))
        see(add)
        XCTAssertFalse(add.isEnabled)
        enterStation("Mein Test", url: "https://example.com/test")
        picture("Manuell hinzufügen, ausgefüllt")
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
        choose("Filter", "Lieblingssongs")
        gone(text("Gespielt"))                      // gemerkt, aber noch nicht gespielt
        see(text("Im Vorlauf"))
        see(button(startingWith: "Kaffee um drei"))
        XCTAssertFalse(app.cells.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Papierflieger'")).firstMatch.exists)
        picture("Lieblingssongs")
        choose("Filter", "Alle Songs")
        picture("Verlauf")
        // In der Liste, nicht im Mini-Player.
        func played(_ name: String) -> XCUIElement {
            app.cells.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        }
        let first = played("Papierflieger"), later = played("Nachtzug nach Irgendwo")
        see(later)
        wait("jüngste zuerst") { first.frame.minY < later.frame.minY }
        XCTAssertTrue(played("Papierflieger").label.contains("Kupferwelle"))       // der Sender steht in jeder Zeile
        for _ in 0 ..< 4 where !text("Andere Sender").exists { app.swipeUp() }
        see(text("Andere Sender"))
        picture("Andere Sender")
        app.swipeDown(velocity: .fast)
        see(first)
        chooseOrder("Weitere", "Name")
        wait("nach Titel") { later.frame.minY < first.frame.minY }
        chooseOrder("Weitere", "Künstler:in")
        wait("nach Künstler:in") { first.frame.minY < later.frame.minY }
        chooseOrder("Weitere", "Name")
        wait("wieder nach Titel") { later.frame.minY < first.frame.minY }
        chooseOrder("Weitere", "Letztes Abspieldatum")
        wait("wieder nach Zeit") { first.frame.minY < later.frame.minY }
        tap(button(startingWith: "Zwischen den Wellen"))
        wait("springt hin") { button("Zwischen den Wellen, Arvid Moosgrün").exists }
        tap(button("Weitere"))
        see(button("Zur Playlist hinzufügen"))
        // Fragt erst; daneben tippen ändert nichts.
        let question = text("Möchtest du den Verlauf wirklich löschen?")
        tap(button("Verlauf löschen"))
        see(question)
        sleep(1)
        picture("Verlauf löschen")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
        gone(question)
        see(first)
        tap(button("Weitere"))
        tap(button("Verlauf löschen"))
        see(question)
        tap(button("Verlauf löschen"))
        gone(first)
        gone(later)
        see(played("Zwischen den Wellen"))      // was gerade läuft, bleibt
    }

    /// Vor dem Hinzufügen zur Playlist wird gefragt (Beispieldaten: Der einzelne Song gilt immer als schon enthalten).
    func testPlaylistQuestions() {
        launch("-screenshotTab", "history")
        for answer in ["Abbrechen", "Hinzufügen"] {
            choose("Weitere", "Zur Playlist hinzufügen")
            see(app.alerts.staticTexts.matching(NSPredicate(format: "label ENDSWITH 'Songs hinzufügen?'")).firstMatch)
            picture("Alle hinzufügen")
            tap(app.alerts.buttons[answer])
            gone(app.alerts.firstMatch)
        }
        for answer in ["Überspringen", "Erneut hinzufügen"] {
            menu(app.cells.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Nachtzug'")).firstMatch, "Zur Playlist hinzufügen")
            see(app.alerts.staticTexts["Der Song ist schon in deiner Playlist."])
            picture("Schon in der Playlist")
            tap(app.alerts.buttons[answer])
            gone(app.alerts.firstMatch)
        }
    }

    /// Die drei Punkte rechts in der Zeile öffnen das Menü, auch knapp daneben getippt; der Rest der Zeile springt zum Song.
    func testHistoryOpensSong() {
        launch("-screenshotTab", "history")
        let row = app.cells.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Zwischen den Wellen'")).firstMatch
        let current = button("Zwischen den Wellen, Arvid Moosgrün")      // im Mini-Player
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")      // Apple Music fehlt im Simulator
        for offset in [CGVector.zero, CGVector(dx: 6, dy: 14)] {
            see(row)
            let menus = app.cells.buttons.matching(NSPredicate(format: "label == 'Song-Menü'")).allElementsBoundByIndex
            guard let dots = menus.first(where: { row.frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }) else { return XCTFail("Kein Menü") }
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: dots.frame.midX + offset.dx, dy: dots.frame.midY + offset.dy)).tap()
            see(button("In Apple Music öffnen"))
            sleep(1)
            picture("Song-Menü")
            tap(button("In Apple Music öffnen"))
            let opened = safari.wait(for: .runningForeground, timeout: 40)
            picture("Song geöffnet")
            XCTAssertTrue(opened, "Öffnet den Song nicht")
            app.activate()
            see(row)
            XCTAssertFalse(current.exists)
        }
        tap(row)
        wait("springt hin") { current.exists }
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
        // Nur im Blatt suchen: Im Verlauf dahinter steht der Sender auch.
        let station = app.collectionViews.containing(NSPredicate(format: "label == '7 Tage'")).staticTexts["Kupferwelle"].firstMatch
        see(station)
        picture("Statistik")
        tap(button("Statistik löschen"))
        see(text("Das lässt sich nicht rückgängig machen."))
        tap(app.alerts.buttons["Löschen"])
        gone(station)
        tap(app.navigationBars["Statistik"].buttons["Schließen"])
        gone(app.navigationBars["Statistik"])
    }

    func testNoMusic() {
        launch("-screenshotTab", "noMusic")
        see(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[c] 'Übersprungen ('")).firstMatch)
        see(text("Sprache erkannt"))
        see(text("Ereignisse"))
    }
}
