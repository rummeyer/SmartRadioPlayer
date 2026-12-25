import AVKit
import SmartRadioCore
import SwiftUI

enum MainTab: String, CaseIterable, Identifiable {
    case home = "Startseite"
    case add = "Sender hinzufügen"
    case history = "Wiedergabeverlauf"
    case ads = "Keine Musik"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: "house.fill"
        case .add: "magnifyingglass"
        case .history: "clock.fill"
        case .ads: "megaphone.fill"
        }
    }

    /// Startseite; für Screenshots jeder andere Bereich (`-screenshotTab history`).
    static var atLaunch: MainTab {
        switch LaunchOption.value("screenshotTab") {
        case "add": .add
        case "history": .history
        case "noMusic": .ads
        default: .home
        }
    }
}

/// Aufbau angelehnt an Eter: Pillen-Leisten oben, Inhalt, schwebende Player-Leiste unten.
struct ContentView: View {
    @EnvironmentObject private var radio: RadioController
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    @State private var tab = MainTab.atLaunch

    var body: some View {
        GeometryReader { geo in
            #if os(macOS)
            let width = LayoutWidth(geo.size.width, height: geo.size.height)
            #else
            let width = LayoutWidth(geo.size.width)     // die Höhe schrumpft auch mit der Tastatur
            #endif
            // Feste Größe: Inhalt, der mehr Platz will (z. B. wechselnde Statistikwerte), darf die
            // Player-Leiste nicht verschieben – er wird abgeschnitten bzw. scrollt.
            main
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .environment(\.layoutWidth, width)
        }
        #if os(macOS)
        .frame(minWidth: 540, minHeight: 206)
        .background(Color.windowSurface)
        .background(WindowAccessor { MainWindowTracker.shared.attach($0) })
        .onAppear { MainWindowTracker.shared.openWindow = { openWindow(id: "main") } }
        .ignoresSafeArea()
        #else
        .background(Color.windowSurface.ignoresSafeArea())
        // Nur unter „Sender hinzufügen“ Platz für die Tastatur machen, sonst steht der Inhalt still.
        .ignoresSafeArea(.keyboard, edges: tab == .add ? [] : .bottom)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardShown = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardShown = false }
        #endif
    }

    #if os(macOS)
    private let topPadding: CGFloat = 38        // unter den Fensterknöpfen
    private let hidesPlayer = false
    #else
    private let topPadding: CGFloat = 10
    @State private var keyboardShown = false
    /// Über der Tastatur bliebe sonst zu wenig Platz für Suche und Formular.
    private var hidesPlayer: Bool { tab == .add && keyboardShown }
    #endif

    private var main: some View {
        PlayerBarStack(hidesPlayer: hidesPlayer) {
            VStack(spacing: 0) {
                TopBar(tab: $tab)
                    .besideWindowControls()
                    .padding(.horizontal, 22)
                    .padding(.top, topPadding)
                Group {
                    switch tab {
                    case .home: LibraryView { tab = .add }
                    case .add: AddStationView()
                    case .history: HistoryView()
                    case .ads: AdsView()
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
            }
        }
    }
}

/// Inhalt mit der schwebenden Player-Leiste darunter.
private struct PlayerBarStack<Content: View>: View {
    @Environment(\.layoutWidth) private var layoutWidth
    let hidesPlayer: Bool
    @ViewBuilder let content: Content

    var body: some View {
        ZStack(alignment: .bottom) {
            content.padding(.bottom, hidesPlayer ? 0 : layoutWidth.playerSpace)
            if !hidesPlayer {
                PlayerBar()
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 18)
            }
        }
    }
}

/// Wie viel Platz das Fenster bietet – kleinere Fenster blenden Texte und Nebensächliches aus.
struct LayoutWidth: Equatable {
    let value: CGFloat
    var height: CGFloat = 1000
    init(_ value: CGFloat, height: CGFloat = 1000) {
        self.value = value
        self.height = height
    }
    /// Sehr flaches Fenster: Senderliste zeigt nur noch den laufenden Sender.
    var isFlat: Bool { height < 400 }
    #if os(macOS)
    /// Unter ~760 pt: Icons ohne Beschriftung, Lautstärkeregler ausgeblendet.
    var isCompact: Bool { value < 760 }
    /// Unter ~600 pt: auch ±30 s und Nebenknöpfe ausgeblendet.
    var isNarrow: Bool { value < 600 }
    /// Player-Leiste zweizeilig.
    let isStacked = false
    /// Platz, den die Player-Leiste unten braucht.
    let playerSpace: CGFloat = 100
    #else
    var isCompact: Bool { value < 720 }
    /// Auf dem iPad wird die Leiste zweizeilig, statt Knöpfe wegzulassen.
    let isNarrow = false
    var isStacked: Bool { value < 1000 }
    var playerSpace: CGFloat { isStacked ? 170 : 122 }
    #endif
}

