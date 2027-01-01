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
                                    menu: SongMenu(.upcoming(event), radio: radio, songLink: songLink, export: export),
                                    rating: event.isAd ? .none : radio.rating(event),
                                    station: radio.station.name, showsStation: !layoutWidth.isCompact)
                            .contentShape(Rectangle())
                            .onTapGesture { radio.jump(to: event.time) }
                            .tip("Hierhin springen")
                            .songMenu(SongMenu(.upcoming(event), radio: radio, songLink: songLink, export: export))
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
            let menu = SongMenu(.played(item), radio: radio, songLink: songLink, export: export)
            HistoryRow(item: item, menu: menu, jumpable: radio.canJump(to: item), current: radio.isCurrent(item), playing: radio.isPlayingSong(item),
                       rating: radio.rating(item), showsStation: !layoutWidth.isCompact)
                .contentShape(Rectangle())
                .onTapGesture { if radio.canJump(to: item) { radio.jump(to: item.eventTime) } }
                .tip(radio.canJump(to: item) ? Text("Hierhin springen") : Text("Nicht mehr im Puffer"))
                .songMenu(menu)
        }
    }
}

/// Das Menü eines Songs im Verlauf, überall gleich: am ⋯ der Zeile und beim Gedrückthalten.
struct SongMenu: View {
    enum Song: Hashable { case upcoming(TitleInfo), played(HistoryItem) }

    private let song: Song
    /// Nicht beobachtet, siehe `key`.
    private let radio: RadioController
    private let songLink: SongLinkTarget
    private let export: PlaylistExport
    private let track: RecognizedTrack?
    private let jumpable: Bool

    init(_ song: Song, radio: RadioController, songLink: SongLinkTarget, export: PlaylistExport) {
        self.song = song
        self.radio = radio
        self.songLink = songLink
        self.export = export
        switch song {
        case .upcoming(let event):
            track = radio.recognized[event.time]
            jumpable = true
        case .played(let item):
            track = item.track
            jumpable = radio.canJump(to: item)
        }
    }

    /// Nur wenn sich hiervon etwas ändert, baut sich das Menü neu auf, nicht mit jedem Takt des Players.
    var key: [AnyHashable?] {
        let rating: [AnyHashable?] = switch song {
        case .upcoming(let event): [radio.canRate(event), radio.isFavorite(event), radio.isDisliked(event)]
        case .played(let item): [radio.canRate(item), radio.isFavorite(item), radio.isDisliked(item)]
        }
        return [song, track, jumpable, songLink, export.running, radio.skipsDisliked] + rating
    }

    var body: some View {
        JumpItem {
            switch song {
            case .upcoming(let event): radio.jump(to: event.time)
            case .played(let item): radio.jump(to: item.eventTime)
            }
        }
        .disabled(!jumpable)
        if let link = track.flatMap(songLink.link) {
            Link(destination: link.url) { Label(link.label, systemImage: "music.note.list") }
        }
        AddToPlaylistItem(track: track, songLink: songLink, export: export)
        switch song {
        case .upcoming(let event): radio.ratingItems(event)
        case .played(let item): radio.ratingItems(item)
        }
    }
}

/// Die drei Punkte am Ende der Zeile.
private struct SongMenuButton: View {
    let menu: SongMenu

    var body: some View {
        SteadyView(key: menu.key) {
            Menu { menu } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Color.secondary)
                    .accessibilityLabel(Text("Song-Menü"))
                    // Größer als das Zeichen: Daneben getippt spränge der Player zum Song.
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .rowMenuStyle()
            // Außen am Menü, nicht im Label: Sonst reagierte nur der kleine Rest.
            .padding(.horizontal, -10)
            .padding(.vertical, -12)
        }
    }
}

extension View {
    /// Das Menü auch beim Gedrückthalten der Zeile.
    func songMenu(_ menu: SongMenu) -> some View { steadyContextMenu(menu.key) { menu } }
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
        Toggle("Name", isOn: $sort.chosen(.title))
        Toggle("Künstler:in", isOn: $sort.chosen(.artist))
        Toggle("Letztes Abspieldatum", isOn: $sort.chosen(.time))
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

