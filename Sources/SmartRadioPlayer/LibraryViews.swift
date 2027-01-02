import SmartRadioCore
import SwiftUI

enum LibraryLayout: String {
    case grid, list
}

enum LibraryFilter: String {
    case all, favorites
}

enum LibrarySort: String {
    case custom, name, added, lastPlayed, mostPlayed

    /// Dieselben Regeln wie auf dem iPhone; `nil` in eigener Reihenfolge.
    var automatic: StationSort? { StationSort(rawValue: rawValue) }
}

extension RadioController {
    func sorted(_ stations: [StationProfile], by sort: StationSort) -> [StationProfile] {
        sort.sorted(stations, lastPlayed: lastPlayed, listened: listened(for: sort))
    }
    func sortedFolders(by sort: StationSort) -> [String] {
        sort.sorted(folders: folders, stations: stations, lastPlayed: lastPlayed, listened: listened(for: sort))
    }
    /// Gehörte Zeit der letzten 30 Tage, auf allen Geräten wie in der Statistik.
    private func listened(for sort: StationSort) -> [String: Double] {
        sort == .mostPlayed ? allStats.total(days: ListeningStats.days).stations : [:]
    }
}

/// Leere Listen sehen überall gleich aus: Symbol, kurze Überschrift und höchstens ein Satz, wie in Apples Apps.
enum EmptyList {
    static var favorites: some View {
        ContentUnavailableView("Noch keine Favoriten", systemImage: "star", description: Text("Deine Favoriten werden hier angezeigt."))
    }

    static var folder: some View {
        ContentUnavailableView("Noch keine Sender", systemImage: "folder", description: Text("Sender in diesem Ordner werden hier angezeigt."))
    }

    static var history: some View {
        ContentUnavailableView("Noch nichts gespielt", systemImage: "clock", description: Text("Gespielte Songs werden hier angezeigt."))
    }

    static var favoriteSongs: some View {
        ContentUnavailableView("Noch keine Lieblingssongs", systemImage: "hand.thumbsup", description: Text("Lieblingssongs werden hier angezeigt."))
    }

    static var dislikedSongs: some View {
        ContentUnavailableView("Noch keine Songs", systemImage: "hand.thumbsdown", description: Text("Unbeliebte Songs werden hier angezeigt."))
    }

    static var speech: some View {
        ContentUnavailableView("Noch nichts übersprungen", systemImage: "megaphone", description: Text("Übersprungene Sprache wird hier angezeigt."))
    }

    static var searchStart: some View {
        ContentUnavailableView("Sender suchen", systemImage: "magnifyingglass")
    }

    @ViewBuilder
    static func search(_ problem: StationSearch.Problem) -> some View {
        switch problem {
        case .nothingFound: ContentUnavailableView("Keine Sender gefunden", systemImage: "magnifyingglass")
        case .failed(let reason): ContentUnavailableView("Suche fehlgeschlagen", systemImage: "wifi.slash", description: Text(reason))
        }
    }
}

struct NoStationsView: View {
    let onAdd: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Noch keine Sender", systemImage: "radio")
        } description: {
            Text("Deine Sender werden hier angezeigt.")
        } actions: {
            Button("Sender hinzufügen", action: onAdd).buttonStyle(.borderedProminent)
        }
    }
}

