import SmartRadioCore
import SwiftUI

/// Verlauf: Titel im Vorlauf (zum Hinspringen) und gespielte Titel.
struct PhoneHistoryView: View {
    @EnvironmentObject private var radio: RadioController
    @ObservedObject private var export = PlaylistExport.shared
    @AppStorage(SettingsKey.songLinkTarget) private var songLink: SongLinkTarget = .appleMusic
    @State private var showsStatistics = LaunchOption.value("screenshotStats") == "1"
    @State private var asksToClear = false
    @AppStorage(SettingsKey.historyFilter) private var filter: HistoryFilter = .all
    @AppStorage(SettingsKey.historySort) private var sort: HistorySort = .time
    @Environment(\.dynamicTypeSize) private var typeSize
    private var large: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        NavigationStack {
            List {
                let upcoming = radio.upcoming(filter)
                if !upcoming.isEmpty {
                    Section {
                        ForEach(upcoming) { event in
                            let song = radio.song(at: event.time)
                            let menu = SongMenu(.upcoming(event), radio: radio, songLink: songLink, export: export)
                            Button { radio.jump(to: event.time) } label: {
                                AdaptiveRow(large: large) {
                                    Artwork(url: song?.artworkURL, size: 66, placeholder: event.isAd ? "megaphone" : "music.note", corner: 9)
                                        .ratingInMargin(event.isAd ? .none : radio.rating(event)).padding(.leading, 6).accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                                            if radio.isBuffering(event) { BeforeTitle { BufferingDot() }.accessibilityHidden(true) }
                                            FullName(name: song?.title ?? String(localized: "Sprache"), shortened: !large)
                                            if radio.canRate(event) { ShazamMark().font(.footnote) }
                                        }
                                        let subtitle = song?.subtitle ?? event.title
                                        if !subtitle.isEmpty { ArtistLine(artist: subtitle, shortened: !large) }
                                        if subtitle != radio.station.name { StationLine(station: radio.station.name, large: large) }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    RowTimes(large: large) {
                                        if let label = upcomingLabel(event, playTime: radio.snapshot.playTime ?? 0, skipped: radio.willSkip(event)) { Text(label) }
                                    }
                                    SongMenuPlace()
                                }
                                .opacity(radio.willSkip(event) ? 0.5 : 1)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityValue(spokenState(radio.isBuffering(event) ? String(localized: "Wird gerade gepuffert") : nil, rating: event.isAd ? .none : radio.rating(event)))
                            .songMenuButton(menu)
                            .songMenu(menu)
                        }
                    } header: {
                        Text("Im Vorlauf")
                    }
                }
                let (here, elsewhere) = radio.bySelectedStation(filtered)
                if !here.isEmpty {
                    Section("Gespielt") {
                        ForEach(sort.sorted(here)) { historyRow($0) }
                    }
                }
                if !elsewhere.isEmpty {
                    Section("Andere Sender") {
                        ForEach(sort.sorted(elsewhere)) { historyRow($0) }
                    }
                }
            }
            .overlay {
                if filtered.isEmpty && radio.upcoming(filter).isEmpty {
                    if radio.history.isEmpty { EmptyList.history } else { EmptyList.favoriteSongs }
                }
            }
            .navigationTitle("Verlauf")
            .playlistExport(export)
            // Nicht im Menü selbst: Mit ihm verschwände auch das Blatt.
            .sheet(isPresented: $showsStatistics) { StatisticsView() }
            .toolbar {
                // Wie bei den Sendern.
                ToolbarItemGroup(placement: .topBarTrailing) {
                    SteadyView(key: [filter.rawValue]) { filterMenu }
                    SteadyView(key: [songLink, export.running, !PlaylistExport.hasSongs(radio.playlistSongs(filter)), sort.rawValue, filter.rawValue]) { moreMenu }
                        .clearHistoryDialog($asksToClear, radio: radio)
                }
            }
        }
    }

    private var filterMenu: some View {
        Menu {
            HistoryFilterItems(filter: $filter)
        } label: { FilterIcon(active: filter != .all) }
    }

    private var moreMenu: some View {
        Menu {
            HistoryMoreItems(radio: radio, filter: filter, hasSongs: PlaylistExport.hasSongs(radio.playlistSongs(filter)), export: export, sort: $sort, showsStatistics: $showsStatistics,
                             asksToClear: $asksToClear)
        } label: { Image(systemName: "ellipsis").accessibilityLabel(Text("Weitere")) }
    }

    /// Gespielte Songs mit dem gewählten Filter, in zeitlicher Folge (so kommen sie auch in die Playlist).
    private var filtered: [HistoryItem] { radio.history(filter) }

    /// VoiceOver nennt erst den Titel, dann das hier; der Daumen vor dem Cover stünde sonst vor dem Titel.
    private func spokenState(_ state: String?, rating: SongRating) -> Text {
        let liked: String? = switch rating {
        case .none: nil
        case .liked: String(localized: "Gefällt mir")
        case .disliked: String(localized: "Gefällt mir nicht")
        }
        return Text(verbatim: [state, liked].compactMap(\.self).joined(separator: ", "))
    }

    private func historyRow(_ item: HistoryItem) -> some View {
        let jumpable = radio.canJump(to: item)
        let current = radio.isCurrent(item)
        let playing = radio.isPlayingSong(item)
        let menu = SongMenu(.played(item), radio: radio, songLink: songLink, export: export)
        return Button { if jumpable { radio.jump(to: item.eventTime) } } label: {
            AdaptiveRow(large: large) {
                Artwork(url: item.track?.artworkURL ?? (current ? radio.nowPlaying.artworkURL : nil), size: 66, corner: 9)
                    .ratingInMargin(radio.rating(item)).padding(.leading, 6).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if playing { BeforeTitle { PlayingSymbol() } }
                        FullName(name: item.title, shortened: !large).fontWeight(current ? .semibold : .regular)
                        if item.track != nil { ShazamMark().font(.footnote) }
                    }
                    ArtistLine(artist: item.subtitle, shortened: !large)
                    if let station = item.stationLine { StationLine(station: station, large: large) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                RowTimes(large: large) {
                    Text(item.date.formatted(date: .omitted, time: .shortened))
                    if let d = item.duration { Text(formatDuration(d)) }
                }
                SongMenuPlace()
            }
            .opacity(jumpable || current ? 1 : 0.55)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(spokenState(playing ? String(localized: "Läuft") : nil, rating: radio.rating(item)))
        .songMenuButton(menu)
        .songMenu(menu)
    }

}