private struct LayoutWidthKey: EnvironmentKey {
    static let defaultValue = LayoutWidth(1000)
}

extension EnvironmentValues {
    var layoutWidth: LayoutWidth {
        get { self[LayoutWidthKey.self] }
        set { self[LayoutWidthKey.self] = newValue }
    }
}

// MARK: - Obere Leiste

struct TopBar: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.layoutWidth) private var layoutWidth
    @Binding var tab: MainTab

    var body: some View {
        HStack {
            PillGroup {
                ForEach(MainTab.allCases) { t in
                    // Im kleinen Fenster nur Symbole; der Name steht dann im Tooltip.
                    PillButton(title: layoutWidth.isCompact ? "" : t.rawValue, icon: t.icon, selected: tab == t) { tab = t }
                        .help(LocalizedStringKey(t.rawValue))
                        .accessibilityLabel(Text(LocalizedStringKey(t.rawValue)))
                }
            }
            Spacer()
        }
    }
}

struct PillGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 2) { content }
            .padding(4)
            .background(
                Capsule()
                    .fill(Color.barSurface)
                    .shadow(color: .black.opacity(0.07), radius: 8, y: 2)
            )
    }
}

struct PillButton: View {
    let title: String
    let icon: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: pt(11))) }
                if !title.isEmpty { Text(LocalizedStringKey(title)).lineLimit(1) }
            }
            .fixedSize()
            .font(.system(size: pt(12), weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? .primary : .secondary)
            .padding(.horizontal, pt(12))
            .padding(.vertical, pt(7))
            .background(Capsule().fill(selected ? Color.primary.opacity(0.07) : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Bausteine

struct ArtworkView: View {
    let url: URL?
    let size: CGFloat
    var placeholder = "music.note"

    #if os(iOS)
    var body: some View { Artwork(url: url, size: size, placeholder: placeholder, isLogo: true, inset: 0) }
    #else
    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: placeholder)
                    .font(.system(size: size * 0.38))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .background(Color.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: max(4, size * 0.1), style: .continuous))
    }
    #endif
}

// MARK: - Player-Leiste

