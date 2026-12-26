import SmartRadioCore
import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.layoutWidth) private var layoutWidth
    @StateObject private var export = PlaylistExport()
    @AppStorage(SettingsKey.songLinkTarget) private var songLink: SongLinkTarget = .appleMusic
    @AppStorage(SettingsKey.historyFilter) private var filter: HistoryFilter = .all
    @AppStorage(SettingsKey.historySort) private var sort: HistorySort = .time

    /// Gespielte Songs mit dem gewählten Filter, in zeitlicher Folge (so kommen sie auch in die Playlist).
    private var filtered: [HistoryItem] { radio.history(filter) }

    /// Wie die Liste sie zeigt.
    private var shown: [HistoryItem] { sort.sorted(filtered) }

    /// Titel im Vorlauf; läuft am Live-Ende gerade keine Musik, trotzdem zeigen, wo gepuffert wird.
    private var upcomingWithBuffering: [TitleInfo] {
        // Lieblingssongs: nur, was schon lief.
        guard filter == .all else { return [] }
        var upcoming = radio.upcomingTitles
        if let live = radio.snapshot.titleEvents.last, live.isAd, let play = radio.snapshot.playTime,
           live.time > play + 0.5 {
            upcoming.insert(live, at: 0)
        }
        return upcoming
    }

    var body: some View {
        let upcoming = upcomingWithBuffering
        if radio.history.isEmpty && upcoming.isEmpty {
            ContentUnavailableView("Noch nichts gehört", systemImage: "clock",
                                   description: Text("Gespielte Titel erscheinen hier – mit Shazam-Infos, sobald erkannt."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                if !upcoming.isEmpty && !layoutWidth.isFlat {
                    Section("Im Vorlauf") {
                        // Nächster Titel zuletzt, direkt über „Gespielt“.
                        ForEach(upcoming) { event in
                            UpcomingRow(event: event, song: radio.song(at: event.time), playTime: radio.snapshot.playTime ?? 0,
                                        duration: radio.titleDuration(at: event.time)
                                            ?? (radio.snapshot.liveTime - event.time),
                                        buffering: event.time == radio.snapshot.titleEvents.last?.time,
                                        skipped: radio.willSkip(event), rating: event.isAd ? .none : radio.rating(event))
                                .contentShape(Rectangle())
                                .onTapGesture { radio.jump(to: event.time) }
                                .help("Hierhin springen")
                                .steadyContextMenu([event, radio.recognized[event.time]?.appleMusicURL, songLink, export.running,
                                                    radio.canRate(event), radio.isFavorite(event), radio.skipsDisliked, radio.isDisliked(event)]) {
                                    Button("Hierhin springen") { radio.jump(to: event.time) }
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
                if layoutWidth.isFlat {
                    // Flaches Fenster: ohne Überschrift, nur die Titel.
                    playedRows
                } else {
                    Section {
                        playedRows
                    } header: {
                        HStack {
                            Text(filter == .liked ? "Lieblingssongs" : "Gespielt")
                            Spacer()
                            if songLink == .appleMusic { playlistButton }
                            StatisticsButton().font(.system(size: pt(11))).buttonStyle(.borderless).padding(.leading, 12)
                            SteadyView(key: [filter.rawValue, sort.rawValue]) { filterMenu }
                                .padding(.leading, 12)
                        }
                    }
                }
            }
            .libraryListStyle()
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 10)
            #if os(macOS)      // auf dem iPad höbe langes Drücken die ganze Liste an; dort steht es bei jedem Titel
            .steadyContextMenu([songLink, export.running, !PlaylistExport.hasSongs(filtered)]) {
                exportMenuItem
                Button("Verlauf leeren") { radio.clearHistory() }
            }
            #endif
            .playlistExport(export)
        }
    }

    @ViewBuilder
    private var playlistButton: some View {
        if export.running {
            ProgressView().controlSize(.small)
        } else {
            Button { export.add(filtered) } label: {
                Label("Songs zur Playlist hinzufügen", systemImage: "text.badge.plus").font(.system(size: pt(11)))
            }
            .buttonStyle(.borderless)
            .disabled(!PlaylistExport.hasSongs(filtered))
            .help("Neue Songs zu „Meine Radio-Titel“ hinzufügen")
        }
    }

    /// Wie bei den Sendern, nur ohne Darstellung.
    private var filterMenu: some View {
        FilterMenuButton(active: filter != .all) {
            Picker(selection: $filter) {
                Text("Alle Songs").tag(HistoryFilter.all)
                Text("Nur Lieblingssongs").tag(HistoryFilter.liked)
            } label: { EmptyView() }
            .pickerStyle(.inline)
            .labelsHidden()

            Divider()

            Menu("Sortieroptionen") {
                Picker(selection: $sort) {
                    Text("Zuletzt gespielt").tag(HistorySort.time)
                    Text("Titel").tag(HistorySort.title)
                } label: { EmptyView() }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        }
    }

    /// Nur mit Apple Music als Musik-App: Die Playlist liegt dort.
    @ViewBuilder
    private var exportMenuItem: some View {
        if songLink == .appleMusic {
            Button("Songs zur Playlist hinzufügen") { export.add(filtered) }
                .disabled(export.running || !PlaylistExport.hasSongs(filtered))
        }
    }

    @ViewBuilder
    private var playedRows: some View {
                    if filter == .liked && shown.isEmpty {
                        Text("Noch keine Lieblingssongs").foregroundStyle(.secondary)
                    }
                    ForEach(shown) { item in
                        HistoryRow(item: item, jumpable: radio.canJump(to: item), current: radio.isCurrent(item), playing: radio.isPlayingSong(item),
                                   buffering: radio.isCurrent(item)
                                       && item.eventTime == radio.snapshot.titleEvents.last?.time,
                                   rating: radio.rating(item))
                            .contentShape(Rectangle())
                            .onTapGesture { if radio.canJump(to: item) { radio.jump(to: item.eventTime) } }
                            .help(radio.canJump(to: item) ? Text("Hierhin springen") : Text("Nicht mehr im Puffer"))
                            .steadyContextMenu([item, radio.canJump(to: item), songLink, radio.canRate(item), radio.isFavorite(item),
                                                radio.skipsDisliked, radio.isDisliked(item), export.running, !PlaylistExport.hasSongs(filtered)]) {
                                Button("Hierhin springen") { radio.jump(to: item.eventTime) }
                                    .disabled(!radio.canJump(to: item))
                                if let link = item.track.flatMap(songLink.link) {
                                    Link(link.label, destination: link.url)
                                }
                                AddToPlaylistItem(track: item.track, songLink: songLink, export: export)
                                if radio.canRate(item) {
                                    SongRatingMenuItems(liked: radio.isFavorite(item), dislikeEnabled: radio.skipsDisliked,
                                                        disliked: radio.isDisliked(item),
                                                        like: { radio.toggleFavorite(item) }, dislike: { radio.toggleDislike(item) })
                                }
                                Divider()
                                exportMenuItem
                                Button("Verlauf leeren") { radio.clearHistory() }
                            }
                    }
    }
}

/// Cover in „Im Vorlauf“ und „Gespielt“; das Symbol für „Sprache“ ist gleich breit, damit die Titel bündig stehen.
private let historyCoverSize: CGFloat = pt(60)

/// Wann der Titel drankommt; liegt er hinter der Wiedergabe, wurde er beim Springen ausgelassen.
func upcomingLabel(_ event: TitleInfo, playTime: Double, skipped: Bool = false) -> String {
    if skipped { return String(localized: "wird übersprungen") }
    return event.time > playTime ? String(localized: "in \(formatDuration(event.time - playTime))") : String(localized: "ausgelassen")
}

private struct UpcomingRow: View {
    let event: TitleInfo
    /// Von Shazam, sobald erkannt, sonst wie der Sender ihn schickt; `nil` ohne Musik.
    let song: NowPlaying?
    let playTime: Double
    /// Länge; beim gerade gepufferten Titel die bisher gepufferte Länge.
    let duration: Double
    /// Dieser Titel wird gerade gepuffert (Live-Ende).
    var buffering = false
    /// Auf „Gefällt mir nicht“.
    var skipped = false
    var rating: SongRating = .none

    var body: some View {
        HStack(spacing: 12) {
            if let song {
                ArtworkView(url: song.artworkURL, size: historyCoverSize)
            } else {
                Image(systemName: "play.circle")
                    .font(.system(size: pt(22)))
                    .foregroundStyle(.secondary)
                    .frame(width: historyCoverSize, height: pt(40))
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if buffering { BufferingDot() }
                    Text(song?.title ?? String(localized: "Sprache")).font(.system(size: pt(13), weight: .medium)).lineLimit(1)
                    SongRatingMark(rating: rating).font(.system(size: pt(10)))
                }
                Text(song?.subtitle ?? event.title).font(.system(size: pt(11))).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(upcomingLabel(event, playTime: playTime, skipped: skipped))
                .font(.system(size: pt(10)).monospacedDigit())
                .foregroundStyle(.secondary)
            DurationLabel(seconds: duration, running: buffering)
        }
        .opacity(skipped ? 0.5 : 1)
        .padding(.vertical, 2)
    }
}

/// Titellänge rechts in der Zeile; „…“ hinter noch laufenden Titeln.
private struct DurationLabel: View {
    let seconds: Double?
    var running = false

    var body: some View {
        Text(seconds.map { formatDuration($0) + (running ? " …" : "") } ?? (running ? "…" : ""))
            .font(.system(size: pt(12)).monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(width: pt(58), alignment: .trailing)
    }
}

/// Kleiner, sanft pulsierender roter Punkt: hier wird gerade gepuffert.
struct BufferingDot: View {
    var body: some View {
        Circle()
            .fill(Color.red)
            .frame(width: pt(7), height: pt(7))
            .modifier(Pulsing())
            .help("Wird gerade gepuffert")
    }
}

/// Das Gegenstück in „Gespielt“: Dieser Song ist gerade zu hören.
struct PlayingSymbol: View {
    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: pt(9)))
            .foregroundStyle(.primary)      // schwarz, im dunklen Modus weiß
            .modifier(Pulsing())
            .help("Läuft")
            .accessibilityHidden(true)
    }
}

private struct Pulsing: ViewModifier {
    @State private var dim = false

    func body(content: Content) -> some View {
        content
            .opacity(dim ? 0.3 : 1)
            .onAppear {
                guard !RadioController.isDemo else { return }      // auf Bildern in voller Farbe
                withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}

/// Blaues Zeichen für einen von Shazam erkannten Song; in den Beispieldaten nicht.
struct ShazamMark: View {
    var body: some View {
        if !RadioController.isDemo {
            Image(systemName: "shazam.logo.fill")
                .foregroundStyle(Color(red: 0.0, green: 0.53, blue: 1.0))
                .help("Von Shazam erkannt")
                .accessibilityLabel(Text("Von Shazam erkannt"))
        }
    }
}

private struct HistoryRow: View {
    let item: HistoryItem
    let jumpable: Bool
    let current: Bool
    /// Ist jetzt zu hören, also nicht angehalten.
    var playing = false
    /// Läuft gerade und wird zugleich noch gepuffert (Wiedergabe nahe Live).
    var buffering = false
    var rating: SongRating = .none
    @AppStorage(SettingsKey.songLinkTarget) private var songLink: SongLinkTarget = .appleMusic

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                ArtworkView(url: item.track?.artworkURL, size: historyCoverSize)
                if current {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.system(size: pt(18)))
                        .foregroundStyle(.white)
                        .frame(width: historyCoverSize, height: historyCoverSize)
                        .background(RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.45)))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if buffering { BufferingDot() }
                    if playing { PlayingSymbol() }
                    Text(item.title).font(.system(size: pt(13), weight: current ? .semibold : .medium)).lineLimit(1)
                    SongRatingMark(rating: rating).font(.system(size: pt(10)))
                }
                Text(item.subtitle).font(.system(size: pt(11))).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(item.date.formatted(date: .omitted, time: .shortened))
                Text(item.stationName)
            }
            .font(.system(size: pt(10)))
            .foregroundStyle(.secondary)
            // Ab hier feste Breiten, damit Shazam-Zeichen, Länge und Link in allen Zeilen bündig stehen.
            Group {
                if item.track != nil { ShazamMark() }
            }
            .frame(width: pt(18))
            DurationLabel(seconds: item.duration, running: item.duration == nil && current)
            Group {
                if let link = item.track.flatMap(songLink.link) {
                    Link(destination: link.url) { Image(systemName: "arrow.up.right.square").accessibilityLabel(Text(link.label)) }
                        .buttonStyle(.borderless)     // sonst löst auf dem iPad die ganze Zeile den Link aus
                        .help(link.label)
                }
            }
            .frame(width: pt(18))
        }
        .padding(.vertical, 2)
        .opacity(jumpable || current ? 1 : 0.55)
    }
}

