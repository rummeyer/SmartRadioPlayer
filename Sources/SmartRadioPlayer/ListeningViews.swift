import Charts
import SmartRadioCore
import SwiftUI

// Sleep-Timer, „Gefällt mir nicht“ und Statistik, auf Mac, iPhone und iPad.

/// Einträge für Menüs.
struct SleepTimerMenu: View {
    @ObservedObject var radio: RadioController

    var body: some View {
        Menu("Sleep-Timer") { SleepTimerChoices(radio: radio) }.disabled(!radio.hasStation)
    }
}

struct SleepTimerChoices: View {
    @ObservedObject var radio: RadioController

    var body: some View {
        ForEach(SleepTimer.choices, id: \.self) { minutes in
            Button("\(minutes) min") { radio.setSleepTimer(minutes: minutes) }
        }
        if radio.sleepTimer != nil { Button("Ausschalten", role: .destructive) { radio.setSleepTimer(minutes: nil) } }
    }
}

/// Mond, mit der Restzeit, solange der Timer läuft.
struct SleepTimerButton: View {
    @EnvironmentObject private var radio: RadioController
    @State private var choosing = false

    var body: some View {
        #if os(macOS)
        Menu { SleepTimerChoices(radio: radio) } label: { label }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .tip("Sleep-Timer")
        #else
        // Kein `Menu`: Das verschluckt in der ständig neu gezeichneten Leiste manchmal die Berührung.
        Button { choosing = true } label: { label }
            .tip("Sleep-Timer")
            .confirmationDialog("Sleep-Timer", isPresented: $choosing, titleVisibility: .visible) { SleepTimerChoices(radio: radio) }
        #endif
    }

    private var label: some View {
        HStack(spacing: 4) {
            Image(systemName: radio.sleepTimer == nil ? "moon" : "moon.fill")
            if let left = radio.sleepRemaining {
                Text(SleepTimer.text(remaining: left))
                    .font(.caption.monospacedDigit())
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .foregroundStyle(radio.sleepTimer == nil ? Color.secondary : Color.accentColor)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Sleep-Timer"))
        .accessibilityValue(radio.sleepRemaining.map { Text(SleepTimer.text(remaining: $0)) } ?? Text("Aus"))
    }
}

extension RadioController {
    var showsShazamButton: Bool { shazamEnabled && !Self.isDemo }

    /// Shazam-Symbol in allen Playern: blau, wenn der Song erkannt ist, sonst grau. Es pulsiert, solange Shazam arbeitet –
    /// grau am gezeigten Song, blau schon an späteren.
    var shazamColor: Color {
        shazamStatus == nil && nowPlaying.recognized ? .shazam : .secondary
    }
}

extension Color {
    static let shazam = Color(red: 0.0, green: 0.53, blue: 1.0)
    /// Daumen hoch: Blau heißt schon „von Shazam erkannt“, Rot Aufnahme und Live.
    static let liked = Color.green
}

/// Shazam-Symbol aller Player; nur zeigen, wenn `radio.showsShazamButton`.
struct ShazamButton: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View {
        Button { radio.recognizeNow() } label: {
            Image(systemName: "shazam.logo.fill")
                .foregroundStyle(radio.shazamColor)
                .symbolEffect(.pulse, isActive: radio.isShazamBusy)
                .barTouchArea()
        }
        .tip(radio.shazamStatus.map { Text($0) } ?? (radio.nowPlaying.recognized ? Text("Von Shazam erkannt") : Text("Mit Shazam erkennen")))
        .accessibilityLabel(Text("Mit Shazam erkennen"))
    }
}

/// Daumen hoch und runter für den laufenden Song, sobald er feststeht. Runter nur, wenn solche Songs übersprungen werden.
struct SongRatingButtons: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View {
        if let song = radio.currentSong {
            let liked = radio.isFavorite(song)
            Button { radio.toggleFavorite(song) } label: { icon("hand.thumbsup", on: liked) }
                .tip(liked ? Text("Gefällt mir nicht mehr") : Text("Gefällt mir"))
                .accessibilityLabel(Text("Gefällt mir"))
                .accessibilityValue(liked ? Text("Ein") : Text("Aus"))
            if radio.skipsDisliked {
                let disliked = radio.isDisliked(song)
                Button {
                    radio.toggleDislike(song)
                    if !disliked { radio.nextTrack() }
                } label: { icon("hand.thumbsdown", on: disliked) }
                    .tip("Gefällt mir nicht")
                    .accessibilityLabel(Text("Gefällt mir nicht"))
                    .accessibilityValue(disliked ? Text("Ein") : Text("Aus"))
            }
        }
    }

