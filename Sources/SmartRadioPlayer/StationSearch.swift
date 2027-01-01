import SmartRadioCore
import SwiftUI

/// Die Sendersuche hinter „Hinzufügen“, auf iPhone, iPad und Mac dieselbe: sucht beim Tippen und merkt sich die letzten Suchanfragen.
@MainActor
final class StationSearch: ObservableObject {
    /// Der Text im Suchfeld.
    @Published var query = "" {
        didSet { if query != oldValue { searchWhileTyping() } }
    }
    @Published private(set) var results: [RadioBrowserStation] = []
    @Published private(set) var message: String?
    /// Die letzten Suchanfragen, neueste zuerst.
    @Published private(set) var recent: [String] {
        didSet { UserDefaults.standard.set(recent.joined(separator: "\n"), forKey: Self.recentKey) }
    }
    @Published private var running: Task<Void, Never>?
    /// Wonach zuletzt gesucht wurde; dasselbe Wort sucht beim Tippen nicht noch einmal.
    private var searched = ""

    private static let recentKey = "recentSearches"
    /// Beim Tippen sucht die App erst ab zwei Zeichen und nach einer kurzen Pause, nicht mit jedem Buchstaben.
    private static let shortestTyped = 2
    private static let typingPause = Duration.milliseconds(400)

    init() {
        recent = (UserDefaults.standard.string(forKey: Self.recentKey) ?? "").split(separator: "\n").map(String.init)
        #if DEBUG
        if RadioController.isDemo {
            searched = "piano"
            results = RadioController.demoSearchResults
            query = searched
        }
        #endif
    }

    var isRunning: Bool { running != nil }

    /// Eingabetaste oder eine der letzten Suchanfragen: sofort suchen, auch nach einem einzelnen Zeichen.
    func submit(_ term: String? = nil) {
        let term = (term ?? query).trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return }
        search(term)
        query = term
        remember()
    }

    /// Merkt sich die Suche, sobald sie etwas gebracht hat oder abgeschickt wurde, nicht jedes halbe Wort beim Tippen.
    func remember() {
        guard !searched.isEmpty else { return }
        recent = Array(([searched] + recent.filter { $0.caseInsensitiveCompare(searched) != .orderedSame }).prefix(7))
    }

    func clearRecent() { recent = [] }

    func forget(_ term: String) { recent.removeAll { $0 == term } }

    private func searchWhileTyping() {
        let term = query.trimmingCharacters(in: .whitespaces)
        if term == searched { return }
        if term.count < Self.shortestTyped { clear() } else { search(term, after: Self.typingPause) }
    }

    private func search(_ term: String, after pause: Duration = .zero) {
        running?.cancel()
        message = nil
        searched = term
        running = Task {
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            let found = await Result { try await RadioBrowser.search(term) }
            guard !Task.isCancelled else { return }
            running = nil
            switch found {
            case .success(let stations):
                results = stations
                if stations.isEmpty { message = String(localized: "Keine Sender gefunden.") }
            case .failure(let error):
                results = []
                message = String(localized: "Suche fehlgeschlagen: \(error.localizedDescription)")
            }
        }
    }

    /// Suchfeld leer: Auch eine noch laufende Suche zeigt nichts mehr.
    private func clear() {
        running?.cancel()
        running = nil
        searched = ""
        results = []
        message = nil
    }
}

/// Wie in Apple Music: „Zuletzt gesucht“ mit „Löschen“ rechts daneben, darunter die Suchanfragen. Ein Tipp sucht noch einmal.
struct RecentSearchesSection: View {
    @ObservedObject var search: StationSearch

    var body: some View {
        Section {
            ForEach(search.recent, id: \.self) { term in
                Button { search.submit(term) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        Text(term).foregroundStyle(Color.primary).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(term))
                .swipeActions(edge: .trailing) {
                    Button("Löschen", role: .destructive) { search.forget(term) }
                }
            }
        } header: {
            HStack {
                Text("Zuletzt gesucht").font(.title3.bold()).foregroundStyle(Color.primary)
                Spacer()
                Button(action: search.clearRecent) {
                    Text(String(localized: "Suchanfragen löschen", defaultValue: "Löschen")).foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .font(.body)
                .accessibilityLabel(Text("Letzte Suchanfragen löschen"))
            }
            .textCase(nil)
            .padding(.bottom, 4)
        }
    }
}
