import SmartRadioCore
import SwiftUI

/// Verlauf: Titel im Vorlauf (zum Hinspringen) und gespielte Titel.
struct PhoneHistoryView: View {
    @EnvironmentObject private var radio: RadioController
    @StateObject private var export = PlaylistExport()
    @AppStorage(SettingsKey.songLinkTarget) private var songLink: SongLinkTarget = .appleMusic
    @State private var showsStatistics = LaunchOption.value("screenshotStats") == "1"
    @AppStorage(SettingsKey.historyFilter) private var filter: HistoryFilter = .all
    @AppStorage(SettingsKey.historySort) private var sort: HistorySort = .time
    @Environment(\.dynamicTypeSize) private var typeSize
    private var large: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        NavigationStack {
            List {
                let upcoming = filter == .all ? radio.upcomingTitles : []
                if !upcoming.isEmpty {
                    Section("Im Vorlauf") {
                        ForEach(upcoming) { event in
                            let song = radio.song(at: event.time)
                            Button { radio.jump(to: event.time) } label: {
                                AdaptiveRow(large: large) {
                                    Artwork(url: song?.artworkURL, size: 66, corner: 9)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 4) {
                                            if event.time == radio.snapshot.titleEvents.last?.time { AboveShazam { BufferingDot() } }
                                            Text(song?.title ?? event.title).lineLimit(large ? 4 : 1)
                                            if !event.isAd { SongRatingMark(rating: radio.rating(event)).font(.caption) }
                                        }
                                        ArtistLine(artist: song?.subtitle ?? "", recognized: radio.canRate(event), large: large)
                                    }
                                    Spacer()
                                    Text(upcomingLabel(event, playTime: radio.snapshot.playTime ?? 0, skipped: radio.willSkip(event)))
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                .opacity(radio.willSkip(event) ? 0.5 : 1)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .steadyContextMenu([event, radio.recognized[event.time]?.appleMusicURL, songLink, export.running,
                                                radio.canRate(event), radio.isFavorite(event), radio.skipsDisliked, radio.isDisliked(event)]) {
                                AddToPlaylistItem(track: radio.recognized[event.time], songLink: songLink, export: export)
                                if radio.canRate(event) {
                                    SongRatingMenuItems(liked: radio.isFavorite(event), dislikeEnabled: radio.skipsDisliked,
                                                        disliked: radio.isDisliked(event),
                                                        like: { radio.toggleFavorite(event) }, dislike: { radio.toggleDislike(event) })
                                }
                            }
                        }
                    }
                }
                Section(filter == .liked ? "Lieblingssongs" : "Gespielt") {
                    if radio.history.isEmpty {
                        Text("Gespielte Titel erscheinen hier – mit Shazam-Infos, sobald erkannt.")
                            .foregroundStyle(.secondary)
                    } else if filter == .liked && filtered.isEmpty {
                        Text("Noch keine Lieblingssongs").foregroundStyle(.secondary)
                    }
                    ForEach(sort.sorted(filtered)) { item in
                        historyRow(item)
                    }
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
                    SteadyView(key: [songLink, export.running, !PlaylistExport.hasSongs(filtered), sort.rawValue, filter.rawValue]) { moreMenu }
                }
            }
        }
    }

    private var filterMenu: some View {
        Menu {
            Toggle(isOn: $filter.chosen(.all)) { Label("Alle Songs", systemImage: "music.note") }
            Divider()
            Toggle(isOn: $filter.chosen(.liked)) { Label("Lieblingssongs", systemImage: "hand.thumbsup") }
        } label: { FilterIcon(active: filter != .all) }
    }

    private var moreMenu: some View {
        Menu {
            if songLink == .appleMusic {
                Button { export.add(filtered) } label: {
                    Label("Songs zur Playlist hinzufügen", systemImage: "text.badge.plus")
                }
                .disabled(export.running || !PlaylistExport.hasSongs(filtered))
            }
            Button { showsStatistics = true } label: { Label("Statistik", systemImage: "chart.bar") }
            Button(role: .destructive) { radio.clearHistory() } label: { Label("Verlauf leeren", systemImage: "trash") }
            Divider()
            Toggle("Zuletzt gespielt", isOn: $sort.chosen(.time))
            Toggle("Titel", isOn: $sort.chosen(.title))
        } label: { Image(systemName: "ellipsis").accessibilityLabel(Text("Weitere")) }
    }

    /// Gespielte Songs mit dem gewählten Filter, in zeitlicher Folge (so kommen sie auch in die Playlist).
    private var filtered: [HistoryItem] { radio.history(filter) }

    private func historyRow(_ item: HistoryItem) -> some View {
        let jumpable = radio.canJump(to: item)
        let current = radio.isCurrent(item)
        let playing = radio.isPlayingSong(item)
        let buffering = current && item.eventTime == radio.snapshot.titleEvents.last?.time
        return Button { if jumpable { radio.jump(to: item.eventTime) } } label: {
            AdaptiveRow(large: large) {
                Artwork(url: item.track?.artworkURL ?? (current ? radio.nowPlaying.artworkURL : nil), size: 66, corner: 9)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        if buffering || playing {
                            AboveShazam {
                                HStack(spacing: 3) {
                                    if buffering { BufferingDot() }
                                    if playing { PlayingSymbol() }
                                }
                                .fixedSize()
                                .scaleEffect(buffering && playing ? 0.7 : 1)     // zu zweit so breit wie das Shazam-Zeichen
                            }
                        }
                        Text(item.title).fontWeight(current ? .semibold : .regular).lineLimit(large ? 4 : 1)
                        SongRatingMark(rating: radio.rating(item)).font(.caption)
                    }
                    ArtistLine(artist: item.subtitle, recognized: item.track != nil, large: large)
                }
                Spacer()
                VStack(alignment: large ? .leading : .trailing, spacing: 2) {
                    Text(item.date.formatted(date: .omitted, time: .shortened))
                    if let d = item.duration { Text(formatDuration(d)).monospacedDigit() }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .opacity(jumpable || current ? 1 : 0.55)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(playing ? Text("Läuft") : Text(verbatim: ""))
        .steadyContextMenu([item, jumpable, songLink, export.running, radio.canRate(item), radio.isFavorite(item), radio.skipsDisliked, radio.isDisliked(item)]) {
            Button { radio.jump(to: item.eventTime) } label: { Label("Hierhin springen", systemImage: "play") }
                .disabled(!jumpable)
            if let link = item.track.flatMap(songLink.link) {
                Link(destination: link.url) { Label(link.label, systemImage: "music.note") }
            }
            AddToPlaylistItem(track: item.track, songLink: songLink, export: export)
            if radio.canRate(item) {
                SongRatingMenuItems(liked: radio.isFavorite(item), dislikeEnabled: radio.skipsDisliked, disliked: radio.isDisliked(item),
                                    like: { radio.toggleFavorite(item) }, dislike: { radio.toggleDislike(item) })
            }
        }
    }

}

