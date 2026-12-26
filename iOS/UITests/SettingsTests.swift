import XCTest

/// Jede Seite der Einstellungen, auf iPhone und iPad gleich.
final class SettingsTests: ClickTest {
    private func open(_ page: String) {
        launch()
        if isPad {
            tap(button("slider.horizontal.3"))
            tap(button("Einstellungen …"))
        } else {
            tap(button("gearshape"))
        }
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
        pick("Maximaler Puffer", "1 Stunde", back: "2 Stunden")
        flip("Letzten Sender beim Start abspielen")
        toggle("Mehrere Sender puffern")
        pick("Anzahl der Sender", "3", back: "2")
        toggle("Mehrere Sender puffern")
        gone(button(startingWith: "Anzahl der Sender"))
        flip("Format und Bitrate anzeigen")
        flip("Leiser Ton beim Nachpuffern")
        close()
    }

    func testSkipping() {
        open("Überspringen")
        pick("Sprache:", "Stumm", back: "Überspringen")
        pick("Sicherheitsabstand am Songanfang", "5 s", back: "1 s")
        pick("Sicherheitsabstand am Songende", "250 ms", back: "1 s")
        pick("Ein- und Ausblenden", "2 s", back: "Aus")
        flip("Unbeliebte Songs überspringen")
        close()
    }

    func testMusic() {
        open("Musik")
        pick("Songs öffnen in", "Spotify", back: "Apple Music")
        flip("Gleichmäßige Lautstärke")
        flip("Shazam-Erkennung")
        see(app.switches["Mitteilen, wenn einer kommt"])
        close()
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
        see(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Version 1.'")).firstMatch)
        see(button("Datenschutz"))
        close()
    }

    /// Der Daumen runter erscheint erst mit der Einstellung; der Song lässt sich dort zurückholen.
    func testDislikedSongComesBack() {
        open("Überspringen")
        let toggle = app.switches["Unbeliebte Songs überspringen"].firstMatch
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -30, dy: 0)).tap()
        waitValue(toggle, "1")
        close()
        if !isPad { tap(button(startingWith: "Papierflieger")) }
        tap(app.buttons["hand.thumbsdown"].firstMatch)
        see(text("Kaffee um drei"))      // springt gleich weiter
        if isPad {
            tap(button("slider.horizontal.3"))
            tap(button("Einstellungen …"))
        } else {
            swipeSheetAway()
            tap(button("gearshape"))
        }
        tap(button("Überspringen"))
        tap(button(startingWith: "Unbeliebte Songs, 1"))
        see(text("Papierflieger"))
        tap(button("Wieder spielen"))
        see(text("Keine Songs"))
    }
}
