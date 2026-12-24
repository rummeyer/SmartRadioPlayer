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
                Text(now.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                // Wie weit der Song ist, zeigt der Ring um Play; die Zeiten stehen im großen Player.
                if radio.waitsForMusic {
                    NearLiveBadge(size: 10)
                } else {
                    Text(subtitle(now)).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                }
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

/// Großer Player: Cover, Titel, Puffer, Steuerung – wie „Jetzt läuft“ in Apple Music.
struct PlayerView: View {
    @EnvironmentObject private var radio: RadioController
    @State private var showSettings = false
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
                    VStack(alignment: .leading, spacing: 1) {
                        Text(radio.station.name).font(.subheadline.weight(.semibold))
                        if let format = radio.streamFormat {
                            Text(verbatim: format).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    // Der Stern gilt dem Sender, deshalb steht er bei dessen Namen.
                    Button { radio.toggleFavorite() } label: {
                        Image(systemName: radio.isCurrentFavorite ? "star.fill" : "star")
                            .font(.subheadline)
                            .foregroundStyle(radio.isCurrentFavorite ? Color.yellow : Color.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, -12)
                    .accessibilityLabel(Text("Sender ist Favorit"))
                    .accessibilityValue(radio.isCurrentFavorite ? Text("Ein") : Text("Aus"))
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
                        Text(now.title).font(.title3.weight(.semibold)).lineLimit(2)
                        if radio.waitsForMusic {
                            NearLiveBadge(size: 12).frame(height: 22)
                        } else {
                            Text(now.subtitle).font(.body).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    Spacer()
                    if !radio.waitsForMusic { SongRatingButtons().font(.title2) }
                }

                SongProgressView(layout: .stacked, keepsSpace: true, barHeight: 5)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .opacity(radio.waitsForMusic ? 0 : 1)
                    .overlay { if radio.waitsForMusic { waitingButtons } }

                VStack(spacing: 4) {
                    BufferBar(snapshot: radio.snapshot) { radio.jump(to: $0) }
                    // Eigene Ebene: So bleibt der Knopf mittig, egal wie breit die Zeiten links und rechts sind.
                    ZStack {
                        HStack {
                            Text(formatDuration(radio.snapshot.bufferedDuration))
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

                HStack(spacing: 0) {
                    if !RadioController.isDemo {
                        Button { radio.recognizeNow() } label: {
                            Image(systemName: "shazam.logo.fill")
                                .foregroundStyle(now.recognized ? shazamBlue : Color.secondary)
                                .symbolEffect(.pulse, isActive: radio.isRecognizing)
                        }
                        .accessibilityLabel(Text("Mit Shazam erkennen"))
                        .frame(maxWidth: .infinity)
                    }
                    if let link = now.link {
                        Link(destination: link.url) { Image(systemName: "music.note.list") }
                            .accessibilityLabel(link.label)
                            .frame(maxWidth: .infinity)
                    }
                    NoMusicModeButton { showModeHint() }
                        .frame(maxWidth: .infinity)
                    AirPlayButton()
                        .frame(width: 30, height: 30)
                        .frame(maxWidth: .infinity)
                    SleepTimerButton()
                        .frame(maxWidth: .infinity)
                    Button { showSettings = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("Einstellungen")
                        .frame(maxWidth: .infinity)
                }
                .font(.title2)
                .foregroundStyle(.secondary)
                .overlay(alignment: .bottom) {
                    if modeHint != nil {
                        Text("Keine Musik: \(String(localized: String.LocalizationValue(radio.mode.label)))")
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
        .sheet(isPresented: $showSettings) { SettingsView() }
    }

    /// Statt der Laufzeit, die es ohne Song nicht gibt: So kommt man wieder zu Musik.
    private var waitingButtons: some View {
        let buttons = HStack(spacing: 10) {
            if radio.canListenWithDelay {
                Button { radio.listenWithDelay() } label: { Label("Zurück zur Musik", systemImage: "gobackward") }
            }
            Button { radio.listenToBreak() } label: { Label("Trotzdem hören", systemImage: "play.fill") }
        }
        .fixedSize()
        return ViewThatFits(in: .horizontal) {
            buttons
            buttons.labelStyle(.titleOnly)      // schmale iPhones
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .font(.subheadline.weight(.medium))
        .tint(.primary)
        .lineLimit(1)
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

/// Zeigt, was geschieht, wenn keine Musik läuft, und schaltet beim Tippen weiter: überspringen, stumm, abspielen.
private struct NoMusicModeButton: View {
    @EnvironmentObject private var radio: RadioController
    let changed: () -> Void

    var body: some View {
        Button {
            let all = SkipMode.allCases
            radio.mode = all[((all.firstIndex(of: radio.mode) ?? 0) + 1) % all.count]
            changed()
        } label: {
            Image(systemName: "megaphone")
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: badge)
                        .font(.system(size: 10, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                        .offset(x: 12, y: 5)
                }
                .frame(width: 48, height: 32)
                .contentShape(Rectangle())
        }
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

/// Der große Player als Blatt; auf dem iPad so groß wie eine Seite statt der kleinen Standardgröße.
struct PlayerSheet: View {
    var body: some View {
        let player = PlayerView().presentationDragIndicator(.visible)
        if #available(iOS 18, *) { player.presentationSizing(.page) } else { player }
    }
}
