import Foundation

/// Ein Song mit Titel und Interpret, wie ihn Shazam oder der Sender nennt.
public struct SongName: Codable, Hashable, Sendable {
    public var title: String
    public var artist: String?
    public var shazamID: String?

    public init(title: String, artist: String?, shazamID: String? = nil) {
        self.title = title
        self.artist = artist
        self.shazamID = shazamID
    }

    public init(_ track: RecognizedTrack) { self.init(title: track.title, artist: track.artist, shazamID: track.shazamID) }

    public init(streamTitle: String) {
        let parts = splitStreamTitle(streamTitle)
        self.init(title: parts.main, artist: parts.secondary)
    }

    /// Ohne Zusätze in Klammern, Groß-/Kleinschreibung, Akzente und Satzzeichen.
    /// Gemerkt: Der Vergleich eines langen Verlaufs mit vielen Lieblingssongs fragt zehntausendfach nach denselben.
    static func key(_ text: String) -> String {
        if let known = keys.object(forKey: text as NSString) { return known as String }
        let key = makeKey(text)
        keys.setObject(key as NSString, forKey: text as NSString)
        return key
    }

    nonisolated(unsafe) private static let keys: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 10_000
        return cache
    }()

    private static func makeKey(_ text: String) -> String {
        func plain(_ s: String) -> String {
            String(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
                .unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(Character.init))
        }
        let core = plain(text.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression))
        if !core.isEmpty { return core }
        // „÷“, „???“ oder kaputte Umlaute: dann eben so, wie es dasteht.
        let whole = plain(text)
        return !whole.isEmpty ? whole : text.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// Derselbe Song, auch wenn der Interpret einmal mit und einmal ohne Gäste genannt ist.
    public func isSameSong(as other: SongName) -> Bool {
        if self == other { return true }
        if let a = shazamID, let b = other.shazamID, a == b { return true }
        let title = Self.key(title)
        guard !title.isEmpty, title == Self.key(other.title) else { return false }
        let (a, b) = (Self.key(artist ?? ""), Self.key(other.artist ?? ""))
        if a.isEmpty || b.isEmpty { return a == b }
        return a.contains(b) || b.contains(a)
    }
}

/// Songs, die nie wieder laufen sollen: von Hand gewählt oder gelernt, weil sie immer wieder weggedrückt wurden.
public struct SkipList: Equatable, Sendable {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public var song: SongName
        /// Von Hand auf „Gefällt mir nicht“ gesetzt.
        public var marked = false
        /// So oft weggedrückt.
        public var skips = 0
        /// Für Länge und Links in der Liste, sofern Shazam den Song erkannt hat; nur, solange er unbeliebt ist.
        public internal(set) var track: RecognizedTrack?
        /// Letzte Änderung auf irgendeinem Gerät, in Millisekunden seit 1970; 0: aus der Zeit vor dem Abgleich.
        var changed = 0
        public var id: SongName { song }
        public var isBlocked: Bool { marked || skips >= SkipList.limit }