    private func icon(_ name: String, on: Bool) -> some View {
        Image(systemName: on ? name + ".fill" : name)
            .foregroundStyle(on && name == "hand.thumbsup" ? Color.liked : Color.secondary)
            .contentTransition(.symbolEffect(.replace))
            .barTouchArea()
    }
}

/// Wie du einen Song bewertet hast.
enum SongRating { case none, liked, disliked }

/// Kleiner Daumen neben dem Titel in den Listen; ohne Bewertung nichts. Schriftgröße von außen.
struct SongRatingMark: View {
    let rating: SongRating

    var body: some View {
        switch rating {
        case .none: EmptyView()
        case .liked:
            Image(systemName: "hand.thumbsup.fill").foregroundStyle(Color.liked)
                .accessibilityLabel(Text("Gefällt mir"))
        case .disliked:
            Image(systemName: "hand.thumbsdown.fill").foregroundStyle(.secondary)
                .accessibilityLabel(Text("Gefällt mir nicht"))
        }
    }
}

/// Einträge im Kontextmenü eines Songs.
struct SongRatingMenuItems: View {
    let liked: Bool
    let dislikeEnabled: Bool
    let disliked: Bool
    let like: () -> Void
    let dislike: () -> Void
    /// Im Menü „Wiedergabe“: Daumen hoch mit ⌥⌘L.
    var shortcut = false

    var body: some View {
        Button(action: like) {
            Label(liked ? "Gefällt mir nicht mehr" : "Gefällt mir", systemImage: liked ? "hand.thumbsup.slash" : "hand.thumbsup")
        }
        .keyboardShortcut(shortcut ? KeyboardShortcut("l", modifiers: [.command, .option]) : nil)
        if dislikeEnabled {
            Button(action: dislike) {
                Label(disliked ? "Wieder spielen" : "Gefällt mir nicht", systemImage: disliked ? "arrow.uturn.backward" : "hand.thumbsdown")
            }
        }
    }
}

extension RadioController {
    /// Bewerten im Kontextmenü, sofern Shazam den Song kennt.
    @ViewBuilder
    func ratingItems(_ event: TitleInfo, shortcut: Bool = false) -> some View {
        if canRate(event) {
            SongRatingMenuItems(liked: isFavorite(event), dislikeEnabled: skipsDisliked, disliked: isDisliked(event),
                                like: { self.toggleFavorite(event) }, dislike: { self.toggleDislike(event) }, shortcut: shortcut)
        }
    }

    @ViewBuilder
    func ratingItems(_ item: HistoryItem) -> some View {
        if canRate(item) {
            SongRatingMenuItems(liked: isFavorite(item), dislikeEnabled: skipsDisliked, disliked: isDisliked(item),
                                like: { self.toggleFavorite(item) }, dislike: { self.toggleDislike(item) })
        }
    }
}

/// Verlauf: alle gespielten Songs oder nur die mit Daumen hoch.
enum HistoryFilter: String { case all, liked }

/// Reihenfolge im Verlauf: zuletzt gespielt zuerst oder nach Titel.
enum HistorySort: String {
    case time, title, artist