struct PlayerBar: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.layoutWidth) private var layoutWidth
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #else
    @State private var showPlayer = false
    #endif
    @AppStorage(SettingsKey.audioOutput) private var audioOutput = PlaybackOutput.Kind.airplay.rawValue

    #if os(macOS)
    private var spacing: CGFloat { layoutWidth.isNarrow ? 12 : 16 }
    #else
    private let spacing: CGFloat = 6        // die Knöpfe bringen ihre Tippfläche selbst mit
    #endif

    var body: some View {
        let now = radio.nowPlaying
        VStack(spacing: pt(6)) {
            Group {
                if layoutWidth.isStacked {
                    HStack(spacing: 12) {
                        coverAndTitle(now)
                        DelayBadge()
                    }
                    HStack(spacing: spacing) {
                        transport
                        Spacer(minLength: 0)
                        BufferButton().barTouchArea()
                        extras(now)
                    }
                } else {
                    HStack(spacing: spacing) {
                        transport
                        coverAndTitle(now)
                        BufferButton().barTouchArea()
                        DelayBadge()
                        extras(now)
                    }
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: pt(14)))

            BufferTimeline(snapshot: radio.snapshot) { radio.seek(to: $0) }
                .frame(height: pt(5))
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, pt(10))
        .background(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(Color.barSurface)
                .shadow(color: .black.opacity(0.13), radius: 16, y: 5)
        )
        #if os(iOS)
        .sheet(isPresented: $showPlayer) { PlayerSheet() }
        #endif
    }

    private var transport: some View {
        Group { transportButtons }.buttonStyle(TransportButtonStyle())
    }

    @ViewBuilder
    private var transportButtons: some View {
        Button { radio.previousTrack() } label: { Image(systemName: "backward.fill").accessibilityLabel(Text("Vorheriger Titel")).barTouchArea() }
            .disabled(radio.previousTrackStart == nil)
            .help("Vorheriger Titel")
        if !layoutWidth.isNarrow {
            Button { radio.seek(-30) } label: { Image(systemName: "gobackward.30").barTouchArea() }
                .help("30 s zurück")
        }
        Button { radio.togglePlay() } label: {
            Image(systemName: radio.showsPause ? "pause.fill" : "play.fill")
                .font(.system(size: pt(20)))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: pt(22))
                .barTouchArea()
        }
        .keyboardShortcut(.space, modifiers: [])
        .disabled(radio.isPreloading)
        .help("Pause puffert weiter und baut Vorlauf auf")
        if !layoutWidth.isNarrow {
            Button { radio.seek(30) } label: { Image(systemName: "goforward.30").barTouchArea() }
                .help("30 s vor")
        }
        Button { radio.nextTrack() } label: { Image(systemName: "forward.fill").accessibilityLabel(Text("Nächster Titel")).barTouchArea() }
            .disabled(radio.nextTrackStart == nil)
            .help("Nächster Titel – nur, wenn er schon im Vorlauf liegt")
    }

    @ViewBuilder
    private func coverAndTitle(_ now: NowPlaying) -> some View {
        Button(action: openLargeCover) {
            ArtworkView(url: now.artworkURL ?? radio.station.artworkURL, size: pt(40),
                        placeholder: now.isAd ? "megaphone" : "music.note")
        }
        #if os(macOS)
        .help("Mini-Player öffnen")
        .accessibilityLabel(Text("Mini-Player öffnen"))
        #endif

        VStack(alignment: .leading, spacing: 2) {
            Text(now.title)
                .font(.system(size: pt(13), weight: .medium))
                .lineLimit(1)
            Text(now.subtitle)
                .font(.system(size: pt(11)))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            SongProgressView()
                .font(.system(size: pt(10)))
                .foregroundStyle(.secondary)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity, minHeight: pt(46), alignment: .leading)
        #if os(macOS)
        .help(Text(verbatim: [radio.station.name, radio.streamFormat].compactMap { $0 }.joined(separator: "\n")))
        #endif
        #if os(iOS)
        .contentShape(Rectangle())
        .onTapGesture(perform: openLargeCover)
        #endif

        if radio.isPlaying && radio.snapshot.isMuted {
            Image(systemName: "speaker.slash.fill")
                .foregroundStyle(.orange)
                .help("Keine Musik – stumm, warte auf das Ende")
        }
    }

    /// Mac: Mini-Player. iPad: großer Player.
    private func openLargeCover() {
        #if os(macOS)
        MiniPlayer.show(openWindow)
        #else
        showPlayer = true
        #endif
    }

    /// Reihenfolge wie im großen Player des iPhones.
    @ViewBuilder
    private func extras(_ now: NowPlaying) -> some View {
        StationStarButton()

        SongRatingButtons()

        if radio.shazamEnabled, !RadioController.isDemo {
            Button { radio.recognizeNow() } label: {
                Image(systemName: "shazam.logo.fill")
                    .foregroundStyle(radio.shazamColor)
                    .symbolEffect(.pulse, isActive: radio.isRecognizing)
                    .barTouchArea()
            }
            .help(radio.shazamStatus.map { Text($0) } ?? (now.recognized ? Text("Von Shazam erkannt") : Text("Mit Shazam erkennen")))
            .accessibilityLabel(Text("Mit Shazam erkennen"))
        }

        if !layoutWidth.isNarrow {
            #if os(macOS)
            NoMusicModeButton()
            #else
            NoMusicModeButton(touchPadding: 8)
            #endif
        }

        if let link = now.link, !layoutWidth.isNarrow {
            Link(destination: link.url) { Image(systemName: "music.note.list").barTouchArea() }
                .help(link.label)
                .accessibilityLabel(Text(link.label))
        }

        if audioOutput == PlaybackOutput.Kind.airplay.rawValue {
            AirPlayButton()
                .barTouchArea()
                .help("AirPlay und Audioausgabe")
        }

        #if os(macOS)
        if radio.sleepTimer != nil { SleepTimerButton() }      // gestellt wird er im Menü daneben
        #else
        SleepTimerButton().barTouchArea()
        #endif

        SettingsMenu()

        #if os(macOS)      // auf dem iPad regeln die Tasten am Gerät die Lautstärke
        HStack(spacing: 6) {
            MuteButton(symbol: "speaker.wave.2.fill", mutedColor: .accentColor, width: 20)
            if !layoutWidth.isCompact {
                Slider(value: $radio.volume, in: 0...1)
                    .controlSize(.mini)
                    .frame(width: 70)
                    .opacity(radio.isMuted ? 0.4 : 1)
            }
        }
        #endif
    }
}

