#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Foundation
import SmartRadioCore
import SwiftUI

/// Ein tatsächlich gehörter Titel (für den Wiedergabeverlauf).
struct HistoryItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var date: Date
    var stationID: String
    var stationName: String
    var streamTitle: String
    var eventTime: Double
    var track: RecognizedTrack?
    /// Puffer-Sitzung; nur Einträge der laufenden Sitzung liegen noch im Puffer.
    var session: UUID?
    /// Länge des Titels in Sekunden, sobald der nächste Titel begonnen hat.
    var duration: Double?
    /// Übersprungen, also nicht gehört. Steht trotzdem hier: Die Liste folgt dem Sender.
    var skipped: Bool?

    var title: String { track?.title ?? splitStreamTitle(streamTitle).main }
    var subtitle: String {
        if let artist = track?.artist { return artist }
        return splitStreamTitle(streamTitle).secondary ?? stationName
    }
    /// Der Sender als eigene Zeile; nil, wenn er mangels Interpret schon in `subtitle` steht.
    var stationLine: String? { subtitle == stationName ? nil : stationName }
}

struct NowPlaying {
    var title: String
    var subtitle: String
    var artworkURL: URL?
    var link: SongLink?
    var isAd: Bool
    var recognized: Bool
}

@MainActor
final class RadioController: ObservableObject {
    @Published private(set) var stations: [StationProfile]
    @Published private(set) var folders: [String]
    /// Wann jeder Sender auf diesem Gerät zuletzt gestartet wurde, nach ID.
    @Published private(set) var lastPlayed: [String: Date] = [:]
    @Published private(set) var station: StationProfile
    @Published private(set) var snapshot = EngineSnapshot()
    @Published private(set) var connection: StreamState = .idle {
        didSet { updateRefills() }
    }
    @Published private(set) var isPlaying = false
    /// Der Stream ist angehalten: keine Verbindung, kein Puffern. Der Puffer bleibt erhalten.
    @Published private(set) var isStreamingPaused = false {
        didSet {
            updateRefills()
            if !isStreamingPaused { staysStopped = false }
        }
    }
    /// An einer Pause auffüllen hilft nur, solange auch etwas ankommt.
    private func updateRefills() { engine.refillsAtBreaks = !isStreamingPaused && connection == .streaming }
    /// Von Hand angehalten: Dann geht das Puffern nicht von selbst wieder an, sondern erst mit dem Knopf, „Abspielen“ am Ende oder „Live“.
    private var staysStopped = false
    /// Dann ist auch der letzte Ton im Puffer zu hören gewesen.
    private var bufferEnds: Date?
    @Published private(set) var recentEvents: [LoggedEvent] = []
    @Published private(set) var history: [HistoryItem] = []
    @Published private(set) var recognized: [Double: RecognizedTrack] = [:]
    @Published private(set) var shazamStatus: String?
    @Published private(set) var isRecognizing = false
    /// Gerade von Hand angestoßen, für das, was zu hören ist.
    @Published private var isRecognizingHeard = false

    @Published var mode: SkipMode {
        didSet {
            // Steht die Wiedergabe vor einer Pause, soll die Wahl sofort zu hören sein, nicht erst nach der gelieferten Stille.
            if isWaitingForMusic { reposition { [mode] in $0.mode = mode } } else { engine.mode = mode }
        }
    }

    /// Sicherheitsabstand um Abschnitte ohne Musik, getrennt für das Ende des Songs davor und den Anfang des nächsten.
    @Published var cutMargin: CutMargin {
        didSet {
            engine.cutMargin = cutMargin
            UserDefaults.standard.set(cutMargin.songEnd, forKey: SettingsKey.cutMargin)
            UserDefaults.standard.set(cutMargin.songStart, forKey: SettingsKey.cutMarginStart)
        }
    }

    /// So viele Sekunden wird an jedem Schnitt in den nächsten Song übergeblendet; 0: gar nicht.
    @Published var cutFade: Double {
        didSet {
            engine.fade = cutFade
            UserDefaults.standard.set(cutFade, forKey: SettingsKey.cutFade)
            updateFormat()
            if isPlaying { reposition { _ in } }      // sonst spielte erst noch das schon Ausgelieferte
        }
    }

    /// Was beim Puffern zu hören ist: vor dem Start und sobald die Musik anhält, um nachzupuffern.
    @Published var bufferSound: BufferSound {
        didSet {
            engine.waitSound = bufferSound
            UserDefaults.standard.set(bufferSound.rawValue, forKey: SettingsKey.bufferSound)
            updateFormat()
            endBufferSound()      // `tick()` beginnt ihn neu
            if isPlaying, bufferSound == .sound, oldValue != .sound { reposition { _ in } }      // erst danach kann die Ausgabe mischen
        }
    }

    /// So viel wird gepuffert, bevor ein Sender von selbst losspielt: beim Start der App und nach einem Senderwechsel.
    /// Höchstens so weit hinter Live beginnt jede Wiedergabe.
    /// Kommt eine Pause zu nah an Live, um sie zu überspringen, wartet die Wiedergabe, bis dahinter wieder so viel Musik liegt.
    @Published var initialBufferMinutes: Double {
        didSet {
            UserDefaults.standard.set(initialBufferMinutes, forKey: SettingsKey.initialBufferMinutes)
            applyBufferSize()
        }
    }

    /// Format, Bitrate und Abtastrate unter dem Sendernamen.
    @Published var showsStreamFormat: Bool {
        didSet { UserDefaults.standard.set(showsStreamFormat, forKey: SettingsKey.showsStreamFormat) }
    }

    /// So viel hält der Puffer insgesamt höchstens (zurück und voraus, alle Sender zusammen) – er liegt im Arbeitsspeicher.
    @Published var maxBufferMinutes: Double {
        didSet {
            UserDefaults.standard.set(maxBufferMinutes, forKey: SettingsKey.maxBufferMinutes)
            applyBufferSize()
        }
    }

    /// So viel bekommt jeder Sender davon.
    var stationBufferMinutes: Double { BufferShare.minutes(of: maxBufferMinutes, stations: buffersPrevious ? bufferedStations : 1) }

    /// „Puffern beim Start“, soweit der Puffer des Senders dafür reicht.
    var startDelayMinutes: Double { BufferShare.startDelay(initialBufferMinutes, buffer: stationBufferMinutes) }

    private func applyBufferSize() {
        for e in [engine] + parked.map(\.engine) {
            e.setMaxBuffer(stationBufferMinutes * 60)
            e.waitTarget = startDelay
        }
    }

    @Published var shazamEnabled: Bool {
        didSet {
            UserDefaults.standard.set(shazamEnabled, forKey: SettingsKey.shazamEnabled)
            if shazamEnabled { shazamRetryAfter = nil; shazamStatus = nil }
        }
    }

    @Published var volume: Double {
        didSet {
            if volume > 0 { isMuted = false }
            player.setVolume(effectiveVolume)
            UserDefaults.standard.set(volume, forKey: SettingsKey.volume)
        }
    }

    /// Stummschaltung per Klick auf das Lautsprecher-Symbol (Lautstärke bleibt erhalten).
    @Published var isMuted = false {
        didSet { player.setVolume(effectiveVolume) }
    }

    /// Alle Songs gleich laut.
    @Published var evenVolume: Bool {
        didSet {
            UserDefaults.standard.set(evenVolume, forKey: SettingsKey.evenVolume)
            updateFormat()
            updateEvenVolume()
            if isPlaying { reposition { _ in } }      // sonst spielte erst noch das schon Ausgelieferte
        }
    }

    /// „Gefällt mir nicht“ anwenden. Gemerkt wird Weggedrücktes auch ohne diese Einstellung.
    @Published var skipsDisliked: Bool {
        didSet {
            UserDefaults.standard.set(skipsDisliked, forKey: SettingsKey.skipsDisliked)
            updateBlockedSongs()
        }
    }

    /// Mitteilung, sobald ein Lieblingssong im Vorlauf liegt.
    @Published var notifiesFavorites: Bool {
        didSet { UserDefaults.standard.set(notifiesFavorites, forKey: SettingsKey.notifiesFavorites) }
    }

    /// Die zuletzt gehörten Sender weiter puffern, um ohne Wartezeit zurückzuwechseln.
    @Published var buffersPrevious: Bool {
        didSet {
            UserDefaults.standard.set(buffersPrevious, forKey: SettingsKey.buffersPrevious)
            trimParked()
            applyBufferSize()
        }
    }

    /// Wie viele Sender dann gleichzeitig puffern, der laufende mitgezählt.
    @Published var bufferedStations: Int {
        didSet {
            UserDefaults.standard.set(bufferedStations, forKey: SettingsKey.bufferedStations)
            trimParked()
            applyBufferSize()
        }
    }

    /// Offene Frage vor dem Senderwechsel: Der Puffer des laufenden Senders ginge dabei verloren.
    struct StationSwitch {
        /// Sender, dessen Puffer dabei verloren geht.
        let lost: String
        let target: StationProfile
        let buffered: Double
    }
    @Published var pendingSwitch: StationSwitch?

    private var effectiveVolume: Float { isMuted ? 0 : Float(volume * sleepVolume) }

    func toggleMute() { isMuted.toggle() }

    private(set) var engine: TimeShiftEngine
    private var bufferer: StationBufferer
    private var player: PlaybackOutput
    private let logger = EventLogger(stationID: "smartradio")
    private let shazam = ShazamRecognizer()
    private var timer: Timer?
    private var positionRecheck = PositionRecheck()
    /// Wo `recognizeStart` zuletzt nachgehört hat.
    private var checkedStart: Double?
    /// Nach einem Fehler (z. B. HTTP 401 vom Shazam-Server) erst nach einer Pause erneut versuchen.
    private var shazamRetryAfter: Date?
    private var shazamErrors = 0
    /// Wiedergabe gewünscht, aber es ist noch nicht genug gepuffert.
    @Published private var playWhenReady = false
    /// Der Player läuft schon vor dem Start und spielt den Ton beim Puffern.
    private var playsBufferSound = false
    /// Der Start wartet auf die eingestellte Pufferzeit: beim Starten der App und nach einem Senderwechsel.
    /// „Abspielen“ beginnt schon nach `minimumBuffer`.
    private var isAutostarting = false
    /// Die Wartezeit begann mit einem Senderwechsel, nicht beim Start der App.
    private var waitsAfterSelect = false
    /// iPhone und iPad: Siri, Kurzbefehle und Widgets wecken die App auch ohne Fenster. Von selbst spielt sie erst, wenn man sie öffnet.
    private var autostartsWhenOpened = false
    /// Sein Puffern brach im Hintergrund ab: Die eingestellte Pufferzeit beginnt beim Öffnen von vorn.
    private var launchBufferIsStale = false
    private var nextPlayerRecovery = Date.distantPast
    private let speechDetector = SpeechDetector()
    private var speechBusy = false
    private var speechUsesOwnNet = false
    private var recheckBusy = false
    private var recheckAfter = Date.distantPast
    /// Wechselt mit jedem neuen Puffer (Senderwechsel, Neustart) – Streamzeiten gelten nur innerhalb einer Sitzung.
    private(set) var sessionID = UUID()
    private var sessionState = SessionState()

    private var levelBusy = false
    /// Zählt Senderwechsel: Ergebnisse einer Klanganalyse von davor gelten nicht mehr.
    private var analysisRun = 0

    /// Die vorigen Sender, die im Hintergrund weiter puffern, der zuletzt gehörte am Ende.
    @Published private var parked: [ParkedStation] = []

    @Published private(set) var skipList = SkipList()
    private(set) var blockedSongs: [BlockedSong] = []
    private var isBlockedCache: [SongName: Bool] = [:]

    @Published private(set) var sleepTimer: SleepTimer?
    /// Sekunden bis zum Anhalten, solange der Timer läuft.
    @Published private(set) var sleepRemaining: Double?
    private var sleepVolume = 1.0

    /// Die eigene Hörstatistik; `allStats` zählt die anderen Geräte dazu.
    private(set) var stats = ListeningStats()
    private var statsSync: StatsSync?
    var allStats: ListeningStats { stats.adding(statsSync?.others ?? []) }
    private var statsClock: (date: Date, engine: ObjectIdentifier, skipped: Double)?
    private var statsSaved = Date()
    private var ticks = 0

    /// Gleicht Sender und Ordner per iCloud mit den anderen Geräten ab.
    private var librarySync: LibrarySync?

    @Published private(set) var favoriteSongs = FavoriteSongs() { didSet { isFavoriteCache.removeAll() } }
    private var isFavoriteCache: [SongName: Bool] = [:]
    private var favoritesSync: FavoritesSync?
    private var skipListSync: SkipListSync?
    private var favoriteAlerts = FavoriteAlerts()
    private let favoriteNotifier = FavoriteNotifier()

    private var historyChanged = false
    private static let historyQueue = DispatchQueue(label: "History", qos: .utility)
    private nonisolated static var historyURL: URL { StationProfile.supportDirectory.appendingPathComponent("history.json") }
    private static var skipListURL: URL { StationProfile.supportDirectory.appendingPathComponent("skiplist.json") }
    private static var statsURL: URL { StationProfile.supportDirectory.appendingPathComponent("stats.json") }
    private static var favoritesURL: URL { StationProfile.supportDirectory.appendingPathComponent("favorite-songs.json") }

    /// Falsch, solange noch kein Sender angelegt ist (dann ist `station` nur ein Platzhalter).
    var hasStation: Bool { station.id != StationProfile.none.id }

