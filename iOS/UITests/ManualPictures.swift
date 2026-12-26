import XCTest

/// Macht die Bilder für die Anleitung auf der Website (scripts/manual-screenshots.sh), auf Deutsch und Englisch.
/// Kein Klicktest: scripts/click-tests.sh lässt diese Klasse aus.
final class ManualPictures: ClickTest {
    private var german = true
    private func t(_ de: String, _ en: String) -> String { german ? de : en }

    private func start(_ arguments: String...) {
        let art = (ProcessInfo.processInfo.environment["DEMO_ART"] ?? "") + (german ? "/de" : "/en")
        app.launchArguments = ["-AppleLanguages", german ? "(de)" : "(en)", "-AppleLocale", german ? "de_DE" : "en_US", 
                               "-shazamEnabled", "<false/>", "-stationSort", "lastPlayed", "-libraryLayout", "grid",
                               "-demoArtwork", art, "-demoLikes", "<true/>"] + arguments
        app.launch()
        sleep(3)        // Cover laden
    }

    override func picture(_ name: String) {
        usleep(900_000)     // Animationen zu Ende
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = "\(german ? "de" : "en")--\(name)--"
        picture.lifetime = .keepAlways
        add(picture)
    }

    private func bothLanguages(_ work: () -> Void) {
        for language in [true, false] { german = language; work() }
    }

    private func barMenu(_ name: String) { tap(app.navigationBars.buttons[name].firstMatch) }

    func testPhoneStations() throws {
        try XCTSkipIf(isPad)
        bothLanguages {
            start()
            barMenu(t("Hinzufügen", "Add"))
            picture("iphone-add-menu")
            start()
            barMenu(t("Darstellung", "Appearance"))
            picture("iphone-view-menu")
            start()
            let station = button(startingWith: "Kupferwelle")
            menu(station)
            picture("iphone-station-menu")
            start()
            menu(station, t("Verschieben nach", "Move to"))
            picture("iphone-move-menu")
        }
    }

    /// Wischen gibt es nur in der Liste.
    func testPhoneSwipes() throws {
        try XCTSkipIf(isPad)
        bothLanguages {
            start("-libraryLayout", "list")
            let station = app.cells.buttons["Funkelfunk"].firstMatch
            see(station)
            func drag(_ from: Double, _ to: Double) {
                station.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
                    .press(forDuration: 0.05, thenDragTo: station.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5)),
                           withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            drag(0.75, 0.4)
            picture("iphone-swipe-delete")
            start("-libraryLayout", "list")
            drag(0.25, 0.6)
            picture("iphone-swipe-favorite")
            start()
            tap(button(startingWith: "Funkelfunk"))
            see(app.alerts.firstMatch)
            picture("iphone-switch")
        }
    }

    func testPhoneSongs() throws {
        try XCTSkipIf(isPad)
        bothLanguages {
            start("-screenshotTab", "add")
            picture("iphone-search")
            start("-screenshotTab", "history", "-skipsDisliked", "<true/>")
            menu(app.cells.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", t("Nachtzug", "Night Train"))).firstMatch)
            picture("iphone-song-menu")
            start("-screenshotTab", "history")
            barMenu(t("Weitere", "More"))
            picture("iphone-history-menu")
            start("-screenshotTab", "history", "-screenshotStats", "1")
            picture("iphone-statistics")
        }
    }

    func testPhoneSettings() throws {
        try XCTSkipIf(isPad)
        bothLanguages {
            start("-screenshotPlayer", "1")
            tap(button("Sleep-Timer").exists ? button("Sleep-Timer") : button("Sleep Timer"))
            picture("iphone-sleep")
            for (name, page) in [("playback", t("Wiedergabe", "Playback")), ("skip", t("Überspringen", "Skip")), ("music", t("Musik", "Music")),
                                 ("data", t("Daten", "Data"))] {
                start("-skipsDisliked", "<true/>")
                tap(button("gearshape"))
                tap(button(page))
                picture("iphone-settings-" + name)
            }
        }
    }

    /// Gehört nicht in die Anleitung, sondern auf die Website und in die README.
    func testPadWebsite() throws {
        try XCTSkipUnless(isPad)
        XCUIDevice.shared.orientation = .landscapeLeft
        bothLanguages {
            start("-screenshotTab", "history")
            picture("screenshot-ipad-history")
            start()
            picture("screenshot-ipad-home")
            start("-screenshotPlayer", "1")
            picture("screenshot-ipad-player")
            start("-screenshotTab", "noMusic")
            picture("screenshot-ipad-no-music")
        }
    }

    func testPad() throws {
        try XCTSkipUnless(isPad)
        XCUIDevice.shared.orientation = .landscapeLeft
        bothLanguages {
            start()
            menu(button(startingWith: "Funkelfunk"))
            picture("ipad-station-menu")
            start()
            tap(button("slider.horizontal.3"))
            picture("ipad-quick-settings")
            start("-screenshotTab", "noMusic")
            picture("ipad-no-music")
        }
    }
}
