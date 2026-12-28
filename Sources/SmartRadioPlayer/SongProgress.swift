import SmartRadioCore
import SwiftUI

/// Laufzeit des Songs mit Regler: verstrichen, Balken, verbleibend. Nur wenn Shazam Länge und Position kennt.
/// Ziehen springt im Song, soweit er im Puffer liegt (der hellere Teil des Balkens).
struct SongProgressView<Center: View>: View {
    enum Layout { case inline, stacked }

    @EnvironmentObject private var radio: RadioController
    var layout = Layout.inline
    /// Platz frei halten, solange nichts bekannt ist: Darunter soll nichts springen.
    var keepsSpace = false
    var barHeight: CGFloat = 3
    /// Steht bei `stacked` zwischen den beiden Zeiten.
    @ViewBuilder var center: Center

    @State private var dragged: Double?
    @State private var hovering = false

    var body: some View {
        if let progress = radio.songProgress {
            content(progress)
        } else if keepsSpace {
            content(SongProgress(position: 0, duration: 0)).hidden()
        }
    }

    private func content(_ progress: SongProgress) -> some View {
        let times = SongTimes(progress, at: dragged)
        return Group {
            if layout == .stacked {
                VStack(spacing: 4) {
                    bar(progress, times)
                    ZStack {
                        HStack {
                            Text(times.elapsed)
                            Spacer()
                            Text(times.remaining)
                        }
                        center
                    }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text(times.elapsed).fixedSize()
                        bar(progress, times).frame(minWidth: 40, idealWidth: 40, maxWidth: .infinity)
                        Text(times.remaining).fixedSize()
                    }
                    // Zu schmal für den Balken.
                    Text(verbatim: "\(times.elapsed) / \(times.remaining)")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Laufzeit des Songs"))
        .accessibilityValue(Text(verbatim: "\(times.elapsed), \(times.remaining)"))
        .accessibilityAdjustableAction { direction in
            radio.seekInSong(to: progress.position + (direction == .increment ? 15 : -15))
        }
    }

    /// In der Player-Leiste des iPads steht der Interpret gleich darüber: Tippen darauf öffnet den Player, statt im Song zu springen.
    private var touchTop: CGFloat {
        #if os(macOS)
        -6
        #else
        layout == .inline ? 4 : -6
        #endif
    }

    private func bar(_ progress: SongProgress, _ times: SongTimes) -> some View {
        let active = hovering || dragged != nil
        return GeometryReader { geo in
            let x: (Double) -> CGFloat = { progress.duration > 0 ? geo.size.width * min(1, max(0, $0 / progress.duration)) : 0 }
            let reachable = progress.reachable
            ZStack(alignment: .leading) {
                Rectangle().fill(.primary.opacity(0.14))
                Rectangle().fill(.primary.opacity(0.14))
                    .frame(width: max(0, x(reachable.upperBound) - x(reachable.lowerBound)))
                    .offset(x: x(reachable.lowerBound))
                Rectangle().fill(.primary.opacity(active ? 0.95 : 0.65))
                    .frame(width: geo.size.width * times.fraction)
            }
            .clipShape(Capsule())
            .frame(height: active ? barHeight * 2 : barHeight)
            .frame(maxHeight: .infinity)
            .overlay {
                ScrubArea(hovering: $hovering) { fraction, ended in
                    let position = min(max(fraction * progress.duration, reachable.lowerBound), reachable.upperBound)
                    dragged = ended ? nil : position
                    if ended { radio.seekInSong(to: position) }
                }
                .padding(.top, touchTop)
                .padding(.bottom, -6)
            }
        }
        .frame(height: barHeight * 2)
        .animation(.easeOut(duration: 0.15), value: active)
    }
}

extension SongProgressView where Center == EmptyView {
    init(layout: Layout = .inline, keepsSpace: Bool = false, barHeight: CGFloat = 3) {
        self.init(layout: layout, keepsSpace: keepsSpace, barHeight: barHeight) { EmptyView() }
    }
}

struct SongTimes {
    let elapsed: String
    let remaining: String
    let fraction: Double

    /// Beide Zeiten springen im selben Moment um: Der Rest ergibt sich aus den ganzen Sekunden.
    /// `at`: Stelle, zu der gerade gezogen wird.
    init(_ progress: SongProgress, at dragged: Double? = nil) {
        let current = dragged ?? progress.position
        let total = progress.duration.rounded()
        let position = min(current.rounded(.down), total)
        elapsed = formatDuration(position)
        remaining = "−" + formatDuration(total - position)
        fraction = progress.duration > 0 ? min(1, max(0, current / progress.duration)) : 0
    }
}

/// Nimmt das Ziehen entgegen und meldet die Stelle als Anteil der Breite; `true`, wenn losgelassen wurde.
#if os(macOS)
/// Als AppKit-Ansicht: Sonst zöge man im Mini-Player am Fenster statt am Regler.
struct ScrubArea: NSViewRepresentable {
    @Binding var hovering: Bool
    /// Wo der Mauszeiger steht (0 … 1), ohne zu drücken; `nil`, sobald er geht.
    var onPoint: ((Double?) -> Void)?
    let onScrub: (Double, Bool) -> Void

    final class Area: NSView {
        var onScrub: ((Double, Bool) -> Void)?
        var onHover: ((Bool) -> Void)?
        var onPoint: ((Double?) -> Void)?

        override init(frame: NSRect) {
            super.init(frame: frame)
            clipsToBounds = true      // sonst gälte das ganze Fenster als sichtbarer Teil dieser Fläche
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        }

        required init?(coder: NSCoder) { nil }

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { report(event, ended: false) }
        override func mouseDragged(with event: NSEvent) { report(event, ended: false) }
        override func mouseUp(with event: NSEvent) { report(event, ended: true) }
        override func mouseEntered(with event: NSEvent) { onHover?(true) }
        override func mouseMoved(with event: NSEvent) { onPoint?(fraction(event)) }
        override func mouseExited(with event: NSEvent) {
            onHover?(false)
            onPoint?(nil)
        }

        private func report(_ event: NSEvent, ended: Bool) {
            guard bounds.width > 0 else { return }
            onScrub?(fraction(event), ended)
        }

        private func fraction(_ event: NSEvent) -> Double {
            min(1, max(0, convert(event.locationInWindow, from: nil).x / max(bounds.width, 1)))
        }
    }

    func makeNSView(context: Context) -> Area { Area() }

    func updateNSView(_ view: Area, context: Context) {
        view.onScrub = onScrub
        view.onHover = { hovering = $0 }
        view.onPoint = onPoint
    }
}
#else
struct ScrubArea: View {
    @Binding var hovering: Bool
    var onPoint: ((Double?) -> Void)?
    let onScrub: (Double, Bool) -> Void

    var body: some View {
        GeometryReader { geo in
            Color.clear
                .contentShape(Rectangle().inset(by: -8))
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { onScrub(min(1, max(0, $0.location.x / geo.size.width)), false) }
                    .onEnded { onScrub(min(1, max(0, $0.location.x / geo.size.width)), true) })
        }
    }
}
#endif

/// Knöpfe der Steuerung wie in Apple Music: Beim Drücken federt das Symbol und ein Kreis leuchtet auf.
struct TransportButtonStyle: ButtonStyle {
    /// So weit ragt der Kreis über das Symbol hinaus.
    var inset: CGFloat = 7
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .scaleEffect(pressed ? 0.82 : 1)
            .opacity(isEnabled ? 1 : 0.3)
            .background {
                Circle().fill(.primary.opacity(pressed ? 0.14 : 0))
                    .padding(-inset)
                    .aspectRatio(1, contentMode: .fill)
                    .scaleEffect(pressed ? 1 : 0.7)
            }
            .contentShape(Rectangle())
            .animation(.spring(duration: 0.28, bounce: 0.4), value: pressed)
    }
}