        init(song: SongName) { self.song = song }

        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            song = try values.decode(SongName.self, forKey: .song)
            marked = try values.decode(Bool.self, forKey: .marked)
            skips = try values.decode(Int.self, forKey: .skips)
            changed = try values.decodeIfPresent(Int.self, forKey: .changed) ?? 0
            track = try values.decodeIfPresent(RecognizedTrack.self, forKey: .track)
        }
    }

    /// So oft muss ein Song weggedrückt werden, bis er als unbeliebt gilt.
    public static let limit = 3
    private static let maximum = 1000

    /// Neueste zuerst. Ein zurückgeholter Song bleibt als leerer Eintrag stehen: Nur so erfahren es die anderen Geräte.
    public internal(set) var entries: [Entry]

    public init(entries: [Entry] = []) { self.entries = entries }

    public var blocked: [Entry] { entries.filter(\.isBlocked) }

    public func blocks(_ song: SongName) -> Bool { entries.contains { $0.isBlocked && $0.song.isSameSong(as: song) } }

    public mutating func mark(_ song: SongName, track: RecognizedTrack? = nil, now: Date = Date()) {
        change(song, now: now) {
            $0.marked = true
            $0.track = track.map(Self.slim) ?? $0.track
        }
    }

    public mutating func skipped(_ song: SongName, track: RecognizedTrack? = nil, now: Date = Date()) {
        change(song, now: now) {
            $0.skips += 1
            $0.track = track.map(Self.slim) ?? $0.track
        }
    }

    /// Trägt Länge und Links nach, bei Songs aus der Zeit, als die Liste nur die Namen kannte. Ergebnis: ob etwas dazukam.
    /// `changed` bleibt: Das hat niemand gewählt.
    public mutating func learn(_ track: RecognizedTrack) -> Bool {
        let name = SongName(track)
        guard let i = entries.firstIndex(where: { $0.isBlocked && $0.track == nil && $0.song.isSameSong(as: name) }) else { return false }
        entries[i].track = Self.slim(track)
        return true
    }

    /// Ohne das, was die Liste nicht zeigt: In der iCloud ist wenig Platz.
    private static func slim(_ track: RecognizedTrack) -> RecognizedTrack {
        var track = track
        track.artworkURL = nil
        track.album = nil
        return track
    }

    public mutating func forget(_ song: SongName, now: Date = Date()) {
        change(song, now: now, addsNew: false) {
            $0.marked = false
            $0.skips = 0
        }
    }

    private mutating func change(_ song: SongName, now: Date, addsNew: Bool = true, _ edit: (inout Entry) -> Void) {
        let same = entries.map { $0.song.isSameSong(as: song) }
        let known = zip(entries, same).filter(\.1).map(\.0)
        guard addsNew || !known.isEmpty else { return }
        var entry = known.dropFirst().reduce(known.first ?? Entry(song: song)) { Self.newer($0, $1) }
        edit(&entry)
        if !entry.isBlocked { entry.track = nil }
        // Immer später als bisher: Sonst gewänne beim Abgleich der alte Stand eines Geräts, dessen Uhr vorgeht.
        entry.changed = max(Int(now.timeIntervalSince1970 * 1000), entry.changed + 1)
        entries = [entry] + zip(entries, same).filter { !$0.1 }.map(\.0)
        limitSize()
    }

    /// Voll: zuerst das älteste nur gelegentlich Weggedrückte oder Zurückgeholte.
    private mutating func limitSize() {
        while entries.count > Self.maximum { entries.remove(at: entries.lastIndex { !$0.isBlocked } ?? entries.count - 1) }
    }

    /// Beide Listen zusammen. Je Song gilt der neuere Stand, so geht nichts verloren, was auf zwei Geräten zugleich geschah.
    public func merged(with other: SkipList) -> SkipList {
        if self == other { return self }
        var all: [Entry] = []
        // Jeden mit jedem zu vergleichen dauerte bei vollen Listen viele Sekunden.
        var byTitle: [String: [Int]] = [:], byID: [String: Int] = [:]
        for entry in entries + other.entries {
            let title = SongName.key(entry.song.title)
            if let i = entry.song.shazamID.flatMap({ byID[$0] }) ?? byTitle[title]?.first(where: { all[$0].song.isSameSong(as: entry.song) }) {
                all[i] = Self.newer(all[i], entry)
                if let id = entry.song.shazamID { byID[id] = i }
            } else {
                byTitle[title, default: []].append(all.count)
                if let id = entry.song.shazamID { byID[id] = all.count }
                all.append(entry)
            }
        }
        // Auf jedem Gerät dieselbe Folge, sonst schrieben sie sich abwechselnd in die iCloud.
        var result = SkipList(entries: all.sorted { ($0.changed, $1.song.sortKey) > ($1.changed, $0.song.sortKey) })
        result.limitSize()
        return result
    }

    /// Gleich alt, also meist beide aus der Zeit vor dem Abgleich: Was auf einem der Geräte galt, gilt weiter.
    private static func newer(_ a: Entry, _ b: Entry) -> Entry {
        var entry: Entry
        if a.changed != b.changed {
            entry = a.changed > b.changed ? a : b
        } else {
            entry = a.song.sortKey <= b.song.sortKey ? a : b
            entry.marked = a.marked || b.marked
            entry.skips = max(a.skips, b.skips)
            // Haben beide Geräte sie selbst nachgetragen: auf beiden dieselbe Wahl, wie bei der Folge in `merged`.
            entry.track = [a.track, b.track].compactMap { $0 }.min { String(describing: $0) < String(describing: $1) }
        }
        // Ältere Versionen der App lassen sie beim Ändern weg.
        entry.track = entry.isBlocked ? entry.track ?? a.track ?? b.track : nil
        return entry
    }
}

private extension SongName {
    var sortKey: String { [title, artist ?? "", shazamID ?? ""].joined(separator: "\n") }
}

/// Gleicht die unbeliebten Songs über den iCloud-Key-Value-Store ab. Anders als bei Sendern und Lieblingssongs gewinnt nicht
/// die neuere Liste, sondern je Song der neuere Stand.
@MainActor
public final class SkipListSync {
    private static let cloudKey = "skipList"

    private let store: CloudStore
    private let local: () -> SkipList
    private let onRemoteChange: (SkipList) -> Void
    private var observer: CloudObserver?

    /// `local` liefert die aktuelle Liste des Geräts; `onRemoteChange` bekommt eine, die es übernehmen soll.
    public convenience init(local: @escaping () -> SkipList, onRemoteChange: @escaping (SkipList) -> Void) {
        self.init(store: NSUbiquitousKeyValueStore.default, local: local, onRemoteChange: onRemoteChange)
    }

    init(store: CloudStore, local: @escaping () -> SkipList, onRemoteChange: @escaping (SkipList) -> Void) {
        self.store = store
        self.local = local
        self.onRemoteChange = onRemoteChange
        observer = CloudObserver(store) { [weak self] _ in self?.reconcile() }
    }

    public func start() {
        reconcile()
        store.synchronize()
    }

    /// Auch nach jeder lokalen Änderung aufrufen.
    public func reconcile() {
        let mine = local()
        let data = store.data(forKey: Self.cloudKey)
        let cloud = data.flatMap { CloudJSON.decode([SkipList.Entry].self, from: $0) }.map { SkipList(entries: $0) }
        // Von einer neueren Version geschrieben: nicht überschreiben.
        if data != nil, cloud == nil { return }
        let merged = mine.merged(with: cloud ?? SkipList())
        if merged != mine { onRemoteChange(merged) }
        if merged != cloud ?? SkipList(), let data = CloudJSON.encode(merged.entries) { store.set(data, forKey: Self.cloudKey) }
    }
}

/// Bereich eines Songs im Puffer, der übersprungen wird.
public struct BlockedSong: Equatable, Sendable {
    public let start: Double
    public let end: Double
    public let title: String

    public init(start: Double, end: Double, title: String) {
        self.start = start
        self.end = end
        self.title = title
    }

    /// Songs, deren Ende schon im Puffer liegt. `isBlocked` bekommt die Stelle des Titels.
    public static func find(in events: [TitleInfo], where isBlocked: (TitleInfo) -> Bool) -> [BlockedSong] {
        zip(events, events.dropFirst()).compactMap { event, next in
            !event.isAd && isBlocked(event) ? BlockedSong(start: event.time, end: next.time, title: event.title) : nil
        }
    }
}