    func sorted(_ items: [HistoryItem]) -> [HistoryItem] {
        let sort: SongSort
        switch self {
        case .time: return items
        case .title: sort = .title
        case .artist: sort = .artist
        }
        // Mangels Interpret steht in der Zeile der Sender; er zählt hier nicht als Interpret.
        return sort.sorted(items, name: { SongName(title: $0.title, artist: $0.stationLine == nil ? nil : $0.subtitle) }, played: { [] })
    }
}

extension RadioController {
    /// Was unter „Gespielt“ mit diesem Filter steht.
    func history(_ filter: HistoryFilter) -> [HistoryItem] {
        filter == .all ? history : history.filter { isFavorite($0) }
    }

    /// Aufgeteilt für die Anzeige: erst der gewählte Sender, so folgt der Verlauf beim Wechseln seinem Stand, dann alle anderen.
    func bySelectedStation(_ items: [HistoryItem]) -> (here: [HistoryItem], elsewhere: [HistoryItem]) {
        (items.filter { $0.stationID == station.id }, items.filter { $0.stationID != station.id })
    }

    /// Was davon in die Playlist kommt: Übersprungenes nur, wenn es gefällt.
    func playlistSongs(_ filter: HistoryFilter) -> [HistoryItem] { history(filter).filter { $0.skipped != true || isFavorite($0) } }

    /// Was laut Verlauf wann lief, für die Sortierung der Songlisten; ohne Übersprungenes.
    /// Mit beiden Namen: Sender nennen Songs oft anders als Shazam.
    func playedSongs() -> [(song: SongName, date: Date)] {
        history.filter { $0.skipped != true }.flatMap { item in
            [item.track.map { SongName($0) }, SongName(streamTitle: item.streamTitle)].compactMap { $0 }.map { (song: $0, date: item.date) }
        }
    }

    /// „Im Vorlauf“ mit diesem Filter; läuft am Live-Ende gerade keine Musik, steht trotzdem da, was gepuffert wird.
    func upcoming(_ filter: HistoryFilter) -> [TitleInfo] {
        guard filter == .all else { return upcomingTitles.filter { isFavorite($0) } }
        guard let live = snapshot.titleEvents.last, live.isAd, let now = snapshot.playTime, live.time > now + 0.5 else { return upcomingTitles }
        return [live] + upcomingTitles
    }
}

/// Songs, die übersprungen werden. Wer einen entfernt, hört ihn wieder.
struct DislikedSongsView: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View {
        RatedSongsList(songs: radio.skipList.blocked, name: \.song, sortKey: SettingsKey.dislikedSongsSort, addedTitle: "Hinzugefügt am", emptyText: "Keine Songs", emptyIcon: "hand.thumbsdown",
                       remove: radio.forgetDislike) { entry in
            Button { radio.forgetDislike(entry.song) } label: { RowSymbol(name: "xmark", label: "Entfernen") }
                .buttonStyle(.borderless)
                .tip("Entfernen")
                .rowSymbolPlace()
        }
            .navigationTitle("Unbeliebte Songs")
    }
}

/// Alle Songs mit Daumen hoch, neueste zuerst, auch solche, die nicht mehr im Verlauf stehen. Im Menü jeder Zeile: in der
/// Musik-App öffnen und entfernen.
struct FavoriteSongsView: View {
    @EnvironmentObject private var radio: RadioController
    @AppStorage(SettingsKey.songLinkTarget) private var songLink: SongLinkTarget = .appleMusic

    var body: some View {
        RatedSongsList(songs: radio.favoriteSongs.songs, name: \.song, sortKey: SettingsKey.favoriteSongsSort, addedTitle: "Favorisierungsdatum", emptyText: "Noch keine Lieblingssongs", emptyIcon: "hand.thumbsup",
                       remove: radio.unlike) { favorite in
            let link = favorite.track.flatMap(songLink.link)
            if let length = favorite.track?.duration {
                Text(formatDuration(length)).font(.callout.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            }
            SteadyView(key: [favorite.song, link?.url]) {
                Menu {
                    // Fehlt, wenn Shazam den Song nicht kennt.
                    if let link {
                        Link(destination: link.url) { Label(link.label, systemImage: "music.note.list") }
                        Divider()
                    }
                    Button(role: .destructive) { radio.unlike(favorite.song) } label: { Label("Entfernen", systemImage: "trash") }
                } label: { RowSymbol(name: "ellipsis", label: "Weitere") }
                    .rowMenuStyle()
                    .rowSymbolPlace()
            }
        }
        .navigationTitle("Lieblingssongs")
    }
}

/// Das Zeichen am Ende der Zeile; größer als zu sehen, damit man es trifft. Mit `rowSymbolPlace` außen am Knopf.
struct RowSymbol: View {
    let name: String
    let label: LocalizedStringKey