/// Stern für den laufenden Sender.
struct StationStarButton: View {
    @EnvironmentObject private var radio: RadioController
    var emptyColor = Color.secondary
    /// Mindestbreite der Tippfläche auf iPhone und iPad.
    var touchWidth = 40.0

    var body: some View {
        Button { radio.toggleFavorite() } label: {
            Image(systemName: radio.isCurrentFavorite ? "star.fill" : "star")
                .foregroundStyle(radio.isCurrentFavorite ? Color.yellow : emptyColor)
                .contentTransition(.symbolEffect(.replace))
                .barTouchArea(minWidth: touchWidth)
        }
        .help(radio.isCurrentFavorite ? Text("Aus Favoriten entfernen") : Text("Als Favorit markieren"))
        .accessibilityLabel(Text("Sender ist Favorit"))
        .accessibilityValue(radio.isCurrentFavorite ? Text("Ein") : Text("Aus"))
    }
}

#if os(macOS)
struct MuteButton: View {
    @EnvironmentObject private var radio: RadioController
    let symbol: String
    var mutedColor = Color.secondary
    let width: Double

    var body: some View {
        Button { radio.toggleMute() } label: {
            Image(systemName: radio.isMuted || radio.volume == 0 ? "speaker.slash.fill" : symbol)
                .foregroundStyle(radio.isMuted ? mutedColor : Color.secondary)
                .frame(width: width)
                .contentTransition(.symbolEffect(.replace))
        }
        .help(radio.isMuted ? Text("Ton einschalten") : Text("Stummschalten"))
    }
}
#endif

/// Zeigt, was geschieht, wenn keine Musik läuft, und schaltet beim Tippen weiter: überspringen, stumm, abspielen.
struct NoMusicModeButton: View {
    @EnvironmentObject private var radio: RadioController
    /// Etwas kleiner als die Symbole daneben: Mit dem kleinen Symbol wirkt es sonst größer.
    var size = pt(12)
    var touchPadding: CGFloat = 0
    var changed: () -> Void = {}

    var body: some View {
        Button {
            let all = SkipMode.allCases
            radio.mode = all[((all.firstIndex(of: radio.mode) ?? 0) + 1) % all.count]
            changed()
        } label: {
            let badgeSize = size * 0.7
            Image(systemName: "megaphone")
                .font(.system(size: size))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: badge)
                        .font(.system(size: badgeSize, weight: .heavy))
                        .foregroundStyle(.primary)
                        .contentTransition(.symbolEffect(.replace))
                        .offset(x: badgeSize * 1.3, y: badgeSize * 0.4)
                }
                // Nur halb mitzählen: Das Auge misst die Abstände an den großen Symbolen.
                .padding(.trailing, badgeSize * 0.65)
                .padding(.horizontal, touchPadding)
                .frame(minHeight: touchPadding > 0 ? 44 : nil)
                .contentShape(Rectangle())
        }
        .help(Text("Sprache: \(String(localized: String.LocalizationValue(radio.mode.label)))"))
        .accessibilityLabel(Text("Wenn keine Musik läuft"))
        .accessibilityValue(Text(LocalizedStringKey(radio.mode.label)))
    }

    private var badge: String {
        switch radio.mode {
        case .skip: "forward.fill"
        case .mute: "speaker.slash.fill"
        case .off: "play.fill"
        }
    }
}

