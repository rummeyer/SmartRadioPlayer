import SmartRadioCore
import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.layoutWidth) private var layoutWidth
    @ObservedObject private var export = PlaylistExport.shared
    @AppStorage(SettingsKey.songLinkTarget) private var songLink: SongLinkTarget = .appleMusic
    @AppStorage(SettingsKey.historyFilter) private var filter: HistoryFilter = .all
    @AppStorage(SettingsKey.historySort) private var sort: HistorySort = .time
    @State private var showsStatistics = LaunchOption.value("screenshotStats") == "1"
    @State private var asksToClear = false

    /// Gespielte Songs mit dem gewählten Filter, in zeitlicher Folge (so kommen sie auch in die Playlist).
    private var filtered: [HistoryItem] { radio.history(filter) }

    /// Titel im Vorlauf; läuft am Live-Ende gerade keine Musik, trotzdem zeigen, wo gepuffert wird.
    private var upcomingWithBuffering: [TitleInfo] {
        var upcoming = radio.upcoming(filter)
        if filter == .all, let live = radio.snapshot.titleEvents.last, live.isAd, let play = radio.snapshot.playTime,
           live.time > play + 0.5 {
            upcoming.insert(live, at: 0)
        }
        return upcoming
    }

    var body: some View {
        let upcoming = upcomingWithBuffering
        let filtered = filtered      // einmal je Takt: Der Filter geht durch den ganzen Verlauf
        VStack(spacing: 0) {
            if !layoutWidth.isFlat { header(filtered) }
            list(upcoming: upcoming, filtered: filtered)
        }
        .playlistExport(export)
        // Nicht im Menü selbst: Mit ihm verschwände auch das Blatt.
        .sheet(isPresented: $showsStatistics) { StatisticsView().showsTips() }
    }

    /// Wie bei den Sendern: bleibt beim Blättern oben stehen.
    private func header(_ filtered: [HistoryItem]) -> some View {
        HStack(spacing: 10) {
            Text("Verlauf").font(.headline)
            Spacer()
            SteadyView(key: [filter.rawValue]) {
                RoundMenuButton(active: filter != .all) { HistoryFilterItems(filter: $filter) }
            }
            SteadyView(key: [songLink, export.running, !PlaylistExport.hasSongs(radio.playlistSongs(filter)), sort.rawValue, filter.rawValue]) {
                RoundMenuButton(icon: "ellipsis", help: "Weitere") {
                    HistoryMoreItems(radio: radio, filter: filter, hasSongs: PlaylistExport.hasSongs(radio.playlistSongs(filter)), export: export, sort: $sort, showsStatistics: $showsStatistics,
                                     asksToClear: $asksToClear)
                }
            }
            .asksToClearHistory($asksToClear, radio: radio)
        }
        .font(.system(size: pt(12)))
        .padding(.horizontal, 22)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    private func list(upcoming: [TitleInfo], filtered: [HistoryItem]) -> some View {
        List {
            if !upcoming.isEmpty && !layoutWidth.isFlat {
                Section {
                    // Nächster Titel zuletzt, direkt über „Gespielt“.
                    ForEach(upcoming) { event in
                        UpcomingRow(event: event, song: radio.song(at: event.time), playTime: radio.snapshot.playTime ?? 0,
                                    duration: radio.titleDuration(at: event.time)
                                        ?? (radio.snapshot.liveTime - event.time),
                                    buffering: radio.isBuffering(event),
                                    skipped: radio.willSkip(event), recognized: radio.canRate(event),
                                    link: radio.recognized[event.time].flatMap(songLink.link), rating: event.isAd ? .none : radio.rating(event),
                                    station: radio.station.name, showsStation: !layoutWidth.isCompact)
                            .contentShape(Rectangle())
                            .onTapGesture { radio.jump(to: event.time) }
                            .tip("Hierhin springen")
                            .songMenu(event, radio: radio, songLink: songLink, export: export)
                    }
                } header: {
                    Text("Im Vorlauf")
                }
            }
            if layoutWidth.isFlat {
                // Flaches Fenster: ohne Überschrift, nur die Titel.
                if filtered.isEmpty { emptyText } else { playedRows(filtered) }
            } else {
                let (here, elsewhere) = radio.bySelectedStation(filtered)
                if !here.isEmpty || elsewhere.isEmpty && (filter == .all || upcoming.isEmpty) {
                    Section {
                        if here.isEmpty { emptyText } else { playedRows(here) }
                    } header: {
                        Text("Gespielt")
                    }
                }
                if !elsewhere.isEmpty {
                    Section("Andere Sender") { playedRows(elsewhere) }
                }
            }
        }
        .libraryListStyle()
        .scrollContentBackground(.hidden)
        // Überschrift und Listen bündig; die Liste rückt auf dem iPad weiter ein.
        #if os(macOS)
        .padding(.horizontal, 7)
        #else
        .padding(.horizontal, 2)
        #endif
    }

    private var emptyText: some View {
        Text(radio.history.isEmpty ? "Gespielte Titel erscheinen hier – mit Shazam-Infos, sobald erkannt." : "Noch keine Lieblingssongs")
            .foregroundStyle(.secondary)
    }

    private func playedRows(_ items: [HistoryItem]) -> some View {
        ForEach(sort.sorted(items)) { item in
            HistoryRow(item: item, jumpable: radio.canJump(to: item), current: radio.isCurrent(item), playing: radio.isPlayingSong(item),
                       rating: radio.rating(item), showsStation: !layoutWidth.isCompact)
                .contentShape(Rectangle())
                .onTapGesture { if radio.canJump(to: item) { radio.jump(to: item.eventTime) } }
                .tip(radio.canJump(to: item) ? Text("Hierhin springen") : Text("Nicht mehr im Puffer"))
                .songMenu(item, radio: radio, songLink: songLink, export: export)
        }
    }
}

