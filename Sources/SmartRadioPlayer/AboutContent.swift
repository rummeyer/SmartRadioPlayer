import SwiftUI

/// Das Radio mit dem Satz darüber, wie oben auf der Website.
struct AboutBanner: View {
    var body: some View {
        VStack(spacing: 6) {
            Text(headline)
                .font(.system(size: 25, weight: .heavy))
                .foregroundStyle(Color(red: 0.98, green: 0.88, blue: 0.70))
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
                .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.15)], startPoint: .top, endPoint: .bottom) }
                .accessibilityHidden(true)
        }
        .padding(.top, 18)
        .frame(maxWidth: .infinity)
        .background(Color(red: 0.11, green: 0.024, blue: 0.008))
    }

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