    init(inBackground: Bool = false) {
        let defaults = UserDefaults.standard
        // Neue Installationen beginnen leer; Sender kommen über „Sender hinzufügen“.
        let library = StationProfile.loadLibrary()
        let stations = library.stations.datingAdded()
        // Nur lokal: Es ist keine Änderung, die andere Geräte überschreiben dürfte.
        if stations != library.stations { StationProfile.saveLibrary(stations: stations, folders: library.folders) }
        let station = stations.first { $0.id == defaults.string(forKey: SettingsKey.lastStationID) } ?? stations.first ?? .none
        self.stations = stations
        self.folders = library.folders
        self.station = station
        mode = .skip      // bei jedem Start; eine andere Wahl gilt, bis die App beendet wird
        // Früher galt ein Wert für beides, und es ging auch weniger als 1 s.
        let songEnd = max(1, defaults.double(forKey: SettingsKey.cutMargin))
        cutMargin = CutMargin(songEnd: songEnd, songStart: max(1, defaults.object(forKey: SettingsKey.cutMarginStart) as? Double ?? songEnd))
        cutFade = defaults.double(forKey: SettingsKey.cutFade)
        bufferSound = SettingsKey.chosenBufferSound
        // Neuer Schlüssel: „startDelayMinutes“ früherer Versionen ließ nicht warten, meist stand es auf 30 min.
        initialBufferMinutes = max(Self.shortestInitialBuffer, defaults.double(forKey: SettingsKey.initialBufferMinutes))
        let maxBuffer = defaults.object(forKey: SettingsKey.maxBufferMinutes) as? Double ?? 120
        maxBufferMinutes = maxBuffer
        shazamEnabled = defaults.object(forKey: SettingsKey.shazamEnabled) as? Bool ?? true
        // Weiterspielen, wenn beim Beenden gespielt wurde – oder immer, falls so eingestellt.
        let autostart = (defaults.object(forKey: SettingsKey.playOnLaunch) as? Bool ?? true)
            || defaults.bool(forKey: Self.wasPlayingKey)
        playWhenReady = autostart && !inBackground
        isAutostarting = autostart && !inBackground
        autostartsWhenOpened = autostart && inBackground
        volume = defaults.object(forKey: SettingsKey.volume) as? Double ?? 1
        evenVolume = defaults.bool(forKey: SettingsKey.evenVolume)
        skipsDisliked = defaults.bool(forKey: SettingsKey.skipsDisliked)
        let severalStations = defaults.bool(forKey: SettingsKey.buffersPrevious)
        buffersPrevious = severalStations
        let counts = BufferShare.stationCounts
        let stationCount = min(max(defaults.integer(forKey: SettingsKey.bufferedStations), counts.lowerBound), counts.upperBound)
        bufferedStations = stationCount
        showsStreamFormat = defaults.object(forKey: SettingsKey.showsStreamFormat) as? Bool ?? true
        notifiesFavorites = defaults.bool(forKey: SettingsKey.notifiesFavorites)

        (engine, bufferer, player) = Self.makePipeline(for: station, mode: .skip,
                                                        bufferMinutes: BufferShare.minutes(of: maxBuffer, stations: severalStations ? stationCount : 1))
        engine.cutMargin = cutMargin
        engine.fade = cutFade
        engine.waitSound = bufferSound
        engine.waitTarget = startDelay
        engine.refillsAtBreaks = true
        sessionState.titleDelay = TitleDelay(samples: station.titleDelays ?? [])
        player.setVolume(effectiveVolume)
        #if DEBUG
        if let artwork = defaults.string(forKey: SettingsKey.demoArtwork) {
            loadDemo(artwork: URL(fileURLWithPath: artwork))
            return
        }
        #endif
        if defaults.bool(forKey: SettingsKey.clearHistoryOnLaunch) {
            saveHistory()      // leer
            writeHistory()
        } else {
            history = Self.loadHistory()
        }
        // Beim ersten Mal aus dem Verlauf, soweit er zurückreicht.
        lastPlayed = defaults.dictionary(forKey: Self.lastPlayedKey) as? [String: Date]
            ?? Dictionary(history.map { ($0.stationID, $0.date) }, uniquingKeysWith: max)
        func load<T: Decodable>(_ url: URL) -> T? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
        skipList = SkipList(entries: load(Self.skipListURL) ?? [])
        stats = load(Self.statsURL) ?? ListeningStats()
        favoriteSongs = load(Self.favoritesURL) ?? FavoriteSongs()
        #if DEBUG
        if let title = defaults.string(forKey: "testFavorite") {      // für die Klicktests
            favoriteSongs = FavoriteSongs(songs: [FavoriteSong(song: SongName(streamTitle: title), track: nil, added: Date())])
        }
        #endif
        #if os(iOS)
        if let last = defaults.object(forKey: Self.lastBufferedKey) as? Date, Date().timeIntervalSince(last) < 2 * 3600 { lostBuffer = true }
        forgetBuffer()
        #endif
        favoriteNotifier.onOpen = { [weak self] session, time in self?.openFavorite(session: session, time: time) }
        attachBufferer()
        if station.id != StationProfile.none.id { bufferer.start() } else { playWhenReady = false }

        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        #if os(macOS)
        // Ein offener Dialog (Update, Import) hielte sonst alles an, auch den automatischen Start.
        if let timer { RunLoop.main.add(timer, forMode: .modalPanel) }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveBeforeQuitting() }
        }
        #endif

        librarySync = LibrarySync { [weak self] library in self?.adoptLibrary(library) }
        librarySync?.start()
        if !Self.isDemo {
            favoritesSync = FavoritesSync(local: { [weak self] in self?.favoriteSongs ?? FavoriteSongs() }) { [weak self] remote in
                self?.favoriteSongs = remote
                self?.save(remote, to: Self.favoritesURL)
            }
            favoritesSync?.start()
            skipListSync = SkipListSync(local: { [weak self] in self?.skipList ?? SkipList() }) { [weak self] in self?.adoptSkipList($0) }
            skipListSync?.start()
            statsSync = StatsSync(onReset: { [weak self] in
                self?.stats = ListeningStats()
                self?.saveStats()
            }, onChange: { [weak self] in self?.objectWillChange.send() })
            statsSync?.start()
        }
    }

    /// iOS hat die App beendet oder jemand hat sie weggewischt: Der Puffer von vorhin ist weg. Die App sagt es beim Öffnen kurz.
    @Published var lostBuffer = false
    private static let lastBufferedKey = "lastBuffered"

    /// Mindestens eine Minute, wie bei der Frage vor einem Senderwechsel.
    private func noteBuffer() {
        #if os(iOS)
        if snapshot.bufferedDuration >= 60 { UserDefaults.standard.set(Date(), forKey: Self.lastBufferedKey) }
        #endif
    }

    /// Beim Beenden mit Absicht.
    func forgetBuffer() { UserDefaults.standard.removeObject(forKey: Self.lastBufferedKey) }

    private static let lastPlayedKey = "stationsLastPlayed"
    private static let wasPlayingKey = "wasPlaying"

    /// Screenshots mit erfundenen Inhalten: ohne fremde Logos.
    static var isDemo: Bool {
        #if DEBUG
        UserDefaults.standard.string(forKey: SettingsKey.demoArtwork) != nil
        #else
        false
        #endif
    }


    private static func makePipeline(for station: StationProfile, mode: SkipMode, bufferMinutes: Double)
        -> (TimeShiftEngine, StationBufferer, PlaybackOutput) {
        let engine = TimeShiftEngine(profile: station, mode: mode, maxBuffer: bufferMinutes * 60)
        let bufferer = StationBufferer(engine: engine)
        let player = PlaybackOutput(engine: engine)
        return (engine, bufferer, player)
    }

    private func attachBufferer() {
        bufferer.stream.onStateChange = { [weak self, weak bufferer] state in
            Task { @MainActor in
                guard let bufferer, self?.bufferer === bufferer else {
                    if let bufferer, let i = self?.parked.firstIndex(where: { $0.bufferer === bufferer }) { self?.parked[i].connection = state }
                    return
                }
                // Neu verbunden: Im Strom kann etwas fehlen, also gleich wieder prüfen.
                if state == .streaming, self?.connection != .streaming { self?.nextProbe = .distantPast }
                self?.connection = state
            }
        }
    }

    // MARK: Anzeige

    /// Format und Bitrate des Senders („MP3 · 192 kbit/s“), sobald sie gemessen sind.
    var streamFormat: String? {
        guard showsStreamFormat else { return nil }
        #if DEBUG
        if Self.isDemo { return StreamFormat(name: "MP3", bitrate: 192, sampleRate: 44100).text }
        #endif
        return bufferer.streamFormat?.text
    }

    var nowPlaying: NowPlaying {
        var now = currentNowPlaying
        if playWhenReady || isPreloading || isFilling, engine.format != nil { now.subtitle = bufferingText }
        if isWaitingForMusic {
            now = NowPlaying(title: String(localized: "Sprache"), subtitle: bufferingText,
                             artworkURL: nil, link: nil, isAd: true, recognized: false)
        }
        return now
    }

    /// Eine Pause des Senders war zu nah an Live: Die Wiedergabe wartet, bis dahinter der eingestellte Vorlauf liegt.
    var isWaitingForMusic: Bool { isPlaying && snapshot.isWaiting }

    /// Musik ist zu hören, aber weder Sender noch Shazam kennen den Titel (bisher).
    private var unknownTitle: NowPlaying {
        NowPlaying(title: station.name, subtitle: String(localized: "Titel noch unbekannt"),
                   artworkURL: nil, link: nil, isAd: false, recognized: false)
    }

    /// Position und Länge des Songs, der gerade zu hören ist, sofern Shazam beides kennt.
    var songProgress: SongProgress? {
        guard !playWhenReady, !isWaitingForMusic, let heard = songClock.value.map({ $0 + Date().timeIntervalSince1970 }) ?? heardTime, let current = snapshot.currentTitle, !current.isAd,
              let track = recognized[current.time], track.duration != nil else { return nil }
        guard var progress = sessionState.songPositions.progress(of: track, at: heard) else { return nil }
        let next = snapshot.titleEvents.first { $0.time > current.time }?.time ?? .infinity
        progress.limit(to: max(snapshot.oldestTime, current.time), min(snapshot.liveTime - 2, next))
        return progress
    }

    /// Springt zu einer Stelle des Songs, soweit sie im Puffer liegt.
    func seekInSong(to position: Double) {
        guard let progress = songProgress else { return }
        seek(to: progress.start + min(max(position, progress.reachable.lowerBound), progress.reachable.upperBound))
    }

    /// Weder Wiedergabe noch Puffern.
    private func pausedStation(isAd: Bool) -> NowPlaying {
        NowPlaying(title: station.name, subtitle: String(localized: "Angehalten"),
                   artworkURL: nil, link: nil, isAd: isAd, recognized: false)
    }

    /// Solange nichts spielt: wo die Wiedergabe beginnen würde (am Pufferanfang oder so weit hinter Live wie eingestellt).
    /// Den Song dort zeigt der Player schon beim Puffern, sonst stünde bis zum Start der Song von Live da.
    private var plannedStart: Double? {
        guard hasStation, !engine.isPlaybackActive, snapshot.liveTime > snapshot.oldestTime else { return nil }
        return max(snapshot.oldestTime, snapshot.liveTime - startDelay)
    }

    /// Die Stelle, deren Titel der Player zeigt.
    private var shownTime: Double { plannedStart ?? snapshot.referenceTime }

    /// Am Pufferanfang zählt ein Titel aus den ersten Sekunden mit: Der Sender schickt ihn erst kurz nach dem Verbinden.
    /// So bleibt der Titel derselbe, ob beim Puffern oder gleich nach dem Start.
    private var shownTitle: TitleInfo? {
        let t = shownTime
        return snapshot.titleEvents.last { $0.time <= t }
            ?? snapshot.titleEvents.first.flatMap { $0.time <= snapshot.oldestTime + 3 ? $0 : nil }
    }

    private var currentNowPlaying: NowPlaying {
        guard let current = shownTitle else {
            // Bei angehaltenem Puffern spielt der Rest des Puffers, ohne dass eine Verbindung besteht.
            if isPlaying, connection == .streaming || isStreamingPaused, !snapshot.isMuted { return unknownTitle }
            if isStreamingPaused, !isPlaying { return pausedStation(isAd: false) }
            let sub: String
            switch connection {
            case .streaming: sub = String(localized: "Puffert …")
            case .connecting: sub = String(localized: "Verbinde …")
            case .reconnecting, .failed: sub = String(localized: "Keine Verbindung – neuer Versuch …")
            case .unsupported: sub = String(localized: "Format nicht unterstützt")
            default: sub = isPlaying ? String(localized: "Verbinde …") : String(localized: "Angehalten")
            }
            return NowPlaying(title: station.name, subtitle: sub, artworkURL: nil, link: nil, isAd: false, recognized: false)
        }
        if current.isAd {
            // Manche Sender lassen den Werbetitel stehen, obwohl längst Musik zu hören ist.
            if isPlaying, !snapshot.isMuted, !snapshot.segments.contains(where: { $0.contains(shownTime) }) {
                return unknownTitle
            }
            if isStreamingPaused, !isPlaying { return pausedStation(isAd: true) }
            return NowPlaying(title: station.name, subtitle: String(localized: "Puffert …"), artworkURL: nil, link: nil, isAd: true, recognized: false)
        }
        return song(current)
    }

    /// Musiktitel: von Shazam, sonst wie der Sender ihn schickt.
    private func song(_ current: TitleInfo) -> NowPlaying {
        if let track = recognized[current.time] {
            return NowPlaying(title: track.title, subtitle: track.artist ?? station.name,
                              artworkURL: track.artworkURL, link: SongLinkTarget.current.link(to: track),
                              isAd: false, recognized: true)
        }
        let parts = splitStreamTitle(current.title)
        return NowPlaying(title: parts.main, subtitle: parts.secondary ?? station.name,
                          artworkURL: nil, link: nil, isAd: false, recognized: false)
    }

    /// Musiktitel an einer Stelle im Puffer; nil, solange er unbekannt ist.
    func song(at time: Double) -> NowPlaying? {
        guard let event = snapshot.titleEvents.last(where: { $0.time <= time }), !event.isAd else { return nil }
        return song(event)
    }

    /// So viel Musik muss im Puffer liegen, bevor „Abspielen“ geht. Im Hintergrund lässt iOS die App auch nicht länger puffern.
    static let minimumBuffer = 30.0

    /// Kleinste einstellbare Pufferzeit in Minuten, zugleich die übliche: Mit weniger Vorlauf lassen sich viele Pausen nicht überspringen.
    static let shortestInitialBuffer = 2.0

    /// Abstand zu Live beim Start: die eingestellte Pufferzeit.
    private var startDelay: Double { startDelayMinutes * 60 }

    /// Die eingestellte Zeit ist gepuffert. Mit etwas Toleranz: Genau an der Grenze kann die Rechnung knapp darunter liegen.
    private var hasBufferedStartDelay: Bool { snapshot.bufferedDuration >= startDelay - 0.1 }

    private var hasInitialBuffer: Bool { hasMinimumBuffer && hasBufferedStartDelay }

    private var hasMinimumBuffer: Bool { engine.canStart(delay: startDelay, minimum: Self.minimumBuffer) }

    /// Spielt oder wartet nur noch auf den Puffer – dann zeigt der Knopf „Pause“.
    var isPlayingOrWaiting: Bool { isPlaying || playWhenReady }

    /// Es ist noch zu wenig gepuffert, um zu beginnen: Der Wiedergabeknopf ist so lange inaktiv.
    /// Nicht bei angehaltenem Puffern – dann startet der Knopf es wieder.
    var isPreloading: Bool {
        if isWaitingForMusic { return engine.playableAhead < Self.minimumBuffer - 0.1 }
        return hasStation && !isPlaying && !isStreamingPaused && !engine.isPlaybackActive && !hasMinimumBuffer
    }

    /// Niemand hat „Abspielen“ gedrückt, und die eingestellte Zeit ist noch nicht gepuffert.
    var isFilling: Bool {
        hasStation && !isPlayingOrWaiting && !isStreamingPaused && !engine.isPlaybackActive && !hasInitialBuffer
    }

    /// Wartet der automatische Start noch, zeigt der Knopf „Abspielen“: Ein Klick beginnt sofort.
    var showsPause: Bool { isPlayingOrWaiting && !isPreloading && !isLaunchWaiting && !isWaitingForMusic }

    private var bufferingText: String {
        if isWaitingForMusic {
            let have = min(engine.playableAhead.rounded(.down), startDelay)
            return String(localized: "Puffert … \(formatDuration(have)) von \(formatDuration(startDelay))")
        }
        // Genug gepuffert, aber zu wenig Musik darin.
        if hasBufferedStartDelay, engine.isWithoutMusicAtLive { return String(localized: "Wartet auf Musik …") }
        if isLaunchWaiting || !playWhenReady, startDelay > Self.minimumBuffer, !hasBufferedStartDelay {
            let have = min(snapshot.bufferedDuration.rounded(.down), startDelay)
            return String(localized: "Puffert … \(formatDuration(have)) von \(formatDuration(startDelay))")
        }
        let have = min(Int(engine.playableDuration(delay: startDelay)), Int(Self.minimumBuffer))
        return String(localized: "Puffert … \(have) von \(Int(Self.minimumBuffer)) s")
    }

    /// Nur während einer begonnenen Wiedergabe: Vor dem Start beginnt sie ja hinter Live.
    var isLive: Bool { (isPlaying ? cursorDelay.value : nil).map { $0 < 5 } ?? snapshot.delay.map { $0 < 5 } ?? false }

    /// Abstand zu Live für die Anzeige, auch schon vor dem Start.
    var displayedDelay: Double {
        (isPlaying && !snapshot.isWaiting ? heardDelay.value.map { min($0, snapshot.capacity) } : nil)
            ?? snapshot.shownDelay(startDelay: startDelay)
    }

    /// Abstand der hörbaren Stelle und des Wiedergabe-Cursors zu Live, beide ohne Schwankungen.
    private var heardDelay = SteadyDelay()
    private var cursorDelay = SteadyDelay()
    /// Gehörte Streamzeit minus Uhrzeit: bleibt beim Abspielen gleich, so laufen die Sekunden der Songzeit gleichmäßig.
    private var songClock = SteadyDelay()
    /// Gespult oder neu angesetzt: Der neue Abstand gilt sofort.
    private var delayJumped = false

    private func measureDelay(_ s: EngineSnapshot) {
        guard isPlaying, let delay = s.delay else {
            heardDelay = SteadyDelay()
            cursorDelay = SteadyDelay()
            songClock = SteadyDelay()
            delayJumped = false
            return
        }
        let jumped = delayJumped || s.jumps != snapshot.jumps
        let steady = !isStreamingPaused && !s.isWaiting
        let unheard = s.isWaiting ? 0 : player.unheard
        heardDelay.update(delay + unheard, steady: steady, jumped: jumped)
        if let play = s.playTime {
            songClock.update(play - player.ahead - Date().timeIntervalSince1970, steady: true, jumped: jumped)
        }
        cursorDelay.update(delay, steady: steady, jumped: jumped)
        delayJumped = false
    }

    // MARK: Takt

    private var disconnectedSince: Date?

    private func tick() {
        let current = engine.snapshot()
        measureDelay(current)
        if snapshot != current { snapshot = current }      // jede Zuweisung zeichnet die Oberfläche neu
        let events = engine.drainEvents()
        if !events.isEmpty {
            logger.write(events)
            recentEvents = Array((events.reversed() + recentEvents).prefix(300))
        }
        // Ein weiter gepufferter Sender hat seine Stelle schon und spielt gleich dort weiter.
        if playWhenReady, !isAutostarting || engine.isPlaybackActive || hasInitialBuffer { play(continuing: true) }
        updateBufferSound()
        playOnWithoutConnection()
        if isPlaying, player.checkFailed(), Date() >= nextPlayerRecovery {
            nextPlayerRecovery = Date().addingTimeInterval(5)
            engine.note(String(localized: "Wiedergabe ausgefallen – Player startet neu"))
            rebuildPlayer()
        }
        endOfStoppedBuffer()
        mergeAnnouncedSongs()
        placeUnknownSongs()
        checkTransitions()
        dropShortPieces()
        updateHistory()
        fillHistoryDurations()
        recheckSong()
        recheckPosition()
        recognizeStart()
        scheduleRecognition()
        followMusic()
        analyzeSpeech()
        recheckSpeech()
        ticks += 1
        if ticks % 40 == 0 { noteBuffer() }
        if ticks % 4 == 0 {
            updateBlockedSongs()
            updateEvenVolume()
            dropStaleParked()
            announceFavorites()
            writeHistory()
        }
        updateSleepTimer()
        updateStats()
    }

    /// Vor dem Start: Ton beim Puffern, solange auch etwas ankommt. Die erste Sekunde zeigt der Ausgabe das Format.
    private func updateBufferSound() {
        if playsBufferSound, player.checkFailed() {
            endBufferSound()
            nextPlayerRecovery = Date().addingTimeInterval(5)
        }
        let wanted = playWhenReady && !isPlaying && !engine.isPlaybackActive && bufferSound != .off && connection == .streaming
            && snapshot.bufferedDuration >= 1
        guard wanted != playsBufferSound else { return }
        guard wanted else { return endBufferSound() }
        guard Date() >= nextPlayerRecovery, let format = engine.format else { return }
        engine.beginInitialWait()
        do {
            try player.start(format: format)
            playsBufferSound = true
        } catch {
            engine.endInitialWait()
            nextPlayerRecovery = Date().addingTimeInterval(5)
        }
    }

    private func endBufferSound() {
        guard playsBufferSound else { return }
        playsBufferSound = false
        player.pause()
        engine.endInitialWait()
    }

    /// Beim Nachpuffern ist die Verbindung weg: Der Puffer füllt sich nicht mehr, also mit der Musik weiter, die schon da ist.
    /// Erst nach einigen Sekunden, denn meist ist die Verbindung gleich wieder da.
    private func playOnWithoutConnection() {
        guard canEndWait, connection != .streaming else {
            disconnectedSince = nil
            return
        }
        let since = disconnectedSince ?? Date()
        disconnectedSince = since
        guard Date().timeIntervalSince(since) >= 5 else { return }
        disconnectedSince = nil
        reposition { $0.endWait() }
    }

    /// Stelle, die zu hören ist. Anders als `heardTime` auch kurz nach einem Sprung richtig.
    private var audibleTime: Double? { isPlaying ? engine.playTime(before: player.ahead) : nil }

    // MARK: Sleep-Timer

    func setSleepTimer(minutes: Int?) {
        sleepTimer = minutes.map { SleepTimer(minutes: $0) }
        updateSleepTimer()
    }

    private func updateSleepTimer() {
        guard let remaining = sleepTimer?.remaining() else {
            if sleepRemaining != nil { sleepRemaining = nil }
            fade(to: 1)
            return
        }
        sleepRemaining = remaining
        guard remaining <= 0 else {
            // Über AirPlay steckt die Lautstärke im Strom und ist erst später zu hören.
            fade(to: SleepTimer.volume(remaining: remaining - player.volumeLag))
            return
        }
        sleepTimer = nil
        sleepRemaining = nil
        pause()
        pauseStreaming()      // nicht die ganze Nacht weiterladen
        fade(to: 1)
        engine.note(String(localized: "Sleep-Timer: Wiedergabe angehalten"))
    }

    private func fade(to value: Double) {
        guard value != sleepVolume else { return }
        sleepVolume = value
        player.setVolume(effectiveVolume)
    }

    // MARK: Gefällt mir nicht

    /// Name eines Titels im Puffer; `nil`, wenn es keiner mit Interpret ist (etwa nur der Name der Sendung).
    private func songName(_ event: TitleInfo) -> SongName? {
        guard !event.isAd else { return nil }
        if let track = recognized[event.time] { return SongName(track) }
        let name = SongName(streamTitle: event.title)
        return name.artist == nil ? nil : name
    }

    private func songName(_ item: HistoryItem) -> SongName { item.track.map { SongName($0) } ?? SongName(streamTitle: item.streamTitle) }

    /// „Gefällt mir“ geht vor: Kommen die Listen von verschiedenen Geräten, kann ein Song in beiden stehen.
    private func isBlocked(_ song: SongName) -> Bool { !isFavorite(song) && isInSkipList(song) }

    private func isInSkipList(_ song: SongName) -> Bool {
        if let known = isBlockedCache[song] { return known }
        let blocked = skipList.blocks(song)
        isBlockedCache[song] = blocked
        return blocked
    }

    private func updateBlockedSongs() {
        let songs = skipsDisliked ? BlockedSong.find(in: snapshot.titleEvents) { songName($0).map(isBlocked) ?? false }
            .filter { song in !sessionState.allowedTimes.contains { $0 >= song.start && $0 < song.end } } : []
        guard songs != blockedSongs else { return }
        blockedSongs = songs
        engine.blockedSongs = songs
    }

    private func changeSkipList(_ change: (inout SkipList) -> Void) {
        var list = skipList
        change(&list)
        adoptSkipList(list)
        skipListSync?.reconcile()
    }

    private func adoptSkipList(_ list: SkipList) {
        skipList = list
        isBlockedCache.removeAll()
        save(skipList.entries, to: Self.skipListURL)
        updateBlockedSongs()
    }

    func isDisliked(_ event: TitleInfo) -> Bool { songName(event).map(isBlocked) ?? false }
    func isDisliked(_ item: HistoryItem) -> Bool { isBlocked(songName(item)) }
    /// Wird im Vorlauf übersprungen.
    func willSkip(_ event: TitleInfo) -> Bool { blockedSongs.contains { $0.start == event.time } }

    func toggleDislike(_ event: TitleInfo) { if let song = songName(event) { toggleDislike(song) } }
    func toggleDislike(_ item: HistoryItem) { toggleDislike(songName(item)) }

    private func toggleDislike(_ song: SongName) {
        if isBlocked(song) {
            changeSkipList { $0.forget(song) }
        } else {
            if favoriteSongs.contains(song) { removeFavorite(song) }
            sessionState.allowedTimes.removeAll { time in
                snapshot.titleEvents.last { $0.time <= time }.flatMap(songName).map { $0.isSameSong(as: song) } ?? false
            }
            changeSkipList { $0.mark(song) }
        }
    }

    func forgetDislike(_ song: SongName) { changeSkipList { $0.forget(song) } }

    // MARK: Lieblingssongs

    /// Für den Daumen in den Listen; „gefällt mir nicht“ nur, solange das auch gilt (Einstellung an).
    func rating(_ event: TitleInfo) -> SongRating {
        !canRate(event) ? .none : isFavorite(event) ? .liked : skipsDisliked && isDisliked(event) ? .disliked : .none
    }
    func rating(_ item: HistoryItem) -> SongRating {
        !canRate(item) ? .none : isFavorite(item) ? .liked : skipsDisliked && isDisliked(item) ? .disliked : .none
    }

    /// Die Listen fragen bei jedem Takt für jede Zeile; der Vergleich mit allen Lieblingssongs ist dafür zu teuer.
    private func isFavorite(_ song: SongName) -> Bool {
        if let known = isFavoriteCache[song] { return known }
        let favorite = favoriteSongs.contains(song)
        isFavoriteCache[song] = favorite
        return favorite
    }

    func isFavorite(_ event: TitleInfo) -> Bool { songName(event).map(isFavorite) ?? false }
    func isFavorite(_ item: HistoryItem) -> Bool { isFavorite(songName(item)) }

    func toggleFavorite(_ event: TitleInfo) {
        if let song = songName(event) { toggleFavorite(song, track: recognized[event.time]) }
    }

    func toggleFavorite(_ item: HistoryItem) { toggleFavorite(songName(item), track: item.track) }

    /// Gefällt mir: Ein Song, der nie wieder laufen sollte, darf dann wieder.
    private func toggleFavorite(_ song: SongName, track: RecognizedTrack?) {
        favoriteSongs.toggle(song, track: track, now: CloudJSON.now())
        // Auch beim Zurücknehmen: Sonst gälte er plötzlich wieder als unbeliebt.
        changeSkipList { $0.forget(song) }
        favoriteAlerts.ignore(song, in: bufferedFavorites, session: sessionID)
        favoritesChanged()
    }

    /// Shazam hat sich beim Titel bei `time` berichtigt: siehe `FavoriteSongs.dropMistaken`. Lief `wrong` an anderer Stelle
    /// wirklich, galt der Daumen vermutlich dort und bleibt.
    private func dropMistakenLike(_ wrong: RecognizedTrack, at time: Double) {
        let name = SongName(wrong)
        guard !recognized.contains(where: { $0.key != time && SongName($0.value).isSameSong(as: name) }) else { return }
        if favoriteSongs.dropMistaken(SongName(wrong), now: CloudJSON.now()) { favoritesChanged() }
    }

    private func removeFavorite(_ song: SongName) {
        favoriteSongs.remove(song, now: CloudJSON.now())
        favoritesChanged()
    }

    /// Für Siri: Der laufende Song gefällt (nimmt ihn nicht wieder heraus). Ergebnis: sein Titel.
    func likeCurrentSong() -> String? {
        guard let event = currentSong else { return nil }
        if !isFavorite(event) { toggleFavorite(event) }
        return nowPlaying.title
    }

    /// Für Siri: Der laufende Song soll nie wieder laufen; mit der Einstellung geht es gleich weiter.
    func dislikeCurrentSong() -> String? {
        guard let event = currentSong else { return nil }
        let title = nowPlaying.title
        if !isDisliked(event) { toggleDislike(event) }
        if skipsDisliked { nextTrack() }
        return title
    }

    private var bufferedFavorites: [FavoriteAlerts.Song] {
        let events = snapshot.titleEvents.filter { !isLateAnnouncement($0) }
        return events.indices.compactMap { i in
            guard let name = songName(events[i]), isFavorite(name) else { return nil }
            return FavoriteAlerts.Song(name: name, time: events[i].time, end: i + 1 < events.count ? events[i + 1].time : nil)
        }
    }

    private func announceFavorites() {
        let favorites = bufferedFavorites
        // Der Puffer vergisst einen Titel, sobald nichts mehr von ihm da ist. Nebenher gepufferte Sender zählen mit.
        favoriteNotifier.removeGone { notice in
            if notice.session == sessionID {
                guard let song = Self.favorite(near: notice.time, in: favorites) else { return false }
                guard isPlaying, let now = audibleTime else { return true }
                return song.needsNotice(at: now, shownWhilePlaying: notice.whilePlaying)
            }
            guard let other = parked.first(where: { $0.sessionID == notice.session }) else { return false }
            return other.engine.snapshot().titleEvents.contains { !$0.isAd && abs($0.time - notice.time) < 60 }
        }
        favoriteNotifier.refresh { notice in
            guard notice.session == sessionID else { return .buffered }      // anderer Sender gewählt
            guard isPlaying, let now = audibleTime, let song = Self.favorite(near: notice.time, in: favorites) else { return nil }
            return song.time <= now && !notice.whilePlaying ? .buffered : .ahead(song.time - now)
        }
        guard notifiesFavorites, isPlaying, let now = audibleTime else { return }
        for song in favoriteAlerts.update(favorites: favorites, now: now, session: sessionID) {
            engine.note(String(localized: "Mitteilung für Lieblingssong: \(song.name.title)"))
            favoriteNotifier.show(title: song.name.title, artist: song.name.artist, lead: song.time - now,
                                  station: station.name, session: sessionID, time: song.time)
        }
    }

    /// Der Song einer Mitteilung. Sein Anfang kann inzwischen genauer bestimmt sein.
    private static func favorite(near time: Double, in favorites: [FavoriteAlerts.Song]) -> FavoriteAlerts.Song? {
        favorites.min { abs($0.time - time) < abs($1.time - time) }.flatMap { abs($0.time - time) < 60 ? $0 : nil }
    }

    /// Auf eine Mitteilung getippt: hinspringen, solange der Song im Puffer ist, auch wenn er schon lief oder ein anderer Sender dran ist.
    private func openFavorite(session: UUID, time: Double) {
        if session != sessionID, let other = parked.first(where: { $0.sessionID == session }),
           let target = stations.first(where: other.matches) {
            select(target)
            snapshot = engine.snapshot()
        }
        guard session == sessionID, let song = Self.favorite(near: time, in: bufferedFavorites) else { return }
        // Läuft er gerade, geht er einfach weiter.
        if isPlaying, let now = audibleTime, now >= song.time, song.end.map({ now < $0 }) ?? true { return }
        jump(to: song.time)
    }

    private func favoritesChanged() {
        save(favoriteSongs, to: Self.favoritesURL)
        favoritesSync?.didChange(favoriteSongs)
    }

    /// Der Song, den der Player zeigt, sofern er sich bewerten lässt: Daumen und Siri meinen ihn, auch schon beim Puffern.
    /// Steht die Wiedergabe vor Sprache, zeigt er keinen.
    var currentSong: TitleInfo? { isWaitingForMusic ? nil : shownTitle.flatMap { canRate($0) ? $0 : nil } }

    /// Daumen gibt es überall nur für Songs, die Shazam erkannt hat.
    func canRate(_ event: TitleInfo) -> Bool {
        (shazamEnabled || Self.isDemo) && !event.isAd && recognized[event.time] != nil
    }
    func canRate(_ item: HistoryItem) -> Bool { item.track != nil }

    /// „Weiter“ kurz vor dem Ende sagt nichts über den Song.
    private static let skipCountsBefore = 20.0

    private func learnSkip(of event: TitleInfo, next: Double) {
        guard let now = snapshot.playTime, !sessionState.countedSkips.contains(event.time),
              let song = songName(event), !isFavorite(song) else { return }
        // Nur Musik zählt: Viele Sender lassen den Titel während der Sprache danach stehen.
        let talk = snapshot.segments.reduce(0) { $0 + max(0, min(next, $1.end ?? .infinity) - max(now, $1.start)) }
        guard next - now - talk > Self.skipCountsBefore else { return }
        sessionState.countedSkips.insert(event.time)
        changeSkipList { $0.skipped(song) }
    }

    // MARK: Gleichmäßige Lautstärke

    private func updateFormat() {
        player.updateFormat()
        parked.forEach { $0.player.updateFormat() }
    }

    private func updateEvenVolume() {
        guard evenVolume else {
            if sessionState.level.measuredUntil > 0 { sessionState.level = EvenVolume() }
            engine.setGains([], usual: 1)
            return
        }
        measureLevel()
        sessionState.level.update(snapshot)
        engine.setGains(sessionState.level.gains, usual: sessionState.level.usual)
    }

    /// Wie `analyzeSpeech`, aber nur ab der Wiedergabe: Davor ist alles schon gehört.
    private func measureLevel() {
        let s = snapshot
        let from = max(sessionState.level.measuredUntil, s.playTime.map { $0 - 1 } ?? 0, s.oldestTime)
        guard !levelBusy, s.liveTime - from >= 6 else { return }
        let to = min(s.liveTime, from + 60)
        let frames = engine.audio(from: from, to: to)
        guard !frames.isEmpty else { return }
        levelBusy = true
        let run = analysisRun
        Task.detached(priority: .utility) { [weak self] in
            let windows = (try? LoudnessMeter.measure(frames: frames, startTime: from)) ?? []
            await MainActor.run {
                guard let self, self.analysisRun == run else { return }
                self.levelBusy = false
                if self.evenVolume { self.sessionState.level.add(windows, until: to) }
            }
        }
    }

    // MARK: Statistik

    private func updateStats() {
        let now = Date(), id = ObjectIdentifier(engine), skipped = snapshot.skippedSeconds
        defer { statsClock = (now, id, skipped) }
        // Ohne Verbindung und mit leerem Puffer ist nichts zu hören.
        guard isPlaying, !isWaitingForMusic, connection == .streaming || snapshot.delay ?? 0 > 0.5, let last = statsClock else { return }
        // Längere Lücke: Die App war angehalten.
        let seconds = now.timeIntervalSince(last.date)
        guard seconds > 0, seconds < 5 else { return }
        stats.listened(seconds, station: station.name, skipped: last.engine == id ? max(0, skipped - last.skipped) : 0)
        if now.timeIntervalSince(statsSaved) > 60 { saveStats() }
    }

    private func saveStats() {
        statsSaved = Date()
        save(stats, to: Self.statsURL)
        statsSync?.didChange(stats)
    }

    func resetStats() {
        stats = ListeningStats()
        save(stats, to: Self.statsURL)
        statsSync?.reset(stats)
        objectWillChange.send()
    }

    private func save<T: Encodable>(_ value: T, to url: URL) {
        try? FileManager.default.createDirectory(at: StationProfile.supportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(value).write(to: url, options: .atomic)
    }

    // MARK: Shazam

    /// Erkennt jeden Musiktitel im Puffer einmal – bevorzugt den gerade gehörten, dann die,
    /// die als Nächstes kommen. Mehrere Versuche an verschiedenen Stellen: Intros und leise Passagen erkennt Shazam oft nicht.
    private static let attemptOffsets = [3.0, 20, 45, 75, 110, 150]

    private func scheduleRecognition() {
        guard canAskShazam else { return }
        let s = snapshot
        let reference = s.referenceTime
        let events = s.titleEvents
        func candidate(_ e: TitleInfo) -> (start: Double, attempt: Int)? {
            guard !e.isAd, recognized[e.time] == nil else { return nil }
            let attempt = sessionState.attempts[e.time, default: 0]
            guard attempt < Self.attemptOffsets.count else { return nil }
            let start = e.time + Self.attemptOffsets[attempt]
            guard s.liveTime >= start + ShazamRecognizer.pieceLength, !endsBefore(start + ShazamRecognizer.pieceLength, e) else { return nil }
            return (start, attempt)
        }
        let current = s.currentTitle
        let ordered = (current.map { [$0] } ?? []) + events.filter { $0.time > reference }
        guard let event = ordered.first(where: { candidate($0) != nil }), let c = candidate(event) else { return }

        sessionState.attempts[event.time] = c.attempt + 1
        let previous = events.last { $0.time < event.time && !$0.recognized }
        let previousTrack = events.last { $0.time < event.time }.flatMap { $0.recognized ? nil : recognized[$0.time] }
        let earliest = max(s.oldestTime, previous?.time ?? 0, event.announced - TitleDelay.maximum)
        askShazam { [self] engine in
            let found = try await shazam.locate(in: engine, from: c.start, to: c.start + ShazamRecognizer.pieceLength,
                                                earliest: earliest, clamp: false)
            if let found, self.engine === engine { sessionState.songPositions.add(found.match, window: c.start) }
            // Inzwischen anderer Sender: Streamzeiten gelten dort nicht.
            // Noch der vorige Song: Der Titel kam früher als der Song, später erneut versuchen.
            // Ein einzelner Treffer, der nicht zum Sendertitel passt, kann falsch sein: `followMusic` klärt es.
            // Wird darüber geredet, ist er nur das Musikbett.
            var fits = found.map { $0.track.matches(event.title) } ?? false
            // Passt der Treffer nicht zum Sendertitel, gilt er nur, wenn der Song auch dort beginnt, wo der Titel steht.
            // Beginnt er viel später, ist es schon der nächste Song, dessen Titel der Sender noch nicht geschickt hat.
            if let found, !fits, found.confirmed, found.isExact,
               let start = found.start, start <= event.time + 2 * ShazamRecognizer.pieceLength {
                fits = await !isTalk(engine.audio(from: c.start, to: c.start + ShazamRecognizer.pieceLength))
            }
            if let found, fits, self.engine === engine, previousTrack.map({ !$0.isSameSong(as: found.track) }) ?? true {
                store(found.track, for: event)
                if let start = found.start, start <= event.announced + ShazamRecognizer.pieceLength {
                    if !event.postponed { addTitleDelay(event.announced - start) }
                    skipGap(before: start)
                    moveTitle(event, to: start, located: true)
                }
            }
        } onError: { [self] engine in
            guard self.engine === engine else { return }
            sessionState.attempts[event.time] = c.attempt   // Fehlversuch nicht mitzählen
        }
    }

    /// Vor dem Start: den Song erkennen, mit dem die Wiedergabe beginnen wird. Das ist meist der, der beim Einschalten
    /// schon lief: Sein Titel kam nie, und die übrige Erkennung beginnt erst bei den gemeldeten Titeln.
    /// Rückt der Startpunkt weiter (Puffer voll), wird nach 30 s erneut geprüft.
    private func recognizeStart() {
        guard canAskShazam, playWhenReady || isPreloading, let start = plannedStart else { return }
        let end = start + ShazamRecognizer.pieceLength
        guard snapshot.liveTime >= end else { return }
        if let last = checkedStart, abs(start - last) < 30 { return }
        let event = shownTitle
        if let event, event.recognized || recognized[event.time] != nil { return }   // hat schon einen Namen
        checkedStart = start
        askShazam { [self] engine in
            let frames = engine.audio(from: start, to: end)
            if let found = try await shazam.match(frames: frames), found.isExact, await !isTalk(frames), self.engine === engine {
                sessionState.songPositions.add(found, window: start)
                if let event, !event.isAd {
                    if found.track.matches(event.title) { store(found.track, for: event) }
                } else if event != nil || snapshot.titleEvents.isEmpty {
                    storeMusic(found.track, at: start)
                }
            }
        } onError: { [self] _ in
            checkedStart = nil      // nach einem Fehler noch einmal versuchen
        }
    }

    /// Song erkannt, aber die Laufzeitleiste fehlt: noch einmal hören, was gerade läuft, wie mit dem Shazam-Knopf.
    /// Nur ein Treffer genau dieses Songs zählt, und nur für die Stelle im Song, nicht für den Namen.
    private func recheckPosition() {
        guard canAskShazam, isPlaying, let heard = heardTime,
              let event = snapshot.currentTitle, !event.isAd, let known = recognized[event.time], known.duration != nil else { return }
        guard positionRecheck.isDue(song: event.time, heard: heard, missing: songProgress == nil) else { return }
        let start = max(event.time, snapshot.oldestTime, heard - ShazamRecognizer.pieceLength)
        guard heard - start >= 5 else { return }
        askShazam { [self] engine in
            let match = try await shazam.match(frames: engine.audio(from: start, to: heard))
            if let match, self.engine === engine, match.track.isSameSong(as: known) {
                sessionState.songPositions.add(match, window: start)
                engine.note(match.isExact ? String(localized: "Shazam: Stelle in \(known.title) nachgehört")
                                     : String(localized: "Shazam: Stelle in \(known.title) nachgehört, Tempo weicht ab"))
            }
        }
    }

    /// So lange muss ein Titel zu hören gewesen sein, bevor geprüft wird, ob er es wirklich ist.
    private static let recheckOffsets = [30.0, 50, 75]

    /// Der Anfang eines Titels kann falsch bestimmt sein: Dann läuft noch der vorige Song, obwohl schon der neue
    /// angezeigt wird. Deshalb hört Shazam nach 30 s nach, was wirklich zu hören ist.
    private func recheckSong() {
        guard canAskShazam, isPlaying, let heard = heardTime,
              let event = snapshot.currentTitle, !event.isAd else { return }
        let count = sessionState.rechecks[event.time, default: 0]
        guard count < Self.recheckOffsets.count, heard - event.time >= Self.recheckOffsets[count] else { return }
        guard let known = previousSong(of: event) else {
            sessionState.rechecks[event.time] = Self.recheckOffsets.count
            return
        }
        sessionState.rechecks[event.time] = count + 1
        let start = heard - ShazamRecognizer.pieceLength
        askShazam { [self] engine in
            let match = try await shazam.match(frames: engine.audio(from: start, to: heard))
            if let match, self.engine === engine { sessionState.songPositions.add(match, window: start) }
            if let match, self.engine === engine, snapshot.titleEvents.contains(where: { $0.time == event.time }) {
                if match.track.isSameSong(as: known) {
                    try await previousSongContinues(known, into: event, heardFrom: start)
                } else if match.isExact {
                    sessionState.rechecks[event.time] = Self.recheckOffsets.count
                    if recognized[event.time].map({ $0.isSameSong(as: known) }) ?? true { store(match.track, for: event) }
                }
            }
        } onError: { [self] engine in
            if self.engine === engine { sessionState.rechecks[event.time] = count }
        }
    }

    /// Der Song vor einem Titel, sofern Shazam ihn kennt.
    private func previousSong(of event: TitleInfo) -> RecognizedTrack? {
        snapshot.titleEvents.last { !$0.isAd && $0.time < event.time }.flatMap { recognized[$0.time] }
    }

    /// `track` ist der Song, den der Sender schon vor `event` gemeldet hat, und `event` heißt nur ähnlich
    /// („Love“, danach „Love Me Do“).
    private func belongsToPrevious(_ track: RecognizedTrack, of event: TitleInfo) -> Bool {
        guard let previous = snapshot.titleEvents.last(where: { !$0.isAd && $0.time < event.time }), !previous.recognized,
              recognized[previous.time]?.isSameSong(as: track) == true, track.matches(previous.title) else { return false }
        return !SongName(streamTitle: event.title).isSameSong(as: SongName(track))
    }

    /// Der vorige Eintrag trägt den Namen von `known`, den der Sender erst für `event` meldet: Name weg,
    /// damit der vorige Song neu erkannt wird und nicht mit `event` zu einem Eintrag verschmilzt.
    private func forgetWrongName(_ known: RecognizedTrack, before event: TitleInfo) {
        guard let previous = snapshot.titleEvents.last(where: { !$0.isAd && $0.time < event.time }), !previous.recognized,
              recognized[previous.time]?.isSameSong(as: known) == true,
              !known.matches(previous.title) else { return }
        dropMistakenLike(known, at: previous.time)
        recognized[previous.time] = nil
        sessionState.attempts[previous.time] = nil
        for i in history.indices where history[i].session == sessionID && history[i].eventTime == previous.time {
            history[i].track = nil
        }
        engine.note(String(localized: "\(known.title) gehört nicht zu \(previous.title): neu erkennen"))
    }

    /// Stelle, die gerade zu hören ist: Die Ausgabe hat schon mehr bekommen, als sie abgespielt hat.
    private var heardTime: Double? { snapshot.playTime.map { $0 - player.ahead } }

    /// `known` war ab `start` noch zu hören, obwohl dort schon `event` gilt: Ende suchen und den Titel dorthin
    /// verlegen. Läuft `known` bis zum nächsten Titel oder ist `event` derselbe Song, entfällt der Titel.
    private func previousSongContinues(_ known: RecognizedTrack, into event: TitleInfo, heardFrom start: Double) async throws {
        // Nennt der Sender genau diesen Song: Dann läuft nicht der vorige weiter, sondern der vorige Eintrag trägt den falschen Namen.
        guard !known.matches(event.title) || belongsToPrevious(known, of: event) else {
            forgetWrongName(known, before: event)
            if recognized[event.time] == nil { store(known, for: event) }
            return
        }
        let engine = engine
        let events = snapshot.titleEvents
        guard let i = events.firstIndex(where: { $0.time == event.time }), i > 0 else { return }
        // Dazwischen lag ein Abschnitt ohne Musik: Der Song geht danach weiter und bleibt ein Eintrag im Verlauf.
        guard !events[i - 1].isAd else {
            if recognized[event.time] == nil { store(known, for: event) }
            return
        }
        let next = i + 1 < events.count ? events[i + 1].time : nil
        let length = ShazamRecognizer.pieceLength
        func isKnown(at time: Double) async throws -> Bool {
            try await shazam.match(frames: engine.audio(from: time, to: time + length))?.track.isSameSong(as: known) == true
        }
        var low = start
        let high = (next ?? snapshot.liveTime) - length
        if high > low {
            low = try await isKnown(at: high) ? high : SongOnset.lastHeard(from: low, to: high, isHeard: isKnown)
        }
        guard self.engine === engine else { return }
        let end = low + length
        let duplicate = event.recognized && recognized[event.time]?.isSameSong(as: known) == true
        let target = min(end, engine.snapshot().liveTime)
        if duplicate || next.map({ $0 - end < 15 }) ?? false {
            guard engine.removeTitle(at: event.time) else { return }
            forget(event, track: nil)
        } else {
            guard engine.postponeTitle(at: event.time, to: target) else { return }
            let track = recognized[event.time].flatMap { $0.isSameSong(as: known) ? nil : $0 }
            forget(event, track: track.map { (target, $0) })
        }
        engine.note(String(localized: "\(known.title) läuft noch: \(event.title) beginnt \(Int(target - event.time)) s später"))
    }

    /// Der Titel gilt an dieser Stelle nicht mehr; `track` zieht an die neue Stelle um.
    private func forget(_ event: TitleInfo, track: (time: Double, track: RecognizedTrack)?) {
        recognized[event.time] = nil
        sessionState.attempts[event.time] = nil
        sessionState.rechecks[event.time] = nil
        sessionState.locatedSongs.remove(event.time)
        if let track { recognized[track.time] = track.track }
        snapshot = engine.snapshot()
        history.removeAll { $0.session == sessionID && $0.eventTime == event.time }
        if let previous = snapshot.titleEvents.last(where: { $0.time < event.time })?.time {
            if sessionState.lastHistoryEventTime == event.time { sessionState.lastHistoryEventTime = previous }
            for i in history.indices where history[i].session == sessionID && history[i].eventTime == previous {
                history[i].duration = nil
            }
        }
        saveHistory()
    }

    private func shazamSucceeded() {
        shazamErrors = 0
        shazamStatus = nil
    }

    /// Shazam ist an und gerade nicht beschäftigt; nach einem Fehler erst wieder nach der Wartezeit.
    private var canAskShazam: Bool { shazamEnabled && !isRecognizing && shazamRetryAfter.map { Date() >= $0 } ?? true }

    /// Immer nur eine Anfrage auf einmal. `work` und `onError` bekommen die Engine von jetzt: Bis die Antwort da ist, kann
    /// ein anderer Sender gewählt sein.
    private func askShazam(_ work: @escaping @MainActor (TimeShiftEngine) async throws -> Void,
                           onError: @escaping @MainActor (TimeShiftEngine) -> Void = { _ in }) {
        let engine = engine
        isRecognizing = true
        Task {
            do {
                try await work(engine)
                shazamSucceeded()
            } catch {
                onError(engine)
                shazamFailed(error)
            }
            isRecognizing = false
        }
    }

    /// Einzelne Fehler kommen immer wieder vor (Code 102) und sind beim nächsten Versuch weg;
    /// erst wenn es mehrmals nacheinander scheitert, melden und länger warten.
    private func shazamFailed(_ error: Error) {
        shazamErrors += 1
        let persistent = shazamErrors >= 3
        shazamRetryAfter = Date().addingTimeInterval(persistent ? 120 : 5)
        let text = String(localized: "Shazam nicht verfügbar: \(error.localizedDescription)")
        if persistent { shazamStatus = text }
        engine.note(text)
    }

    /// Sender melden Titel oft erst lange nach dem Songanfang: Titel dorthin verlegen, wo der Song beginnt.
    /// Alles, was sich den Titel über seine Streamzeit merkt, zieht mit um.
    @discardableResult
    private func moveTitle(_ event: TitleInfo, to start: Double, located: Bool, replacing: Bool = false) -> Bool {
        guard let absorbed = engine.moveTitle(at: event.time, to: start, located: located, replacing: replacing) else { return false }
        snapshot = engine.snapshot()
        let old = Set(absorbed + [event.time])
        let track = (recognized[event.time] ?? absorbed.compactMap { recognized[$0] }.last)?.readable(for: event.title)
        let tries = sessionState.attempts[event.time]
        for time in old {
            recognized[time] = nil
            sessionState.attempts[time] = nil
        }
        recognized[start] = track
        sessionState.attempts[start] = tries
        if let last = sessionState.lastHistoryEventTime, old.contains(last) { sessionState.lastHistoryEventTime = start }
        // Verlauf: neueste zuerst; der älteste Eintrag des Songs bleibt, mit dem Titel des Senders.
        let entries = history.indices.filter { history[$0].session == sessionID && old.contains(history[$0].eventTime) }
        if let keep = entries.last {
            history[keep].eventTime = start
            history[keep].streamTitle = event.title
            history[keep].duration = nil
            history[keep].track = track ?? history[keep].track
            if entries.contains(where: { history[$0].skipped != true }) { history[keep].skipped = nil }
            for i in entries.dropLast().reversed() { history.remove(at: i) }
        }
        // Die Länge des vorigen Titels ändert sich mit.
        if let i = snapshot.titleEvents.firstIndex(where: { $0.time == start }), i > 0 {
            let before = snapshot.titleEvents[i - 1].time
            for j in history.indices where history[j].session == sessionID && history[j].eventTime == before {
                history[j].duration = start - before
            }
        }
        saveHistory()
        if abs(event.announced - start) >= 1 {
            engine.note(String(localized: "Songanfang \(String(format: "%.1f", event.announced - start)) s vor der Meldung: \(event.title)"))
        }
        return true
    }

    /// Songs, die Shazam (noch) nicht kennt: Der Titel des Senders gilt, beginnt aber dort, wo der vorige Song
    /// zuletzt zu hören war bzw. um die übliche Verspätung des Senders früher.
    /// Nicht direkt nach einem Abschnitt ohne Musik: Dort würde ungeprüft Werbung zum Song.
    private func placeUnknownSongs() {
        guard !isRecognizing else { return }
        let events = snapshot.titleEvents
        for (previous, event) in zip(events, events.dropFirst())
        where !event.isAd && !event.recognized && !event.located && event.time == event.announced && !previous.isAd
            && recognized[event.time] == nil {
            guard let start = sessionState.follower.startOfUnknownSong(announced: event.announced, after: recognized[previous.time],
                                                          delay: sessionState.titleDelay.estimate, windowLength: Self.probeLength)
            else { continue }
            // Erst prüfen, ob dort wirklich Musik beginnt und nicht Moderation oder Werbung.
            let (block, open) = SpeechDetector.transition(sessionState.speech.windows, at: start)
            if open { continue }
            if let block { engine.addSpeechSegment(start: block.lowerBound, end: block.upperBound) }
            let music = engine.musicStart(after: start)
            guard music < event.announced - 1 else { continue }
            if sessionState.titleDelay.estimate != nil { skipGap(before: music) }
            if moveTitle(event, to: music, located: false) { return }      // Streamzeiten haben sich geändert
        }
    }

    /// Schließt der Song bei `start` nicht an den vorigen an, lief dazwischen keine Musik – auch wenn der Klang
    /// nicht eindeutig nach Sprache klingt (Werbung mit Musik).
    private func skipGap(before start: Double) {
        // Innerhalb einer Suite ist der Übergang zwischen zwei Teilen keine Lücke.
        if let suite = runningSuite, start > suite.time + 1 { return }
        skip(sessionState.follower.gap(before: start, windowLength: Self.probeLength))
    }

    /// Der Anfang des Songs ließ sich nicht bestimmen, oder es ist ein Teil einer Suite: Die Lücke davor endet dort,
    /// wo der gemeldete Titel nach der üblichen Verspätung des Senders begann.
    private func skipGapBeforeAnnouncedSong() {
        guard let delay = sessionState.titleDelay.estimate, let latest = engine.snapshot().titleEvents.last, !latest.isAd, !latest.recognized
        else { return }
        skip(sessionState.follower.gap(announced: latest.announced, delay: delay, windowLength: Self.probeLength))
    }

    private func skip(_ gap: ClosedRange<Double>?) {
        let s = engine.snapshot()
        guard let gap, !s.titleEvents.contains(where: { !$0.isAd && $0.time > gap.lowerBound + 1 && $0.time < gap.upperBound - 1 }),
              !s.segments.contains(where: { $0.start <= gap.lowerBound && ($0.end ?? .infinity) >= gap.upperBound }) else { return }
        engine.addSpeechSegment(start: gap.lowerBound, end: gap.upperBound)
        engine.note(String(localized: "Lücke zwischen zwei Songs: \(Int(gap.upperBound - gap.lowerBound)) s"))
    }

    /// Ein Songteil unter 5 s ist kein Song: Titel und Verlaufseintrag entfallen, der Bereich wird übersprungen.
    private func dropShortPieces() {
        guard !isRecognizing, let (event, end) = ShortPiece.first(in: snapshot.titleEvents, liveTime: snapshot.liveTime) else { return }
        let name = recognized[event.time].map { "\($0.title) – \($0.artist ?? "?")" } ?? event.title
        guard engine.removeTitle(at: event.time) else { return }
        forget(event, track: nil)
        // Ein Bruchteil einer Sekunde entsteht nur, wenn der nächste Song davor verlegt wurde: nichts zu überspringen.
        if end - event.time >= 0.5 { engine.addNoMusic(start: event.time, end: end) }
        let length = String(format: "%.1f", end - event.time)
        engine.note(String(localized: "Zu kurzer Songteil übersprungen (\(length) s): \(name)"))
    }

    /// Ein Songanfang, der nur aus dem Ende des vorigen Songs folgt, sagt nicht, ob dort schon Musik läuft:
    /// Folgt Moderation oder Werbung, wird sie zum übersprungenen Abschnitt.
    private func checkTransitions() {
        for start in sessionState.assumedStarts {
            let (block, open) = SpeechDetector.transition(sessionState.speech.windows, at: start)
            if let block { engine.addSpeechSegment(start: block.lowerBound, end: block.upperBound) }
            if !open { sessionState.assumedStarts.remove(start) }
        }
    }

    private static let probeLength = ShazamRecognizer.pieceLength

    /// Speichert die Messung beim Sender. In die iCloud geht sie erst mit der nächsten Änderung von Hand: Als neuere Liste
    /// verdrängte sie sonst Sender, die gerade auf einem anderen Gerät dazukamen.
    private func addTitleDelay(_ delay: Double) {
        sessionState.titleDelay.add(delay)
        guard let i = stations.firstIndex(where: { $0.id == station.id }) else { return }
        stations[i].titleDelays = sessionState.titleDelay.samples
        station = stations[i]
        StationProfile.saveLibrary(stations: stations, folders: folders)
    }

    private var nextProbe = Date.distantPast

    /// Gehört der jüngste Titel zu dem Song, den Shazam gerade hört? Sonst steht ein Wechsel an.
    private var isSongSettled: Bool {
        guard let latest = snapshot.titleEvents.last, !latest.isAd, let track = recognized[latest.time],
              let current = sessionState.follower.current else { return false }
        return track.isSameSong(as: current.track)
    }

    /// Shazam führt: Die jüngsten 12 s prüfen, gleich was der Sender meldet – alle 5 s, mitten in einem sicher
    /// erkannten Song seltener (`SongFollower.interval`). Maßgeblich ist das Live-Ende, nicht die Wiedergabe. Ein neuer Song beginnt,
    /// sobald er feststeht – auch wenn der Sender noch den vorigen Titel, Werbung oder gar nichts zeigt.
    private func followMusic() {
        if let announced = snapshot.titleEvents.last(where: { !$0.recognized })?.announced, announced != sessionState.seenTitle {
            sessionState.seenTitle = announced
            sessionState.follower.titleChanged()
            nextProbe = min(nextProbe, Date().addingTimeInterval(SongFollower.shortInterval))
        }
        guard canAskShazam, !isStreamingPaused, Date() >= nextProbe else { return }
        let s = snapshot
        let window = s.liveTime - Self.probeLength - 1
        guard window >= max(s.oldestTime, 3) else { return }
        let open = s.segments.contains { $0.end == nil }
        // Wartet jemand auf den Start, öfter prüfen: Vorher zählt der Abschnitt nicht als Musik.
        let started = Date()
        let waiting = playWhenReady && open
        nextProbe = started.addingTimeInterval(waiting ? 4 : SongFollower.shortInterval)
        let boundary = s.titleEvents.last { $0.isAd && $0.time <= window }?.time ?? 0
        // Nach einem Abschnitt ohne Musik zählt auch derselbe Song neu.
        if let heard = sessionState.follower.current?.lastHeard, heard < boundary { sessionState.follower.interrupted() }
        let earliest = max(s.oldestTime, boundary, sessionState.follower.current?.lastHeard ?? 0)
        askShazam { [self] engine in
            try await checkMusic(in: engine, window: window, earliest: earliest)
            if self.engine === engine, !waiting {
                nextProbe = started.addingTimeInterval(sessionState.follower.interval(settled: isSongSettled && !open, windowLength: Self.probeLength))
            }
        }
    }

    /// Eine Prüfung von `followMusic`: Was läuft im Ausschnitt ab `window`? Nach jedem `await` kann ein anderer Sender
    /// gewählt sein, dann gilt das Ergebnis nicht mehr.
    private func checkMusic(in engine: TimeShiftEngine, window: Double, earliest: Double) async throws {
        let frames = engine.audio(from: window, to: window + Self.probeLength)
        var match = try await shazam.match(frames: frames)
        // Werbung und Moderation laufen oft über einem Stück, das Shazam kennt: Wird darüber geredet, ist es kein Song.
        if match != nil, await isTalk(frames) { match = nil }
        guard self.engine === engine else { return }
        let (found, trusted) = judge(match, window: window)
        try await findEndOfCurrentSong(in: engine, window: window, found: found)
        guard self.engine === engine else { return }
        let before = sessionState.follower.current
        let new = sessionState.follower.add(found, window: window, trusted: trusted)
        guard let found else { return }
        if let new {
            if !(new.resumes && removeFalseName(before: new.track)) {
                await placeNewSong(new, found: found, in: engine, window: window, earliest: earliest)
            }
        } else if found.isExact, let before, before.track.isSameSong(as: found.track),
                  abs(window - found.offset - before.start) <= SongFollower.tolerance {
            // Derselbe Song an passender Stelle: Dazwischen lief er durch, auch wenn es nach Sprache klang.
            engine.musicHeard(from: before.musicSince, to: window + Self.probeLength / 2)
        }
    }

    /// Gilt der Treffer, und braucht er keine zweite Prüfung (`trusted`)?
    private func judge(_ found: ShazamMatch?, window: Double) -> (found: ShazamMatch?, trusted: Bool) {
        guard let found else { return (nil, false) }
        sessionState.songPositions.add(found, window: window)
        // Verstimmte Treffer tragen oft einen falschen Namen: Da ist der Sendertitel besser, falls es einen gibt.
        let events = engine.snapshot().titleEvents
        let titles = events.filter { !$0.isAd && !$0.recognized }
        if !found.isExact, !titles.isEmpty, !titles.suffix(2).contains(where: { found.track.matches($0.title) }) { return (nil, false) }
        guard let latest = events.last else { return (found, false) }
        // Schon bekannter Song (Einstieg kurz vor Schluss): auch der braucht keine zweite Prüfung.
        if let known = recognized[latest.time] { return (found, known.isSameSong(as: found.track)) }
        // Passt der Treffer zum Sendertitel, reicht einer: Cover und Titel sofort zeigen.
        guard !latest.isAd, !latest.recognized, latest.time <= window + Self.probeLength,
              found.track.matches(latest.title), !belongsToPrevious(found.track, of: latest) else { return (found, false) }
        placeHeldSong()
        if sessionState.follower.current?.track.isSameSong(as: found.track) == true { store(found.track, for: latest) }
        return (found, true)
    }

    /// Nach einer langen Pause zwischen zwei Prüfungen ist der Song weg (vom Sender gekürzt): sein Ende eingrenzen.
    private func findEndOfCurrentSong(in engine: TimeShiftEngine, window: Double, found: ShazamMatch?) async throws {
        guard let song = sessionState.follower.current?.track, let range = sessionState.follower.unknownEnd(window: window),
              found?.track.isSameSong(as: song) != true else { return }
        let low = try await SongOnset.lastHeard(from: range.lowerBound, to: range.upperBound) { time in
            try await shazam.match(frames: engine.audio(from: time, to: time + Self.probeLength))?.track.isSameSong(as: song) == true
        }
        if self.engine === engine { sessionState.follower.stillHeard(song, window: low) }
    }

    /// Ein neuer Song steht fest: bestimmen, wo er beginnt, und ihn dort eintragen.
    private func placeNewSong(_ song: SongFollower.Song, found: ShazamMatch, in engine: TimeShiftEngine,
                              window: Double, earliest: Double) async {
        let earliest = min(earliest, song.firstHeard)
        let place = try? await shazam.locate(in: engine, from: window, to: window + Self.probeLength, earliest: earliest, clamp: true)
        guard self.engine === engine else { return }
        var start = place?.track.isSameSong(as: song.track) == true ? place?.start : nil
        if start == nil, found.isExact {
            start = await searchStart(of: song, in: engine, earliest: earliest)
            guard self.engine === engine else { return }
        }
        // Beim Einstieg mitten im Song beginnt er mit dem Puffer: Daraus lässt sich keine Verspätung lernen.
        let exact = start.map { abs($0 - song.start) <= 2 } ?? false
        let end = sessionState.follower.startAfterPrevious(windowLength: Self.probeLength)
        if start == nil, let end { sessionState.assumedStarts.insert(end) }
        // Nach Moderation oder Werbung beginnt er erst dort, spätestens aber, wo er zu hören war.
        let fallback = end.map { min(engine.musicStart(after: $0), max($0, song.firstHeard), song.firstHeard + SongOnset.lead) }
            ?? song.firstHeard
        if let start {
            skipGap(before: start)
            if found.isExact { engine.musicHeard(from: start, to: window + Self.probeLength / 2) }
        }
        if start == nil || runningSuite != nil { skipGapBeforeAnnouncedSong() }
        sessionState.follower.begins(at: start ?? fallback)
        songHeard(song.track, at: start ?? fallback, located: start != nil, exact: exact)
    }

    /// Nicht von vorn gespielt oder eingeblendet: suchen, ab wo der Song zu hören ist.
    private func searchStart(of song: SongFollower.Song, in engine: TimeShiftEngine, earliest: Double) async -> Double? {
        let shazam = shazam
        let start = try? await SongOnset.find(from: earliest, heard: song.firstHeard, songStart: song.start) { time in
            // Nur der Song zählt, nicht die Stelle darin: Bei Musik aus Schleifen nennt Shazam mal diese, mal jene.
            try await shazam.match(frames: engine.audio(from: time, to: time + Self.probeLength))?.track.isSameSong(as: song.track) == true
        }
        guard let start, start > max(song.start, earliest) + 0.5,
              let latest = engine.snapshot().titleEvents.last, !latest.isAd, !latest.recognized, !latest.postponed,
              song.track.matches(latest.title) else { return start }
        return SongOnset.refined(start, announced: latest.announced, delay: sessionState.titleDelay.estimate)
    }

    /// Der Song davor läuft an passender Stelle weiter: Der jüngste, nur von Shazam genannte Titel war falsch und entfällt.
    private func removeFalseName(before track: RecognizedTrack) -> Bool {
        let events = engine.snapshot().titleEvents.suffix(2)
        guard events.count == 2, let before = events.first, let wrong = events.last, wrong.recognized, !before.isAd,
              recognized[before.time]?.isSameSong(as: track) == true, let named = recognized[wrong.time],
              engine.removeTitle(at: wrong.time) else { return false }
        if !named.isSameSong(as: track) { dropMistakenLike(named, at: wrong.time) }
        forget(wrong, track: nil)
        engine.note(String(localized: "Falscher Name entfernt: \(named.title) – \(track.title) läuft weiter"))
        return true
    }

    /// Ein neuer Song steht fest. Hat der Sender ihn schon gemeldet, rückt dessen Titel an den Songanfang;
    /// sonst wird der Song selbst zum Titel.
    private func songHeard(_ track: RecognizedTrack, at start: Double, located: Bool, exact: Bool) {
        snapshot = engine.snapshot()
        let events = snapshot.titleEvents
        if let suite = runningSuite, recognized[suite.time] != nil || suite.announced < start - 15 {
            if recognized[suite.time]?.isSameSong(as: track) == true { return }
            sessionState.heldSong = (track, start, located, exact)
            let named = (recognized[suite.time] ?? track).asSuite(named: suite.title)
            if recognized[suite.time] != named { store(named, for: suite) }
            engine.note(String(localized: "Teil von „\(suite.title)“: \(track.title)"))
            return
        }
        if let latest = events.last, !latest.isAd {
            if let known = recognized[latest.time] {
                if known.isSameSong(as: track) { return }
                // Beide Namen passen zum Titel des Senders, der längst läuft (andere Fassung, ähnliches Stück): Er bleibt,
                // sonst zählte alles davor zum vorigen Song.
                if !latest.recognized, start > latest.announced + 15, track.matches(latest.title),
                   known.matches(latest.title) { return }
            }
            let nearStart = recognized[latest.time] == nil && latest.announced >= start - 15
            if !latest.recognized, nearStart || track.matches(latest.title) {
                store(track, for: latest)
                if located || start < latest.time - 1 {
                    if exact, !latest.postponed { addTitleDelay(latest.announced - start) }
                    moveTitle(latest, to: start, located: located)
                }
                return
            }
            // Andere Fassung desselben Songs: kein neuer Song.
            if let known = recognized[latest.time], known.title == track.title, start - latest.time < 15 { return }
        }
        if let time = storeMusic(track, at: start), exact { sessionState.locatedSongs.insert(time) }
    }

    /// Läuft am Live-Ende laut Sender eine Suite, bleibt sie ein Eintrag, auch wenn Shazam ihre Teile einzeln nennt.
    private var runningSuite: TitleInfo? {
        engine.snapshot().titleEvents.last.flatMap { !$0.isAd && !$0.recognized && isSuite($0.title) ? $0 : nil }
    }

    /// Nach einer Suite hat der Sender den nächsten Titel gemeldet: War er schon vorher zu hören, beginnt er dort.
    /// Der letzte Teil der Suite ist es nur dann nicht, wenn der Name passt oder er nach der Meldung noch läuft.
    private func placeHeldSong() {
        guard let held = sessionState.heldSong, let latest = engine.snapshot().titleEvents.last, !latest.isAd, !latest.recognized,
              latest.time > held.start, runningSuite?.time != latest.time || held.track.matches(latest.title),
              recognized[latest.time] == nil else { return }
        let stillHeard = sessionState.follower.current.map { $0.track.isSameSong(as: held.track) && $0.lastHeard >= latest.announced } ?? false
        guard stillHeard || held.track.matches(latest.title) else { return }
        sessionState.heldSong = nil
        guard latest.announced - held.start <= TitleDelay.maximum else { return }
        if held.located { skipGap(before: held.start) }      // ging nicht, solange die Suite noch galt
        songHeard(held.track, at: held.start, located: held.located, exact: held.exact)
    }

    /// Der Sender meldet einen Song, den Shazam schon selbst eingetragen hat: zusammenfassen.
    private func mergeAnnouncedSongs() {
        guard !isRecognizing else { return }
        placeHeldSong()
        let events = snapshot.titleEvents
        for (heard, event) in zip(events, events.dropFirst())
        where !heard.isAd && !event.recognized && !event.isAd && !event.postponed && event.announced == event.time {
            guard let track = recognized[heard.time] else { continue }
            if !heard.recognized {
                if [TitleInfo].isStale(heard, before: event, recognized: recognized), moveTitle(event, to: heard.time, located: heard.located, replacing: true) { return }
                continue
            }
            // Gleicher Name, oder der Song läuft nach der Meldung noch.
            let stillHeard = sessionState.follower.current.map { $0.track.isSameSong(as: track) && $0.lastHeard >= event.announced } ?? false
            let sameSong = recognized[event.time]?.isSameSong(as: track)
                ?? (stillHeard || track.matches(event.title))
            // Nur vermuteter Anfang, der Sender meldet aber verlässlich gleich spät: Davor lief keine Musik.
            if sameSong, !sessionState.locatedSongs.contains(heard.time), let delay = sessionState.titleDelay.estimate {
                let heardFrom = sessionState.follower.current.flatMap { $0.track.isSameSong(as: track) ? $0.firstHeard : nil }
                skipGap(before: min(event.announced - delay, heardFrom ?? .infinity))
            }
            guard sameSong, event.announced - heard.time <= TitleDelay.maximum,
                  moveTitle(event, to: heard.time, located: true) else { continue }
            if sessionState.locatedSongs.contains(heard.time) { addTitleDelay(event.announced - heard.time) }
            return
        }
    }

    /// Song gefunden, zu dem der Sender (noch) keinen Titel schickt: Er wird selbst zum Titel.
    @discardableResult
    private func storeMusic(_ track: RecognizedTrack, at time: Double) -> Double? {
        // Derselbe Song läuft noch.
        if let current = engine.snapshot().titleEvents.last(where: { $0.time <= time }), !current.isAd,
           recognized[current.time]?.isSameSong(as: track) == true { return nil }
        let title = [track.artist, track.title].compactMap { $0 }.joined(separator: " - ")
        guard let start = engine.musicRecognized(title, at: time, newSong: true) else { return nil }
        recognized[start] = track
        snapshot = engine.snapshot()
        engine.note(String(localized: "Shazam erkennt neuen Song: \(track.title) – \(track.artist ?? "?")"))
        return start
    }

    /// Der gezeigte Song ist noch nicht erkannt, und Shazam versucht es noch: gerade jetzt oder gleich wieder.
    /// Nicht einfach `isRecognizing`: Das gilt auch für spätere Songs im Puffer, das Symbol wechselte ständig die Farbe.
    var isSearchingSong: Bool {
        guard shazamEnabled, shazamStatus == nil, hasStation, !nowPlaying.recognized else { return false }
        if isRecognizingHeard { return true }
        guard connection == .streaming, !isStreamingPaused else { return false }      // es kommt nichts Neues zum Hören
        guard let event = shownTitle else { return true }      // ohne Titel hört Shazam laufend mit
        guard !event.isAd, let next = Self.attemptOffsets.dropFirst(sessionState.attempts[event.time, default: 0]).first else { return false }
        return !endsBefore(event.time + next + ShazamRecognizer.pieceLength, event)
    }

    /// Shazam arbeitet: am gezeigten Song oder schon an späteren im Puffer.
    var isShazamBusy: Bool { isSearchingSong || isRecognizing }

    /// Beginnt der nächste Titel schon vor `time`?
    private func endsBefore(_ time: Double, _ event: TitleInfo) -> Bool {
        snapshot.titleEvents.first { $0.time > event.time }.map { $0.time < time } ?? false
    }

    /// Manuelle Erkennung: nimmt die letzten 12 s, die tatsächlich zu hören waren –
    /// nicht den Anfang des Titels (der kann Moderation oder ein Jingle sein).
    func recognizeNow() {
        guard hasStation else { return }
        if !shazamEnabled { shazamEnabled = true }
        shazamRetryAfter = nil
        guard !isRecognizing else { return }
        let s = snapshot
        // Was gerade aus dem Lautsprecher kommt; vor dem Start: wo die Wiedergabe beginnen wird (das zeigt der Player).
        let planned = isPlaying ? nil : plannedStart
        var heard = isPlaying ? audibleTime ?? s.liveTime
            : planned.map { min($0 + ShazamRecognizer.pieceLength, s.liveTime) } ?? s.liveTime
        var start = max(s.oldestTime, heard - ShazamRecognizer.pieceLength)
        // Die Pause davor war nicht zu hören. Läuft der Song danach erst seit Kurzem, zählt, was gleich kommt.
        if isPlaying, mode == .skip, let end = s.segments.compactMap(\.end).filter({ $0 > start && $0 <= heard }).max() {
            start = end
            if heard - start < 5 { heard = min(start + ShazamRecognizer.pieceLength, s.liveTime) }
        }
        guard heard - start >= 5 else { return }
        let event = planned != nil ? shownTitle : s.titleEvents.last(where: { $0.time <= heard })
        let frames = engine.audio(from: start, to: heard)
        isRecognizingHeard = true
        askShazam { [self] engine in
            defer { isRecognizingHeard = false }
            var match = try await shazam.match(frames: frames)
            // Verstimmte Treffer tragen oft einen falschen Namen; gibt es einen Sendertitel, muss er dazu passen.
            if let found = match, !found.isExact, let event, !event.isAd, !event.recognized,
               !found.track.matches(event.title),
               previousSong(of: event)?.isSameSong(as: found.track) != true { match = nil }
            let track = match?.track
            if let match, self.engine === engine { sessionState.songPositions.add(match, window: start) }
            if self.engine !== engine {
                // Inzwischen anderer Sender: Ergebnis verwerfen.
            } else if let track {
                if let event, !event.isAd, let known = previousSong(of: event), known.isSameSong(as: track) {
                    // Noch der vorige Song: nicht den neuen Titel danach benennen.
                    try await previousSongContinues(known, into: event, heardFrom: start)
                } else if let event, !event.isAd, !event.recognized {
                    store(track, for: event)
                } else {
                    storeMusic(track, at: max(start, event?.time ?? start))
                }
            } else {
                engine.note(String(localized: "Shazam: kein Treffer für die letzten Sekunden"))
            }
        }
    }

    private func store(_ found: RecognizedTrack, for event: TitleInfo) {
        let track = found.readable(for: event.title)
        if let wrong = recognized[event.time], !SongName(wrong).isSameSong(as: SongName(track)) { dropMistakenLike(wrong, at: event.time) }
        recognized[event.time] = track
        for i in history.indices where history[i].eventTime == event.time && history[i].session == sessionID {
            history[i].track = track
        }
        mergeRepeatedSong()
        saveHistory()
        // Nicht gleich in die iCloud: Dort kann schon ein neuer Lieblingssong eines anderen Geräts liegen, der noch nicht hier ist.
        if favoriteSongs.learn(track, streamTitle: SongName(streamTitle: event.title)) {
            save(favoriteSongs, to: Self.favoritesURL)
        }
        engine.note(String(localized: "Shazam: \(track.title) – \(track.artist ?? "?") (\(event.title))"))
    }

    // MARK: Verlauf

    /// Länge eines Titels: bis zum nächsten Titelwechsel (nil, solange er noch läuft).
    func titleDuration(at time: Double) -> Double? {
        let events = snapshot.titleEvents
        guard let i = events.firstIndex(where: { $0.time == time }), i + 1 < events.count,
              !isLateAnnouncement(events[i + 1]) else { return nil }
        return events[i + 1].time - time
    }

    /// Trägt Längen nach, sobald der nächste Titel begonnen hat.
    private func fillHistoryDurations() {
        var changed = dropFlashes()
        for i in history.indices where history[i].duration == nil && history[i].session == sessionID {
            if let d = titleDuration(at: history[i].eventTime) {
                history[i].duration = d
                changed = true
            }
        }
        if changed { saveHistory() }
    }

    /// Der Sender blendete mitten im Song kurz etwas anderes ein (`TimeShiftBuffer.resumeTitle`). Wer nah an Live hört, hat
    /// es schon im Verlauf: Es fällt wieder heraus, und der Song läuft weiter, seine Länge steht also noch nicht fest.
    private func dropFlashes() -> Bool {
        let s = snapshot
        guard let current = s.currentTitle, let now = s.playTime else { return false }
        let isFlash = { (item: HistoryItem) in
            item.session == self.sessionID && item.eventTime > current.time && item.eventTime <= now
                && !s.titleEvents.contains { $0.time == item.eventTime }
        }
        // Erst nachsehen: Schon ein Zugriff zum Ändern zeichnete die Liste bei jedem Takt neu.
        var changed = history.contains(where: isFlash)
        if changed { history.removeAll(where: isFlash) }
        if let last = s.titleEvents.last,
           let i = history.firstIndex(where: { $0.session == sessionID && $0.eventTime == last.time && $0.duration != nil }) {
            history[i].duration = nil
            changed = true
        }
        return changed
    }

    /// Derselbe Song steht zweimal hintereinander im Verlauf (etwa nach einer Unterbrechung): ein Eintrag genügt.
    private func mergeRepeatedSong() {
        guard history.count > 1, history[0].session == sessionID, history[1].session == sessionID,
              let track = history[0].track, history[1].track?.isSameSong(as: track) == true,
              history[0].eventTime - history[1].eventTime < 15 * 60 else { return }
        history[1].eventTime = history[0].eventTime
        history[1].duration = nil
        if history[0].skipped != true { history[1].skipped = nil }
        history.removeFirst()
    }

    private func updateHistory() {
        guard isPlaying, let current = snapshot.currentTitle, current.time != sessionState.lastHistoryEventTime else { return }
        // Nicht mitten in Sprache, die gleich übersprungen wird: Dort steht oft noch der Titel davor, der gälte dann als gehört.
        if mode == .skip, let now = snapshot.playTime, snapshot.segments.contains(where: { $0.end != nil && $0.contains(now) }) { return }
        // Was seit dem vorigen Song übersprungen wurde, rückt sofort mit: So zeigen beide Listen zusammen die Folge des Senders.
        if let last = sessionState.lastHistoryEventTime {
            for event in snapshot.titleEvents where event.time > last && event.time < current.time && !event.isAd && !isLateAnnouncement(event) {
                addToHistory(event, skipped: true)
            }
        }
        guard !current.isAd else { return }
        sessionState.lastHistoryEventTime = current.time
        addToHistory(current, skipped: false)
    }

    private func addToHistory(_ event: TitleInfo, skipped: Bool) {
        // Beim Zurückspringen keinen zweiten Eintrag für denselben Titel anlegen.
        if let i = history.firstIndex(where: { $0.session == sessionID && $0.eventTime == event.time }) {
            guard !skipped, history[i].skipped == true else { return }
            history[i].skipped = nil      // jetzt doch gehört
            return saveHistory()
        }
        let place = historyPlace(of: event.time, now: Date(), newestFirst: history.map { ($0.session == sessionID ? $0.eventTime : nil, $0.date) },
                                 isSameSong: { isSameTitle(history[$0], as: event) })
        switch place {
        case .existing(let i):      // weiterverwenden statt doppeln
            guard !skipped else { return }
            history[i].session = sessionID
            history[i].eventTime = event.time
            history[i].duration = nil
            history[i].skipped = nil
            if history[i].track == nil { history[i].track = recognized[event.time] }
        case .new(let position, let date):
            history.insert(HistoryItem(date: date, stationID: station.id, stationName: station.name,
                                       streamTitle: event.title, eventTime: event.time,
                                       track: recognized[event.time], session: sessionID, skipped: skipped ? true : nil), at: position)
        }
        if history.count > 500 { history.removeLast(history.count - 500) }
        saveHistory()
    }

    /// Eintrag desselben Senders mit demselben Titel oder Song.
    private func isSameTitle(_ item: HistoryItem, as event: TitleInfo) -> Bool {
        item.stationID == station.id
            && (item.streamTitle == event.title
                || recognized[event.time].map { item.track?.isSameSong(as: $0) == true } ?? false)
    }

    private static func loadHistory() -> [HistoryItem] {
        guard let data = try? Data(contentsOf: historyURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let items = (try? decoder.decode([HistoryItem].self, from: data)) ?? []
        // Doppelte Einträge (gleicher Titel kurz hintereinander, etwa durch Neustarts) zusammenfassen.
        var result: [HistoryItem] = []
        for var item in items {
            item.track = item.track?.readable(for: item.streamTitle)
            if let last = result.last, last.stationID == item.stationID, last.streamTitle == item.streamTitle,
               abs(last.date.timeIntervalSince(item.date)) < 15 * 60 {
                if result[result.count - 1].track == nil { result[result.count - 1].track = item.track }
                continue
            }
            result.append(item)
        }
        return result
    }

    /// Geschrieben wird einmal je Sekunde: Ein Songwechsel ändert den Verlauf mehrmals hintereinander.
    private func saveHistory() { historyChanged = true }

    /// Nebenbei: Bei 500 Einträgen stockte sonst die Oberfläche.
    private func writeHistory() {
        guard historyChanged else { return }
        historyChanged = false
        Self.historyQueue.async { [history] in Self.write(history) }
    }

    #if os(macOS)
    /// Statistik und Verlauf werden sonst nur ab und zu geschrieben; beim Beenden muss alles sofort auf die Platte.
    private func saveBeforeQuitting() {
        saveStats()
        writeHistory()
        Self.historyQueue.sync {}
    }
    #endif

    private nonisolated static func write(_ history: [HistoryItem]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: StationProfile.supportDirectory, withIntermediateDirectories: true)
        try? encoder.encode(history).write(to: historyURL, options: .atomic)
    }

    /// Leert den Verlauf bis auf den Titel, der gerade läuft.
    func clearHistory() {
        history.removeAll { !isCurrent($0) }
        // Läuft gerade keine Musik, kämen die übersprungenen Songs davor sonst gleich wieder.
        if let current = snapshot.currentTitle, current.isAd { sessionState.lastHistoryEventTime = current.time }
        // Läuft auf einem anderen gepufferten Sender noch derselbe Song, kommt er nach dem Zurückwechseln wieder dazu.
        for i in parked.indices { parked[i].state.lastHistoryEventTime = nil }
        saveHistory()
        writeHistory()
    }

    // MARK: Steuerung

    /// Vom Nutzer angetippt: Geht dabei mindestens eine Minute Puffer verloren, fragt die App erst nach.
    func choose(_ newStation: StationProfile) {
        if let lost = bufferLost(choosing: newStation), lost.buffered >= 60 {
            pendingSwitch = StationSwitch(lost: lost.station.name, target: newStation, buffered: lost.buffered)
        } else {
            select(newStation)
        }
    }

    /// Wessen Puffer der Wechsel kostet: den des laufenden Senders oder, wenn schon so viele puffern wie eingestellt,
    /// den des am längsten nicht gehörten.
    private func bufferLost(choosing new: StationProfile) -> (station: StationProfile, buffered: Double)? {
        guard hasStation, new.id != station.id else { return nil }
        guard buffersPrevious else { return (station, snapshot.bufferedDuration) }
        guard !parked.contains(where: { $0.matches(new) }), parked.count >= bufferedStations - 1,
              let oldest = parked.first else { return nil }
        return (oldest.station, oldest.engine.snapshot().bufferedDuration)
    }

    /// Antwort „Wechseln“ auf die Frage.
    func confirmSwitch(_ question: StationSwitch) {
        pendingSwitch = nil
        // Inzwischen geändert oder gelöscht?
        guard let target = stations.first(where: { $0.id == question.target.id }) else { return }
        select(target)
    }

    func select(_ newStation: StationProfile) {
        guard newStation != station else {
            // Der zuletzt gehörte Sender nach dem Start der App: Auch er wartet die eingestellte Zeit ab.
            if isPlaying || engine.isPlaybackActive { togglePlay() } else { waitForInitialBuffer() }
            return
        }
        // Auch ein neuer Sender beginnt erst mit der eingestellten Pufferzeit; „Abspielen“ kürzt sie ab.
        let waiting = takeParked(for: newStation)
        park()
        station = newStation
        UserDefaults.standard.set(newStation.id, forKey: SettingsKey.lastStationID)
        if let waiting { resume(waiting) } else { replacePipeline() }
        waitForInitialBuffer()
    }

    /// Ein Sender wurde gewählt: Er beginnt, sobald die eingestellte Zeit gepuffert ist.
    private func waitForInitialBuffer() {
        guard hasStation else { return }
        isAutostarting = true
        waitsAfterSelect = true
        autostartsWhenOpened = false
        playWhenReady = true
        // Von Hand angehalten bleibt es aus, solange der Puffer für den Anfang reicht; sonst füllte er sich nicht.
        if !staysStopped || !(engine.isPlaybackActive || hasInitialBuffer) { resumeStreaming() }
    }

    // MARK: Vorige Sender puffern weiter

    /// Was die App über einen Puffer schon weiß. Ein wartender Sender behält es, ein neuer beginnt von vorn.
    fileprivate struct SessionState {
        var attempts: [Double: Int] = [:]
        var rechecks: [Double: Int] = [:]
        var songPositions = SongPositions()
        var titleDelay = TitleDelay()
        var follower = SongFollower()
        /// Jüngster Song, der während einer Suite begann: ein Teil von ihr oder schon der nächste Titel, den der Sender
        /// noch nicht gemeldet hat.
        var heldSong: (track: RecognizedTrack, start: Double, located: Bool, exact: Bool)?
        /// Selbst eingetragene Songs, deren Anfang genau bestimmt ist.
        var locatedSongs: Set<Double> = []
        var lastHistoryEventTime: Double?
        /// Jüngster Titel des Senders, den `followMusic` schon kennt (Zeit der Meldung).
        var seenTitle: Double?
        var speech = SpeechTimeline()
        var recheck = SpeechRecheck()
        /// Songanfänge, die nur aus dem Ende des vorigen Songs folgen: Dort kann noch Moderation oder Werbung kommen.
        var assumedStarts: Set<Double> = []
        var level = EvenVolume()
        /// Stellen, die ausdrücklich gewählt wurden: Dort läuft auch ein gesperrter Song.
        var allowedTimes: [Double] = []
        /// Schon als weggedrückt gezählte Titel dieser Sitzung.
        var countedSkips: Set<Double> = []
    }

    /// Alles, was zu einem Sender und seinem Puffer gehört.
    fileprivate struct ParkedStation {
        let station: StationProfile
        let engine: TimeShiftEngine
        let bufferer: StationBufferer
        let player: PlaybackOutput
        let sessionID: UUID
        var connection: StreamState
        /// Das Puffern ist angehalten.
        var isStopped: Bool
        let recognized: [Double: RecognizedTrack]
        var state: SessionState
    }

    func isBufferingInBackground(_ station: StationProfile) -> Bool { parked.contains { !$0.isStopped && $0.station.id == station.id } }

    /// Hält die Wiedergabe an und lässt den aktuellen Sender im Hintergrund weiter puffern, sofern so eingestellt.
    /// Ist das Puffern angehalten, behält er, was er hat.
    private func park() {
        endBufferSound()
        guard buffersPrevious, hasStation,
              stations.contains(where: { $0.id == station.id && $0.streamURL == station.streamURL }) else {
            player.stop()
            bufferer.stop()
            return
        }
        player.pause()
        parked.append(ParkedStation(station: station, engine: engine, bufferer: bufferer, player: player, sessionID: sessionID, connection: connection,
                                    isStopped: isStreamingPaused, recognized: recognized, state: sessionState))
        trimParked()
    }

    /// Der wartende Sender, sofern er gemeint ist.
    private func takeParked(for new: StationProfile) -> ParkedStation? {
        guard let i = parked.firstIndex(where: { $0.matches(new) }) else { return nil }
        return parked.remove(at: i)
    }

    private func dropParked(where isUnwanted: (ParkedStation) -> Bool) {
        let old = parked.filter(isUnwanted)
        guard !old.isEmpty else { return }
        for p in old {
            p.player.stop()
            p.bufferer.stop()
        }
        parked.removeAll { p in old.contains { $0.bufferer === p.bufferer } }
    }

    /// Mehr als eingestellt: Am längsten nicht gehörte hören auf zu puffern.
    private func trimParked() {
        let kept = parked.suffix(buffersPrevious ? bufferedStations - 1 : 0)
        dropParked { p in !kept.contains { $0.bufferer === p.bufferer } }
    }

    /// Sender inzwischen gelöscht oder geändert.
    private func dropStaleParked() {
        dropParked { p in !stations.contains(where: p.matches) }
    }

    private func resume(_ p: ParkedStation) {
        let byHand = staysStopped
        (engine, bufferer, player) = (p.engine, p.bufferer, p.player)
        resetSession()
        sessionID = p.sessionID
        connection = p.connection
        recognized = p.recognized
        sessionState = p.state
        if p.isStopped {
            isStreamingPaused = true
            staysStopped = byHand
        }
        engine.mode = mode
        logger.write(engine.drainEvents())
    }

    /// Verwirft den Puffer und beginnt für den aktuellen Sender einen neuen. Die Wiedergabe endet dabei.
    private func startNewBuffer() {
        endBufferSound()
        player.stop()
        bufferer.stop()
        replacePipeline()
    }

    private func replacePipeline() {
        (engine, bufferer, player) = Self.makePipeline(for: station, mode: mode, bufferMinutes: stationBufferMinutes)
        resetSession()
        attachBufferer()
        connection = .idle
        if hasStation { bufferer.start() }
        startParked()
    }

    private func resetSession() {
        engine.cutMargin = cutMargin
        engine.fade = cutFade
        engine.waitSound = bufferSound
        engine.waitTarget = startDelay
        sessionID = UUID()
        player.setVolume(effectiveVolume)
        isStreamingPaused = false
        bufferEnds = nil
        analysisRun += 1
        sessionState = SessionState(titleDelay: TitleDelay(samples: station.titleDelays ?? []))
        levelBusy = false
        blockedSongs = []
        engine.blockedSongs = []
        recognized.removeAll()
        positionRecheck = PositionRecheck()
        checkedStart = nil
        nextProbe = .distantPast
        speechBusy = false
        recheckBusy = false
        (heardDelay, cursorDelay, songClock) = (SteadyDelay(), SteadyDelay(), SteadyDelay())
        snapshot = engine.snapshot()
        isPlaying = false
    }

    /// Der Start wartet noch auf die eingestellte Pufferzeit.
    var isLaunchWaiting: Bool { isAutostarting && playWhenReady }

    /// Im Hintergrund lässt iOS die App nicht so lange puffern, wie eingestellt ist; nur wer spielt, darf weiterladen.
    /// Nach einem Senderwechsel, oder wenn der letzte Sender beim Start spielen soll, beginnt er dort deshalb schon
    /// nach `minimumBuffer`.
    var startsEarlyInBackground: Bool {
        isLaunchWaiting && (waitsAfterSelect || UserDefaults.standard.object(forKey: SettingsKey.playOnLaunch) as? Bool ?? true)
    }

    func startEarlyInBackground() {
        if startsEarlyInBackground, hasMinimumBuffer { play(continuing: true) }
    }

    /// Der automatische Start kann im Hintergrund nicht beginnen: Er wartet beim nächsten Öffnen von vorn.
    /// Falsch, wenn gar keiner wartet.
    func cancelWaitingLaunch() -> Bool {
        // Auch, wenn iOS die App nur im Hintergrund geweckt hat (Siri, Widget) und noch gar keiner begonnen hat.
        guard isLaunchWaiting || autostartsWhenOpened else { return false }
        playWhenReady = false
        pauseStreaming()
        launchBufferIsStale = true
        autostartsWhenOpened = true
        return true
    }

    /// Die App ist zu sehen: jetzt der automatische Start, falls inzwischen nichts anderes gewählt wurde.
    func appOpened() {
        guard autostartsWhenOpened else { return }
        autostartsWhenOpened = false
        guard hasStation, !isPlayingOrWaiting else { return }
        if launchBufferIsStale { startNewBuffer() }
        launchBufferIsStale = false
        isAutostarting = true
        waitsAfterSelect = false
        playWhenReady = true
    }

    func togglePlay() {
        guard hasStation else { return }
        isPlayingOrWaiting && !isLaunchWaiting && !canEndWait ? pause() : play()
    }

    /// Die Wiedergabe wartet auf Musik, und es liegt genug bereit, um schon weiterzugehen.
    private var canEndWait: Bool { isWaitingForMusic && !isPreloading }

    /// Für die eine Taste an Kopfhörer oder Tastatur: Sie kann nicht inaktiv sein wie der Knopf in der App.
    /// Ist nur der Ton beim Puffern zu hören, hält sie ihn an, bis genug für den Anfang da ist.
    var pausesOnToggle: Bool { isPlaying ? !canEndWait : showsPause || playsBufferSound && isPreloading }

    func play() { play(continuing: false) }

    /// `continuing`: Beginnt sie von selbst, klingt der Ton beim Puffern unter der Musik aus. Wer drückt, will sie sofort hören.
    private func play(continuing: Bool) {
        guard hasStation else { return }
        // Der Sleep-Timer lief ab, während iOS die App angehalten hatte: Er gilt nicht für das, was jetzt beginnt.
        if let sleepTimer, sleepTimer.remaining() <= 0 { setSleepTimer(minutes: nil) }
        isAutostarting = false
        autostartsWhenOpened = false
        if canEndWait { return reposition { $0.endWait() } }
        // Puffern aus: Erst spielt, was noch da ist. Ist nichts mehr da, soll es weitergehen.
        if isStreamingPaused, engine.isPlaybackActive {
            if engine.playableAhead < 3 { resumeStreaming() } else { engine.endWait() }
        }
        // Spielt schon, und der Player setzt neu an: Zurück zur hörbaren Stelle, sonst fehlten die Sekunden dazwischen.
        if isPlaying { player.pause() }
        // Erst mit genug Puffer beginnen; bis dahin versucht es `tick()` immer wieder.
        // Nach einer Pause geht es dagegen sofort an der alten Stelle weiter.
        guard let format = engine.format,
              engine.isPlaybackActive || hasMinimumBuffer else {
            if !playWhenReady { playWhenReady = true }
            resumeStreaming()      // ohne Puffern füllt sich der Puffer nicht
            return
        }
        playWhenReady = false
        let continues = continuing && playsBufferSound && !engine.isPlaybackActive
        if !engine.isPlaybackActive {
            engine.startPlayback(delay: startDelay, continuing: continues)
            snapshot = engine.snapshot()      // sonst käme der Song am Live-Ende in den Verlauf
        }
        if continues { playerStarted() } else { startPlayer(format) }
    }

    private func startPlayer(_ format: AudioFrameHeader) {
        do {
            try player.start(format: format)
            playerStarted()
        } catch {
            engine.note(String(localized: "Wiedergabe fehlgeschlagen: \(error.localizedDescription)"))
        }
    }

    private func playerStarted() {
        playsBufferSound = false
        isPlaying = true
        UserDefaults.standard.set(true, forKey: Self.wasPlayingKey)
        notePlayed()
    }

    private func notePlayed() {
        lastPlayed[station.id] = Date()
        guard !Self.isDemo else { return }
        UserDefaults.standard.set(lastPlayed.filter { id, _ in stations.contains { $0.id == id } }, forKey: Self.lastPlayedKey)
    }

    /// Pause hält die Wiedergabe an, das Puffern läuft weiter – der Vorlauf wächst.
    func pause() {
        playWhenReady = false
        autostartsWhenOpened = false
        endBufferSound()
        player.pause()
        isPlaying = false
        UserDefaults.standard.set(false, forKey: Self.wasPlayingKey)
        saveStats()
    }

    /// Neuer Player an derselben Stelle: nach einem Ausfall oder wenn iOS seinen Audiodienst neu gestartet hat.
    func rebuildPlayer() {
        endBufferSound()
        player.rebuild()
        parked.forEach { $0.player.rebuild() }
        if isPlaying, let format = engine.format { startPlayer(format) }      // nicht `play()`: Das beendete ein Warten auf Musik
    }

    /// Beginnt mit dem, was da ist, statt weiter auf den Puffer zu warten. Falsch, wenn noch gar nichts da ist.
    func playWithoutWaiting() -> Bool {
        guard engine.format != nil else { return false }
        if !engine.isPlaybackActive { engine.startPlayback(delay: startDelay) }
        play()
        return isPlaying
    }

    /// Hält nur das Puffern an: Es wird nichts mehr geladen. Die Wiedergabe läuft aus dem Puffer weiter.
    func pauseStreaming() {
        guard hasStation, !isStreamingPaused else { return }
        isStreamingPaused = true
        bufferer.stop()
        for i in parked.indices {
            parked[i].bufferer.stop()
            parked[i].isStopped = true
        }
    }

    private func startParked() {
        for i in parked.indices where parked[i].isStopped {
            parked[i].isStopped = false
            parked[i].bufferer.start()
        }
    }

    /// Verbindet wieder und nimmt weiter auf; die Wiedergabe bleibt, wie sie ist.
    func resumeStreaming() {
        guard hasStation, isStreamingPaused else { return }
        isStreamingPaused = false
        if snapshot.bufferedDuration > 0 { engine.note(String(localized: "Puffern geht weiter – davor fehlt ein Stück")) }
        bufferer.start()
        startParked()
    }

    /// Puffern aus und der Puffer leer gespielt, oder es geht nur nach einer Pause weiter, deren Ende noch fehlt.
    private func endOfStoppedBuffer() {
        guard isPlaying, isStreamingPaused, isWaitingForMusic || snapshot.delay.map({ $0 < 0.5 }) ?? false else {
            bufferEnds = nil
            return
        }
        guard staysStopped else { return resumeStreaming() }
        // Der Player hat den letzten Ton schon, zu hören ist er erst noch.
        let end = bufferEnds ?? Date().addingTimeInterval(player.unheard)
        bufferEnds = end
        guard Date() >= end else { return }
        bufferEnds = nil
        pause()
        engine.note(String(localized: "Puffer zu Ende – angehalten, weil das Puffern aus ist"))
    }

    /// Wieder eingeschaltet, geht es im selben Puffer weiter: Was schon darin liegt, bleibt hörbar. Zwischen altem
    /// und neuem Ton fehlt dann das Stück, in dem nicht gepuffert wurde.
    func toggleStreaming() {
        guard hasStation else { return }
        if isStreamingPaused {
            resumeStreaming()
        } else {
            playWhenReady = false      // sonst schaltete das Warten auf den Puffer ihn gleich wieder ein
            if isWaitingForMusic { pause() }
            pauseStreaming()
            staysStopped = true
        }
    }

    func seek(_ seconds: Double) { reposition { $0.skip(by: seconds) } }
    func seek(to time: Double) {
        // Vor dem ersten Start gibt es noch keine Wiedergabestelle: dort beginnen.
        guard engine.isPlaybackActive else { return jump(to: time) }
        allow(at: time)
        reposition { $0.seek(to: time) }
    }

    /// Ausdrücklich gewählt: Hier läuft auch ein Song, der sonst übersprungen würde.
    private func allow(at time: Double) {
        // Auch der jüngste Song: Gesperrt wird er erst, wenn sein Ende gepuffert ist.
        guard let song = snapshot.titleEvents.last(where: { $0.time <= time + 0.5 }), isDisliked(song) else { return }
        sessionState.allowedTimes.append(time + 1)
        updateBlockedSongs()
    }
    func goLive() {
        resumeStreaming()      // ohne Puffern wäre der Puffer gleich zu Ende
        guard engine.isPlaybackActive else {
            if snapshot.bufferedDuration > 0 { engine.startPlayback(delay: 2) }
            return play()
        }
        reposition { $0.goLive() }
    }

    // MARK: Sprache erkennen

    private func isTalk(_ frames: [AudioFrame]) async -> Bool {
        let detector = speechDetector
        return await Task.detached(priority: .utility) {
            SpeechDetector.isTalk((try? detector.classify(frames: frames, startTime: 0)) ?? [])
        }.value
    }

    /// Analysiert neu eingetroffenes Audio in Stücken von 15–60 s auf Sprache und meldet abgeschlossene
    /// Sprachabschnitte als „keine Musik“. Läuft am Live-Ende, also weit vor der Wiedergabe.
    private func analyzeSpeech() {
        guard !speechBusy else { return }
        let s = snapshot
        let from = max(sessionState.speech.analyzedUntil, s.oldestTime)
        guard s.liveTime - from >= 9 else { return }
        let to = min(s.liveTime, from + 60)
        let frames = engine.audio(from: from, to: to)
        guard !frames.isEmpty else { return }
        let earlier = max(s.oldestTime, from - max(TrafficSignal.overlap, SpeechDetector.windowDuration))
        let overlapping = engine.audio(from: earlier, to: to)
        speechBusy = true
        let detector = speechDetector
        let engine = engine
        let run = analysisRun
        Task.detached(priority: .utility) { [weak self] in
            let analysis = try? detector.analyze(frames: frames, startTime: from)
            let shifted = detector.shifted(frames: overlapping, startTime: earlier)
            let signals = (try? TrafficSignal.find(in: overlapping, startTime: earlier)) ?? []
            await MainActor.run {
                guard let self, self.analysisRun == run else { return }
                self.speechBusy = false
                if let analysis {
                    self.logSpeech(analysis, at: from)
                    if analysis.usedOwnNet { self.sessionState.recheck.add(from...to) }
                }
                for section in self.sessionState.speech.add(analysis?.windows ?? [], shifted: shifted, signals: signals, until: to) {
                    engine.addSpeechSegment(start: section.range.lowerBound, end: section.range.upperBound,
                                            ongoing: section.isOngoing, certain: section.isCertain)
                    self.sessionState.recheck.add(section)
                }
            }
        }
    }

    /// iOS lässt Apples Erkennung nur bei offener App zu.
    private var canUseAppleSpeech: Bool {
        #if os(iOS)
        UIApplication.shared.applicationState == .active
        #else
        true
        #endif
    }

    /// Prüft mit Apples Erkennung nach, was im Hintergrund nur das eigene Netz gehört hat, Stück für Stück ab der Wiedergabe.
    private func recheckSpeech() {
        guard !recheckBusy, canUseAppleSpeech, Date() >= recheckAfter else { return }
        let s = snapshot
        guard let piece = sessionState.recheck.next(playTime: s.playTime, oldestTime: s.oldestTime, liveTime: s.liveTime) else { return }
        let frames = engine.audio(from: piece.audioStart, to: piece.end)
        recheckBusy = true
        let detector = speechDetector
        let run = analysisRun
        Task {
            let grids = await Task.detached(priority: .utility) { detector.appleGrids(frames: frames, startTime: piece.audioStart) }.value
            guard analysisRun == run else { return }
            recheckBusy = false
            guard let grids else {
                recheckAfter = Date().addingTimeInterval(10)
                return
            }
            let result = sessionState.recheck.add(grids, for: piece)
            engine.apply(result)
            let changed = result.corrections.count { $0.own != $0.talk }
            let note = String(localized: "Spracherkennung: \(Int(piece.start))–\(Int(piece.end)) mit Apples nachgeprüft, Sprache: \(result.talk.count), korrigiert: \(changed)")
            logger.write([LoggedEvent(date: Date(), event: .note(note, streamTime: piece.start))])
            recheckSpeech()
        }
    }

    /// Nur ins Protokoll: In der Ereignisliste wäre das für niemanden von Interesse.
    private func logSpeech(_ analysis: SpeechDetector.Analysis, at time: Double) {
        var notes = analysis.disagreements
        if analysis.usedOwnNet != speechUsesOwnNet {
            speechUsesOwnNet = analysis.usedOwnNet
            notes.append(speechUsesOwnNet ? String(localized: "Spracherkennung: Apples ist gesperrt, die eigene übernimmt")
                                           : String(localized: "Spracherkennung: wieder Apples"))
        }
        logger.write(notes.map { LoggedEvent(date: Date(), event: .note($0, streamTime: time)) })
    }

    // MARK: Titel überspringen

    var nextTrackStart: Double? { snapshot.nextSong { willSkip($0) || isLateAnnouncement($0) } }
    var previousTrackStart: Double? { snapshot.previousSong { willSkip($0) || isLateAnnouncement($0) } }

    /// `mergeAnnouncedSongs` fasst beide zusammen, sobald Shazam nicht mehr beschäftigt ist.
    private func isLateAnnouncement(_ event: TitleInfo) -> Bool {
        snapshot.titleEvents.isLateAnnouncement(event, recognized: recognized)
    }

    /// Wird dieser Titel gerade noch gepuffert, liegt also am Live-Ende?
    func isBuffering(_ event: TitleInfo) -> Bool {
        !isStreamingPaused && snapshot.titleEvents.last { !isLateAnnouncement($0) }?.time == event.time
    }

    /// Alles von der Wiedergabe bis zum Ende des Puffers, auch der Song, der gerade läuft, solange er noch gepuffert wird.
    /// Der nächste steht unten, direkt über „Gespielt“: So rückt er dorthin, ohne zu springen.
    /// Was dort schon steht, kommt nach einem Sprung zurück nicht noch einmal in den Vorlauf.
    var upcomingTitles: [TitleInfo] {
        let s = snapshot
        guard let now = s.playTime else { return [] }
        let current = s.currentTitle?.time
        let played = Set(history.filter { $0.session == sessionID }.map(\.eventTime))
        return s.titleEvents.filter {
            guard !$0.isAd, isBuffering($0) || !played.contains($0.time) && $0.time != current else { return false }
            return $0.time == current || $0.time > now + 0.5 && $0.time < s.liveTime - 1 && !isLateAnnouncement($0)
        }.reversed()
    }

    /// Liegt der Verlaufseintrag noch im Puffer, sodass man hinspringen kann?
    func canJump(to item: HistoryItem) -> Bool {
        let s = snapshot
        return item.session == sessionID && item.stationID == station.id
            && item.eventTime < s.liveTime && (s.titleEvents.contains { $0.time == item.eventTime })
    }

    func isPlayingSong(_ item: HistoryItem) -> Bool { isPlaying && !isWaitingForMusic && isCurrent(item) }

    func isCurrent(_ item: HistoryItem) -> Bool {
        item.session == sessionID && shownTitle?.time == item.eventTime
    }

    /// Springt an den Anfang eines Titels (Streamzeit) und spielt ab.
    func jump(to time: Double) {
        let song = snapshot.titleEvents.first { $0.time == time }
        let target = song.flatMap(snapshot.musicStart) ?? max(time, snapshot.oldestTime)
        allow(at: target)
        if isPlaying {
            seek(to: target)
        } else if engine.isPlaybackActive {
            engine.seek(to: target)
            play()
        } else {
            // Stelle ausdrücklich gewählt: dort beginnen, ohne auf den Puffer zu warten.
            engine.startPlayback(delay: 0)
            engine.seek(to: target)
            play()
        }
    }

    func nextTrack() {
        guard let t = nextTrackStart else { return }
        if isPlaying, let current = snapshot.currentTitle {
            learnSkip(of: current, next: snapshot.titleEvents.first { $0.time > current.time }?.time ?? t)
        }
        seek(to: t)
    }

    func previousTrack() {
        guard let t = previousTrackStart else { return }
        seek(to: t)
    }

    /// Sprünge: Bei AirPlay-Ausgabe erst das schon Ausgelieferte zurücknehmen, dann springen.
    private func reposition(_ change: @escaping (TimeShiftEngine) -> Void) {
        let engine = engine
        delayJumped = true
        if isPlaying { player.reposition { change(engine) } } else { change(engine) }
        songClock = SteadyDelay()
        snapshot = engine.snapshot()      // nicht erst beim nächsten Takt: Der Regler bliebe sonst kurz stehen
        // Gleich mit: Sonst fehlten die Songs bis zum nächsten Takt in beiden Listen, und der Verlauf rückte erst hoch, dann wieder runter.
        updateHistory()
        fillHistoryDurations()
    }

    /// Nach Wechsel der Audioausgabe in den Einstellungen neu ansetzen.
    func applyAudioOutput() {
        endBufferSound()
        guard isPlaying else { return }
        player.pause()
        player.stop()
        isPlaying = false
        play()
    }

    // MARK: Senderverwaltung

    func stations(in folder: String?) -> [StationProfile] {
        stations.filter { $0.folder == folder }
    }

    private func persistLibrary() {
        StationProfile.saveLibrary(stations: stations, folders: folders)
        librarySync?.libraryDidChange(stations: stations, folders: folders)
    }

    /// Bibliothek von einem anderen Gerät übernehmen (lokal schon gespeichert).
    private func adoptLibrary(_ library: SyncedLibrary) {
        guard library.stations != stations || library.folders != folders else { return }
        stations = library.stations
        folders = library.folders
        if let updated = stations.first(where: { $0.id == station.id }) {
            if updated.streamURL != station.streamURL {
                selectChanged(updated)
            } else {
                station = updated
                if let samples = updated.titleDelays { sessionState.titleDelay = TitleDelay(samples: samples) }
            }
        } else {
            selectFirst()      // aktueller Sender anderswo gelöscht, oder bisher gar keiner
        }
    }

    /// Stream-URL geändert: Puffern neu starten, abspielen nur, wenn schon gespielt wurde.
    private func selectChanged(_ updated: StationProfile) {
        let wasPlaying = isPlayingOrWaiting
        select(updated)
        if !wasPlaying { playWhenReady = false }
    }

    /// Den ersten Sender auswählen, nicht abspielen. Gibt es keinen mehr: Puffern beenden, zurück zum leeren Zustand.
    private func selectFirst() {
        if let first = stations.first {
            select(first)
            pause()
        } else if hasStation {
            pause()
            select(.none)
            UserDefaults.standard.removeObject(forKey: SettingsKey.lastStationID)
        }
    }

    /// Alle Sender und Ordner als JSON.
    func exportStations() throws -> Data { try StationList(stations: stations, folders: folders).json() }

    /// Ergänzt die Sender aus einer JSON-Datei und meldet, wie viele neu sind. Vorhandene bleiben unverändert.
    func importStations(_ json: Data) throws -> Int {
        let current = StationList(stations: stations, folders: folders)
        let merged = current.adding(try StationList(json: json))
        guard merged != current else { return 0 }
        let count = merged.stations.count - stations.count
        stations = merged.stations.datingAdded()
        folders = merged.folders
        persistLibrary()
        if !hasStation { selectFirst() }
        return count
    }

    func addStation(_ newStation: StationProfile) {
        var s = newStation
        if stations.contains(where: { $0.id == s.id }) { s.id = UUID().uuidString }
        if let f = s.folder, !folders.contains(f) { folders.append(f) }
        s.added = nil
        stations = (stations + [s]).datingAdded()
        persistLibrary()
        // Erster Sender: gleich auswählen, damit der Puffer schon läuft.
        if !hasStation, let added = stations.last {
            select(added)
            pause()
        }
    }

    func updateStation(_ edited: StationProfile) {
        guard let i = stations.firstIndex(where: { $0.id == edited.id }) else { return }
        let old = stations[i]
        // Während des Bearbeitens kann die App weitergelernt haben; bei neuem Stream beginnt sie von vorn.
        var updated = edited
        updated.titleDelays = old.streamURL == edited.streamURL ? old.titleDelays : nil
        // Der Stern kann inzwischen per Tastenkürzel oder auf einem anderen Gerät gesetzt worden sein.
        (updated.isFavorite, updated.added) = (old.isFavorite, old.added)
        stations[i] = updated
        if let f = updated.folder, !folders.contains(f) { folders.append(f) }
        persistLibrary()
        if updated.id == station.id {
            if old.streamURL != updated.streamURL {
                station = old
                selectChanged(updated)
            } else {
                station = updated
            }
        }
    }

    func deleteStation(_ id: String) {
        stations.removeAll { $0.id == id }
        persistLibrary()
        leaveDeletedStation()
    }

    /// Wurde der aktuelle Sender gelöscht: ersten verbliebenen auswählen, nicht abspielen.
    private func leaveDeletedStation() {
        guard hasStation, !stations.contains(where: { $0.id == station.id }) else { return }
        selectFirst()
    }

    func move(_ ids: [String], to folder: String?) {
        for i in stations.indices where ids.contains(stations[i].id) {
            stations[i].folder = folder
        }
        if let current = stations.first(where: { $0.id == station.id }) { station = current }
        persistLibrary()
    }

    @discardableResult
    func createFolder(_ rawName: String) -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !folders.contains(name) else { return false }
        folders.append(name)
        persistLibrary()
        return true
    }

    @discardableResult
    func renameFolder(_ old: String, to rawName: String) -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != old, !folders.contains(name), let i = folders.firstIndex(of: old) else { return false }
        folders[i] = name
        for j in stations.indices where stations[j].folder == old { stations[j].folder = name }
        if station.folder == old { station.folder = name }
        persistLibrary()
        return true
    }

    var isCurrentFavorite: Bool {
        stations.first(where: { $0.id == station.id })?.isFavorite ?? false
    }

    func toggleFavorite(_ id: String? = nil) {
        let target = id ?? station.id
        guard let i = stations.firstIndex(where: { $0.id == target }) else { return }
        stations[i].isFavorite.toggle()
        if target == station.id { station = stations[i] }
        persistLibrary()
    }

    var favoriteStations: [StationProfile] { stations.filter(\.isFavorite) }

    /// Wie beim iPhone: Sender auf Sender gezogen → neuer Ordner mit beiden. Gibt den Ordnernamen zurück.
    func makeFolder(dropping draggedID: String, onto targetID: String) -> String? {
        guard draggedID != targetID,
              stations.contains(where: { $0.id == draggedID }),
              let target = stations.first(where: { $0.id == targetID }) else { return nil }
        let base = String(localized: "Neuer Ordner")
        var name = base
        var n = 2
        while folders.contains(name) {
            name = "\(base) \(n)"
            n += 1
        }
        folders.append(name)
        // Ordner nimmt den Platz des Zielsenders ein: gezogenen Sender direkt hinter das Ziel setzen.
        if let from = stations.firstIndex(where: { $0.id == draggedID }) {
            var moved = stations.remove(at: from)
            moved.folder = name
            let to = (stations.firstIndex(where: { $0.id == target.id }) ?? stations.count - 1) + 1
            stations.insert(moved, at: to)
        }
        for i in stations.indices where stations[i].id == targetID { stations[i].folder = name }
        if let current = stations.first(where: { $0.id == station.id }) { station = current }
        persistLibrary()
        return name
    }

    /// Neue Reihenfolge für die gerade gezeigten Sender (Startseite, Ordner oder Favoriten).
    func reorderStations(_ ids: [String]) {
        let new = stations.reordered(ids)
        guard new != stations else { return }
        stations = new
        persistLibrary()
    }

    func reorderFolders(_ names: [String]) {
        guard names != folders, names.sorted() == folders.sorted() else { return }
        folders = names
        persistLibrary()
    }

    /// Löscht den Ordner mit allen Sendern darin.
    func deleteFolder(_ name: String) {
        folders.removeAll { $0 == name }
        stations.removeAll { $0.folder == name }
        persistLibrary()
        leaveDeletedStation()
    }

    #if os(macOS)
    func openLogFolder() { NSWorkspace.shared.open(logger.directory) }
    #endif
}

