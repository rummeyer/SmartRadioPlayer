import XCTest

/// Jede Seite der Einstellungen, auf iPhone und iPad gleich.
final class SettingsTests: ClickTest {
    private func open(_ page: String) {
        launch()
        openSettings()
        see(app.navigationBars["Einstellungen"])
        tap(button(page))
        see(app.navigationBars[page])
    }

    private func close() {
        tap(button("Schließen"))
        gone(button("Schließen"))
    }

    func testPlayback() {
        open("Wiedergabe")
        pick("Puffern beim Start", "5 min", back: "2 min")
        pick("Puffern beim Start", "20 min", back: "20 min")
        pick("Maximaler Puffer", "30 min", back: "30 min")
        see(text("Beim Start puffert die App höchstens 15 min."))
        picture("Halber Puffer")
        pick("Maximaler Puffer", "1 Stunde", back: "2 Stunden")
        pick("Puffern beim Start", "5 min", back: "2 min")
        flip("Letzten Sender beim Start abspielen")
        toggle("Mehrere Sender puffern")
        pick("Anzahl der Sender", "3", back: "2")
        toggle("Mehrere Sender puffern")
        gone(button(startingWith: "Anzahl der Sender"))
        flip("Format und Bitrate anzeigen")
        pick("Ton beim Puffern", "Aus", back: "Sound")
        close()
    }

    func testSkipping() {
        open("Überspringen")
        pick("Sprache:", "Stumm", back: "Überspringen")
        pick("Sicherheitsabstand am Songanfang", "5 s", back: "1 s")
        pick("Sicherheitsabstand am Songende", "10 s", back: "1 s")
        pick("Überblenden", "10 s", back: "Aus")
        flip("Unbeliebte Songs überspringen")
        close()
    }

    func testMusic() {
        open("Musik")
        pick("Songs öffnen in", "Spotify", back: "Apple Music")
        flip("Gleichmäßige Lautstärke")
        flip("Shazam-Erkennung")
        see(app.switches["Mitteilung senden"])
        close()
    }

    /// Die Liste der Lieblingssongs zeigt den Daumen von eben und nimmt ihn wieder zurück.
    func testFavoriteSongsList() {
        launch("-demoLikes", "YES")
        openSettings()
        tap(button("Musik"))
        tap(button(startingWith: "Lieblingssongs, "))
        picture("Lieblingssongs")
        // Wie in Apple Music sortieren.
        let (paper, coffee) = (app.cells.staticTexts["Papierflieger"].firstMatch, app.cells.staticTexts["Kaffee um drei"].firstMatch)
        see(app.cells.staticTexts["3:18"].firstMatch)
        picture("Liste")
        let more = app.navigationBars["Lieblingssongs"].buttons["Sortieren nach"].firstMatch
        tap(more)
        tap(button("Künstler:in"))      // „Titel“ heißt auf dem iPad auch das Cover im Player
        wait("nach Künstler:in") { coffee.frame.minY < paper.frame.minY }
        tap(more)
        see(button("Letztes Abspieldatum"))
        sleep(1)
        picture("Sortieren")
        tap(button("Favorisierungsdatum"))
        wait("nach Datum") { paper.frame.minY < coffee.frame.minY }
        tap(more)
        see(button(startingWith: "Favorisierungsdatum"))
        sleep(1)
        picture("Sortieren nach Datum")
        tap(button(startingWith: "Favorisierungsdatum"))      // schon gewählt: ändert nichts
        // Jeder Song hat sein eigenes Menü.
        let menus = app.cells.buttons.matching(NSPredicate(format: "label == 'Weitere'"))
        let before = menus.count
        see(menus.firstMatch)
        // Auch knapp neben die drei Punkte getippt.
        menus.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 6, dy: 14)).tap()
        see(button("In Apple Music öffnen"))
        sleep(1)
        picture("Songmenü")
        tap(button("Löschen"))
        wait("entfernt") { menus.count == before - 1 }
        for left in (0..<(before - 1)).reversed() {
            app.cells.containing(NSPredicate(format: "label == 'Weitere'")).firstMatch.swipeLeft()
            picture("Wischen, Song")
            tap(button("Löschen"))
            wait("weggewischt") { menus.count == left }
        }
        see(text("Noch keine Lieblingssongs"))
        picture("Lieblingssongs, leer")
    }

    func testDataExportImportAndHistory() {
        open("Daten")
        flip("Verlauf beim Start leeren")
        tap(button("Verlauf löschen"))
        let question = text("Möchtest du den Verlauf wirklich löschen?")
        see(question)
        sleep(1)
        picture("Verlauf löschen")
        tap(button("Abbrechen"))
        gone(question)
        for name in ["Exportieren …", "Importieren …"] {
            tap(button(name))
            // Die Dateiauswahl gehört dem System: „Abbrechen“ steht auf dem iPad in der Seitenleiste, auf dem iPhone je
            // nach Ort oben oder gar nicht.
            let files = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
            see(files, timeout: 20)
            sleep(2)        // öffnet erst „Durchsuchen“, dann den Ordner
            let cancel = app.navigationBars.buttons["Abbrechen"].firstMatch
            if cancel.exists {
                cancel.tap()
            } else {
                files.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
                    .press(forDuration: 0.05, thenDragTo: app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
            }
            gone(files)
        }
        close()
    }

    func testAbout() {
        open("Info")
        for link in ["Website", "Anleitung", "Datenschutz"] { see(button(link)) }
        picture("Info")
        let version = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Version 1.'")).firstMatch
        see(version)
        XCTAssertLessThan(version.frame.maxY, app.windows.firstMatch.frame.maxY, "nur mit Scrollen zu sehen")
        see(text("Designed with ❤️"))
        // Im Simulator fehlt Mail: Die Adresse steht dann im Hinweis.
        tap(button("Feedback senden …"))
        see(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'info@rummeyer.com'")).firstMatch)
        tap(button("OK"))
        close()
    }

    /// Der Daumen runter erscheint erst mit der Einstellung; der Song lässt sich dort zurückholen.
    func testDislikedSongComesBack() {
        open("Überspringen")
        toggle("Unbeliebte Songs überspringen")
        close()
        if !isPad { tap(button(startingWith: "Papierflieger")) }
        tap(app.buttons["hand.thumbsdown"].firstMatch)
        see(text("Kaffee um drei"))      // springt gleich weiter
        if !isPad { swipeSheetAway() }
        openSettings()
        tap(button("Überspringen"))
        tap(button(startingWith: "Unbeliebte Songs, 1"))
        see(text("Papierflieger"))
        see(app.cells.staticTexts["3:18"].firstMatch)
        picture("Unbeliebte Songs")
        tap(app.cells.buttons["Weitere"].firstMatch)
        see(button("In Apple Music öffnen"))
        sleep(1)
        picture("Unbeliebte Songs, Menü")
        tap(button("Löschen"))
        see(text("Noch keine Songs"))
        picture("Unbeliebte Songs, leer")
    }
}