struct DelayBadge: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View {
        Button { radio.goLive() } label: {
            Text(text)
                .font(.system(size: pt(10), weight: .bold).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, pt(8))
                .padding(.vertical, pt(3))
                .background(Capsule().fill(radio.isLive ? Color.red : Color.primary.opacity(0.08)))
                .foregroundStyle(radio.isLive ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .help("Abstand zu Live – klicken springt zu Live")
        .accessibilityLabel(Text("Zu Live springen"))
        .accessibilityValue(radio.isLive ? Text("Live") : Text("\(formatDuration(radio.displayedDelay)) hinter Live"))
    }

    private var text: String {
        radio.isLive ? "LIVE" : "−\(formatDuration(radio.displayedDelay))"
    }
}

#if os(macOS)
struct SettingsMenu: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View {
        Menu {
            Picker("Wenn keine Musik läuft", selection: $radio.mode) {
                ForEach(SkipMode.allCases) { Text(LocalizedStringKey($0.label)).tag($0) }
            }
            Divider()
            Toggle("Shazam-Erkennung", isOn: $radio.shazamEnabled)
            SleepTimerMenu(radio: radio)
            Divider()
            SettingsLink { Text("Einstellungen …") }
        } label: {
            Image(systemName: "slider.horizontal.3").accessibilityLabel(Text("Einstellungen"))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.leading, -2)      // das Menü bringt eigenen Rand mit
        .help("Einstellungen")
    }
}
#else
/// Dieselben Einträge wie im Menü der Mac-App, aber als Knopf mit eigener Tafel: Die Player-Leiste zeichnet sich
/// mehrmals pro Sekunde neu, und ein `Menu` verschluckt dabei auf dem iPad manchmal die Berührung.
struct SettingsMenu: View {
    @State private var showPanel = false
    @State private var showSettings = false
    /// Das Blatt erst öffnen, wenn die Tafel zu ist – beides zugleich geht nicht.
    @State private var settingsNext = false

    var body: some View {
        Button { showPanel = true } label: {
            Image(systemName: "slider.horizontal.3").accessibilityLabel(Text("Einstellungen")).barTouchArea()
        }
        .popover(isPresented: $showPanel) {
            SettingsPanel(openSettings: { settingsNext = true }, close: { showPanel = false })
                .presentationCompactAdaptation(.popover)
                .onDisappear {
                    if settingsNext { settingsNext = false; showSettings = true }
                }
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
    }
}

private struct SettingsPanel: View {
    @EnvironmentObject private var radio: RadioController
    let openSettings: () -> Void
    let close: () -> Void
    private enum Page { case main, mode }
    @State private var page = Page.main

    var body: some View {
        VStack(spacing: 0) {
            switch page {
            case .main:
                row("Wenn keine Musik läuft", opensPage: true) { page = .mode }
                Divider().padding(.vertical, 6)
                row("Shazam-Erkennung", checked: radio.shazamEnabled) { radio.shazamEnabled.toggle(); close() }
                Divider().padding(.vertical, 6)
                row("Einstellungen …") { openSettings(); close() }
            case .mode:
                back("Wenn keine Musik läuft")
                ForEach(SkipMode.allCases) { mode in
                    row(LocalizedStringKey(mode.label), checked: radio.mode == mode) { radio.mode = mode; close() }
                }
            }
        }
        .font(.body)
        .foregroundStyle(Color.primary)
        .buttonStyle(PanelRowStyle())
        .padding(.vertical, 10)
        .frame(width: 290)
    }

    private func row(_ title: LocalizedStringKey, checked: Bool = false, opensPage: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").font(.footnote.weight(.semibold)).opacity(checked ? 1 : 0).frame(width: 18)
                    .accessibilityHidden(true)
                Text(title)
                Spacer(minLength: 8)
                if opensPage { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)) }
            }
        }
        .accessibilityAddTraits(checked ? .isSelected : [])
    }

    @ViewBuilder
    private func back(_ title: LocalizedStringKey) -> some View {
        Button { page = .main } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.left").font(.footnote.weight(.semibold)).frame(width: 18)
                Text(title).fontWeight(.semibold)
                Spacer(minLength: 8)
            }
        }
        Divider().padding(.vertical, 6)
    }
}

private struct PanelRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Color.primary.opacity(configuration.isPressed ? 0.1 : 0))
            .contentShape(Rectangle())
    }
}
#endif

