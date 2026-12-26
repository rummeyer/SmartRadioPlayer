import SmartRadioCore
import SwiftUI

/// Leiste über der Tab-Leiste: Cover, Titel, Play und Weiter. Tippen öffnet den großen Player.
struct MiniPlayerBar: View {
    @EnvironmentObject private var radio: RadioController
    /// Im Tab-Leisten-Zubehör (iOS 26.1) liefert das System Hintergrund und Form.
    var inAccessory = false
    let open: () -> Void

    var body: some View {
        let now = radio.nowPlaying
        HStack(spacing: 12) {
            Artwork(url: now.artworkURL ?? radio.station.artworkURL, size: inAccessory ? 32 : 44,
                    placeholder: now.isAd ? "megaphone" : "music.note", corner: 8,
                    isLogo: now.artworkURL == nil)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                ScrollingText(text: now.title).font(.subheadline.weight(.semibold))
                // Wie weit der Song ist, zeigt der Ring um Play; die Zeiten stehen im großen Player.
                ScrollingText(text: subtitle(now)).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Getippt wird die ganze Leiste; VoiceOver braucht dafür einen Knopf.
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(Text("Öffnet den Player"))
            .accessibilityAction { open() }
            Button { radio.togglePlay() } label: {
                Image(systemName: radio.showsPause ? "pause.fill" : "play.fill")
                    .font(radio.songProgress == nil ? .title2 : .body)
                    .frame(width: 40, height: 40)
                    .overlay { progressRing }
            }
            .disabled(radio.isPreloading)
            Button { radio.nextTrack() } label: {
                Image(systemName: "forward.fill")
                    .font(.title3)
                    .frame(width: 36, height: 40)
            }
            .disabled(radio.nextTrackStart == nil)
        }
        .buttonStyle(TransportButtonStyle(inset: 0))
        .modifier(MiniPlayerChrome(enabled: !inAccessory))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }

    /// Für einen Balken ist die Leiste zu flach: Der Ring um Play zeigt, wie weit der Song ist.
    @ViewBuilder
    private var progressRing: some View {
        if let progress = radio.songProgress {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.15), lineWidth: 2.5)
                Circle().trim(from: 0, to: SongTimes(progress).fraction)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 34, height: 34)
            .accessibilityHidden(true)
        }
    }

    /// Während eines Songs auch der Sender, sofern neben der Laufzeit Platz ist; sonst steht er schon im Titel.
    private func subtitle(_ now: NowPlaying) -> String {
        if radio.songProgress != nil { return now.subtitle }
        return [now.title, now.subtitle].contains(radio.station.name) ? now.subtitle : "\(radio.station.name) · \(now.subtitle)"
    }
}

/// Mini-Player als Zubehör der Tab-Leiste: breit darüber oder schmal neben der eingeklappten Leiste.
@available(iOS 26.1, *)
struct AccessoryMiniPlayer: View {
    let open: () -> Void

    var body: some View { MiniPlayerBar(inAccessory: true, open: open) }
}

/// Eigene Kapsel mit Schatten für die Leiste vor iOS 26.1.
private struct MiniPlayerChrome: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
        } else {
            content.padding(.horizontal, 14)
        }
    }
}

/// Einzeiliger Text, der durchläuft, wenn er nicht passt: kurz stehen, einmal durch, von vorn.
/// Mit „Bewegung reduzieren“ bleibt er stehen und wird gekürzt.
private struct ScrollingText: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var textWidth: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var offset: CGFloat = 0
    @State private var moving = false

    private let gap: CGFloat = 48
    private var scrolls: Bool { !reduceMotion && width > 0 && textWidth > width + 0.5 }
    private struct Run: Equatable { let text: String, distance: CGFloat, scrolls: Bool }

    var body: some View {
        Text(text)
            .lineLimit(1)
            .opacity(scrolls ? 0 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                Text(text).lineLimit(1).fixedSize().hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .overlay(alignment: .leading) {
                if scrolls {
                    // Zweimal hintereinander: Am Ende steht der zweite da, wo der erste anfing; das Zurücksetzen sieht man nicht.
                    HStack(spacing: gap) {
                        Text(text)
                        Text(text)
                    }
                    .lineLimit(1)
                    .fixedSize()
                    .offset(x: offset)
                    .frame(width: width, alignment: .leading)
                    .mask { fade }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: text))
            .accessibilityAddTraits(.isStaticText)
            .task(id: Run(text: text, distance: textWidth + gap, scrolls: scrolls)) {
                offset = 0
                moving = false
                guard scrolls else { return }
                let distance = textWidth + gap, duration = distance / 30
                while !Task.isCancelled {
                    guard (try? await Task.sleep(for: .seconds(3))) != nil else { return }
                    moving = true
                    withAnimation(.linear(duration: duration)) { offset = -distance }
                    guard (try? await Task.sleep(for: .seconds(duration))) != nil else { return }
                    offset = 0
                    moving = false
                }
            }
    }

    /// Weiche Ränder; links nur unterwegs, damit der Anfang im Stehen ganz zu lesen ist.
    private var fade: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(moving ? 0 : 1), .black], startPoint: .leading, endPoint: .trailing).frame(width: 14)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 14)
        }
    }
}

/// Großer Player: Cover, Titel, Puffer, Steuerung – wie „Jetzt läuft“ in Apple Music.
struct PlayerView: View {
    @EnvironmentObject private var radio: RadioController
    @ScaledMetric(relativeTo: .title2) private var megaphoneSize = 19.0
    @ScaledMetric(relativeTo: .title2) private var airPlaySize = 22.0
    /// Nach dem Umschalten steht kurz da, was jetzt gilt.
    @State private var modeHint: Task<Void, Never>?

