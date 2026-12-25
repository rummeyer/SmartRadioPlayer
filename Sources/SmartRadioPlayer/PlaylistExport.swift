import SmartRadioCore
import SwiftUI

/// Fügt die gehörten Songs der Playlist „Meine Radio-Titel“ in Apple Music hinzu, wie Shazam seine eigene führt –
/// so, wie der Verlauf sie gerade zeigt (alle oder nur Lieblingssongs). Nur, was seit dem letzten Mal dazukam
/// (gehört oder zum Lieblingssong geworden).
@MainActor
final class PlaylistExport: ObservableObject {
    @Published var showsResult = false
    @Published private(set) var running = false
    @Published private(set) var heading: LocalizedStringKey = ""
    @Published private(set) var result = ""

    /// Eine Playlist in Apple Music: wo die App sich merkt, welche es ist, und ihre Namen in beiden Sprachen,
    /// damit Mac und iPhone dieselbe finden.
    private struct Target {
        let memoryKey: String
        let name: String
        let names: [String]
        let description: String

        var allNames: [String] { [name] + names.filter { $0 != name } }
        var memory: AppleMusicPlaylist.Memory? {
            UserDefaults.standard.data(forKey: memoryKey).flatMap { try? JSONDecoder().decode(AppleMusicPlaylist.Memory.self, from: $0) }
        }
        func remember(_ memory: AppleMusicPlaylist.Memory) {
            UserDefaults.standard.set(try? JSONEncoder().encode(memory), forKey: memoryKey)
        }
    }

    private static var heard: Target {
        Target(memoryKey: "appleMusicPlaylist", name: String(localized: "Meine Radio-Titel"),
               names: ["Meine Radio-Titel", "My Radio Songs"],
               description: String(localized: "Im Radio gehört mit Smart Radio Player"))
    }

    /// Steht im Verlauf ein Song mit Apple-Music-Link?
    static func hasSongs(_ history: [HistoryItem]) -> Bool { history.contains { canAdd($0.track) } }

    /// `likedAt`: seit wann der Song ein Lieblingssong ist.
    func add(_ history: [HistoryItem], filter: HistoryFilter, likedAt: (HistoryItem) -> Date?) {
        add(history.compactMap { item in
            item.track?.appleMusicURL.flatMap(AppleMusicPlaylist.songID).map { .init(id: $0, date: item.date, liked: likedAt(item)) }
        }, onlyLiked: filter == .liked, to: Self.heard)
    }

    /// Ob sich der Song einzeln hinzufügen lässt.
    static func canAdd(_ track: RecognizedTrack?) -> Bool { track?.appleMusicURL.flatMap(AppleMusicPlaylist.songID) != nil }

    /// Nur diesen einen Song.
    func add(_ track: RecognizedTrack) {
        guard let song = track.appleMusicURL.flatMap(AppleMusicPlaylist.songID) else { return }
        let target = Self.heard
        run(onNoSongs: String(localized: "Der Song ist in deinem Apple Music nicht verfügbar.")) { [self] in
            let outcome = try await AppleMusicPlaylist.add(song: song, names: target.allNames, description: target.description,
                                                           memory: target.memory)
            target.remember(outcome.memory)
            heading = outcome.added ? "Song hinzugefügt" : "Schon in der Playlist"
            result = outcome.added
                ? String(localized: "„\(track.title)“ ist jetzt in „\(target.name)“. Es kann einen Moment dauern, bis er dort erscheint.")
                : String(localized: "„\(track.title)“ steht schon in „\(target.name)“.")
        }
    }

    private func add(_ songs: [AppleMusicPlaylist.Heard], onlyLiked: Bool, to target: Target) {
        run(onNoSongs: String(localized: "Keiner der Songs ist in deinem Apple Music verfügbar.")) { [self] in
            let outcome = try await AppleMusicPlaylist.add(songs: songs, onlyLiked: onlyLiked, names: target.allNames,
                                                           description: target.description, memory: target.memory)
            if let memory = outcome.memory { target.remember(memory) }
            heading = outcome.added == 0 ? "Keine neuen Songs" : "Songs hinzugefügt"
            result = outcome.added == 0
                ? String(localized: "Seit dem letzten Mal ist kein neuer Song dazugekommen.")
                : String(localized: "Neu in „\(target.name)“: \(outcome.added). Es kann einen Moment dauern, bis sie dort erscheinen.")
            if outcome.unavailable > 0 {
                result += " " + String(localized: "Nicht in deinem Apple Music verfügbar: \(outcome.unavailable).")
            }
            if !outcome.complete {
                result += " " + String(localized: "Danach hat Apple Music nicht mehr geantwortet. Versuche es später noch einmal, dann kommen die übrigen dazu.")
            }
        }
    }

    private func run(onNoSongs: String, _ work: @escaping @MainActor () async throws -> Void) {
        guard !running else { return }
        running = true
        Task {
            do { try await work() } catch {
                heading = "Das hat nicht geklappt"
                result = error as? AppleMusicPlaylist.Failure == .noSongs ? onNoSongs : Self.message(error)
            }
            running = false
            showsResult = true
        }
    }

    private static func message(_ error: Error) -> String {
        switch error as? AppleMusicPlaylist.Failure {
        case .notAuthorized:
            String(localized: "Die App darf nicht auf Apple Music zugreifen. Erlaube es in den Systemeinstellungen unter Datenschutz & Sicherheit → Medien & Apple Music.")
        case .noLibrary:
            String(localized: "Dafür brauchst du ein Apple-Music-Abo, und in Apple Music muss die Mediathek synchronisiert werden.")
        case .rejected(let status):
            String(localized: "Apple Music hat die Anfrage abgelehnt (Fehler \(status)). Versuche es später noch einmal.")
        case .noSongs, nil:
            error.localizedDescription
        }
    }
}

/// „Zur Playlist hinzufügen“ im Kontextmenü eines Songs; nur mit Apple Music als Musik-App und wenn es ihn dort gibt.
struct AddToPlaylistItem: View {
    let track: RecognizedTrack?
    let songLink: SongLinkTarget
    let export: PlaylistExport

    var body: some View {
        if songLink == .appleMusic, let track, PlaylistExport.canAdd(track) {
            Button { export.add(track) } label: { Label("Zur Playlist hinzufügen", systemImage: "text.badge.plus") }
                .disabled(export.running)
        }
    }
}

extension View {
    /// Meldung danach; an die ganze Ansicht hängen, nicht an den Knopf.
    func playlistExport(_ export: PlaylistExport) -> some View { modifier(PlaylistExportAlert(export: export)) }
}

private struct PlaylistExportAlert: ViewModifier {
    @ObservedObject var export: PlaylistExport

    func body(content: Content) -> some View {
        content.alert(export.heading, isPresented: $export.showsResult) { Button("OK") {} } message: { Text(export.result) }
    }
}