/// Zeitstrahl über die gesamte Pufferkapazität: rechts Live. Rot = Werbung, Strich und Dreieck darunter = Wiedergabe.
/// Klicken springt an die Stelle, Zeigen nennt, was dort liegt. Auf dem iPad: tippen oder mit dem Finger
/// entlangfahren und loslassen.
struct BufferTimeline: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.displayScale) private var displayScale
    @State private var hoverX: CGFloat?
    let snapshot: EngineSnapshot
    var onSeek: ((Double) -> Void)?
    #if os(macOS)
    private let touchMargins = EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0)
    #else
    /// Nach oben nur bis an die Knöpfe heran, sonst fängt der Zeitstrahl deren untere Kante ab.
    private let touchMargins = EdgeInsets(top: 7, leading: 0, bottom: 16, trailing: 0)
    #endif

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let barHeight = geo.size.height + 6      // ragt unten etwas in den Rand der Leiste
            let capacity = max(snapshot.capacity, 1)
            let x: (Double) -> CGFloat = { t in width - CGFloat((snapshot.liveTime - t) / capacity) * width }
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                let bx = max(0, x(snapshot.oldestTime))
                Capsule().fill(Color.accentColor.opacity(0.3))
                    .frame(width: max(0, width - bx))
                    .offset(x: bx)
                ForEach(snapshot.segments) { segment in
                    let x0 = max(0, x(segment.start))
                    let x1 = x(segment.end ?? snapshot.liveTime)
                    Rectangle()
                        .fill(segment.end == nil ? Color.orange : Color.red)
                        .frame(width: max(2, x1 - x0))
                        .offset(x: x0)
                }
            }
            .frame(height: barHeight)
            .clipShape(Capsule())
            // Der Strahl ist nur wenige Punkte hoch: Maus und Klick auch knapp darüber und darunter annehmen.
            .padding(touchMargins)
            .contentShape(Rectangle())
            #if os(macOS)
            .onTapGesture { location in
                let t = snapshot.liveTime - Double((width - location.x) / width) * capacity
                onSeek?(max(snapshot.oldestTime, t))
            }
            #else
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { hoverX = min(max($0.location.x, 0), width) }
                .onEnded { value in
                    hoverX = nil
                    let t = snapshot.liveTime - Double((width - value.location.x) / width) * capacity
                    onSeek?(min(max(snapshot.oldestTime, t), snapshot.liveTime))
                })
            #endif
            .onContinuousHover { phase in
                if case .active(let location) = phase { hoverX = min(max(location.x, 0), width) } else { hoverX = nil }
            }
            .padding(.top, -touchMargins.top)
            .padding(.bottom, -touchMargins.bottom)
            .overlay(alignment: .topLeading) {
                // Wie ein Tabstopp in Word: zeigt von unten auf die Stelle, die gerade zu hören ist.
                if let play = snapshot.playTime {
                    PlayheadMarker().fill(.primary)      // folgt der Schriftfarbe: im Mini-Player weiß
                        .frame(width: PlayheadMarker.width, height: barHeight + PlayheadMarker.tipHeight)
                        // Auf ganze Bildpunkte, damit der dünne Strich scharf bleibt.
                        .offset(x: ((x(play) - PlayheadMarker.width / 2) * displayScale).rounded() / displayScale)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                if let hoverX {
                    BubbleLayout(x: hoverX) {
                        bubble(at: snapshot.liveTime - Double((width - hoverX) / width) * capacity,
                               secondsPerPoint: capacity / max(Double(width), 1))
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Puffer"))
        .accessibilityValue(bufferAccessibilityValue(snapshot))
        .accessibilityAdjustableAction { direction in
            guard let play = snapshot.playTime else { return }
            onSeek?(play + (direction == .increment ? 30 : -30))
        }
    }

    private func bubble(at time: Double, secondsPerPoint: Double) -> some View {
        // Kurze Abschnitte sind nur zwei Punkte breit gezeichnet: etwas daneben zählt auch.
        let slack = 2 * secondsPerPoint
        let segment = snapshot.segments.first { $0.contains(time) }
            ?? snapshot.segments.first { time >= $0.start - slack && time <= ($0.end ?? snapshot.liveTime) + slack }
        let buffered = time >= snapshot.oldestTime - slack
        let atPlayhead = snapshot.playTime.map { abs($0 - time) <= slack } ?? false
        let ago = max(0, snapshot.liveTime - time)
        return VStack(alignment: .leading, spacing: 2) {
            if !buffered {
                Text("Hier ist nichts gepuffert").foregroundStyle(Color.secondary)
            } else {
                if let segment {
                    HStack(spacing: 4) {
                        Circle().fill(segment.end == nil ? Color.orange : Color.red).frame(width: pt(7), height: pt(7))
                        Text("Keine Musik").fontWeight(.semibold)
                        Text(verbatim: "· \(formatDuration(segment.duration(liveTime: snapshot.liveTime)))")
                    }
                } else if let song = radio.song(at: time) {
                    Text(song.title).fontWeight(.semibold)
                    Text(song.subtitle).foregroundStyle(Color.secondary)
                } else {
                    Text("Titel noch unbekannt").fontWeight(.semibold)
                }
                HStack(spacing: 4) {
                    if ago < 5 { Text("Live") } else { Text("vor \(formatDuration(ago))") }
                    if atPlayhead { Text("· Wiedergabe ist hier") }
                }
                .foregroundStyle(Color.secondary)
            }
        }
        .font(.system(size: pt(11)).monospacedDigit())
        .foregroundStyle(Color.primary)
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.windowSurface)
                .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        )
    }
}