/// Startseite: Ordner und Sender als Kacheln oder Liste.
/// Sender an den Rand eines anderen ziehen ändert die Reihenfolge, mitten darauf legt einen Ordner an;
/// Sender auf Ordner ziehen sortiert ein. Ordner lassen sich genauso untereinander umordnen.
struct LibraryView: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.layoutWidth) private var layoutWidth
    @AppStorage("libraryLayout") private var layout: LibraryLayout = .grid
    @AppStorage("libraryFilter") private var filter: LibraryFilter = .all
    @AppStorage("librarySort") private var sort: LibrarySort = .custom
    @State private var openFolder: String?
    @State private var editing: StationProfile?
    @State private var deleting: StationProfile?
    @State private var folderToDelete: String?
    @State private var showFolderAlert = false
    @State private var renamingFolder: String?
    @State private var folderName = ""
    /// Wechselt zu „Sender hinzufügen“.
    var onAdd: () -> Void = {}

    /// Ohne Abstand: Der steckt in den Kacheln (`gridCell`), damit ihre Ablageflächen lückenlos aneinanderstoßen.
    private let columns = [GridItem(.adaptive(minimum: pt(98) + 16, maximum: pt(98) + 26), spacing: 0, alignment: .top)]

    var body: some View {
        VStack(spacing: 0) {
            if radio.stations.isEmpty && radio.folders.isEmpty {
                NoStationsView(onAdd: onAdd).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if layoutWidth.isFlat && radio.hasStation {
                // Ganz flaches Fenster: nur der laufende Sender.
                StationRow(station: radio.station, actions: StationActions(
                    edit: { editing = $0 }, delete: { deleting = $0 }, dropOnStation: { _, _, _ in }))
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            } else {
                header
                ScrollView { content }
            }
        }
        .sheet(item: $editing) { StationEditor(station: $0) }
        .confirmation("„\(deleting?.name ?? "")“ löschen?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                      message: "Der Sender wird aus deiner Liste entfernt.") {
            Button("Löschen", role: .destructive) {
                if let s = deleting { radio.deleteStation(s.id) }
                deleting = nil
            }
        }
        .confirmation("Ordner „\(folderToDelete ?? "")“ löschen?", isPresented: Binding(
            get: { folderToDelete != nil }, set: { if !$0 { folderToDelete = nil } }),
                      message: "Alle Sender darin werden mitgelöscht, auch Favoriten.") {
            Button("Ordner löschen", role: .destructive) {
                if let f = folderToDelete { radio.deleteFolder(f) }
                if openFolder == folderToDelete { openFolder = nil }
                folderToDelete = nil
            }
        }
        .alert(renamingFolder == nil ? LocalizedStringKey("Neuer Ordner") : LocalizedStringKey("Ordner umbenennen"), isPresented: $showFolderAlert) {
            TextField("Name", text: $folderName)
            Button(renamingFolder == nil ? LocalizedStringKey("Anlegen") : LocalizedStringKey("Umbenennen")) {
                if let old = renamingFolder {
                    if radio.renameFolder(old, to: folderName), openFolder == old {
                        openFolder = folderName.trimmingCharacters(in: .whitespaces)
                    }
                } else {
                    radio.createFolder(folderName)
                }
            }
            Button("Abbrechen", role: .cancel) {}
        }
        .onChange(of: radio.folders) { _, folders in
            if let f = openFolder, !folders.contains(f) { openFolder = nil }
        }
    }

    private func promptNewFolder() {
        renamingFolder = nil
        folderName = ""
        showFolderAlert = true
    }

    private func promptRename(_ folder: String) {
        renamingFolder = folder
        folderName = folder
        showFolderAlert = true
    }

    // MARK: Kopfzeile

    private var header: some View {
        HStack(spacing: 10) {
            if let folder = openFolder {
                Button { openFolder = nil } label: {
                    Label("Startseite", systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .dropDestination(for: String.self) { ids, _ in
                    radio.move(ids, to: nil)
                    return true
                }
                .tip("Zurück – Sender hierher ziehen, um sie aus dem Ordner zu nehmen")
                Text(folder).font(.headline)
                Button { promptRename(folder) } label: { Image(systemName: "pencil") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .tip("Ordner umbenennen")
            } else if filter == .favorites {
                Text("Favoriten").font(.headline)
                Text("\(radio.favoriteStations.count)").foregroundStyle(.secondary)
            } else {
                Text("Meine Sender").font(.headline)
                Text("\(radio.stations.count)").foregroundStyle(.secondary)
            }
            Spacer()
            SteadyView(key: [openFolder]) { addMenu }
            SteadyView(key: [filter.rawValue]) { filterMenu }
            SteadyView(key: [sort.rawValue, layout.rawValue, openFolder, filter.rawValue]) { moreMenu }
        }
        .font(.system(size: pt(12)))
        .padding(.horizontal, 22)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    private var filterMenu: some View {
        RoundMenuButton(active: filter != .all) {
            LibraryFilterItems(filter: $filter)
        }
    }

    /// Wie auf dem iPhone.
    private var addMenu: some View {
        RoundMenuButton(icon: "plus", help: "Hinzufügen") {
            if openFolder == nil {
                Button(action: promptNewFolder) { Label("Neuer Ordner", systemImage: "folder.badge.plus") }
            }
            Button(action: onAdd) { Label("Sender hinzufügen", systemImage: "radio") }
        }
    }

    /// Oben die Darstellung, darunter die Reihenfolge.
    private var moreMenu: some View {
        RoundMenuButton(icon: "ellipsis", help: "Weitere") {
            LibraryLayoutItems(layout: $layout)
            Divider()
            SortMenu {
                Toggle("Eigene Reihenfolge", isOn: $sort.chosen(.custom))
                Toggle("Name", isOn: $sort.chosen(.name))
                Toggle("Hinzugefügt am", isOn: $sort.chosen(.added))
                Toggle("Letztes Abspieldatum", isOn: $sort.chosen(.lastPlayed))
                Toggle("Am meisten gehört", isOn: $sort.chosen(.mostPlayed))
            }
        }
    }

    // MARK: Inhalt

    @ViewBuilder
    private var content: some View {
        let favoritesOnly = filter == .favorites
        let folders = (openFolder == nil && !favoritesOnly)
            ? (sort.automatic.map(radio.sortedFolders) ?? radio.folders) : []
        let base = favoritesOnly
            ? (openFolder == nil ? radio.favoriteStations : radio.stations(in: openFolder).filter(\.isFavorite))
            : radio.stations(in: openFolder)
        let items = sort.automatic.map { radio.sorted(base, by: $0) } ?? base
        let actions = StationActions(
            edit: { editing = $0 },
            delete: { deleting = $0 },
            canMakeFolder: openFolder == nil && !favoritesOnly,
            dropOnStation: { dragged, target, spot in
                if spot == .onto {
                    if let name = radio.makeFolder(dropping: dragged, onto: target.id) { promptRename(name) }
                    return
                }
                radio.reorderStations(items.map(\.id).moving(dragged, nextTo: target.id, after: spot == .after))
                sort = .custom      // sonst bliebe die neue Reihenfolge unsichtbar
            })

        let dropOnFolder: (LibraryDrag, String, DropSpot) -> Void = { dragged, target, spot in
            switch dragged {
            case .station(let id):
                radio.move([id], to: target)
            case .folder(let name):
                radio.reorderFolders(folders.moving(name, nextTo: target, after: spot == .after))
                sort = .custom
            }
        }

        if favoritesOnly && items.isEmpty {
            EmptyList.favorites
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
        } else if folders.isEmpty && items.isEmpty {
            EmptyList.folder
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
        } else if layout == .grid {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                ForEach(folders, id: \.self) { folder in
                    FolderTile(name: folder, stations: radio.stations(in: folder),
                               open: { openFolder = folder },
                               rename: { promptRename(folder) },
                               delete: { folderToDelete = folder },
                               drop: { dropOnFolder($0, folder, $1) })
                }
                ForEach(items) { station in
                    StationTile(station: station, actions: actions)
                }
            }
            .padding(.horizontal, 15)
            .padding(.top, 8)
            .padding(.bottom, 16)
        } else {
            LazyVStack(spacing: 2) {
                ForEach(folders, id: \.self) { folder in
                    FolderRow(name: folder, stations: radio.stations(in: folder),
                              open: { openFolder = folder },
                              rename: { promptRename(folder) },
                              delete: { folderToDelete = folder },
                              drop: { dropOnFolder($0, folder, $1) })
                }
                ForEach(items) { station in
                    StationRow(station: station, actions: actions)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
    }
}

struct StationActions {
    var edit: (StationProfile) -> Void
    var delete: (StationProfile) -> Void
    var canMakeFolder = false
    var dropOnStation: (_ draggedID: String, _ target: StationProfile, _ spot: DropSpot) -> Void
}

// MARK: - Kacheln

struct StationTile: View {
    @EnvironmentObject private var radio: RadioController
    let station: StationProfile
    let actions: StationActions
    @State private var hovering = false
    @State private var dropSpot: DropSpot?

    private var targeted: Bool { dropSpot == .onto }

    private var isCurrent: Bool { station.id == radio.station.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ArtworkView(url: station.artworkURL, size: pt(80), placeholder: "radio")
                .overlay(alignment: .topLeading) { if station.isFavorite { FavoriteBadge().padding(4) } }
            Text(station.name)
                .font(.system(size: pt(11), weight: .semibold))
                .lineLimit(2)
                .frame(height: pt(28), alignment: .topLeading)
            HStack(spacing: 3) {
                Image(systemName: isCurrent && radio.isPlaying ? "waveform" : RadioController.isDemo ? "radio" : "shazam.logo.fill")
                Text(verbatim: RadioController.isDemo ? "Radio" : "Shazam").lineLimit(1)
                if radio.isBufferingInBackground(station) { BufferingDot() }
            }
            .font(.system(size: pt(9)))
            .foregroundStyle(.secondary)
        }
        .tile(ring: isCurrent ? .red.opacity(0.65) : .clear, targeted: targeted) { radio.choose(station) }
        .overlay(alignment: .topTrailing) {
            if hovering && !targeted {
                HStack(spacing: 4) {
                    CircleIconButton(symbol: "pencil", help: "Bearbeiten") { actions.edit(station) }
                    CircleIconButton(symbol: "trash", help: "Löschen", tint: .red) { actions.delete(station) }
                }
                .padding(5)
            }
        }
        .onHover { hovering = $0 }
        .steadyContextMenu([station, radio.folders]) { StationContextMenu(radio: radio, station: station, actions: actions) }
        .gridCell()
        .modifier(LibraryDragDrop(item: .station(station.id), axis: .horizontal, gap: 0, canMakeFolder: actions.canMakeFolder,
                                  spot: $dropSpot, onDrop: { dragged, spot in
            if case .station(let id) = dragged { actions.dropOnStation(id, station, spot) }
        }) { ArtworkView(url: station.artworkURL, size: pt(56), placeholder: "radio") })
        .tip(isCurrent ? Text("Wiedergabe starten/pausieren") : Text("\(station.name) hören"))
    }
}

private extension View {
    /// Gemeinsame Fläche von Sender- und Ordnerkacheln: Rand, Vergrößerung beim Ablegen, Antippen.
    func tile(ring: Color, targeted: Bool, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return padding(8)
            .frame(width: pt(98), alignment: .leading)
            .background(shape.fill(Color.barSurface))
            .overlay(shape.strokeBorder(targeted ? Color.accentColor : ring, lineWidth: 2))
            .scaleEffect(targeted ? 1.06 : 1)
            .animation(.easeOut(duration: 0.15), value: targeted)
            .contentShape(Rectangle())
            .tapButton(action)
    }

    /// Antippen, für VoiceOver als ein Knopf.
    func tapButton(_ action: @escaping () -> Void) -> some View {
        onTapGesture(perform: action)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

private struct FolderContextMenu: View {
    let open: () -> Void
    let rename: () -> Void
    let delete: () -> Void

    var body: some View {
        Button("Öffnen", action: open)
        Button("Umbenennen …", action: rename)
        Divider()
        Button("Ordner löschen …", role: .destructive, action: delete)
    }
}

struct FolderTile: View {
    @EnvironmentObject private var radio: RadioController
    let name: String
    let stations: [StationProfile]
    let open: () -> Void
    let rename: () -> Void
    let delete: () -> Void
    let drop: (LibraryDrag, DropSpot) -> Void
    @State private var hovering = false
    @State private var dropSpot: DropSpot?

    private var targeted: Bool { dropSpot == .onto }

    private var containsCurrent: Bool { stations.contains { $0.id == radio.station.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FolderArtwork(stations: stations, size: pt(80))
            Text(name)
                .font(.system(size: pt(11), weight: .semibold))
                .lineLimit(2)
                .frame(height: pt(28), alignment: .topLeading)
            HStack(spacing: 3) {
                Image(systemName: containsCurrent && radio.isPlaying ? "waveform" : "folder.fill")
                stationCount(stations.count)
            }
            .font(.system(size: pt(9)))
            .foregroundStyle(.secondary)
        }
        .tile(ring: containsCurrent ? .red.opacity(0.35) : .clear, targeted: targeted, action: open)
        .overlay(alignment: .topTrailing) {
            if hovering && !targeted {
                HStack(spacing: 4) {
                    CircleIconButton(symbol: "pencil", help: "Umbenennen", action: rename)
                    CircleIconButton(symbol: "trash", help: "Ordner löschen", tint: .red, action: delete)
                }
                .padding(5)
            }
        }
        .onHover { hovering = $0 }
        .steadyContextMenu([name, stations]) { FolderContextMenu(open: open, rename: rename, delete: delete) }
        .gridCell()
        .modifier(LibraryDragDrop(item: .folder(name), axis: .horizontal, gap: 0, spot: $dropSpot, onDrop: drop) {
            FolderArtwork(stations: stations, size: pt(56))
        })
        .tip("Ordner „\(name)“ öffnen – Sender hierher ziehen zum Einsortieren")
    }
}

/// Ordnersymbol wie auf dem iPhone: bis zu vier Mini-Cover im Raster.
struct FolderArtwork: View {
    let stations: [StationProfile]
    let size: CGFloat

    var body: some View {
        let mini = (size - 14) / 2
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.18, style: .continuous)
                .fill(Color.primary.opacity(0.08))
            if stations.isEmpty {
                Image(systemName: "folder")
                    .font(.system(size: size * 0.36))
                    .foregroundStyle(.tertiary)
            } else {
                LazyVGrid(columns: [GridItem(.fixed(mini), spacing: 4), GridItem(.fixed(mini), spacing: 4)], spacing: 4) {
                    ForEach(stations.prefix(4)) { s in
                        ArtworkView(url: s.artworkURL, size: mini, placeholder: "radio")
                    }
                }
                .frame(width: size - 10, height: size - 10, alignment: .topLeading)
            }
        }
        .frame(width: size, height: size)
    }
}

struct CircleIconButton: View {
    let symbol: String
    let help: LocalizedStringKey
    var tint: Color = .primary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: pt(9), weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: pt(20), height: pt(20))
                .background(Circle().fill(.regularMaterial))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .tip(help)
    }
}

struct StationContextMenu: View {
    /// Nicht beobachtet: Sonst baute jeder Takt des Players das offene Menü neu auf (siehe `steadyContextMenu`).
    let radio: RadioController
    let station: StationProfile
    let actions: StationActions

    var body: some View {
        Button("Abspielen") { radio.choose(station) }
        Button(station.isFavorite ? LocalizedStringKey("Aus Favoriten entfernen") : LocalizedStringKey("Als Favorit markieren")) {
            radio.toggleFavorite(station.id)
        }
        Button("Bearbeiten …") { actions.edit(station) }
        Menu("Verschieben nach") {
            Button("Startseite") { radio.move([station.id], to: nil) }
                .disabled(station.folder == nil)
            if !radio.folders.isEmpty { Divider() }
            ForEach(radio.folders, id: \.self) { folder in
                Button(folder) { radio.move([station.id], to: folder) }
                    .disabled(station.folder == folder)
            }
        }
        Divider()
        Button("Löschen …", role: .destructive) { actions.delete(station) }
    }
}

// MARK: - Liste

struct StationRow: View {
    @EnvironmentObject private var radio: RadioController
    let station: StationProfile
    let actions: StationActions
    @State private var hovering = false
    @State private var dropSpot: DropSpot?

    private var targeted: Bool { dropSpot == .onto }

    private var isCurrent: Bool { station.id == radio.station.id }

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(url: station.artworkURL, size: pt(34), placeholder: "radio")
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    FullName(name: station.name).font(.system(size: pt(13), weight: .medium))
                    if station.isFavorite {
                        Image(systemName: "star.fill").font(.system(size: pt(9))).foregroundStyle(.yellow)
                    }
                }
                Text(station.streamURL.host ?? "")
                    .font(.system(size: pt(11)))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .layoutPriority(1)
            Spacer()
            if isCurrent && radio.isPlaying {
                Image(systemName: "waveform").foregroundStyle(.red)
            } else if radio.isBufferingInBackground(station) {
                BufferingDot()
            }
            if hovering {
                CircleIconButton(symbol: "pencil", help: "Bearbeiten") { actions.edit(station) }
                CircleIconButton(symbol: "trash", help: "Löschen", tint: .red) { actions.delete(station) }
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(targeted ? Color.accentColor.opacity(0.15)
                      : isCurrent ? Color.red.opacity(0.08)
                      : hovering ? Color.primary.opacity(0.04) : .clear)
        )
        .contentShape(Rectangle())
        .tapButton { radio.choose(station) }
        .onHover { hovering = $0 }
        .steadyContextMenu([station, radio.folders]) { StationContextMenu(radio: radio, station: station, actions: actions) }
        .modifier(LibraryDragDrop(item: .station(station.id), axis: .vertical, gap: 2, canMakeFolder: actions.canMakeFolder,
                                  spot: $dropSpot, onDrop: { dragged, spot in
            if case .station(let id) = dragged { actions.dropOnStation(id, station, spot) }
        }) { ArtworkView(url: station.artworkURL, size: pt(40), placeholder: "radio") })
    }
}

struct FolderRow: View {
    @EnvironmentObject private var radio: RadioController
    let name: String
    let stations: [StationProfile]
    let open: () -> Void
    let rename: () -> Void
    let delete: () -> Void
    let drop: (LibraryDrag, DropSpot) -> Void
    @State private var hovering = false
    @State private var dropSpot: DropSpot?

    private var targeted: Bool { dropSpot == .onto }

    var body: some View {
        HStack(spacing: 12) {
            FolderArtwork(stations: stations, size: pt(34))
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: pt(13), weight: .medium))
                stationCount(stations.count).font(.system(size: pt(11))).foregroundStyle(.secondary)
            }
            Spacer()
            if hovering {
                CircleIconButton(symbol: "pencil", help: "Umbenennen", action: rename)
                CircleIconButton(symbol: "trash", help: "Ordner löschen", tint: .red, action: delete)
            }
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(targeted ? Color.accentColor.opacity(0.15) : hovering ? Color.primary.opacity(0.04) : .clear)
        )
        .contentShape(Rectangle())
        .tapButton(open)
        .onHover { hovering = $0 }
        .steadyContextMenu([name, stations]) { FolderContextMenu(open: open, rename: rename, delete: delete) }
        .modifier(LibraryDragDrop(item: .folder(name), axis: .vertical, gap: 2, spot: $dropSpot, onDrop: drop) {
            FolderArtwork(stations: stations, size: pt(40))
        })
    }
}