extension View {
    /// Kontextmenü eines Songs im Vorlauf, überall gleich.
    func songMenu(_ event: TitleInfo, radio: RadioController, songLink: SongLinkTarget, export: PlaylistExport) -> some View {
        let track = radio.recognized[event.time]
        return steadyContextMenu([event, track?.appleMusicURL, songLink, export.running,
                                  radio.canRate(event), radio.isFavorite(event), radio.skipsDisliked, radio.isDisliked(event)]) {
            JumpItem { radio.jump(to: event.time) }
            AddToPlaylistItem(track: track, songLink: songLink, export: export)
            radio.ratingItems(event)
        }
    }

    /// Kontextmenü eines gespielten Songs, überall gleich.
    func songMenu(_ item: HistoryItem, radio: RadioController, songLink: SongLinkTarget, export: PlaylistExport) -> some View {
        let jumpable = radio.canJump(to: item)
        return steadyContextMenu([item, jumpable, songLink, export.running,
                                  radio.canRate(item), radio.isFavorite(item), radio.skipsDisliked, radio.isDisliked(item)]) {
            JumpItem { radio.jump(to: item.eventTime) }.disabled(!jumpable)
            if let link = item.track.flatMap(songLink.link) {
                Link(destination: link.url) { Label(link.label, systemImage: "music.note") }
            }
            AddToPlaylistItem(track: item.track, songLink: songLink, export: export)
            radio.ratingItems(item)
        }
    }
}

private struct JumpItem: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Label("Hierhin springen", systemImage: "play") }
    }
}

/// Das Filter-Menü des Verlaufs, überall gleich.
struct HistoryFilterItems: View {
    @Binding var filter: HistoryFilter

    var body: some View {
        Toggle(isOn: $filter.chosen(.all)) { Label("Alle Songs", systemImage: "music.note") }
        Divider()
        Toggle(isOn: $filter.chosen(.liked)) { Label("Lieblingssongs", systemImage: "hand.thumbsup") }
    }
}

/// Das ⋯-Menü des Verlaufs, überall gleich: oben, was man tun kann, darunter die Reihenfolge.
struct HistoryMoreItems: View {
    /// Nicht beobachtet: Sonst baute jeder Takt des Players das offene Menü neu auf, und mancher Tipp ginge verloren.
    let radio: RadioController
    @AppStorage(SettingsKey.songLinkTarget) private var songLink: SongLinkTarget = .appleMusic
    /// Nicht die Songs selbst: Das Menü baut sich nicht bei jedem neuen auf, sie wären beim Tippen veraltet.
    let filter: HistoryFilter
    let hasSongs: Bool
    let export: PlaylistExport
    @Binding var sort: HistorySort
    @Binding var showsStatistics: Bool
    @Binding var asksToClear: Bool

