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
}

/// Aufbau angelehnt an Eter: Pillen-Leisten oben, Inhalt, schwebende Player-Leiste unten.
struct ContentView: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.openWindow) private var openWindow
    @State private var tab: MainTab = .home

    var body: some View {
        GeometryReader { geo in
            let width = LayoutWidth(geo.size.width, height: geo.size.height)
            // Feste Größe: Inhalt, der mehr Platz will (z. B. wechselnde Statistikwerte), darf die
            // Player-Leiste nicht verschieben – er wird abgeschnitten bzw. scrollt.
            main
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .environment(\.layoutWidth, width)
        }
        .frame(minWidth: 540, minHeight: 206)
        .background(Color.windowSurface)
        .background(WindowAccessor { MainWindowTracker.shared.attach($0) })
        .onAppear { MainWindowTracker.shared.openWindow = { openWindow(id: "main") } }
        .ignoresSafeArea()
    }

    private var main: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                TopBar(tab: $tab)
                    .padding(.horizontal, 22)
                    .padding(.top, 38)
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
                .padding(.bottom, 100)
            }
            PlayerBar()
                .frame(minWidth: 0, maxWidth: .infinity)
                .padding(.horizontal, 22)
                .padding(.bottom, 18)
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
    /// Unter ~760 pt: Icons ohne Beschriftung, Lautstärkeregler ausgeblendet.
    var isCompact: Bool { value < 760 }
    /// Unter ~600 pt: auch ±30 s und Nebenknöpfe ausgeblendet.
    var isNarrow: Bool { value < 600 }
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
                if let icon { Image(systemName: icon).font(.system(size: 11)) }
                if !title.isEmpty { Text(LocalizedStringKey(title)).lineLimit(1) }
            }
            .fixedSize()
            .font(.system(size: 12, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? .primary : .secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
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
}

// MARK: - Player-Leiste

struct PlayerBar: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.layoutWidth) private var layoutWidth
    @Environment(\.openWindow) private var openWindow
    @AppStorage(SettingsKey.audioOutput) private var audioOutput = PlaybackOutput.Kind.airplay.rawValue

    var body: some View {
        let now = radio.nowPlaying
        VStack(spacing: 6) {
            HStack(spacing: layoutWidth.isNarrow ? 12 : 16) {
                Button { radio.previousTrack() } label: { Image(systemName: "backward.end.fill").accessibilityLabel(Text("Vorheriger Titel")) }
                    .disabled(radio.previousTrackStart == nil)
                    .help("Vorheriger Titel")
                if !layoutWidth.isNarrow {
                    Button { radio.seek(-30) } label: { Image(systemName: "gobackward.30") }
                        .help("30 s zurück")
                }
                Button { radio.togglePlay() } label: {
                    Image(systemName: radio.isPlayingOrWaiting ? "pause.fill" : "play.fill")
                        .font(.system(size: 20))
                        .frame(width: 22)
                }
                .keyboardShortcut(.space, modifiers: [])
                .help("Pause lässt die Aufnahme weiterlaufen und baut Vorlauf auf")
                if !layoutWidth.isNarrow {
                    Button { radio.seek(30) } label: { Image(systemName: "goforward.30") }
                        .help("30 s vor")
                }
                Button { radio.nextTrack() } label: { Image(systemName: "forward.end.fill").accessibilityLabel(Text("Nächster Titel")) }
                    .disabled(radio.nextTrackStart == nil)
                    .help("Nächster Titel – nur, wenn er schon im Vorlauf liegt")

                Button { MiniPlayer.show(openWindow) } label: {
                    ArtworkView(url: now.artworkURL ?? radio.station.artworkURL, size: 40,
                                placeholder: now.isAd ? "megaphone" : "music.note")
                }
                .help("Mini-Player öffnen")

                VStack(alignment: .leading, spacing: 2) {
                    Text(now.title)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    Text(now.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if radio.isPlaying && radio.snapshot.isMuted {
                    Image(systemName: "speaker.slash.fill")
                        .foregroundStyle(.orange)
                        .help("Keine Musik – stumm, warte auf das Ende")
                }

                RecordButton()

                DelayBadge()

                Button { radio.toggleFavorite() } label: {
                    Image(systemName: radio.isCurrentFavorite ? "star.fill" : "star")
                        .foregroundStyle(radio.isCurrentFavorite ? Color.yellow : Color.secondary)
                        .contentTransition(.symbolEffect(.replace))
                }
                .help(radio.isCurrentFavorite ? Text("Aus Favoriten entfernen") : Text("Als Favorit markieren"))

                Button { radio.recognizeNow() } label: {
                    Image(systemName: "shazam.logo.fill")
                        .foregroundStyle(shazamColor(now))
                        .symbolEffect(.pulse, isActive: radio.isRecognizing)
                }
                .help(radio.shazamStatus.map { Text($0) } ?? (now.recognized ? Text("Von Shazam erkannt") : Text("Mit Shazam erkennen")))

                if let link = now.link, !layoutWidth.isNarrow {
                    Link(destination: link) { Image(systemName: "music.note.list") }
                        .help("In Apple Music öffnen")
                }

                SettingsMenu()

                if audioOutput == PlaybackOutput.Kind.airplay.rawValue {
                    AirPlayButton()
                        .frame(width: 22, height: 22)
                        .help("AirPlay und Audioausgabe")
                }

                HStack(spacing: 6) {
                    Button { radio.toggleMute() } label: {
                        Image(systemName: radio.isMuted || radio.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .foregroundStyle(radio.isMuted ? Color.accentColor : Color.secondary)
                            .frame(width: 20)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .help(radio.isMuted ? Text("Ton einschalten") : Text("Stummschalten"))
                    if !layoutWidth.isCompact {
                        Slider(value: $radio.volume, in: 0...1)
                            .controlSize(.mini)
                            .frame(width: 70)
                            .opacity(radio.isMuted ? 0.4 : 1)
                    }
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 14))

            BufferTimeline(snapshot: radio.snapshot) { radio.seek(to: $0) }
                .frame(height: 5)
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(Color.barSurface)
                .shadow(color: .black.opacity(0.13), radius: 16, y: 5)
        )
    }

    private func shazamColor(_ now: NowPlaying) -> Color {
        guard radio.shazamEnabled, radio.shazamStatus == nil else { return .secondary }
        return now.recognized ? Color(red: 0.0, green: 0.53, blue: 1.0) : Color(red: 0.95, green: 0.33, blue: 0.4)
    }
}

struct DelayBadge: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View {
        Button { radio.goLive() } label: {
            Text(text)
                .font(.system(size: 10, weight: .bold).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(radio.isLive ? Color.red : Color.primary.opacity(0.08)))
                .foregroundStyle(radio.isLive ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .help("Abstand zu Live – klicken springt zu Live")
    }

    private var text: String {
        guard let delay = radio.snapshot.delay else { return "LIVE" }
        return delay < 5 ? "LIVE" : "−\(formatDuration(delay))"
    }
}

struct SettingsMenu: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View {
        Menu {
            Picker("Wenn keine Musik läuft", selection: $radio.mode) {
                ForEach(SkipMode.allCases) { Text(LocalizedStringKey($0.label)).tag($0) }
            }
            Picker("Vorlauf beim Start", selection: $radio.startDelayMinutes) {
                ForEach([0.0, 15, 30, 45, 60, 90, 120], id: \.self) { m in
                    if m == 0 { Text(verbatim: "\(Int(RadioController.minimumBuffer)) s").tag(m) } else { Text("\(Int(m)) min").tag(m) }
                }
            }
            Button("Neu mit Vorlauf starten") { radio.restartWithDelay() }
            Divider()
            Toggle("Shazam-Erkennung", isOn: $radio.shazamEnabled)
            Divider()
            SettingsLink { Text("Einstellungen …") }
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Einstellungen")
    }
}

/// Zeitstrahl über die gesamte Pufferkapazität: rechts Live. Rot = Werbung, Strich und Dreieck darunter = Wiedergabe.
/// Klicken springt an die Stelle, Zeigen nennt, was dort liegt.
struct BufferTimeline: View {
    @EnvironmentObject private var radio: RadioController
    @State private var hoverX: CGFloat?
    let snapshot: EngineSnapshot
    var onSeek: ((Double) -> Void)?

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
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
                if let play = snapshot.playTime {
                    Capsule().fill(.primary)      // folgt der Schriftfarbe: im Mini-Player weiß
                        .frame(width: 3, height: geo.size.height + 6)
                        .offset(x: x(play) - 1.5)
                }
            }
            .clipShape(Capsule())
            // Der Strahl ist nur wenige Punkte hoch: Maus und Klick auch knapp darüber und darunter annehmen.
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            .onTapGesture { location in
                let t = snapshot.liveTime - Double((width - location.x) / width) * capacity
                onSeek?(max(snapshot.oldestTime, t))
            }
            .onContinuousHover { phase in
                if case .active(let location) = phase { hoverX = min(max(location.x, 0), width) } else { hoverX = nil }
            }
            .padding(.vertical, -5)
            .overlay(alignment: .bottomLeading) {
                // Wie ein Tabstopp in Word: zeigt von unten auf die Stelle, die gerade zu hören ist.
                if let play = snapshot.playTime {
                    PlayheadMarker().fill(.primary)
                        .frame(width: 9, height: 6)
                        .offset(x: x(play) - 4.5, y: 7)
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
        .accessibilityHint(Text("Puffer (rechts = Live). Rot: keine Musik. Klicken zum Springen."))
    }

    private func bubble(at time: Double, secondsPerPoint: Double) -> some View {
        // Kurze Abschnitte sind nur zwei Punkte breit gezeichnet: etwas daneben zählt auch.
        let slack = 2 * secondsPerPoint
        let segment = snapshot.segments.first { $0.contains(time) }
            ?? snapshot.segments.first { time >= $0.start - slack && time <= ($0.end ?? snapshot.liveTime) + slack }
        let recorded = time >= snapshot.oldestTime - slack
        let atPlayhead = snapshot.playTime.map { abs($0 - time) <= slack } ?? false
        let ago = max(0, snapshot.liveTime - time)
        return VStack(alignment: .leading, spacing: 2) {
            if !recorded {
                Text("Hier ist nichts aufgenommen").foregroundStyle(Color.secondary)
            } else {
                if let segment {
                    HStack(spacing: 4) {
                        Circle().fill(segment.end == nil ? Color.orange : Color.red).frame(width: 7, height: 7)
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
        .font(.system(size: 11).monospacedDigit())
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

private struct PlayheadMarker: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.midX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}

/// Setzt die Sprechblase mittig über `x`, ohne links oder rechts über den Zeitstrahl hinauszuragen.
private struct BubbleLayout: Layout {
    let x: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let offer = ProposedViewSize(width: min(bounds.width, 280), height: nil)
        for view in subviews {
            let size = view.sizeThatFits(offer)
            let left = min(max(x - size.width / 2, 0), max(0, bounds.width - size.width))
            view.place(at: CGPoint(x: bounds.minX + left, y: bounds.minY - size.height - 8), proposal: offer)
        }
    }
}

extension Color {
    /// Fensterhintergrund wie bei Eter: weiß bzw. dunkelgrau.
    static let windowSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.12, alpha: 1) : .white
    })
    /// Pillen, Kacheln und Player-Leiste: leicht abgesetztes Grau.
    static let barSurface = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.19, alpha: 1) : NSColor(white: 0.955, alpha: 1)
    })
}


/// AirPlay-/Ausgabe-Auswahl wie bei Eter (Apples Routen-Picker).
struct AirPlayButton: NSViewRepresentable {
    func makeNSView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView(frame: .zero)
        picker.isRoutePickerButtonBordered = false
        picker.setRoutePickerButtonColor(.secondaryLabelColor, for: .normal)
        picker.setRoutePickerButtonColor(.controlAccentColor, for: .active)
        return picker
    }

    func updateNSView(_ nsView: AVRoutePickerView, context: Context) {}
}
