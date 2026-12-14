import Foundation

/// Senderspezifische Einstellungen inkl. Regeln für die Werbeerkennung.
/// Die Senderliste liegt in ~/Library/Application Support/SmartRadioPlayer/stations.json
/// und kann dort ohne Neubau angepasst oder erweitert werden.
public struct StationProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var streamURL: URL
    public var artworkURL: URL?
    /// Ordnername in der Senderliste; `nil` = oberste Ebene.
    public var folder: String?
    /// Als Favorit markiert (Stern).
    public var isFavorite: Bool
    /// Reguläre Ausdrücke: passt der StreamTitle, gilt der Abschnitt als Werbung.
    public var adTitlePatterns: [String]
    /// Titel == `icy-name` des Streams gilt als Werbung (bei streamABC/Klassik Radio steht während
    /// Pre-Roll und Spots der Sendername im Titel).
    public var icyNameIsAd: Bool
    public var emptyTitleIsAd: Bool
    /// Kürzere Abschnitte werden verworfen (z. B. kurze Senderkennungen).
    public var minAdDuration: Double
    /// Längere offene Abschnitte gelten als Fehlklassifikation und werden verworfen.
    public var maxAdDuration: Double
    /// Metadaten laufen dem Ton nicht exakt synchron – Abschnitte etwas großzügiger schneiden.
    public var startPadding: Double
    public var endPadding: Double
    /// Mindestabstand des Sprungziels zum Live-Ende.
    public var safetyMargin: Double
    /// Puffergröße in Sekunden (Standard 2 h + 5 min Reserve, ≈ 180 MB RAM bei 192 kbit/s).
    public var bufferCapacity: Double

    enum CodingKeys: String, CodingKey {
        case id, name, streamURL, artworkURL, folder, isFavorite, adTitlePatterns, icyNameIsAd, emptyTitleIsAd
        case minAdDuration, maxAdDuration, startPadding, endPadding, safetyMargin, bufferCapacity
    }

    public init(id: String, name: String, streamURL: URL, artworkURL: URL? = nil, folder: String? = nil,
                isFavorite: Bool = false,
                adTitlePatterns: [String] = ["(?i)\\bwerbung\\b"],
                icyNameIsAd: Bool = true, emptyTitleIsAd: Bool = false, minAdDuration: Double = 5,
                maxAdDuration: Double = 480, startPadding: Double = 0.5, endPadding: Double = 0.5,
                safetyMargin: Double = 1.5, bufferCapacity: Double = 7500) {
        self.id = id
        self.name = name
        self.streamURL = streamURL
        self.artworkURL = artworkURL
        self.folder = folder
        self.isFavorite = isFavorite
        self.adTitlePatterns = adTitlePatterns
        self.icyNameIsAd = icyNameIsAd
        self.emptyTitleIsAd = emptyTitleIsAd
        self.minAdDuration = minAdDuration
        self.maxAdDuration = maxAdDuration
        self.startPadding = startPadding
        self.endPadding = endPadding
        self.safetyMargin = safetyMargin
        self.bufferCapacity = bufferCapacity
    }

    /// Fehlende Felder bekommen Standardwerte – so bleiben ältere JSON-Dateien lesbar.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = StationProfile(id: "", name: "", streamURL: URL(string: "about:blank")!, adTitlePatterns: [])
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        streamURL = try c.decode(URL.self, forKey: .streamURL)
        artworkURL = try c.decodeIfPresent(URL.self, forKey: .artworkURL)
        folder = try c.decodeIfPresent(String.self, forKey: .folder)
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        adTitlePatterns = try c.decodeIfPresent([String].self, forKey: .adTitlePatterns) ?? []
        icyNameIsAd = try c.decodeIfPresent(Bool.self, forKey: .icyNameIsAd) ?? d.icyNameIsAd
        emptyTitleIsAd = try c.decodeIfPresent(Bool.self, forKey: .emptyTitleIsAd) ?? d.emptyTitleIsAd
        minAdDuration = try c.decodeIfPresent(Double.self, forKey: .minAdDuration) ?? d.minAdDuration
        maxAdDuration = try c.decodeIfPresent(Double.self, forKey: .maxAdDuration) ?? d.maxAdDuration
        startPadding = try c.decodeIfPresent(Double.self, forKey: .startPadding) ?? d.startPadding
        endPadding = try c.decodeIfPresent(Double.self, forKey: .endPadding) ?? d.endPadding
        safetyMargin = try c.decodeIfPresent(Double.self, forKey: .safetyMargin) ?? d.safetyMargin
        bufferCapacity = try c.decodeIfPresent(Double.self, forKey: .bufferCapacity) ?? d.bufferCapacity
    }

    // MARK: Sender (übernommen aus Eter)

    private static let klassikLogo = URL(string: "https://cdn-radiotime-logos.tunein.com/s25028q.png")

    /// Klassik Radio national (MP3 192 kbit/s, streamABC). Musiktitel kommen als „Komponist - Werk“.
    public static let klassikRadio = StationProfile(
        id: "klassikradio-live",
        name: "Klassik Radio - Live",
        streamURL: URL(string: "https://stream.klassikradio.de/live/mp3-192/www.klassikradio.de/")!,
        artworkURL: klassikLogo,
        adTitlePatterns: ["^Klassik Radio - Deutschland national$", "(?i)\\bwerbung\\b"]
    )

    public static let klassikRadioMovie = StationProfile(
        id: "klassikradio-movie",
        name: "Klassik Radio - Movie",
        streamURL: URL(string: "https://live.streams.klassikradio.de/klassikradio-movie/stream/mp3")!,
        artworkURL: klassikLogo,
        adTitlePatterns: ["^Klassik Radio Movie national$", "(?i)\\bwerbung\\b"]
    )

    public static let klassikRadioGames = StationProfile(
        id: "klassikradio-games",
        name: "Klassik Radio - Games",
        streamURL: URL(string: "https://stream.klassikradio.de/games/mp3-192/www.klassikradio.de/")!,
        artworkURL: klassikLogo,
        adTitlePatterns: ["^Games Music$", "(?i)\\bwerbung\\b"]
    )

    /// Weitere frei abrufbare Themenkanäle von Klassik Radio (Slug, Anzeigename, Ordner), geprüft am 14.12.2026.
    public static let klassikRadioChannels: [(slug: String, name: String, folder: String)] = [
        ("mozart", "Best of Mozart", "Komponisten"), ("beethoven", "Best of Beethoven", "Komponisten"),
        ("purebach", "Best of Bach", "Komponisten"), ("barock", "Best of Barock", "Komponisten"),
        ("opera", "Best of Oper", "Komponisten"), ("chor", "Best of Chormusik", "Komponisten"),
        ("piano", "Piano", "Klavier & Neue Klassik"), ("pianonewclassics", "Piano Atmospheres", "Klavier & Neue Klassik"),
        ("newclassics", "New Classics", "Klavier & Neue Klassik"),
        ("dreams", "Klassik Dreams", "Stimmung"), ("romantik", "Romantischer Abend", "Stimmung"),
        ("klassikammorgen", "Klassik am Morgen", "Stimmung"), ("feelgoodklassik", "Gute Laune Klassik", "Stimmung"),
        ("klassikzumkochen", "Klassik zum Kochen", "Stimmung"), ("weinabend", "Weinabend", "Stimmung"),
        ("healing", "Healing Spirits", "Entspannung & Lounge"), ("relax", "Easy Relax", "Entspannung & Lounge"),
        ("lounge", "Lounge", "Entspannung & Lounge"), ("lounge-beat", "Easy Work Lounge", "Entspannung & Lounge"),
        ("friendshome", "Friends at Home", "Entspannung & Lounge"),
        ("filmklassiker", "Filmklassiker", "Film & Bühne"), ("musical", "Best of Musical", "Film & Bühne"),
        ("rockclassic", "Rock meets Classic", "Rock, Jazz & mehr"), ("klassikrock", "Rock Classics", "Rock, Jazz & mehr"),
        ("smooth", "Smooth Jazz", "Rock, Jazz & mehr"), ("dinnerjazz", "Dinner Jazz", "Rock, Jazz & mehr"),
        ("brazil", "Brazil", "Rock, Jazz & mehr"), ("tillbroenner", "Till Brönner Show", "Rock, Jazz & mehr"),
        ("christmas", "Christmas", "Rock, Jazz & mehr"),
    ]

    public static let defaultFolders = ["Komponisten", "Klavier & Neue Klassik", "Stimmung",
                                        "Entspannung & Lounge", "Film & Bühne", "Rock, Jazz & mehr"]

    public static func klassikRadioChannel(slug: String, name: String, folder: String? = nil) -> StationProfile {
        StationProfile(
            id: "klassikradio-\(slug)",
            name: "Klassik Radio - \(name)",
            streamURL: URL(string: "https://stream.klassikradio.de/\(slug)/mp3-192/www.klassikradio.de/")!,
            artworkURL: klassikLogo,
            folder: folder
        )
    }

    public static let defaultStations = [klassikRadio, klassikRadioMovie, klassikRadioGames]
        + klassikRadioChannels.map { klassikRadioChannel(slug: $0.slug, name: $0.name, folder: $0.folder) }
}