private extension RadioController.ParkedStation {
    func matches(_ other: StationProfile) -> Bool {
        station.id == other.id && station.streamURL == other.streamURL
    }
}

#if DEBUG
extension RadioController {
    /// Erfundene Suchtreffer für „Sender hinzufügen“.
    static var demoSearchResults: [RadioBrowserStation] {
        guard let folder = UserDefaults.standard.string(forKey: SettingsKey.demoArtwork) else { return [] }
        let found: [(name: String, codec: String, bitrate: Int, logo: String)] = [
            ("Velvet Piano Drizzle", "MP3", 192, "s2"), ("Moonlit Piano - Songs from the Harbor", "AAC", 128, "s7"),
            ("Piano & Pinecones", "MP3", 320, "s3"), ("Slow Piano Kettle", "AAC+", 64, "s8"),
            ("Paper Lantern Piano", "MP3", 128, "s5"), ("Piano Under the Stairs", "MP3", 256, "s4")]
        let json: [[String: Any]] = found.enumerated().map { i, s in
            ["stationuuid": "demo\(i)", "name": s.name, "url_resolved": "https://example.com/piano\(i)", "codec": s.codec,
             "bitrate": s.bitrate, "favicon": URL(fileURLWithPath: folder).appendingPathComponent(s.logo + ".png").absoluteString,
             "country": "", "votes": 0]
        }
        return (try? JSONDecoder().decode([RadioBrowserStation].self, from: JSONSerialization.data(withJSONObject: json))) ?? []
    }

