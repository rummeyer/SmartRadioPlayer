import AVKit
import Combine
import SmartRadioCore
import SwiftUI

/// Cover oder Senderlogo, quadratisch mit abgerundeten Ecken.
/// Eigener Lader statt `AsyncImage`: Dessen Ladevorgang wird abgebrochen, wenn die Ansicht während
/// des Ladens neu aufgebaut wird (der Puffer aktualisiert die Oberfläche mehrmals pro Sekunde), und
/// bleibt dann ohne Bild. Hier lädt `.task(id:)` nur bei neuer URL neu, mit Cache und Wiederholung.
struct Artwork: View {
    let url: URL?
    var size: CGFloat
    var placeholder = "music.note"
    var corner: CGFloat? = nil
    /// Senderlogos einpassen statt beschneiden; Song-Cover füllen die Fläche.
    var isLogo = false
    /// Rand um Senderlogos, Anteil der Größe.
    var inset: CGFloat = 0.06

    @State private var loaded: (url: URL, image: UIImage)?

    var body: some View {
        let image = loaded.flatMap { $0.url == url ? $0.image : nil } ?? url.flatMap(ArtworkLoader.cached)
        ZStack {
            if let image {
                if isLogo {
                    Color(.secondarySystemFill)
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fit).padding(size * inset)
                } else {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                }
            } else {
                Color(.secondarySystemFill)
                Image(systemName: placeholder)
                    .font(.system(size: size * 0.38))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner ?? max(4, size * 0.1), style: .continuous))
        .task(id: url) {
            // Auch ein schon geladenes übernehmen: Im verdeckten Tab entsteht die Zeile, bevor der Mini-Player es geladen hat.
            guard let url, loaded?.url != url else { return }
            if let image = await ArtworkLoader.load(url) { loaded = (url, image) }
        }
        // Eine andere Ansicht hat es geladen, vielleicht nachdem es hier gescheitert war.
        .onReceive(ArtworkLoader.arrived) { url, image in
            if url == self.url, loaded?.url != url { loaded = (url, image) }
        }
    }
}

/// Lädt und merkt sich Cover; versucht erst die große Variante, dann die Original-URL.
@MainActor
enum ArtworkLoader {
    private static let cache: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>()
        c.countLimit = 200
        return c
    }()

    /// Jedes neu geladene Cover, unter der ursprünglichen Adresse.
    static let arrived = PassthroughSubject<(url: URL, image: UIImage), Never>()

    static func cached(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    /// Laufende Ladevorgänge: Mehrere Ansichten mit demselben Cover teilen sich einen.
    private static var running: [URL: Task<UIImage?, Never>] = [:]

    /// Läuft auch dann zu Ende, wenn die Ansicht neu aufgebaut wird (Listen tun das mitten im Laden):
    /// Sonst bliebe sie beim Platzhalter, obwohl der Mini-Player das Cover längst zeigt.
    static func load(_ url: URL) async -> UIImage? {
        if let image = cached(url) { return image }
        if let task = running[url] { return await task.value }
        let task = Task { await fetch(url) }
        running[url] = task
        let image = await task.value
        running[url] = nil
        return image
    }

    private static func fetch(_ url: URL) async -> UIImage? {
        let large = url.largeArtwork
        let candidates = large == url ? [url] : [large, url]
        for attempt in 0..<3 {
            for candidate in candidates {
                if let (data, response) = try? await URLSession.shared.data(from: candidate),
                   (response as? HTTPURLResponse).map({ 200..<300 ~= $0.statusCode }) ?? true,
                   let image = UIImage(data: data) {
                    cache.setObject(image, forKey: url as NSURL)
                    arrived.send((url, image))
                    return image
                }
            }
            try? await Task.sleep(for: .seconds(1 << attempt))
        }
        return nil
    }
}

/// Ab den großen Schriftgrößen der Bedienungshilfen stehen Zeilen untereinander und Titel dürfen umbrechen,
/// statt nach wenigen Buchstaben abgeschnitten zu werden.
struct AdaptiveRow<Content: View>: View {
    let large: Bool
    var spacing: CGFloat = 12
    @ViewBuilder let content: Content

    var body: some View {
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: spacing))
        layout { content }
    }
}