    var body: some View {
        // Nur mit Apple Music als Musik-App: Die Playlist liegt dort.
        if songLink == .appleMusic {
            Button { export.add(radio.playlistSongs(filter)) } label: { Label("Zur Playlist hinzufügen", systemImage: "text.badge.plus") }
                .disabled(export.running || !hasSongs)
        }
        Button { showsStatistics = true } label: { Label("Statistik", systemImage: "chart.bar") }
        Divider()
        SortMenu {
            Toggle("Name", isOn: $sort.chosen(.title))
            Toggle("Künstler:in", isOn: $sort.chosen(.artist))
            Toggle("Letztes Abspieldatum", isOn: $sort.chosen(.time))
        }
        Divider()
        Button(role: .destructive) { asksToClear = true } label: { Label("Verlauf löschen", systemImage: "trash") }
    }
}

extension View {
    /// Die Rückfrage zu „Verlauf löschen“, am Menüknopf: So erscheint sie ab iOS 26 wie in Apple Music als Blase darüber,
    /// daneben tippen schließt sie.
    @ViewBuilder
    func asksToClearHistory(_ isPresented: Binding<Bool>, radio: RadioController) -> some View {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .pad {
            // Der Knopf liegt hier nicht in der Leiste des Systems, die Rückfrage erschiene daneben. Von knapp
            // über dem Knopf aus nach unten geöffnet, verdeckt sie ihn.
            popover(isPresented: isPresented, attachmentAnchor: .point(UnitPoint(x: 0.5, y: -0.35)), arrowEdge: .top) {
                ClearHistoryQuestion { radio.clearHistory() }
            }
        } else {
            clearHistoryDialog(isPresented, radio: radio)
        }
        #else
        clearHistoryDialog(isPresented, radio: radio)
        #endif
    }

    private func clearHistoryDialog(_ isPresented: Binding<Bool>, radio: RadioController) -> some View {
        confirmationDialog("Möchtest du den Verlauf wirklich löschen?", isPresented: isPresented, titleVisibility: .visible) {
            Button("Verlauf löschen", role: .destructive) { radio.clearHistory() }
        }
    }
}

#if os(iOS)
/// Sieht aus wie die Rückfragen des Systems.
private struct ClearHistoryQuestion: View {
    let clear: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Möchtest du den Verlauf wirklich löschen?")
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
            Button(role: .destructive) {
                clear()
                dismiss()
            } label: {
                Text("Verlauf löschen")
                    .fontWeight(.medium)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(.fill.secondary, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .padding(.top, 6)
        .frame(width: 270)
    }
}
#endif

/// Cover in „Im Vorlauf“ und „Gespielt“; das Symbol für „Sprache“ ist gleich breit, damit die Titel bündig stehen.
private let historyCoverSize: CGFloat = pt(60)

/// Rechts in der Zeile: die Zeit über der Länge, daneben die Zeichen des Songs, in schmalen Fenstern wie auf dem iPhone
/// darunter. Feste Breiten, damit alles in „Im Vorlauf“ und „Gespielt“ genau untereinander steht.
private struct RowEnd<Times: View>: View {
    let icons: SongIcons
    let wide: Bool
    @ViewBuilder let times: Times

    var body: some View {
        let layout = wide ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(alignment: .trailing, spacing: 6))
        layout {
            VStack(alignment: .trailing, spacing: 2) { times }
                .font(.system(size: pt(11)).monospacedDigit())
                .foregroundStyle(.secondary)
                // „wird übersprungen“ braucht zwei Zeilen.
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .frame(width: pt(70), alignment: .trailing)
            icons.font(.system(size: pt(13)))
        }
    }
}

/// Die Zeichen eines Songs nebeneinander, überall gleich: Daumen, Shazam und die Note, die ihn in der Musik-App öffnet.
/// Schriftgröße von außen.
struct SongIcons: View {
    let rating: SongRating
    let recognized: Bool
    let link: SongLink?
    /// Jedes Zeichen behält seinen Platz, auch wenn es fehlt: So stehen die Zeiten daneben untereinander.
    var keepsPlaces = false
    /// Hält der Note nur den Platz frei; sie liegt mit `songNote` über der Zeile.
    var linkOnTop = false
    @ScaledMetric(relativeTo: .caption) private var width = pt(18)