struct AdsView: View {
    @EnvironmentObject private var radio: RadioController

    private func stats(spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            Stat(label: "Hinter Live", value: radio.hasStation ? formatDuration(radio.displayedDelay) : "—")
            Stat(label: "Gepuffert", value: formatDuration(radio.snapshot.shownBuffered))
            Stat(label: "Übersprungen",
                 value: "\(radio.snapshot.skips.count)× · \(formatDuration(radio.snapshot.skipsDuration))")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 0) {
                // Passt nicht alles nebeneinander, rückt der Abstand zusammen.
                ViewThatFits(in: .horizontal) {
                    stats(spacing: 32)
                    stats(spacing: 16)
                }
                Spacer(minLength: 8)
                ConnectionBadge(state: radio.connection)
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)

            List {
                Section("Übersprungen (\(radio.snapshot.skips.count))") {
                    if radio.snapshot.skips.isEmpty {
                        Text("Noch nichts").foregroundStyle(.secondary)
                    }
                    ForEach(radio.snapshot.skips.reversed(), id: \.lowerBound) { skip in
                        SkipRow(skip: skip, snapshot: radio.snapshot)
                    }
                }
                Section("Ereignisse") {
                    ForEach(radio.recentEvents.prefix(100)) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(entry.date.formatted(date: .omitted, time: .standard))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Text(entry.event.displayKind)
                                .font(.caption.bold())
                                .frame(width: pt(110), alignment: .leading)
                            Text(entry.event.displayDetail).lineLimit(1)
                        }
                    }
                }
            }
            .libraryListStyle()
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 10)
        }
    }
}