// MARK: - Bearbeiten

struct StationEditor: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.dismiss) private var dismiss
    @State private var draft: StationProfile
    @State private var urlText: String
    @State private var artworkText: String

    init(station: StationProfile) {
        _draft = State(initialValue: station)
        _urlText = State(initialValue: station.streamURL.absoluteString)
        _artworkText = State(initialValue: station.artworkURL?.absoluteString ?? "")
    }

    /// Die Eingaben, geprüft.
    private var input: StationProfile? { StationProfile(name: draft.name, stream: urlText, artwork: artworkText) }

    #if os(iOS)
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $draft.name)
                    TextField("Stream-URL (MP3, AAC, Ogg, FLAC)", text: $urlText).urlInput()
                    TextField("Cover-URL", text: $artworkText).urlInput()
                    Picker("Ordner", selection: $draft.folder) {
                        Text("Startseite").tag(String?.none)
                        ForEach(radio.folders, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                }
            }
            .navigationTitle("Sender bearbeiten")
            .navigationBarTitleDisplayMode(.inline)
            .formButtons("Sichern", isValid: input != nil, close: { dismiss() }, confirm: save)
        }
    }
    #else
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Sender bearbeiten").font(.title3.bold())
            HStack(alignment: .top, spacing: 16) {
                ArtworkView(url: URL(string: artworkText), size: 80, placeholder: "radio")
                Form {
                    TextField("Name", text: $draft.name)
                    TextField("Stream-URL (MP3, AAC, Ogg, FLAC)", text: $urlText)
                    TextField("Cover-URL", text: $artworkText)
                    Picker("Ordner", selection: $draft.folder) {
                        Text("Startseite").tag(String?.none)
                        ForEach(radio.folders, id: \.self) { Text($0).tag(String?.some($0)) }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Abbrechen", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Sichern", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(input == nil)
            }
        }
        .padding(22)
        .frame(width: 540)
    }
    #endif

    private func save() {
        guard let input else { return }
        draft.name = input.name
        draft.streamURL = input.streamURL
        draft.artworkURL = input.artworkURL
        radio.updateStation(draft)
        dismiss()
    }
}