    var body: some View {
        if keepsPlaces || rating != .none || recognized {
            HStack(spacing: linkOnTop ? 0 : 6) {      // auf dem iPhone enger: Der Platz fehlt sonst dem Titel
                if keepsPlaces || rating != .none { place { SongRatingMark(rating: rating) } }
                if keepsPlaces || recognized {
                    // Auf Bildern fehlt das Zeichen, dann auch sein Platz.
                    if !RadioController.isDemo { place { if recognized { ShazamMark() } } }
                    place {
                        if let link {
                            if linkOnTop {
                                Image(systemName: "music.note.list").hidden().anchorPreference(key: NotePlace.self, value: .bounds) { $0 }
                            } else {
                                SongNote(link: link)
                            }
                        }
                    }
                }
            }
        }
    }

    private func place(@ViewBuilder _ icon: () -> some View) -> some View {
        ZStack { icon() }.frame(width: width)      // `Group` fiele leer samt Breite weg
    }
}

/// Die Note, wie im Player: öffnet den Song in der Musik-App.
private struct SongNote: View {
    let link: SongLink

    var body: some View {
        Link(destination: link.url) {
            Image(systemName: "music.note.list")
                .foregroundStyle(Color.secondary)     // `.secondary` allein wäre im Link ein blasses Blau
                .accessibilityLabel(Text(link.label))
                // Größer als das Zeichen: Daneben getippt spränge der Player zum Song.
                .padding(10)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)     // sonst löst auf dem iPad die ganze Zeile den Link aus
        .padding(-10)
        .tip(link.label)
    }
}

private struct NotePlace: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

extension View {
    /// Legt die Note über eine Zeile, die selbst ein Knopf ist: In ihm bekäme sie keinen Tipp ab.
    func songNote(_ link: SongLink?) -> some View {
        overlayPreferenceValue(NotePlace.self) { place in
            if let link, let place {
                GeometryReader { geo in
                    let frame = geo[place]
                    SongNote(link: link).font(.footnote).position(x: frame.midX, y: frame.midY)
                }
            }
        }
    }
}

/// Zeichen vor dem Titel, mittig auf seiner Zeile.
struct BeforeTitle<Symbol: View>: View {
    @ViewBuilder let symbol: Symbol

    var body: some View {
        Image(systemName: "play.fill").font(.system(size: pt(11))).hidden().overlay { symbol }
    }
}

/// Der Interpret unter dem Titel.
struct ArtistLine: View {
    let artist: String
    var font: Font = .caption

    var body: some View {
        FullName(name: artist).font(font).foregroundStyle(.secondary)
    }
}

private let artistFont = Font.system(size: pt(11))

/// Der Sender unter dem Interpreten.
struct StationLine: View {
    let station: String
    var large = false
    var font: Font = .caption

    var body: some View {
        Text(station).font(font).foregroundStyle(.secondary).lineLimit(large ? 3 : 1)
    }
}

/// Der Sender als eigene Spalte, wo genug Platz ist.
private struct StationColumn: View {
    let station: String

    var body: some View {
        StationLine(station: station, font: artistFont).frame(width: pt(130), alignment: .leading)
    }
}

/// Wann der Titel drankommt; liegt sein Anfang hinter der Wiedergabe, läuft er schon und wird noch gepuffert.
func upcomingLabel(_ event: TitleInfo, playTime: Double, skipped: Bool = false) -> String {
    if skipped { return String(localized: "wird übersprungen") }
    if event.time > playTime { return String(localized: "in \(formatDuration(event.time - playTime))") }
    return String(localized: "wird gepuffert")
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
    var recognized = false
    var link: SongLink?
    var rating: SongRating = .none
    let station: String
    /// Wie bei `HistoryRow`.
    var showsStation = true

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
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if buffering { BeforeTitle { BufferingDot() } }
                    FullName(name: song?.title ?? String(localized: "Sprache")).font(.system(size: pt(13), weight: .medium))
                }
                ArtistLine(artist: (showsStation ? song?.subtitleWithAlbum : song?.subtitle) ?? event.title, font: artistFont)
                if !showsStation, song?.subtitle != station { StationLine(station: station, font: artistFont) }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if showsStation { StationColumn(station: station) }
            RowEnd(icons: SongIcons(rating: rating, recognized: recognized, link: link, keepsPlaces: showsStation), wide: showsStation) {
                Text(upcomingLabel(event, playTime: playTime, skipped: skipped))
                DurationLabel(seconds: duration, running: buffering)
            }
        }
        .opacity(skipped ? 0.5 : 1)
        .padding(.vertical, 2)
        .alignmentGuide(.listRowSeparatorLeading) { _ in historyCoverSize + 12 }
    }
}

