import SmartRadioCore
import SwiftUI

/// Fügt die gehörten Songs der Playlist „Meine Radio-Titel“ in Apple Music hinzu, wie Shazam seine eigene führt –
/// so, wie der Verlauf sie gerade zeigt (alle oder nur Lieblingssongs). Nur, was noch nicht dazukam.
@MainActor
final class PlaylistExport: ObservableObject {
    /// Eine für die ganze App: Wer den Verlauf verlässt, bekommt die Meldung beim Zurückkommen, und es läuft nie doppelt.
    static let shared = PlaylistExport()

    @Published var showsResult = false
    @Published private(set) var running = false
    @Published private(set) var heading: LocalizedStringKey = ""
    @Published private(set) var result = ""

    /// Was die App vor dem Hinzufügen fragt: bei vielen Songs immer, denn der Eintrag im Menü ist schnell versehentlich
    /// getippt; bei einem einzelnen nur, wenn er schon in der Playlist steht.
    enum Question {
        case all(AppleMusicPlaylist.Plan?, count: Int)
        case again(RecognizedTrack)
    }
    @Published var question: Question?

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

    func add(_ history: [HistoryItem]) {
        add(history.compactMap { item in
            item.track?.appleMusicURL.flatMap(AppleMusicPlaylist.songID).map { .init(id: $0, date: item.date) }
        }, to: Self.heard)
    }

    /// Ob sich der Song einzeln hinzufügen lässt.
    static func canAdd(_ track: RecognizedTrack?) -> Bool { track?.appleMusicURL.flatMap(AppleMusicPlaylist.songID) != nil }

    /// Nur diesen einen Song. `again`: auch, wenn er schon darin steht.
    func add(_ track: RecognizedTrack, again: Bool = false) {
        guard let song = track.appleMusicURL.flatMap(AppleMusicPlaylist.songID) else { return }
        // Beispieldaten: nur die Frage zeigen, nichts in die echte Mediathek legen.
        if RadioController.isDemo { return question = again ? nil : .again(track) }
        let target = Self.heard
        run(onNoSongs: String(localized: "Der Song ist in deinem Apple Music nicht verfügbar.")) { [self] in
            let outcome = try await AppleMusicPlaylist.add(song: song, again: again, names: target.allNames, description: target.description,
                                                           memory: target.memory)
            target.remember(outcome.memory)
            guard outcome.added else {
                question = .again(track)
                return false
            }
            heading = "Song hinzugefügt"
            result = String(localized: "„\(track.title)“ ist jetzt in „\(target.name)“. Es kann einen Moment dauern, bis er dort erscheint.")
            return true
        }
    }

    /// Sieht nach, was neu ist, und fragt dann.
    private func add(_ songs: [AppleMusicPlaylist.Heard], to target: Target) {
        if RadioController.isDemo { return question = .all(nil, count: Set(songs.map(\.id)).count) }
        run(onNoSongs: Self.noSongs) { [self] in
            let plan = try await AppleMusicPlaylist.plan(songs: songs, names: target.allNames, description: target.description,
                                                         memory: target.memory)
            guard plan.count == 0 else {
                question = .all(plan, count: plan.count)
                return false
            }
            try await finish(plan, in: target)
            return true
        }
    }

    /// Antwort „Hinzufügen“.
    func add(_ plan: AppleMusicPlaylist.Plan?) {
        guard let plan else { return }
        run(onNoSongs: Self.noSongs) { [self] in
            try await finish(plan, in: Self.heard)
            return true
        }
    }

    private static var noSongs: String { String(localized: "Keiner der Songs ist in deinem Apple Music verfügbar.") }

    private func finish(_ plan: AppleMusicPlaylist.Plan, in target: Target) async throws {
        let outcome = try await AppleMusicPlaylist.add(plan)
        if let memory = outcome.memory { target.remember(memory) }
        heading = outcome.added == 0 ? "Keine neuen Songs" : "Songs hinzugefügt"
        result = outcome.added == 0
            ? String(localized: "Alle erkannten Songs sind schon dazugekommen. Songs ohne Shazam-Treffer lassen sich nicht hinzufügen.")
            : String(localized: "Neu in „\(target.name)“: \(outcome.added). Es kann einen Moment dauern, bis sie dort erscheinen.")
        if outcome.unavailable > 0 {
            result += " " + String(localized: "Nicht in deinem Apple Music verfügbar: \(outcome.unavailable).")
        }
        if !outcome.complete {
            result += " " + String(localized: "Danach hat Apple Music nicht mehr geantwortet. Versuche es später noch einmal, dann kommen die übrigen dazu.")
        }
    }

    /// `work` liefert, ob es danach etwas zu melden gibt; sonst steht schon eine Frage da.
    private func run(onNoSongs: String, _ work: @escaping @MainActor () async throws -> Bool) {
        guard !running else { return }
        running = true
        Task {
            var hasResult = true
            do { hasResult = try await work() } catch {
                // Kommt der Fehler sofort, verschwindet die Frage davor noch: Solange zeigt das System keine Meldung.
                try? await Task.sleep(for: .milliseconds(600))
                heading = "Das hat nicht geklappt"
                result = error as? AppleMusicPlaylist.Failure == .noSongs ? onNoSongs : Self.message(error)
            }
            running = false
            if hasResult { showsResult = true }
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
        let question = export.question
        content.alert(heading(question), isPresented: Binding(get: { export.question != nil }, set: { if !$0 { export.question = nil } })) {
            switch question {
            case .all(let plan, _):
                Button("Abbrechen", role: .cancel) {}
                Button("Hinzufügen") { export.add(plan) }.keyboardShortcut(.defaultAction)
            case .again(let track):
                Button("Erneut hinzufügen") { export.add(track, again: true) }
                Button("Überspringen", role: .cancel) {}.keyboardShortcut(.defaultAction)
            case nil: EmptyView()
            }
        } message: {
            if case .all = question {
                Text("In die Playlist „\(String(localized: "Meine Radio-Titel"))“ in Apple Music. Was schon darin ist, wird übersprungen.")
            }
        }
        .alert(export.heading, isPresented: $export.showsResult) { Button("OK") {} } message: { Text(export.result) }
    }

    private func heading(_ question: PlaylistExport.Question?) -> LocalizedStringKey {
        switch question {
        case .all(_, 1): "Einen Song hinzufügen?"
        case .all(_, let count): "\(count) Songs hinzufügen?"
        case .again: "Der Song ist schon in deiner Playlist."
        case nil: ""
        }
    }
}