// MARK: - Sender hinzufügen (wie Eter: Suche | Manuell)

struct AddStationView: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.layoutWidth) private var layoutWidth
    private enum Mode { case search, manual }
    @State private var mode: Mode = .search
    @StateObject private var search = StationSearch()
    @State private var targetFolder: String?

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                #if os(iOS)
                Text("Einsortieren in").foregroundStyle(.secondary)
                #endif
                SteadyView(key: [targetFolder, radio.folders]) {
                    FolderPicker(folders: radio.folders, selection: $targetFolder)
                }
                #if os(macOS)
                .frame(maxWidth: 260)
                #else
                .tint(.primary)      // wie die Knöpfe daneben
                #endif
                Spacer(minLength: 8)
                PillGroup {
                    PillButton(title: layoutWidth.isCompact ? "" : "Suche", icon: "magnifyingglass",
                               selected: mode == .search) { mode = .search }
                        .tip("Suche")
                        .accessibilityLabel(Text("Suche"))
                    PillButton(title: layoutWidth.isCompact ? "" : "Manuell hinzufügen", icon: "plus",
                               selected: mode == .manual) { mode = .manual }
                        .tip("Manuell hinzufügen")
                        .accessibilityLabel(Text("Manuell hinzufügen"))
                }
            }
            .font(.system(size: pt(12)))
            .padding(.horizontal, 22)
            .padding(.top, 14)

            if mode == .search {
                searchView
            } else {
                ScrollView { ManualAddForm(folder: targetFolder).frame(maxWidth: .infinity) }
            }
        }
    }

    private var searchView: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Sender suchen", text: $search.query)
                    .textFieldStyle(.plain)
                    .onSubmit { search.submit() }
                    #if os(iOS)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    #endif
                if search.isRunning { ProgressView().controlSize(.small) }
                if !search.query.isEmpty {
                    Button { search.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .tip("Suche leeren")
                        .accessibilityLabel(Text("Suche leeren"))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Capsule().fill(Color.barSurface))
            .frame(maxWidth: pt(480))

            if search.results.isEmpty {
                if let problem = search.problem {
                    EmptyList.search(problem).frame(maxHeight: .infinity)
                } else if !search.recent.isEmpty {
                    List { RecentSearchesSection(search: search) }
                        .libraryListStyle()
                        .scrollContentBackground(.hidden)
                } else if !search.isRunning {
                    EmptyList.searchStart.frame(maxHeight: .infinity)
                }
                Spacer(minLength: 0)
            } else {
                List(search.results) { result in
                    SearchResultRow(result: result, folder: targetFolder, onAdd: search.remember)
                }
                .libraryListStyle()
                .scrollContentBackground(.hidden)
            }
        }
        .padding(.horizontal, 12)
    }
}

