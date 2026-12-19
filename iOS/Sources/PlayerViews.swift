import SmartRadioCore
import SwiftUI

/// Leiste über der Tab-Leiste: Cover, Titel, Play und Weiter. Tippen öffnet den großen Player.
struct MiniPlayerBar: View {
    @EnvironmentObject private var radio: RadioController
    /// Im Tab-Leisten-Zubehör (iOS 26.1) liefert das System Hintergrund und Form.
    var inAccessory = false
    /// Neben der eingeklappten Tab-Leiste ist für die Laufzeit kein Platz; dort genügt der Ring um Play.
    var showsTimes = true
    let open: () -> Void

    var body: some View {
        let now = radio.nowPlaying
        HStack(spacing: 12) {
            Artwork(url: now.artworkURL ?? radio.station.artworkURL, size: inAccessory ? 32 : 44,
                    placeholder: now.isAd ? "megaphone" : "music.note", corner: 8,
                    isLogo: now.artworkURL == nil)
            VStack(alignment: .leading, spacing: 2) {
                Text(now.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                // Die Laufzeit nur, wenn der Interpret daneben ganz hinpasst.
                ViewThatFits(in: .horizontal) {
                    if showsTimes, let progress = radio.songProgress {
                        let times = SongTimes(progress)
                        HStack(spacing: 0) {
                            Text(subtitle(now)).lineLimit(1)
                            Spacer(minLength: 10)
                            Text(verbatim: "\(times.elapsed) / \(times.remaining)").monospacedDigit()
                        }
                    }
                    Text(subtitle(now)).lineLimit(1)
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    let open: () -> Void

    var body: some View {
        MiniPlayerBar(inAccessory: true, showsTimes: placement != .inline, open: open)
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
    @State private var showSettings = false

    var body: some View {
        let now = radio.nowPlaying
        GeometryReader { geo in
            VStack(spacing: 22) {
                Spacer(minLength: 12)
                HStack(spacing: 8) {
                    Artwork(url: radio.station.artworkURL, size: 26, placeholder: "radio", corner: 6, isLogo: true)
                    Text(radio.station.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                Artwork(url: now.artworkURL ?? radio.station.artworkURL, size: Self.coverSize(in: geo.size),
                        placeholder: now.isAd ? "megaphone" : "music.note", corner: 14,
                        isLogo: now.artworkURL == nil)
                    .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
                    .scaleEffect(radio.isPlaying ? 1 : 0.88)
                    .animation(.spring(duration: 0.4), value: radio.isPlaying)

                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(now.title).font(.title3.weight(.semibold)).lineLimit(2)
                        Text(now.subtitle).font(.body).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    DislikeButton().font(.title2)
                    Button { radio.toggleFavorite() } label: {
                        Image(systemName: radio.isCurrentFavorite ? "star.fill" : "star")
                            .font(.title2)
                            .foregroundStyle(radio.isCurrentFavorite ? Color.yellow : Color.secondary)
                    }
                }

                SongProgressView(layout: .stacked, keepsSpace: true, barHeight: 5)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                VStack(spacing: 4) {
                    BufferBar(snapshot: radio.snapshot) { radio.jump(to: $0) }
                    // Eigene Ebene: So bleibt der Knopf mittig, egal wie breit die Zeiten links und rechts sind.
                    ZStack {
                        HStack {
                            Text(formatDuration(radio.snapshot.bufferedDuration))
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
                        .frame(maxWidth: .infinity)
                    }
                    if let link = now.link {
                        Link(destination: link.url) { Image(systemName: "music.note.list") }
                            .accessibilityLabel(link.label)
                            .frame(maxWidth: .infinity)
                    }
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
        }
        .sheet(isPresented: $showSettings) { SettingsView() }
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
