import Charts
import SmartRadioCore
import SwiftUI

// Sleep-Timer, „Nie wieder spielen“ und Statistik, auf Mac, iPhone und iPad.

extension SleepTimer.Goal {
    static let choices: [SleepTimer.Goal] = [.minutes(15), .minutes(30), .minutes(60), .endOfSong]

    var label: LocalizedStringKey {
        switch self {
        case .minutes(let minutes): "\(minutes) min"
        case .endOfSong: "Ende des Songs"
        }
    }
}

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
        ForEach(SleepTimer.Goal.choices, id: \.self) { goal in
            Button(goal.label) { radio.setSleepTimer(goal) }
        }
        if radio.sleepTimer != nil { Button("Ausschalten", role: .destructive) { radio.setSleepTimer(nil) } }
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
            .help("Sleep-Timer")
        #else
        // Kein `Menu`: Das verschluckt in der ständig neu gezeichneten Leiste manchmal die Berührung.
        Button { choosing = true } label: { label }
            .confirmationDialog("Sleep-Timer", isPresented: $choosing, titleVisibility: .visible) { SleepTimerChoices(radio: radio) }
        #endif
    }

    private var label: some View {
        HStack(spacing: 4) {
            Image(systemName: radio.sleepTimer == nil ? "moon" : "moon.fill")
            if let timer = radio.sleepTimer {
                Group {
                    if let left = radio.sleepRemaining { Text(formatDuration(left)) } else if timer.goal == .endOfSong { Text("Songende") }
                }
                .font(.caption.monospacedDigit())
                .lineLimit(1)
                .fixedSize()
            }
        }
        .foregroundStyle(radio.sleepTimer == nil ? Color.secondary : Color.accentColor)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Sleep-Timer"))
    }
}

/// Daumen hoch und runter für den laufenden Song. Runter nur, wenn solche Songs übersprungen werden.
struct SongRatingButtons: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View {
        let song = radio.currentSong
        let liked = song.map(radio.isFavorite) ?? false
        Button {
            if let song { radio.toggleFavorite(song) }
        } label: {
            Image(systemName: liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                .foregroundStyle(liked ? Color.accentColor : Color.secondary)
                .contentTransition(.symbolEffect(.replace))
                .barTouchArea()
        }
        .disabled(song == nil)
        .help(liked ? Text("Gefällt mir nicht mehr") : Text("Gefällt mir"))
        .accessibilityLabel(Text("Gefällt mir"))
        .accessibilityValue(liked ? Text("Ein") : Text("Aus"))
        if radio.skipsDisliked {
            let disliked = song.map(radio.isDisliked) ?? false
            Button {
                guard let song else { return }
                radio.toggleDislike(song)
                if !disliked { radio.nextTrack() }
            } label: {
                Image(systemName: disliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                    .foregroundStyle(disliked ? Color.accentColor : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .barTouchArea()
            }
            .disabled(song == nil)
            .help("Nie wieder spielen")
            .accessibilityLabel(Text("Nie wieder spielen"))
            .accessibilityValue(disliked ? Text("Ein") : Text("Aus"))
        }
    }
}

/// Einträge im Kontextmenü eines Songs.
/// Wie du einen Song bewertet hast.
enum SongRating { case none, liked, disliked }

/// Kleiner Daumen neben dem Titel in den Listen; ohne Bewertung nichts. Schriftgröße von außen.
struct SongRatingMark: View {
    let rating: SongRating

    var body: some View {
        switch rating {
        case .none: EmptyView()
        case .liked:
            Image(systemName: "hand.thumbsup.fill").foregroundStyle(.secondary)
                .accessibilityLabel(Text("Gefällt mir"))
        case .disliked:
            Image(systemName: "hand.thumbsdown.fill").foregroundStyle(.secondary)
                .accessibilityLabel(Text("Nie wieder spielen"))
        }
    }
}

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
                Label(disliked ? "Wieder spielen" : "Nie wieder spielen", systemImage: disliked ? "arrow.uturn.backward" : "hand.thumbsdown")
            }
        }
    }
}