    var body: some View {
        let now = radio.nowPlaying
        GeometryReader { geo in
            VStack(spacing: 22) {
                Spacer(minLength: 12)
                HStack(spacing: 8) {
                    Artwork(url: radio.station.artworkURL, size: 26, placeholder: "radio", corner: 6, isLogo: true)
                        .accessibilityHidden(true)
                    VStack(spacing: 1) {
                        Text(radio.station.name).font(.subheadline.weight(.semibold))
                        if let format = radio.streamFormat {
                            Text(verbatim: format).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    // Der Stern gilt dem Sender, deshalb steht er bei dessen Namen.
                    StationStarButton(touchWidth: 44)
                        .font(.subheadline)
                        .buttonStyle(.plain)
                        .padding(.horizontal, -12)
                }
                Artwork(url: now.artworkURL ?? radio.station.artworkURL, size: Self.coverSize(in: geo.size),
                        placeholder: now.isAd ? "megaphone" : "music.note", corner: 14,
                        isLogo: now.artworkURL == nil)
                    .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
                    .scaleEffect(radio.isPlaying ? 1 : 0.88)
                    .animation(.spring(duration: 0.4), value: radio.isPlaying)
                    .accessibilityHidden(true)

                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        ScrollingText(text: now.title).font(.title3.weight(.semibold))
                        ScrollingText(text: now.subtitle).font(.body).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    SongRatingButtons().font(.title2)
                }

                SongProgressView(layout: .stacked, keepsSpace: true, barHeight: 5)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                VStack(spacing: 4) {
                    BufferBar(snapshot: radio.snapshot) { radio.jump(to: $0) }
                    // Eigene Ebene: So bleibt der Knopf mittig, egal wie breit die Zeiten links und rechts sind.
                    ZStack {
                        HStack {
                            Text(formatDuration(radio.snapshot.shownBuffered))
                                .accessibilityHidden(true)      // steht schon beim Puffer
                            Spacer()
                            DelayBadge()
                        }
                        BufferButton()
                            .font(.title3)
                            .padding(.vertical, 4)
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                HStack {
                    control("backward.fill", size: 28, disabled: radio.previousTrackStart == nil) { radio.previousTrack() }
                    control("gobackward.30", size: 26) { radio.seek(-30) }
                    control(radio.showsPause ? "pause.fill" : "play.fill", size: 46, disabled: radio.isPreloading) { radio.togglePlay() }
                    control("goforward.30", size: 26) { radio.seek(30) }
                    control("forward.fill", size: 28, disabled: radio.nextTrackStart == nil) { radio.nextTrack() }
                }

                // Gleiche Abstände statt gleich breiter Felder: Das Megafon ist breiter als die anderen.
                HStack(spacing: 0) {
                    if radio.shazamEnabled, !RadioController.isDemo {
                        Button { radio.recognizeNow() } label: {
                            Image(systemName: "shazam.logo.fill")
                                .foregroundStyle(radio.shazamColor)
                                .symbolEffect(.pulse, isActive: radio.isShazamBusy)
                        }
                        .accessibilityLabel(Text("Mit Shazam erkennen"))
                        Spacer(minLength: 0)
                    }
                    NoMusicModeButton(size: megaphoneSize) { showModeHint() }
                    Spacer(minLength: 0)
                    if let link = now.link {
                        Link(destination: link.url) { Image(systemName: "music.note.list") }
                            .accessibilityLabel(link.label)
                        Spacer(minLength: 0)
                    }
                    AirPlayButton(size: airPlaySize)
                    Spacer(minLength: 0)
                    SleepTimerButton()
                }
                .font(.title2)
                .foregroundStyle(.secondary)
                .overlay(alignment: .bottom) {
                    if modeHint != nil {
                        Text("Sprache: \(radio.mode.localizedLabel)")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(.regularMaterial, in: Capsule())
                            .offset(y: 38)
                            .transition(.opacity)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)      // der Knopf sagt es selbst
                    }
                }

                if let status = radio.shazamStatus {
                    Text(status).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                Spacer(minLength: 12)
            }
            .padding(.horizontal, 28)
            .frame(width: geo.size.width)
        }
        .buttonStyle(.plain)
        .background {
            Artwork(url: now.artworkURL ?? radio.station.artworkURL, size: 600, corner: 0)
                .blur(radius: 60)
                .opacity(0.35)
                .ignoresSafeArea()
                .accessibilityHidden(true)
        }
        // Alles muss auf einen Bildschirm passen: größer geht die Schrift hier nicht, sonst fielen die Knöpfe unten heraus.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func showModeHint() {
        modeHint?.cancel()
        withAnimation {
            modeHint = Task {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                withAnimation { modeHint = nil }
            }
        }
    }

    /// So groß wie möglich, aber alle Knöpfe darunter und der Sender darüber (rund 490 pt) bleiben sichtbar: iPad-Fenster, kleine iPhones.
    private static func coverSize(in size: CGSize) -> CGFloat {
        let limit: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 560 : 380
        return max(120, min(size.width - 56, limit, size.height - 490))
    }

    private func control(_ symbol: String, size: CGFloat, disabled: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 56, height: 56)
        }
        .buttonStyle(TransportButtonStyle(inset: 4))
        .frame(maxWidth: .infinity)
        .disabled(disabled)
    }
}

/// Der große Player als Blatt; auf dem iPad so groß wie eine Seite statt der kleinen Standardgröße.
struct PlayerSheet: View {
    var body: some View {
        let player = PlayerView().presentationDragIndicator(.visible)
        if #available(iOS 18, *) { player.presentationSizing(.page) } else { player }
    }
}
