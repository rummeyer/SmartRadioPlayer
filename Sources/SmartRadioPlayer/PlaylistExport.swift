import SmartRadioCore
import SwiftUI

/// Fügt die gehörten Songs der Playlist „Meine Radio-Titel“ in Apple Music hinzu, wie Shazam seine eigene führt.
@MainActor
final class PlaylistExport: ObservableObject {
    @Published var showsResult = false
    @Published private(set) var running = false
    @Published private(set) var heading: LocalizedStringKey = ""
    @Published private(set) var result = ""

    private static let memoryKey = "appleMusicPlaylist"
    /// In beiden Sprachen, damit Mac und iPhone dieselbe finden.
    private static let names = ["Meine Radio-Titel", "My Radio Songs"]

    /// Songs mit Apple-Music-Link, in der Reihenfolge, in der sie liefen.
    static func songs(_ history: [HistoryItem]) -> [AppleMusicPlaylist.Heard] {
        history.reversed().compactMap { item in
            item.track?.appleMusicURL.flatMap(AppleMusicPlaylist.songID).map { .init(id: $0, date: item.date) }
        }
    }

    func add(_ history: [HistoryItem]) {
        guard !running else { return }
        running = true
        let defaults = UserDefaults.standard
        let memory = defaults.data(forKey: Self.memoryKey).flatMap { try? JSONDecoder().decode(AppleMusicPlaylist.Memory.self, from: $0) }
        let name = String(localized: "Meine Radio-Titel")
        Task {
            do {
                let outcome = try await AppleMusicPlaylist.add(songs: Self.songs(history),
                                                               names: [name] + Self.names.filter { $0 != name },
                                                               description: String(localized: "Im Radio gehört mit Smart Radio Player"),
                                                               memory: memory)
                if let memory = outcome.memory { defaults.set(try? JSONEncoder().encode(memory), forKey: Self.memoryKey) }
                heading = outcome.added == 0 ? "Keine neuen Songs" : "Songs hinzugefügt"
                result = outcome.added == 0
                    ? String(localized: "Seit dem letzten Mal ist kein neuer Song dazugekommen.")
                    : String(localized: "Neu in deiner Radio-Playlist: \(outcome.added). Es kann einen Moment dauern, bis sie dort erscheinen.")
                if outcome.unavailable > 0 {
                    result += " " + String(localized: "Nicht in deinem Apple Music verfügbar: \(outcome.unavailable).")
                }
                if !outcome.complete {
                    result += " " + String(localized: "Danach hat Apple Music nicht mehr geantwortet. Versuche es später noch einmal, dann kommen die übrigen dazu.")
                }
            } catch {
                heading = "Das hat nicht geklappt"
                result = Self.message(error)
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
        case .noSongs:
            String(localized: "Keiner der Songs ist in deinem Apple Music verfügbar.")
        case .rejected(let status):
            String(localized: "Apple Music hat die Anfrage abgelehnt (Fehler \(status)). Versuche es später noch einmal.")
        case nil:
            error.localizedDescription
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
