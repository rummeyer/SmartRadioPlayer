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
                ScrollingText(text: now.title, style: .subheadline, semibold: true)
                // Wie weit der Song ist, zeigt der Ring um Play; die Zeiten stehen im großen Player.
                ScrollingText(text: subtitle(now), style: .caption, secondary: true)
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
                    .accessibilityLabel(Text("Nächster Titel"))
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

/// Großer Player: Cover, Titel, Puffer, Steuerung – wie „Jetzt läuft“ in Apple Music.
struct PlayerView: View {
    @EnvironmentObject private var radio: RadioController
    @ScaledMetric(relativeTo: .title2) private var megaphoneSize = 19.0
    @ScaledMetric(relativeTo: .title2) private var airPlaySize = 22.0
    /// Platz für alles außer dem Cover auf dem iPad, mit Shazams Statuszeile; wächst mit der Schrift.
    @ScaledMetric(relativeTo: .body) private var padControlsHeight = 366.0
    /// Auf dem iPad sind die Knöpfe kleiner und enger, damit das Cover groß wird.
    private let isPad = UIDevice.current.userInterfaceIdiom == .pad
    /// Nach dem Umschalten steht kurz da, was jetzt gilt.
    @State private var modeHint: Task<Void, Never>?

    var body: some View {
        let now = radio.nowPlaying
        GeometryReader { geo in
            // Hochkant ist auf dem iPad Platz für Luft um das Cover und zwischen den Reihen.
            let isTall = geo.size.height > max(geo.size.width, 850)
            VStack(spacing: isPad ? (isTall ? 18 : 8) : 22) {
                Spacer(minLength: isPad ? 8 : 12)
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
                Artwork(url: now.artworkURL ?? radio.station.artworkURL, size: coverSize(in: geo.size, isTall: isTall),
                        placeholder: now.isAd ? "megaphone" : "music.note", corner: 14,
                        isLogo: now.artworkURL == nil)
                    .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
                    .scaleEffect(radio.isPlaying ? 1 : 0.88)
                    .animation(.spring(duration: 0.4), value: radio.isPlaying)
                    .padding(.vertical, isPad && isTall ? 14 : 0)
                    .accessibilityHidden(true)

                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        ScrollingText(text: now.title, style: .title3, semibold: true)
                        ScrollingText(text: now.subtitle, style: .body, secondary: true)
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
                    control("backward.fill", "Vorheriger Titel", size: isPad ? 21 : 28, disabled: radio.previousTrackStart == nil) { radio.previousTrack() }
                    control("gobackward.30", "30 s zurück", size: isPad ? 20 : 26) { radio.seek(-30) }
                    control(radio.showsPause ? "pause.fill" : "play.fill", radio.showsPause ? "Pause" : "Abspielen", size: isPad ? 34 : 46, disabled: radio.isPreloading) { radio.togglePlay() }
                    control("goforward.30", "30 s vor", size: isPad ? 20 : 26) { radio.seek(30) }
                    control("forward.fill", "Nächster Titel", size: isPad ? 21 : 28, disabled: radio.nextTrackStart == nil) { radio.nextTrack() }
                }

                // Gleiche Abstände statt gleich breiter Felder: Das Megafon ist breiter als die anderen.
                HStack(spacing: 0) {
                    if radio.showsShazamButton {
                        ShazamButton()
                        Spacer(minLength: 0)
                    }
                    NoMusicModeButton(size: isPad ? megaphoneSize * 0.85 : megaphoneSize) { showModeHint() }
                    Spacer(minLength: 0)
                    if let link = now.link {
                        Link(destination: link.url) { Image(systemName: "music.note.list") }
                            .tip(link.label)
                            .accessibilityLabel(link.label)
                        Spacer(minLength: 0)
                    }
                    AirPlayButton(size: isPad ? airPlaySize * 0.85 : airPlaySize)
                        .tip("AirPlay und Audioausgabe")
                    Spacer(minLength: 0)
                    SleepTimerButton()
                }
                .font(isPad ? .title3 : .title2)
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
                Spacer(minLength: isPad ? 8 : 12)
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
    private func coverSize(in size: CGSize, isTall: Bool) -> CGFloat {
        max(120, min(size.width - 56, isPad ? 640 : 380, size.height - (isPad ? padControlsHeight + (isTall ? 118 : 0) : 490)))
    }

    private func control(_ symbol: String, _ label: LocalizedStringKey, size: CGFloat, disabled: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 56, height: isPad ? 44 : 56)
        }
        .buttonStyle(TransportButtonStyle(inset: 4))
        .frame(maxWidth: .infinity)
        .disabled(disabled)
        .tip(label)
        .accessibilityLabel(Text(label))
    }
}

/// Der große Player als Blatt; auf dem iPad so groß wie eine Seite statt der kleinen Standardgröße.
struct PlayerSheet: View {
    @Environment(\.isLandscape) private var isLandscape

    var body: some View {
        let player = PlayerView().showsTips().presentationDragIndicator(.visible)
        if #available(iOS 18, *) { player.presentationSizing(PlayerSizing(isLandscape: isLandscape)) } else { player }
    }
}

/// Quer schmaler als eine Seite: Neben dem Cover wäre sonst nur leere Fläche.
@available(iOS 18, *)
private struct PlayerSizing: PresentationSizing {
    let isLandscape: Bool

    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        var size = PagePresentationSizing.page.proposedSize(for: root, context: context)
        if isLandscape { size.width = 600 }
        return size
    }
}

private struct IsLandscapeKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Ist das Fenster der App breiter als hoch? Ein Blatt sieht nur seine eigene Größe.
    var isLandscape: Bool {
        get { self[IsLandscapeKey.self] }
        set { self[IsLandscapeKey.self] = newValue }
    }
}