/// Rechts in der Zeile: die Zeiten.
private struct RowTimes<Times: View>: View {
    let large: Bool
    @ViewBuilder let times: Times
    @ScaledMetric(relativeTo: .caption) private var timeWidth = 48.0

    var body: some View {
        VStack(alignment: large ? .leading : .trailing, spacing: 2) { times }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            // „wird übersprungen“ braucht zwei Zeilen.
            .multilineTextAlignment(large ? .leading : .trailing)
            .lineLimit(2)
            .minimumScaleFactor(0.75)
            .frame(width: large ? nil : timeWidth, alignment: .trailing)
    }
}

/// Was die App gefunden und getan hat.
struct NoMusicView: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.dynamicTypeSize) private var typeSize
    private var large: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    AdaptiveRow(large: large, spacing: 8) {
                        stat("Hinter Live", radio.hasStation ? formatDuration(radio.displayedDelay) : "—")
                        stat("Gepuffert", formatDuration(radio.snapshot.shownBuffered))
                        stat("Übersprungen", "\(radio.snapshot.skips.count)× · \(formatDuration(radio.snapshot.skipsDuration))")
                    }
                }
                if !radio.snapshot.skips.isEmpty {
                    Section("Übersprungen (\(radio.snapshot.skips.count))") {
                        ForEach(radio.snapshot.skips.reversed(), id: \.lowerBound) { skip in
                            AdaptiveRow(large: large, spacing: 8) {
                                HStack {
                                    Image(systemName: "waveform")
                                        .foregroundStyle(.red)
                                        .accessibilityHidden(true)
                                    Text("Sprache erkannt").lineLimit(large ? 3 : 1)
                                }
                                Spacer()
                                Text(formatDuration(skip.upperBound - skip.lowerBound))
                                    .monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !radio.recentEvents.isEmpty {
                    Section("Ereignisse") {
                        ForEach(radio.recentEvents.prefix(100)) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(entry.event.displayKind).font(.caption.bold())
                                    Spacer()
                                    Text(entry.date.formatted(date: .omitted, time: .standard))
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                Text(entry.event.displayDetail).font(.subheadline).lineLimit(2)
                            }
                        }
                    }
                }
            }
            .overlay {
                if radio.snapshot.skips.isEmpty && radio.recentEvents.isEmpty { EmptyList.speech }
            }
            .navigationTitle("Sprache")
        }
    }

    private func stat(_ label: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(large ? 2 : 1)
            Text(value).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