/// Zeichnet den Inhalt nur neu, wenn sich `key` ändert, nicht mit jedem Takt des Players: Der stört auf dem iPad
/// das Antippen von Menüs.
struct SteadyView<Content: View>: View {
    let key: [AnyHashable?]
    @ViewBuilder let content: () -> Content

    var body: some View { Comparable(key: key, content: content).equatable() }

    private struct Comparable: View, Equatable {
        let key: [AnyHashable?]
        let content: () -> Content
        var body: some View { content() }
        nonisolated static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    }
}

/// Wie `SteadyView`, für Kontextmenüs: Tauscht iOS ein offenes Menü aus, während man gerade tippt, stürzt die App ab.
/// Der Modifier selbst muss ruhen, nicht nur der Inhalt; die Ansicht darunter zeichnet sich weiter neu.
private struct SteadyContextMenu<Items: View>: ViewModifier, Equatable {
    let key: [AnyHashable?]
    let items: () -> Items

    func body(content: Content) -> some View { content.contextMenu { items() } }
    nonisolated static func == (a: Self, b: Self) -> Bool { a.key == b.key }
}

extension View {
    func steadyContextMenu<Items: View>(_ key: [AnyHashable?], @ViewBuilder items: @escaping () -> Items) -> some View {
        modifier(SteadyContextMenu(key: key, items: items))
    }
}