/// Zeichen vor dem Titel, so breit wie das Shazam-Zeichen in der Zeile darunter: Beide stehen mittig übereinander, die Texte bündig.
private struct AboveShazam<Symbol: View>: View {
    @ViewBuilder let symbol: Symbol

    var body: some View {
        Image(systemName: "shazam.logo.fill").font(.caption).hidden().overlay { symbol }
    }
}

/// Künstler, davor das Shazam-Zeichen, wenn der Song erkannt ist. Nicht in einer eigenen Spalte: Dort fiele jede Lücke auf.
private struct ArtistLine: View {
    let artist: String
    let recognized: Bool
    let large: Bool

    var body: some View {
        HStack(spacing: 4) {
            if recognized { ShazamMark() }
            Text(artist).foregroundStyle(.secondary).lineLimit(large ? 3 : 1)
        }
        .font(.caption)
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
                Section("Übersprungen (\(radio.snapshot.skips.count))") {
                    if radio.snapshot.skips.isEmpty { Text("Noch nichts").foregroundStyle(.secondary) }
                    ForEach(radio.snapshot.skips.reversed(), id: \.lowerBound) { skip in
                        AdaptiveRow(large: large, spacing: 8) {
                            HStack {
                                Image(systemName: radio.snapshot.label(of: skip) == "Sprache" ? "waveform" : "megaphone")
                                    .foregroundStyle(.red)
                                    .accessibilityHidden(true)
                                Text(skipLabel(skip, radio.snapshot)).lineLimit(large ? 3 : 1)
                            }
                            Spacer()
                            Text(formatDuration(skip.upperBound - skip.lowerBound))
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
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