/// Strich über die ganze Höhe des Strahls und Dreieck darunter, in einer Form: So sitzt der Strich immer genau
/// auf der Spitze.
private struct PlayheadMarker: Shape {
    #if os(macOS)
    static let width: CGFloat = 9
    static let tipHeight: CGFloat = 6
    #else
    static let width: CGFloat = 11
    static let tipHeight: CGFloat = 7
    #endif

    func path(in rect: CGRect) -> Path {
        let tip = rect.maxY - Self.tipHeight
        return Path { p in
            p.addRect(CGRect(x: rect.midX - 0.5, y: rect.minY, width: 1, height: tip - rect.minY + 1))
            p.move(to: CGPoint(x: rect.midX, y: tip))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}

/// Setzt die Sprechblase mittig über `x`, ohne links oder rechts über den Zeitstrahl hinauszuragen.
private struct BubbleLayout: Layout {
    let x: CGFloat
    #if os(macOS)
    private static let gap: CGFloat = 8
    #else
    private static let gap: CGFloat = 28     // über dem Finger
    #endif

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let offer = ProposedViewSize(width: min(bounds.width, pt(280)), height: nil)
        for view in subviews {
            let size = view.sizeThatFits(offer)
            let left = min(max(x - size.width / 2, 0), max(0, bounds.width - size.width))
            view.place(at: CGPoint(x: bounds.minX + left, y: bounds.minY - size.height - Self.gap), proposal: offer)
        }
    }
}

extension Color {
    /// Fensterhintergrund wie bei Eter: weiß bzw. dunkelgrau.
    static let windowSurface = gray(light: 1, dark: 0.12)
    /// Pillen, Kacheln und Player-Leiste: leicht abgesetztes Grau.
    static let barSurface = gray(light: 0.955, dark: 0.19)

    private static func gray(light: CGFloat, dark: CGFloat) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(white: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light, alpha: 1)
        })
        #else
        Color(uiColor: UIColor { UIColor(white: $0.userInterfaceStyle == .dark ? dark : light, alpha: 1) })
        #endif
    }
}

/// Maße der Mac-Oberfläche, auf dem iPad für Finger vergrößert.
func pt(_ value: CGFloat) -> CGFloat {
    #if os(macOS)
    value
    #else
    value * 1.3
    #endif
}

extension View {
    /// iPad: Tippfläche in Fingergröße um ein Symbol der Player-Leiste.
    func barTouchArea(minWidth: Double = 40) -> some View {
        #if os(macOS)
        self
        #else
        frame(minWidth: minWidth, minHeight: 44).contentShape(Rectangle())
        #endif
    }

    /// iPadOS 26: Im Fenster rechts neben die Fensterknöpfe rücken.
    @ViewBuilder
    func besideWindowControls() -> some View {
        #if os(macOS)
        self
        #else
        if #available(iOS 26, *) { containerCornerOffset(.leading, sizeToFit: true) } else { self }
        #endif
    }