private struct FolderPicker: View {
    let folders: [String]
    @Binding var selection: String?

    var body: some View {
        Picker("Einsortieren in", selection: $selection) {
            Text("Startseite").tag(String?.none)
            ForEach(folders, id: \.self) { Text($0).tag(String?.some($0)) }
        }
    }
}

struct SearchResultRow: View {
    @EnvironmentObject private var radio: RadioController
    let result: RadioBrowserStation
    let folder: String?
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(url: result.artworkURL, size: pt(34), placeholder: "radio")
            VStack(alignment: .leading, spacing: 2) {
                FullName(name: result.name).font(.system(size: pt(13), weight: .medium))
                Text(result.details).font(.system(size: pt(11))).foregroundStyle(.secondary)
            }
            .layoutPriority(1)
            Spacer()
            AddOrRemoveButton(result: result, folder: folder, onAdd: onAdd).font(.system(size: pt(18)))
        }
        .padding(.vertical, 3)
    }
}

/// Name eines Senders, Titel oder Künstler in Listen, immer ganz zu lesen: Passt er nicht in eine Zeile,
/// bricht er an einer passenden Stelle um (siehe `nameInTwoLines`), sonst zwischen Wörtern.
struct FullName: View {
    let name: String
    /// Doch nur eine Zeile, mit „…“ gekürzt.
    var shortened = false