private struct Stat: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.title3.monospacedDigit()).lineLimit(1)
        }
    }
}

private struct SkipRow: View {
    let skip: ClosedRange<Double>
    let snapshot: EngineSnapshot

    var body: some View {
        HStack {
            Image(systemName: "megaphone").foregroundStyle(.red)
            Text("vor \(formatDuration(snapshot.liveTime - skip.lowerBound))").monospacedDigit()
            Text("· \(formatDuration(skip.upperBound - skip.lowerBound))").monospacedDigit()
            Spacer()
            Text(skipLabel(skip, snapshot)).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// „Sprache erkannt“, der Titel des Abschnitts oder allgemein „Sprache“.
func skipLabel(_ skip: ClosedRange<Double>, _ snapshot: EngineSnapshot) -> String {
    switch snapshot.label(of: skip) {
    case "Sprache": String(localized: "Sprache erkannt")
    case let title?: title
    case nil: String(localized: "Sprache")
    }
}

struct ConnectionBadge: View {
    let state: StreamState

    var body: some View {
        Label(text, systemImage: "circle.fill")
            .font(.caption)
            .foregroundStyle(color)
    }

    private var text: LocalizedStringKey {
        switch state {
        case .idle: "Getrennt"
        case .connecting: "Verbinde …"
        case .streaming: "Puffert"
        case .reconnecting(let s): "Neuverbindung in \(Int(s)) s"
        case .failed(let reason): "Fehler: \(reason)"
        case .unsupported(let format): format.isEmpty ? "Format nicht unterstützt" : "Format nicht unterstützt: \(format)"
        }
    }

    private var color: Color {
        switch state {
        case .streaming: .green
        case .connecting, .reconnecting: .orange
        case .idle, .failed, .unsupported: .red
        }
    }
}

/// Ereignisse in der Sprache der Oberfläche (die Protokolldatei bleibt bei den festen Kürzeln).
extension EngineEvent {
    var displayKind: String {
        switch self {
        case .note: String(localized: "Hinweis")
        case .title: String(localized: "Titel")
        case .station: String(localized: "event.station", defaultValue: "Sender")
        case .skipped: String(localized: "Übersprungen")
        case .segment(.opened): String(localized: "Sprache")
        case .segment(.closed): String(localized: "Musik")
        }
    }

    var displayDetail: String {
        switch self {
        case .note(let text, _):
            text
        case .title(let title, _), .station(let title, _):
            title
        case .segment(.opened(let s)):
            s.title == "Sprache" ? String(localized: "Sprache erkannt") : s.title
        case .segment(.closed(let s)):
            String(localized: "nach \(formatDuration(s.duration(liveTime: s.end ?? s.start)))")
        case .skipped(let from, let to, let title):
            // Der Titel ist das, was nach dem Sprung läuft, nicht das Übersprungene.
            title.isEmpty ? formatDuration(to - from)
                : String(localized: "\(formatDuration(to - from)) · weiter mit \(title)")
        }
    }
}
