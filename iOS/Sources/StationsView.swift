import SmartRadioCore
import SwiftUI

/// Senderliste, bedient wie die Playlists in Apple Music: oben Filter, Neu und Darstellung; nach links wischen löscht.
/// Zeigt alle Sender (Ordner und Startseite) oder nur die Favoriten.
struct StationsView: View {
    @EnvironmentObject private var radio: RadioController
    @State private var showSettings = false
    @State private var newFolderFor: StationProfile?
    @State private var showNewFolder = false
    @State private var folderToDelete: String?
    @State private var folderName = ""
    @Environment(\.dynamicTypeSize) private var typeSize
    private var large: Bool { typeSize.isAccessibilitySize }
    @AppStorage("libraryFilter") private var filter: LibraryFilter = .all
    @AppStorage("stationSort") private var sort: StationSort = .name
    @AppStorage("libraryLayout") private var layout: LibraryLayout = .list
    /// Wechselt zum Reiter „Hinzufügen“.
    var onAdd: () -> Void = {}

    private var isEmpty: Bool { radio.stations.isEmpty && radio.folders.isEmpty }

    var body: some View {
        NavigationStack {
            content
                .overlay {
                    if isEmpty {
                        ContentUnavailableView {
                            Label("Noch keine Sender", systemImage: "radio")
                        } description: {
                            Text("Suche Sender im freien Verzeichnis radio-browser.info oder füge eine Stream-URL von Hand hinzu.")
                        } actions: {
                            Button("Sender hinzufügen", action: onAdd).buttonStyle(.borderedProminent)
                        }
                    } else if filter == .favorites && radio.favoriteStations.isEmpty {
                        ContentUnavailableView("Keine Favoriten", systemImage: "star",
                                               description: Text("Wische einen Sender nach rechts oder tippe im Player auf den Stern."))
                    }
                }
                .navigationTitle("Sender")
                .navigationDestination(for: String.self) { folder in
                    stationList(radio.stations(in: folder)).navigationTitle(folder)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showSettings = true } label: { Image(systemName: "gearshape").accessibilityLabel(Text("Einstellungen")) }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        SteadyView(key: []) { addMenu }
                        if !isEmpty { SteadyView(key: [filter.rawValue]) { filterMenu } }
                        if !isEmpty { SteadyView(key: [layout.rawValue, sort.rawValue]) { viewMenu } }
                    }
                }
                .sheet(isPresented: $showSettings) { SettingsView() }
                .alert("Ordner „\(folderToDelete ?? "")“ löschen?", isPresented: Binding(
                    get: { folderToDelete != nil }, set: { if !$0 { folderToDelete = nil } }), presenting: folderToDelete) { folder in
                    Button("Ordner löschen", role: .destructive) { radio.deleteFolder(folder) }
                    Button("Abbrechen", role: .cancel) {}
                } message: { _ in
                    Text("Alle Sender darin werden mitgelöscht, auch Favoriten.")
                }
                .alert("Neuer Ordner", isPresented: $showNewFolder) {
                    TextField("Name", text: $folderName)
                    Button("Anlegen") {
                        if radio.createFolder(folderName), let station = newFolderFor {
                            radio.move([station.id], to: folderName.trimmingCharacters(in: .whitespaces))
                        }
                        newFolderFor = nil
                    }
                    Button("Abbrechen", role: .cancel) { newFolderFor = nil }
                }
        }
    }

    // MARK: Menüs

    private var filterMenu: some View {
        Menu {
            Toggle(isOn: $filter.chosen(.all)) { Label("Alle Sender", systemImage: "radio") }
            Divider()
            Toggle(isOn: $filter.chosen(.favorites)) { Label("Favoriten", systemImage: "star") }
        } label: {
            FilterIcon(active: filter != .all)
        }
    }

    private var addMenu: some View {
        Menu {
            Button { askForFolder(with: nil) } label: { Label("Neuer Ordner", systemImage: "folder.badge.plus") }
            Button(action: onAdd) { Label("Sender hinzufügen", systemImage: "radio") }
        } label: { Image(systemName: "plus").accessibilityLabel(Text("Hinzufügen")) }
    }

    private var viewMenu: some View {
        Menu {
            Toggle(isOn: $layout.chosen(.grid)) { Label("Kacheln", systemImage: "square.grid.2x2") }
            Toggle(isOn: $layout.chosen(.list)) { Label("Liste", systemImage: "list.bullet") }
            Divider()
            Toggle("Name", isOn: $sort.chosen(.name))
            Toggle("Hinzugefügt am", isOn: $sort.chosen(.added))
            Toggle("Letztes Abspieldatum", isOn: $sort.chosen(.lastPlayed))
        } label: { Image(systemName: "ellipsis").accessibilityLabel(Text("Darstellung")) }
    }

    private func askForFolder(with station: StationProfile?) {
        newFolderFor = station
        folderName = ""
        showNewFolder = true
    }

    // MARK: Inhalt

    @ViewBuilder
    private var content: some View {
        if filter == .favorites {
            stationList(radio.favoriteStations)
        } else {
            let folders = sort.sorted(folders: radio.folders, stations: radio.stations, lastPlayed: radio.lastPlayed)
            let stations = radio.stations(in: nil)
            if layout == .grid {
                grid {
                    ForEach(folders, id: \.self) { folderTile($0) }
                    ForEach(sorted(stations)) { tile($0) }
                }
            } else {
                List {
                    // Ordner zuerst, wie auf dem Mac.
                    if !folders.isEmpty {
                        Section(String(localized: "stations.folders", defaultValue: "Ordner")) { ForEach(folders, id: \.self) { folderRow($0) } }
                    }
                    if !stations.isEmpty {
                        Section("Meine Sender") { ForEach(sorted(stations)) { row($0) } }
                    }
                }
            }
        }
    }

    /// Nur Sender: die Favoriten oder ein Ordner.
    @ViewBuilder
    private func stationList(_ stations: [StationProfile]) -> some View {
        if layout == .grid {
            grid { ForEach(sorted(stations)) { tile($0) } }
        } else {
            List { ForEach(sorted(stations)) { row($0) } }
        }
    }

    private func sorted(_ stations: [StationProfile]) -> [StationProfile] {
        sort.sorted(stations, lastPlayed: radio.lastPlayed)
    }

    private func playsFrom(_ folder: String) -> Bool {
        radio.stations(in: folder).contains { $0.id == radio.station.id }
    }

    // MARK: Liste

    private func folderRow(_ folder: String) -> some View {
        NavigationLink(value: folder) {
            let content = HStack {
                Text(folder).lineLimit(large ? 3 : 1)
                Spacer()
                if playsFrom(folder) && radio.isPlaying { PlayingMark() }
                Text("\(radio.stations(in: folder).count)").foregroundStyle(.secondary)
            }
            // Groß gibt das Ordnersymbol dem Namen den Platz.
            if large { content } else { Label { content } icon: { Image(systemName: "folder") } }
        }
        .listRowBackground(CurrentRowBackground(current: playsFrom(folder)))
        .swipeActions {
            // Ohne `.destructive`: Sonst verschwindet die Zeile schon vor der Rückfrage.
            Button("Ordner löschen") { folderToDelete = folder }.tint(.red)
        }
        .steadyContextMenu([folder]) { folderMenu(folder) }
    }

    private func row(_ station: StationProfile) -> some View {
        stationButton(station) { isCurrent in
            HStack(spacing: 12) {
                Artwork(url: station.artworkURL, size: 44, placeholder: "radio", corner: 8, isLogo: true)
                HStack(spacing: 4) {
                    Text(station.name).fontWeight(isCurrent ? .semibold : .regular).lineLimit(large ? 3 : 1)
                    if station.isFavorite {
                        Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow)
                    }
                }
                Spacer()
                if isCurrent && radio.isPlaying { PlayingMark() } else if radio.isBufferingInBackground(station) { BufferingDot() }
            }
        }
        .listRowBackground(CurrentRowBackground(current: station.id == radio.station.id))
        .swipeActions(edge: .leading) {
            Button { radio.toggleFavorite(station.id) } label: {
                Image(systemName: station.isFavorite ? "star.slash" : "star")
            }
            .tint(.yellow)
        }
        .swipeActions(edge: .trailing) {
            Button("Löschen", role: .destructive) { radio.deleteStation(station.id) }
        }
        .steadyContextMenu([station, radio.folders]) { stationMenu(station) }
    }

    // MARK: Kacheln

    private static let tileSize: CGFloat = 104

    private func grid<Tiles: View>(@ViewBuilder _ tiles: () -> Tiles) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: Self.tileSize), spacing: 12, alignment: .top)], spacing: 18, content: tiles)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
    }

    private func folderTile(_ folder: String) -> some View {
        NavigationLink(value: folder) {
            VStack(spacing: 6) {
                FolderArtwork(stations: radio.stations(in: folder), size: Self.tileSize)
                    .overlay(CurrentTileRing(current: playsFrom(folder)))
                Text(folder).font(.caption).lineLimit(2).multilineTextAlignment(.center)
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(folder))
            .accessibilityValue(stationCount(radio.stations(in: folder).count))
        }
        .buttonStyle(.plain)
        .steadyContextMenu([folder]) { folderMenu(folder) }
    }

    private func tile(_ station: StationProfile) -> some View {
        stationButton(station) { isCurrent in
            VStack(spacing: 6) {
                Artwork(url: station.artworkURL, size: Self.tileSize, placeholder: "radio", isLogo: true)
                    .overlay(CurrentTileRing(current: isCurrent))
                    .overlay(alignment: .topLeading) { if station.isFavorite { FavoriteBadge().padding(5) } }
                HStack(spacing: 4) {
                    if isCurrent && radio.isPlaying { PlayingMark() } else if radio.isBufferingInBackground(station) { BufferingDot() }
                    Text(station.name).fontWeight(isCurrent ? .semibold : .regular).lineLimit(2).multilineTextAlignment(.center)
                }
                .font(.caption)
            }
        }
        .steadyContextMenu([station, radio.folders]) { stationMenu(station) }
    }

    // MARK: Zeile und Kachel

    private func stationButton<Content: View>(_ station: StationProfile, @ViewBuilder label: (_ isCurrent: Bool) -> Content) -> some View {
        let isCurrent = station.id == radio.station.id
        return Button { radio.choose(station) } label: {
            label(isCurrent)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(station.name))
                .accessibilityValue(stationAccessibilityValue(favorite: station.isFavorite, playing: isCurrent && radio.isPlaying,
                                                              buffering: radio.isBufferingInBackground(station)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private func folderMenu(_ folder: String) -> some View {
        Button(role: .destructive) { folderToDelete = folder } label: { Label("Ordner löschen", systemImage: "trash") }
    }

    @ViewBuilder
    private func stationMenu(_ station: StationProfile) -> some View {
        Button { radio.toggleFavorite(station.id) } label: {
            Label(station.isFavorite ? "Aus Favoriten entfernen" : "Als Favorit markieren",
                  systemImage: station.isFavorite ? "star.slash" : "star")
        }
        Menu {
            Button("Startseite") { radio.move([station.id], to: nil) }
            ForEach(radio.folders, id: \.self) { folder in
                Button(folder) { radio.move([station.id], to: folder) }
            }
            Divider()
            Button("Neuer Ordner") { askForFolder(with: station) }
        } label: { Label("Verschieben nach", systemImage: "folder") }
        Button(role: .destructive) { radio.deleteStation(station.id) } label: {
            Label("Löschen", systemImage: "trash")
        }
    }
}

/// Der eingeschaltete Sender ist rot hinterlegt, auch wenn er pausiert ist oder noch puffert – wie auf dem Mac.
private struct CurrentRowBackground: View {
    let current: Bool

    var body: some View {
        Color(.secondarySystemGroupedBackground).overlay(Color.red.opacity(current ? 0.14 : 0))
    }
}

/// Dasselbe bei den Kacheln: roter Rand, wie auf Mac und iPad.
private struct CurrentTileRing: View {
    let current: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.red.opacity(current ? 0.8 : 0), lineWidth: 2)
    }
}

