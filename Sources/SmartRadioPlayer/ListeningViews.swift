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

/// Daumen runter für den laufenden Song; nur sichtbar, wenn solche Songs übersprungen werden.
struct DislikeButton: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View {
        if radio.skipsDisliked {
            let song = radio.currentSong
            let disliked = song.map(radio.isDisliked) ?? false
            Button {
                guard let song else { return }
                radio.toggleDislike(song)
                if !disliked { radio.nextTrack() }
            } label: {
                Image(systemName: disliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                    .foregroundStyle(disliked ? Color.accentColor : Color.secondary)
                    .barTouchArea()
            }
            .disabled(song == nil)
            .help("Nie wieder spielen")
            .accessibilityLabel(Text("Nie wieder spielen"))
        }
    }
}

/// Eintrag im Kontextmenü eines Songs.
struct DislikeMenuItem: View {
    let enabled: Bool
    let disliked: Bool
    let toggle: () -> Void

    var body: some View {
        if enabled {
            Button(action: toggle) {
                Label(disliked ? "Wieder spielen" : "Nie wieder spielen", systemImage: disliked ? "hand.thumbsup" : "hand.thumbsdown")
            }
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
        NavigationStack {
            List {
                Section {
                    Picker("Zeitraum", selection: $period) { ForEach(Period.allCases) { Text($0.label).tag($0) } }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    HStack {
                        tile("Gehört", listeningTime(total.seconds))
                        tile("Songs", total.songCount.formatted())
                        tile("Übersprungen", listeningTime(total.skipped))
                    }
                    if let days = period.days { chart(radio.stats.recent(days)) }
                }
                if !total.topSongs.isEmpty {
                    Section("Songs") {
                        ForEach(total.topSongs.prefix(10), id: \.song) { play in
                            HStack(spacing: 12) {
                                ArtworkView(url: play.artworkURL, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(play.song.title).lineLimit(1)
                                    Text(play.song.artist ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                count(play.count)
                            }
                        }
                    }
                    Section("Interpreten") {
                        ForEach(total.topArtists.prefix(10), id: \.name) { artist in
                            HStack {
                                Text(artist.name).lineLimit(1)
                                Spacer()
                                count(artist.count)
                            }
                        }
                    }
                }
                if !total.topStations.isEmpty {
                    Section("Sender") {
                        ForEach(total.topStations.prefix(10), id: \.name) { station in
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
        .frame(width: 460, height: 560)
        #endif
    }

    private func tile(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func count(_ n: Int) -> some View {
        Text(verbatim: "\(n)×").foregroundStyle(.secondary).monospacedDigit()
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
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: days.count > 7 ? 7 : 1)) { _ in
                    AxisValueLabel(format: days.count > 7 ? .dateTime.day().month() : .dateTime.weekday(.abbreviated), centered: days.count <= 7)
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