    /// Erfundene Sender und Songs für alle Screenshots (Startargument `-demoArtwork <Ordner>`, siehe
    /// scripts/store-screenshots.sh und scripts/mac-screenshots.sh). Nichts wird geladen, gespeichert oder abgeglichen; Puffer, Abschnitte und
    /// Überspringen rechnet die echte Engine.
    private func loadDemo(artwork: URL) {
        let german = Bundle.main.preferredLocalizations.first == "de"
        func image(_ name: String) -> URL { artwork.appendingPathComponent(name + ".png") }
        func demo(_ id: String, _ name: String, folder: String? = nil, favorite: Bool = false) -> StationProfile {
            StationProfile(id: id, name: name, streamURL: URL(string: "https://example.com/\(id)")!, artworkURL: image(id),
                           folder: folder, isFavorite: favorite)
        }
        let quiet = german ? "Zum Arbeiten" : "For Work", evening = german ? "Abends" : "Evenings"
        folders = [quiet, evening]
        stations = [demo("s1", "Kupferwelle", favorite: true), demo("s2", "Funkelfunk"),
                    demo("s3", german ? "Radio Morgentau" : "Radio Morningdew", favorite: true),
                    demo("s4", german ? "Kaktus & Klavier" : "Cactus & Keys"),
                    demo("s5", german ? "Papiermond" : "Papermoon Radio", favorite: true),
                    demo("s9", german ? "Polarfuchs" : "Arctic Fox FM"), demo("s10", german ? "Tintenfisch Beats" : "Octobeat"),
                    demo("s11", german ? "Wolkenkiosk" : "Cloud Kiosk"), demo("s12", german ? "Zitronen-Lounge" : "Lemon Lounge"),
                    demo("s6", "Station 6", folder: quiet), demo("s7", "Station 7", folder: quiet),
                    demo("s8", "Station 8", folder: evening),
                    // Füllen die Senderliste auf dem iPad.
                    demo("s13", german ? "Nachthimmel" : "Skyglow"), demo("s14", german ? "Zugvogel" : "Wandering Bird", favorite: true),
                    demo("s15", german ? "Vinylgarten" : "Vinyl Garden"), demo("s16", german ? "Gipfelfunk" : "Summit Sounds"),
                    demo("s17", german ? "Taktwerk" : "Tick Tock Beat"), demo("s18", german ? "Kirschblüte" : "Cherry Blossom"),
                    demo("s19", german ? "Knisterfeuer" : "Crackling Fire", favorite: true), demo("s20", german ? "Blaue Stunde" : "Blue Hour"),
                    demo("s21", "Sofa Swing"), demo("s22", german ? "Discokugel" : "Mirrorball"),
                    demo("s23", "Orbit 24"), demo("s24", german ? "Eulennest" : "Owl’s Nest"),
                    demo("s25", german ? "Segelwind" : "Sailwind", favorite: true), demo("s26", german ? "Regenschirm" : "Umbrella Radio"),
                    demo("s27", german ? "Heißluftradio" : "Balloon Radio"), demo("s28", german ? "Walgesang" : "Whale Song"),
                    demo("s29", "Pixelpop"), demo("s30", german ? "Glühwürmchen" : "Firefly Radio"),
                    demo("s31", german ? "Honigwabe" : "Honeycomb")]
        // Zuletzt gespielt: die ersten sechs, der erste zuletzt. Hinzugefügt: der letzte zuletzt.
        for i in stations.indices { stations[i].added = Date(timeIntervalSince1970: 1_790_000_000 + Double(i) * 86_400) }
        for (i, id) in ["s1", "s2", "s3", "s4", "s5", "s6"].enumerated() { lastPlayed[id] = Date(timeIntervalSinceNow: Double(-i) * 3600) }
        station = stations[0]
        (engine, bufferer, player) = Self.makePipeline(for: station, mode: .skip, bufferMinutes: stationBufferMinutes)

        let ads = german ? "Werbung" : "Commercials"
        let songs: [(title: String, artist: String, length: Double)] = german
            ? [("Laternen im Regen", "Jonna Falkenried", 214), ("Zweites Frühstück", "Die Dachbodenband", 187), (ads, "", 96),
               ("Sommer auf Kassette", "Milo Sandkorn", 241), ("Nachtzug nach Irgendwo", "Tilda Wolkenstein", 263),
               ("Papierflieger", "Ostwindquartett", 198), (ads, "", 124), ("Kaffee um drei", "Nele Birnbaum", 226),
               ("Zwischen den Wellen", "Arvid Moosgrün", 252), ("Letzte Straßenbahn", "Die Dachbodenband", 205)]
            : [("Lanterns in the Rain", "Jonna Falkenried", 214), ("Second Breakfast", "The Attic Lights Club", 187), (ads, "", 96),
               ("Summer on Cassette", "Milo Sandkorn", 241), ("Night Train to Somewhere", "Tilda Cloudstone", 263),
               ("Paper Planes at Dawn", "Eastwind Four", 198), (ads, "", 124), ("Coffee at Three", "Nele Pearwood", 226),
               ("Between the Tides", "Arvid Mossgreen", 252), ("Last Tram Home", "The Attic Lights Club", 205)]
        guard let frame = AudioFrame.silent(header: [0xFF, 0xFB, 0x90, 0x64]) else { return }
        for song in songs {
            engine.ingest(title: song.artist.isEmpty ? song.title : "\(song.artist) - \(song.title)")
            engine.ingest(frames: Array(repeating: frame, count: Int(song.length / frame.duration)))
        }
        let times = engine.snapshot().titleEvents.map(\.time)
        engine.addSpeechSegment(start: times[4] + 2, end: times[4] + 31)
        for (i, song) in songs.enumerated() where song.artist.isEmpty {
            engine.addSpeechSegment(start: times[i], end: i + 1 < times.count ? times[i + 1] : times[i] + song.length)
        }
        // Bis in den siebten Song spielen und dabei wirklich überspringen.
        engine.startPlayback(delay: engine.snapshot().liveTime)
        while let now = engine.snapshot().playTime, now < times[5] + 74 { _ = engine.nextFrames(maxBytes: .max, maxPackets: 200) }

        snapshot = engine.snapshot()
        // Passend zur Uhrzeit in der Statusleiste: Gehört wird um 9:41.
        let heard = Calendar.current.date(bySettingHour: 9, minute: 41, second: 20, of: Date()) ?? Date()
        let live = heard.addingTimeInterval(-(times[5] + 74 - snapshot.liveTime))
        recentEvents = engine.drainEvents().map {
            LoggedEvent(date: live.addingTimeInterval($0.event.streamTime - snapshot.liveTime), event: $0.event)
        }.filter { $0.date <= heard }.sorted { $0.date > $1.date }
        for (i, song) in songs.enumerated() where !song.artist.isEmpty {
            let track = RecognizedTrack(title: song.title, artist: song.artist, artworkURL: image("c\(i)"),
                                        appleMusicURL: URL(string: "https://music.apple.com/us/song/demo/\(i + 1)"),
                                        webURL: nil, shazamID: "demo\(i)", duration: song.length)
            recognized[times[i]] = track
            // Für die Bilder: der laufende und der nächste Song. Direkt gesetzt, damit nichts gespeichert wird.
            if UserDefaults.standard.bool(forKey: "demoLikes"), i == 5 || i == 7 {
                favoriteSongs = FavoriteSongs(songs: favoriteSongs.songs + [FavoriteSong(song: SongName(title: song.title, artist: song.artist), track: track, added: Date())])
            }
            sessionState.songPositions.add(ShazamMatch(track: track, offset: 0, skew: 0), window: times[i])
            guard i <= 5 else { continue }
            // Die beiden ältesten liefen auf einem anderen Sender.
            let heardOn = i < 2 ? stations[1] : station
            history.insert(HistoryItem(date: heard.addingTimeInterval(times[i] - times[5] - 74), stationID: heardOn.id,
                                       stationName: heardOn.name, streamTitle: "\(song.artist) - \(song.title)",
                                       eventTime: times[i], track: track, session: i < 2 ? nil : sessionID, duration: i < 5 ? song.length : nil), at: 0)
        }
        let calendar = Calendar.current
        for day in 0..<30 {
            let date = calendar.date(byAdding: .day, value: -day, to: heard) ?? heard
            let hours = [1.6, 2.4, 0.7, 0, 3.1, 2.2, 1.2][day % 7]
            stats.listened(hours * 2400, station: stations[day % 3].name, skipped: hours * 400, at: date)
            stats.listened(hours * 1200, station: stations[4].name, at: date)
        }
        connection = .streaming
        playWhenReady = false
        isPlaying = true
    }
}
#endif

