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
        see(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'In Apple Music öffnen'")).firstMatch)
        let remove = app.buttons.matching(NSPredicate(format: "label == 'Entfernen'"))
        see(remove.firstMatch)
        let before = remove.count
        app.cells.containing(.button, identifier: "xmark").firstMatch.swipeLeft()
        tap(button("Löschen"))
        wait("weggewischt") { remove.count == before - 1 }
        for left in (0..<(before - 1)).reversed() {
            remove.firstMatch.tap()
            wait("entfernt") { remove.count == left }
        }
        see(text("Noch keine Lieblingssongs"))
    }

    func testDataExportImportAndHistory() {
        open("Daten")
        flip("Verlauf beim Start leeren")
        tap(button("Verlauf löschen"))
        see(button("Löschen"))
        // Ab iOS 26 eine Tafel ohne „Abbrechen“: daneben tippen.
        if button("Abbrechen").exists {
            button("Abbrechen").tap()
        } else {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()
        }
        gone(button("Löschen"))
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
        picture("Unbeliebte Songs")
        tap(button("Entfernen"))
        see(text("Keine Songs"))
    }
}