extension StationProfile {
    public static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SmartRadioPlayer")
    }

    public static var stationsFileURL: URL {
        supportDirectory.appendingPathComponent("stations.json")
    }

    public static var foldersFileURL: URL {
        supportDirectory.appendingPathComponent("folders.json")
    }

    /// Platzhalter, solange (z. B. in der iPhone-App) noch kein Sender angelegt ist.
    public static let none = StationProfile(id: "", name: "Smart Radio", streamURL: URL(string: "about:blank")!)

    /// Lädt Sender und Ordner. Beim ersten Start mit Ordnern werden bekannte Klassik-Radio-Kanäle
    /// einmalig in ihre Bereichsordner einsortiert. Ohne `seedDefaults` beginnt die Bibliothek leer.
    public static func loadLibrary(seedDefaults: Bool = true) -> (stations: [StationProfile], folders: [String]) {
        var stations = seedDefaults ? defaultStations : []
        if let data = try? Data(contentsOf: stationsFileURL),
           let decoded = try? JSONDecoder().decode([StationProfile].self, from: data),
           !decoded.isEmpty || !seedDefaults {
            stations = decoded
        }
        if let data = try? Data(contentsOf: foldersFileURL),
           let folders = try? JSONDecoder().decode([String].self, from: data) {
            return (stations, folders)
        }
        guard seedDefaults else { return (stations, []) }
        let migrated = applyDefaultFolders(to: stations)
        saveLibrary(stations: migrated.stations, folders: migrated.folders)
        return migrated
    }

    /// Einmalige Erst-Einsortierung: Kanäle aus `klassikRadioChannels` ohne Ordner kommen in ihren Bereich.
    public static func applyDefaultFolders(to stations: [StationProfile]) -> (stations: [StationProfile], folders: [String]) {
        let folderByID = Dictionary(uniqueKeysWithValues: klassikRadioChannels.map { ("klassikradio-\($0.slug)", $0.folder) })
        let updated = stations.map { station -> StationProfile in
            guard station.folder == nil, let folder = folderByID[station.id] else { return station }
            var s = station
            s.folder = folder
            return s
        }
        var folders = defaultFolders.filter { f in updated.contains { $0.folder == f } }
        for f in updated.compactMap(\.folder) where !folders.contains(f) { folders.append(f) }
        return (updated, folders)
    }

    public static func saveLibrary(stations: [StationProfile], folders: [String]) {
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try? encoder.encode(stations).write(to: stationsFileURL, options: .atomic)
        try? encoder.encode(folders).write(to: foldersFileURL, options: .atomic)
    }
}
