import SmartRadioCore
import SwiftUI

/// Wie der Filter der Mac-App: alle Sender (Startseite und Ordner) oder nur die Favoriten.
enum StationFilter: String {
    case all, favorites
}

/// Sender: Umschalter Alle/Favoriten, darunter Sender auf der Startseite und Ordner bzw. nur Favoriten.
struct StationsView: View {
    @EnvironmentObject private var radio: RadioController
    @State private var showSettings = false
    @State private var editMode = EditMode.inactive
    @State private var newFolderFor: StationProfile?
    @State private var showNewFolder = false
    @State private var folderToDelete: String?
    @State private var folderName = ""
    @Environment(\.dynamicTypeSize) private var typeSize
    private var large: Bool { typeSize.isAccessibilitySize }
    @AppStorage("libraryFilter") private var filter: StationFilter = .all
    /// Wechselt zum Reiter „Hinzufügen“.
    var onAdd: () -> Void = {}

    var body: some View {
        NavigationStack {
            List {
                if !radio.stations.isEmpty {
                    Picker("Anzeigen", selection: $filter) {
                        Text("Alle").tag(StationFilter.all)
                        Text("Favoriten").tag(StationFilter.favorites)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                if filter == .favorites {
                    ForEach(radio.favoriteStations) { row($0) }
                        .onMove { radio.moveStations(radio.favoriteStations, from: $0, to: $1) }
                } else {
                    // Ordner zuerst, wie auf dem Mac.
                    if !radio.folders.isEmpty {
                        Section("Ordner") {
                            ForEach(radio.folders, id: \.self) { folder in
                                NavigationLink {
                                    FolderView(folder: folder) { AnyView(row($0)) }
                                } label: {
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
                            }
                            .onMove { radio.moveFolders(from: $0, to: $1) }
                            .onDelete { folderToDelete = $0.first.map { radio.folders[$0] } }
                        }
                    }
                    if !radio.stations(in: nil).isEmpty {
                        Section("Meine Sender") {
                            ForEach(radio.stations(in: nil)) { row($0) }
                                .onMove { radio.moveStations(radio.stations(in: nil), from: $0, to: $1) }
                                .onDelete { radio.deleteStations(radio.stations(in: nil), at: $0) }
                        }
                    }
                }
            }
            .overlay {
                if radio.stations.isEmpty {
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
            .alert("Ordner „\(folderToDelete ?? "")“ löschen?", isPresented: Binding(
                get: { folderToDelete != nil }, set: { if !$0 { folderToDelete = nil } }), presenting: folderToDelete) { folder in
                Button("Ordner löschen", role: .destructive) { radio.deleteFolder(folder) }
                Button("Abbrechen", role: .cancel) {}
            } message: { _ in
                Text("Alle Sender darin werden mitgelöscht, auch Favoriten.")
            }
            .navigationTitle("Sender")
            .environment(\.editMode, $editMode)
            .toolbar {
                if !radio.stations.isEmpty {
                    ToolbarItem(placement: .topBarLeading) { ListEditButton(editMode: $editMode) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape").accessibilityLabel(Text("Einstellungen")) }
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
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

    private func playsFrom(_ folder: String) -> Bool {
        radio.stations(in: folder).contains { $0.id == radio.station.id }
    }

    @ViewBuilder
    private func row(_ station: StationProfile) -> some View {
        let isCurrent = station.id == radio.station.id
        Button { radio.choose(station) } label: {
            HStack(spacing: 12) {
                Artwork(url: station.artworkURL, size: 44, placeholder: "radio", corner: 8, isLogo: true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(station.name).fontWeight(isCurrent ? .semibold : .regular).lineLimit(large ? 3 : 1)
                        if station.isFavorite {
                            Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow)
                        }
                    }
                }
                Spacer()
                if isCurrent && radio.isPlaying { PlayingMark() } else if radio.isBufferingInBackground(station) { BufferingDot() }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(station.name))
            .accessibilityValue(stationAccessibilityValue(favorite: station.isFavorite, playing: isCurrent && radio.isPlaying,
                                                          buffering: radio.isBufferingInBackground(station)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .listRowBackground(CurrentRowBackground(current: isCurrent))
        .swipeActions(edge: .leading) {
            Button { radio.toggleFavorite(station.id) } label: {
                Image(systemName: station.isFavorite ? "star.slash" : "star")
            }
            .tint(.yellow)
        }
        .swipeActions(edge: .trailing) {
            Button("Löschen", role: .destructive) { radio.deleteStation(station.id) }
        }
        .steadyContextMenu([station, radio.folders]) {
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
                Button("Neuer Ordner") {
                    newFolderFor = station
                    folderName = ""
                    showNewFolder = true
                }
            } label: { Label("Verschieben nach", systemImage: "folder") }
            Button(role: .destructive) { radio.deleteStation(station.id) } label: {
                Label("Löschen", systemImage: "trash")
            }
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

private struct PlayingMark: View {
    var body: some View {
        Image(systemName: "waveform").foregroundStyle(.red).symbolEffect(.variableColor.iterative)
    }
}

private extension RadioController {
    /// Verschiebt Zeilen einer gezeigten Liste (Startseite, Ordner oder Favoriten).
    func moveStations(_ list: [StationProfile], from source: IndexSet, to destination: Int) {
        var ids = list.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        reorderStations(ids)
    }

    /// Beim Bearbeiten über das rote Minus gelöscht. Unter „Favoriten“ gibt es keins: Es könnte auch nur den Stern meinen.
    func deleteStations(_ list: [StationProfile], at offsets: IndexSet) {
        offsets.map { list[$0].id }.forEach(deleteStation)
    }
}

/// Statt Apples `EditButton`: Bei dem gingen auf iOS 18 kurz nach dem Start die meisten Tipps verloren.
private struct ListEditButton: View {
    @Binding var editMode: EditMode

    var body: some View {
        Button(editMode.isEditing ? "Fertig" : "Bearbeiten") {
            withAnimation { editMode = editMode.isEditing ? .inactive : .active }
        }
    }
}

private struct FolderView: View {
    @EnvironmentObject private var radio: RadioController
    @State private var editMode = EditMode.inactive
    let folder: String
    let row: (StationProfile) -> AnyView

    var body: some View {
        List {
            ForEach(radio.stations(in: folder)) { row($0) }
                .onMove { radio.moveStations(radio.stations(in: folder), from: $0, to: $1) }
                .onDelete { radio.deleteStations(radio.stations(in: folder), at: $0) }
        }
        .navigationTitle(folder)
        .environment(\.editMode, $editMode)
        .toolbar { ListEditButton(editMode: $editMode) }
    }
}

/// Neue Sender über radio-browser.info oder von Hand.
struct SearchStationsView: View {
    @EnvironmentObject private var radio: RadioController
    @State private var query = ""
    @State private var results: [RadioBrowserStation] = []
    @State private var searching = false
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
                if searching { ProgressView() }
                else if results.isEmpty && error == nil {
                    ContentUnavailableView("Sender suchen", systemImage: "magnifyingglass",
                                           description: Text("Durchsucht radio-browser.info, das freie Senderverzeichnis."))
                }
            }
            .navigationTitle("Hinzufügen")
            .searchable(text: $query, prompt: Text("Sender suchen"))
            .onSubmit(of: .search) { search() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showManual = true } label: { Image(systemName: "plus").accessibilityLabel(Text("Manuell hinzufügen")) }
                }
            }
            .sheet(isPresented: $showManual) { ManualAddView() }
        }
    }

    private func search() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        error = nil
        Task {
            do {
                results = try await RadioBrowser.search(q)
                if results.isEmpty { error = String(localized: "Keine Treffer") }
            } catch {
                self.error = error.localizedDescription
            }
            searching = false
        }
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