    var body: some View {
        Image(systemName: name)
            .foregroundStyle(Color.secondary)
            .accessibilityLabel(Text(label))
            .frame(width: 40, height: 44)
            .contentShape(Rectangle())
    }
}

extension View {
    /// In der Zeile nimmt das Zeichen nur so viel Platz ein, wie man sieht. Außen am Knopf oder Menü, nicht in seinem
    /// Label: Sonst reagierte nur der kleine Rest.
    func rowSymbolPlace() -> some View { padding(.horizontal, -10).padding(.vertical, -12) }

    /// Für ein Menü am Ende einer Zeile, das nur aus seinem Zeichen besteht.
    func rowMenuStyle() -> some View {
        menuStyle(.button)
            #if os(macOS)
            .buttonStyle(.plain)          // sonst gelten weder Farbe noch Größe des Zeichens
            #else
            .buttonStyle(.borderless)     // sonst löst auf dem iPad die ganze Zeile das Menü aus
            #endif
            .menuIndicator(.hidden)
            .fixedSize()
    }
}

/// Songs, die man durch Wischen nach links entfernt oder mit dem, was `actions` ans Ende der Zeile setzt. Sortieren wie in Apple Music, im Menü oben.
private struct RatedSongsList<Song: Identifiable, Actions: View>: View {
    @EnvironmentObject private var radio: RadioController
    @AppStorage private var sort: SongSort
    let songs: [Song]
    let name: KeyPath<Song, SongName>
    /// So heißt im Menü die Reihenfolge nach dem Datum, an dem der Song in die Liste kam.
    let addedTitle: LocalizedStringKey
    let emptyText: LocalizedStringKey
    let emptyIcon: String
    let remove: (SongName) -> Void
    @ViewBuilder let actions: (Song) -> Actions

    init(songs: [Song], name: KeyPath<Song, SongName>, sortKey: String, addedTitle: LocalizedStringKey, emptyText: LocalizedStringKey, emptyIcon: String,
         remove: @escaping (SongName) -> Void, @ViewBuilder actions: @escaping (Song) -> Actions) {
        _sort = AppStorage(wrappedValue: .added, sortKey)
        self.songs = songs
        self.name = name
        self.addedTitle = addedTitle
        self.emptyText = emptyText
        self.emptyIcon = emptyIcon
        self.remove = remove
        self.actions = actions
    }

    var body: some View {
        if songs.isEmpty {
            ContentUnavailableView(emptyText, systemImage: emptyIcon)
        } else {
            List(sort.sorted(songs, name: { $0[keyPath: name] }, played: radio.playedSongs)) { song in
                let name = song[keyPath: name]
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name.title).lineLimit(1)
                        Text(name.artist ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    actions(song)
                }
                .swipeActions(edge: .trailing) {
                    SwipeDeleteButton { remove(name) }
                }
            }
            .toolbar {
                ToolbarItem(placement: sortPlacement) { SteadyView(key: [sort]) { sortMenu } }
            }
        }
    }

    private var sortPlacement: ToolbarItemPlacement {
        #if os(macOS)
        .automatic          // unten links; `primaryAction` zeigt der Mac in einem Blatt gar nicht an
        #else
        .primaryAction
        #endif
    }

