import AppKit
import SmartRadioCore
import SwiftUI

/// Kleines Fenster mit großem Cover, wie der Mini-Player in Apple Music.
/// Steuerelemente erscheinen beim Darüberfahren über dem Cover.
struct MiniPlayerView: View {
    @EnvironmentObject private var radio: RadioController
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage(SettingsKey.miniPlayerOnTop) private var onTop = false
    @State private var hovering = false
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
        .overlay(alignment: .bottom) { infoStrip(now) }
        .overlay { if hovering { overlay(now).transition(.opacity) } }
        .clipped()
        .background(Color.black)
        .ignoresSafeArea()
        .onHover { h in
            withAnimation(.easeInOut(duration: 0.15)) { hovering = h }
            if let window { setButtonsVisible(h, in: window) }
        }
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

    /// Titel und Pufferleiste bleiben immer sichtbar, unten über dem Cover.
    private func infoStrip(_ now: NowPlaying) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(now.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(now.subtitle)
                    .font(.system(size: 11))
                    .opacity(0.8)
                    .lineLimit(1)
            }
            SongProgressView()
                .font(.system(size: 10))
            BufferTimeline(snapshot: radio.snapshot) { radio.seek(to: $0) }
                .frame(height: 4)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.top, 28)
        .padding(.bottom, 12)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
    }

    private func overlay(_ now: NowPlaying) -> some View {
        ZStack {
            Color.black.opacity(0.35)
            VStack {
                HStack(spacing: 14) {
                    Spacer()
                    DelayBadge()
                    Button { onTop.toggle() } label: {
                        Image(systemName: onTop ? "pin.fill" : "pin")
                    }
                    .help("Immer im Vordergrund")
                    Button { expand() } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }
                    .help("Großes Fenster")
                }
                .padding(.top, 8)
                .padding(.horizontal, 12)

                Spacer()

                HStack(spacing: 18) {
                    Button { radio.previousTrack() } label: { Image(systemName: "backward.end.fill").accessibilityLabel(Text("Vorheriger Titel")) }
                        .disabled(radio.previousTrackStart == nil)
                        .opacity(radio.previousTrackStart == nil ? 0.35 : 1)
                        .help("Vorheriger Titel")
                    Button { radio.seek(-30) } label: { Image(systemName: "gobackward.30") }
                        .help("30 s zurück")
                    Button { radio.togglePlay() } label: {
                        Image(systemName: radio.showsPause ? "pause.fill" : "play.fill")
                            .font(.system(size: 34))
                            .frame(width: 40)
                    }
                    .keyboardShortcut(.space, modifiers: [])
                    .disabled(radio.isPreloading)
                    .opacity(radio.isPreloading ? 0.35 : 1)
                    Button { radio.seek(30) } label: { Image(systemName: "goforward.30") }
                        .help("30 s vor")
                    Button { radio.nextTrack() } label: { Image(systemName: "forward.end.fill").accessibilityLabel(Text("Nächster Titel")) }
                        .disabled(radio.nextTrackStart == nil)
                        .opacity(radio.nextTrackStart == nil ? 0.35 : 1)
                        .help("Nächster Titel – nur, wenn er schon im Vorlauf liegt")
                }
                .font(.system(size: 20))

                Spacer()

                HStack(spacing: 14) {
                    Button { radio.toggleFavorite() } label: {
                        Image(systemName: radio.isCurrentFavorite ? "star.fill" : "star")
                            .foregroundStyle(radio.isCurrentFavorite ? Color.yellow : Color.white)
                    }
                    .help(radio.isCurrentFavorite ? Text("Aus Favoriten entfernen") : Text("Als Favorit markieren"))
                    Button { radio.recognizeNow() } label: {
                        Image(systemName: "shazam.logo.fill")
                            .symbolEffect(.pulse, isActive: radio.isRecognizing)
                    }
                    .help("Mit Shazam erkennen")
                    if let link = now.link {
                        Link(destination: link) { Image(systemName: "music.note.list") }
                            .help("In Apple Music öffnen")
                    }
                    Spacer()
                    Button { radio.toggleMute() } label: {
                        Image(systemName: radio.isMuted || radio.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .frame(width: 20)
                    }
                    .help(radio.isMuted ? Text("Ton einschalten") : Text("Stummschalten"))
                    Slider(value: $radio.volume, in: 0...1)
                        .controlSize(.mini)
                        .frame(width: 70)
                        .opacity(radio.isMuted ? 0.4 : 1)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, radio.songProgress == nil ? 78 : 96)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .font(.system(size: 14))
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

