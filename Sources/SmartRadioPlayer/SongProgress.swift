import SmartRadioCore
import SwiftUI

/// Laufzeit des Songs: verstrichen, Balken, verbleibend. Nur wenn Shazam Länge und Position kennt.
struct SongProgressView: View {
    @EnvironmentObject private var radio: RadioController
    /// Platz frei halten, solange nichts bekannt ist: Darunter soll nichts springen.
    var keepsSpace = false
    var barHeight: CGFloat = 3

    var body: some View {
        if let progress = radio.songProgress {
            row(SongTimes(progress))
        } else if keepsSpace {
            row(SongTimes((0, 0))).hidden()
        }
    }

    private func row(_ times: SongTimes) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Text(times.elapsed).fixedSize()
                GeometryReader { geo in
                    Capsule().fill(.primary.opacity(0.15))
                        .overlay(alignment: .leading) {
                            Capsule().fill(.primary.opacity(0.65)).frame(width: geo.size.width * times.fraction)
                        }
                }
                .frame(minWidth: 40, idealWidth: 40, maxWidth: .infinity)
                .frame(height: barHeight)
                Text(times.remaining).fixedSize()
            }
            // Zu schmal für den Balken.
            Text(verbatim: "\(times.elapsed) / \(times.remaining)")
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Laufzeit des Songs"))
        .accessibilityValue(Text(verbatim: "\(times.elapsed), \(times.remaining)"))
    }
}

struct SongTimes {
    let elapsed: String
    let remaining: String
    let fraction: Double

    /// Beide Zeiten springen im selben Moment um: Der Rest ergibt sich aus den ganzen Sekunden.
    init(_ progress: (position: Double, duration: Double)) {
        let total = progress.duration.rounded()
        let position = min(progress.position.rounded(.down), total)
        elapsed = formatDuration(position)
        remaining = "−" + formatDuration(total - position)
        fraction = progress.duration > 0 ? min(1, max(0, progress.position / progress.duration)) : 0
    }
}
