import SwiftUI

/// Das Radio mit dem Satz darüber, wie oben auf der Website, und darunter, was die App macht.
struct AboutPicture: View {
    /// Auf Mac und iPad schmal, damit die ganze Seite ohne Scrollen zu sehen ist; `nil`: so breit wie die Zeilen darunter.
    var width: CGFloat? = 280
    var corner: CGFloat = 12

    var body: some View {
        VStack(spacing: 6) {
            Text(headline)
                .font(.system(size: 22, weight: .heavy))
                .foregroundStyle(cream)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
            Text("Vorlauf · Überspringen · Shazam")
                .font(.caption.monospaced())
                .foregroundStyle(Color(red: 0.95, green: 0.85, blue: 0.68))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            // Oben und unten fällt etwas vom Hintergrund weg, nie das Radio.
            Color.clear
                .aspectRatio(1.9, contentMode: .fit)
                .overlay { picture.resizable().scaledToFill() }
                .clipped()
                .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.15),
                                               .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
                .accessibilityHidden(true)
            // Geschützte Leerzeichen im Text: So steht am Ende kein Wort allein.
            Text("Die App puffert deinen Sender voraus.\nWird gesprochen, springt sie direkt zum nächsten Song.")
                .font(.system(size: 13, weight: .semibold))
                .lineSpacing(2)
                .foregroundStyle(cream)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
        }
        .padding(.top, 14)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .background(Color(red: 0.11, green: 0.024, blue: 0.008))
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .frame(width: width)
        .frame(maxWidth: .infinity)
    }

    private let cream = Color(red: 0.98, green: 0.88, blue: 0.70)

    /// `Image(_:)` fände auf dem Mac nur Bilder aus einem Asset-Katalog.
    private var picture: Image {
        #if os(macOS)
        Image(nsImage: NSImage(named: "AboutRadio") ?? NSImage())
        #else
        Image(uiImage: UIImage(named: "AboutRadio.jpg") ?? UIImage())
        #endif
    }

    /// Das fett ausgezeichnete Wort leuchtet.
    private var headline: AttributedString {
        var text = AttributedString(localized: "Radio, das bei\nder **Musik** bleibt.")
        for run in text.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
            text[run.range].foregroundColor = Color(red: 0.97, green: 0.65, blue: 0.055)
        }
        return text
    }
}

/// Öffnet eine Mail an uns. Version und System stehen im Betreff, so sind sie vor dem Senden zu sehen.
struct FeedbackButton<Label: View>: View {
    @ViewBuilder let label: () -> Label
    @Environment(\.openURL) private var openURL
    @State private var noMailApp = false

    var body: some View {
        Button {
            openURL(AppLinks.feedback) { opened in noMailApp = !opened }
        } label: {
            label()
        }
        .alert("Keine Mail-App gefunden", isPresented: $noMailApp) { Button("OK") {} } message: {
            Text("Schreib uns an \(AppLinks.feedbackAddress).")
        }
    }
}

/// Die ganze Info-Seite für Mac und iPad.
struct AboutPage: View {
    var body: some View {
        VStack(spacing: 14) {
            AboutPicture()
            VStack(spacing: 8) {
                FeedbackButton { Label("Feedback senden …", systemImage: "envelope") }
                    .buttonStyle(.bordered)
                HStack(spacing: 8) {
                    Link("Website", destination: AppLinks.website)
                    diamond
                    Link("Anleitung", destination: AppLinks.manual)
                    diamond
                    Link("Datenschutz", destination: AppLinks.privacy)
                }
                #if os(macOS)
                .font(.caption)
                #else
                .font(.subheadline)
                .buttonStyle(.borderless)       // sonst löst ein Tipp in der Listenzeile alle Links aus
                #endif
            }
            AboutFooter()
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    private var diamond: some View {
        Image(systemName: "diamond.fill").font(.system(size: 5)).foregroundStyle(.tertiary).accessibilityHidden(true)
    }
}

struct AboutFooter: View {
    var body: some View {
        VStack(spacing: 3) {
            Text(verbatim: "Designed with ❤️")
            Text("© 2026 Rummeyer Consulting GmbH")
            Text("Version \(AppInfo.version)")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
    }
}