/// Lieblingssongs: alle mit Daumen hoch, mit Link zum Song.
struct FavoriteSongsView: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @AppStorage(SettingsKey.songLinkTarget) private var songLink = SongLinkTarget.appleMusic
    @StateObject private var export = PlaylistExport()
    /// Als eigenes Blatt mit „Fertig“.
    var sheet = false

    var body: some View {
        let songs = radio.favoriteSongs.songs
        Group {
            if songs.isEmpty {
                ContentUnavailableView("Noch keine Lieblingssongs", systemImage: "hand.thumbsup",
                                       description: Text("Daumen hoch beim laufenden Song oder im Verlauf."))
            } else {
                List(songs) { entry in row(entry) }
            }
        }
        .navigationTitle("Lieblingssongs")
        .toolbar {
            // Nur mit Apple Music als Musik-App: Die Playlist liegt dort.
            if songLink == .appleMusic {
                ToolbarItem(placement: .primaryAction) {
                    Button { export.add(radio.favoriteSongs) } label: {
                        Label("Lieblingssongs zur Playlist hinzufügen", systemImage: "text.badge.plus")
                    }
                    .disabled(export.running || PlaylistExport.songs(radio.favoriteSongs).isEmpty)
                    .help("Lieblingssongs zur Playlist hinzufügen")
                }
            }
            if sheet { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
        .playlistExport(export)
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 420)
        #endif
    }

    /// Ohne erkannten Song nur über die Suche bei Spotify; Apple Music und Shazam brauchen den erkannten.
    private func link(_ entry: FavoriteSong) -> SongLink? {
        if let track = entry.track { return songLink.link(to: track) }
        guard songLink == .spotify else { return nil }
        return spotifySearch(title: entry.song.title, artist: entry.song.artist).map { SongLink(url: $0, target: .spotify) }
    }

    private func row(_ entry: FavoriteSong) -> some View {
        HStack(spacing: 10) {
            Group {
                if let artwork = entry.track?.artworkURL {
                    AsyncImage(url: artwork) { $0.resizable().scaledToFill() } placeholder: { Color.secondary.opacity(0.15) }
                } else {
                    Image(systemName: "music.note").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.secondary.opacity(0.12))
                }
            }
            .frame(width: pt(40), height: pt(40))
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.song.title).lineLimit(1)
                if let artist = entry.song.artist { Text(artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            .accessibilityElement(children: .combine)
            Spacer()
            if let link = link(entry) {
                Button { openURL(link.url) } label: { Image(systemName: "arrow.up.forward.square") }
                    .buttonStyle(.borderless)
                    .help(link.label)
                    .accessibilityLabel(Text(link.label))
            }
            Button { radio.removeFavorite(entry.song) } label: { Image(systemName: "hand.thumbsup.fill") }
                .buttonStyle(.borderless)
                .foregroundStyle(Color.accentColor)
                .help("Gefällt mir nicht mehr")
                .accessibilityLabel(Text("Gefällt mir nicht mehr"))
        }
        .contextMenu {
            Button("Gefällt mir nicht mehr") { radio.removeFavorite(entry.song) }
        }
    }
}

/// Songs, die übersprungen werden, mit der Möglichkeit, sie zurückzuholen.
struct DislikedSongsView: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View {
        let songs = radio.skipList.blocked
        Group {
            if songs.isEmpty {
                ContentUnavailableView("Keine Songs", systemImage: "hand.thumbsdown")
            } else {
                List(songs) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.song.title).lineLimit(1)
                            Text(entry.song.artist ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Button("Wieder spielen") { radio.forgetDislike(entry.song) }
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
        .navigationTitle("Nie wieder spielen")
    }
}

/// Öffnet die Lieblingssongs als Blatt.
struct FavoriteSongsButton: View {
    @State private var shown = LaunchOption.value("screenshotFavorites") == "1"

    var body: some View {
        Button { shown = true } label: { Label("Lieblingssongs", systemImage: "hand.thumbsup") }
            .sheet(isPresented: $shown) {
                NavigationStack { FavoriteSongsView(sheet: true) }
            }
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
        let total = radio.stats.total(days: period.days)
        // Nur kurz hineingehört: „0 min“ sagt nichts.
        let stations = total.topStations.filter { $0.seconds >= 60 }.prefix(10)
        NavigationStack {
            List {
                Section {
                    Picker("Zeitraum", selection: $period) { ForEach(Period.allCases) { Text($0.label).tag($0) } }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    HStack {
                        tile("Gehört", listeningTime(total.seconds))
                        tile("Übersprungen", listeningTime(total.skipped))
                    }
                    if let days = period.days { chart(radio.stats.recent(days)) }
                }
                if !stations.isEmpty {
                    Section("Sender") {
                        ForEach(stations, id: \.name) { station in
                            HStack {
                                Text(station.name).lineLimit(1)
                                Spacer()
                                Text(listeningTime(station.seconds)).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Statistik")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Löschen", role: .destructive) { confirmReset = true }.disabled(radio.stats.isEmpty)
                }
            }
            .confirmation("Statistik löschen?", isPresented: $confirmReset, message: "Das lässt sich nicht rückgängig machen.") {
                Button("Löschen", role: .destructive) { radio.resetStats() }
            }
        }
        #if os(macOS)
        .frame(width: 460, height: 480)
        #endif
    }

    private func tile(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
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

/// „3 Std. 20 Min.“ in der Sprache der App.
private func listeningTime(_ seconds: Double) -> String {
    let formatter = DateComponentsFormatter()
    formatter.allowedUnits = [.hour, .minute]
    formatter.unitsStyle = .abbreviated
    formatter.calendar?.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "de")
    return formatter.string(from: max(0, seconds)) ?? ""
}

/// Öffnet die Statistik als Blatt.
struct StatisticsButton: View {
    @State private var shown = LaunchOption.value("screenshotStats") == "1"

    var body: some View {
        Button { shown = true } label: { Label("Statistik", systemImage: "chart.bar") }
            .sheet(isPresented: $shown) { StatisticsView() }
    }
}
