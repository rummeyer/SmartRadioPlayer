import XCTest

/// Gemeinsames für die Klicktests: Die App läuft auf Deutsch mit erfundenen Sendern und Songs (`-demoArtwork`).
class ClickTest: XCTestCase {
    let app = XCUIApplication()
    var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    override func setUp() {
        continueAfterFailure = false
    }

    /// Bei einem Fehler steht im Protokoll, was gerade zu sehen war.
    override func record(_ issue: XCTIssue) {
        print("== Oberfläche beim Fehler\n\(app.debugDescription)\n== Ende der Oberfläche")
        super.record(issue)
    }

    /// Gelten zusätzlich bei jedem Start in diesem Test.
    var extraArguments: [String] = []

    private static var isWarm = false

    /// Ein frisch gestarteter iPad-Simulator verschluckt manchmal den allerersten Tipp in ein Menü, danach keinen mehr,
    /// auch nicht nach einem Neustart der App. Ab dann zählt jeder Tipp.
    private func warmUp() {
        launch()
        tap(button("Weitere"))
        let current = button("Eigene Reihenfolge")      // schon gewählt: ändert nichts
        tap(current)
        if !current.waitForNonExistence(timeout: 4) { current.tap() }
        gone(current)
        app.terminate()
    }

    /// Filter und Darstellung merkt sich die App: Wer sie ändert, stellt sie zurück.
    /// Zuerst die ersten Sender der Vorführung, außer ein Test sortiert selbst (`sorts`).
    func launch(demo: Bool = true, sorts: Bool = false, _ arguments: String...) {
        if isPad && !Self.isWarm {
            Self.isWarm = true
            warmUp()
        }
        app.launchArguments = ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE", "-mode", "skip",
                               "-shazamEnabled", "<false/>"]
            + (sorts ? [] : ["-stationSort", "lastPlayed"])
            + (demo ? ["-demoArtwork", "/tmp/keine-bilder"] : []) + arguments + extraArguments
        app.launch()
    }

    func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    func button(startingWith name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }
    /// Ohne Groß und klein: iOS 18 zeigt Überschriften in Großbuchstaben.
    func text(_ name: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", name)).firstMatch
    }

    func see(_ element: XCUIElement, timeout: Double = 8, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.exists || element.waitForExistence(timeout: timeout), "Fehlt: \(element)", file: file, line: line)
    }

    func gone(_ element: XCUIElement, timeout: Double = 8, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(!element.exists || element.waitForNonExistence(timeout: timeout), "Noch da: \(element)", file: file, line: line)
    }

    func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        see(element, file: file, line: line)
        wait("bedienbar: \(element)", file: file, line: line) { element.isEnabled && !element.frame.isEmpty }
        element.tap()
    }

    func wait(_ what: String, timeout: Double = 8, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < end else { return XCTFail("Nicht eingetreten: \(what)", file: file, line: line) }
            usleep(100_000)
        }
    }

    func waitValue(_ element: XCUIElement, _ value: String, timeout: Double = 8, file: StaticString = #filePath, line: UInt = #line) {
        wait("„\(value)“, ist „\(element.value ?? "")“", timeout: timeout, file: file, line: line) { element.value as? String == value }
    }

    /// Schaltet um und wieder zurück.
    func flip(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 1...2 { toggle(name, file: file, line: line) }
    }

    func toggle(_ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let toggle = app.switches[name].firstMatch
        _ = toggle.waitForExistence(timeout: 2)      // erst suchen: Beim Seitenwechsel gibt es kurz eine Liste mehr
        // Im niedrigen Blatt auf dem iPad liegen die letzten Zeilen unter dem Rand oder schauen nur halb hervor: Ein Tipp daneben schlösse es.
        if let list = app.collectionViews.allElementsBoundByIndex.last,
           !(toggle.exists && toggle.isHittable && toggle.frame.maxY < list.frame.maxY) { list.swipeUp() }
        see(toggle, file: file, line: line)
        let expected = toggle.value as? String == "1" ? "0" : "1"
        // Nur der Schalter selbst reagiert, nicht die ganze Zeile.
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -30, dy: 0)).tap()
        waitValue(toggle, expected, file: file, line: line)
    }

    /// Wählt im Menü einer Einstellung `option` und danach wieder `original`.
    func pick(_ name: String, _ option: String, back original: String, file: StaticString = #filePath, line: UInt = #line) {
        see(button(name), file: file, line: line)
        for choice in [option, original] {
            // Hinter dem Blatt heißt auf dem iPad auch das Megafon so.
            let picker = app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex.last!
            tap(picker, file: file, line: line)
            let entries = app.buttons.matching(NSPredicate(format: "label == %@", choice))
            see(entries.firstMatch, file: file, line: line)
            tap(entries.allElementsBoundByIndex.last!, file: file, line: line)
            wait("\(name): \(choice)", file: file, line: line) { picker.staticTexts[choice].exists }
        }
    }

    /// Zum Ansehen im Ergebnis des Laufs.
    func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    /// Füllt das Formular „Manuell hinzufügen“ aus.
    func enterStation(_ name: String, url: String) {
        tap(app.textFields[isPad ? "Name des Senders" : "Name"])
        app.typeText(name)
        tap(app.textFields[isPad ? "Stream-URL (MP3, AAC, Ogg, FLAC)" : "Stream-URL"])
        app.typeText(url)
    }

    func openSettings() {
        if isPad {
            tap(button("slider.horizontal.3"))
            tap(button("Einstellungen …"))
        } else {
            tap(button("gearshape"))
        }
    }

    /// Öffnet das Kontextmenü und wählt nacheinander `entries`. Tippt über den Home-Bildschirm: Direkt würde der Test
    /// auf iOS 26 bei offenem Menü jedes Mal 60 s auf das Ende der Animationen warten.
    func menu(_ element: XCUIElement, _ entries: String..., file: StaticString = #filePath, line: UInt = #line) {
        see(element, file: file, line: line)
        let screen = XCUIApplication(bundleIdentifier: "com.apple.springboard").coordinate(withNormalizedOffset: .zero)
        func middle(_ element: XCUIElement) -> XCUICoordinate {
            screen.withOffset(CGVector(dx: element.frame.midX, dy: element.frame.midY))
        }
        middle(element).press(forDuration: 1.2)
        for name in entries {
            let entry = button(name)
            see(entry, file: file, line: line)
            usleep(600_000)     // bis das Menü steht
            middle(entry).tap()
        }
    }

    /// Das oberste Blatt nach unten wegwischen.
    func swipeSheetAway() {
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: isPad ? 0.06 : 0.1))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
    }
}