    var body: some View {
        if shortened {
            Text(name).lineLimit(1)
        } else {
            ViewThatFits(in: .horizontal) {
                Text(name).lineLimit(1)
                if let lines = nameInTwoLines(name) { Text(lines).lineLimit(2) }
                Text(name).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityLabel(Text(name))
        }
    }
}

/// Plus oder Häkchen hinter einem Treffer der Suche: Ein Tipp fügt den Sender hinzu, noch einer nimmt ihn wieder heraus.
struct AddOrRemoveButton: View {
    @EnvironmentObject private var radio: RadioController
    let result: RadioBrowserStation
    let folder: String?
    var onAdd: () -> Void = {}
    @State private var confirms = false

    var body: some View {
        if let station = result.station(in: radio.stations) {
            Button {
                // Eben erst hinzugefügt: weg damit. An älteren hängen Ordner und Favorit, dort fragt die App.
                if isNew(station) { radio.deleteStation(station.id) } else { confirms = true }
            } label: {
                Image(systemName: "checkmark.circle.fill").accessibilityLabel(Text("Aus deiner Liste entfernen")).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.green)
            .tip("Aus deiner Liste entfernen")
            .confirmation("„\(station.name)“ löschen?", isPresented: $confirms, message: "Der Sender wird aus deiner Liste entfernt.") {
                Button("Löschen", role: .destructive) { radio.deleteStation(station.id) }
            }
        } else if result.isSupported {
            Button {
                if let profile = result.makeProfile(folder: folder) { radio.addStation(profile) }
                onAdd()
            } label: { Image(systemName: "plus.circle.fill").accessibilityLabel(Text("Hinzufügen")).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .tip(folder.map { Text("In „\($0)“ hinzufügen") } ?? Text("Zur Startseite hinzufügen"))
        } else {
            Text("nicht unterstützt").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func isNew(_ station: StationProfile) -> Bool {
        let isPlaying = radio.isPlaying && radio.station.id == station.id
        return !isPlaying && station.added.map { Date().timeIntervalSince($0) < 600 } ?? false
    }
}

/// Formular wie bei Eter: Name, Stream-URL, Cover – dann hinzufügen und abspielen.
struct ManualAddForm: View {
    @EnvironmentObject private var radio: RadioController
    let folder: String?
    @State private var name = ""
    @State private var urlText = ""
    @State private var artworkText = ""

    var body: some View {
        let input = StationProfile(name: name, stream: urlText, artwork: artworkText, folder: folder)
        VStack(spacing: 14) {
            ArtworkView(url: URL(string: artworkText), size: pt(72), placeholder: "radio")
            field("Name des Senders", text: $name, icon: "radio")
            field("Stream-URL (MP3, AAC, Ogg, FLAC)", text: $urlText, icon: "link").urlInput()
            field("Cover-URL (optional)", text: $artworkText, icon: "photo").urlInput()
            Button {
                guard let input else { return }
                radio.addStation(input)
                if let added = radio.stations.last { radio.choose(added) }
                name = ""; urlText = ""; artworkText = ""
            } label: {
                Text("Hinzufügen & abspielen")
                    .font(.system(size: pt(13), weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(input != nil ? Color.accentColor : Color.primary.opacity(0.1)))
                    .foregroundStyle(input != nil ? Color.white : Color.secondary)
            }
            .buttonStyle(.plain)
            .disabled(input == nil)
        }
        .padding(24)
        .frame(width: pt(380))
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.barSurface))
        .padding(.top, 6)
    }

    private func field(_ placeholder: LocalizedStringKey, text: Binding<String>, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: pt(16))
            TextField(placeholder, text: text).textFieldStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.windowSurface))
    }
}