    /// Auch in den Einstellungen am Mac.
    func clearHistoryDialog(_ isPresented: Binding<Bool>, radio: RadioController) -> some View {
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

/// Rechts in der Zeile: die Zeit über der Länge, dahinter die drei Punkte. Feste Breiten, damit alles in „Im Vorlauf“
/// und „Gespielt“ genau untereinander steht.
private struct RowEnd<Times: View>: View {
    let menu: SongMenu
    @ViewBuilder let times: Times

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .trailing, spacing: 2) { times }
                .font(.system(size: pt(11)).monospacedDigit())
                .foregroundStyle(.secondary)
                // „wird übersprungen“ braucht zwei Zeilen.
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .frame(width: pt(70), alignment: .trailing)
            SongMenuButton(menu: menu).font(.system(size: pt(13))).frame(width: pt(18))
        }
    }
}

extension View {
    /// Der Daumen im Rand vor dem Cover, wie der Stern in Apple Music: So stehen alle Cover und Titel untereinander.
    func ratingInMargin(_ rating: SongRating) -> some View {
        overlay(alignment: .leading) {
            SongRatingMark(rating: rating).font(.system(size: 11)).frame(width: 14).offset(x: -17)
        }
    }
}

/// Hält den drei Punkten auf dem iPhone den Platz frei; sie liegen mit `songMenuButton` über der Zeile.
struct SongMenuPlace: View {
    var body: some View {
        RowSymbol(name: "ellipsis", label: "Song-Menü").hidden().anchorPreference(key: MenuPlace.self, value: .bounds) { $0 }
    }
}

private struct MenuPlace: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

extension View {
    /// Legt die drei Punkte über eine Zeile, die selbst ein Knopf ist: In ihm bekämen sie keinen Tipp ab.
    func songMenuButton(_ menu: SongMenu) -> some View {
        overlayPreferenceValue(MenuPlace.self) { place in
            if let place {
                GeometryReader { geo in
                    let frame = geo[place]
                    SongMenuButton(menu: menu).position(x: frame.midX, y: frame.midY)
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
    var shortened = false

    var body: some View {
        FullName(name: artist, shortened: shortened).font(font).foregroundStyle(.secondary)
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

/// Wann der Titel drankommt; `nil`, wenn er schon läuft und nur sein Ende noch fehlt. Das zeigt der rote Punkt.
func upcomingLabel(_ event: TitleInfo, playTime: Double, skipped: Bool = false) -> String? {
    if skipped { return String(localized: "wird übersprungen") }
    return event.time > playTime ? String(localized: "in \(formatDuration(event.time - playTime))") : nil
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
    let menu: SongMenu
    var rating: SongRating = .none
    let station: String
    /// Wie bei `HistoryRow`.
    var showsStation = true

    var body: some View {
        HStack(spacing: 12) {
            if let song {
                ArtworkView(url: song.artworkURL, size: historyCoverSize).ratingInMargin(rating)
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
                    if recognized { ShazamMark().font(.system(size: pt(11))) }
                }
                ArtistLine(artist: (showsStation ? song?.subtitleWithAlbum : song?.subtitle) ?? event.title, font: artistFont)
                if !showsStation, song?.subtitle != station { StationLine(station: station, font: artistFont) }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if showsStation { StationColumn(station: station) }
            RowEnd(menu: menu) {
                if let label = upcomingLabel(event, playTime: playTime, skipped: skipped) { Text(label) }
                DurationLabel(seconds: duration)
            }
        }
        .opacity(skipped ? 0.5 : 1)
        .padding(.vertical, 2)
        .alignmentGuide(.listRowSeparatorLeading) { _ in historyCoverSize + 12 }
    }
}

/// Titellänge unter der Zeit.
private struct DurationLabel: View {
    let seconds: Double?

    var body: some View {
        if let seconds { Text(formatDuration(seconds)).lineLimit(1) }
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
            .accessibilityElement()
            .accessibilityLabel(Text("Wird gerade gepuffert"))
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
    let menu: SongMenu
    let jumpable: Bool
    let current: Bool
    /// Ist jetzt zu hören, also nicht angehalten.
    var playing = false
    var rating: SongRating = .none
    /// Eigene Spalte für den Sender und das Album hinter dem Interpreten; in schmalen Fenstern steht der Sender unter ihm.
    var showsStation = true

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(url: item.track?.artworkURL, size: historyCoverSize).ratingInMargin(rating)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if playing { BeforeTitle { PlayingSymbol() } }
                    FullName(name: item.title).font(.system(size: pt(13), weight: current ? .semibold : .medium))
                    if item.track != nil { ShazamMark().font(.system(size: pt(11))) }
                }
                ArtistLine(artist: showsStation ? item.subtitleWithAlbum : item.subtitle, font: artistFont)
                if !showsStation, let station = item.stationLine { StationLine(station: station, font: artistFont) }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if showsStation { StationColumn(station: item.stationName) }
            RowEnd(menu: menu) {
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