    /// Auf dem iPad ohne die Kästen um die Abschnitte, wie auf dem Mac.
    func libraryListStyle() -> some View {
        #if os(macOS)
        self
        #else
        listStyle(.plain)
        #endif
    }

    /// Rückfrage vor dem Löschen; auf dem iPad mittig statt als Sprechblase am Fensterrand.
    func confirmation(_ title: LocalizedStringKey, isPresented: Binding<Bool>, message: LocalizedStringKey,
                      @ViewBuilder actions: () -> some View) -> some View {
        #if os(macOS)
        confirmationDialog(title, isPresented: isPresented, titleVisibility: .visible, actions: actions) { Text(message) }
        #else
        alert(title, isPresented: isPresented) {
            actions()
            Button("Abbrechen", role: .cancel) {}
        } message: { Text(message) }
        #endif
    }
}

/// Fragt vor einem Senderwechsel nach, der den Puffer kosten würde.
struct StationSwitchQuestion: ViewModifier {
    @EnvironmentObject private var radio: RadioController

    func body(content: Content) -> some View {
        let question = radio.pendingSwitch
        content.confirmation("Zu „\(question?.target.name ?? "")“ wechseln?", isPresented: Binding(
            get: { radio.pendingSwitch != nil }, set: { if !$0 { radio.pendingSwitch = nil } }),
                             message: "Der Puffer von „\(radio.station.name)“ (\(formatDuration(question?.buffered ?? 0))) geht dabei verloren.") {
            if let question {
                if question.canKeepBoth { Button("Beide puffern") { radio.confirmSwitch(question, keepBoth: true) } }
                Button("Wechseln", role: .destructive) { radio.confirmSwitch(question) }
            }
        }
    }
}

#if os(macOS)
/// AirPlay-/Ausgabe-Auswahl wie bei Eter. Apples Knopf zeichnet sein Symbol fest mit 16,5 pt, größer als die daneben.
struct AirPlayButton: View {
    /// Meldet, wenn das Menü auf- und wieder zugeht.
    var onMenu: (Bool) -> Void = { _ in }
    private let size = 14.5

    var body: some View {
        AirPlayPicker(onMenu: onMenu)
            .frame(width: 22, height: 22)
            .scaleEffect(size / 16.5)
            .frame(width: size, height: size)
    }
}

/// Apples Routen-Picker.
private struct AirPlayPicker: NSViewRepresentable {
    let onMenu: (Bool) -> Void

    final class Coordinator: NSObject, AVRoutePickerViewDelegate {
        var onMenu: (Bool) -> Void = { _ in }
        func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) { onMenu(true) }
        func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) { onMenu(false) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView(frame: .zero)
        picker.isRoutePickerButtonBordered = false
        picker.setRoutePickerButtonColor(.secondaryLabelColor, for: .normal)
        picker.setRoutePickerButtonColor(.controlAccentColor, for: .active)
        context.coordinator.onMenu = onMenu
        picker.delegate = context.coordinator
        return picker
    }

    func updateNSView(_ nsView: AVRoutePickerView, context: Context) { context.coordinator.onMenu = onMenu }
}
#endif

/// Was VoiceOver zum Puffer sagt: wie viel gepuffert ist, wie weit hinter Live und wie viel davon keine Musik ist.
func bufferAccessibilityValue(_ snapshot: EngineSnapshot) -> Text {
    let buffered = formatDuration(snapshot.bufferedDuration)
    let behind = snapshot.delay.map { $0 < 2 ? String(localized: "Live") : String(localized: "\(formatDuration($0)) hinter Live") }
        ?? String(localized: "Angehalten")
    let skips = snapshot.skips
    let noMusic = skips.isEmpty ? "" : ", " + String(localized: "\(skips.count)× keine Musik")
    return Text("\(buffered) gepuffert, \(behind)\(noMusic)")
}

/// Was VoiceOver zu einem Sender in der Liste sagt.
func stationAccessibilityValue(favorite: Bool, playing: Bool, buffering: Bool) -> Text {
    var parts: [String] = []
    if favorite { parts.append(String(localized: "Favorit")) }
    if playing { parts.append(String(localized: "Läuft")) } else if buffering { parts.append(String(localized: "Puffert weiter")) }
    return Text(verbatim: parts.joined(separator: ", "))
}
