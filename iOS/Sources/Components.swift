import AVKit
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

    @State private var loaded: (url: URL, image: UIImage)?

    var body: some View {
        let image = loaded.flatMap { $0.url == url ? $0.image : nil } ?? url.flatMap(ArtworkLoader.cached)
        ZStack {
            if let image {
                if isLogo {
                    Color(.secondarySystemFill)
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fit).padding(size * 0.06)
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
            guard let url, ArtworkLoader.cached(url) == nil else { return }
            if let image = await ArtworkLoader.load(url) { loaded = (url, image) }
        }
    }

    /// Größere Varianten bekannter Bildquellen (Apple-Music-Cover, TuneIn-Logos).
    static func large(_ url: URL) -> URL {
        var s = url.absoluteString
        if s.contains("mzstatic.com"),
           let r = s.range(of: #"/\d+x\d+[a-z]*\.(jpg|png|webp)$"#, options: .regularExpression) {
            s.replaceSubrange(r, with: "/1200x1200bb.jpg")
        } else if s.contains("radiotime-logos"), let r = s.range(of: #"q\.png$"#, options: .regularExpression) {
            s.replaceSubrange(r, with: "g.png")
        }
        return URL(string: s) ?? url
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

    static func cached(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    static func load(_ url: URL) async -> UIImage? {
        if let image = cached(url) { return image }
        let large = Artwork.large(url)
        let candidates = large == url ? [url] : [large, url]
        for attempt in 0..<3 {
            for candidate in candidates {
                if Task.isCancelled { return nil }
                if let (data, response) = try? await URLSession.shared.data(from: candidate),
                   (response as? HTTPURLResponse).map({ 200..<300 ~= $0.statusCode }) ?? true,
                   let image = UIImage(data: data) {
                    cache.setObject(image, forKey: url as NSURL)
                    return image
                }
            }
            try? await Task.sleep(for: .seconds(1 << attempt))
        }
        return nil
    }
}

/// Der ganze Puffer, Live rechts; rot: Abschnitte ohne Musik. Tippen oder Ziehen springt dorthin.
struct BufferBar: View {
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
                if let play = snapshot.playTime {
                    Circle().fill(Color.primary)
                        .frame(width: 12, height: 12)
                        .offset(x: x(play) - 6)
                }
            }
            .frame(height: 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { value in
                let t = snapshot.liveTime - Double((width - value.location.x) / width) * span
                onSeek?(min(max(t, snapshot.oldestTime), snapshot.liveTime))
            })
        }
        .frame(height: 24)
    }
}

/// Abstand zu Live; tippen springt zu Live.
struct DelayBadge: View {
    @EnvironmentObject private var radio: RadioController

    var body: some View {
        Button { radio.goLive() } label: {
            Text(text)
                .font(.system(size: 12, weight: .bold).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(radio.isLive ? Color.red : Color.primary.opacity(0.1)))
                .foregroundStyle(radio.isLive ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private var text: String {
        guard let delay = radio.snapshot.delay else { return "LIVE" }
        return delay < 5 ? "LIVE" : "−\(formatDuration(delay))"
    }
}

/// AirPlay-Auswahl wie in Apple Music.
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .secondaryLabel
        view.activeTintColor = .tintColor
        view.prioritizesVideoDevices = false
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// Teilen-Dialog für eine gesicherte MP3-Datei.
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

let shazamBlue = Color(red: 0.0, green: 0.53, blue: 1.0)