extension View {
    /// Tastatur für Adressen; auf dem Mac ohne Wirkung.
    func urlInput() -> some View {
        #if os(macOS)
        self
        #else
        keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
        #endif
    }
}

// MARK: - Favoriten & Filter

struct FavoriteBadge: View {
    var body: some View {
        Image(systemName: "star.fill")
            .font(.system(size: pt(8), weight: .bold))
            .foregroundStyle(.yellow)
            .frame(width: pt(16), height: pt(16))
            .background(Circle().fill(.regularMaterial))
    }
}

extension Binding where Value: Equatable {
    /// Für einen Menüeintrag mit Haken, solange `value` gewählt ist.
    func chosen(_ value: Value) -> Binding<Bool> {
        Binding<Bool>(get: { wrappedValue == value }, set: { _ in wrappedValue = value })
    }
}

/// „Sortieren nach“ als Untermenü, wie in Apple Music.
struct SortMenu<Orders: View>: View {
    @ViewBuilder let orders: Orders

    var body: some View {
        Menu { orders } label: { Label("Sortieren nach", systemImage: "arrow.up.arrow.down") }
    }
}

/// Einträge des Filter-Menüs der Sender, überall gleich.
struct LibraryFilterItems: View {
    @Binding var filter: LibraryFilter

    var body: some View {
        Toggle(isOn: $filter.chosen(.all)) { Label("Alle Sender", systemImage: "radio") }
        Divider()
        Toggle(isOn: $filter.chosen(.favorites)) { Label("Favoriten", systemImage: "star") }
    }
}

/// Kacheln oder Liste, überall gleich.
struct LibraryLayoutItems: View {
    @Binding var layout: LibraryLayout

    var body: some View {
        Toggle(isOn: $layout.chosen(.grid)) { Label("Kacheln", systemImage: "square.grid.2x2") }
        Toggle(isOn: $layout.chosen(.list)) { Label("Liste", systemImage: "list.bullet") }
    }
}

/// Runder Menü-Knopf wie in Apple Music, gefüllt, sobald ein Filter aktiv ist. Für Sender und Verlauf.
struct RoundMenuButton<Items: View>: View {
    var icon = "line.3.horizontal.decrease"
    var help: LocalizedStringKey = "Filter"
    var active = false
    @ViewBuilder let items: () -> Items

    var body: some View {
        let button = Menu {
            items()
        } label: {
            Image(systemName: icon).accessibilityLabel(Text(help)).roundButton(active: active)
        }
        .menuIndicator(.hidden)
        #if os(iOS)
        button.roundButtonMargins().tip(help)
        #else
        button.menuStyle(.button).buttonStyle(.plain).fixedSize().tip(help)
        #endif
    }
}

private let roundButtonSize = pt(30)

extension View {
    /// Der ganze Kreis gehört zur Beschriftung: Nur sie reagiert, nicht was um den Knopf herum gezeichnet ist.
    func roundButton(active: Bool = false) -> some View {
        foregroundStyle(active ? Color.white : .primary)
            .frame(width: roundButtonSize, height: roundButtonSize)
            .background(Circle().fill(active ? Color.black.opacity(0.85) : Color.barSurface))
            .overlay(Circle().strokeBorder(Color.primary.opacity(active ? 0 : 0.1)))
            #if os(iOS)
            .frame(width: roundButtonSize + 10, height: max(44, roundButtonSize))      // Fingergröße, bis zum Nachbarn
            .contentShape(Rectangle())
            #else
            .contentShape(Circle())
            #endif
    }

    #if os(iOS)
    /// Die Tippfläche ragt über den Kreis hinaus, ohne Platz zu brauchen.
    func roundButtonMargins() -> some View {
        padding(.horizontal, -5).padding(.vertical, -(max(44, roundButtonSize) - roundButtonSize) / 2)
    }
    #endif
}

/// „1 Sender“ / „3 Sender“: Im Englischen braucht die Eins die Einzahl.
func stationCount(_ count: Int) -> Text {
    count == 1 ? Text("1 Sender") : Text("\(count) Sender")
}

extension Result where Failure == Error {
    init(_ work: () async throws -> Success) async {
        do { self = .success(try await work()) } catch { self = .failure(error) }
    }
}