/// Audioausgabe: AirPlay-fähig über AVPlayer (Standard) oder direkt über eine AudioQueue
/// (geringste Verzögerung, aber ohne AirPlay-Auswahl in der App).
@MainActor
final class PlaybackOutput {
    enum Kind: String, CaseIterable, Identifiable {
        case airplay, direct
        var id: String { rawValue }
        var label: LocalizedStringKey {
            switch self {
            case .airplay: "AirPlay-fähig"
            case .direct: "Direkt (geringste Verzögerung)"
            }
        }
    }

    private let engine: TimeShiftEngine
    private let direct: AudioQueuePlayer
    private let av: AVPlayerOutput
    private(set) var active: Kind?
    private var volume: Float = 1

    static var preferredKind: Kind {
        Kind(rawValue: UserDefaults.standard.string(forKey: SettingsKey.audioOutput) ?? "") ?? .airplay
    }

    init(engine: TimeShiftEngine) {
        self.engine = engine
        direct = AudioQueuePlayer { maxBytes, maxPackets in engine.nextFrames(maxBytes: maxBytes, maxPackets: maxPackets) }
        av = AVPlayerOutput { maxBytes, maxPackets in engine.nextFrames(maxBytes: maxBytes, maxPackets: maxPackets) }
        updateFormat()
        #if os(iOS)
        av.server.silence = { [weak engine] in engine?.silenceAtLiveEnd(seconds: $0) ?? [] }
        #endif
        av.onDiscarded = { [weak engine] seconds in engine?.seek(by: -seconds) }
    }