private struct PlayingMark: View {
    var body: some View {
        Image(systemName: "waveform").foregroundStyle(.red).symbolEffect(.variableColor.iterative)
    }
}

/// Neue Sender über radio-browser.info oder von Hand.
struct SearchStationsView: View {
    @EnvironmentObject private var radio: RadioController
    @State private var query = ""
    @State private var results: [RadioBrowserStation] = []
    @State private var search: Task<Void, Never>?
    @State private var error: String?
    @State private var showManual = false

    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(.secondary) }
                ForEach(results) { result in
                    HStack(spacing: 12) {
                        Artwork(url: result.artworkURL, size: 40, placeholder: "radio", corner: 8, isLogo: true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(result.name).lineLimit(1)
                            Text(result.details).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if result.isContained(in: radio.stations) {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        } else if result.isSupported {
                            Button {
                                if let profile = result.makeProfile(folder: nil) { radio.addStation(profile) }
                            } label: { Image(systemName: "plus.circle.fill").font(.title2) }
                            .buttonStyle(.plain)
                            .foregroundStyle(.tint)
                        } else {
                            Text("nicht unterstützt").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .overlay {
                if search != nil { ProgressView() }
                else if results.isEmpty && error == nil {
                    ContentUnavailableView("Sender suchen", systemImage: "magnifyingglass",
                                           description: Text("Durchsucht radio-browser.info, das freie Senderverzeichnis."))
                }
            }
            .navigationTitle("Hinzufügen")
            .searchable(text: $query, prompt: Text("Sender suchen"))
            .onSubmit(of: .search, startSearch)
            .onChange(of: query) { if query.isEmpty { clear() } }
            #if DEBUG
            .onAppear { if RadioController.isDemo { query = "piano"; results = RadioController.demoSearchResults } }
            #endif
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showManual = true } label: { Image(systemName: "plus").accessibilityLabel(Text("Manuell hinzufügen")) }
                }
            }
            .sheet(isPresented: $showManual) { ManualAddView() }
        }
    }

    private func startSearch() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        search?.cancel()
        error = nil
        search = Task {
            let found = await Result { try await RadioBrowser.search(q) }
            guard !Task.isCancelled else { return }
            search = nil
            switch found {
            case .success(let stations):
                results = stations
                if stations.isEmpty { error = String(localized: "Keine Treffer") }
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }

    /// Nach dem X im Suchfeld: Auch eine noch laufende Suche zeigt nichts mehr.
    private func clear() {
        search?.cancel()
        search = nil
        results = []
        error = nil
    }
}

private struct ManualAddView: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    @State private var artwork = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                TextField("Stream-URL", text: $url)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Cover-URL (optional)", text: $artwork)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            .navigationTitle("Manuell hinzufügen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Hinzufügen") {
                        if let stream = URL(string: url.trimmingCharacters(in: .whitespaces)) {
                            radio.addStation(StationProfile(
                                id: "custom-\(UUID().uuidString)",
                                name: name.trimmingCharacters(in: .whitespaces),
                                streamURL: stream,
                                artworkURL: URL(string: artwork.trimmingCharacters(in: .whitespaces))))
                        }
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || URL(string: url) == nil)
                }
            }
        }
    }
}