/// Titellänge unter der Zeit; „…“ hinter noch laufenden Titeln.
private struct DurationLabel: View {
    let seconds: Double?
    var running = false

    var body: some View {
        if seconds != nil || running {
            Text([seconds.map(formatDuration), running ? "…" : nil].compactMap(\.self).joined(separator: " ")).lineLimit(1)
        }
    }
}

/// Kleiner, sanft pulsierender roter Punkt: hier wird gerade gepuffert.
struct BufferingDot: View {
    var body: some View {
        Circle()
            .fill(Color.red)
            .frame(width: pt(7), height: pt(7))
            .modifier(Pulsing())
            .tip("Wird gerade gepuffert")
    }
}

/// Das Gegenstück in „Gespielt“: Dieser Song ist gerade zu hören.
struct PlayingSymbol: View {
    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: pt(9)))
            .foregroundStyle(.primary)      // schwarz, im dunklen Modus weiß
            .modifier(Pulsing())
            .tip("Läuft")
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
                .foregroundStyle(Color.shazam)
                .tip("Von Shazam erkannt")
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
    var rating: SongRating = .none
    /// Eigene Spalte für den Sender und das Album hinter dem Interpreten; in schmalen Fenstern steht der Sender unter ihm.
    var showsStation = true
    @AppStorage(SettingsKey.songLinkTarget) private var songLink: SongLinkTarget = .appleMusic

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(url: item.track?.artworkURL, size: historyCoverSize)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if playing { BeforeTitle { PlayingSymbol() } }
                    FullName(name: item.title).font(.system(size: pt(13), weight: current ? .semibold : .medium))
                }
                ArtistLine(artist: showsStation ? item.subtitleWithAlbum : item.subtitle, font: artistFont)
                if !showsStation, let station = item.stationLine { StationLine(station: station, font: artistFont) }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if showsStation { StationColumn(station: item.stationName) }
            RowEnd(icons: SongIcons(rating: rating, recognized: item.track != nil, link: item.track.flatMap(songLink.link), keepsPlaces: showsStation),
                   wide: showsStation) {
                Text(item.date.formatted(date: .omitted, time: .shortened))
                DurationLabel(seconds: item.duration)
            }
        }
        .padding(.vertical, 2)
        .alignmentGuide(.listRowSeparatorLeading) { _ in historyCoverSize + 12 }
        .opacity(jumpable || current ? 1 : 0.55)
    }
}

struct AdsView: View {
    @EnvironmentObject private var radio: RadioController
    /// 22:00:00, in Ländern mit zwölf Stunden 10:00:00 PM.
    private static let widestTime = (Calendar.current.date(bySettingHour: 22, minute: 0, second: 0, of: Date()) ?? Date())
        .formatted(date: .omitted, time: .standard)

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
                        // Gleicher Abstand zwischen den Spalten: Jede ist so breit wie ihr längster Eintrag.
                        HStack(alignment: .firstTextBaseline, spacing: pt(18)) {
                            Text(entry.date.formatted(date: .omitted, time: .standard))
                                .foregroundStyle(.secondary)
                                .column(asWideAs: Self.widestTime)
                                .monospacedDigit()
                            Text(entry.event.displayKind).fontWeight(.medium)
                                .column(asWideAs: String(localized: "Übersprungen"))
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

private extension View {
    /// So breit, als stünde `widest` da, in derselben Schrift.
    func column(asWideAs widest: String) -> some View {
        ZStack(alignment: .leadingFirstTextBaseline) {
            Text(widest).fontWeight(.medium).hidden()
            self
        }
        .lineLimit(1)
        .fixedSize()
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
            Text("Sprache erkannt").foregroundStyle(.secondary).lineLimit(1)
        }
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
        case .segment(.opened):
            String(localized: "Sprache erkannt")
        case .segment(.closed(let s)):
            String(localized: "nach \(formatDuration(s.duration(liveTime: s.end ?? s.start)))")
        case .skipped(let from, let to, let title):
            // Der Titel ist das, was nach dem Sprung läuft, nicht das Übersprungene.
            title.isEmpty ? formatDuration(to - from)
                : String(localized: "\(formatDuration(to - from)) · weiter mit \(title)")
        }
    }
}
