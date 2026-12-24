import AppKit
import SmartRadioCore
import SwiftUI

/// Kleines Fenster mit großem Cover, wie der Mini-Player in Apple Music.
/// Die Steuerung erscheint beim Darüberfahren unten über dem Cover.
struct MiniPlayerView: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage(SettingsKey.miniPlayerOnTop) private var onTop = false
    @AppStorage(SettingsKey.audioOutput) private var audioOutput = PlaybackOutput.Kind.airplay.rawValue
    @State private var hovering = LaunchOption.value("screenshotHover") == "1"
    /// Solange das AirPlay-Menü offen ist, bleibt die Steuerung stehen: Verschwindet der Knopf, geht auch sein Menü zu.
    @State private var airPlayMenuOpen = false
    @State private var window: NSWindow?
    static let minSide: CGFloat = 240
    @State private var titleBarInset: CGFloat = 28

    var body: some View {
        let now = radio.nowPlaying
        // Titel und Steuerelemente liegen als Overlay über dem Cover und beeinflussen damit
        // die Mindestgröße des Fensters nicht – die bestimmt allein das quadratische Cover.
        MiniArtwork(url: (now.artworkURL ?? radio.station.artworkURL).map(Self.largeArtwork),
                    placeholder: now.isAd ? "megaphone" : "music.note",
                    isCover: now.artworkURL != nil)
        // SwiftUI rechnet die (unsichtbare) Titelleiste zur Mindesthöhe hinzu – hier abziehen,
        // damit das Fenster am Minimum genau quadratisch ist.
        .frame(minWidth: Self.minSide, maxWidth: .infinity,
               minHeight: Self.minSide - titleBarInset, maxHeight: .infinity)
        .overlay(alignment: .bottom) { panel(now).environment(\.colorScheme, .dark) }
        .overlay(alignment: .top) {
            if hovering, radio.hasStation { stationHeader.environment(\.colorScheme, .dark).transition(.opacity) }
        }
        .overlay(alignment: .topTrailing) {
            if hovering { windowButtons.environment(\.colorScheme, .dark).transition(.opacity) }
        }
        .clipped()
        .background(Color.black)
        .ignoresSafeArea()
        .onHover { h in if h || !airPlayMenuOpen { showControls(h) } }
        .background(WindowAccessor { w in
            if window !== w {
                window = w
                // Einmalig beim Öffnen: ein gespeicherter, nicht quadratischer Rahmen wird quadratisch.
                let side = max(240, min(w.frame.width, w.frame.height))
                if abs(w.frame.width - w.frame.height) > 1 { w.setContentSize(NSSize(width: side, height: side)) }
            }
            configure(w)
        })
        .onChange(of: onTop) { _, _ in if let window { configure(window) } }
    }

    /// Oben zwischen den Fensterknöpfen: der Sender wie im großen Player des iPhones. Mittig, solange er dort Platz hat.
    private var stationHeader: some View {
        ViewThatFits(in: .horizontal) {
            stationLine(logo: true).fixedSize().padding(.horizontal, 74)
            stationLine(logo: false).fixedSize().padding(.horizontal, 74)
            stationLine(logo: false).minimumScaleFactor(0.7).padding(.leading, 30).padding(.trailing, 74)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 42)
        .padding(.bottom, 14)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color.black.opacity(0.25)
            }
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
        }
    }

    private func stationLine(logo: Bool) -> some View {
        HStack(spacing: 6) {
            if logo { ArtworkView(url: radio.station.artworkURL, size: 20, placeholder: "radio").accessibilityHidden(true) }
            VStack(spacing: 0) {
                Text(radio.station.name).font(.system(size: 11, weight: .semibold))
                if let format = radio.streamFormat {
                    Text(verbatim: format).font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            // Der Stern gilt dem Sender, deshalb steht er bei dessen Namen.
            Button { radio.toggleFavorite() } label: {
                Image(systemName: radio.isCurrentFavorite ? "star.fill" : "star")
                    .foregroundStyle(radio.isCurrentFavorite ? Color.yellow : Color.primary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .help(radio.isCurrentFavorite ? Text("Aus Favoriten entfernen") : Text("Als Favorit markieren"))
            .buttonStyle(TransportButtonStyle(inset: 4))
            .font(.system(size: 11))
        }
    }

    /// Unten über dem Cover: immer Titel und Laufzeit, beim Darüberfahren schiebt sich die Steuerung darunter auf.
    private func panel(_ now: NowPlaying) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(now.title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(now.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                if hovering {
                    // Wie in der Player-Leiste: Daumen für den laufenden Song.
                    SongRatingButtons()
                }
            }
            let hasSong = radio.songProgress != nil
            if hasSong {
                Group {
                    if hovering { SongProgressView(layout: .stacked) { DelayBadge() } } else { SongProgressView() }
                }
                .font(.system(size: 10, weight: .medium))
            }
            // Der ganze Puffer: ohne Song immer, mit Song beim Darüberfahren darunter, wie in der Player-Leiste.
            if !hasSong || hovering {
                BufferTimeline(snapshot: radio.snapshot) { radio.seek(to: $0) }
                    .frame(height: 4)
            }
            if !hasSong, hovering { DelayBadge() }
            if hovering {
                transport
                volume
                extras(now)
            }
        }
        .buttonStyle(TransportButtonStyle())
        .font(.system(size: 14))
        .padding(.horizontal, 16)
        .padding(.top, 34)
        .padding(.bottom, 14)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial).opacity(hovering ? 1 : 0)
                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: hovering ? 0.25 : 0.6)],
                                 startPoint: .top, endPoint: .bottom))
        }
    }

    private var transport: some View {
        HStack(spacing: 0) {
            Button { radio.previousTrack() } label: { Image(systemName: "backward.fill").accessibilityLabel(Text("Vorheriger Titel")) }
                .disabled(radio.previousTrackStart == nil)
                .help("Vorheriger Titel")
            Spacer(minLength: 0)
            Button { radio.seek(-30) } label: { Image(systemName: "gobackward.30").font(.system(size: 17)) }
                .help("30 s zurück")
            Spacer(minLength: 0)
            Button { radio.togglePlay() } label: {
                Image(systemName: radio.showsPause ? "pause.fill" : "play.fill")
                    .font(.system(size: 30))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 34, height: 32)
            }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(radio.isPreloading)
            Spacer(minLength: 0)
            Button { radio.seek(30) } label: { Image(systemName: "goforward.30").font(.system(size: 17)) }
                .help("30 s vor")
            Spacer(minLength: 0)
            Button { radio.nextTrack() } label: { Image(systemName: "forward.fill").accessibilityLabel(Text("Nächster Titel")) }
                .disabled(radio.nextTrackStart == nil)
                .help("Nächster Titel – nur, wenn er schon im Vorlauf liegt")
        }
        .font(.system(size: 20))
        .frame(maxWidth: 260)
        .padding(.horizontal, 4)
    }

    /// Eigene Zeile über die ganze Breite, wie in Apple Music.
    private var volume: some View {
        HStack(spacing: 6) {
            Button { radio.toggleMute() } label: {
                Image(systemName: radio.isMuted || radio.volume == 0 ? "speaker.slash.fill" : "speaker.fill")
                    .font(.system(size: 11))
                    .frame(width: 14)
            }
            .help(radio.isMuted ? Text("Ton einschalten") : Text("Stummschalten"))
            Slider(value: $radio.volume, in: 0...1)
                .controlSize(.mini)
                .tint(.white)
                .opacity(radio.isMuted ? 0.4 : 1)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 11))
                .accessibilityHidden(true)
        }
        .foregroundStyle(.secondary)
    }

    /// Reihenfolge wie in der Player-Leiste, gleichmäßig verteilt.
    private func extras(_ now: NowPlaying) -> some View {
        HStack(spacing: 0) {
            Button { radio.recognizeNow() } label: {
                Image(systemName: "shazam.logo.fill")
                    .symbolEffect(.pulse, isActive: radio.isRecognizing)
            }
            .help("Mit Shazam erkennen")
            .accessibilityLabel(Text("Mit Shazam erkennen"))
            Spacer(minLength: 0)
            if let link = now.link {
                Link(destination: link.url) { Image(systemName: "music.note.list") }
                    .help(link.label)
                    .accessibilityLabel(Text(link.label))
                Spacer(minLength: 0)
            }
            NoMusicModeButton()
            if audioOutput == PlaybackOutput.Kind.airplay.rawValue {
                Spacer(minLength: 0)
                AirPlayButton { open in
                    airPlayMenuOpen = open
                    // Der Zeiger kann das Fenster verlassen haben, während das Menü offen war.
                    if !open, let window { showControls(window.frame.contains(NSEvent.mouseLocation)) }
                }
                    .frame(width: 18, height: 18)
                    .help("AirPlay und Audioausgabe")
            }
        }
        .padding(.horizontal, 24)
        .foregroundStyle(.secondary)
    }

    private var windowButtons: some View {
        HStack(spacing: 12) {
            Button { onTop.toggle() } label: { Image(systemName: onTop ? "pin.fill" : "pin") }
                .help("Immer im Vordergrund")
            Button { expand() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                .help("Großes Fenster")
        }
        .buttonStyle(TransportButtonStyle(inset: 4))
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(8)
    }

    private func configure(_ w: NSWindow) {
        w.level = onTop ? .floating : .normal
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        // Musik-Cover sind quadratisch: das Fenster behält beim Ziehen dieses Seitenverhältnis.
        // Gleiche Mindestgröße für Breite und Höhe, sonst springt das Fenster am Minimum.
        let square = NSSize(width: 1, height: 1)
        if w.contentAspectRatio != square { w.contentAspectRatio = square }
        let inset = w.frame.height - w.contentLayoutRect.height
        if inset >= 0, inset < 80, abs(inset - titleBarInset) > 0.5 { titleBarInset = inset }
        setButtonsVisible(hovering, in: w)
    }

    private func showControls(_ visible: Bool) {
        withAnimation(.smooth(duration: 0.25)) { hovering = visible }
        if let window { setButtonsVisible(visible, in: window) }
    }

    private func setButtonsVisible(_ visible: Bool, in w: NSWindow) {
        w.standardWindowButton(.closeButton)?.isHidden = !visible
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true
        w.standardWindowButton(.zoomButton)?.isHidden = true
    }

    private func expand() {
        AppControl.showMainWindow()
        dismissWindow(id: "mini")
    }

    /// Größere Varianten der bekannten Bildquellen (Apple-Music-Cover, TuneIn-Logos).
    static func largeArtwork(_ url: URL) -> URL {
        var s = url.absoluteString
        if s.contains("mzstatic.com"),
           let r = s.range(of: #"/\d+x\d+[a-z]*\.(jpg|png|webp)$"#, options: .regularExpression) {
            s.replaceSubrange(r, with: "/1200x1200bb.jpg")
        } else if s.contains("radiotime-logos"),
                  let r = s.range(of: #"q\.png$"#, options: .regularExpression) {
            s.replaceSubrange(r, with: "g.png")
        }
        return URL(string: s) ?? url
    }
}

/// Cover, das die verfügbare Fläche füllt; beim Titelwechsel bleibt das alte Bild bis das neue geladen ist.
private struct MiniArtwork: View {
    let url: URL?
    let placeholder: String
    /// Song-Cover füllen das Fenster; Senderlogos werden eingepasst.
    let isCover: Bool

    var body: some View {
        GeometryReader { geo in
            AsyncImage(url: url, transaction: Transaction(animation: .easeInOut(duration: 0.25))) { phase in
                if let image = phase.image {
                    if isCover {
                        image.resizable().aspectRatio(contentMode: .fill)
                    } else {
                        ZStack {
                            Color(white: 0.12)
                            image.resizable().aspectRatio(contentMode: .fit)
                                .padding(geo.size.width * 0.14)
                                .padding(.bottom, 40)
                        }
                    }
                } else {
                    ZStack {
                        Color.primary.opacity(0.06)
                        Image(systemName: placeholder)
                            .font(.system(size: geo.size.width * 0.3))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

enum MiniPlayer {
    /// Wechselt vom großen Fenster in den Mini-Player.
    @MainActor static func show(_ openWindow: OpenWindowAction) {
        openWindow(id: "mini")
        MainWindowTracker.shared.window?.orderOut(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