    func start(format: AudioFrameHeader) throws {
        let kind = Self.preferredKind
        if let active, active != kind { stop() }
        switch kind {
        case .direct:
            engine.overlaps = false
            try direct.start(format: format, sample: engine.recentFrames())
        case .airplay: engine.overlaps = try av.start(codec: format.codec, sample: engine.recentFrames())
        }
        active = kind
    }

    func pause() {
        switch active {
        case .direct: direct.pause()
        case .airplay: engine.seek(by: -av.interrupt())
        case nil: break
        }
    }

    func stop() {
        direct.stop()
        av.stop()
        active = nil
    }

    /// Siehe `AVPlayerOutput.unheard`; bei direkter Ausgabe vernachlässigbar.
    var unheard: Double { active == .airplay ? av.unheard : 0 }

    /// Wie weit der Cursor der hörbaren Stelle voraus ist, auch bei direkter Ausgabe (dort geschätzt).
    var ahead: Double { active == .airplay ? av.unheard : 1.5 }

    /// So lange dauert es, bis eine neue Lautstärke zu hören ist.
    var volumeLag: Double { active == .airplay && av.isAirPlay ? av.unheard : 0 }

    /// iPhone und iPad rechnen AAC nur um, wenn eine Einstellung es braucht; gilt ab dem nächsten Ansetzen.
    func updateFormat() {
        let defaults = UserDefaults.standard
        av.server.setMixes(defaults.double(forKey: SettingsKey.cutFade) > 0 || SettingsKey.chosenBufferSound == .sound)
        #if os(iOS)
        av.server.setConvertsAAC(defaults.bool(forKey: SettingsKey.evenVolume) || defaults.double(forKey: SettingsKey.cutFade) > 0)
        #endif
    }

    func checkFailed() -> Bool { active == .airplay && av.checkFailed() }

    /// Verwirft die Ausgabe samt Player; der Cursor steht danach auf dem zuletzt Gehörten.
    func rebuild() {
        direct.stop()
        engine.seek(by: -av.rebuild())
    }

    func setVolume(_ value: Float) {
        let muteChanged = (value == 0) != (volume == 0)
        volume = value
        direct.setVolume(value)
        av.setVolume(value)
        // Bei AirPlay steckt die Lautstärke im Strom und wirkt erst nach dem schon Gepufferten.
        // Stummschalten soll sofort wirken: Gepuffertes verwerfen und neu ansetzen.
        if muteChanged, active == .airplay, av.isAirPlay, av.isPlaying { reposition {} }
    }

    /// Ausgabe kurz anhalten, Cursor auf das tatsächlich Gehörte zurücksetzen, Änderung anwenden, weiter.
    func reposition(_ change: () -> Void) {
        guard active == .airplay else { change(); return }
        engine.seek(by: -av.interrupt())
        change()
        if let mixes = try? av.start(codec: engine.format?.codec ?? .mp3, sample: engine.recentFrames()) { engine.overlaps = mixes }
    }
}