/// Der ganze Puffer, Live rechts; rot: Abschnitte ohne Musik. Tippen oder Ziehen springt dorthin.
struct BufferBar: View {
    /// Dorthin wird gerade gezogen; gesprungen wird beim Loslassen.
    @State private var dragX: CGFloat?
    let snapshot: EngineSnapshot
    var onSeek: ((Double) -> Void)?

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let span = max(snapshot.capacity, 1)
            let x: (Double) -> CGFloat = { t in width - CGFloat((snapshot.liveTime - t) / span) * width }
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule().fill(Color.primary.opacity(0.18))
                    .frame(width: max(0, width - x(snapshot.oldestTime)))
                    .offset(x: x(snapshot.oldestTime))
                ForEach(snapshot.segments) { segment in
                    let start = max(segment.start, snapshot.oldestTime)
                    let end = segment.end ?? snapshot.liveTime
                    Rectangle().fill(Color.red.opacity(0.7))
                        .frame(width: max(1, x(end) - x(start)))
                        .offset(x: x(start))
                }
                if let playX = dragX ?? snapshot.playTime.map(x) {
                    let size: CGFloat = dragX == nil ? 12 : 18
                    Circle().fill(Color.primary)
                        .frame(width: size, height: size)
                        .offset(x: playX - size / 2)
                }
            }
            .frame(height: 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .overlay {
                ScrubArea(hovering: .constant(false)) { fraction, ended in
                    // Nicht weiter zurück, als gepuffert ist.
                    let to = min(width, max(max(0, x(snapshot.oldestTime)), fraction * width))
                    dragX = ended ? nil : to
                    if ended { onSeek?(snapshot.bufferTime(at: to / width)) }
                }
            }
            .overlay(alignment: .top) {
                if let dragX {
                    BubbleLayout(x: dragX) {
                        BufferBubble(snapshot: snapshot, time: snapshot.bufferTime(at: dragX / width), secondsPerPoint: span / max(width, 1))
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
        .frame(height: 24)
        // VoiceOver: nach oben und unten wischen springt 30 s vor und zurück.
        .accessibilityElement()
        .accessibilityLabel(Text("Puffer"))
        .accessibilityValue(bufferAccessibilityValue(snapshot))
        .accessibilityAdjustableAction { direction in
            guard let play = snapshot.playTime else { return }
            onSeek?(min(max(play + (direction == .increment ? 30 : -30), snapshot.oldestTime), snapshot.liveTime))
        }
    }
}

/// AirPlay-Auswahl wie in Apple Music. `size`: Breite des Symbols; Apples Knopf zeichnet es fest mit 18 pt.
struct AirPlayButton: View {
    var size: CGFloat = 18

    var body: some View {
        AirPlayPicker()
            .frame(width: 30, height: 30)
            .scaleEffect(size / 18)
            .frame(width: size, height: size)
    }
}

private struct AirPlayPicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        // Feste Farbe statt `.tintColor`: Die wird hinter dem offenen AirPlay-Menü grau.
        view.activeTintColor = .systemBlue
        view.tintAdjustmentMode = .normal
        view.prioritizesVideoDevices = false
        context.coordinator.follow(view)
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Blau, solange der Ton über AirPlay läuft. Auf Apples Knopf allein ist kein Verlass: Nach dem Öffnen des Menüs
    /// blieb er grau, obwohl AirPlay weiterlief.
    @MainActor
    final class Coordinator {
        private var observer: AnyCancellable?

        func follow(_ view: AVRoutePickerView) {
            Self.color(view)
            observer = NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
                .receive(on: DispatchQueue.main)
                .sink { [weak view] _ in
                    MainActor.assumeIsolated { if let view { Self.color(view) } }
                }
        }

        private static func color(_ view: AVRoutePickerView) {
            let airPlay = AVAudioSession.sharedInstance().currentRoute.outputs.contains { $0.portType == .airPlay }
            view.tintColor = airPlay ? .systemBlue : .secondaryLabel
        }
    }
}

/// Filter-Knopf oben in der Leiste, farbig, solange er etwas ausblendet.
struct FilterIcon: View {
    let active: Bool

    var body: some View {
        Image(systemName: "line.3.horizontal.decrease")
            .foregroundStyle(active ? Color.accentColor : Color.primary)
            .accessibilityLabel(Text("Filter"))
    }
}