    private var sortMenu: some View {
        Menu {
            Toggle(isOn: $sort.chosen(.added)) {
                Text(addedTitle)
                if sort == .added { Text("Neuestes zuerst") }      // wie in Apple Music nur beim gewählten
            }
            Toggle("Name", isOn: $sort.chosen(.title))
            Toggle("Künstler:in", isOn: $sort.chosen(.artist))
            Toggle("Letztes Abspieldatum", isOn: $sort.chosen(.lastPlayed))
        } label: { Image(systemName: "arrow.up.arrow.down").accessibilityLabel(Text("Sortieren nach")) }
            .menuIndicator(.hidden)
    }
}

// MARK: - Statistik

struct StatisticsView: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.dismiss) private var dismiss
    @State private var period = Period.week
    @State private var confirmReset = false
    @State private var selected: Date?

    enum Period: CaseIterable, Identifiable {
        case week, month, all
        var id: Self { self }
        var days: Int? {
            switch self {
            case .week: 7
            case .month: ListeningStats.days
            case .all: nil
            }
        }
        var label: LocalizedStringKey {
            switch self {
            case .week: "7 Tage"
            case .month: "30 Tage"
            case .all: "Gesamt"
            }
        }
    }

    var body: some View {
        let total = radio.allStats.total(days: period.days)
        // Nur kurz hineingehört: „0 min“ sagt nichts.
        let stations = total.topStations.filter { $0.seconds >= 60 }.prefix(10)
        NavigationStack {
            List {
                Section {
                    Picker("Zeitraum", selection: $period) { ForEach(Period.allCases) { Text($0.label).tag($0) } }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .listRowSeparator(.hidden)
                    HStack {
                        tile("Gehört", listeningTime(total.seconds))
                        tile("Übersprungen", listeningTime(total.skipped))
                    }
                    .listRowSeparator(.hidden)
                    if let days = period.days { chart(radio.allStats.recent(days)) }
                }
                if !stations.isEmpty {
                    Section("Sender") {
                        ForEach(stations, id: \.name) { station in
                            VStack(spacing: 6) {
                                HStack {
                                    Text(station.name).lineLimit(1)
                                    Spacer()
                                    Text(listeningTime(station.seconds)).foregroundStyle(.secondary).monospacedDigit()
                                }
                                ShareBar(share: station.seconds / max(1, stations.first?.seconds ?? 1))
                            }
                            .padding(.vertical, 3)
                            .listRowSeparator(.hidden)
                        }
                    }
                }
            }
            #if os(iOS)
            .listStyle(.insetGrouped)      // sonst erbt das Blatt auf dem iPad die Liste dahinter
            .navigationTitle("Statistik")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { closeButton }
                ToolbarItem(placement: .primaryAction) { deleteButton }
            }
            #else
            // Die Symbolleiste eines Blatts läge auf dem Mac als Knopfreihe unten.
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack {
                    closeButton.keyboardShortcut(.cancelAction)
                    Spacer()
                    deleteButton
                }
                .buttonStyle(.borderless)
                .font(.system(size: 14, weight: .semibold))
                .overlay { Text("Statistik").font(.headline) }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(.bar)
            }
            #endif
            .confirmation("Statistik löschen?", isPresented: $confirmReset, message: "Das lässt sich nicht rückgängig machen.") {
                Button("Löschen", role: .destructive) { radio.resetStats() }
            }
        }
        #if os(macOS)
        .frame(width: 460, height: 480)
        #endif
    }

    private var closeButton: some View { CloseButton { dismiss() } }

    /// Fragt erst nach.
    private var deleteButton: some View {
        Button { confirmReset = true } label: { Image(systemName: "trash").accessibilityLabel(Text("Statistik löschen")) }
            .disabled(radio.allStats.isEmpty)
            .tip("Statistik löschen")
    }

    private func tile(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Gehörte Zeit je Tag.
    private func chart(_ days: [(day: Date, record: ListeningStats.Record)]) -> some View {
        let longest = days.map(\.record.seconds).max() ?? 0
        // Kurze Zeiten in Minuten, sonst stünde an der Achse nur „0 h“.
        let unit = longest >= 2 * 3600 ? 3600.0 : 60
        let chosen = selected.flatMap { date in days.first { Calendar.current.isDate($0.day, inSameDayAs: date) } }
        return VStack(alignment: .leading, spacing: 4) {
            Group {
                if let chosen {
                    Text(verbatim: "\(chosen.day.formatted(.dateTime.weekday().day().month())): \(listeningTime(chosen.record.seconds))")
                } else {
                    Text(unit == 60 ? "Minuten pro Tag" : "Stunden pro Tag")
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            Chart(days, id: \.day) { day in
                BarMark(x: .value("Tag", day.day, unit: .day), y: .value("Zeit", day.record.seconds / unit),
                        width: .ratio(days.count > 7 ? 0.7 : 0.45))
                    .foregroundStyle(Color.accentColor.opacity(chosen == nil || chosen?.day == day.day ? 1 : 0.4))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    .accessibilityLabel(day.day.formatted(.dateTime.weekday(.wide).day().month()))
                    .accessibilityValue(listeningTime(day.record.seconds))
            }
            .chartXSelection(value: $selected)
            // Rechts etwas Luft, sonst klebt der heutige Balken an den Zahlen der Achse.
            .chartXScale(range: .plotDimension(startPadding: 0, endPadding: 8))
            .chartXAxis {
                // Von heute an rückwärts beschriften, mittig unter dem Balken.
                let weekly = days.count > 7
                let labeled = stride(from: days.count - 1, through: weekly ? 3 : 0, by: weekly ? -7 : -1)
                    .map { days[$0].day.addingTimeInterval(12 * 3600) }
                AxisMarks(values: labeled) { _ in
                    AxisValueLabel(format: weekly ? .dateTime.day().month() : .dateTime.weekday(.abbreviated),
                                   anchor: .top, collisionResolution: .disabled)
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.1))
                    AxisValueLabel()
                }
            }
            .chartYScale(domain: 0...max(1, longest / unit))
            .frame(height: 130)
        }
        .padding(.vertical, 4)
    }
}

/// Schmaler Balken: Anteil am meistgehörten Sender.
private struct ShareBar: View {
    let share: Double

    var body: some View {
        GeometryReader { area in
            Capsule().fill(Color.accentColor).frame(width: max(4, area.size.width * min(1, share)))
        }
        .frame(height: 4)
        .background(Color.primary.opacity(0.08), in: Capsule())
        .accessibilityHidden(true)
    }
}

/// „3 Std. 20 Min.“ in der Sprache der App.
private func listeningTime(_ seconds: Double) -> String {
    let formatter = DateComponentsFormatter()
    formatter.allowedUnits = [.hour, .minute]
    formatter.unitsStyle = .abbreviated
    formatter.calendar?.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "de")
    return formatter.string(from: max(0, seconds)) ?? ""
}

/// Löschen beim Wischen nach links, wie in Mail: der Papierkorb auf Rot.
struct SwipeDeleteButton: View {
    var title: LocalizedStringKey = "Löschen"
    var role: ButtonRole? = .destructive
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) { Label(title, systemImage: "trash") }.tint(.red)
    }
}

/// Das X, das ein Blatt schließt.
struct CloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "xmark").accessibilityLabel(Text("Schließen")) }
    }
}

#if os(iOS)
extension View {
    /// Ein Blatt zum Ausfüllen, wie bei Apple: links das X zum Verwerfen, rechts der Haken. `title` liest VoiceOver vor.
    func formButtons(_ title: LocalizedStringKey, isValid: Bool, close: @escaping () -> Void, confirm: @escaping () -> Void) -> some View {
        toolbar {
            ToolbarItem(placement: .cancellationAction) { CloseButton(action: close) }
            ToolbarItem(placement: .confirmationAction) {
                Button(action: confirm) { Image(systemName: "checkmark").accessibilityLabel(Text(title)) }
                    .disabled(!isValid)
            }
        }
    }
}
#endif
